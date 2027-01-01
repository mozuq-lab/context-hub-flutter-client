import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/reflection.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/labels.dart' show compactTime;
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

const _seeds = [
  Seed('掲示の文面を決める'),
  Seed('会場に電話する', day: 2),
  Seed('庭の柵を直す', kind: SeedKind.summary, day: 3),
];

IntakeStatus _status(String id, {String state = 'waiting'}) => IntakeStatus(
  id: id,
  path: 'Input/$id.md',
  title: '依頼$id',
  at: DateTime.utc(2026, 12),
  operation: 'item-effort',
  state: state,
);

/// Mac miniが最後に反映した時刻を[at]にする。
Map<String, String> _reflectedAt(Map<String, String> files, DateTime at) {
  const path = '90_system/review/index.json';
  return {
    ...files,
    path: jsonEncode({
      ...jsonDecode(files[path]!) as Map<String, dynamic>,
      'generated_at': at.toUtc().toIso8601String(),
    }),
  };
}

/// [index]番目の見本の行のもとのメモを、AIが読めなかったことにする。
Map<String, String> _unread(Map<String, String> files, int index) {
  final path = '90_system/receipts/${seedInput(index)}.json';
  return {
    ...files,
    path: jsonEncode({
      ...jsonDecode(files[path]!) as Map<String, dynamic>,
      'status': 'failed',
      // 1回目の失敗は本体が自動でやり直すので、2回続けて読めなかったことにする。
      'attempts': 2,
      'result': null,
      'error': 'モデルの応答を読めませんでした',
    }),
  };
}

void main() {
  group('反映の様子', () {
    Reflection state({
      int waiting = 0,
      int refused = 0,
      int missed = 0,
      Duration? since,
      DateTime? last,
    }) => Reflection(
      waiting: [for (var i = 0; i < waiting; i++) _status('W$i')],
      refused: [
        for (var i = 0; i < refused; i++) _status('R$i', state: 'rejected'),
      ],
      missed: missed,
      since: since,
      last: last,
    );

    test('失敗（あれば待っている数も）・遅れ・反映待ち・最後の反映の順に示す', () {
      const hour = Duration(hours: 1), minute = Duration(minutes: 1);
      for (final (given, label, notable, trouble) in [
        (state(), '反映待ちなし', false, false),
        (state(since: hour * 3), '反映待ちなし', false, false),
        (state(since: hour * 3 + minute), '最後の反映 3時間前', true, false),
        (state(waiting: 2, since: hour * 5), '反映待ち 2件', true, false),
        (state(waiting: 2, since: hour * 12), '反映待ち 2件', true, false),
        (state(waiting: 2, since: hour * 12 + minute), '12時間、反映なし', true, true),
        (state(since: hour * 47), '47時間、反映なし', true, true),
        (state(since: hour * 48), '2日、反映なし', true, true),
        // 間に合わなかった取り消しは、手当ての要る失敗や遅れ、反映待ちの後に示す。
        (state(missed: 1), '取り消せなかった 1件', true, false),
        (state(missed: 1, since: hour * 5), '取り消せなかった 1件', true, false),
        (state(missed: 1, waiting: 2), '反映待ち 2件', true, false),
        (state(refused: 1, since: hour * 48), '失敗 1件', true, true),
        (
          state(waiting: 2, refused: 1, since: hour * 48),
          '失敗 1件・待ち 2件',
          true,
          true,
        ),
      ]) {
        expect(given.label, label);
        // 失敗を別の行に出す左の並びでは、失敗を除いた様子を出す。
        expect(given.flow, switch (label) {
          '失敗 1件' || '失敗 1件・待ち 2件' => '2日、反映なし',
          _ => label,
        });
        expect(given.notable, notable, reason: label);
        expect(given.trouble, trouble, reason: label);
      }
    });

    test('待っているものは全部、断られたものは手当てできるものだけを数える', () {
      final repo = HubRepository(nextSnapshot(nextVault(_seeds)));
      repo.intake
        ..clear()
        ..addAll([
          _status('A'),
          _status('B', state: 'rejected'),
          _status('C', state: 'rejected'),
          _status('D', state: 'accepted'),
        ]);
      final now = Reflection.of(repo, mine: (s) => s.id == 'B');
      expect([for (final s in now.waiting) s.id], ['A']);
      expect([for (final s in now.refused) s.id], ['B']);
      expect(now.failures, 1);
      // まだ確かめていないときと、端末の時計が遅れているときは、遅れを数えない。
      expect(now.last, isNotNull);
      expect(now.since, isNull);
      expect(
        Reflection.of(
          repo,
          mine: (_) => false,
          checkedAt: now.last!.subtract(const Duration(minutes: 1)),
        ).since,
        isNull,
      );
      expect(
        Reflection.of(
          repo,
          mine: (_) => false,
          checkedAt: now.last!.add(const Duration(hours: 13)),
        ).label,
        '13時間、反映なし',
      );
    });

    test('AIが読めなかったメモは、やり直しを頼めるものだけを数える', () {
      final repo = HubRepository(nextSnapshot(_unread(nextVault(_seeds), 2)));
      final now = Reflection.of(repo, mine: (_) => false);
      expect([for (final r in now.unread) r.sourceId], [seedInput(2)]);
      expect(now.label, '失敗 1件');
    });

    test('日時は、今日・昨日・今年・それより前で短くする', () {
      const today = '2026-12-29';
      for (final (at, text) in [
        (DateTime.utc(2026, 12, 28, 23, 53), '今日 08:53'),
        (DateTime.utc(2026, 12, 28, 12, 4), '昨日 21:04'),
        (DateTime.utc(2026, 12, 26, 12, 4), '12月26日 21:04'),
        (DateTime.utc(2025, 12, 26, 12, 4), '2025年12月26日 21:04'),
      ]) {
        expect(compactTime(at, today), text);
      }
    });
  });

  final panel = find.byKey(const Key('sync-panel'));
  String label(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('sync-label'))).data!;

  /// 左下の、朱の「失敗 N件」。失敗がなければ行ごと出ない。
  final failures = find.byKey(const Key('nav-failures'));

  /// 取り消せる依頼を1件送る（1行目の行の完了）。
  Future<String> send(WidgetTester tester, SeedAccess access, int index) async {
    await press(tester, find.byKey(Key('resolve-${seedTag(_seeds, index)}')));
    return access.requests.keys.last;
  }

  group('反映待ちの欄', () {
    testWidgets('左下に件数を出し、押すと待っているものを1件ずつ取り消せる', (tester) async {
      final (_, access) = await startNext(tester, _seeds);
      expect(label(tester), '反映待ちなし');
      final first = await send(tester, access, 0),
          second = await send(tester, access, 1);
      expect(label(tester), '反映待ち 2件');
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      // 広い画面では、押したボタンの近くに重ねて出す。
      expect(find.byKey(const Key('hub-panel')), findsOne);
      for (final id in [first, second]) {
        expect(find.byKey(Key('sync-item-$id')), findsOne);
      }
      await press(tester, find.byKey(Key('sync-withdraw-$first')));
      await settleRows(tester);
      // 印や報告は同じ操作をやり直せるので、確かめずに取り消す。
      expect(find.byKey(const Key('confirm-action')), findsNothing);
      expect(access.requests.keys, [second]);
      expect(panel, findsOne);
      expect(find.byKey(Key('sync-item-$first')), findsNothing);
      await press(tester, find.byKey(Key('sync-withdraw-$second')));
      expect(find.textContaining('ぜんぶMac miniが受け取っています'), findsOne);
      await tester.tapAt(const Offset(900, 60));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(label(tester), '反映待ちなし');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('書いた文ごと消える依頼は、確かめてから取り消す', (tester) async {
      final (_, access) = await startNext(tester, _seeds);
      await press(tester, find.byKey(const Key('next-quick-add')));
      await tester.enterText(find.byKey(const Key('next-quick-add')), '電池を買う');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final id = access.requests.keys.single;
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(Key('sync-withdraw-$id')));
      await press(tester, find.text('やめる'));
      expect(access.requests, hasLength(1));
      await press(tester, find.byKey(Key('sync-withdraw-$id')));
      await press(tester, find.byKey(const Key('confirm-action')));
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('断られた依頼と、AIが読めなかったメモを、失敗として示す', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final id = await send(tester, access, 0);
      access.refuse(id);
      access.files = _unread(access.files, 2);
      await c.reload();
      await tester.pumpAndSettle();
      // 失敗は、反映の様子とは別の行に、朱で出す。
      expect(
        find.descendant(of: failures, matching: find.text('失敗 2件')),
        findsOne,
      );
      expect(label(tester), '反映待ちなし');
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          '受け付けられなかったものが1件あります。AIが読めなかったメモが1件あります。「確認」の先頭で、理由と、次にできることを確かめられます。',
        ),
        findsOne,
      );
      await press(tester, find.byKey(const Key('sync-review')));
      expect(panel, findsNothing);
      expect(topTitle(tester), '確認');
      expect(
        tester.widget<Text>(find.byKey(const Key('confirm-kind'))).data,
        startsWith('失敗'),
      );
      // 左下の行を押しても、同じところへ移る。
      await openPage(tester, 'next');
      await press(tester, failures);
      expect(topTitle(tester), '確認');
      expect(tester.takeException(), isNull);
    });

    for (final size in [const Size(960, 900), const Size(844, 390)]) {
      testWidgets(
        '印だけに縮めた並びでも、失敗の印は流さずに見え、縦にそろう（${size.width.toInt()}×${size.height.toInt()}）',
        (tester) async {
          await startNext(
            tester,
            _seeds,
            size: size,
            change: (files) => _unread(files, 2),
          );
          final sync = find.byKey(const Key('nav-sync')),
              write = find.byKey(const Key('new-memo'));
          expect(failures.hitTestable(), findsOne);
          expect(tester.getBottomLeft(failures).dy, lessThan(size.height));
          for (final other in [sync, write]) {
            expect(
              tester.getCenter(failures).dx,
              moreOrLessEquals(tester.getCenter(other).dx, epsilon: .5),
            );
          }
          // Tabは、書く → 画面の一覧 → 失敗と反映の様子の順。
          final order = <String>[];
          for (var i = 0; i < 12; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            final at = FocusManager.instance.primaryFocus!.context!;
            for (final name in [
              'new-memo',
              'nav-next',
              'nav-home',
              'nav-failures',
            ]) {
              bool inside(Element e) {
                var found = false;
                at.visitAncestorElements((a) {
                  found = a == e;
                  return !found;
                });
                return found;
              }

              if (find
                      .byKey(Key(name))
                      .evaluate()
                      .any((e) => e == at || inside(e)) &&
                  !order.contains(name)) {
                order.add(name);
              }
            }
          }
          expect(order, hasLength(3), reason: '$order');
          expect(order.first, 'new-memo');
          expect(order.last, 'nav-failures');
          expect(tester.takeException(), isNull);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      );
    }

    testWidgets('狭い画面では、画面の中で開いたところ（種類の画面・今日やることを選ぶ画面）でも、反映の様子を右上に出す', (
      tester,
    ) async {
      await startNext(
        tester,
        const [..._seeds, Seed('冊子の判型をどうするか', kind: SeedKind.open, day: 2)],
        size: const Size(390, 844),
        change: (files) => _unread(files, 2),
      );
      final mark = find.byKey(const Key('bar-sync'));
      Future<void> opens() async {
        await tester.tap(mark.hitTestable());
        await tester.pumpAndSettle();
        expect(panel, findsOne);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
      }

      await openPage(tester, 'review');
      if (find.byKey(const Key('confirm-list-open')).evaluate().isNotEmpty) {
        await press(tester, find.byKey(const Key('confirm-list-open')));
      }
      await press(tester, find.byKey(const Key('confirm-group-open')));
      await settleRows(tester);
      expect(find.byKey(const Key('confirm-group-back')), findsOne);
      await opens();
      await openPage(tester, 'home');
      await press(tester, find.byKey(const Key('today-pick')));
      await settleRows(tester);
      expect(find.byKey(const Key('pick-count')), findsOne);
      await opens();
      expect(find.byKey(const Key('pick-count')), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('ほかの端末から保存した依頼は、取り消せないことを示す', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final id = await send(tester, access, 0);
      final raw = access.requests[id]!,
          other = id.replaceRange(
            id.length - 1,
            null,
            id.endsWith('0') ? '1' : '0',
          );
      access.files = {
        ...access.files,
        'Input/$other.md': raw.replaceAll(id, other),
      };
      await c.reload();
      await tester.pumpAndSettle();
      expect(label(tester), '反映待ち 2件');
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      final line = find.byKey(Key('sync-item-$other'));
      expect(
        find.descendant(of: line, matching: find.text('ほかの端末から')),
        findsOne,
      );
      expect(find.byKey(Key('sync-withdraw-$other')), findsNothing);
      expect(find.byKey(Key('sync-withdraw-$id')), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('食い違った依頼や、新しい形式の記録があるときは、ぜんぶ受け取ったとは言わない', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final id = await send(tester, access, 0), before = access.files;
      final note = find.byKey(const Key('sync-note'));
      Future<void> shows(String state) async {
        await c.reload();
        await tester.pumpAndSettle();
        expect(c.repository!.intake.single.state, state);
        // この端末では手当てできないので、失敗には数えず、どこで見られるかを伝える。
        expect(label(tester), '反映待ちなし');
        await tester.tap(find.byKey(const Key('nav-sync')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('sync-failures')), findsNothing);
        expect(tester.widget<PhraseText>(note).data, '反映を待っているものはありません。');
        expect(
          tester.widget<PhraseText>(find.byKey(const Key('sync-others'))).data,
          'ほかの端末の分など、片付いていないものが1件、送ったものの一覧にあります。',
        );
        await tester.tapAt(const Offset(900, 60));
        await tester.pumpAndSettle();
      }

      access.refuse(id, conflict: true);
      await shows('conflict');
      access.files = {
        ...before,
        '90_system/intake/$id.json': jsonEncode({
          'schema_version': 99,
          'request_id': id,
        }),
      };
      await shows('unknown');
      expect(tester.takeException(), isNull);
    });

    testWidgets('断られた依頼は、確かめる画面へ案内し、ほかの端末のものは手当てを求めない', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final id = await send(tester, access, 0), raw = access.requests[id]!;
      access.refuse(id);
      await c.reload();
      await tester.pumpAndSettle();
      expect(failures, findsOne);
      // 同じ依頼を、ほかの端末が保存していたことにする。
      final other = id.replaceRange(
        id.length - 1,
        null,
        id.endsWith('0') ? '1' : '0',
      );
      access.requests
        ..clear()
        ..[other] = raw.replaceAll(id, other);
      access.refuse(other);
      await c.reload();
      await tester.pumpAndSettle();
      expect(c.repository!.intake.single.state, 'rejected');
      expect(failures, findsNothing);
      expect(label(tester), '反映待ちなし');
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sync-failures')), findsNothing);
      expect(find.textContaining('片付いていないものが1件'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('保存を確かめられていない依頼は、取り消す代わりに、確かめることを求める', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      access.unsure = true;
      final id = await send(tester, access, 0);
      expect(c.pending, hasLength(1));
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sync-unconfirmed')), findsOne);
      final line = find.byKey(Key('sync-item-$id'));
      expect(
        find.descendant(of: line, matching: find.text('保存を確かめていません')),
        findsOne,
      );
      expect(find.byKey(Key('sync-withdraw-$id')), findsNothing);
      expect(find.textContaining('この端末には保存してあります。'), findsOne);
      await press(tester, find.byKey(const Key('sync-pending')));
      expect(panel, findsNothing);
      expect(topTitle(tester), '送ったものの一覧');
      expect(tester.takeException(), isNull);
    });

    testWidgets('書き込めなかった依頼があるときは、ぜんぶ受け取ったとは言わない', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      access.full = true;
      await press(tester, find.byKey(Key('resolve-${seedTag(_seeds, 0)}')));
      expect(access.requests, isEmpty);
      expect(c.pending.single.missing, isTrue);
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sync-unconfirmed')), findsOne);
      expect(find.text('反映を待っているものはありません。'), findsOne);
      expect(find.textContaining('ぜんぶMac miniが受け取っています'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('この版で読めない依頼があるときは、件数と確かめることを示す', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final id = await send(tester, access, 0), raw = access.requests[id]!;
      // 新しい版のアプリが、別の端末から書いた依頼。
      access.requests[id] = raw.replaceFirst(
        'item-resolution',
        'item-brandnew',
      );
      expect(access.requests[id], isNot(raw));
      await c.reload();
      await tester.pumpAndSettle();
      expect(c.repository!.intake, isEmpty);
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      String text(String name) =>
          tester.widget<PhraseText>(find.byKey(Key(name))).data!;
      expect(text('sync-unreadable'), contains('この版のアプリでは読めない依頼が1件あります。'));
      expect(text('sync-note'), isNot(contains('ぜんぶMac miniが受け取っています')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('読み直しに失敗した後は、ぜんぶ受け取ったとは言わない', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final note = find.byKey(const Key('sync-note'));
      Future<String> open() async {
        await tester.tap(find.byKey(const Key('nav-sync')));
        await tester.pumpAndSettle();
        final text = tester.widget<PhraseText>(note).data!;
        await tester.tapAt(const Offset(900, 60));
        await tester.pumpAndSettle();
        return text;
      }

      expect(await open(), contains('ぜんぶMac miniが受け取っています'));
      access.broken = true;
      await c.reload();
      await tester.pumpAndSettle();
      expect(c.error, isNotNull);
      expect(await open(), isNot(contains('ぜんぶMac miniが受け取っています')));
      expect(tester.takeException(), isNull);
    });

    testWidgets('長く反映がなければ、遅れていることと確かめることを示す', (tester) async {
      tester.view.physicalSize = const Size(1280, 1600);
      tester.view.devicePixelRatio = 1;
      final now = DateTime.now(),
          access = SeedAccess(
            _reflectedAt(
              nextVault(_seeds),
              now.subtract(const Duration(hours: 34, minutes: 10)),
            ),
          ),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(() {
        c.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(ContextHubApp(controller: c));
      await tester.pumpAndSettle();
      await c.activate(const VaultLocation('vault', '見本のVault'));
      await tester.pumpAndSettle();
      expect(label(tester), '34時間、反映なし');
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      final late = find.descendant(
        of: panel,
        matching: find.textContaining('34時間返事がありません'),
      );
      expect(late, findsOne);
      expect(find.byKey(const Key('sync-last')), findsOne);
      // 読み直している間も、遅れていることの知らせは消えない。
      access.delay = const Duration(milliseconds: 400);
      await tester.tap(find.byKey(const Key('sync-reload')));
      await passTime(tester, const Duration(milliseconds: 200));
      expect(find.text('読み込んでいます…'), findsOne);
      expect(late, findsOne);
      expect(label(tester), '34時間、反映なし');
      access.delay = Duration.zero;
      await tester.pumpAndSettle();
      // 反映が届いたら、読み直すだけで元に戻る。
      access.files = _reflectedAt(access.files, now);
      await press(tester, find.byKey(const Key('sync-reload')));
      expect(find.textContaining('返事がありません'), findsNothing);
      expect(label(tester), '反映待ちなし');
      expect(tester.takeException(), isNull);
    });

    testWidgets('件数が多ければ12件まで並べ、残りは送ったものの一覧で見る', (tester) async {
      final (c, access) = await startNext(tester, _seeds);
      final id = await send(tester, access, 0), raw = access.requests[id]!;
      const letters = 'ABCDEFGHJKMNPQ';
      access.files = {
        ...access.files,
        for (final x in letters.split(''))
          if (id.replaceRange(id.length - 1, null, x) case final other
              when other != id)
            'Input/$other.md': raw.replaceAll(id, other),
      };
      await c.reload();
      await tester.pumpAndSettle();
      final all = c.repository!.intake
          .where((s) => s.state == 'waiting')
          .length;
      expect(all, greaterThan(12));
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      expect(find.text('ほか${all - 12}件'), findsOne);
      await press(tester, find.byKey(const Key('sync-more')));
      expect(topTitle(tester), '送ったものの一覧');
      expect(tester.takeException(), isNull);
    });
  });

  group('画面の幅', () {
    testWidgets('狭い画面では、示すことがあるときだけ右上に出し、下から面を開く', (tester) async {
      final (_, access) = await startNext(
        tester,
        _seeds,
        size: const Size(390, 844),
      );
      final button = find.byKey(const Key('bar-sync'));
      expect(button, findsNothing);
      final id = await send(tester, access, 0);
      expect(button, findsOne);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(panel, findsOne);
      expect(find.byKey(const Key('hub-panel')), findsNothing);
      await press(tester, find.byKey(Key('sync-withdraw-$id')));
      // 画面下の案内は面に隠れるので、面の中にも同じ文を出す。
      expect(
        tester.widget<Text>(find.byKey(const Key('panel-result'))).data,
        '「${_seeds[0].text}」を取り消しました。',
      );
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('間に合わなかった取り消しは、狭い画面でも3日の間は知らせ、そのあとも「記録」から確かめられる', (
      tester,
    ) async {
      final (c, access) = await startNext(
        tester,
        _seeds,
        size: const Size(390, 844),
      );
      final button = find.byKey(const Key('bar-sync')),
          id = await send(tester, access, 0),
          raw = access.requests[id]!;
      await tester.tap(button);
      await tester.pumpAndSettle();
      await press(tester, find.byKey(Key('sync-withdraw-$id')));
      expect(find.byKey(const Key('sync-missed')), findsNothing);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(button, findsNothing);

      // 取り消す前の依頼を、Mac miniが受け取っていた。
      access.requests[id] = raw;
      access.accept(id);
      access.requests.remove(id);
      await c.reload();
      await tester.pumpAndSettle();
      expect(c.reflection.label, '取り消せなかった 1件');
      expect(button, findsOne);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('sync-missed')), findsOne);
      await press(tester, find.byKey(const Key('sync-missed-open')));
      expect(topTitle(tester), '送ったものの一覧');
      final row = find.byKey(Key('withdrawn-$id'));
      expect(
        find.descendant(of: row, matching: find.text('取り消しが間に合いませんでした')),
        findsOne,
      );

      // 3日を過ぎたら、右上では知らせない。
      const file = 'withdrawn.json';
      final rows = access.states[file]!,
          at = c.withdrawnRequests.single.at,
          before = at.subtract(const Duration(days: 3, minutes: 1));
      access.states[file] = rows.replaceAll(
        at.toUtc().toIso8601String(),
        before.toUtc().toIso8601String(),
      );
      expect(access.states[file], isNot(rows));
      await c.reload();
      await tester.pumpAndSettle();
      await openPage(tester, 'recent');
      expect(button, findsNothing);
      await openRecordNav(tester);
      await press(tester, find.byKey(const Key('records-intake')));
      expect(topTitle(tester), '送ったものの一覧');
      await tapShown(tester, row);
      expect(row, findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('左の並びを印だけにした幅でも、件数を添えて開ける', (tester) async {
      final semantics = tester.ensureSemantics();
      final (_, access) = await startNext(
        tester,
        _seeds,
        size: const Size(900, 1000),
      );
      expect(find.byKey(const Key('sync-label')), findsNothing);
      // 本文の画面の重なりが、左の並びを読み上げから外さない。
      expect(
        find.semantics.byPredicate((n) => n.tooltip == '見た目と設定'),
        findsOne,
      );
      expect(find.semantics.byLabel('反映の様子: 反映待ちなし'), findsOne);
      final id = await send(tester, access, 0);
      expect(find.semantics.byLabel('反映の様子: 反映待ち 1件'), findsOne);
      expect(
        find.descendant(
          of: find.byKey(const Key('nav-sync')),
          matching: find.text('1'),
        ),
        findsOne,
      );
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key('sync-item-$id')), findsOne);
      semantics.dispose();
      expect(tester.takeException(), isNull);
    });
  });
}
