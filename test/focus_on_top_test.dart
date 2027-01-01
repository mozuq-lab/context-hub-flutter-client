import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

/// 画面や面を重ねて開いたときと閉じたときに、キーボードの止まるところがどこへ移るか（Mac）。
void main() {
  const own = Seed('会場を決める。');
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS),
      tag = seedTag([own], 0);

  Future<void> row(WidgetTester t) => openNextRow(t, tag);

  Future<void> record(WidgetTester t) async {
    await openPage(t, 'recent');
    final memo = find.byWidgetPredicate(
      (w) => w.key is ValueKey && '${w.key}'.contains('record-row-record-'),
    );
    await tapShown(t, memo.last);
    await settleRows(t);
  }

  Future<void> more(WidgetTester t) async {
    await row(t);
    await openItemMore(t, tag);
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey key) async {
    await t.sendKeyEvent(key);
    await settleRows(t);
  }

  for (final (name, open, button, field) in [
    ('くわしく足す', null, 'next-add-action', 'action-text'),
    ('文を直す', row, 'pane-edit', 'correction-text'),
    ('この件のメモを書く', row, 'pane-note', 'memo-text'),
    ('編集', record, 'write-correction', 'correction-text'),
    ('続きを書く', record, 'write-continuation', 'memo-text'),
  ]) {
    testWidgets('「$name」をReturnで開くと、そのまま書け、閉じると元へ戻る', variant: mac, (t) async {
      await startNext(t, [own]);
      await open?.call(t);
      await focusOn(t, button);
      await settleRows(t);
      await key(t, LogicalKeyboardKey.enter);
      expect(at('write-box'), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>()
            ?.key,
        Key(field),
      );
      await key(t, LogicalKeyboardKey.escape);
      expect(at('write-box'), findsNothing);
      expect(focusedIn(button), isTrue);
    });
  }

  testWidgets('小さな画面を閉じても、押したところへ戻る', variant: mac, (t) async {
    await startNext(t, [own]);
    await more(t);
    for (final button in ['steps-$tag', 'delegate-$tag', 'contexts-$tag']) {
      await focusOn(t, button);
      await settleRows(t);
      await key(t, LogicalKeyboardKey.enter);
      expect(at('dialog-close'), findsOneWidget, reason: button);
      expect(focusedIn(button), isFalse, reason: button);
      await key(t, LogicalKeyboardKey.escape);
      expect(at('dialog-close'), findsNothing, reason: button);
      expect(focusedIn(button), isTrue, reason: button);
    }
  });

  testWidgets('保存して、押したボタンがなくなっていれば、その欄に残る', variant: mac, (t) async {
    final (_, access) = await startNext(t, [own]);
    await row(t);
    await focusOn(t, 'pane-edit');
    await settleRows(t);
    await key(t, LogicalKeyboardKey.enter);
    await t.enterText(at('correction-text'), '会場を2つに絞る。');
    await t.pump();
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await settleRows(t);
    expect(access.sent.single.meta['operation'], 'correct');
    expect(at('write-box'), findsNothing);
    expect(focusedIn('next-pane'), isTrue);
  });
}
