import 'package:context_hub_client/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 使える高さが足りないダイアログ（横向きの電話でキーボードを出したときなど）。

const _field = Key('field');

/// 説明の下に、欄が1つあるダイアログを開く。[size]は画面、[lines]は説明の行の数。
Future<void> _open(WidgetTester t, Size size, {int lines = 3}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (dialog) => HubAlertDialog(
              title: const Text('決まったことにする'),
              onClose: () => Navigator.pop(dialog),
              content: SizedBox(
                width: 520,
                child: DialogScroll(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < lines; i++) Text('説明の$iつ目の行'),
                      const TextField(
                        key: _field,
                        decoration: InputDecoration(
                          labelText: '決めたこと',
                          counterText: '0/100',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: const Text('やめる'),
                ),
              ],
            ),
          ),
          child: const Text('開く'),
        ),
      ),
    ),
  );
  await t.tap(find.text('開く'));
  await t.pumpAndSettle();
}

Future<void> _keyboard(WidgetTester t, double height) async {
  t.view.viewInsets = FakeViewPadding(bottom: height);
  await t.pumpAndSettle();
}

/// 送る面の中で見えている範囲（いちばん外の、縦に送る面）。
Rect _area(WidgetTester t) => t.getRect(
  find
      .descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      )
      .first,
);

/// [inner]の全部が、[outer]の中に入っているか。
Matcher _within(Rect outer) => predicate<Rect>(
  (inner) => inner.top >= outer.top - .5 && inner.bottom <= outer.bottom + .5,
  '$outer の中に入っている',
);

void main() {
  testWidgets('横向きの電話でキーボードを出しても、書きかけのまま、欄の全部が見える', (t) async {
    await _open(t, const Size(844, 390));
    await t.tap(find.byKey(_field));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(_field), '見積もりは2社から取る');
    final text = t.state<EditableTextState>(find.byType(EditableText));
    await _keyboard(t, 200);
    // 並べ方を替えても、欄は同じもの（文字を入れているところも、変換の途中も、そのまま）。
    expect(t.state<EditableTextState>(find.byType(EditableText)), same(text));
    expect(text.widget.focusNode.hasFocus, isTrue);
    expect(t.testTextInput.hasAnyClients, isTrue);
    expect(find.text('見積もりは2社から取る'), findsOneWidget);
    // 面は、キーボードの上に収まり、ボタンも見えている。
    expect(t.getRect(find.text('やめる')).bottom, lessThanOrEqualTo(190));
    expect(t.getRect(find.byKey(_field)), _within(_area(t)));

    // 題は、上へ送ると見える。キーボードを閉じると、題は上に残る形に戻る。
    await t.drag(find.byKey(_field), const Offset(0, 300));
    await t.pumpAndSettle();
    expect(t.getRect(find.text('決まったことにする')), _within(_area(t)));
    await _keyboard(t, 0);
    expect(t.state<EditableTextState>(find.byType(EditableText)), same(text));
    expect(
      t.getRect(find.text('決まったことにする')).bottom,
      lessThanOrEqualTo(_area(t).top),
    );
  });

  testWidgets('縦の画面では題を上に残し、キーボードで隠れるところにあった欄を見せる', (t) async {
    await _open(t, const Size(390, 844), lines: 20);
    await t.ensureVisible(find.byKey(_field));
    await t.pumpAndSettle();
    await t.tap(find.byKey(_field));
    await t.pumpAndSettle();
    await _keyboard(t, 336);
    expect(
      t.getRect(find.text('決まったことにする')).bottom,
      lessThanOrEqualTo(_area(t).top),
    );
    expect(t.getRect(find.byKey(_field)), _within(_area(t)));
  });

  testWidgets('文字を入れていなければ、低くなっても、見ているところを動かさない', (t) async {
    await _open(t, const Size(390, 844), lines: 60);
    final first = t.getRect(find.text('説明の0つ目の行')).top;
    await _keyboard(t, 336);
    expect(t.getRect(find.text('説明の0つ目の行')), _within(_area(t)));
    expect(first, greaterThan(0));
  });
}
