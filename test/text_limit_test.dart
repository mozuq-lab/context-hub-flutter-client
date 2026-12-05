import 'package:context_hub_client/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TextEditingValue v(String text, {TextRange composing = TextRange.empty}) =>
      TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: composing,
      );

  test('本体と同じくUTF-16の単位で切り、サロゲートペアの途中では切らない', () {
    final limit = Utf16LengthLimit(5);
    expect(limit.formatEditUpdate(v(''), v('あいう')).text, 'あいう');
    // 絵文字は2と数える（TextFieldのmaxLengthは1と数えるため、本体の上限を超えてしまう）。
    expect(limit.formatEditUpdate(v(''), v('😀😀😀')).text, '😀😀');
    expect(limit.formatEditUpdate(v(''), v('ab😀😀')).text, 'ab😀');
    expect(limit.formatEditUpdate(v(''), v('abcdefg')).text, 'abcde');
    // 上限ちょうどの本文の途中へ打っても、末尾を消さずに入力を受け付けない。
    final atMax = TextEditingValue(
      text: 'abcde',
      selection: const TextSelection.collapsed(offset: 2),
    );
    final typed = TextEditingValue(
      text: 'abXcde',
      selection: const TextSelection.collapsed(offset: 3),
    );
    expect(limit.formatEditUpdate(atMax, typed), atMax);
    // 変換中は切らない（確定したときに切る）。
    final composing = v('abcdefg', composing: const TextRange(start: 4, end: 7));
    expect(limit.formatEditUpdate(v(''), composing).text, 'abcdefg');
  });

  testWidgets('文字数の表示もUTF-16の単位で数える', (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TextField(
            controller: controller,
            inputFormatters: [Utf16LengthLimit(10)],
            buildCounter: utf16Counter(controller, 10),
          ),
        ),
      ),
    );
    expect(find.text('0/10'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '😀😀😀😀😀😀');
    await tester.pump();
    expect(controller.text, '😀😀😀😀😀');
    expect(find.text('10/10'), findsOneWidget);
  });
}
