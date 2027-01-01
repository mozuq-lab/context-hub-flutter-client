import 'dart:async';
import 'dart:convert';
import 'dart:ui' show AppExitResponse;

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show intakeFeaturesPath, unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/preferences.dart';
import 'package:context_hub_client/core/reflection.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'blocks_day_close_withdraw_test.dart' show withDayClose;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'today_page_test.dart' show at, startToday;
import 'work_records_test.dart' show protocol;

/// 「今日やること」を、好みと同じ仕組みで端末の間でそろえることを確かめる。
///
/// 端末ごとの選び方・日付が変わったときの残りは`today_test.dart`、画面は`today_page_test.dart`、好みの依頼の送り方（結果が不明に
/// なったときなど）は`recurring_ask_preferences_test.dart`が確かめる。

const _seeds = [
  Seed('会場の見積もりを頼む'),
  Seed('案内の文を直す', day: 3),
  Seed('冊子の表紙を決める', day: 4),
  Seed('参加者の名簿を作る', day: 5),
];
const _project = 'context-hub';

String _key(int index) => seedKey(_seeds, index);
String _day(int days) => addScheduleDays(hubToday(), days);

/// [days]日後（前の日なら負の数）の、日本時間の[hour]時。
DateTime _on(int days, [int hour = 12]) =>
    DateTime.parse('${_day(days)}T${'$hour'.padLeft(2, '0')}:00:00+09:00');

/// [index]を[days]日前（負の数）に選んでから、[opened]の日に答えずに開いただけの端末に残っている、今日やること。[old]なら、決めた日時を
/// 残さない前の版のアプリのもの。
TodayFocus _left(
  int index,
  int days, {
  List<int> opened = const [],
  bool keep = false,
  bool old = false,
}) {
  final pick = TodayPick(_project, _key(index), _seeds[index].text);
  var focus = TodayFocus(date: _day(days), picks: [pick]);
  if (keep) focus = focus.close(_day(days), keep: {pick.itemKey});
  if (!old) focus = focus.decided(_on(days, days == 0 ? 0 : 12));
  for (final day in opened) {
    focus = focus.rollOver(_day(day), (_) => true);
  }
  return focus;
}

/// 今日やることと、前の日の残りの、行の番号。
List<int> _picks(HubController c) => [
  for (final p in c.today.picks)
    [for (var i = 0; i < _seeds.length; i++) _key(i)].indexOf(p.itemKey),
];
List<int> _carry(HubController c) => [
  for (final p in c.today.carry)
    [for (var i = 0; i < _seeds.length; i++) _key(i)].indexOf(p.itemKey),
];

/// 選んだものと、前の日の残りの行の番号（「0・1 / 2」の形）。
String _both(HubController c) =>
    '${_picks(c).join('・')} / ${_carry(c).join('・')}';

/// 端末の設定を書けなくしたり、依頼を書いている途中で止めたりできる端末。
class _Access extends SeedAccess {
  _Access(super.files);
  bool stuck = false;

  /// 操作の記録を書けない（残った依頼を、アプリが自分で片付けられない）。
  bool locked = false;

  /// 依頼を書くのを、終わるまで待たせる。[holdTemplates]は、ひな形を端末に書くのを待たせる。
  Completer<void>? hold, holdTemplates;

  /// 依頼を書く直前と、書いた直後の、端末の記録とInputのファイル（そこでアプリが終わったときに残るもの）。
  ({Map<String, String> states, Map<String, String> requests})? before, after;

  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    before = (states: {...states}, requests: {...requests});
    await hold?.future;
    await super.writeRequest(l, id, raw);
    after = (states: {...states}, requests: {...requests});
  }

  /// [left]が残ったところでアプリが終わった後の、この端末。
  _Access stopped(
    ({Map<String, String> states, Map<String, String> requests}) left,
  ) => _Access(files)
    ..states.addAll(left.states)
    ..requests.addAll(left.requests);

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (stuck && name == 'settings.json') throw StateError('書けません');
    if (locked && name.length == 41) throw StateError('書けません');
    if (name == 'templates.json') await holdTemplates?.future;
    await super.writeState(name, raw, exclusive: exclusive);
  }

  /// この端末が送った、[group]の好みの依頼（送った順）の、依頼のIDと中身。
  List<(String, Map<String, dynamic>)> shared([String group = todayGroup]) => [
    for (final MapEntry(key: id, value: raw) in requests.entries)
      if (parseMarkdown(raw).body case final body
          when preferenceGroupsOf(body)?.contains(group) ?? false)
        for (final MapEntry(:key, :value)
            in ((jsonDecode(body) as Map)['groups'] as Map).entries)
          if (preferenceGroupOf(key as String) == group) (id, value),
  ];

  /// 今日やることの、まだ送っていない版の日時を[by]だけ先にする（時計の進んだ端末で選んだことにする）。
  void ahead(Duration by) {
    final settings = jsonDecode(states['settings.json']!) as Map,
        vaults = settings['preferenceSync']['vaults'] as Map;
    vaults.values.single['times'][todayGroup] = DateTime.now()
        .toUtc()
        .add(by)
        .toIso8601String();
    states['settings.json'] = jsonEncode(settings);
  }

  /// 端末の設定に、選んだものとして[focus]だけが残っていることにする。[syncing]なら、好みはもうそろえていて、今日やることにはまだ版がない。
  void leave(TodayFocus focus, {bool syncing = false}) =>
      states['settings.json'] = jsonEncode({
        'handle': 'sample',
        'name': 'サンプル',
        'identity': 'sample',
        'today': {'sample': focus.toJson()},
        if (syncing)
          'preferenceSync': {
            'vaults': {
              'sample': {'times': <String, Object?>{}, 'dirty': <String>[]},
            },
          },
      });

  /// 端末の設定の、選んだものの記録を変える（日付が変わった後の様子を作る）。
  void rewriteToday(Map<String, Object?> change) {
    final settings = jsonDecode(states['settings.json']!) as Map;
    (settings['today'] as Map).updateAll(
      (_, value) => {...value as Map, ...change},
    );
    states['settings.json'] = jsonEncode(settings);
  }
}

/// 好みの依頼を受け取る本体のまね。まとまりごとに、日時の新しいものだけを残す（受け付けた時刻より先の日時は、その時刻にする）。
class _Mini {
  final groups = <String, Object?>{};
  final _done = <String>{};

  void take(_Access access) {
    for (final MapEntry(key: id, value: raw) in access.requests.entries) {
      final doc = parseMarkdown(raw);
      if (doc.meta['operation'] != 'client-preferences' || !_done.add(id)) {
        continue;
      }
      final body = jsonDecode(doc.body) as Map, applied = <String>[];
      for (final MapEntry(key: group, value: entry)
          in (body['groups'] as Map).entries) {
        // 本体と同じく、今日の選択は旧版と新版で1つの日時を比べ、新版が採用された後は旧版に戻さない。
        if (group == todayGroup && groups.containsKey(todayAllGroup)) continue;
        final now = DateTime.now().toUtc(),
            sent = DateTime.parse('${entry['updated_at']}'),
            at = sent.isAfter(now) ? now : sent,
            known =
                (groups[group] ??
                        (group == todayAllGroup ? groups[todayGroup] : null))
                    as Map?;
        if (known != null &&
            !at.isAfter(DateTime.parse('${known['updated_at']}'))) {
          continue;
        }
        if (group == todayAllGroup) groups.remove(todayGroup);
        groups['$group'] = {
          'updated_at': at.toIso8601String(),
          'device': body['device'],
          'request_id': id,
          'value': entry['value'],
        };
        applied.add('$group');
      }
      access.accept(id, result: {'applied': applied});
      access.files.update(
        '90_system/intake/$id.json',
        (raw) => jsonEncode({
          ...jsonDecode(raw) as Map,
          'received_at': DateTime.now().toUtc().toIso8601String(),
        }),
      );
    }
  }

  String get file => jsonEncode({'schema_version': 1, 'groups': groups});

  /// [devices]の依頼を順に受け取り、記録をどの端末にも届けて、読み直す。
  Future<void> exchange(List<(HubController, _Access)> devices) async {
    for (final (_, access) in devices) {
      take(access);
    }
    for (final (c, access) in devices) {
      access.files = {...access.files, clientPreferencesPath: file};
      await c.reload();
    }
  }
}

Future<(HubController, _Access)> _device([
  Map<String, String>? files,
  _Access? reopened,
]) async {
  final access = reopened ?? _Access(files ?? nextVault(_seeds)),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(c.dispose);
  await c.useSample();
  return (c, access);
}

/// 「今日やること」をそろえることに対応する前の本体が書いたVaultにする。
Map<String, String> _before(Map<String, String> files) => {
  ...files,
  intakeFeaturesPath: jsonEncode(
    (jsonDecode(files[intakeFeaturesPath]!) as Map)..remove('today_picks'),
  ),
};

/// ほかの端末が送って本体が記録した、今日やること（[others]は、ほかのまとまり）。[at]は決めた日時（渡さなければ、選んだ日の昼。今日の
/// ものは1分前）。
String _file(
  Map<String, Object?>? value, {
  DateTime? at,
  Map<String, Map<String, Object?>> others = const {},
}) {
  final now = DateTime.now().toUtc().subtract(const Duration(minutes: 1)),
      start = _on(0, 0),
      date = value?['date'];
  at ??= date is String && date != hubToday()
      ? DateTime.parse('${date}T12:00:00+09:00')
      : now.isBefore(start)
      ? start
      : now;
  return jsonEncode({
    'schema_version': 1,
    'groups': {
      for (final MapEntry(key: group, value: value) in {
        todayGroup: ?value,
        ...others,
      }.entries)
        group: {
          'updated_at': at.toUtc().toIso8601String(),
          'device': 'app-mac',
          'request_id': 'REQ-${'a' * 32}',
          'value': value,
        },
    },
  });
}

/// すぐ後に、ほかの端末で決めたことにする日時。
DateTime get _soon => DateTime.now().add(const Duration(seconds: 5));

/// ほかの端末で決めた、今日やることのほかの好み。
const _elsewhere = {
  'pins': {
    'ids': [_project],
  },
  'templates': {
    'items': [
      {'id': 'week', 'name': '週のまとめ', 'body': '今週は'},
    ],
  },
  'basket': {'max_chars': 30000},
};

Map<String, Object?> _pick(int index, {int? carried, String? due}) => {
  'project_id': _project,
  'item_key': _key(index),
  'text': _seeds[index].text,
  'due': ?due,
  'carried': ?carried,
};

void main() {
  group('そろえる形', () {
    test('本体と同じ厳しさで読み、合わない値は使わない', () {
      final a = _pick(0), b = _pick(1, carried: 2, due: '2026-12-31');
      final value = todayValue({
        'date': '2026-12-30',
        'picks': [a],
        'carry': [b],
      })!;
      expect(value.date, '2026-12-30');
      expect(value.picks.single.key, _key(0));
      expect(value.picks.single.carried, 0);
      expect(
        (value.carry.single.due, value.carry.single.carried),
        ('2026-12-31', 2),
      );
      expect(todayValue({'date': '2026-12-30', 'picks': []})!.picks, isEmpty);
      for (final picks in [
        [_pick(0), _pick(1), _pick(2), _pick(3)],
        [
          {..._pick(0), 'keep': true},
        ],
      ]) {
        final data = {'date': '2026-12-30', 'picks': picks};
        expect(
          () => parseSharedPreferences(jsonDecode(_file(data))),
          throwsFormatException,
        );
        expect(todayValue(data), isNotNull);
      }
      final wrong = <String, Map<String, dynamic>>{
        '日付がない': {'picks': []},
        '日付が違う': {'date': '2026-13-30', 'picks': []},
        '選んだものがない': {'date': '2026-12-30'},
        '知らない欄': {'date': '2026-12-30', 'picks': [], 'keep': []},
        '同じ項目': {
          'date': '2026-12-30',
          'picks': [a],
          'carry': [a],
        },
        for (final (name, change) in <(String, Map<String, Object?>)>[
          ('置き場', {'project_id': 'Side App'}),
          ('項目キー', {'item_key': 'abc'}),
          ('空白だけの文', {'text': '  '}),
          ('長い文', {'text': 'あ' * 41}),
          ('改行', {'text': '一\n二'}),
          ('期日', {'due': '明日'}),
          ('期日がnull', {'due': null}),
          ('0日', {'carried': 0}),
          ('366日', {'carried': 366}),
          ('1件の知らない欄', {'input': 'IN-1'}),
        ])
          name: {
            'date': '2026-12-30',
            'picks': [
              {...a, ...change},
            ],
          },
      };
      for (final MapEntry(key: name, value: raw) in wrong.entries) {
        expect(todayValue(raw), isNull, reason: name);
      }
      expect(
        todayValue({
          'date': '2026-12-30',
          'picks': [
            {...a, 'project_id': unassignedScope},
          ],
        }),
        isNotNull,
      );
    });

    test('送る形は、送れないものを除いてから作る', () {
      SharedTodayPick pick(
        String key,
        String text, {
        String scope = _project,
        String? due,
        int carried = 0,
      }) =>
          (scope: scope, key: key * 64, text: text, due: due, carried: carried);
      final out = encodeToday((
        date: '2026-12-30',
        picks: [
          pick('a', '改行の\nある${'文' * 50}', due: '2026-12-31', carried: 400),
          pick('b', '　'),
          pick('c', '置き場が違う', scope: 'Side App'),
          pick('d', '期日が読めない', due: '明日'),
        ],
        carry: [pick('a', '重なり'), pick('e', '残り', carried: 1)],
      ));
      expect(todayValue(out), isNotNull);
      final picks = out['picks'] as List;
      expect([for (final p in picks) (p['item_key'] as String)[0]], ['a', 'd']);
      expect(picks.first['text'], startsWith('改行の ある文'));
      expect((picks.first['text'] as String).length, lessThanOrEqualTo(40));
      expect(picks.first['carried'], 365);
      expect((picks.last as Map).keys, ['project_id', 'item_key', 'text']);
      expect((out['carry'] as List).single['text'], '残り');
      // 残りがなければ、欄ごと送らない。
      expect(encodeToday((date: '2026-12-30', picks: [], carry: [])), {
        'date': '2026-12-30',
        'picks': [],
      });
    });

    test('受け取った選択は、同じ項目の端末だけの欄を引き継ぎ、1日先の日付はそのまま使う', () {
      final value = todayValue({
        'date': '2026-12-30',
        'picks': [_pick(0), _pick(1)],
      })!;
      final focus = TodayFocus.shared(
        value,
        TodayFocus(
          date: '2026-12-30',
          picks: [TodayPick(_project, _key(1), '案内', input: 'IN-1')],
          keep: {_key(1)},
        ),
      );
      expect([for (final p in focus.picks) p.input], [null, 'IN-1']);
      // 旧形式には「明日も」がないので、日を締めてあるかで決め直す。
      expect(focus.keep, isEmpty);
      expect(focus.elsewhere, isTrue);
      expect(focus.keepAll().keep, {_key(0), _key(1)});
      expect(TodayFocus.fromJson(focus.toJson()).elsewhere, isTrue);
      // この端末で変えたら、この端末の選択。
      expect(focus.remove(_key(0)).elsewhere, isFalse);

      // 時計の少し進んだ端末で、日付が変わった直後に選んだもの。
      expect(
        identical(focus.rollOver('2026-12-29', (_) => true), focus),
        isTrue,
      );
      final old = focus.rollOver('2026-12-28', (_) => true);
      expect((old.date, old.carry.length), ('2026-12-28', 2));
      expect(old.picks, isEmpty);
    });
  });

  // 旧版では選べる件数に上限があり、「明日も」は選択に含めず、締めの記録から読み取る。
  Map<String, String> legacyToday() {
    final files = nextVault(_seeds);
    files[intakeFeaturesPath] = jsonEncode(
      (jsonDecode(files[intakeFeaturesPath]!) as Map)
        ..['today_picks'] = {'max': 3, 'carry_max': 6, 'text_max_chars': 40},
    );
    return files;
  }

  Map<String, String> allToday({int bytes = 32768}) {
    final files = nextVault(_seeds);
    files[intakeFeaturesPath] = jsonEncode(
      (jsonDecode(files[intakeFeaturesPath]!) as Map)
        ..['today_picks'] = {
          'group': 'today_all',
          'text_max_chars': 40,
          'max_bytes': bytes,
        },
    );
    return files;
  }

  test('端末の設定の容量を超える変更は理由を知らせ、すでに選んだものを減らさない', () async {
    final existing = TodayFocus(
      date: hubToday(),
      picks: [
        for (var i = 0; i < 240; i++)
          TodayPick(_project, i.toRadixString(16).padLeft(64, '0'), 'あ' * 40),
      ],
    );
    final access = _Access(allToday())..leave(existing);
    final (c, _) = await _device(null, access);
    await expectLater(
      c.setToday(_project, _key(0), true),
      throwsA(isA<StateError>().having((e) => e.message, '理由', contains('容量'))),
    );
    expect(c.today.picks, hasLength(240));
    expect(access.requests, isEmpty);
    await c.setToday(_project, existing.picks.first.itemKey, false);
    expect(c.today.picks, hasLength(239));
  });

  test('旧本体や容量超過のときは一部だけ送らず、更新後も遅れて届いた旧形式に戻さない', () async {
    for (final files in [legacyToday(), allToday(bytes: 350)]) {
      final (c, access) = await _device(files);
      await c.enablePreferenceSync(useVault: false);
      for (final i in [0, 1, 2, 3]) {
        await c.setToday(_project, _key(i), true);
      }
      await c.sendPreferences();
      expect(access.requests, isEmpty);
      expect(c.todaySharingProblem, isNotNull);
      access.files = {
        ...allToday(),
        clientPreferencesPath: _file({
          'date': hubToday(),
          'picks': [_pick(0)],
        }, at: _soon),
      };
      await c.reload();
      expect(_picks(c), [0, 1, 2, 3]);
      expect(c.todaySharingProblem, contains('前の版'));
      await c.moveToday(_key(3), -1);
      await c.sendPreferences();
      expect(c.todaySharingProblem, isNull);
      expect(
        (jsonDecode(access.sent.single.body)
            as Map)['groups']['today_all']['value']['picks'],
        hasLength(4),
      );
    }
  });

  test('旧形式と同じ時刻の依頼が採用されなかったときも、端末の4件目を残す', () async {
    final (c, access) = await _device(allToday());
    for (final i in [0, 1, 2, 3]) {
      await c.setToday(_project, _key(i), true);
    }
    await c.enablePreferenceSync(useVault: false);
    final at = preferenceEntryOf(access.sent.single.body, todayGroup)!.at;
    access.accept(access.requests.keys.single, result: {'applied': <String>[]});
    access.files[clientPreferencesPath] = _file({
      'date': hubToday(),
      'picks': [_pick(0)],
    }, at: at);
    await c.reload();
    expect(_picks(c), [0, 1, 2, 3]);
    expect(c.preferenceNotice, contains('前の版'));
  });

  test('「明日も」の印は新形式の選択だけに付き、次の日だけ有効', () async {
    final (c, access) = await _device(allToday());
    for (final i in [0, 1, 2, 3]) {
      await c.setToday(_project, _key(i), true);
    }
    await c.enablePreferenceSync(useVault: false);
    await c.closeToday(hubToday(), keep: c.today.picks.skip(1), drop: const []);
    await c.sendPreferences();
    final entry = preferenceEntryOf(access.sent.last.body, todayGroup)!;
    final picks = entry.value['picks'] as List;
    expect(picks.map((p) => p['keep']), [null, true, true, true]);
    final saved = parseSharedPreferences({
      'schema_version': 1,
      'groups': {
        'today_all': {
          'updated_at': entry.at.toIso8601String(),
          'request_id': 'REQ-sample',
          'device': 'app-test',
          'value': entry.value,
        },
      },
    })[todayGroup]!;
    final shared = TodayFocus.shared(
      todayValue(saved.value)!,
      const TodayFocus(),
      keep: sharedTodayKeep(saved),
    );
    expect(shared.inferKeep, isFalse);
    final added = shared.add(
      const TodayPick(_project, 'new', '次の準備'),
      tomorrow: true,
    );
    expect(added.keep, {_key(1), _key(2), _key(3), 'new'});
    expect(shared.rollOver(_day(1), (_) => true).picks, hasLength(3));
    expect(shared.rollOver(_day(2), (_) => true).carry, hasLength(4));
  });

  test('4件選び、端末間で並べ替えた順を共有し、開き直しても同じ順になる', () async {
    final files = allToday();
    final mac = await _device({...files}),
        phone = await _device({...files}),
        mini = _Mini();
    final c = mac.$1;
    for (final i in [0, 1, 2, 3]) {
      await c.setToday(_project, _key(i), true);
    }
    await c.enablePreferenceSync(useVault: false);
    await phone.$1.enablePreferenceSync(useVault: false);
    await mini.exchange([mac, phone]);
    expect(_picks(phone.$1), [0, 1, 2, 3]);
    await c.moveToday(_key(3), -1);
    await c.sendPreferences();
    await mini.exchange([mac, phone]);
    expect(_picks(phone.$1), [0, 1, 3, 2]);
    final (again, _) = await _device(null, phone.$2);
    expect(_picks(again), [0, 1, 3, 2]);
    await again.setToday(_project, _key(1), false);
    expect(_picks(again), [0, 3, 2]);
  });

  test('送った今日やることを、本体が受け取って記録し、読み戻せる', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final focus = TodayFocus(
      date: '2026-12-30',
      picks: [
        TodayPick(
          _project,
          _key(0),
          '会場の見積もりを頼む',
          due: '2026-12-31',
          input: 'IN-1',
        ),
        TodayPick.added('REQ-${'b' * 32}', '足したばかりのやること'),
      ],
      carry: [TodayPick(_project, _key(1), '案内の文を直す', carried: 3)],
    );
    final at = DateTime.utc(2026, 11, 21, 1);
    final saved = await CaptureService(access, location).savePreferences(
      'c1111111-2222-4333-8444-555555555555',
      encodePreferencesPayload('app-mac', {
        todayGroup: (at: at, value: encodeToday(focus.shared)),
      }),
    );
    final repo = HubRepository(
      fixture(
        await protocol(
          access,
          saved.requestId,
          'assets/sample.json',
          'preferences',
        ),
      ),
    );
    expect(repo.warnings, isEmpty);
    final entry = repo.sharedPreferences[todayGroup]!;
    expect(entry.updatedAt, at);
    expect(
      TodayFocus.shared(todayValue(entry.value)!, focus).sameChoice(focus),
      isTrue,
    );
    expect(repo.intake.single.title, '「今日やること」をほかの端末とそろえる');
    expect(repo.intake.single.detail, 'Mac miniが記録しました（今日やること）。');
  });

  group('2台でそろえる', () {
    test('片方で選ぶと、もう片方でも同じ選択になり、別々に選んだら、あとから選んだほうになる', () async {
      final mini = _Mini(), mac = await _device(), phone = await _device();
      await mac.$1.enablePreferenceSync(useVault: false);
      await phone.$1.enablePreferenceSync(useVault: true);
      // 何も選んでいない端末は、今日やることを送らない。
      expect(mac.$2.shared(), isEmpty);
      expect(phone.$2.shared(), isEmpty);
      await mini.exchange([mac, phone]);

      await mac.$1.setToday(_project, _key(0), true);
      await mac.$1.setToday(_project, _key(1), true);
      await mac.$1.sendPreferences();
      // 続けて選んだものは、1つの依頼で送る。
      expect(mac.$2.shared(), hasLength(1));
      await mini.exchange([mac, phone]);
      expect(_picks(phone.$1), [0, 1]);
      expect(phone.$1.today.picks.first.text, _seeds[0].text);
      // 受け取っただけでは、送り返さない。
      await phone.$1.sendPreferences();
      expect(phone.$2.shared(), isEmpty);

      await phone.$1.setToday(_project, _key(0), false);
      await phone.$1.setToday(_project, _key(2), true);
      await phone.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_picks(mac.$1), [1, 2]);
      expect(mac.$2.shared(), hasLength(1));

      // 知らないうちに別々に選んだとき。先に選んだほうが後から届いても、あとから選んだほうになる。
      await mac.$1.setToday(_project, _key(1), false);
      await mac.$1.sendPreferences();
      await phone.$1.setToday(_project, _key(3), true);
      await phone.$1.sendPreferences();
      await mini.exchange([phone, mac]);
      expect(_picks(mac.$1), [1, 2, 3]);
      expect(_picks(phone.$1), [1, 2, 3]);

      // ぜんぶ外したことも伝わる。
      for (final i in [1, 2, 3]) {
        await mac.$1.setToday(_project, _key(i), false);
      }
      await mac.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(phone.$1.today.isEmpty, isTrue);
    });

    test('負けた依頼を受け取ったことの記録だけが先に届いても、古い選択に戻さない', () async {
      final mini = _Mini(), mac = await _device(), phone = await _device();
      await mac.$1.enablePreferenceSync(useVault: false);
      await phone.$1.enablePreferenceSync(useVault: true);
      await mac.$1.setToday(_project, _key(0), true);
      await mac.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_picks(phone.$1), [0]);

      // 知らないうちに、別々に選ぶ。後から選んだのはスマホ。
      await mac.$1.setToday(_project, _key(1), true);
      await mac.$1.sendPreferences();
      await phone.$1.setToday(_project, _key(2), true);
      await phone.$1.sendPreferences();
      mini
        ..take(phone.$2)
        ..take(mac.$2);
      // 同期では、好みの記録より先に、Macの依頼を受け取ったことの記録が届くことがある。
      await mac.$1.reload();
      expect(_picks(mac.$1), [0, 1]);
      expect(mac.$1.todayReplaced, isFalse);
      mac.$2.files[clientPreferencesPath] = mini.file;
      await mac.$1.reload();
      expect(_picks(mac.$1), [0, 2]);
      expect(mac.$1.todayReplaced, isTrue);
    });

    test('この端末で選んだものが外れたときだけ、替わったことを知らせる', () async {
      final mini = _Mini(), mac = await _device(), phone = await _device();
      await mac.$1.enablePreferenceSync(useVault: false);
      await phone.$1.enablePreferenceSync(useVault: true);
      await mac.$1.setToday(_project, _key(0), true);
      await mac.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      // 何も選んでいなかった端末と、増えただけの端末には知らせない。
      expect(phone.$1.todayReplaced, isFalse);
      await phone.$1.setToday(_project, _key(1), true);
      await phone.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(mac.$1.todayReplaced, isFalse);
      // 受け取ったままの選択を、ほかの端末がまた変えたときも知らせない（続きから変えただけ）。
      await phone.$1.setToday(_project, _key(0), false);
      await phone.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_picks(mac.$1), [1]);
      expect(mac.$1.todayReplaced, isFalse);

      // 知らないうちに別々に選んで、この端末で選んだものが外れたら知らせる。
      await mac.$1.setToday(_project, _key(2), true);
      await mac.$1.sendPreferences();
      await phone.$1.setToday(_project, _key(3), true);
      await phone.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_picks(mac.$1), [1, 3]);
      expect(mac.$1.takeTodayReplaced(), isTrue);
      expect(mac.$1.takeTodayReplaced(), isFalse);
      expect(phone.$1.todayReplaced, isFalse);
    });

    test('ほかの端末で選んだままなら、締めた後や、次の日に残った後に替わっても、知らせない', () async {
      for (final days in [0, -1]) {
        final (c, access) = await _device(
          withDayClose(
            {
              ...nextVault(_seeds),
              clientPreferencesPath: _file({
                'date': _day(days),
                'picks': [_pick(0), _pick(1)],
              }),
            },
            'DAY-01KAXQZ0000000000000000001',
            _day(days),
            null,
          ),
        );
        await c.enablePreferenceSync(useVault: true);
        await c.reload();
        expect(_both(c), '0・1 / ', reason: '$days');
        access.files[clientPreferencesPath] = _file({
          'date': hubToday(),
          'picks': [_pick(1)],
        }, at: _soon);
        await c.reload();
        expect(_both(c), '1 / ', reason: '$days');
        expect(c.todayReplaced, isFalse, reason: '$days');
      }
    });

    test('この端末で今日やると決めたものが、前の日の残りに戻ったときも知らせ、別のVaultには持ち越さない', () async {
      final yesterday = _file({
        'date': _day(-1),
        'picks': [_pick(0), _pick(1)],
      });
      final (c, access) = await _device({
        ...nextVault(_seeds),
        clientPreferencesPath: yesterday,
      });
      await c.enablePreferenceSync(useVault: true);
      expect(_both(c), ' / 0・1');
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      access.files[clientPreferencesPath] = _file({
        'date': hubToday(),
        'picks': [_pick(1, carried: 1)],
        'carry': [_pick(0, carried: 1)],
      }, at: _soon);
      await c.reload();
      expect(_both(c), '1 / 0');
      expect(c.todayReplaced, isTrue);
      await c.activate(const VaultLocation('vault', 'テスト'));
      expect(c.todayReplaced, isFalse);
    });

    test('日付が変わっただけでは送らず、続けると決めたときに、残りと一緒に送る', () async {
      final (first, access) = await _device();
      await first.enablePreferenceSync(useVault: false);
      await first.setToday(_project, _key(0), true);
      await first.setToday(_project, _key(1), true);
      await first.sendPreferences();
      expect(access.shared(), hasLength(1));
      access.rewriteToday({'date': _day(-1)});
      final (c, _) = await _device(null, access);
      expect(_carry(c), [0, 1]);
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));

      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      final (_, sent) = access.shared().last;
      expect(access.shared(), hasLength(2));
      expect(sent['value'], {
        'date': hubToday(),
        'picks': [_pick(0, carried: 1)],
        'carry': [_pick(1, carried: 1)],
      });
    });

    test('1日を締めたことは、選んだものが同じでも送り、ほかの端末でも「明日も」のまま次の日に残る', () async {
      final (c, access) = await _device(legacyToday());
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));
      await c.closeToday(hubToday(), keep: c.today.picks, drop: const []);
      await c.sendPreferences();
      expect(access.shared(), hasLength(2));
      expect(
        access.shared().last.$2['value'],
        access.shared().first.$2['value'],
      );
      // 締めを取り消したことも送る（「明日も」と答えたことにしない）。
      await c.reopenToday(null);
      await c.sendPreferences();
      expect(access.shared(), hasLength(3));

      final yesterday = {
        'date': _day(-1),
        'picks': [_pick(0), _pick(1, carried: 1)],
      };
      final files = {
        ...nextVault(_seeds),
        clientPreferencesPath: _file(yesterday),
      };
      // 締めていない日の残りは、続けるかを聞く。
      final (open, _) = await _device(files);
      await open.enablePreferenceSync(useVault: true);
      expect(_both(open), ' / 0・1');
      // 締めた日の残りは、もう「明日も」と答えてある。
      final (closed, closedAccess) = await _device(
        withDayClose(files, 'DAY-01KAXQZ0000000000000000001', _day(-1), null),
      );
      await closed.enablePreferenceSync(useVault: true);
      expect(_both(closed), '0・1 / ');
      expect([for (final p in closed.today.picks) p.carried], [1, 2]);
      // 開き直しても同じ。送り返しもしない。
      final (again, _) = await _device(null, closedAccess);
      expect(_both(again), '0・1 / ');
      await again.sendPreferences();
      expect(closedAccess.shared(), isEmpty);
    });

    test('締めたことを送る前に取り消したら、締めなかったのと同じになる', () async {
      for (final (unsent, both) in [(false, '1 / '), (true, '2 / 0')]) {
        final mini = _Mini(), files = nextVault(_seeds);
        final old = _file({
          'date': _day(-3),
          'picks': [_pick(0)],
        });
        files[clientPreferencesPath] = old;
        mini.groups.addAll(
          (jsonDecode(old)['groups'] as Map).cast<String, Object?>(),
        );
        final mac = await _device(files), phone = await _device(files);
        for (final (c, _) in [mac, phone]) {
          await c.enablePreferenceSync(useVault: true);
          expect(_both(c), ' / 0');
        }
        // スマートフォンで今日やることを選んだが、まだMacに届いていない。
        await phone.$1.setToday(_project, _key(1), true);
        await phone.$1.dropCarried(_key(0));
        // 締める前に選んで、まだ送っていないものがあれば、それは送る。
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (unsent) await mac.$1.setToday(_project, _key(2), true);
        final before = mac.$1.today, seen = _both(mac.$1);
        await mac.$1.closeToday(
          hubToday(),
          keep: [...before.picks, ...before.carry],
          drop: const [],
        );
        await mac.$1.reopenToday(before);
        expect(_both(mac.$1), seen);
        await mac.$1.sendPreferences();
        expect(mac.$2.shared(), hasLength(unsent ? 1 : 0));
        await phone.$1.sendPreferences();
        await mini.exchange([phone, mac]);
        for (final (c, _) in [mac, phone]) {
          expect(_both(c), both, reason: '$unsent');
        }
      }
    });

    for (final (name, send)
        in <(String, Future<void> Function(HubController, _Access))>[
          ('もう送っていた', (c, _) => c.sendPreferences()),
          (
            '送っている途中だった',
            (c, access) async {
              final hold = access.hold = Completer<void>();
              unawaited(c.sendPreferences());
              while (access.before == null) {
                await Future<void>.delayed(Duration.zero);
              }
              access.hold = null;
              // 取り消した後に、書き終える。
              Timer(const Duration(milliseconds: 50), hold.complete);
            },
          ),
          (
            '送れたか分からなかった',
            (c, access) async {
              access.unsure = true;
              await c.sendPreferences();
              access.unsure = false;
            },
          ),
        ]) {
      test('締めたことを$nameら、取り消したことも、いまの日時で送る', () async {
        final (c, access) = await _device({
          ...nextVault(_seeds),
          clientPreferencesPath: _file({
            'date': _day(-3),
            'picks': [_pick(0)],
          }),
        });
        await c.enablePreferenceSync(useVault: true);
        final before = c.today;
        await c.closeToday(hubToday(), keep: before.carry, drop: const []);
        await send(c, access);
        await c.reopenToday(before);
        await c.sendPreferences();
        await c.sendPreferences();
        expect(access.shared(), hasLength(2));
        final [closed, opened] = [
          for (final (_, sent) in access.shared())
            DateTime.parse(sent['updated_at'] as String),
        ];
        expect(opened.isAfter(closed), isTrue);
        expect(access.shared().last.$2['value']['picks'], isEmpty);
      });
    }

    test('締めた後に、ほかの端末で選び直した選択を受け取っていたら、締めを取り消しても、締める前の選択に戻さない', () async {
      final mini = _Mini(), mac = await _device(), phone = await _device();
      await mac.$1.enablePreferenceSync(useVault: false);
      await phone.$1.enablePreferenceSync(useVault: true);
      await mac.$1.setToday(_project, _key(0), true);
      await mac.$1.setToday(_project, _key(1), true);
      await mac.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      await phone.$1.setToday(_project, _key(0), false);
      await phone.$1.setToday(_project, _key(2), true);
      await phone.$1.sendPreferences();
      // スマホで選び直したことを知らずに、Macで締める。
      final before = mac.$1.today;
      await mac.$1.closeToday(hubToday(), keep: before.picks, drop: const []);
      await mac.$1.sendPreferences();
      await mini.exchange([phone, mac]);
      expect(_picks(mac.$1), [1, 2]);

      await mac.$1.reopenToday(before);
      expect(_picks(mac.$1), [1, 2]);
      await mac.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_picks(phone.$1), [1, 2]);

      // 受け取っていなければ、締める前に戻す。
      final now = mac.$1.today;
      await mac.$1.closeToday(
        hubToday(),
        keep: now.picks.take(1),
        drop: now.picks.skip(1),
      );
      expect(_picks(mac.$1), [1]);
      await mac.$1.reopenToday(now);
      expect(_picks(mac.$1), [1, 2]);
    });

    test('「今日」で足したばかりのものも、ほかの端末で同じ行になる', () async {
      final (mac, macAccess) = await _device();
      await mac.enablePreferenceSync(useVault: false);
      final added = await mac.requestActions(unassignedScope, [_seeds[1].text]),
          request = added.last.requestId;
      await mac.addToday(request, _seeds[1].text);
      await mac.sendPreferences();
      final (_, sent) = macAccess.shared().single;
      expect((sent['value']['picks'] as List).single, {
        'project_id': unassignedScope,
        'item_key': digest(request),
        'text': _seeds[1].text,
      });
      // Mac miniが受け取って一覧に載せた後のVaultを、ほかの端末で開く。
      final files = {
        for (final MapEntry(:key, :value) in nextVault(_seeds).entries)
          key: key.endsWith('_${seedInput(1)}.md')
              ? value.replaceFirst(
                  RegExp(r'^source_event_id: .*$', multiLine: true),
                  'source_event_id: $request',
                )
              : value,
        clientPreferencesPath: _file(
          (sent['value'] as Map).cast<String, Object?>(),
        ),
      };
      final (phone, _) = await _device(files);
      await phone.enablePreferenceSync(useVault: true);
      expect(_picks(phone), [1]);
      expect(phone.today.picks.single.projectId, _project);
      expect(phone.today.picks.single.input, seedInput(1));

      // まだ受け取られていない間は、足したばかりの行として出す。
      final (early, _) = await _device({
        ...nextVault(_seeds),
        clientPreferencesPath: files[clientPreferencesPath]!,
        'Input/$request.md': macAccess.requests[request]!,
      });
      await early.enablePreferenceSync(useVault: true);
      final pick = early.today.picks.single;
      expect(pick.request, request);
      expect(todayEntry(early.repository!, pick).adding, isTrue);
    });

    test('選んだやることの文を編集して行が替わったら、いまの行を送り直す。ほかの端末の後の変更には負ける', () async {
      final mini = _Mini();
      final (c, access) = await _device();
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      await mini.exchange([(c, access)]);
      final before = DateTime.parse(
        (mini.groups[todayAllGroup]! as Map)['updated_at'] as String,
      );
      const edited = [Seed('会場の見積もりを2社に頼む'), ..._rest];
      access.files = {...nextVault(edited), clientPreferencesPath: mini.file};
      await c.reload();
      expect(c.today.picks.single.itemKey, seedKey(edited, 0));
      await c.sendPreferences();
      expect(access.shared(), hasLength(2));
      final (_, sent) = access.shared().last;
      expect((sent['value']['picks'] as List).single['text'], edited[0].text);
      expect(
        DateTime.parse(sent['updated_at'] as String).difference(before),
        const Duration(milliseconds: 1),
      );
      // もう一度読み直しても、送り直さない。
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), hasLength(2));
      // そろえていなければ、何も送らない。
      final (alone, aloneAccess) = await _device();
      await alone.setToday(_project, _key(0), true);
      aloneAccess.files = nextVault(edited);
      await alone.reload();
      expect(alone.today.picks.single.itemKey, seedKey(edited, 0));
      expect(aloneAccess.requests, isEmpty);
    });

    test('行が替わったことと、ほかの端末での選択が行き違っても、両方の端末でいまの行になる', () async {
      // 移した行は、新しい入力になり、すぐ前の行のキーだけを覚えている。前の行は一覧からなくなる。
      List<Seed> moved(List<Seed> from, int index, String scope) => [
        for (final (i, s) in from.indexed)
          i == index ? const Seed('AIの作業の次の一手', kind: SeedKind.summary) : s,
        Seed(
          from[index].text,
          project: scope,
          marks: {
            'action': {
              'from': {
                'input_id': seedInput(index),
                'text': from[index].text,
                'key': seedKey(from, index),
              },
            },
          },
        ),
      ];
      const edited = [Seed('会場の見積もりを2社に頼む'), ..._rest];
      final once = moved(_seeds, 0, unassignedScope),
          twice = moved(once, 4, _project);
      for (final (name, steps, index) in [
        ('文を編集した', [edited], 0),
        ('別の置き場へ移した', [once], 4),
        ('続けて2回移した', [once, twice], 5),
      ]) {
        final mini = _Mini(), mac = await _device(), phone = await _device();
        await mac.$1.enablePreferenceSync(useVault: false);
        await phone.$1.enablePreferenceSync(useVault: true);
        await mac.$1.setToday(_project, _key(0), true);
        await mac.$1.sendPreferences();
        await mini.exchange([mac, phone]);
        expect(_picks(phone.$1), [0], reason: name);
        // Macの一覧だけが先に新しくなり、いまの行を送り直す。
        for (final seeds in steps) {
          mac.$2.files = {
            ...nextVault(seeds),
            clientPreferencesPath: mini.file,
          };
          await mac.$1.reload();
        }
        await mac.$1.sendPreferences();
        expect(mac.$2.shared(), hasLength(2), reason: name);
        // それを知らない端末で、もう1つ選ぶ。
        await phone.$1.setToday(_project, _key(1), true);
        await phone.$1.sendPreferences();
        // 新しい一覧と、記録が、どちらの端末にも届く。
        phone.$2.files = nextVault(steps.last);
        await mini.exchange([mac, phone]);
        await mac.$1.sendPreferences();
        await phone.$1.sendPreferences();
        await mini.exchange([mac, phone]);
        for (final (c, _) in [mac, phone]) {
          expect(
            [for (final p in c.today.picks) p.itemKey],
            [seedKey(steps.last, index), _key(1)],
            reason: name,
          );
          expect(c.todayReplaced, isFalse, reason: name);
        }
        // 落ち着いたら、もう送り合わない。
        int sent() => mac.$2.shared().length + phone.$2.shared().length;
        final settled = sent();
        for (final (c, _) in [mac, phone]) {
          await c.sendPreferences();
        }
        await mini.exchange([mac, phone]);
        for (final (c, _) in [mac, phone]) {
          await c.sendPreferences();
        }
        expect(sent(), settled, reason: name);
      }
    });

    test('選択を選び直していない操作は、まだ知らないほかの端末の選択に勝たない', () async {
      final leftover = {
            'date': _day(-1),
            'picks': [_pick(0), _pick(1)],
          },
          chosen = {
            'date': hubToday(),
            'picks': [_pick(0)],
          };
      Future<void> close(HubController c) =>
          c.closeToday(hubToday(), keep: c.today.picks, drop: c.today.carry);
      for (final (name, start, act) in [
        ('残りを1つ外す', leftover, (HubController c) => c.dropCarried(_key(0))),
        ('残りをすべて外す', leftover, (HubController c) => c.clearCarried()),
        ('選ばないまま1日を締める', leftover, close),
        ('選んだまま1日を締める', chosen, close),
      ]) {
        for (final late in [true, false]) {
          final reason = '$name（${late ? '後' : '先'}に届く）',
              file = _file(start),
              mini = _Mini()
                ..groups.addAll(
                  (jsonDecode(file)['groups'] as Map).cast<String, Object?>(),
                ),
              files = {...nextVault(_seeds), clientPreferencesPath: file},
              mac = await _device(files),
              phone = await _device(files);
          for (final (c, _) in [mac, phone]) {
            await c.enablePreferenceSync(useVault: true);
          }
          await mac.$1.setToday(_project, _key(2), true);
          await mac.$1.sendPreferences();
          final picks = _picks(mac.$1);
          expect(picks, contains(2), reason: reason);
          // Macで選んだことを知らない端末で、その後に片付ける。
          await act(phone.$1);
          await phone.$1.sendPreferences();
          expect(phone.$2.shared(), hasLength(1), reason: reason);
          await mini.exchange(late ? [mac, phone] : [phone, mac]);
          for (final (c, _) in [mac, phone]) {
            expect(_picks(c), picks, reason: reason);
            expect(c.todayReplaced, isFalse, reason: reason);
          }
        }
      }
      // ほかの端末が何も変えていなければ、片付けたことも伝わる。
      final mini = _Mini(), file = _file(leftover);
      mini.groups.addAll(
        (jsonDecode(file)['groups'] as Map).cast<String, Object?>(),
      );
      final files = {...nextVault(_seeds), clientPreferencesPath: file},
          mac = await _device(files),
          phone = await _device(files);
      for (final (c, _) in [mac, phone]) {
        await c.enablePreferenceSync(useVault: true);
      }
      await phone.$1.dropCarried(_key(0));
      await phone.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_both(mac.$1), ' / 1');
    });

    test('時計の進んだ端末でも、ほかの端末がその後に選んだものを取り込む', () async {
      final mini = _Mini(), phone = await _device();
      await phone.$1.enablePreferenceSync(useVault: true);
      final (first, access) = await _device();
      await first.enablePreferenceSync(useVault: false);
      await first.setToday(_project, _key(0), true);
      access.ahead(const Duration(minutes: 5));
      final mac = await _device(null, access);
      await mac.$1.sendPreferences();
      expect(
        DateTime.parse(mac.$2.shared().single.$2['updated_at'] as String)
            .isAfter(DateTime.now().toUtc().add(const Duration(minutes: 4))),
        isTrue,
      );
      mini.take(mac.$2);
      await mini.exchange([phone]);
      expect(_picks(phone.$1), [0]);
      await phone.$1.setToday(_project, _key(0), false);
      await phone.$1.setToday(_project, _key(1), true);
      await phone.$1.sendPreferences();
      // Macには、その後の記録だけが届く。
      await mini.exchange([phone, mac]);
      expect(_picks(mac.$1), [1]);
      // まだ受け取られていない変更は、時計が進んでいても消さない。
      await mac.$1.setToday(_project, _key(2), true);
      await mac.$1.reload();
      expect(_picks(mac.$1), [1, 2]);
    });

    test('締めた日に、後から足したものも、次の日に確かめずに残る', () async {
      Map<String, String> closed(String on) => withDayClose(
        nextVault(_seeds),
        'DAY-01KAXQZ0000000000000000001',
        on,
        null,
      );
      final (c, access) = await _device(closed(hubToday()));
      await c.setToday(_project, _key(0), true);
      expect(c.today.keep, {_key(0)});
      access
        ..files = closed(_day(-1))
        ..rewriteToday({'date': _day(-1)});
      final (next, _) = await _device(null, access);
      expect(_both(next), '0 / ');
      // 締めていない日は、次の日に確かめる。
      final (open, openAccess) = await _device();
      await open.setToday(_project, _key(0), true);
      expect(open.today.keep, isEmpty);
      openAccess.rewriteToday({'date': _day(-1)});
      final (asked, _) = await _device(null, openAccess);
      expect(_both(asked), ' / 0');
    });
  });

  group('そろえ始める', () {
    test('この端末で選んでいれば送り、選んでいなければ、ほかの端末の選択を空で消さない', () async {
      final (chosen, chosenAccess) = await _device();
      await chosen.setToday(_project, _key(0), true);
      expect(chosenAccess.requests, isEmpty);
      await chosen.enablePreferenceSync(useVault: false);
      expect(chosenAccess.shared(), hasLength(1));

      final files = {
        ...nextVault(_seeds),
        clientPreferencesPath: _file({
          'date': hubToday(),
          'picks': [_pick(2)],
        }),
      };
      for (final useVault in [true, false]) {
        final (c, access) = await _device(files);
        await c.enablePreferenceSync(useVault: useVault);
        expect(_picks(c), [2], reason: '$useVault');
        expect(access.shared(), isEmpty);
        expect(c.todayReplaced, isFalse);
      }
      // 選んであるときは、選んだとおりにする。
      for (final useVault in [true, false]) {
        final (c, access) = await _device(files);
        await c.setToday(_project, _key(0), true);
        await c.enablePreferenceSync(useVault: useVault);
        expect(_picks(c), useVault ? [2] : [0]);
        expect(access.shared(), hasLength(useVault ? 0 : 1));
        // 本人が選んでそろえたので、替わったことは知らせない。
        expect(c.todayReplaced, isFalse);
      }
    });

    test('まだ決めていないものは送らず、Vaultにあれば、どちらを選んでも取り込む', () async {
      // Vaultにまだ何もなくても送らない（ほかの端末で決めたものが、まだ届いていないだけかもしれない）。
      final (fresh, freshAccess) = await _device();
      expect(
        '${await fresh.preferencePlan(useVault: false)}',
        '${(sent: [], over: [], taken: [], replaced: [])}',
      );
      await fresh.enablePreferenceSync(useVault: false);
      expect(freshAccess.requests, isEmpty);
      // 後から届いたら、取り込む。
      freshAccess.files = {
        ...nextVault(_seeds),
        clientPreferencesPath: _file({
          'date': hubToday(),
          'picks': [_pick(2)],
        }, others: _elsewhere),
      };
      await fresh.reload();
      expect(fresh.pinnedProjectIds, [_project]);
      expect(fresh.basket.maxChars, 30000);
      expect(_picks(fresh), [2]);

      for (final useVault in [true, false]) {
        final (c, access) = await _device(freshAccess.files);
        await c.setToday(_project, _key(0), true);
        await c.enablePreferenceSync(useVault: useVault);
        expect(c.pinnedProjectIds, [_project], reason: '$useVault');
        expect((await c.templates.list()).single.name, '週のまとめ');
        expect(c.basket.maxChars, 30000);
        // この端末で決めたのは今日やることだけなので、送るのも、選べるのも、それだけ。
        expect(_picks(c), useVault ? [2] : [0]);
        expect(access.requests, hasLength(useVault ? 0 : 1));
      }

      // この端末で決めたものは、Vaultになければ、どちらでも送る。
      for (final useVault in [true, false]) {
        final (c, access) = await _device();
        await c.setPinned(_project, true);
        await c.setBasketLimit(30000);
        await c.enablePreferenceSync(useVault: useVault);
        expect(
          {for (final d in access.sent) ...?preferenceGroupsOf(d.body)},
          {'pins', 'basket'},
        );
      }
    });

    test('Vaultにある選択が前の日のものなら、どちらを選んでも、この端末で今日選んだ選択を送る', () async {
      final files = {
        ...nextVault(_seeds),
        clientPreferencesPath: _file({
          'date': _day(-1),
          'picks': [_pick(2)],
        }),
      };
      for (final useVault in [true, false]) {
        final (c, access) = await _device(files);
        await c.setToday(_project, _key(0), true);
        await c.enablePreferenceSync(useVault: useVault);
        expect(_both(c), '0 / ', reason: '$useVault');
        expect(access.shared(), hasLength(1));
      }
      // 今日はまだ選んでいなければ、前の日の残りを取り込む。
      final (c, access) = await _device(files);
      await c.enablePreferenceSync(useVault: false);
      expect(_both(c), ' / 2');
      expect(access.shared(), isEmpty);
    });

    test('そろえ始める途中に読み直しが重なっても、この端末の好みを、Vaultにあるもので上書きしない', () async {
      final (c, access) = await _device({
        ...nextVault(_seeds),
        clientPreferencesPath: _file(
          {
            'date': hubToday(),
            'picks': [_pick(2), _pick(3)],
          },
          others: {
            'pins': {'ids': <String>[]},
            'templates': _elsewhere['templates']!,
          },
        ),
      });
      await c.setPinned(_project, true);
      await c.setToday(_project, _key(0), true);
      // 先に始めた読み直しが、ひな形を取り込んでいる間に終わる。
      access
        ..delay = const Duration(milliseconds: 10)
        ..holdTemplates = Completer();
      final reading = c.reload(),
          enabling = c.enablePreferenceSync(useVault: false);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      access.holdTemplates!.complete();
      await (reading, enabling).wait;
      expect(c.pinnedProjectIds, [_project]);
      expect(_picks(c), [0]);
      await c.sendPreferences();
      expect(access.shared('pins').single.$2['value'], {
        'ids': [_project],
      });
      expect(access.shared().single.$2['value']['picks'], [_pick(0)]);
    });

    test('前の日の残りだけがある端末でそろえ始めても、空の選択は送らない', () async {
      final (first, access) = await _device();
      await first.setToday(_project, _key(0), true);
      access.rewriteToday({'date': _day(-1)});
      final (c, _) = await _device(null, access);
      expect(_both(c), ' / 0');
      await c.enablePreferenceSync(useVault: false);
      expect(access.shared(), isEmpty);
      expect(_both(c), ' / 0');
    });

    // いま決めたものか。
    bool fresh(HubController c) =>
        DateTime.now().difference(c.today.chosenAt!) <
        const Duration(minutes: 1);

    // そろえ始めるとき（どちらを選んでも）と、そろえ始めた後に、本体やアプリがはじめて今日やることに対応したとき。
    const ways = ['この端末', 'Vault', '読み込み'];
    // Vaultに[vault]があるときに、[mine]の残った端末を開き、[way]でそろえる。取り込むか（[taken]）を、始める前に示すことも確かめる。
    Future<(HubController, _Access)> sync(
      String way,
      TodayFocus mine,
      Map<String, String> vault, {
      required bool taken,
      required bool replaced,
      required String reason,
    }) async {
      final access = _Access(vault)..leave(mine, syncing: way == '読み込み');
      final (c, _) = await _device(null, access);
      if (way != '読み込み') {
        final useVault = way == 'Vault',
            plan = await c.preferencePlan(useVault: useVault);
        expect(
          (
            plan.sent.contains(todayGroup),
            plan.taken.contains(todayGroup),
            plan.replaced.contains(todayGroup),
          ),
          (!taken, taken, replaced),
          reason: reason,
        );
        await c.enablePreferenceSync(useVault: useVault);
      }
      // 替わるのを見ていないときだけ知らせる。
      expect(c.todayReplaced, replaced && way == '読み込み', reason: reason);
      await c.sendPreferences();
      // もう一度読み直しても、送り直さない。
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), hasLength(taken ? 0 : 1), reason: reason);
      return (c, access);
    }

    test('後の日に決めた選択を残し、同じ日なら、選んだとおりにする', () async {
      final again = _left(0, -5, opened: [-2]);
      for (final (name, mine, on) in [
        ('何日か開かず、その後は答えずに開いた', _left(0, -6, opened: [-2, -1]), -6),
        ('「明日も」と残してから、開かなかった', _left(0, -5, keep: true), -5),
        ('「今日もやる」と続けた', again.add(again.carry.single).decided(_on(-2)), -2),
        ('昨日選んだ', _left(0, -1), -1),
        ('前の版で選び、毎日開いた', _left(0, -3, opened: [-2, -1], old: true), -3),
      ]) {
        for (final days in [on - 1, on, on + 1]) {
          for (final way in ways) {
            final reason = '$name・$days日・$way',
                taken = days > on || days == on && way != 'この端末',
                file = _file({
                  'date': _day(days),
                  'picks': [_pick(2)],
                });
            final (c, access) = await sync(
              way,
              mine,
              {...nextVault(_seeds), clientPreferencesPath: file},
              taken: taken,
              replaced: taken,
              reason: reason,
            );
            if (taken) {
              expect(_both(c), days == 0 ? '2 / ' : ' / 2', reason: reason);
              continue;
            }
            expect(_both(c), ' / 0', reason: reason);
            // 決めた日時のまま送る（まだ届いていない、ほかの端末で後から決めた選択には負ける）。
            expect(
              DateTime.parse(access.shared().single.$2['updated_at'] as String),
              days == on
                  ? _on(days).add(const Duration(milliseconds: 1))
                  : mine.chosenAt,
              reason: reason,
            );
          }
        }
      }
    });

    test('ほかの端末が送った日でなく、決めた日時で比べる', () async {
      for (final (name, value, at, taken) in [
        (
          '残りを、昨日1つ外しただけのもの',
          {
            'date': _day(-1),
            'picks': <Object?>[],
            'carry': [_pick(2, carried: 2)],
          },
          _on(-3).add(const Duration(milliseconds: 1)),
          false,
        ),
        (
          '同じ日の、後に決めたもの',
          {
            'date': _day(-2),
            'picks': [_pick(2)],
          },
          _on(-2, 18),
          true,
        ),
        (
          '同じ日の、先に決めたもの',
          {
            'date': _day(-2),
            'picks': [_pick(2)],
          },
          _on(-2, 6),
          false,
        ),
      ]) {
        final (c, _) = await sync(
          '読み込み',
          _left(0, -2),
          {...nextVault(_seeds), clientPreferencesPath: _file(value, at: at)},
          taken: taken,
          replaced: taken,
          reason: name,
        );
        expect(_both(c), taken ? ' / 2' : ' / 0', reason: name);
      }
    });

    test('やめてから始め直しても、受け取った選択は、ほかの端末で決めた日時で比べる', () async {
      // 6日前に選び、昨日1つ外した残り。
      final (c, access) = await _device({
        ...nextVault(_seeds),
        clientPreferencesPath: _file({
          'date': _day(-1),
          'picks': <Object?>[],
          'carry': [_pick(0, carried: 1)],
        }, at: _on(-6)),
      });
      await c.enablePreferenceSync(useVault: true);
      expect(_both(c), ' / 0');
      await c.disablePreferenceSync();
      access.files[clientPreferencesPath] = _file({
        'date': _day(-4),
        'picks': [_pick(2)],
      });
      await c.reload();
      await c.enablePreferenceSync(useVault: false);
      expect(_both(c), ' / 2');
      expect(access.shared(), isEmpty);
    });

    test('片付いたものしか残っていない選択で、残っている選択を消さない', () async {
      // 0番の行は、もう片付いている。
      final request = 'REQ-${'c' * 32}',
          files =
              nextVault([
                for (final (i, s) in _seeds.indexed)
                  i > 0
                      ? s
                      : Seed(
                          s.text,
                          marks: {
                            'resolution': {
                              'id': 'RES-01M9${'1'.padLeft(22, '0')}',
                              'at': '2026-12-01T00:00:00Z',
                            },
                          },
                        ),
              ]).map(
                (path, raw) => MapEntry(
                  path,
                  path.endsWith('_${seedInput(0)}.md')
                      ? raw.replaceFirst(
                          RegExp(r'^source_event_id: .*$', multiLine: true),
                          'source_event_id: $request',
                        )
                      : raw,
                ),
              );
      for (final way in ways) {
        // この端末のほう。昨日の残りを見てから片付けた（その日のうちは、残りの記録にある）。
        final (c, _) = await sync(
          way,
          _left(0, -1, opened: [0]),
          {
            ...files,
            clientPreferencesPath: _file({
              'date': _day(-3),
              'picks': [_pick(2)],
            }),
          },
          taken: true,
          replaced: false,
          reason: way,
        );
        expect(_both(c), ' / 2', reason: way);
        // ほかの端末のほう。後の日に決めたが、どれも片付いたか、空にした。本人が選んだときだけ替える。
        for (final picks in [
          [_pick(0)],
          // 「今日」の画面で足して選んだもの（足した依頼から作った、仮のキーのまま）。
          [
            {..._pick(0), 'item_key': digest(request)},
          ],
          <Object?>[],
        ]) {
          final (c, _) = await sync(
            way,
            _left(2, -2),
            {
              ...files,
              clientPreferencesPath: _file({'date': _day(-1), 'picks': picks}),
            },
            taken: way == 'Vault',
            replaced: way == 'Vault',
            reason: '$way・$picks',
          );
          expect(_both(c), way == 'Vault' ? ' / ' : ' / 2', reason: way);
        }
      }
    });

    test('2台がそれぞれそろえ始めても、届いた順に関わらず、後から決めた選択になる', () async {
      for (final (mac, phone, known, both) in [
        // Vaultには、もっと前の選択がある。
        (_left(0, -2), _left(1, -1), -4, ' / 1'),
        (_left(0, -1, keep: true), _left(1, 0), -4, '1 / '),
        // まだ何もない。
        (_left(0, -1, keep: true), _left(1, 0), null, '1 / '),
      ]) {
        for (final late in [true, false]) {
          final mini = _Mini(), files = nextVault(_seeds);
          if (known != null) {
            final file = _file({
              'date': _day(known),
              'picks': [_pick(3)],
            });
            files[clientPreferencesPath] = file;
            mini.groups.addAll(
              (jsonDecode(file)['groups'] as Map).cast<String, Object?>(),
            );
          }
          final devices = [
            for (final focus in [mac, phone])
              await _device(null, _Access(files)..leave(focus)),
          ];
          for (final (c, _) in devices) {
            await c.enablePreferenceSync(useVault: false);
          }
          await mini.exchange(late ? devices : devices.reversed.toList());
          for (final (c, _) in devices) {
            expect(_both(c), both, reason: '$both・$late');
          }
        }
      }
    });

    test('締めを取り消すと、決めた日時も戻る。締めた後に選んだものが残れば、選んだ日時のまま', () async {
      for (final (mine, added, both) in [
        (_left(0, -5), null, ' / 0'),
        (_left(0, -5, keep: true), null, ' / 0'),
        (_left(0, -5, keep: true), 1, '1 / 0'),
        (_left(0, -5), 1, '1 / 0'),
      ]) {
        final (c, _) = await _device(
          null,
          _Access(nextVault(_seeds))..leave(mine),
        );
        final before = c.today;
        await c.closeToday(
          hubToday(),
          keep: [...before.picks, ...before.carry],
          drop: const [],
        );
        expect((_both(c), fresh(c)), ('0 / ', true));
        if (added != null) await c.setToday(_project, _key(added), true);
        final at = c.today.chosenAt;
        await c.reopenToday(before);
        expect(_both(c), both);
        expect(c.today.chosenAt, added == null ? _on(-5) : at, reason: both);
      }
    });

    test('決めた日時は、選んだときと「明日も」と残したときに新しくし、残りを外しただけでは変えない', () async {
      final left = TodayFocus(
        date: _day(-3),
        picks: [
          for (final i in [0, 1]) TodayPick(_project, _key(i), _seeds[i].text),
        ],
      ).decided(_on(-3));
      final (c, access) = await _device(
        null,
        _Access(nextVault(_seeds))..leave(left),
      );
      expect((_both(c), c.today.chosenAt), (' / 0・1', _on(-3)));
      await c.dropCarried(_key(1));
      expect((_both(c), c.today.chosenAt), (' / 0', _on(-3)));
      await c.setToday(_project, _key(0), true);
      expect(fresh(c), isTrue);
      // 開き直しても残る。
      final at = c.today.chosenAt;
      final (again, _) = await _device(null, access);
      expect(again.today.chosenAt, at);

      final (closing, _) = await _device(
        null,
        _Access(nextVault(_seeds))..leave(_left(0, -3, keep: true)),
      );
      expect((_both(closing), closing.today.chosenAt), (' / 0', _on(-3)));
      await closing.closeToday(
        hubToday(),
        keep: closing.today.carry,
        drop: const [],
      );
      expect(fresh(closing), isTrue);
    });

    test('対応前の本体ではこの端末だけに残し、対応した後に送る', () async {
      final (c, access) = await _device(_before(nextVault(_seeds)));
      expect(c.preferenceSyncGroups, ['pins', 'templates', 'basket']);
      expect(c.todaySyncSupported, isFalse);
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      expect(_picks(c), [0]);
      expect(access.requests, isEmpty);
      access.files = nextVault(_seeds);
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));
    });

    test('そろえていなければ、何も送らない', () async {
      final (c, access) = await _device({
        ...nextVault(_seeds),
        clientPreferencesPath: _file({
          'date': hubToday(),
          'picks': [_pick(2)],
        }),
      });
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      await c.reload();
      expect(_picks(c), [0]);
      expect(access.requests, isEmpty);
    });

    test('端末に保存できなかった選択は、送らない', () async {
      final (c, access) = await _device();
      await c.enablePreferenceSync(useVault: false);
      access.stuck = true;
      await expectLater(
        c.setToday(_project, _key(0), true),
        throwsA(isA<StateError>()),
      );
      access.stuck = false;
      expect(c.today.isEmpty, isTrue);
      await c.sendPreferences();
      expect(access.shared(), isEmpty);
    });
  });

  test('別のVaultへ移る前に、変えたばかりのものを送る', () async {
    final (c, access) = await _device();
    await c.enablePreferenceSync(useVault: false);
    await c.setToday(_project, _key(0), true);
    expect(access.shared(), isEmpty);
    await c.activate(const VaultLocation('vault', 'テスト'));
    expect(access.shared(), hasLength(1));
  });

  test('送っている間にそろえるのをやめたら、残りのまとまりは送らない', () async {
    final (c, access) = await _device();
    await c.setBasketLimit(30000);
    await c.setToday(_project, _key(0), true);
    access.hold = Completer();
    final enabling = c.enablePreferenceSync(useVault: false);
    await pumpEventQueue();
    await c.disablePreferenceSync();
    access.hold!.complete();
    await enabling;
    expect(c.preferenceSyncEnabled, isFalse);
    // もう書き始めていた1件だけ。
    expect(access.requests, hasLength(1));
    expect(access.shared(), isEmpty);
  });

  test('アプリが自動で送った依頼のために、コピーを断らない', () async {
    final (c, access) = await _device(fixtureFiles());
    final rows = [
      for (final i in c.repository!.projects[_project]!.nowItems)
        if (!i.resolved) i.key,
    ];
    await c.enablePreferenceSync(useVault: false);
    await c.reload();
    await c.setToday(_project, rows[0], true);
    await c.sendPreferences();
    expect(access.shared(), hasLength(1));
    expect(await c.context(_project), isNotEmpty);
    // 確かめている間に送っても同じ。
    await c.setToday(_project, rows[1], true);
    access.delay = const Duration(milliseconds: 20);
    final copied = c.context(_project);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await c.sendPreferences();
    expect(access.shared(), hasLength(2));
    expect(await copied, isNotEmpty);
    // ほかの依頼が増えていれば、これまでどおり、表示を新しくして確かめてもらう。
    access.delay = Duration.zero;
    final (other, elsewhere) = await _device();
    await other.requestActions(unassignedScope, ['client-preferencesを調べる']);
    final MapEntry(key: id, value: raw) = elsewhere.requests.entries.single;
    access.files = {...access.files, 'Input/$id.md': raw};
    await expectLater(
      c.context(_project),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Vaultに変更がありました'),
        ),
      ),
    );
    expect(await c.context(_project), isNotEmpty);
  });

  test('続けて送った依頼は、反映待ちでは1件に数える', () async {
    final (c, access) = await _device();
    await c.setBasketLimit(30000);
    await c.enablePreferenceSync(useVault: false);
    await c.reload();
    final others = c.reflection.waiting.length;
    expect(others, 1);
    for (final i in [0, 1, 2]) {
      await c.setToday(_project, _key(i), true);
      await c.sendPreferences();
    }
    await c.reload();
    expect(access.shared(), hasLength(3));
    expect(c.repository!.intake.where((s) => s.state == 'waiting').length, 4);
    final waiting = c.reflection.waiting;
    expect(waiting, hasLength(others + 1));
    // 残すのは、最後に送ったもの。
    expect(
      waiting.where((s) => s.title.contains('今日やること')).single.id,
      access.shared().last.$1,
    );
    expect(sentRequests(c.repository!), hasLength(others + 1));
    // 断られたものは、後から送ったものがあっても残す。
    access.refuse(access.shared().first.$1);
    await c.reload();
    expect(sentRequests(c.repository!), hasLength(others + 2));
    expect(c.reflection.waiting, hasLength(others + 1));
    expect(c.reflection.refused.single.id, access.shared().first.$1);
  });

  test('続けて送ったものを取り消すと、見えていなかった前のものも一緒に取り消し、ほかのまとまりは残す', () async {
    final (c, access) = await _device();
    await c.setBasketLimit(30000);
    await c.enablePreferenceSync(useVault: false);
    for (final i in [0, 1, 2]) {
      await c.setToday(_project, _key(i), true);
      await c.sendPreferences();
    }
    await c.reload();
    final last = c.reflection.waiting.firstWhere(
      (s) => s.title.contains('今日やること'),
    );
    await c.withdrawRequest(last.id);
    expect(access.shared(), isEmpty);
    expect(access.shared('basket'), hasLength(1));
    expect(
      [for (final s in c.reflection.waiting) s.title],
      ['好みをほかの端末とそろえる（文脈かごの上限）'],
    );
    // 選んだものは、この端末に残る。
    expect(_picks(c), [0, 1, 2]);
  });

  test('続けて送ったものを取り消す途中で返事が切れたら、残りには触らず、もう一度取り消せる', () async {
    final (c, access) = await _device();
    await c.enablePreferenceSync(useVault: false);
    for (final i in [0, 1, 2]) {
      await c.setToday(_project, _key(i), true);
      await c.sendPreferences();
    }
    await c.reload();
    final last = access.shared().last.$1;
    access.loseReply = true;
    await expectLater(
      c.withdrawRequest(last),
      throwsA(isA<WithdrawUnsureError>()),
    );
    // 前のものだけが先に消えても、いまの選択は、ほかの端末と食い違わない。
    expect(access.shared(), hasLength(2));
    expect(access.shared().last.$1, last);
    access
      ..loseReply = false
      ..unsure = false;
    await c.reload();
    expect(c.reflection.waiting.any((s) => s.id == last), isTrue);
    await c.withdrawRequest(last);
    expect(access.shared(), isEmpty);
    await c.sendPreferences();
    expect(access.shared(), isEmpty);
    expect(_picks(c), [0, 1, 2]);
  });

  group('途中で止まった依頼', () {
    const mine = '帰りに牛乳を買う';
    Future<HubController> stopping(_Access access) async {
      final (c, _) = await _device(null, access);
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      // アプリを隠したときの送信。
      await c.flushPreferences();
      expect(access.shared(), hasLength(1));
      return c;
    }

    test('書く前に止まったら、次に開いたときに本人の操作を止めず、新しい操作として1度だけ送り直す', () async {
      final first = _Access(nextVault(_seeds));
      await stopping(first);
      final access = first.stopped(first.before!);
      expect(access.requests, isEmpty);
      final (c, _) = await _device(null, access);
      expect(c.pending, isEmpty);
      await c.requestActions(unassignedScope, [mine]);
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));
      expect(access.shared().single.$1, isNot(first.shared().single.$1));
      expect(access.shared().single.$2['value'], {
        'date': hubToday(),
        'picks': [_pick(0)],
      });
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));
    });

    test('書いた後に止まったら、次に開いたときに同じ操作として確かめ、重ねて送らない', () async {
      final first = _Access(nextVault(_seeds));
      await stopping(first);
      final access = first.stopped(first.after!), id = first.shared().single.$1;
      final (c, _) = await _device(null, access);
      expect(c.pending, isEmpty);
      await c.requestActions(unassignedScope, [mine]);
      await c.sendPreferences();
      expect([for (final (id, _) in access.shared()) id], [id]);
      expect(c.preferenceNotice, isNull);
    });

    test('確かめられない間は「反映待ち」に出すが、本人の操作は止めず、確かめられたら自分で片付ける', () async {
      final first = _Access(nextVault(_seeds));
      await stopping(first);
      final access = first.stopped(first.after!)..unsure = true;
      final (c, _) = await _device(null, access);
      expect(c.pending.single.missing, isFalse);
      expect(c.unconfirmed, isEmpty);
      await c.sendPreferences();
      expect(
        c.preferenceNotice,
        HubControllerPreferences.preferencesUnsureNotice,
      );
      access.unsure = false;
      await c.requestActions(unassignedScope, [mine]);
      // 続きを送るときに、確かめ直す。
      await c.sendPreferences();
      expect(c.pending, isEmpty);
      expect(c.preferenceNotice, isNull);
      expect(access.shared(), hasLength(1));
      expect(access.requests, hasLength(2));
    });

    test('確かめられない間にそろえるのをやめても、始め直しても、本人の操作は止めず、確かめられたら片付ける', () async {
      final (c, access) = await _device();
      await c.setToday(_project, _key(0), true);
      access.unsure = true;
      await c.enablePreferenceSync(useVault: false);
      expect(c.pending, hasLength(1));
      await c.disablePreferenceSync();
      access.unsure = false;
      expect(c.pending, hasLength(1));
      await c.requestActions(unassignedScope, [mine]);
      expect(c.pending, isEmpty);

      // 書いている途中でやめて、書けなかったとき。
      access.hold = Completer();
      final sending = c.enablePreferenceSync(useVault: false);
      await pumpEventQueue();
      await c.disablePreferenceSync();
      access
        ..broken = true
        ..hold!.complete();
      await sending;
      access.hold = null;
      final left = access.stopped((
        states: {...access.states},
        requests: {...access.requests},
      ));
      final (again, _) = await _device(null, left);
      expect(again.pending, isEmpty);
      await again.requestActions(unassignedScope, ['卵も買う']);

      // 確かめられないまま始め直したときも、共有を止めない。
      left.unsure = true;
      await again.enablePreferenceSync(useVault: false);
      expect(again.pending, hasLength(1));
      await again.enablePreferenceSync(useVault: false);
      expect(again.unconfirmed, isEmpty);
      left.unsure = false;
      await again.sendPreferences();
      expect(again.pending, isEmpty);
      expect(again.preferenceNotice, isNull);
      expect(left.shared(), isNotEmpty);
    });

    test('本人の操作を確かめられない間は、これまでどおり、新しい依頼も好みも送らない', () async {
      final (c, access) = await _device();
      await c.enablePreferenceSync(useVault: false);
      access.unsure = true;
      await c.requestActions(unassignedScope, [mine]);
      await c.reload();
      expect(c.unconfirmed, hasLength(1));
      access.unsure = false;
      await expectLater(
        c.requestActions(unassignedScope, ['卵も買う']),
        throwsA(isA<StateError>()),
      );
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      expect(access.shared(), isEmpty);
      expect(
        c.preferenceNotice,
        HubControllerPreferences.preferencesPausedNotice,
      );
      await c.confirm(c.unconfirmed.single.operationId);
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));
      expect(c.preferenceNotice, isNull);
    });

    test('本人が変えた札や領域の一覧を書けなくても、アプリが片付けずに残し、破棄した後に、同じ一覧を送れる', () async {
      Future<CaptureResult> contexts(HubController c) =>
          c.requestContextVocabulary([
            '家',
            '外',
          ], seen: c.repository!.contextVocabulary);
      Future<CaptureResult> areas(HubController c) => c.requestAreaVocabulary([
        '仕事',
        '家',
      ], seen: c.repository!.areaVocabulary);
      for (final (group, items, send) in [
        ('contexts', ['家', '外'], contexts),
        ('areas', ['仕事', '家'], areas),
      ]) {
        for (final sharing in [false, true]) {
          final reason = '$group（好みをそろえて${sharing ? 'いる' : 'いない'}）';
          final (c, access) = await _device();
          if (sharing) await c.enablePreferenceSync(useVault: false);
          access.full = true;
          final unsaved = await send(c);
          expect((unsaved.saved, unsaved.missing), (false, true));
          // 読み直しても、好みを送るときも、本人の操作として残り、確かめるまで、ほかの依頼を重ねない。
          await c.reload();
          await c.setToday(_project, _key(0), true);
          await c.sendPreferences();
          expect(
            [for (final p in c.unconfirmed) p.operationId],
            [unsaved.operationId],
            reason: reason,
          );
          expect(c.preferenceRequest(c.pending.single), isFalse);
          expect(
            c.preferenceNotice,
            sharing ? HubControllerPreferences.preferencesPausedNotice : null,
          );
          access.full = false;
          await expectLater(send(c), throwsA(isA<StateError>()));
          await c.discardPending(unsaved.operationId);
          expect(c.pending, isEmpty);
          final saved = await send(c);
          expect(saved.saved, isTrue, reason: reason);
          expect(saved.operationId, isNot(unsaved.operationId));
          expect(access.shared(group).single.$2['value'], {'items': items});
        }
      }
    });

    test('送り終える前に止まった依頼を取り消したら、送り直さない。その後に変えたものは送る', () async {
      // 取り消したことを、端末の設定に残せたときも、残せずにアプリが終わったときも。
      for (final kept in [true, false]) {
        final first = _Access(nextVault(_seeds));
        await stopping(first);
        final access = first.stopped(first.after!);
        var (c, _) = await _device(null, access);
        access.stuck = !kept;
        await c.withdrawRequest(c.reflection.waiting.single.id);
        expect(access.shared(), isEmpty);
        access.stuck = false;
        if (!kept) (c, _) = await _device(null, access);
        await c.sendPreferences();
        expect(access.shared(), isEmpty, reason: '$kept');
        expect(c.preferenceNotice, isNull);
        expect(_picks(c), [0]);
        // ほかのまとまりも、止まらない。
        await c.setBasketLimit(30000);
        await c.setToday(_project, _key(1), true);
        await c.sendPreferences();
        expect(access.shared('basket'), hasLength(1), reason: '$kept');
        expect(
          [for (final (_, s) in access.shared()) s['value']['picks'].length],
          [2],
        );
      }
    });

    test('取り消した返事だけが切れて、消えたか分からなくても、送り直さない', () async {
      final first = _Access(nextVault(_seeds));
      await stopping(first);
      final access = first.stopped(first.after!)..loseReply = true;
      final (c, _) = await _device(null, access);
      await expectLater(
        c.withdrawRequest(c.reflection.waiting.single.id),
        throwsA(isA<WithdrawUnsureError>()),
      );
      expect(access.shared(), isEmpty);
      access
        ..loseReply = false
        ..unsure = false;
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), isEmpty);
      expect(c.preferenceNotice, isNull);
      expect(_picks(c), [0]);
      await c.setToday(_project, _key(1), true);
      await c.sendPreferences();
      expect(
        [for (final (_, s) in access.shared()) s['value']['picks'].length],
        [2],
      );
    });

    testWidgets('書けない間は、間をあけて自分で送り直す。読み込むたびには試さず、本人が変えたらすぐ送る', (t) async {
      final access = _Access(nextVault(_seeds));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.enablePreferenceSync(useVault: false);
      int tried() => access.states.entries
          .where((e) => e.key.length == 41 && e.value.contains('discarded'))
          .length;
      access.full = true;
      await c.setToday(_project, _key(0), true);
      await t.pump(const Duration(seconds: 11));
      expect(tried(), 1);
      expect(
        c.preferenceNotice,
        HubControllerPreferences.preferencesUnsavedNotice,
      );
      // ほかの端末の変更が届くたびには、試さない。
      for (var i = 0; i < 3; i++) {
        access.files = {...access.files, '05_files/$i.txt': '$i'};
        expect(await c.refreshQuietly(), isTrue);
        await t.pump(const Duration(seconds: 5));
      }
      expect(tried(), 1);
      // 1分、2分、4分と、間をあける。
      await t.pump(const Duration(seconds: 50));
      expect(tried(), 2);
      await t.pump(const Duration(seconds: 110));
      expect(tried(), 2);
      await t.pump(const Duration(seconds: 15));
      expect(tried(), 3);
      // 本人が変えたら、待たずに送る。
      await c.setToday(_project, _key(1), true);
      await t.pump(const Duration(seconds: 11));
      expect(tried(), 4);
      // 書けるようになったら、変えなくても送る。
      access.full = false;
      await t.pump(const Duration(minutes: 9));
      expect(access.shared(), hasLength(1));
      expect(access.shared().single.$2['value']['picks'], hasLength(2));
      expect(c.preferenceNotice, isNull);
      await t.pump(const Duration(hours: 2));
      expect(access.shared(), hasLength(1));
      expect(tried(), 4);
    });

    test('空き容量がなくて書けなかったら、本人の操作を止めず、読み直したら、すぐに送る', () async {
      final (c, access) = await _device();
      await c.enablePreferenceSync(useVault: false);
      access.full = true;
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      expect(access.shared(), isEmpty);
      expect(c.pending, isEmpty);
      expect(
        c.preferenceNotice,
        HubControllerPreferences.preferencesUnsavedNotice,
      );
      access.full = false;
      await c.reload();
      await c.sendPreferences();
      expect(access.shared(), hasLength(1));
      expect(c.preferenceNotice, isNull);
    });

    test('送っている間に変えたものは、送り終えてから続けて送る', () async {
      final (c, access) = await _device();
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      access.hold = Completer();
      final sending = c.sendPreferences();
      await pumpEventQueue();
      expect(access.shared(), isEmpty);
      await c.setToday(_project, _key(1), true);
      // 隠したら、送り終えるのを待ち、続きも送る。
      final flushed = c.flushPreferences();
      await pumpEventQueue();
      access.hold!.complete();
      await (sending, flushed).wait;
      expect(
        [
          for (final (_, sent) in access.shared())
            sent['value']['picks'].length,
        ],
        [1, 2],
      );
    });
  });

  group('画面', () {
    testWidgets('選んでから少し待ってまとめて送り、アプリを隠したら待たずに送る', (t) async {
      final access = _Access(nextVault(_seeds));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.enablePreferenceSync(useVault: false);
      await t.pumpAndSettle();
      await c.setToday(_project, _key(0), true);
      await t.pump(const Duration(seconds: 6));
      await c.setToday(_project, _key(1), true);
      await t.pump(const Duration(seconds: 9));
      expect(access.shared(), isEmpty);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(access.shared(), hasLength(1));

      await c.setToday(_project, _key(2), true);
      addTearDown(
        () =>
            t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      expect(access.shared(), hasLength(1));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await t.pumpAndSettle();
      expect(access.shared(), hasLength(2));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      // もう送ったので、待っていた時間が過ぎても重ねて送らない。
      await t.pump(const Duration(seconds: 11));
      expect(access.shared(), hasLength(2));
    });

    testWidgets('アプリを終えるときも、待たずに送る。書けなくても、終えるのを長く待たせない', (t) async {
      final access = _Access(nextVault(_seeds));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      expect(access.shared(), isEmpty);
      expect(await t.binding.handleRequestAppExit(), AppExitResponse.exit);
      expect(access.shared(), hasLength(1));
      // 送るものがなければ、すぐに終える。
      expect(await t.binding.handleRequestAppExit(), AppExitResponse.exit);
      expect(access.shared(), hasLength(1));

      access.hold = Completer();
      await c.setToday(_project, _key(1), true);
      AppExitResponse? left;
      unawaited(t.binding.handleRequestAppExit().then((r) => left = r));
      await t.pump(const Duration(seconds: 2));
      expect(left, isNull);
      await t.pump(const Duration(seconds: 2));
      expect(left, AppExitResponse.exit);
      access.hold!.complete();
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 11));
    });

    testWidgets('ほかの端末で替わったことを、見ている間に知らせる', (t) async {
      final access = _Access(nextVault(_seeds));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      await t.pumpAndSettle();
      expect(at('today-row-${_key(0).substring(0, 12)}'), findsOneWidget);
      access.files = {
        ...access.files,
        clientPreferencesPath: _file({
          'date': hubToday(),
          'picks': [_pick(1)],
        }, at: _soon),
      };
      await c.reload();
      await t.pumpAndSettle();
      expect(noticeText(t), '今日やることが、ほかの端末であとから選んだものに替わりました。');
      expect(at('today-row-${_key(0).substring(0, 12)}'), findsNothing);
      expect(at('today-row-${_key(1).substring(0, 12)}'), findsOneWidget);
      // 選んだときに始めた、送るまでの待ち時間を終わらせる。
      await t.pump(const Duration(seconds: 11));
    });

    testWidgets('そろえられることを1度だけ知らせ、そのまま設定できる', (t) async {
      final access = _Access(nextVault(_seeds));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.setToday(_project, _key(0), true);
      await t.pumpAndSettle();
      // 架空サンプルでは知らせない。
      expect(at('today-sync'), findsNothing);

      await c.activate(const VaultLocation('vault', 'テスト'));
      await t.pumpAndSettle();
      await openPage(t, 'home');
      expect(at('today-sync'), findsNothing);
      await c.setToday(_project, _key(0), true);
      await t.pumpAndSettle();
      expect(at('today-sync'), findsOneWidget);
      await press(t, at('today-sync-open'));
      expect(at('preference-sync-dialog'), findsOneWidget);
      expect(at('preference-sync-today'), findsOneWidget);
      // Vaultにまだ何もないので、選ばせない。
      expect(at('preference-sync-use-vault'), findsNothing);
      expect(find.text('この端末の「今日やること」を送ります。'), findsOneWidget);
      await press(t, at('preference-sync-start'));
      expect(access.requests, hasLength(1));
      expect(access.shared(), hasLength(1));
      await press(t, find.text('閉じる'));
      expect(at('today-sync'), findsNothing);

      // やめても、閉じるまではまた出る。閉じたら、もう出さない。
      await c.disablePreferenceSync();
      await t.pumpAndSettle();
      expect(at('today-sync'), findsOneWidget);
      await press(t, at('today-sync-close'));
      expect(at('today-sync'), findsNothing);
      await c.reload();
      await t.pumpAndSettle();
      expect(at('today-sync'), findsNothing);

      // 設定からは、いつでも変えられる。
      await openPage(t, 'settings');
      expect(find.text('ピン留めと並び順・ひな形・かごの上限・今日やること'), findsOneWidget);
    });

    testWidgets('そろえるのをやめた後に残った依頼を、破棄すると送り直すとは言わない', (t) async {
      final access = _Access(nextVault(_seeds));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.setToday(_project, _key(0), true);
      // 依頼のファイルがないと分かっても、アプリが自分では片付けられない。
      access.unsure = true;
      await c.enablePreferenceSync(useVault: false);
      access
        ..unsure = false
        ..locked = true
        ..requests.clear();
      await openIntake(t);
      await c.reload();
      await t.pumpAndSettle();
      final id = c.pending.single.requestId;
      String note() => t.widget<Text>(at('pending-missing-$id')).data!;
      expect(note(), endsWith('残っていても、ほかの操作は保存できます。破棄すると、アプリがあとで送り直します。'));
      await c.disablePreferenceSync();
      await t.pumpAndSettle();
      expect(
        note(),
        endsWith('残っていても、ほかの操作は保存できます。そろえるのはやめているので、破棄しても送り直しません。'),
      );
      access.locked = false;
      await press(t, at('pending-discard-$id'));
      expect(find.textContaining('破棄しても送り直しません'), findsNWidgets(2));
      await press(t, at('confirm-action'));
      expect(noticeText(t), '操作を破棄しました。');
      expect(c.pending, isEmpty);
    });

    testWidgets('そろえ始める前に、何が替わるかを、選べるものごとに示す', (t) async {
      final access = _Access({
        ...nextVault(_seeds),
        clientPreferencesPath: _file({
          'date': hubToday(),
          'picks': [_pick(2)],
        }, others: _elsewhere),
      });
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      Future<void> open() async {
        await openPage(t, 'settings');
        await press(t, at('preference-sync-settings'));
      }

      // この端末でまだ何も決めていなければ、取り込むだけなので、選ばせない。
      await open();
      expect(
        find.text('Vaultにある「ピン留めと並び順・メモのひな形・文脈かごの上限・今日やること」を取り込みます。'),
        findsOneWidget,
      );
      expect(at('preference-sync-start'), findsOneWidget);
      expect(at('preference-sync-use-device'), findsNothing);
      await press(t, find.text('閉じる'));

      await c.setToday(_project, _key(0), true);
      await t.pumpAndSettle();
      await open();
      expect(at('preference-sync-start'), findsNothing);
      expect(at('preference-sync-choose'), findsOneWidget);
      expect(
        find.text('この端末の「今日やること」を送ります。ほかの端末の「今日やること」は、この端末のものに替わります。'),
        findsOneWidget,
      );
      expect(
        find.text('Vaultにある「ピン留めと並び順・メモのひな形・文脈かごの上限」を取り込みます。'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Vaultにある「ピン留めと並び順・メモのひな形・文脈かごの上限・今日やること」を取り込みます。この端末の「今日やること」は、Vaultにあるものに替わります。',
        ),
        findsOneWidget,
      );
      await press(t, at('preference-sync-use-device'));
      expect(_picks(c), [0]);
      expect(c.pinnedProjectIds, [_project]);
      expect(access.requests, hasLength(1));
      expect(at('preference-sync-off'), findsOneWidget);
      // やめると、また選べる。
      await press(t, at('preference-sync-off'));
      expect(at('preference-sync-choose'), findsOneWidget);
      await press(t, at('preference-sync-use-vault'));
      expect(_picks(c), [2]);
      expect(access.requests, hasLength(1));
    });

    testWidgets('前の日の残りが替わるときも、そろえ始める前に示す', (t) async {
      for (final (day, words, both) in [
        (0, 'Vaultにある「今日やること」を取り込みます。この端末の「今日やること」は、Vaultにあるものに替わります。', '2 / '),
        (-3, 'この端末の「今日やること」を送ります。ほかの端末の「今日やること」は、この端末のものに替わります。', ' / 0'),
      ]) {
        final access = _Access({
          ...nextVault(_seeds),
          clientPreferencesPath: _file({
            'date': _day(day),
            'picks': [_pick(2)],
          }),
        })..states['settings.json'] = leftFromYesterday(_seeds, [0]);
        final (c, _) = await startToday(t, seeds: _seeds, access: access);
        expect(_both(c), ' / 0');
        await openPage(t, 'settings');
        await press(t, at('preference-sync-settings'));
        expect(find.text(words), findsOneWidget);
        await press(t, at('preference-sync-start'));
        expect(at('preference-sync-off'), findsOneWidget);
        expect(_both(c), both);
      }
    });

    testWidgets('開いている間に、ほかの端末の選択が届いたら、替わるものを示し直してから始める', (t) async {
      const again = 'ほかの端末の変更が届いて、替わるものが変わりました。確かめてから、もう一度押してください。';
      final yesterday = {
        clientPreferencesPath: _file({
          'date': _day(-1),
          'picks': [_pick(3)],
        }),
      };
      for (final (name, vault, mine, choose) in [
        ('前の日の残りだけ', const <String, String>{}, null, false),
        ('今日選んだもの', const <String, String>{}, 1, true),
        ('今日選んだものと、Vaultの昨日のもの', yesterday, 1, true),
      ]) {
        final access = _Access({...nextVault(_seeds), ...vault})
          ..states['settings.json'] = leftFromYesterday(_seeds, [0]);
        final (c, _) = await startToday(t, seeds: _seeds, access: access);
        if (mine != null) await c.setToday(_project, _key(mine), true);
        final shown = _both(c);
        await openPage(t, 'settings');
        await press(t, at('preference-sync-settings'));
        expect(at('preference-sync-start'), findsOneWidget, reason: name);
        // 画面を開いた後に、ほかの端末で今日選んだ選択が届く。
        access.files[clientPreferencesPath] = _file({
          'date': hubToday(),
          'picks': [_pick(2)],
        }, at: _soon);
        await c.reload();
        await t.pumpAndSettle();
        await press(t, at('preference-sync-start'));
        expect(find.text(again), findsOneWidget, reason: name);
        expect((c.preferenceSyncEnabled, _both(c)), (false, shown));
        expect(access.requests, isEmpty, reason: name);
        // 替えるかを、もう一度見てから選ぶ。
        expect(
          at('preference-sync-choose'),
          choose ? findsOneWidget : findsNothing,
          reason: name,
        );
        await press(t, at('preference-sync-${choose ? 'use-vault' : 'start'}'));
        expect(find.text(again), findsNothing);
        expect((c.preferenceSyncEnabled, _both(c)), (true, '2 / '));
        expect(access.requests, isEmpty, reason: name);
      }
    });

    testWidgets('対応前の本体では、今日やることをそろえられると言わない', (t) async {
      final access = _Access(_before(nextVault(_seeds)));
      final (c, _) = await startToday(t, seeds: _seeds, access: access);
      await c.activate(const VaultLocation('vault', 'テスト'));
      await t.pumpAndSettle();
      await openPage(t, 'home');
      await c.setToday(_project, _key(0), true);
      await t.pumpAndSettle();
      expect(at('today-sync'), findsNothing);
      await openPage(t, 'settings');
      expect(find.text('ピン留めと並び順・ひな形・かごの上限'), findsOneWidget);
      await press(t, at('preference-sync-settings'));
      expect(at('preference-sync-today'), findsNothing);
    });
  });
}

const _rest = [
  Seed('案内の文を直す', day: 3),
  Seed('冊子の表紙を決める', day: 4),
  Seed('参加者の名簿を作る', day: 5),
];
