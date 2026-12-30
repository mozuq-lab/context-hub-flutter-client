import 'package:context_hub_client/ui/parts.dart';
import 'package:context_hub_client/ui/save_checks.dart';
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

/// 説明の下に、欄が1つあるダイアログを開く。[size]は画面、[title]は題、[lines]は説明の行の数、[words]は1行ごとに足す文、
/// [more]は欄の下に並べるもの、[actions]は「やめる」の前に並べるボタンの名前。
Future<void> _open(
  WidgetTester t,
  Size size, {
  String title = '決まったことにする',
  int lines = 3,
  String words = '',
  List<Widget> more = const [],
  List<String> actions = const [],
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
                      for (var i = 0; i < lines; i++) Text('説明の$iつ目の行$words'),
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
                for (final name in actions)
                  TextButton(onPressed: () {}, child: Text(name)),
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

/// ダイアログの本文を送っている面（いちばん外の、縦に送る面）。
ScrollPosition _position(WidgetTester t) => t
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(Scrollable),
          )
          .first,
    )
    .position;

/// 書いている行（キャレットのある行）の場所。
Rect _line(WidgetTester t) {
  final text = t.state<EditableTextState>(find.byType(EditableText)),
      line = text.renderEditable;
  return MatrixUtils.transformRect(
    line.getTransformTo(null),
    line.getLocalRectForCaret(text.textEditingValue.selection.extent),
  );
}

/// 端末を[size]の向きに回し、画面のキーボードを[keyboard]の高さにする。
Future<void> _turn(WidgetTester t, Size size, double keyboard) async {
  t.view.physicalSize = size;
  t.view.viewInsets = FakeViewPadding(bottom: keyboard);
  await t.pumpAndSettle();
  // 回した直後の1コマは、キーボードの分の余白が追いつかず、ボタンが面からはみ出す（標準のダイアログと同じ）。
  t.takeException();
}

/// 欄を押して、キーボードを[height]まで出す。
Future<void> _write(WidgetTester t, double height) async {
  await t.ensureVisible(find.byKey(_field));
  await t.pumpAndSettle();
  await t.tap(find.byKey(_field));
  await t.pumpAndSettle();
  await _keyboard(t, height);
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

/// 題も、本文と一緒に送る形になっているか。
bool _together(WidgetTester t, String title) => find
    .ancestor(
      of: find.text(title),
      matching: find.byType(SingleChildScrollView),
    )
    .evaluate()
    .isNotEmpty;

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

  group('題を上に残す形に戻っても、書いている欄がボタンの下に隠れない', () {
    for (final (size, scale, low, high) in const [
      (Size(390, 844), 1.5, 336.0, 290.0),
      (Size(390, 844), 1.5, 336.0, 0.0),
      (Size(360, 740), 1.3, 300.0, 262.0),
    ]) {
      testWidgets(
        '${size.width.round()}×${size.height.round()}・文字$scale倍: キーボードが$lowから$highに低くなる',
        (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          for (final lines in [0, 4, 6, 8, 12]) {
            for (final below in [0, 3, 12]) {
              await _open(
                t,
                size,
                lines: lines,
                more: [for (var i = 0; i < below; i++) Text('下の$i')],
              );
              await _write(t, low);
              final why = '説明$lines行・下に$below行';
              expect(_together(t, '決まったことにする'), isTrue, reason: why);
              await _keyboard(t, high);
              expect(_together(t, '決まったことにする'), isFalse, reason: why);
              expect(
                t.getRect(find.byKey(_field)),
                _within(_area(t)),
                reason: why,
              );
              await _keyboard(t, 0);
              await t.tap(find.text('やめる'));
              await t.pumpAndSettle();
            }
          }
        },
      );
    }

    testWidgets('端末を回して、上の説明が折り返して長くなったり、短くなったりしたとき', (t) async {
      for (final lines in [0, 1, 4, 12]) {
        await _open(
          t,
          const Size(390, 844),
          lines: lines,
          words: 'に、横向きなら1行に収まり、縦向きだと折り返す長さの文を足したもの',
          more: [for (var i = 0; i < 3; i++) Text('下の$i')],
        );
        await _write(t, 336);
        for (final (size, keyboard) in const [
          (Size(844, 390), 200.0),
          (Size(390, 844), 336.0),
        ]) {
          t.view.physicalSize = size;
          t.view.viewInsets = FakeViewPadding(bottom: keyboard);
          await t.pumpAndSettle();
          // 回した直後の1コマは、キーボードの分の余白が追いつかず、ボタンが面からはみ出す（標準のダイアログと同じ）。
          t.takeException();
          expect(_together(t, '決まったことにする'), size.height < 400);
          expect(
            t.getRect(find.byKey(_field)),
            _within(_area(t)),
            reason: '$size 説明$lines行',
          );
        }
        await _keyboard(t, 0);
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('欄の全部が入らないほど低い間は、書いている行を見せ、入るようになったら全部を見せる', (t) async {
      await _open(
        t,
        const Size(844, 390),
        lines: 6,
        more: [for (var i = 0; i < 6; i++) Text('下の$i')],
      );
      await _write(t, 270);
      final area = _area(t), field = t.getRect(find.byKey(_field));
      expect(area.height, lessThan(field.height));
      expect(
        t.getRect(find.byType(EditableText)),
        _within(area),
        reason: '書いている行',
      );
      await _keyboard(t, 200);
      expect(t.getRect(find.byKey(_field)), _within(_area(t)));
    });

    testWidgets('欄から離れて読んでいるときは、面が高くなっても、欄まで戻さない', (t) async {
      await _open(t, const Size(390, 844), lines: 60);
      await _write(t, 336);
      await t.drag(find.byType(DialogScroll), const Offset(0, 600));
      await t.pumpAndSettle();
      final line = [for (var i = 0; i < 60; i++) '説明の$iつ目の行']
          .firstWhere((s) => t.getRect(find.text(s)).top >= _area(t).top);
      final below = t.getRect(find.text(line)).top - _area(t).top;
      for (final height in [300.0, 200.0, 0.0]) {
        await _keyboard(t, height);
        expect(
          t.getRect(find.text(line)).top - _area(t).top,
          closeTo(below, .5),
          reason: 'キーボード$height',
        );
      }
    });
  });

  testWidgets('短い説明だけの確かめも、低い画面や大きな文字で、終わりまで読めて、どれも押せる', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    for (final size in const [Size(640, 360), Size(360, 640)]) {
      t.view.physicalSize = size;
      await t.pumpWidget(
        MaterialApp(
          key: ValueKey(size),
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => checkSecretsBeforeSave(
                context,
                'キーは sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123',
              ),
              child: const Text('開く'),
            ),
          ),
        ),
      );
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: '$size');
      for (final name in ['戻って直す', 'そのまま保存', '伏せ字にして保存']) {
        expect(find.text(name).hitTestable(), findsOneWidget, reason: '$size');
      }
      final text = find.textContaining('に見える文字列があります');
      await t.dragFrom(_area(t).center, const Offset(0, -2000));
      await t.pumpAndSettle();
      expect(
        t.getRect(text).bottom,
        lessThanOrEqualTo(_area(t).bottom),
        reason: '$size: 送ると、終わりまで読める',
      );
    }
  });

  group('題とボタンのほかに、場所を取るものがあるとき', () {
    const three = ['この日の値を取り消す', 'まとめて入力する画面を開く'];

    testWidgets('縦に積まれたボタンの分も数えて、書いている欄を見せる', (t) async {
      for (final keyboard in [260.0, 280.0, 300.0]) {
        await _open(t, const Size(360, 640), lines: 4, actions: three);
        await _write(t, keyboard);
        expect(
          t.getRect(find.text(three.first)).bottom,
          lessThanOrEqualTo(t.getRect(find.text('やめる')).top),
          reason: 'ボタンが縦に積まれている',
        );
        expect(t.takeException(), isNull);
        expect(
          t.getRect(find.byKey(_field)),
          _within(_area(t)),
          reason: 'キーボード$keyboard',
        );
        await _keyboard(t, 0);
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
      // 横に並ぶ広い画面では、題を上に残す。
      await _open(t, const Size(844, 390), actions: three);
      expect(_together(t, '決まったことにする'), isFalse);
    });

    testWidgets('ボタンを残すと1行も入らないほど低ければ、ボタンも本文と一緒に送る', (t) async {
      t.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(
        t,
        const Size(640, 360),
        actions: const ['この日の値を取り消す', '依頼する'],
      );
      await _write(t, 200);
      final text = t.state<EditableTextState>(find.byType(EditableText));
      expect(_line(t), _within(_area(t)));
      expect(t.testTextInput.hasAnyClients, isTrue);
      // ボタンは、下へ送ると見える。
      await t.drag(find.byKey(_field), const Offset(0, -300));
      await t.pumpAndSettle();
      expect(find.text('依頼する').hitTestable(), findsOneWidget);
      // キーボードを閉じると、ボタンは下に残る形に戻る。書きかけの欄は、同じもの。
      await _turn(t, const Size(640, 360), 0);
      expect(t.state<EditableTextState>(find.byType(EditableText)), same(text));
      expect(
        t.getRect(find.text('やめる')).top,
        greaterThanOrEqualTo(_area(t).bottom),
      );
    });

    testWidgets('端末の上の余白（時計や切り欠き）の分も数える', (t) async {
      t.view.padding = const FakeViewPadding(top: 48);
      t.view.viewPadding = const FakeViewPadding(top: 48);
      for (final keyboard in [230.0, 260.0, 278.0]) {
        await _open(t, const Size(360, 640), lines: 4);
        await _write(t, keyboard);
        expect(
          t.getRect(find.byKey(_field)),
          _within(_area(t)),
          reason: 'キーボード$keyboard',
        );
        await _keyboard(t, 0);
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
    });
  });

  group('書いている行を見失わない', () {
    testWidgets('端で少し切れているだけなら、低くなったときに見せる', (t) async {
      for (final below in [true, false]) {
        await _open(
          t,
          const Size(390, 844),
          lines: 40,
          more: [for (var i = 0; i < 40; i++) Text('下の$i')],
        );
        await _write(t, 300);
        final line = _line(t), area = _area(t), at = _position(t);
        // 行の3分の1が、下（か上）の端に隠れるところまで送る。
        final cut = line.height / 3;
        at.jumpTo(
          at.pixels +
              (below
                  ? line.bottom - area.bottom - cut
                  : line.top - area.top + cut),
        );
        await t.pumpAndSettle();
        expect(_line(t), isNot(_within(_area(t))));
        await _keyboard(t, 340);
        expect(_line(t), _within(_area(t)), reason: '下の端: $below');
        await _keyboard(t, 0);
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('開いてすぐ、下に隠れた欄が見える前にキーボードが出ても見せる', (t) async {
      await _open(t, const Size(390, 844), lines: 40);
      expect(_line(t), isNot(_within(_area(t))));
      t
          .state<EditableTextState>(find.byType(EditableText))
          .widget
          .focusNode
          .requestFocus();
      await t.pump();
      // 欄は自分でも見えるところまで送るが、面はその後で低くなる。
      await _keyboard(t, 300);
      expect(_line(t), _within(_area(t)));
    });

    testWidgets('時計のある電話を、書きながら横に回す', (t) async {
      t.view.padding = const FakeViewPadding(top: 24);
      t.view.viewPadding = const FakeViewPadding(top: 24);
      for (final lines in [0, 4, 12, 20]) {
        await _open(
          t,
          const Size(360, 800),
          lines: lines,
          words: 'に、横向きなら1行に収まり、縦向きだと折り返す長さの文を足したもの',
          more: [for (var i = 0; i < 3; i++) Text('下の$i')],
        );
        await _write(t, 300);
        for (var i = 0; i < 2; i++) {
          await _turn(t, const Size(800, 360), 200);
          expect(_line(t), _within(_area(t)), reason: '横・説明$lines行');
          await _turn(t, const Size(360, 800), 300);
          expect(_line(t), _within(_area(t)), reason: '縦・説明$lines行');
        }
        await _keyboard(t, 0);
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
    });

    testWidgets('幅だけが狭くなって、上の説明が折り返しても見せる', (t) async {
      await _open(
        t,
        const Size(640, 400),
        lines: 12,
        words: 'に、広い窓なら1行に収まり、狭くすると折り返す長さの文を足したもの' * 2,
        more: [for (var i = 0; i < 12; i++) Text('下の$i')],
      );
      await _write(t, 0);
      expect(_line(t), _within(_area(t)));
      await _turn(t, const Size(480, 400), 0);
      expect(_line(t), _within(_area(t)));
      await _turn(t, const Size(640, 400), 0);
      expect(_line(t), _within(_area(t)));
    });

    testWidgets('指で送って読み始めたら、書いている行が端に残っていても戻さない', (t) async {
      await _open(
        t,
        const Size(390, 844),
        lines: 40,
        more: [for (var i = 0; i < 40; i++) Text('下の$i')],
      );
      await _write(t, 300);
      final area = _area(t);
      // 書いている行が、上の端に少しだけ残るところまで、指で送る。
      await t.timedDragFrom(
        area.center,
        Offset(0, area.top - _line(t).bottom + 4),
        const Duration(milliseconds: 300),
      );
      await t.pumpAndSettle();
      final seen = _position(t).pixels;
      await _keyboard(t, 280);
      expect(_position(t).pixels, seen);
    });

    testWidgets('指で送って読んでいる間に本文が伸びても、欄まで戻さない', (t) async {
      final more = ValueNotifier(0);
      addTearDown(more.dispose);
      await _open(
        t,
        const Size(390, 844),
        lines: 40,
        more: [
          ValueListenableBuilder(
            valueListenable: more,
            builder: (_, n, _) => Column(
              children: [for (var i = 0; i < 40 + n; i++) Text('下の$i')],
            ),
          ),
        ],
      );
      await _write(t, 300);
      expect(_line(t), _within(_area(t)));
      await t.drag(find.byType(DialogScroll), const Offset(0, -400));
      await t.pumpAndSettle();
      final seen = _position(t).pixels;
      more.value = 10;
      await t.pumpAndSettle();
      expect(_position(t).pixels, seen);
    });

    testWidgets('勢いで送っている途中に並べ方が替わっても、誤りにならない', (t) async {
      for (final frames in [0, 2, 6]) {
        await _open(
          t,
          const Size(390, 700),
          lines: 60,
          more: [for (var i = 0; i < 12; i++) Text('下の$i')],
        );
        await _write(t, 330);
        expect(_together(t, '決まったことにする'), isFalse);
        await t.flingFrom(_area(t).center, const Offset(0, 60), 3000);
        for (var i = 0; i < frames; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        t.view.viewInsets = const FakeViewPadding(bottom: 376);
        await t.pump(const Duration(milliseconds: 16));
        expect(t.takeException(), isNull, reason: '$framesコマ');
        await t.pumpAndSettle();
        expect(_together(t, '決まったことにする'), isTrue);
        await _keyboard(t, 0);
        await t.tap(find.text('やめる'));
        await t.pumpAndSettle();
      }
    });

    // 「使い方を探す」「タグで絞り込む」の作り。欄は、結果を送る面の上にある。
    group('欄が、送る面の外にあるとき', () {
      Future<void> search(WidgetTester t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialog) => HubAlertDialog(
                    title: const Text('使い方を探す'),
                    onClose: () => Navigator.pop(dialog),
                    content: SizedBox(
                      width: 420,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const TextField(key: _field, autofocus: true),
                          Flexible(
                            child: DialogScroll(
                              child: Column(
                                children: [
                                  for (var i = 0; i < 60; i++)
                                    Text('説明の$iつ目の行'),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('閉じる'),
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
        await _keyboard(t, 336);
      }

      testWidgets('探す言葉を書きながら横に回しても、欄が見える', (t) async {
        await search(t);
        for (final (size, keyboard) in const [
          (Size(844, 390), 200.0),
          (Size(800, 360), 200.0),
        ]) {
          await _turn(t, size, keyboard);
          expect(_together(t, '使い方を探す'), isTrue);
          expect(_line(t), _within(_area(t)), reason: '$size');
          await _turn(t, const Size(390, 844), 336);
        }
      });

      testWidgets('結果を下へ送って読んでいるときは、欄まで戻さない', (t) async {
        await search(t);
        await t.drag(find.byType(DialogScroll), const Offset(0, -500));
        await t.pumpAndSettle();
        final edge = _area(t).top;
        final seen = [for (var i = 0; i < 60; i++) i]
            .firstWhere((i) => t.getRect(find.text('説明の$iつ目の行')).top >= edge);
        await _turn(t, const Size(844, 390), 200);
        final area = _area(t);
        expect(t.getRect(find.text('説明の$seenつ目の行')), _within(area.inflate(24)));
      });
    });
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
