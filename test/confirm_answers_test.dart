import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/storage/capture_service.dart'
    show CaptureDraft;
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart';
import 'confirm_vault.dart';
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show seedInput;
import 'today_page_test.dart' show undo;

/// 「確認」の「今回の答え」。答えごとに送った依頼と、取り消した後に戻るものを確かめる。

/// 「今回の答え」に、[said]と答えた行があるか。
Finder said(String said) => find.descendant(
  of: find.ancestor(of: at('confirm-answers'), matching: find.byType(Column)),
  matching: find.byWidgetPredicate((w) => w is PhraseText && w.data == said),
);

/// 質問に自分の言葉で答える欄の文。
String words(WidgetTester tester) =>
    tester.widget<TextField>(at('confirm-words')).controller!.text;

void main() {
  testWidgets('答えの取り消しの返事が切れても、書いた文を欄に戻し、送り直せる', (t) async {
    final (c, access) = await startConfirm(t);
    for (final listed in [false, true]) {
      await openCard(t, 'Claude Codeからの質問');
      await t.enterText(at('confirm-words'), '題は手書きにする');
      await t.pumpAndSettle();
      await answer(t, 'send');
      expect(access.requests, hasLength(1));
      access.loseReply = true;
      if (listed) {
        await press(t, at('answer-cancel-${access.requests.keys.single}'));
        await settleCard(t);
      } else {
        await undo(t);
      }
      expect(access.requests, isEmpty);
      expect(
        noticeText(t),
        contains('まだ確かめられません。書いた文は、欄に戻しました。送り直すのは、'),
      );
      access
        ..loseReply = false
        ..unsure = false;
      await c.reload();
      await openCard(t, 'Claude Codeからの質問');
      expect(words(t), '題は手書きにする');
    }
  });

  testWidgets('取り消しが間に合わず、先に受け取られていた答えは、取り消したことにせず、並べたままにする', (t) async {
    final (c, access) = await startConfirm(t);
    await openCard(t, 'Claude Codeからの質問');
    await t.enterText(at('confirm-words'), '題は手書きにする');
    await t.pumpAndSettle();
    await answer(t, 'send');
    final id = access.requests.keys.single;
    access.noReply = true;
    await press(t, at('answer-cancel-$id'));
    await settleCard(t);
    expect(find.text('取り消し中'), findsOneWidget);
    // 頼んでいる間に、Mac miniが受け取っていた。
    access
      ..noReply = false
      ..unsure = false
      ..accept(id);
    await c.reload();
    await settleCard(t);
    expect(find.text('取り消し中'), findsNothing);
    expect(said('「題は手書きにする」と答えた'), findsOneWidget);
    expect(at('answer-cancel-$id'), findsNothing);
  });

  testWidgets('自分の言葉の答えを取り消すと、確かめずに消して、書いた文を欄に戻す', (t) async {
    final (_, access) = await startConfirm(t);
    await openCard(t, 'Claude Codeからの質問');
    Future<void> write(String text) async {
      await t.enterText(at('confirm-words'), text);
      await t.pumpAndSettle();
      await answer(t, 'send');
      expect(access.requests, hasLength(1));
      expect(said('「$text」と答えた'), findsOneWidget);
    }

    await write('表紙は藍色で、題は白く');
    expect(text(t, 'confirm-kind'), isNot('Claude Codeからの質問'));
    // 画面下の案内から。
    await undo(t);
    expect(access.requests, isEmpty);
    expect(noticeText(t), '取り消しました。書いた文は、欄に戻しました。');
    await openCard(t, 'Claude Codeからの質問');
    expect(words(t), '表紙は藍色で、題は白く');

    // 「今回の答え」から。書いた文が戻るので、消してよいかは聞かない。
    await write('題は手書きにする');
    await press(t, at('answer-cancel-${access.requests.keys.single}'));
    await settleCard(t);
    expect(find.byType(AlertDialog), findsNothing);
    expect(access.requests, isEmpty);
    await openCard(t, 'Claude Codeからの質問');
    expect(words(t), '題は手書きにする');
  });

  testWidgets('確定と同時に届いた最後の文字まで送る', (t) async {
    final (_, access) = await startConfirm(t);
    await openCard(t, 'Claude Codeからの質問');
    await t.enterText(at('confirm-words'), '題は手書き');
    await t.pumpAndSettle();
    // 変換の確定で、最後の文字と「送る」が続けて届く（間に描き直しがない）。
    t.testTextInput.updateEditingValue(
      const TextEditingValue(text: '題は手書きにする'),
    );
    await t.testTextInput.receiveAction(TextInputAction.send);
    await settleCard(t);
    expect(access.sent.single.body.trim(), '題は手書きにする');
  });

  testWidgets('答えを書いている途中で窓の幅が変わっても、欄に止まったまま続けて書ける', (t) async {
    await startConfirm(t, size: const Size(900, 900));
    await openCard(t, 'Claude Codeからの質問');
    await t.enterText(at('confirm-words'), '題は');
    await t.pumpAndSettle();
    for (final width in [800.0, 1200.0]) {
      t.view.physicalSize = Size(width, 900);
      await t.pumpAndSettle();
      expect(words(t), '題は');
      expect(
        t
            .state<EditableTextState>(
              find.descendant(
                of: at('confirm-words'),
                matching: find.byType(EditableText),
              ),
            )
            .widget
            .focusNode
            .hasFocus,
        isTrue,
        reason: '幅$width',
      );
    }
  });

  testWidgets('保存した後の読み直しに失敗しても「今回の答え」に残り、読めたら取り消せる', (t) async {
    final (c, access) = await startConfirm(t);
    access.broken = false;
    access.afterWrite = () => access.broken = true;
    await answer(t, 'retry');
    expect(c.error, isNotNull);
    expect(access.requests, hasLength(1));
    expect(said('もう一度読んでもらう'), findsOneWidget);
    final cancel = at('answer-cancel-${access.requests.keys.single}');
    expect(cancel, findsNothing);
    access
      ..afterWrite = null
      ..broken = false;
    await c.reload();
    await settleCard(t);
    await press(t, cancel);
    await settleCard(t);
    expect(access.requests, isEmpty);
    expect(said('もう一度読んでもらう'), findsNothing);
  });

  testWidgets('質問に答えを書いている間は、先に並ぶカードが届いても、書き終えるまで替えない', (t) async {
    final (c, access) = await startConfirm(t);
    await answer(t, 'retry');
    final refused = access.requests.keys.single;
    await openCard(t, 'Claude Codeからの質問');
    final title = cardTitle(t);
    // 欄に止まっただけでも、書き始めた後でも、替えない。
    await t.tap(at('confirm-words'));
    await t.pumpAndSettle();
    access.refuse(refused);
    await c.reload();
    await settleCard(t);
    expect(c.reflection.failures, greaterThan(1));
    expect(cardTitle(t), title);
    await t.enterText(at('confirm-words'), '来週までに決める');
    await t.pumpAndSettle();
    FocusManager.instance.primaryFocus!.unfocus();
    await c.reload();
    await settleCard(t);
    expect(cardTitle(t), title);
    expect(words(t), '来週までに決める');
    await press(t, at('confirm-send'));
    await settleCard(t);
    // 書き終えたら、先に並ぶカードを出す。
    expect(text(t, 'confirm-kind'), startsWith('失敗'));
  });

  testWidgets('受け付けられなかった長いメモは、全文を読めて、書き直して送ると、前の依頼を片付ける', (t) async {
    final (c, access) = await startConfirm(t);
    final long = '${'展示の案内を、来月の頭までに配りたい。' * 5}\n\n会場の地図も付ける。';
    final sent = await c.save(
      CaptureDraft(
        operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c11',
        text: long,
        kind: 'memo',
        project: 'context-hub',
      ),
    );
    access.refuse(sent.requestId);
    await c.reload();
    await settleCard(t);
    expect(text(t, 'confirm-kind'), startsWith('失敗'));
    expect(
      t.widget<SelectableText>(at('confirm-refused-text')).data,
      long,
      reason: '題は60字までなので、全文を出す',
    );

    // やめると、依頼は残る。
    await press(t, at('confirm-rewrite'));
    await settleRows(t);
    expect(t.widget<TextField>(at('memo-text')).controller!.text, long);
    await t.tap(find.text('フォームを閉じる'));
    await settleCard(t);
    expect(access.requests.keys, [sent.requestId]);
    expect(at('confirm-rewrite'), findsOneWidget);

    await press(t, at('confirm-rewrite'));
    await settleRows(t);
    await t.enterText(at('memo-text'), '展示の案内を、来月の頭までに配る。');
    await t.pumpAndSettle();
    await press(t, at('save-memo'));
    await settleRows(t);
    await t.tap(find.text('閉じる'));
    await settleCard(t);
    expect(access.requests.keys, isNot(contains(sent.requestId)));
    final memo = access.sent.single;
    expect(memo.body.trim(), '展示の案内を、来月の頭までに配る。');
    expect(memo.meta, containsPair('project', 'context-hub'));
    expect(at('confirm-refused-text'), findsNothing);
    expect(said('書き直して送った'), findsOneWidget);
  });

  testWidgets('受け付けられなかった依頼の「片付ける」は、書いた文が消えるときだけ確かめ、片付けたと知らせる', (t) async {
    final (c, access) = await startConfirm(t);
    final sent = await c.save(
      const CaptureDraft(
        operationId: '0b9f5c1e-6c0a-4a52-9a35-3b1d2a7f0c12',
        text: '会場の下見に行く。',
        kind: 'memo',
        project: 'context-hub',
      ),
    );
    access.refuse(sent.requestId);
    await c.reload();
    await settleCard(t);
    // 送ったものの一覧でも、同じ名前で出す。
    await openPage(t, 'intake');
    await openSent(t, sent.requestId);
    expect(
      find.descendant(
        of: at('withdraw-${sent.requestId}'),
        matching: find.text('片付ける'),
      ),
      findsOneWidget,
    );
    expect(sentState(t), contains('要らなければ、「片付ける」で消せます。'));
    await openPage(t, 'review');
    await settleCard(t);
    await press(t, at('confirm-clear'));
    expect(find.text('片付けますか'), findsOneWidget);
    expect(find.textContaining('書いた文や添えたファイルも消えます'), findsOneWidget);
    await t.tap(find.text('やめる'));
    await settleCard(t);
    expect(access.requests.keys, [sent.requestId]);
    await press(t, at('confirm-clear'));
    await press(t, at('confirm-action'));
    await settleCard(t);
    expect(access.requests, isEmpty);
    // どれを片付けたのかを、名前で言う。
    expect(noticeText(t), '「会場の下見に行く。」を片付けました。');

    // 文を書いていない依頼は、失うものがないので、すぐに片付ける。
    ScaffoldMessenger.of(t.element(at('confirm-card'))).clearSnackBars();
    await answer(t, 'retry');
    access.refuse(access.requests.keys.single);
    await c.reload();
    await settleCard(t);
    await press(t, at('confirm-clear'));
    await settleCard(t);
    expect(find.text('片付けますか'), findsNothing);
    expect(access.requests, isEmpty);
    expect(noticeText(t), '「もとのメモ11。AIが読めなかった覚え書き」を片付けました。');
  });

  testWidgets('3つ送った答えの1つが断られても、残りは取り消せて、取り消した件数を示す', (t) async {
    const memos = [
      ConfirmSeed.doneMemo,
      ConfirmSeed.replyMemo,
      ConfirmSeed.unread,
    ];
    final (c, access) = await startConfirm(
      t,
      files: withConfirmItem(confirmVault(), ConfirmSeed.settled, {
        'hints': [
          for (final memo in memos)
            {
              'input_id': seedInput(memo.index),
              'quote': memo.text,
              'at': '2026-11-20T00:00:00.000Z',
            },
        ],
      }),
    );
    await decide(t, 'done', 'not-yet-${tagOf(ConfirmSeed.settled)}');
    final [first, second, third] = [...access.requests.keys];
    access.refuse(first);
    await c.reload();
    await settleRows(t);
    expect(find.text('1件が失敗'), findsOneWidget);
    access.accept(second);
    await press(t, at('answer-cancel-$second'));
    await settleRows(t);
    // 受け取られていないものだけを消し、残ったことを伝える。
    expect(access.requests.keys, [first, second]);
    expect(noticeText(t), startsWith('2件のうち1件だけを取り消しました。'));
    expect(access.requests, isNot(contains(third)));
    expect(find.textContaining('3件のうち1件は取り消した・'), findsOneWidget);
  });

  testWidgets('狭い画面では、答えた後の案内が「あとで」に重ならず、「今回の答え」の件数は、取り消した分を数えない', (t) async {
    final (_, access) = await startConfirm(t, size: phone);
    await answer(t, 'retry');
    // 案内（「取り消す」）が出ている間も、次のカードの「あとで」を押せる。
    expect(find.byType(SnackBar), findsOneWidget);
    expect(at('confirm-later').hitTestable(), findsOneWidget);
    final later = t.getCenter(at('confirm-later'));
    ScaffoldMessenger.of(t.element(at('confirm-later'))).clearSnackBars();
    await t.pumpAndSettle();
    // 見ている間に、押すところを動かさない。
    expect(t.getCenter(at('confirm-later')), later);
    await answer(t, 'later');
    await answer(t, 'restore');
    expect(find.text('今回の答え 2件も、ここにあります'), findsOneWidget);
    await undo(t);
    await settleCard(t);
    expect(access.requests, hasLength(1));
    expect(find.text('今回の答え 1件も、ここにあります'), findsOneWidget);
  });

  testWidgets('ほかの画面で操作した案内が出たまま「確認」を開いても、「あとで」を押せる', (t) async {
    final (_, access) = await startConfirm(t, size: phone);
    // まとめて見るものから候補を外して、カードへ戻る（下のタブで開き直す）。
    await press(t, at('confirm-list-open'));
    await settleRows(t);
    await press(t, at('confirm-group-candidate'));
    await settleRows(t);
    await press(
      t,
      find
          .byWidgetPredicate((w) => '${w.key}'.contains('candidate-drop-'))
          .first,
    );
    await settleRows(t);
    expect(access.requests, hasLength(1));
    await openPage(t, 'home');
    await openPage(t, 'review');
    expect(find.byType(SnackBar), findsOneWidget);
    expect(at('confirm-card'), findsOneWidget);
    expect(at('confirm-later').hitTestable(), findsOneWidget);
  });

  testWidgets('「やることの候補」の答えも「今回の答え」に残り、そこから取り消せる', (t) async {
    final (_, access) = await startConfirm(t);
    await press(t, at('confirm-group-candidate'));
    await settleRows(t);
    // 項目になっている行（「提案」の行は、行の名前に項目キーを使わない）。
    final rows = [
      for (final s in ConfirmSeed.values)
        if (at('candidate-drop-${tagOf(s)}').evaluate().isNotEmpty &&
            at('next-row-${tagOf(s)}').evaluate().isNotEmpty)
          tagOf(s),
    ];
    expect(rows.length, greaterThan(1));
    await press(t, at('candidate-drop-${rows[0]}'));
    await settleRows(t);
    expect(said('やらない'), findsOneWidget);
    await press(
      t,
      find.descendant(
        of: at('next-row-${rows[1]}'),
        matching: find.byWidgetPredicate(
          (w) => '${w.key}'.contains('take-action-'),
        ),
      ),
    );
    await settleRows(t);
    expect(access.requests, hasLength(2));
    expect(said('やることにした'), findsOneWidget);
    for (final id in [...access.requests.keys]) {
      await press(t, at('answer-cancel-$id'));
      await settleRows(t);
    }
    expect(access.requests, isEmpty);
    expect(at('candidate-drop-${rows[0]}'), findsOneWidget);
    expect(at('candidate-drop-${rows[1]}'), findsOneWidget);
  });
}
