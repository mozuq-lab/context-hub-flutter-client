import 'dart:async';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/storage/capture_service.dart'
    show CaptureDraft;
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/save_checks.dart'
    show DiscardUnsavedButton;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_answers_test.dart' show said, words;
import 'confirm_page_test.dart'
    show answer, at, decide, phone, settleCard, startConfirm, tagOf, text;
import 'confirm_vault.dart';
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'today_page_test.dart' show undo;

/// 「確認」で書いた文と送った答えが、保存の失敗・途中で画面を移ること・Mac miniでの失敗のどれでも、黙って消えないことを確かめる。

const _asked = 'Claude Codeからの質問';

TextField _field(WidgetTester t, String key) => t.widget<TextField>(at(key));
String _typed(WidgetTester t, String key) => _field(t, key).controller!.text;

/// 止まっているプロジェクトを「終わりにする」で終える画面を、質問の答えから開く。
Future<void> _finish(WidgetTester t) async {
  await decide(t, 'stall', 'stall-rest-garden');
  expect(at('project-status-note-field'), findsOneWidget);
}

/// 残っている項目の行き先を選ぶ。
Future<void> _choose(WidgetTester t, String tag, String to) async {
  await press(t, at('project-status-choice-$tag'));
  await t.tap(find.text(to).last);
  await t.pumpAndSettle();
}

/// 選んである行き先（`keep`・`resolve`・`move:<id>`）。
String? _chosen(WidgetTester t, String tag) =>
    t.widget<DropdownButton<String>>(at('project-status-choice-$tag')).value;

void main() {
  group('質問の答え', () {
    testWidgets('送っている間は欄に書けず、送れたら空に、送れなければ書いた文のままにする', (t) async {
      final (_, access) = await startConfirm(t);
      await openCard(t, _asked);
      await t.enterText(at('confirm-words'), '題は手書きに');
      await t.pumpAndSettle();
      expect(_field(t, 'confirm-words').readOnly, isFalse);
      access.full = true;
      await answer(t, 'send');
      expect(noticeText(t), startsWith('保存できたか確かめられません。'));
      expect(access.requests, isEmpty);
      expect(words(t), '題は手書きに');
      expect(_field(t, 'confirm-words').readOnly, isFalse);
    });

    testWidgets('送っている間に続きを打っても、送った文と欄の文が食い違わない', (t) async {
      final (_, access) = await startConfirm(t);
      await openCard(t, _asked);
      await t.enterText(at('confirm-words'), '題は手書きに');
      await t.pumpAndSettle();
      access.delay = const Duration(milliseconds: 300);
      await t.ensureVisible(at('confirm-send'));
      await t.pumpAndSettle();
      await t.tap(at('confirm-send'));
      await t.pump(const Duration(milliseconds: 50));
      expect(_field(t, 'confirm-words').readOnly, isTrue);
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await settleCard(t);
      expect(access.sent.single.body.trim(), '題は手書きに');
      expect(said('「題は手書きに」と答えた'), findsOneWidget);
      await undo(t);
      await openCard(t, _asked);
      expect(words(t), '題は手書きに');
    });

    for (final (name, button) in [
      ('選んで答える', 'confirm-choice-0'),
      ('答えなくてよいとする', 'confirm-dismiss'),
    ]) {
      testWidgets('書きかけのまま$nameと欄は空になり、取り消すと戻る', (t) async {
        final (_, access) = await startConfirm(t);
        await openCard(t, _asked);
        await t.enterText(at('confirm-words'), '題は手書きに');
        await t.pumpAndSettle();
        await press(t, at(button));
        await settleCard(t);
        expect(access.requests, hasLength(1));
        await undo(t);
        expect(access.requests, isEmpty);
        expect(noticeText(t), '取り消しました。書いた文は、欄に戻しました。');
        await openCard(t, _asked);
        expect(words(t), '題は手書きに');
      });
    }

    testWidgets('伏せ字にして送った答えは、「今回の答え」にも伏せ字で出す', (t) async {
      const secret = 'sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123';
      final (_, access) = await startConfirm(t);
      await openCard(t, _asked);
      await t.enterText(at('confirm-words'), '鍵は$secret');
      await t.pumpAndSettle();
      await press(t, at('confirm-send'));
      await t.tap(at('secret-redact'));
      await settleCard(t);
      expect(access.sent.single.body, isNot(contains(secret)));
      expect(said('「鍵は[伏せ字:APIキー]」と答えた'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) => w is PhraseText && (w.data ?? '').contains('sk-ant'),
        ),
        findsNothing,
      );
    });
  });

  group('プロジェクトを休む・終える画面', () {
    final tag = tagOf(ConfirmSeed.stalled);

    testWidgets('保存できなかったときは、書いたことと選んだことを残し、開き直すと続きから始められる', (t) async {
      final (_, access) = await startConfirm(t);
      await _finish(t);
      await t.enterText(at('project-status-note-field'), '春まで休む');
      await _choose(t, tag, '完了にする');
      access.full = true;
      await press(t, at('project-status-submit'));
      await settleRows(t);
      expect(
        noticeText(t),
        allOf(contains('「庭の手入れ」の状態は変えていません'), endsWith('書いたことは、残してあります。')),
      );
      expect(access.requests, isEmpty);

      ScaffoldMessenger.of(t.element(at('stall-rest-garden'))).clearSnackBars();
      await press(t, at('stall-rest-garden'));
      expect(_typed(t, 'project-status-note-field'), '春まで休む');
      expect(_chosen(t, tag), 'resolve');

      // 外側を押して閉じても残し、「やめる」で捨てる。
      await t.tapAt(const Offset(4, 4));
      await settleRows(t);
      expect(noticeText(t), '書いたことは、残してあります。もう一度開くと、続きから書けます。');
      ScaffoldMessenger.of(t.element(at('stall-rest-garden'))).clearSnackBars();
      await press(t, at('stall-rest-garden'));
      expect(_typed(t, 'project-status-note-field'), '春まで休む');
      await t.tap(find.text('やめる'));
      await settleRows(t);
      await press(t, at('stall-rest-garden'));
      expect(_typed(t, 'project-status-note-field'), isEmpty);
      expect(_chosen(t, tag), 'keep');
    });

    testWidgets('項目だけを片付けられて、状態を変えられなかったときは、どちらがどうなったかを伝える', (t) async {
      final (_, access) = await startConfirm(t);
      await _finish(t);
      await t.enterText(at('project-status-note-field'), '春まで休む');
      await _choose(t, tag, '完了にする');
      access.afterWrite = () => access.full = true;
      await press(t, at('project-status-submit'));
      await settleRows(t);
      expect(
        noticeText(t),
        allOf(
          startsWith('残っていた1件は片付けましたが、「庭の手入れ」の状態を変えられたかは、確かめられません。'),
          endsWith('書いたことは、残してあります。'),
        ),
      );
      expect(access.sent.single.meta['operation'], 'item-resolution');
    });

    testWidgets('項目を片付けた後にVaultが切り替わったら、残りを別のVaultへ送らない', (t) async {
      final (c, access) = await startConfirm(t);
      await _finish(t);
      await t.enterText(at('project-status-note-field'), '春まで休む');
      await _choose(t, tag, '完了にする');
      access.delay = const Duration(milliseconds: 500);
      await t.tap(at('project-status-submit'));
      await switchWhileReading(t, c, access);
      expect(access.sent.single.meta['operation'], 'item-resolution');
      expect(
        noticeText(t),
        '残っていた1件は片付けましたが、「庭の手入れ」の状態は変えていません（Vaultが切り替わりました。）。書いたことは、残してあります。',
      );
    });

    testWidgets('休みにした後に取り消すと、書いたことが戻る', (t) async {
      final (_, access) = await startConfirm(t);
      await _finish(t);
      await t.enterText(at('project-status-note-field'), '春まで休む');
      await press(t, at('project-status-submit'));
      await settleRows(t);
      expect(access.sent.single.meta['operation'], 'project-status');
      await undo(t);
      expect(access.requests, isEmpty);
      expect(noticeText(t), '取り消しました。書いたことは、もう一度開くと残っています。');
      ScaffoldMessenger.of(t.element(at('confirm-group-title')))
          .clearSnackBars();
      await press(t, at('stall-rest-garden'));
      expect(_typed(t, 'project-status-note-field'), '春まで休む');
    });

    testWidgets('一緒に片付けた分だけが先に受け取られていても、取り消すと、書いたことは戻る', (t) async {
      final (_, access) = await startConfirm(t);
      await _finish(t);
      await t.enterText(at('project-status-note-field'), '春まで休む');
      await _choose(t, tag, '完了にする');
      await press(t, at('project-status-submit'));
      await settleRows(t);
      final [item, status] = [...access.requests.keys];
      access.accept(
        item,
        result: {
          'projectId': 'garden',
          'itemKey': access.sent.first.meta['item_key'],
          'action': 'resolve',
          'resolutionId': ulidId('RES', 7),
        },
      );
      await undo(t);
      expect(access.requests.keys, [item]);
      expect(
        (item == status, access.sent.single.meta['operation']),
        (false, 'item-resolution'),
      );
      expect(
        noticeText(t),
        startsWith(
          '1件は取り消しました。書いたことは、もう一度開くと残っています。残りの1件は、Mac miniが既に受け取っているため、',
        ),
      );
      ScaffoldMessenger.of(t.element(at('confirm-group-title')))
          .clearSnackBars();
      await press(t, at('stall-rest-garden'));
      expect(_typed(t, 'project-status-note-field'), '春まで休む');
    });
  });

  group('途中で画面を移る', () {
    testWidgets('方針をまとめて送っている途中で設定を開いても、送ったものは「今回の答え」に残る', (t) async {
      final (c, access) = await startConfirm(t);
      await press(t, at('confirm-group-policy'));
      await settleRows(t);
      await press(t, at('policy-drop-rest'));
      await settleRows(t);
      access.delay = const Duration(milliseconds: 200);
      await t.tap(at('policy-drop-sure'));
      await t.pump(const Duration(milliseconds: 50));
      c.openPage('settings');
      await passTime(t, const Duration(seconds: 8));
      access.delay = Duration.zero;
      await settleRows(t);
      expect(access.requests, hasLength(3));
      // 移った先の画面でも、結果を案内して、取り消せる。
      expect(noticeText(t), '3件を、候補から外しました。メモは残っています。');
      expect(find.widgetWithText(SnackBarAction, '取り消す'), findsOneWidget);
      await openPage(t, 'review');
      await settleRows(t);
      expect(said('方針の候補3件を外した'), findsOneWidget);
      // ここから、まとめて取り消せる。
      await press(t, at('answer-cancel-${access.requests.keys.first}'));
      await settleCard(t);
      expect(access.requests, isEmpty);
    });

    testWidgets('送っている途中で画面を移り、保存できたか確かめられなかったら、「送っていません」とは言わない', (t) async {
      const seeds = [Seed('一つ目'), Seed('二つ目', day: 2)];
      final (c, access) = await startNext(t, seeds);
      access
        ..delay = const Duration(seconds: 2)
        ..unsure = true;
      for (final i in [0, 1]) {
        await t.tap(at('resolve-${seedTag(seeds, i)}'));
        await passTime(t, const Duration(milliseconds: 700));
      }
      // 1件目を書く前に、画面を移る。
      final notices = await leaveWhileSending(t, c, access);
      expect(c.pending, hasLength(1));
      // 1件目は書けたが、読み返せない。2件目は、送る前に画面を移っている。
      expect(
        notices,
        contains(
          '保存できたか確かめられません。「反映待ち」で確かめてください。'
          '送る前に画面を移ったため、最後に押した1件は、送っていません。もう一度押してください。',
        ),
      );
    });

    testWidgets('送っている途中で画面を移り、送れなかったら、移った先の画面でその理由を伝える', (t) async {
      const seeds = [Seed('一つ目'), Seed('二つ目', day: 2), Seed('三つ目', day: 3)];
      final (c, access) = await startNext(t, seeds);
      access.delay = const Duration(seconds: 2);
      for (final i in [0, 1]) {
        await t.tap(at('resolve-${seedTag(seeds, i)}'));
        await passTime(t, const Duration(milliseconds: 700));
      }
      // 1件目は、送る前の読み直しで、ほかの端末で片付いていたと分かる。
      access.files = nextVault(seeds.sublist(1));
      final notices = await leaveWhileSending(t, c, access);
      expect(access.requests, isEmpty);
      // 2件目は、送る前に画面を移っている。
      expect(
        notices,
        contains(
          '「一つ目」は送れませんでした（現状が更新されています。表示を確認してから操作してください。）。'
          '送る前に画面を移ったため、最後に押した1件は、送っていません。もう一度押してください。',
        ),
      );
    });

    testWidgets('カードの答えも、送る前に画面を移ったら、送っていないと伝える', (t) async {
      final (c, access) = await startConfirm(t);
      await openCard(t, '返事が来たかも');
      access.delay = const Duration(seconds: 2);
      // 読み直している間に答えた分は、終わるのを待って送る。
      final reading = c.reload();
      await t.pump();
      await t.tap(at('confirm-came'));
      await passTime(t, const Duration(milliseconds: 700));
      final notices = await leaveWhileSending(t, c, access);
      await reading;
      expect(access.requests, isEmpty);
      expect(notices, contains('送る前に画面を移ったため、最後に押した1件は、送っていません。もう一度押してください。'));
    });

    testWidgets('続けて押した丸のうち、送る前に画面を移った分は、送っていないと伝える', (t) async {
      const seeds = [Seed('一つ目'), Seed('二つ目', day: 2), Seed('三つ目', day: 3)];
      final (c, access) = await startNext(t, seeds);
      access.delay = const Duration(seconds: 2);
      for (final i in [0, 1, 2]) {
        await t.tap(at('resolve-${seedTag(seeds, i)}'));
        await passTime(t, const Duration(milliseconds: 700));
      }
      final notices = await leaveWhileSending(t, c, access);
      // 送り始めていた1件目は、最後まで送り、送れたことも伝える。
      expect(access.requests, hasLength(1));
      expect(
        notices,
        contains('「一つ目」を完了にしました。送る前に画面を移ったため、最後に押した2件は、送っていません。もう一度押してください。'),
      );
    });
  });

  testWidgets('続けて押した丸のうち、送る前にVaultを切り替えた分は、送っていないと伝える', (t) async {
    const seeds = [Seed('一つ目'), Seed('二つ目', day: 2)];
    final (c, access) = await startNext(t, seeds);
    access.delay = const Duration(milliseconds: 500);
    for (final i in [0, 1]) {
      await t.tap(at('resolve-${seedTag(seeds, i)}'));
      await passTime(t, const Duration(milliseconds: 100));
    }
    // 1件目を保存し終えて、2件目を送り始める前。
    for (var i = 0; i < 100 && (access.requests.isEmpty || c.saving); i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    unawaited(c.activate(const VaultLocation('other', '別のVault')));
    await passTime(t, const Duration(seconds: 3));
    access.delay = Duration.zero;
    await t.pumpAndSettle();
    expect(access.requests, hasLength(1));
    expect(
      noticeText(t),
      '「一つ目」を完了にしました。送る前にVaultを切り替えたため、最後に押した1件は、送っていません。元のVaultを開いて、もう一度押してください。',
    );
  });

  group('失敗を見に来たとき', () {
    for (final (name, size) in [
      ('左の並びの面', const Size(1280, 2000)),
      ('狭い画面の右上の面', phone),
    ]) {
      testWidgets('質問の書きかけがあっても、$nameの「失敗」からは、失敗のカードを先に出す', (t) async {
        final (c, access) = await startConfirm(t, size: size);
        final sent = await c.save(
          const CaptureDraft(
            operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c23',
            text: '会場の下見に行く。',
            kind: 'memo',
            project: 'context-hub',
          ),
        );
        await openCard(t, _asked);
        await t.enterText(at('confirm-words'), '題は手書きに');
        await t.pumpAndSettle();
        access.refuse(sent.requestId);
        await c.reload();
        await settleCard(t);
        // 書いている間は、失敗が届いても替えない。
        expect(text(t, 'confirm-kind'), _asked);
        final side = at('nav-sync');
        await press(t, side.evaluate().isEmpty ? at('bar-sync') : side);
        await press(t, at('sync-review'));
        await settleCard(t);
        expect(text(t, 'confirm-kind'), startsWith('失敗'));
        // 失敗を片付けたら、次は読めなかったメモ、その次に書きかけの質問。
        await press(t, at('confirm-clear'));
        await press(t, at('confirm-action'));
        await settleCard(t);
        expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
        await press(t, at('confirm-later'));
        await settleCard(t);
        expect(text(t, 'confirm-kind'), _asked);
        expect(words(t), '題は手書きに');
      });
    }

    testWidgets('欄に止まったまま画面を移って戻ったら、何も書いていない質問を先に出し続けない', (t) async {
      final (c, access) = await startConfirm(t);
      final sent = await c.save(
        const CaptureDraft(
          operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c24',
          text: '会場の下見に行く。',
          kind: 'memo',
          project: 'context-hub',
        ),
      );
      await openCard(t, _asked);
      await t.tap(at('confirm-words'));
      await t.pumpAndSettle();
      await openPage(t, 'next');
      access.refuse(sent.requestId);
      await c.reload();
      await openPage(t, 'review');
      await settleRows(t);
      expect(text(t, 'confirm-kind'), startsWith('失敗'));
    });
  });

  group('Mac miniで失敗した依頼', () {
    const long =
        '題は手書きにして、地の色は藍色、文字は白。会場の名前は大きく、日にちは二行目に。\n'
        '裏の面には地図と、当日の問い合わせ先。写真は使わず、線の絵だけにする。';

    testWidgets('断られた答えの全文を、カードと送ったものの一覧で読める', (t) async {
      final (c, access) = await startConfirm(t);
      await openCard(t, _asked);
      await t.enterText(at('confirm-words'), long);
      await t.pumpAndSettle();
      await answer(t, 'send');
      final id = access.requests.keys.single;
      access.refuse(id);
      await c.reload();
      await settleCard(t);
      expect(text(t, 'confirm-kind'), startsWith('失敗'));
      expect(t.widget<SelectableText>(at('confirm-refused-text')).data, long);
      await openIntake(t);
      await t.tap(
        find
            .ancestor(
              of: at('withdraw-$id'),
              matching: find.byWidgetPredicate(
                (w) => w is ListTile || w is HubRow || w is InkWell,
              ),
            )
            .last,
      );
      await t.pumpAndSettle();
      expect(
        t.widget<SelectableText>(at('intake-detail')).data,
        contains(long),
      );
    });

    testWidgets('途中で止まった依頼は、もう一度試すのを待つと伝え、片付ける・書き直すを出さない', (t) async {
      final (c, access) = await startConfirm(t);
      final sent = await c.save(
        const CaptureDraft(
          operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c21',
          text: '会場の下見に行く。',
          kind: 'memo',
          project: 'context-hub',
        ),
      );
      final id = sent.requestId;
      access.refuse(id, code: stuckCode);
      await c.reload();
      await settleCard(t);
      expect(text(t, 'confirm-kind'), startsWith('途中で止まっています'));
      expect(cardTitle(t), '「会場の下見に行く。」は、まだ受け付けられていません。');
      expect(text(t, 'confirm-detail'), contains('もう一度試します'));
      for (final key in ['confirm-clear', 'confirm-rewrite']) {
        expect(at(key), findsNothing);
      }
      expect(at('confirm-later'), findsOneWidget);
      final status = c.repository!.intake.firstWhere((s) => s.id == id);
      expect(c.canWithdraw(status), isFalse);
      await openIntake(t);
      expect(at('withdraw-$id'), findsNothing);
      expect(find.textContaining('途中で止まっています'), findsWidgets);
    });

    testWidgets('形を読めなかった依頼は、何度試しても同じなので、片付けられる', (t) async {
      final (c, access) = await startConfirm(t);
      await answer(t, 'retry');
      access.refuse(access.requests.keys.single, code: unreadableCode);
      await c.reload();
      await settleCard(t);
      expect(text(t, 'confirm-kind'), startsWith('失敗'));
      expect(text(t, 'confirm-detail'), contains('読めませんでした'));
      await press(t, at('confirm-clear'));
      await settleCard(t);
      expect(access.requests, isEmpty);
    });

    testWidgets('書き直したメモを「同じ操作を確認」で確かめられたら、前の依頼を片付ける', (t) async {
      final (c, access) = await startConfirm(t);
      final sent = await c.save(
        const CaptureDraft(
          operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c22',
          text: '会場の下見に行く。',
          kind: 'memo',
          project: 'context-hub',
        ),
      );
      access.refuse(sent.requestId);
      await c.reload();
      await settleCard(t);
      await press(t, at('confirm-rewrite'));
      await settleRows(t);
      await t.enterText(at('memo-text'), '会場の下見に行く。昼から。');
      await t.pumpAndSettle();
      access.unsure = true;
      await press(t, at('save-memo'));
      await settleRows(t);
      // 保存できたか確かめられないうちは、前の依頼を残す。
      expect(access.requests, hasLength(2));
      access.unsure = false;
      await press(t, at('confirm-same'));
      await settleRows(t);
      await t.tap(find.text('閉じる'));
      await settleCard(t);
      expect(access.sent.single.body.trim(), '会場の下見に行く。昼から。');
      expect(said('書き直して送った'), findsOneWidget);
    });

    testWidgets('話が3つあるメモも、書き直すときは1件で送り、保存できるまで、前の依頼と書いた文を残す', (t) async {
      final (c, access) = await startConfirm(t);
      const body = '会場の下見に行く。\n\n案内の紙を選ぶ。\n\n名札を作る。';
      final sent = await c.save(
        const CaptureDraft(
          operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c23',
          text: body,
          kind: 'memo',
          project: 'context-hub',
        ),
      );
      access.refuse(sent.requestId);
      await c.reload();
      await settleCard(t);
      await press(t, at('confirm-rewrite'));
      await settleRows(t);
      // 分けて送ると、1件めを保存できたところで前の依頼が消え、残りの話を開けなくなる。
      expect(at('memo-split-send'), findsNothing);
      await t.enterText(at('memo-text'), '$body\n\n昼から。');
      await t.pumpAndSettle();
      expect(at('memo-split-send'), findsNothing);
      access.full = true;
      await press(t, at('save-memo'));
      await settleRows(t);
      await t.tap(find.text('フォームを閉じる'));
      await settleCard(t);
      expect(access.requests.keys, [sent.requestId]);

      // 開き直すと、書いた文から続けられる。保存できたら、前の依頼を片付ける。
      access.full = false;
      await press(t, at('confirm-rewrite'));
      await settleRows(t);
      expect(_typed(t, 'memo-text'), '$body\n\n昼から。');
      await press(t, at('confirm-same'));
      await settleRows(t);
      await press(
        t,
        find.descendant(
          of: find.byType(DiscardUnsavedButton),
          matching: find.byType(TextButton),
        ),
      );
      await settleRows(t);
      if (at('confirm-action').evaluate().isNotEmpty) {
        await press(t, at('confirm-action'));
        await settleRows(t);
      }
      expect(_typed(t, 'memo-text'), '$body\n\n昼から。');
      expect(at('memo-split-send'), findsNothing);
      await press(t, at('save-memo'));
      await settleRows(t);
      await t.tap(find.text('閉じる'));
      await settleCard(t);
      expect(access.sent.single.body.trim(), '$body\n\n昼から。');
      expect(said('書き直して送った'), findsOneWidget);
    });
  });
}
