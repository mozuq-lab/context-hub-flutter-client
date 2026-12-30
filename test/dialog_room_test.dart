import 'package:context_hub_client/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 使える高さが足りないダイアログ（横向きの電話でキーボードを出したときなど）。

const _field = Key('field');

/// 説明の下に、欄が1つあるダイアログを開く。[size]は画面、[title]は題、[lines]は説明の行の数、[more]は欄の下に並べるもの。
Future<void> _open(
  WidgetTester t,
  Size size, {
  String title = '決まったことにする',
  int lines = 3,
  List<Widget> more = const [],
}) async {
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
              title: Text(title),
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
                      ...more,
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

  // 自分の高さを、並べる前には答えられない部品。「書く」や「懸念」の選択肢の並びと、幅で組み替えるもの（`LayoutBuilder`）。
  testWidgets('高さを先に答えられない部品があっても、低い画面ではじめから開け、キーボードを出したまま組み替えられる', (t) async {
    final more = [
      Wrap(
        children: [
          SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('自分のこと')),
              ButtonSegment(value: 1, label: Text('読んだもの')),
            ],
            selected: const {0},
            onSelectionChanged: (_) {},
          ),
        ],
      ),
      LayoutBuilder(builder: (_, box) => Text('幅${box.maxWidth.round()}')),
    ];
    for (final size in const [Size(844, 320), Size(320, 340)]) {
      await _open(t, size, more: more);
      expect(t.takeException(), isNull);
      expect(find.text('やめる').hitTestable(), findsOneWidget);
      await t.ensureVisible(find.text('読んだもの'));
      await t.pumpAndSettle();
      expect(find.text('読んだもの').hitTestable(), findsOneWidget);
      await t.tap(find.text('やめる'));
      await t.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }
    await _open(t, const Size(844, 390), more: more);
    await t.tap(find.byKey(_field));
    await _keyboard(t, 200);
    expect(t.takeException(), isNull);
    expect(t.getRect(find.byKey(_field)), _within(_area(t)));
    expect(find.text('やめる').hitTestable(), findsOneWidget);
  });

  testWidgets('題を上に残せる、いちばん低い画面でも、長い題のために欄が隠れない', (t) async {
    final title = '「${'とても長い名前のプロジェクト' * 5}」を休みにする';
    for (final size in const [Size(844, 362), Size(360, 362)]) {
      await _open(t, size, title: title, lines: 1);
      expect(
        t.getRect(find.text(title)).bottom,
        lessThanOrEqualTo(_area(t).top),
      );
      await t.tap(find.byKey(_field));
      await t.pumpAndSettle();
      expect(t.getRect(find.byKey(_field)), _within(_area(t)), reason: '$size');
      await t.tap(find.text('やめる'));
      await t.pumpAndSettle();
    }
    // 余裕があれば、題は切らない。
    await _open(t, const Size(360, 844), title: title, lines: 1);
    final shown = t.getSize(find.text(title)).height;
    expect(shown, greaterThan(28 * 3));
    // もっと低ければ、題も本文と一緒に送るので、切らない。
    await _keyboard(t, 520);
    expect(t.getSize(find.text(title)).height, shown);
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
