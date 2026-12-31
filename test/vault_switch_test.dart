import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart' show parseMarkdown;
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, decide, tagOf;
import 'confirm_vault.dart';
import 'decisions_test.dart' show decision, repeat, withDecisions;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

/// 本人がVaultを切り替える入口（「Vaultを選び直す」など）。入力や確認の画面を開いている間と、保存した後の読み直しが終わるまでは
/// 断り、操作の続きが、別のVaultの上で動かないことを確かめる。
///
/// それでも切り替わったときの、操作ごとの守りは、それぞれの画面のテストが確かめる（[switchWhileReading]）。Mac miniにつなぐ入口は
/// `remote_test.dart`。

const _other = VaultLocation('other', '別のVault');

const _busy = '保存したものを読み直しています。終わってから、もう一度Vaultを切り替えてください。',
    _saving = '入力フォームを閉じてからVaultを切り替えてください。',
    _open = '開いている入力や確認を閉じてから、もう一度Vaultを切り替えてください。';

/// 選び直すと[_other]を開き、依頼を、書いた先のVaultごとに分けて持つ保存先。記録の中身は、どちらのVaultも同じ
/// （操作の続きが[_other]に届いたら、送れてしまう）。
class _Vaults extends SeedAccess {
  _Vaults(super.files);
  final _owner = <String, String>{};

  /// フォルダーを選ぶのと、依頼を1件書くのに、かかる時間。
  Duration picking = Duration.zero, writing = Duration.zero;

  /// フォルダーを選ぶ画面を開いた回数。
  int picks = 0;

  @override
  Future<VaultLocation?> pickVault() async {
    picks++;
    if (picking > Duration.zero) await Future<void>.delayed(picking);
    return _other;
  }

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async {
    final all = await super.readSnapshot(location);
    return VaultSnapshot({
      for (final MapEntry(:key, :value) in all.files.entries)
        if (_owner[key] case final owner? when owner != location.identity)
          ...{}
        else
          key: value,
    });
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async =>
      _owner['Input/$id.md'] == l.identity ? requests[id] : null;

  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (writing > Duration.zero) await Future<void>.delayed(writing);
    _owner['Input/$id.md'] = l.identity;
    await super.writeRequest(l, id, raw);
  }

  /// 書いた依頼（古い順）の、書いた先と、種類・操作。
  List<String> get log => [
    for (final MapEntry(:key, :value) in requests.entries)
      if (parseMarkdown(value).meta case final meta)
        [_owner['Input/$key.md'], meta['operation'], ?meta['action']].join(' '),
  ];
}

/// [files]のVaultを開いたアプリを、[page]の画面から始める。
Future<(HubController, _Vaults)> _start(
  WidgetTester t,
  Map<String, String> files,
  String page,
) async {
  t.view.physicalSize = const Size(1280, 2000);
  t.view.devicePixelRatio = 1;
  final access = _Vaults(files),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    t.view.reset();
  });
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  await t.pumpAndSettle();
  await openPage(t, page);
  await settleRows(t);
  return (c, access);
}

/// 別のVaultを選んでみる。断られたら、理由を[refused]に足す。
void _choose(HubController c, Set<String> refused) => unawaited(
  c.chooseVault().catchError((Object e) {
    refused.add(HubController.message(e));
  }),
);

/// 依頼が[count]件になったときから、切り替わるまで、短い間隔で選び直す（画面が変わるたびに、そのすぐ後にも。操作の続きが、1コマや
/// 0秒だけ待ってから始まっても見つける）。断られた理由を返す。
Future<Set<String>> _leaveAsSoonAsPossible(
  WidgetTester t,
  HubController c,
  _Vaults access,
  int count,
) async {
  final refused = <String>{};
  void attempt() {
    if (access.requests.length < count || c.location == _other) return;
    _choose(c, refused);
  }

  void soon() => Timer.run(attempt);
  c.addListener(soon);
  for (var i = 0; c.location != _other; i++) {
    if (i == 500) fail('切り替えられない: $refused');
    attempt();
    await t.pump(const Duration(milliseconds: 10));
  }
  c.removeListener(soon);
  access.delay = Duration.zero;
  await passTime(t, const Duration(seconds: 2));
  await t.pumpAndSettle();
  expect((c.location, c.loading, c.error), (_other, false, null));
  return refused;
}

/// 「もう古い」として外す報告[id]を、Mac miniが受け取って反映したことにする。
void _excluded(_Vaults access, String id, int n) {
  final meta = parseMarkdown(access.requests[id]!).meta,
      scope = meta['project_id'] as String,
      key = meta['item_key'] as String,
      path = '90_system/now-items/$scope.json',
      record = 'RES-01M9${'$n'.padLeft(22, '0')}';
  const when = '2026-12-04T00:00:00Z';
  access.accept(
    id,
    result: {
      'projectId': scope,
      'itemKey': key,
      'action': 'exclude',
      'resolutionId': record,
    },
  );
  final list = jsonDecode(access.files[path]!) as Map<String, dynamic>,
      row = (list['items'] as List).cast<Map>().singleWhere(
        (row) => row['key'] == key,
      );
  list['generated_at'] = '2026-12-05T00:00:00.000Z';
  row['resolution'] = {
    'id': record,
    'at': when,
    'action': 'exclude',
    'reason': 'outdated',
  };
  access.files = {
    ...access.files,
    path: jsonEncode(list),
    '90_system/item-resolutions/$record.json': jsonEncode({
      'schema_version': 1,
      'id': record,
      'project_id': scope,
      'item_key': key,
      'section': row['section'],
      'text': row['text'],
      'input_id': row['input_id'],
      'action': 'exclude',
      'reason': 'outdated',
      'source': 'test',
      'created_at': when,
    }),
  };
}

/// 確認済みの次の一手は、まとめて外すときも、戻すときも、1件ずつ送る。
const _verified = [
  Seed('自分で足したこと'),
  Seed('庭の柵を直す', kind: SeedKind.summary, day: 2),
  Seed('壁の色を選ぶ', kind: SeedKind.summary, day: 3),
];
const _own = [Seed('自分で足したこと'), Seed('会場の見積もりを頼む', day: 2)];

/// 確認済みの次の一手を2件とも選び、あとは外すだけにする。
Future<(HubController, _Vaults)> _pickBoth(WidgetTester t) async {
  final opened = await _start(t, nextVault(_verified), 'next');
  await openCandidates(t);
  await press(t, at('candidate-pick-start'));
  await settleRows(t);
  await press(t, at('candidate-pick-all'));
  return opened;
}

/// 何件かの依頼を続けて送る操作。押す直前まで進めて、押すところを返す。[log]は、押した後に書くはずの依頼。
final _operations =
    <
      ({
        String name,
        Future<(HubController, _Vaults, List<Finder>)> Function(WidgetTester)
        open,
        List<String> log,
      })
    >[
      (
        name: '候補2件をまとめて外す',
        open: (t) async {
          final (c, access) = await _pickBoth(t);
          return (c, access, [at('candidate-drop-picked')]);
        },
        log: ['item-resolution exclude', 'item-resolution exclude'],
      ),
      (
        name: '受け取られた答え2件を「元に戻す」',
        open: (t) async {
          final (c, access) = await _pickBoth(t);
          await press(t, at('candidate-drop-picked'));
          await settleRows(t);
          final ids = [...access.requests.keys];
          for (final (i, id) in ids.indexed) {
            _excluded(access, id, i + 1);
          }
          await c.reload();
          await settleRows(t);
          return (c, access, [at('answer-back-${ids.first}')]);
        },
        log: ['item-resolution reopen', 'item-resolution reopen'],
      ),
      (
        name: '考え直すのをやめて「前の結論のまま」にする',
        open: (t) async {
          const seeds = [
            Seed('配る方法を決める', kind: SeedKind.open),
            Seed('自分で足したこと'),
          ];
          final (c, access) = await _start(
            t,
            withDecisions(
              nextVault(seeds),
              decisions: [decision(1)],
              repeats: [repeat(seedKey(seeds, 0), state: 'revisiting')],
            ),
            'review',
          );
          await press(t, at('confirm-group-open'));
          await settleRows(t);
          await press(t, at('decision-keep-${seedTag(seeds, 0)}'));
          return (c, access, [at('confirm-action')]);
        },
        log: ['item-decision-mark keep', 'item-resolution resolve'],
      ),
      (
        name: '根拠が2件ある「片付いたかも」に「まだ」と答える',
        open: (t) async {
          final all = confirmSeeds();
          final (c, access) = await _start(
            t,
            withConfirmItem(confirmVault(), ConfirmSeed.settled, {
              'hints': [
                for (final from in [
                  ConfirmSeed.doneMemo,
                  ConfirmSeed.replyMemo,
                ])
                  {
                    'input_id': seedInput(from.index),
                    'quote': all[from.index].text,
                    'at': '2026-11-20T00:00:00.000Z',
                  },
              ],
            }),
            'review',
          );
          await press(t, at('confirm-group-done'));
          await settleRows(t);
          return (c, access, [at('not-yet-${tagOf(ConfirmSeed.settled)}')]);
        },
        log: ['item-hint-dismiss', 'item-hint-dismiss'],
      ),
      (
        name: '残っている2件を片付けてから、休みにする',
        open: (t) async {
          final (c, access) = await _start(t, nextVault(_own), 'projects');
          await press(t, at('project-context-hub'));
          await settleRows(t);
          await press(t, at('project-more'));
          await press(t, at('project-status'));
          await press(t, at('project-status-paused'));
          for (final i in [0, 1]) {
            await press(t, at('project-status-choice-${seedTag(_own, i)}'));
            await t.tap(find.text('完了にする').last);
            await t.pumpAndSettle();
          }
          return (c, access, [at('project-status-submit')]);
        },
        log: [
          'item-resolution resolve',
          'item-resolution resolve',
          'project-status',
        ],
      ),
      (
        name: '2件の丸を続けて押す',
        open: (t) async {
          final (c, access) = await _start(t, nextVault(_own), 'next');
          return (
            c,
            access,
            [
              for (final i in [0, 1]) at('resolve-${seedTag(_own, i)}'),
            ],
          );
        },
        log: ['item-resolution resolve', 'item-resolution resolve'],
      ),
    ];

void main() {
  for (final (:name, :open, :log) in _operations) {
    for (var count = 0; count <= log.length; count++) {
      testWidgets('$name（$count件を書いた後から切り替えようとする）', (t) async {
        final (c, access, buttons) = await open(t);
        final sent = [...access.log];
        access.delay = const Duration(milliseconds: 60);
        for (final button in buttons) {
          await t.tap(button);
          await t.pump();
        }
        final refused = await _leaveAsSoonAsPossible(
          t,
          c,
          access,
          sent.length + count,
        );
        expect(access.log, [...sent, for (final one in log) 'sample $one']);
        expect(refused, contains(_busy));
        expect(t.takeException(), isNull);
      });
    }
  }

  testWidgets('続きの画面が開いている間は断り、閉じれば切り替えられる', (t) async {
    final (c, access) = await _start(t, confirmVault(), 'review');
    await decide(t, 'open', 'decided-${tagOf(ConfirmSeed.undecided)}');
    await t.enterText(at('decided-text'), '見積もりは2社から取る');
    await t.pumpAndSettle();
    await press(t, at('resolve-follow-up'));
    access.delay = const Duration(milliseconds: 60);
    await t.tap(at('confirm-action'));
    await t.pump();
    final refused = <String>{};
    for (var i = 0; i < 100; i++) {
      _choose(c, refused);
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(refused, {_saving, _busy, _open});
    expect(access.picks, 0);
    expect(at('action-dialog'), findsOneWidget);
    expect(access.log, ['sample item-resolution resolve']);
    access.delay = Duration.zero;
    await press(t, find.text('やめる'));
    await _leaveAsSoonAsPossible(t, c, access, 1);
    expect(at('action-dialog'), findsNothing);
    expect(access.log, ['sample item-resolution resolve']);
  });

  testWidgets('断られて開き直した画面は、元のVaultの上に開く', (t) async {
    final before = confirmVault();
    final (c, access) = await _start(t, before, 'review');
    await decide(t, 'open', 'decided-${tagOf(ConfirmSeed.undecided)}');
    await t.enterText(at('decided-text'), '見積もりは2社から取る');
    await t.pumpAndSettle();
    // ほかの端末で先に片付けていて、断られる。
    access
      ..files = withConfirmItem(before, ConfirmSeed.undecided, {
        'resolution': {
          'id': 'RES-01M9${'9'.padLeft(22, '0')}',
          'at': '2026-12-01T00:00:00Z',
        },
      })
      ..delay = const Duration(milliseconds: 60);
    await t.tap(at('confirm-action'));
    await t.pump();
    final refused = <String>{};
    for (var i = 0; i < 100; i++) {
      _choose(c, refused);
      await t.pump(const Duration(milliseconds: 10));
    }
    expect(refused, {_saving, _busy, _open});
    expect(at('decided-text'), findsOneWidget);
    expect(c.location?.identity, 'sample');
    expect(access.log, isEmpty);
  });

  testWidgets('締めを保存した後の読み直しが終わるまで断るので、今日の3つは、締めたVaultのものだけが替わる', (t) async {
    final (c, access) = await _start(t, nextVault(_own), 'home');
    // どちらのVaultでも、同じ2件を選んである。
    for (final open in [() => c.activate(_other), c.useSample]) {
      await open();
      for (final i in [0, 1]) {
        await c.setToday('context-hub', seedKey(_own, i), true);
      }
    }
    await settleRows(t);
    await press(t, at('today-close'));
    await press(t, at('day-close-pick-${seedTag(_own, 1)}-1'));
    access.delay = const Duration(milliseconds: 60);
    await t.tap(at('day-close-submit'));
    await t.pump();
    expect(await _leaveAsSoonAsPossible(t, c, access, 0), contains(_busy));
    expect(access.log, ['sample day-close close']);
    expect(c.today.picks, hasLength(2));
    expect(c.today.keep, isEmpty);
    await c.useSample();
    expect(c.today.picks, hasLength(1));
    expect(c.today.keep, {seedKey(_own, 0)});
  });

  testWidgets('フォルダーを選んでいる間に開いた画面があれば、選んだ後に断る', (t) async {
    final (c, access) = await _start(t, nextVault(_own), 'settings');
    access.picking = const Duration(seconds: 5);
    await tapShown(t, at('choose-vault'));
    await openAdd(t);
    await t.enterText(at('action-text'), '電池を買う');
    await passTime(t, const Duration(seconds: 6));
    await t.pumpAndSettle();
    expect(c.location?.identity, 'sample');
    expect(noticeText(t), _open);
    // 書きかけは残っていて、元のVaultへ足せる。
    await press(t, at('action-submit'));
    expect(access.log, ['sample capture']);
    access.picking = Duration.zero;
    await tapShown(t, at('choose-vault'));
    await t.pumpAndSettle();
    expect(c.location, _other);
  });

  testWidgets('離れる前に好みを送っている間に開いた画面があれば、送った後に断る', (t) async {
    final (c, access) = await _start(t, nextVault(_own), 'next');
    // 架空サンプルでは、好みをそろえない。
    await c.activate(const VaultLocation('vault', '元のVault'));
    await c.enablePreferenceSync(useVault: false);
    await t.pumpAndSettle();
    await c.setPinned('context-hub', true);
    await t.pump();
    access.writing = const Duration(seconds: 2);
    final refused = <String>{};
    _choose(c, refused);
    await t.pump(const Duration(milliseconds: 100));
    // 元のVaultのまま、読み込み中とも示さずに、操作できる。
    expect(
      (c.location?.identity, c.loading, c.saving),
      ('vault', false, false),
    );
    for (final key in ['new-memo', 'new-action']) {
      await t.tap(at(key));
      await passTime(t, const Duration(milliseconds: 400));
    }
    await t.enterText(at('action-text'), '電池を買う');
    await passTime(t, const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(c.location?.identity, 'vault');
    expect(refused, {_open});
    expect(access.log, ['vault client-preferences']);
    access.writing = Duration.zero;
    await press(t, at('action-submit'));
    expect(access.log.last, 'vault capture');
  });

  testWidgets('それでも切り替わったら、残っている2件目も、状態の変更も送らない', (t) async {
    final (:name, :open, log: _) = _operations.singleWhere(
      (one) => one.log.last == 'project-status',
    );
    final (c, access, buttons) = await open(t);
    access.delay = const Duration(milliseconds: 500);
    await t.tap(buttons.single);
    for (var i = 0; i < 200 && (access.requests.isEmpty || c.saving); i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    access.delay = Duration.zero;
    // 本人の入口を通らない切り替え。
    unawaited(c.activate(_other));
    await passTime(t, const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(c.location, _other, reason: name);
    expect(access.log, ['sample item-resolution resolve']);
    expect(noticeText(t), contains('Vaultが切り替わりました'));
  });

  testWidgets('サンプルを開くのも、画面を開いている間は断る', (t) async {
    final (c, _) = await _start(t, nextVault(_own), 'next');
    await c.activate(_other);
    await t.pumpAndSettle();
    await openAdd(t);
    await expectLater(c.useSample(), throwsA(_says(_open)));
    expect(c.location, _other);
    await press(t, find.text('やめる'));
    await c.useSample();
    expect(c.location?.identity, 'sample');
  });
}

/// 本人向けの文が[words]の誤り。
Matcher _says(String words) =>
    predicate<Object>((e) => HubController.message(e) == words, '「$words」');
