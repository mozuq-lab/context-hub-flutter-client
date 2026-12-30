import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, phone, startConfirm;
import 'nav_helpers.dart';
import 'next_access.dart';

import 'package:context_hub_client/ui/notice.dart';

/// 画面下の案内（「取り消す」など）の形と、案内が出ている間の一覧・帯との重なり。
/// どの案内をいつ出すかは、それぞれの操作のテストが確かめる。

/// 案内の面が出ているところ（まわりの余白は含めない）。
Rect _notice(WidgetTester tester) => tester.getRect(
  find
      .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
      .first,
);

/// 鍵が[head]で始まる部品。
Finder _named(String head) => find.byWidgetPredicate(
  (w) => switch (w.key) {
    ValueKey(value: final String name) => name.startsWith(head),
    _ => false,
  },
);

/// 開いている種類の画面で、いちばん下まで送る。
Future<void> _toEnd(WidgetTester tester) async {
  final position = tester
      .state<ScrollableState>(
        find
            .ancestor(
              of: at('confirm-group-title'),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;
  while (position.pixels < position.maxScrollExtent) {
    position.jumpTo(position.maxScrollExtent);
    await tester.pumpAndSettle();
  }
}

void main() {
  for (final (size, scale) in [
    (phone, 1.0),
    (phone, 1.3),
    (phone, 2.0),
    (const Size(360, 640), 1.0),
    (const Size(1280, 700), 1.0),
  ]) {
    testWidgets(
      '案内が出ている間も、種類の画面の最後の1件まで送って押せる（${size.width.toInt()}×${size.height.toInt()}・文字$scale倍）',
      (t) async {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        await startConfirm(t, size: size);
        if (size.width < 820) await press(t, at('confirm-list-open'));
        await press(t, at('confirm-group-candidate'));
        await settleRows(t);
        final rows = _named('take-action-');
        await t.tap(rows.first);
        await settleRows(t);
        expect(noticeText(t), isNotNull);
        await _toEnd(t);
        expect(rows.last.hitTestable(), findsOneWidget);
        expect(t.getRect(rows.last).bottom, lessThanOrEqualTo(_notice(t).top));
        // 案内は、画面の半分を隠さない。
        expect(_notice(t).height, lessThan(size.height * .45));
        expect(
          find.widgetWithText(SnackBarAction, '取り消す').hitTestable(),
          findsOneWidget,
        );
        expect(t.takeException(), isNull);
      },
    );
  }

  for (final (where, bar) in [('下の端', false), ('帯の上', true)]) {
    testWidgets('$whereの案内は、出した後に窓を狭くしても、文と操作が窓に収まる。両わきは、下の画面を押せる', (t) async {
      await startConfirm(t, size: const Size(1280, 800));
      await press(t, at('confirm-group-candidate'));
      await settleRows(t);
      if (bar) await press(t, at('candidate-pick-start'));
      await settleRows(t);
      const words = '4件を候補から外しました。Mac miniで処理されると反映されます。';
      notice(
        t.element(at('confirm-group-title')),
        words,
        action: (label: '取り消す', onPressed: () {}),
      );
      for (final (size, widest) in [
        (const Size(1280, 800), 560.0),
        (const Size(900, 800), 560.0),
        (const Size(700, 800), 560.0),
        (phone, phone.width - 30),
      ]) {
        t.view.physicalSize = size;
        await t.pumpAndSettle();
        final why = '$size',
            text = t.getRect(
              find.byWidgetPredicate((w) => w is PhraseText && w.data == words),
            ),
            close = t.getRect(find.byTooltip('案内を閉じる'));
        expect(text.left, (size.width - widest) / 2 + 16, reason: why);
        expect(text.width, greaterThan(widest * .5), reason: why);
        expect(close.right, closeTo((size.width + widest) / 2, 8), reason: why);
        expect(
          find.widgetWithText(SnackBarAction, '取り消す').hitTestable(),
          findsOneWidget,
          reason: why,
        );
        if (size.width >= 900) {
          // 案内の両わきの、同じ高さのところ。
          final beside = Offset(40, close.center.dy);
          expect(
            t.hitTestOnBinding(beside).path.map((e) => e.target),
            isNot(contains(t.renderObject(find.byType(SnackBar)))),
            reason: why,
          );
        }
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('文字が大きいときは、操作を文の下の段に置く。閉じる印は、どちらでも押せる', (t) async {
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await startConfirm(t, size: phone);
    const words = '「校正の返事を待つ」の返事待ちを外しました。';
    for (final (scale, below) in [(1.0, false), (1.3, false), (2.0, true)]) {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      var undone = 0;
      void show() => notice(
        t.element(at('confirm-later')),
        words,
        action: (label: '取り消す', onPressed: () => undone++),
      );
      show();
      await t.pumpAndSettle();
      final undo = t.getRect(find.widgetWithText(SnackBarAction, '取り消す')),
          text = t.getRect(
            find.byWidgetPredicate((w) => w is PhraseText && w.data == words),
          );
      below
          ? expect(undo.top, greaterThanOrEqualTo(text.bottom))
          : expect(undo.left, greaterThanOrEqualTo(text.right));
      await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
      await t.pumpAndSettle();
      expect(undone, 1);
      expect(noticeText(t), isNull);
      show();
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('案内を閉じる'));
      await t.pumpAndSettle();
      expect(undone, 1);
      expect(noticeText(t), isNull);
    }
  });

  for (final size in [phone, const Size(1280, 700)]) {
    testWidgets(
      '案内が出ている間に帯を出しても、帯のボタンは隠れず、案内が消えたら下の端に戻る（${size.width.toInt()}幅）',
      (t) async {
        await startConfirm(t, size: size);
        if (size == phone) await press(t, at('confirm-list-open'));
        await press(t, at('confirm-group-candidate'));
        await settleRows(t);
        Future<void> take() async {
          await t.tap(_named('take-action-').first);
          await settleRows(t);
          expect(noticeText(t), contains('自分のやることにしました'));
        }

        // 帯が下の端にあるとき（案内の出ていないとき）の場所。
        Future<Rect> floor(String bar) async {
          await t.tap(find.byTooltip('案内を閉じる'));
          await t.pumpAndSettle();
          expect(noticeText(t), isNull);
          return t.getRect(at(bar));
        }

        void clear(String bar, String button) {
          expect(noticeText(t), isNotNull);
          expect(t.getRect(at(bar)).bottom, lessThanOrEqualTo(_notice(t).top));
          expect(at(button).hitTestable(), findsOneWidget);
        }

        await take();
        await t.tap(at('candidate-pick-start'));
        await settleRows(t);
        clear('candidate-bar', 'candidate-pick-cancel');
        final lifted = t.getRect(at('candidate-bar')),
            rest = await floor('candidate-bar');
        expect(rest.bottom, greaterThan(lifted.bottom + 20));
        // 案内の出ていないときに選び始めた帯と、同じ場所に戻る。
        await press(t, at('candidate-pick-cancel'));
        await settleRows(t);
        await press(t, at('candidate-pick-start'));
        await settleRows(t);
        expect(t.getRect(at('candidate-bar')), rest);
        await press(t, at('candidate-pick-cancel'));
        await settleRows(t);

        await take();
        await press(t, at('confirm-group-back'));
        await settleRows(t);
        await press(t, at('confirm-group-policy'));
        await settleRows(t);
        clear('policy-bar', 'policy-drop-rest');
        expect(t.takeException(), isNull);
      },
    );

    testWidgets('方針の候補を全部決めて帯がなくなったら、案内は下の端に出す（${size.width.toInt()}幅）', (
      t,
    ) async {
      await startConfirm(t, size: size);
      if (size == phone) await press(t, at('confirm-list-open'));
      await press(t, at('confirm-group-policy'));
      await settleRows(t);
      final floor = t.getRect(at('policy-bar')).bottom;
      // 残りがある間は、案内を帯の上に出す。
      await press(t, _named('policy-tick-').first);
      await press(t, _named('policy-place-').first);
      await t.tap(find.text('すべてのメモ').last);
      await t.pumpAndSettle();
      await press(t, at('policy-adopt'));
      await settleRows(t);
      expect(noticeText(t), contains('にしました'));
      expect(
        _notice(t).bottom,
        lessThanOrEqualTo(t.getRect(at('policy-bar')).top),
      );

      await press(t, at('policy-drop-rest'));
      await settleRows(t);
      await press(t, at('policy-drop-sure'));
      await settleRows(t);
      expect(at('policy-bar'), findsNothing);
      expect(noticeText(t), contains('外しました'));
      expect(_notice(t).bottom, floor - 10);
    });
  }

  testWidgets('広い画面のAndroidでも、方針の帯は端末の操作の帯に重ならない', (t) async {
    t.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(t.view.resetPadding);
    await startConfirm(t, size: const Size(1280, 800));
    await press(t, at('confirm-group-policy'));
    await settleRows(t);
    expect(t.getRect(at('policy-bar')).bottom, 800 - 48);
    expect(find.byType(PhraseText), findsWidgets);
  });
}
