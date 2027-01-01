import 'dart:io';

import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/day_strip.dart';
import 'package:context_hub_client/ui/look/ends_row.dart';
import 'package:context_hub_client/ui/look/field_name.dart';
import 'package:context_hub_client/ui/look/icons.dart';
import 'package:context_hub_client/ui/look/keep_in_view.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/look/marks.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/look/selectable_phrase.dart';
import 'package:context_hub_client/ui/look/tap.dart';
import 'package:context_hub_client/ui/parts.dart';
import 'package:context_hub_client/ui/theme.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {double width = 640, double scale = 1}) =>
    MaterialApp(
      theme: hubTheme(Brightness.light),
      home: MediaQuery.withClampedTextScaling(
        minScaleFactor: scale,
        maxScaleFactor: scale,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    );

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS),
    _android = TargetPlatformVariant.only(TargetPlatform.android);

void main() {
  test('行の列の並べ方は、幅と文字の大きさで決める', () {
    HubRowShape fit(double width, double scale, {bool touch = false}) =>
        HubRowShape.fit(width, TextScaler.linear(scale), touch: touch);
    expect(fit(640, 1), HubRowShape.columns);
    expect(fit(640, 1.3), HubRowShape.below);
    expect(fit(500, 1), HubRowShape.below);
    expect(fit(350, 1, touch: true), HubRowShape.side);
    expect(fit(350, 1.3, touch: true), HubRowShape.below);
    expect(fit(900, 1, touch: true), HubRowShape.side);
  });

  group('行', () {
    HubRow row({
      HubRowShape shape = HubRowShape.columns,
      String? when = '12/31(木)',
      String? note,
      bool selected = false,
      bool sent = false,
      HubRowQuick? quick,
      VoidCallback? onTap,
      Widget? end,
    }) => HubRow(
      mark: const SizedBox.square(
        dimension: 32,
        child: RingMark(RingState.own),
      ),
      text: '会場に電話する',
      onTap: onTap ?? () {},
      semanticLabel: '会場に電話する、町内会、12/31(木)',
      shape: shape,
      project: '町内会',
      when: when,
      note: note,
      selected: selected,
      sent: sent,
      quick: quick,
      end: end,
    );

    testWidgets('指で押す端末では日付を文の右に置き、右端にボタンがあれば文の下に置く', (tester) async {
      final text = find.byType(PhraseText), date = find.text('12/31(木)');
      await tester.pumpWidget(_host(row(shape: HubRowShape.side), width: 360));
      expect(
        tester.getTopLeft(date).dx,
        greaterThan(tester.getTopRight(text).dx),
      );
      final wide = tester.getSize(find.byType(HubRow));

      await tester.pumpWidget(
        _host(
          row(
            shape: HubRowShape.side,
            end: const SizedBox(width: 72, height: 44, child: Text('外す')),
          ),
          width: 360,
        ),
      );
      // 文と日付とボタンを横に3つ並べると、短い文でも折り返してしまう。
      expect(
        tester.getTopLeft(date).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(text).dy),
      );
      expect(
        tester.getTopLeft(date).dx,
        lessThan(tester.getTopLeft(find.text('外す')).dx),
      );
      expect(tester.getSize(find.byType(HubRow)).width, wide.width);
      expect(tester.takeException(), isNull);
    }, variant: _android);

    testWidgets('広い画面ではプロジェクトと日付を右の列にそろえ、狭ければ文の下に置く', (tester) async {
      double x(String text) => tester.getTopLeft(find.text(text)).dx;
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              row(),
              row(when: null, note: '必ず'),
            ],
          ),
        ),
      );
      final columns = tester.widgetList<Text>(find.text('町内会')).toList();
      expect(columns, hasLength(2));
      final lefts = [
        for (final e in find.text('町内会').evaluate())
          tester.getTopLeft(find.byElementPredicate((o) => o == e)).dx,
      ];
      // 日付のない行でも、プロジェクトの列はずれない。
      expect(lefts.toSet(), hasLength(1));
      expect(x('12/31(木)'), greaterThan(lefts.first));

      await tester.pumpWidget(_host(row(shape: HubRowShape.below), width: 300));
      expect(
        tester.getTopLeft(find.text('町内会')).dy,
        greaterThan(tester.getBottomLeft(find.text('会場に電話する')).dy - 1),
      );
      expect(tester.takeException(), isNull);
    }, variant: _mac);

    testWidgets('反映待ちの印は日付の左に添え、右の列の位置をほかの行とそろえる', (tester) async {
      await tester.pumpWidget(
        _host(
          Column(
            children: [
              row(),
              row(sent: true, note: '必ず'),
              row(sent: true, when: null),
            ],
          ),
        ),
      );
      Rect of(Finder all, int i) => tester.getRect(all.at(i));
      final project = find.text('町内会'),
          date = find.text('12/31(木)'),
          mark = find.byType(PendingMark);
      expect(mark, findsNWidgets(2));
      expect({
        for (final i in [0, 1, 2]) of(project, i).left,
      }, hasLength(1));
      expect(of(date, 1).right, of(date, 0).right);
      expect(of(mark, 0).right, lessThan(of(date, 1).left));
      // 日付のない行では、日付の列の右端に置く。どちらも、文の1行目の高さにそろえる。
      expect(of(mark, 1).right, closeTo(of(date, 0).right, 1));
      for (final i in [0, 1]) {
        expect(
          of(mark, i).center.dy,
          closeTo(of(project, i + 1).center.dy, 2),
          reason: '$i',
        );
      }
      expect(tester.takeException(), isNull);
    }, variant: _mac);

    testWidgets('キーボードで選んだ行にも、重ねたときの操作を出す', (tester) async {
      var opened = 0, picked = 0;
      const quick = Key('quick');
      await tester.pumpWidget(
        _host(
          row(
            onTap: () => opened++,
            quick: (
              key: quick,
              icon: HubIcons.sun,
              label: '今日やる',
              onPressed: () => picked++,
            ),
          ),
        ),
      );
      expect(find.byKey(quick), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(find.byKey(quick), findsOne);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((opened, picked), (1, 0));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect((opened, picked), (1, 1));
    }, variant: _mac);

    testWidgets('選んでいることと、押せることを読み上げでも伝える', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(_host(row(selected: true)));
      expect(
        tester.getSemantics(find.bySemanticsLabel('会場に電話する、町内会、12/31(木)')),
        isSemantics(isButton: true, isSelected: true, hasTapAction: true),
      );
      semantics.dispose();
    });

    testWidgets('指で押す端末では、行の高さを48以上にする', (tester) async {
      await tester.pumpWidget(_host(row(shape: HubRowShape.side), width: 350));
      expect(
        tester.getSize(find.byType(HubRow)).height,
        greaterThanOrEqualTo(48),
      );
      expect(tester.takeException(), isNull);
    }, variant: _android);
  });

  testWidgets('見出しの補足は、隣に入りきらなければ、途中で折り返さずに下の行へ送る', (tester) async {
    for (final (width, below) in [(280.0, false), (200.0, true)]) {
      await tester.pumpWidget(
        _host(const HubSection('明日の自分へ', note: '書かなくてもかまいません'), width: width),
      );
      final title = tester.getRect(find.byType(PhraseText)),
          note = tester.getRect(find.text('書かなくてもかまいません'));
      expect(note.height, lessThan(24), reason: '$width');
      expect(note.top >= title.bottom - 1, below, reason: '$width');
      expect(note.left, below ? title.left : title.right + 10);
    }
  });

  testWidgets('押すと開く行の補足は、幅の半分に入らなければ、題の下に回す', (tester) async {
    for (final (width, scale, below) in [
      (360.0, 1.0, false),
      (360.0, 2.0, true),
      (240.0, 1.0, true),
    ]) {
      await tester.pumpWidget(
        _host(
          HubLine('方針・知識', note: '確かめが要るもの 2件', onPressed: () {}),
          width: width,
          scale: scale,
        ),
      );
      final title = tester.getRect(find.byType(PhraseText)),
          note = tester.getRect(find.text('確かめが要るもの 2件'));
      expect(note.top >= title.bottom - 1, below, reason: '$width×$scale');
      expect(note.left > title.right, !below, reason: '$width×$scale');
      expect(note.right, lessThanOrEqualTo(width - 14 - 25));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
    '文の右に置いた操作は、1行の文と、文字の高さがそろう',
    (tester) async {
      await tester.pumpWidget(
        _host(
          EndsRow(
            leadWidth: 26,
            lead: const Text('2'),
            labels: const ['終えた'],
            ends: [HubLink('終えた', size: 13, onPressed: () {})],
            child: const Text('会場に電話する'),
          ),
        ),
      );
      double middle(String text) => tester.getCenter(find.text(text)).dy;
      expect(middle('終えた'), closeTo(middle('会場に電話する'), 1.5));
      expect(
        tester.getTopLeft(find.text('2')).dy,
        closeTo(tester.getTopLeft(find.text('会場に電話する')).dy, 1),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('「戻る」と「閉じる」の標準のボタンも、アプリの印で出す', (tester) async {
    await tester.pumpWidget(
      _host(const Row(children: [BackButton(), CloseButton()])),
    );
    for (final (button, icon) in [
      (BackButton, HubIcons.back),
      (CloseButton, HubIcons.close),
    ]) {
      final shown = find.descendant(
        of: find.byType(button),
        matching: find.byType(HubIcon),
      );
      expect(tester.widget<HubIcon>(shown).icon, icon);
    }
  });

  group('書く欄', () {
    testWidgets('見出しのない欄は、書いた後も、何の欄かを読み上げる。読み上げの止まるところは替わらない', (tester) async {
      final handle = tester.ensureSemantics(), text = TextEditingController();
      addTearDown(text.dispose);
      await tester.pumpWidget(
        _host(
          FieldName(
            'メモの文',
            controller: text,
            child: TextField(
              controller: text,
              decoration: const InputDecoration(hintText: '思いついたことを、そのまま'),
            ),
          ),
        ),
      );
      SemanticsNode field() => tester.getSemantics(find.byType(EditableText));
      final empty = field(), id = empty.id;
      // 空の間は、欄の中の案内だけを読む（同じことを2回読まない）。
      expect(empty.label, '思いついたことを、そのまま');
      await tester.enterText(find.byType(TextField), '椅子を予約した');
      await tester.pumpAndSettle();
      expect(field().label, 'メモの文');
      expect(field().value, '椅子を予約した');
      expect(field().id, id);
      handle.dispose();
    });

    test('見出し（`labelText`）のない書く欄には、読み上げの名前を付ける', () {
      final missing = <String>[];
      var checked = 0;
      for (final file in Directory(
        'lib/ui',
      ).listSync(recursive: true).whereType<File>()) {
        if (!file.path.endsWith('.dart')) continue;
        final source = file.readAsStringSync();
        for (final m in RegExp(
          r'(?<![\w.`])Text(Form)?Field\(',
        ).allMatches(source)) {
          var depth = 0, end = m.end - 1;
          do {
            if (source[end] == '(') depth++;
            if (source[end] == ')') depth--;
            end++;
          } while (depth > 0);
          checked++;
          if (source.substring(m.start, end).contains('labelText:')) continue;
          // `FieldName`のすぐ内側（名前とコントローラーの後）にあること。
          final before = source.substring(0, m.start),
              name = before.lastIndexOf('FieldName(');
          if (name < 0 || m.start - name > 200) {
            missing.add('${file.path}:${'\n'.allMatches(before).length + 1}');
          }
        }
      }
      expect(missing, isEmpty);
      expect(checked, greaterThan(40));
    });

    test('必ず書く欄は、書く前から朱にしない。書いて消したときと、同じ行のほかの欄に書いたときは知らせる', () {
      const problem = '名前を入れてください。';
      final name = RequiredText(), beside = TextEditingController();
      addTearDown(name.dispose);
      addTearDown(beside.dispose);
      expect(name.shown(problem, [beside]), isNull);
      beside.text = '安い';
      expect(name.shown(problem, [beside]), problem);
      beside.clear();
      expect(name.shown(problem, [beside]), isNull);
      name.text = '案A';
      expect(name.shown(null, [beside]), isNull);
      name.text = ' ';
      expect(name.shown(problem, [beside]), problem);
      // 開いたときに書いてあったものを消しても、知らせる。
      final written = RequiredText(text: '案B')..text = '';
      addTearDown(written.dispose);
      expect(written.shown(problem), problem);
    });
  });

  testWidgets('写せる文は、折り返しのために入れた幅のない文字を写さず、Tabでは止まらない', (tester) async {
    const words = '町内会の集まりの会場を予約してから、案内を配る';
    await tester.runAsync(Phrases.load);
    addTearDown(Phrases.unload);
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      _host(
        Column(
          children: [
            TextButton(onPressed: () {}, child: const Text('前')),
            const SelectablePhrase(words, style: TextStyle(fontSize: 20)),
            TextButton(onPressed: () {}, child: const Text('後')),
          ],
        ),
      ),
    );
    // 画面に出している文には、文節で折り返すための文字が入っている。
    final shown = tester.widget<RichText>(
      find.descendant(
        of: find.byType(PhraseText),
        matching: find.byType(RichText),
      ),
    );
    expect(shown.text.toPlainText(), isNot(words));
    final rect = tester.getRect(find.byType(PhraseText)),
        mouse = await tester.startGesture(
          rect.topLeft + const Offset(1, 8),
          kind: PointerDeviceKind.mouse,
        );
    await tester.pump(const Duration(milliseconds: 100));
    await mouse.moveTo(rect.bottomRight - const Offset(1, 8));
    await tester.pump();
    await mouse.up();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(copied, [words]);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    final visited = <String>[];
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final button = FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<TextButton>();
      visited.add((button?.child as Text?)?.data ?? '文');
    }
    expect(visited, ['前', '後']);
    expect(tester.takeException(), isNull);
  }, variant: _mac);

  group('14日の帯', () {
    final days = <HubStripDay>[
      for (var i = 0; i < 14; i++)
        (
          date: '2026-12-${(18 + i).toString().padLeft(2, '0')}',
          count: i == 0
              ? 5
              : i == 3
              ? 1
              : 0,
          late: i == 0 ? 2 : 0,
        ),
    ];
    Widget strip({String? selected, ValueChanged<String?>? onChanged}) =>
        DayStrip(
          days: days,
          selected: selected,
          onChanged: onChanged ?? (_) {},
        );

    testWidgets('件数と過ぎた件数を読み上げ、選んだ日をもう一度押すと外す', (tester) async {
      final semantics = tester.ensureSemantics();
      final chosen = <String?>[];
      await tester.pumpWidget(_host(strip(onChanged: chosen.add)));
      expect(
        find.bySemanticsLabel('12月18日(金)、今日、期日のあるもの5件（うち過ぎたもの2件）'),
        findsOne,
      );
      expect(find.bySemanticsLabel('12月21日(月)、期日のあるもの1件'), findsOne);
      expect(find.bySemanticsLabel('12月19日(土)、期日のあるものはありません'), findsOne);
      await tester.tap(find.byKey(const Key('next-day-2026-12-21')));
      await tester.pumpWidget(
        _host(strip(selected: '2026-12-21', onChanged: chosen.add)),
      );
      await tester.tap(find.byKey(const Key('next-day-2026-12-21')));
      expect(chosen, ['2026-12-21', null]);
      semantics.dispose();
    }, variant: _mac);

    testWidgets('入りきらない幅では、縮めずに横へ流す', (tester) async {
      await tester.pumpWidget(_host(strip(), width: 390));
      final first = find.byKey(const Key('next-day-2026-12-18')),
          last = find.byKey(const Key('next-day-2026-12-31'));
      expect(tester.getSize(first).width, greaterThanOrEqualTo(46));
      expect(tester.getTopLeft(last).dx, greaterThan(390));
      await tester.ensureVisible(last);
      await tester.pumpAndSettle();
      expect(tester.getTopRight(last).dx, lessThanOrEqualTo(390));
      expect(tester.takeException(), isNull);
    }, variant: _android);

    testWidgets('文字を2倍にしても、はみ出さない', (tester) async {
      for (final width in [320.0, 640.0]) {
        await tester.pumpWidget(_host(strip(), width: width, scale: 2));
        expect(tester.takeException(), isNull);
      }
    }, variant: _mac);
  });

  testWidgets('畳んだまとまりは、開いているかを読み上げ、開いた分だけ中身を組み立てる', (tester) async {
    final semantics = tester.ensureSemantics();
    var open = false;
    late StateSetter set;
    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return HubFold(
              '休ませている項目 2件',
              tapKey: const Key('fold'),
              note: '12/31',
              open: open,
              onChanged: (value) => set(() => open = value),
              children: const [Text('中の行')],
            );
          },
        ),
      ),
    );
    expect(find.text('中の行'), findsNothing);
    expect(
      tester.getSemantics(find.byKey(const Key('fold'))),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: false),
    );
    await tester.tap(find.byKey(const Key('fold')));
    await tester.pumpAndSettle();
    expect(find.text('中の行'), findsOne);
    expect(
      tester.getSemantics(find.byKey(const Key('fold'))),
      isSemantics(isButton: true, hasExpandedState: true, isExpanded: true),
    );
    semantics.dispose();
  });

  group('キーボードで止まっているところ', () {
    final look = HubLook.resolve(Brightness.light);

    /// [button]に描いている枠。
    BorderSide side(WidgetTester tester, Finder button) =>
        (tester
                    .widget<Material>(
                      find
                          .descendant(
                            of: button,
                            matching: find.byType(Material),
                          )
                          .first,
                    )
                    .shape!
                as OutlinedBorder)
            .side;

    testWidgets('ボタンと札は、2pxの枠で示す（塗りのボタンは、地と見分けがつく墨の枠）', (tester) async {
      final buttons = <String, (Widget, Color)>{
        '塗り': (
          FilledButton(onPressed: () {}, child: const Text('塗り')),
          look.ink,
        ),
        '枠': (
          OutlinedButton(onPressed: () {}, child: const Text('枠')),
          look.acc,
        ),
        '文字': (TextButton(onPressed: () {}, child: const Text('文字')), look.acc),
        '印': (IconButton(onPressed: () {}, icon: const Text('印')), look.acc),
        '札': (
          ChoiceChip(
            label: const Text('札'),
            selected: false,
            onSelected: (_) {},
          ),
          look.acc,
        ),
      };
      await tester.pumpWidget(
        _host(
          Wrap(children: [for (final (button, _) in buttons.values) button]),
        ),
      );
      for (final MapEntry(key: name, value: (button, color))
          in buttons.entries) {
        final at = find.byWidget(button);
        expect(side(tester, at).width, lessThan(2), reason: name);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(
          (side(tester, at).width, side(tester, at).color),
          (2, color),
          reason: name,
        );
      }
      // 指で押している間は、止まっていても枠を出さない（画面を閉じて戻ったボタンに、枠だけが残って見えないように）。
      final outlined = find.byWidget(buttons['枠']!.$1);
      await tester.tap(outlined);
      Focus.of(tester.element(find.text('枠'))).requestFocus();
      await tester.pumpAndSettle();
      expect(side(tester, outlined).width, lessThan(2));
    }, variant: _android);

    testWidgets('自前の押せる部品も、同じ太さの枠で示す', (tester) async {
      await tester.pumpWidget(
        _host(HubTap(onTap: () {}, radius: 8, child: const Text('部品'))),
      );
      BoxBorder? ring() =>
          (tester
                      .widget<DecoratedBox>(
                        find.descendant(
                          of: find.byType(HubTap),
                          matching: find.byType(DecoratedBox),
                        ),
                      )
                      .decoration
                  as BoxDecoration)
              .border;
      expect(ring(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(ring(), Border.all(color: look.acc, width: 2));
    }, variant: _mac);
  });

  testWidgets('選ばれた印は、隠れていれば見えるところまで送り、選ばれていないものは動かさない', (tester) async {
    late StateSetter set;
    var chosen = -1;
    await tester.pumpWidget(
      _host(
        SizedBox(
          height: 200,
          child: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) {
                set = setState;
                return Column(
                  children: [
                    for (var i = 0; i < 10; i++)
                      KeepInView(
                        active: i == chosen,
                        child: SizedBox(height: 60, child: Text('印$i')),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final place = Scrollable.of(tester.element(find.text('印0'))).position;
    expect(place.pixels, 0);
    Future<void> choose(int index) async {
      set(() => chosen = index);
      await tester.pumpAndSettle();
    }

    // 見えているものを選んでも、動かさない。
    await choose(1);
    expect(place.pixels, 0);
    await choose(8);
    expect(place.pixels, 9 * 60 - 200);
    await choose(2);
    expect(place.pixels, 2 * 60);
  });

  testWidgets(
    '押す範囲は、指で押す端末で48、マウスで押す端末でも28を下回らない',
    (tester) async {
      final touch = debugDefaultPlatformIsTouch;
      await tester.pumpWidget(
        _host(
          Row(
            children: [
              RingButton(
                state: RingState.own,
                label: '完了にする',
                onPressed: () {},
              ),
              Flexible(child: HubLink('候補を見る', onPressed: () {})),
            ],
          ),
        ),
      );
      final least = touch ? 48.0 : 28.0,
          ring = tester.getSize(find.byType(RingButton));
      expect(ring.shortestSide, greaterThanOrEqualTo(least));
      expect(
        tester.getSize(find.byType(HubLink)).height,
        greaterThanOrEqualTo(least),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.macOS,
    }),
  );
}

/// いまの端末が、指で押す端末か（[HubLook.touch]と同じ見分け方）。
bool get debugDefaultPlatformIsTouch => HubLook.resolve(Brightness.light).touch;
