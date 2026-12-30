import 'package:context_hub_client/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// 使える高さが足りないダイアログ（横向きの電話でキーボードを出したときなど）。

const _field = Key('field');

/// 2行には収まらない題。何をするかは、最後に書いてある。
final _long = '「${'とても長い名前のプロジェクト' * 5}」を休みにする';

/// [title]が、途中で切れているか。
bool _cut(WidgetTester t, String title) {
  final box = t.renderObject<RenderParagraph>(
    find.descendant(of: find.text(title), matching: find.byType(RichText)),
  );
  return box.didExceedMaxLines;
}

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

  testWidgets('題を上に残せる、いちばん低い画面でも、題のために欄が隠れない', (t) async {
    const short = '決まったことにする';
    for (final title in [short, _long]) {
      for (final size in const [Size(844, 362), Size(360, 362)]) {
        await _open(t, size, title: title, lines: 1);
        // 題が2行までなら上に残し、長ければ、切らずに本文と一緒に送る。
        expect(
          t.getRect(find.text(title)).bottom <= _area(t).top,
          title == short,
          reason: '$size $title',
        );
        expect(_cut(t, title), isFalse, reason: '$size $title');
        await t.ensureVisible(find.byKey(_field));
        await t.pumpAndSettle();
        await t.tap(find.byKey(_field));
        await t.pumpAndSettle();
        expect(
          t.getRect(find.byKey(_field)),
          _within(_area(t)),
          reason: '$size $title',
        );
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
    }
    // 余裕があれば、長い題も上に残す。
    await _open(t, const Size(360, 844), title: _long, lines: 1);
    expect(t.getRect(find.text(_long)).bottom, lessThanOrEqualTo(_area(t).top));
    // 文字が大きくて、題だけで面がいっぱいになるときは、高い画面でも一緒に送る。
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(t, const Size(360, 1000), title: _long, lines: 1);
    expect(t.takeException(), isNull);
    expect(find.text('やめる').hitTestable(), findsOneWidget);
    await t.ensureVisible(find.byKey(_field));
    await t.pumpAndSettle();
    expect(t.getRect(find.byKey(_field)), _within(_area(t)));
  });

  for (final (size, scale) in const [
    (Size(360, 800), 2.0),
    (Size(412, 915), 2.0),
    (Size(360, 640), 1.5),
    (Size(360, 600), 1.3),
  ]) {
    testWidgets(
      '${size.width.round()}×${size.height.round()}・文字$scale倍: 題を途中で切らない（キーボードを出しても）',
      (t) async {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        for (final title in ['決まったことにする', '「庭の手入れ」を休みにする', _long]) {
          await _open(t, size, title: title);
          expect(_cut(t, title), isFalse, reason: title);
          await t.ensureVisible(find.byKey(_field));
          await t.pumpAndSettle();
          await t.tap(find.byKey(_field));
          await _keyboard(t, 300);
          expect(_cut(t, title), isFalse, reason: '$title・キーボード');
          expect(t.getRect(find.byKey(_field)), _within(_area(t)));
          expect(t.takeException(), isNull);
          await _keyboard(t, 0);
          await t.tap(find.text('やめる'));
          await t.pumpAndSettle();
        }
      },
    );
  }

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

  group('並べ方が替わっても、見ていたところを先頭へ戻さない', () {
    /// 送る面の上の端に、行の頭がいちばん近い行。
    int top(WidgetTester t) {
      final edge = _area(t).top;
      return [for (var i = 0; i < 60; i++) i].reduce(
        (a, b) =>
            (t.getRect(find.text('説明の$aつ目の行')).top - edge).abs() <=
                (t.getRect(find.text('説明の$bつ目の行')).top - edge).abs()
            ? a
            : b,
      );
    }

    testWidgets('大きな文字の電話で、欄から離れてからキーボードを閉じる', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(t, const Size(390, 844), lines: 60);
      await t.ensureVisible(find.byKey(_field));
      await t.pumpAndSettle();
      await t.tap(find.byKey(_field));
      await _keyboard(t, 336);
      // 低いので、題も一緒に送る形になっている。
      expect(t.getRect(find.text('決まったことにする')).top, lessThan(_area(t).top));
      await t.drag(find.byType(AlertDialog), const Offset(0, 700));
      await t.pumpAndSettle();
      final seen = top(t);
      expect(seen, inInclusiveRange(20, 50));
      await _keyboard(t, 0);
      expect(
        t.getRect(find.text('決まったことにする')).bottom,
        lessThanOrEqualTo(_area(t).top),
      );
      expect(top(t), seen);
    });

    testWidgets('長い題のまま、端末を回す', (t) async {
      await _open(t, const Size(390, 844), title: _long, lines: 60);
      await t.drag(find.byType(DialogScroll), const Offset(0, -500));
      await t.pumpAndSettle();
      final seen = top(t);
      expect(seen, greaterThan(10));
      t.view.physicalSize = const Size(844, 380);
      await t.pumpAndSettle();
      expect(t.getRect(find.text(_long)).top, lessThan(_area(t).top));
      expect(top(t), seen);
      t.view.physicalSize = const Size(390, 844);
      await t.pumpAndSettle();
      expect(top(t), seen);
    });

    testWidgets('次の段に進んだときは、並べ方も替わっても、題から見せる', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      var next = false;
      late StateSetter update;
      await t.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (_, set) {
              update = set;
              return HubAlertDialog(
                title: Text(next ? _long : '分け方'),
                step: next,
                onClose: () {},
                content: SizedBox(
                  width: 520,
                  child: DialogScroll(
                    key: ValueKey(next),
                    child: Column(
                      children: [
                        for (var i = 0; i < 60; i++) Text('説明の$iつ目の行'),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await t.drag(find.byType(DialogScroll), const Offset(0, -1500));
      await t.pumpAndSettle();
      expect(top(t), greaterThan(10));
      update(() => next = true);
      await t.pumpAndSettle();
      expect(
        t.getRect(find.text(_long)).top,
        greaterThanOrEqualTo(_area(t).top),
      );
      // 段を進めた後は、また、見ていたところを保つ。
      await t.drag(find.byType(AlertDialog), const Offset(0, -2500));
      await t.pumpAndSettle();
      final seen = top(t);
      expect(seen, greaterThan(5));
      t.view.physicalSize = const Size(900, 1000);
      await t.pumpAndSettle();
      expect(
        t.getRect(find.text(_long)).bottom,
        lessThanOrEqualTo(_area(t).top),
      );
      expect(top(t), seen);
    });

    testWidgets('題まで見えていれば、題から見せる', (t) async {
      await _open(t, const Size(844, 380), title: _long, lines: 60);
      await t.drag(find.byType(AlertDialog), const Offset(0, -20));
      await t.pumpAndSettle();
      t.view.physicalSize = const Size(390, 844);
      await t.pumpAndSettle();
      expect(top(t), 0);
      t.view.physicalSize = const Size(844, 380);
      await t.pumpAndSettle();
      expect(t.getRect(find.text(_long)), _within(_area(t)));
    });
  });

  testWidgets('文字を入れていなければ、低くなっても、見ているところを動かさない', (t) async {
    await _open(t, const Size(390, 844), lines: 60);
    final first = t.getRect(find.text('説明の0つ目の行')).top;
    await _keyboard(t, 336);
    expect(t.getRect(find.text('説明の0つ目の行')), _within(_area(t)));
    expect(first, greaterThan(0));
  });
}
