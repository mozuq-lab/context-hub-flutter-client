import 'dart:convert';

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

/// 「今日の3つ」を、好みと同じ仕組みで端末の間でそろえることを確かめる。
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

/// 今日の3つと、前の日の残りの、行の番号。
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

/// 端末の設定を書けなくできる端末。
class _Access extends SeedAccess {
  _Access(super.files);
  bool stuck = false;
  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (stuck && name == 'settings.json') throw StateError('書けません');
    await super.writeState(name, raw, exclusive: exclusive);
  }

  /// この端末が送った、[group]の好みの依頼（送った順）の、依頼のIDと中身。
  List<(String, Map<String, dynamic>)> shared([String group = todayGroup]) => [
    for (final MapEntry(key: id, value: raw) in requests.entries)
      if (parseMarkdown(raw).body case final body
          when preferenceGroupsOf(body)?.contains(group) ?? false)
        (id, (jsonDecode(body) as Map)['groups'][group]),
  ];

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
        final now = DateTime.now().toUtc(),
            sent = DateTime.parse('${entry['updated_at']}'),
            at = sent.isAfter(now) ? now : sent,
            known = groups[group] as Map?;
        if (known != null &&
            !at.isAfter(DateTime.parse('${known['updated_at']}'))) {
          continue;
        }
        groups['$group'] = {
          'updated_at': at.toIso8601String(),
          'device': body['device'],
          'request_id': id,
          'value': entry['value'],
        };
        applied.add('$group');
      }
      access.accept(id, result: {'applied': applied});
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

/// 「今日の3つ」をそろえることに対応する前の本体が書いたVaultにする。
Map<String, String> _before(Map<String, String> files) => {
  ...files,
  intakeFeaturesPath: jsonEncode(
    (jsonDecode(files[intakeFeaturesPath]!) as Map)..remove('today_picks'),
  ),
};

/// ほかの端末が送って本体が記録した、今日の3つ。
String _file(
  Map<String, Object?> value, {
  Duration ago = const Duration(minutes: 1),
}) => jsonEncode({
  'schema_version': 1,
  'groups': {
    todayGroup: {
      'updated_at': DateTime.now().toUtc().subtract(ago).toIso8601String(),
      'device': 'app-mac',
      'request_id': 'REQ-${'a' * 32}',
      'value': value,
    },
  },
});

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
      final wrong = <String, Map<String, dynamic>>{
        '日付がない': {'picks': []},
        '日付が違う': {'date': '2026-13-30', 'picks': []},
        '選んだものがない': {'date': '2026-12-30'},
        '知らない欄': {'date': '2026-12-30', 'picks': [], 'keep': []},
        '4件': {
          'date': '2026-12-30',
          'picks': [for (var i = 0; i < 4; i++) _pick(i)],
        },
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

    test('受け取った3つは、同じ項目の端末だけの欄を引き継ぎ、1日先の日付はそのまま使う', () {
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
      // 「明日も」は送らないので、日を締めてあるかで決め直す。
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

  test('送った今日の3つを、本体が受け取って記録し、読み戻せる', () async {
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
    expect(repo.intake.single.title, '「今日の3つ」をほかの端末とそろえる');
    expect(repo.intake.single.detail, 'Mac miniが記録しました（今日の3つ）。');
  });

  group('2台でそろえる', () {
    test('片方で選ぶと、もう片方でも同じ3つになり、別々に選んだら、あとから選んだほうになる', () async {
      final mini = _Mini(), mac = await _device(), phone = await _device();
      await mac.$1.enablePreferenceSync(useVault: false);
      await phone.$1.enablePreferenceSync(useVault: true);
      // 何も選んでいない端末は、今日の3つを送らない。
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

    test('この端末で選んでいたものが外れたときだけ、替わったことを知らせる', () async {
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
      await phone.$1.setToday(_project, _key(0), false);
      await phone.$1.sendPreferences();
      await mini.exchange([mac, phone]);
      expect(_picks(mac.$1), [1]);
      expect(mac.$1.takeTodayReplaced(), isTrue);
      expect(mac.$1.takeTodayReplaced(), isFalse);
      expect(phone.$1.todayReplaced, isFalse);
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
      final (c, access) = await _device();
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
        (mini.groups[todayGroup]! as Map)['updated_at'] as String,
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
  });

  group('そろえ始める', () {
    test('この端末で選んでいれば送り、選んでいなければ、ほかの端末の3つを空で消さない', () async {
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

    test('対応前の本体ではこの端末だけに残し、対応した後に送る', () async {
      final (c, access) = await _device(_before(nextVault(_seeds)));
      expect(c.preferenceSyncGroups, ['pins', 'templates', 'basket']);
      expect(c.todaySyncSupported, isFalse);
      await c.enablePreferenceSync(useVault: false);
      await c.setToday(_project, _key(0), true);
      await c.sendPreferences();
      expect(_picks(c), [0]);
      expect(access.requests, hasLength(3));
      expect(access.shared(), isEmpty);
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

  test('続けて送った依頼は、反映待ちでは1件に数える', () async {
    final (c, access) = await _device();
    await c.enablePreferenceSync(useVault: false);
    await c.reload();
    final others = c.reflection.waiting.length;
    expect(others, 3);
    for (final i in [0, 1, 2]) {
      await c.setToday(_project, _key(i), true);
      await c.sendPreferences();
    }
    await c.reload();
    expect(access.shared(), hasLength(3));
    expect(c.repository!.intake.where((s) => s.state == 'waiting').length, 6);
    final waiting = c.reflection.waiting;
    expect(waiting, hasLength(others + 1));
    // 残すのは、最後に送ったもの。
    expect(
      waiting.where((s) => s.title.contains('今日の3つ')).single.id,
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
        }, ago: const Duration(seconds: -5)),
      };
      await c.reload();
      await t.pumpAndSettle();
      expect(noticeText(t), '今日の3つが、ほかの端末であとから選んだものに替わりました。');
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
      await press(t, at('preference-sync-use-device'));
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
      expect(find.text('ピン留めと並び順・ひな形・かごの上限・今日の3つ'), findsOneWidget);
    });

    testWidgets('対応前の本体では、今日の3つをそろえられると言わない', (t) async {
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
