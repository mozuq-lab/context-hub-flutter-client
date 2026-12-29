import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/undo.dart'
    show takenNotice, unsavedNotice;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

const _wide = Size(1280, 1600), _phone = Size(390, 844);
String _day(int days) => addScheduleDays(hubToday(), days);

/// 書いた文が黙って消えないこと、1つの操作を2回送らないこと、取り消せたか・取り消せなかったかを正しく伝えることを確かめる。
void main() {
  final field = find.byKey(const Key('next-quick-add')),
      confirm = find.byKey(const Key('confirm-action')),
      undo = find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('取り消す'),
      );
  String written(WidgetTester tester) =>
      tester.widget<TextField>(field).controller!.text;
  Future<void> goTo(WidgetTester tester, String page) async {
    await tester.tap(find.byKey(Key('nav-$page')).last);
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester, String text) async {
    await tester.enterText(field, text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  Future<void> closeNotice(WidgetTester tester) async {
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    await tester.pumpAndSettle();
  }

  group('1行で足す欄の書きかけ', () {
    const seeds = [Seed('会場の見積もりを頼む'), Seed('次の会の議題を決める', day: 2)];
    const words = '席の並べ方の案を二つ書いておく';

    testWidgets('ほかの画面や設定を開いても、窓の幅を変えても残る', (tester) async {
      await startNext(tester, seeds);
      await tester.enterText(field, words);
      await tester.pumpAndSettle();
      for (final page in ['home', 'settings']) {
        await goTo(tester, page);
        await goTo(tester, 'next');
        expect(written(tester), words, reason: page);
      }
      for (final size in const [
        Size(900, 1000),
        Size(700, 1000),
        _phone,
        Size(844, 390),
        _wide,
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(written(tester), words, reason: '$size');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('別のVaultの欄には出さず、元のVaultに戻すと出す', (tester) async {
      final (c, _) = await startNext(tester, seeds);
      await tester.enterText(field, words);
      await tester.pumpAndSettle();
      await c.activate(const VaultLocation('other', '別のVault'));
      await tester.pumpAndSettle();
      expect(written(tester), isEmpty);
      await tester.enterText(field, '別のVaultの書きかけ');
      await c.useSample();
      await tester.pumpAndSettle();
      expect(written(tester), words);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Vaultを読めなくなっても残り、「もう一度読む」で元に戻る', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await tester.enterText(field, words);
      await tester.pumpAndSettle();
      access.broken = true;
      await c.reload();
      await tester.pumpAndSettle();
      expect(c.error, isNotNull);
      expect(written(tester), words);
      access.broken = false;
      // 広い画面の「次の一手」には上の帯がないので、知らせの中から読み直す。
      await press(tester, find.byKey(const Key('notice-reload')));
      expect(c.error, isNull);
      expect(find.byKey(const Key('notice-reload')), findsNothing);
      expect(written(tester), words);
      expect(tester.takeException(), isNull);
    });

    testWidgets('保存を待つ間に設定を開いても、保存できたことを知らせ、取り消すと欄に戻る', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      await tester.enterText(field, words);
      await tester.pumpAndSettle();
      access.delay = const Duration(milliseconds: 400);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('nav-settings')).last);
      await passTime(tester, const Duration(seconds: 3));
      expect(access.sent.single.body.trim(), words);
      expect(noticeText(tester), startsWith('「$words」を足しました。'));
      access.delay = Duration.zero;
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      await goTo(tester, 'next');
      expect(written(tester), words);
      expect(tester.takeException(), isNull);
    });

    testWidgets('保存を待つ間に設定を開いて、保存できなければ、知らせて欄に残す', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await tester.enterText(field, words);
      await tester.pumpAndSettle();
      access
        ..delay = const Duration(milliseconds: 400)
        ..broken = true;
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(const Key('nav-settings')).last);
      await passTime(tester, const Duration(seconds: 3));
      access
        ..delay = Duration.zero
        ..broken = false;
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(noticeText(tester), contains('書いた文は、「次の一手」の欄に残してあります。'));
      await c.reload();
      await tester.pumpAndSettle();
      await goTo(tester, 'next');
      expect(written(tester), words);
      expect(tester.takeException(), isNull);
    });

    testWidgets('書き込めなかった文は、その操作を破棄すると「くわしく足す」に戻る', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      access.full = true;
      await submit(tester, words);
      expect(access.requests, isEmpty);
      expect(noticeText(tester), unsavedNotice);
      expect(c.pending.single.missing, isTrue);
      access.full = false;
      await c.discardPending(c.pending.single.operationId);
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('next-add-action')));
      expect(find.byKey(const Key('action-restored')), findsOne);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('action-text')))
            .controller!
            .text,
        words,
      );
      expect(tester.takeException(), isNull);
    });

    for (final (name, size) in [('広い画面', _wide), ('狭い画面', _phone)]) {
      testWidgets('$name: 足した直後に取り消すと、書いた文を欄に戻す', (tester) async {
        final (_, access) = await startNext(tester, seeds, size: size);
        await submit(tester, words);
        expect(access.requests, hasLength(1));
        expect(written(tester), isEmpty);
        await tester.tap(undo);
        await tester.pumpAndSettle();
        // 書いた文は戻るので、確かめる画面は出さない。
        expect(confirm, findsNothing);
        expect(access.requests, isEmpty);
        expect(written(tester), words);
        expect(noticeText(tester), contains('欄に戻しました。'));

        // 次の文を書き始めていたら、上書きしない。
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        await tester.enterText(field, '次に書きたいこと');
        await tester.pumpAndSettle();
        await tester.tap(undo);
        await tester.pumpAndSettle();
        expect(access.requests, isEmpty);
        expect(written(tester), '次に書きたいこと');
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('続けて押しても、1件だけ送る', () {
    const seeds = [
      Seed('自分の行動'),
      Seed('読み取り一', kind: SeedKind.summary, day: 9),
      Seed('読み取り二', kind: SeedKind.summary, day: 8),
      Seed('読み取り三', kind: SeedKind.summary, day: 7),
      Seed('未定のメモ', project: unassignedScope, kind: SeedKind.summary, day: 6),
    ];
    Finder row(int index) =>
        find.byKey(Key('next-row-${seedTag(seeds, index)}'));
    Finder ring(int index) => find.descendant(
      of: row(index),
      matching: find.byWidgetPredicate(
        (w) => w.key.toString().contains('take-action-'),
      ),
    );
    Finder drop(int index) =>
        find.byKey(Key('candidate-drop-${seedTag(seeds, index)}'));

    for (final (name, target) in [('確定', ring), ('やらない', drop)]) {
      testWidgets('候補の$name: 行が詰まった直後の同じところは、上がってきた候補に効かせない', (tester) async {
        final (_, access) = await startNext(tester, seeds);
        await openCandidates(tester);
        final at = tester.getCenter(target(1).first);
        await tester.tapAt(at);
        await passTime(tester, const Duration(milliseconds: 200));
        expect(access.requests, hasLength(1));
        expect(row(1), findsNothing);
        // 上がってきた「読み取り二」の同じ操作が、同じところにある。
        expect(tester.getRect(target(2).first).contains(at), isTrue);
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        expect(access.requests, hasLength(1));
        expect(row(2), findsOne);
        // 少し待ってから押せば、次の候補に効く。
        await tester.pump(const Duration(seconds: 1));
        await tester.tapAt(at);
        await tester.pumpAndSettle();
        expect(access.requests, hasLength(2));
        expect(row(2), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('保存を待つ間にもう一度押しても1件だけ。別の候補は、続けて片付けられる', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      final done = tester.getCenter(
        find.byKey(Key('resolve-${seedTag(seeds, 0)}')),
      );
      access.delay = const Duration(milliseconds: 200);
      await tester.tapAt(done);
      await tester.tapAt(done);
      await passTime(tester, const Duration(seconds: 3));
      expect(access.requests, hasLength(1));
      access.delay = Duration.zero;
      await tester.pumpAndSettle();
      await openCandidates(tester);
      access.delay = const Duration(milliseconds: 200);
      final take = tester.getCenter(ring(1).first);
      await tester.tapAt(take);
      await tester.tapAt(take);
      await passTime(tester, const Duration(seconds: 3));
      expect(access.requests, hasLength(2));
      // 別の候補を続けて押した分は、どちらも送る。
      final first = tester.getCenter(drop(2)),
          second = tester.getCenter(drop(3));
      await tester.tapAt(first);
      await tester.tapAt(second);
      await passTime(tester, const Duration(seconds: 5));
      expect(access.requests, hasLength(4));
      access.delay = Duration.zero;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('「完了の前に確認する」をオンにすると、「やらない」も確かめてから送る', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await c.setConfirmComplete(true);
      await tester.pumpAndSettle();
      await openCandidates(tester);
      await press(tester, drop(1));
      expect(confirm, findsOne);
      await press(tester, find.text('やめる'));
      expect(access.requests, isEmpty);
      expect(row(1), findsOne);
      await press(tester, drop(1));
      await press(tester, confirm);
      expect(access.sent.single.meta['reason'], 'outdated');
      expect(row(1), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('「別のプロジェクトの話」は、理由を選んだ状態で外す画面を開く', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      await openCandidates(tester);
      await openRow(tester, row(1));
      await press(tester, find.byKey(const Key('pane-wrong-project')));
      await press(tester, find.byKey(const Key('exclude-submit')));
      expect(access.sent.single.meta['reason'], 'wrong-project');
      expect(noticeText(tester), contains('行き先を見直します。'));
      // プロジェクトの決まっていない候補には、出さない。
      await openRow(tester, row(4));
      expect(find.byKey(const Key('pane-take')), findsOne);
      expect(find.byKey(const Key('pane-wrong-project')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('反映待ちの取り消し', () {
    const seeds = [Seed('会場の見積もりを頼む'), Seed('次の会の議題を決める', day: 2)];
    String key(int index) => seedKey(seeds, index);

    /// 「反映待ち」を開いて、[id]の「取り消す」を押す。
    Future<void> withdraw(WidgetTester tester, String id) async {
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      await press(tester, find.byKey(Key('sync-withdraw-$id')));
    }

    for (final (name, words, save)
        in <(String, String, Future<Object?> Function(HubController c))>[
          (
            '任せるときのひとこと',
            '三社の比べ方を表にしてほしい',
            (c) => c.requestItemDelegation(
              'context-hub',
              key(0),
              since: hubToday(),
              to: 'AI',
              note: '三社の比べ方を表にしてほしい',
            ),
          ),
          (
            '手順',
            '候補の会場を書き出す',
            (c) => c.requestItemSteps(
              'context-hub',
              key(0),
              const ItemSteps(['候補の会場を書き出す', '電話で空きを聞く'], 0),
              seen: null,
            ),
          ),
          (
            '取りかかり中のひとこと',
            '二社目まで電話した',
            (c) => c.requestItemProgress(
              'context-hub',
              key(0),
              progress: (since: hubToday(), note: '二社目まで電話した'),
              expected: null,
            ),
          ),
          (
            '外したときの一言',
            '先方が手配してくれることになった',
            (c) => c.requestItemResolution(
              'context-hub',
              key(0),
              'exclude',
              reason: 'outdated',
              note: '先方が手配してくれることになった',
            ),
          ),
        ]) {
      testWidgets('書いた文のある依頼は、確かめてから消す（$name）', (tester) async {
        final (c, access) = await startNext(tester, seeds);
        await save(c);
        await tester.pumpAndSettle();
        final id = access.requests.keys.single;
        expect(access.requests[id], contains(words));
        await withdraw(tester, id);
        expect(find.text('取り消しますか'), findsOne);
        await press(tester, find.text('やめる'));
        expect(access.requests, hasLength(1));
        await press(tester, find.byKey(Key('sync-withdraw-$id')));
        await press(tester, confirm);
        expect(access.requests, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('印だけの依頼は、すぐに取り消して知らせる', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await c.requestItemEffort('context-hub', key(0), 'quick');
      await tester.pumpAndSettle();
      await withdraw(tester, access.requests.keys.single);
      expect(confirm, findsNothing);
      expect(access.requests, isEmpty);
      expect(noticeText(tester), '取り消しました。');
      expect(tester.takeException(), isNull);
    });

    testWidgets('右の欄からの取り消しも、書いた文があれば確かめる', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await c.requestItemDelegation(
        'context-hub',
        key(0),
        since: hubToday(),
        to: 'AI',
        note: '三社の比べ方を表にしてほしい',
      );
      await tester.pumpAndSettle();
      final id = access.requests.keys.single;
      await openNextRow(tester, seedTag(seeds, 0));
      await press(tester, find.byKey(Key('pane-withdraw-$id')));
      expect(find.text('取り消しますか'), findsOne);
      expect(access.requests, hasLength(1));
      await press(tester, confirm);
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('一覧を開いている間にMac miniが受け取っていたら、取り消せなかったことを伝える', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await c.requestItemEffort('context-hub', key(0), 'quick');
      await tester.pumpAndSettle();
      final id = access.requests.keys.single;
      await tester.tap(find.byKey(const Key('nav-sync')));
      await tester.pumpAndSettle();
      // 受け取った記録が同期で届いた（この端末は、まだ読み直していない）。
      access
        ..accept(
          id,
          result: {
            'projectId': 'context-hub',
            'itemKey': key(0),
            'effort': 'quick',
            'effortId': 'EFF-${'1' * 26}',
          },
        )
        ..delay = const Duration(milliseconds: 300);
      await tester.tap(find.byKey(Key('sync-withdraw-$id')));
      await passTime(tester, const Duration(seconds: 2));
      access.delay = Duration.zero;
      await tester.pumpAndSettle();
      expect(access.requests, hasLength(1));
      expect(noticeText(tester), takenNotice);
      expect(tester.takeException(), isNull);
    });

    testWidgets('確かめている間に受け取られたときも、取り消せなかったことを伝える', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await submit(tester, '電池を買う');
      await closeNotice(tester);
      final id = access.requests.keys.single;
      await withdraw(tester, id);
      expect(confirm, findsOne);
      access.accept(id, input: seedInput(9));
      await c.refreshQuietly();
      await tester.pumpAndSettle();
      await press(tester, confirm);
      expect(access.requests, hasLength(1));
      expect(noticeText(tester), takenNotice);
      expect(tester.takeException(), isNull);
    });
  });

  group('右の欄', () {
    testWidgets('見直す日より前の期日にすると、見直す日を外したことを知らせる', (tester) async {
      final seeds = [
        Seed('契約を見直す', marks: dueMark(_day(40), review: _day(20))),
        const Seed('ふつうの行動'),
      ];
      final (_, access) = await startNext(tester, seeds);
      await showInNext(tester, find.byKey(const Key('next-resting')));
      await press(tester, find.byKey(const Key('next-resting')));
      await openNextRow(tester, seedTag(seeds, 0));
      await press(tester, find.byKey(const Key('pane-due')));
      await press(tester, find.byKey(Key('pane-due-${_day(1)}')));
      expect(access.sent.single.meta['review_after'], isNull);
      expect(noticeText(tester), contains('見直す日'));
      expect(noticeText(tester), contains('外し'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ほかの端末で日付が変わっていたら、上書きせずに止める', (tester) async {
      const before = [Seed('契約を見直す'), Seed('ふつうの行動')];
      final (_, access) = await startNext(tester, before);
      await openNextRow(tester, seedTag(before, 0));
      await press(tester, find.byKey(const Key('pane-due')));
      // まだ読み直していない間に、ほかの端末で付けた見直す日が反映された。
      access.files = nextVault([
        Seed('契約を見直す', marks: dueMark(null, review: _day(1))),
        const Seed('ふつうの行動'),
      ]);
      await press(tester, find.byKey(Key('pane-due-${_day(1)}')));
      expect(access.requests, isEmpty);
      expect(noticeText(tester), isNotNull);
      expect(tester.takeException(), isNull);
    });

    for (final (name, size) in [('広い画面', _wide), ('狭い画面', _phone)]) {
      testWidgets('$name: 足したばかりの行を開いたまま反映されても、同じ行を出し続ける', (tester) async {
        const before = [Seed('ふつうの行動')],
            after = [Seed('ふつうの行動'), Seed('電池を買う', day: 3)];
        final (c, access) = await startNext(tester, before, size: size);
        await submit(tester, '電池を買う');
        await closeNotice(tester);
        final id = access.requests.keys.single;
        await openRow(tester, find.byKey(Key('pending-action-$id')));
        expect(find.byKey(const Key('pane-pending')), findsOne);
        access
          ..files = nextVault(after)
          ..accept(id, input: seedInput(1));
        await c.reload();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('pane-pending')), findsNothing);
        expect(find.byKey(const Key('next-sheet-gone')), findsNothing);
        // 反映された項目の操作が、そのまま使える。
        await press(tester, find.byKey(const Key('pane-done')));
        expect(access.sent.last.meta['item_key'], seedKey(after, 1));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('開いていた行がなくなっても、同じところに別の行の操作を出さない', (tester) async {
      const before = [
        Seed('片付く行動'),
        Seed('残る行動', day: 2),
        Seed('読み取り一', kind: SeedKind.summary, day: 9),
        Seed('読み取り二', kind: SeedKind.summary, day: 8),
      ];
      final (c, access) = await startNext(tester, before);
      await openNextRow(tester, seedTag(before, 0));
      final at = tester.getCenter(find.byKey(const Key('pane-done')));
      // ほかの端末で片付いて、行がなくなった。
      access.files = nextVault(before.sublist(1));
      await c.reload();
      await tester.pump();
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
