import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/memo_splits.dart' show mixedMemosPath;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/press_guard.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, startConfirm;
import 'confirm_vault.dart';
import 'memo_splits_test.dart' show mixedRow;
import 'milestones_revisits_test.dart' show ulidId, withRevisit;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'records_page_test.dart' show on;
import 'shelf_page_test.dart' show shelfVault;

/// 続けて押した2回目が、1回目で替わって出た別のボタンに当たらないこと（`PressGuard`）を確かめる。

Future<void> _wait(WidgetTester t, int milliseconds) async {
  for (var i = 0; i < milliseconds; i += 50) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// [finder]の所を、[gap]ミリ秒あけて[times]回押す。
Future<void> _tapAgain(
  WidgetTester t,
  Finder finder, {
  int gap = 300,
  int times = 2,
}) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  final place = t.getCenter(finder);
  for (var i = 0; i < times; i++) {
    if (i > 0) await _wait(t, gap);
    await t.tapAt(place);
  }
  await settleRows(t);
}

List<(Object?, Object?)> _sent(SeedAccess access) => [
  for (final d in access.sent) (d.meta['operation'], d.meta['action']),
];

/// 押すと名前の替わるボタンと、その下の「次へ」を並べた画面。押した回数を数える。
class _Turns extends StatefulWidget {
  const _Turns();
  @override
  State<_Turns> createState() => _TurnsState();
}

class _TurnsState extends State<_Turns> {
  int sent = 0, undone = 0, more = 0;
  final send = FocusNode(), undo = FocusNode();

  @override
  void dispose() {
    send.dispose();
    undo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Material(
    child: ListView(
      padding: EdgeInsets.zero,
      children: [
        SizedBox(
          height: 60,
          child: sent == undone
              ? TextButton(
                  key: const Key('send'),
                  focusNode: send,
                  onPressed: () => setState(() => sent++),
                  child: const Text('送る'),
                )
              : IconButton(
                  key: const Key('undo'),
                  focusNode: undo,
                  tooltip: '取り消す',
                  onPressed: () => setState(() => undone++),
                  icon: const Icon(Icons.undo),
                ),
        ),
        SizedBox(
          height: 60,
          child: IconButton(
            key: const Key('more'),
            tooltip: '次の月',
            onPressed: () => setState(() => more++),
            icon: const Icon(Icons.chevron_right),
          ),
        ),
        const TextField(key: Key('words')),
        const SizedBox(height: 2000),
      ],
    ),
  );
}

Future<_TurnsState> _turns(WidgetTester t) async {
  await t.pumpWidget(
    MaterialApp(
      builder: (context, child) => PressGuard(child: child!),
      home: const _Turns(),
    ),
  );
  return t.state(find.byType(_Turns));
}

void main() {
  group('替わって出たもの', () {
    testWidgets('同じ所の2回目は受けず、間をあければ押せる。続けて何回押しても同じ', (t) async {
      final s = await _turns(t);
      final place = t.getCenter(at('send'));
      for (var i = 0; i < 5; i++) {
        await t.tapAt(place);
        await _wait(t, 400);
      }
      expect((s.sent, s.undone), (1, 0));
      await _wait(t, 250);
      await t.tapAt(place);
      await t.pump();
      expect((s.sent, s.undone), (1, 1));
    });

    testWidgets('押し損ねてすぐ隣を押し直した1回と、別の所を押した1回は受ける', (t) async {
      final s = await _turns(t);
      // 境の近く。初めに押した所は変わっていない。
      final edge = t.getRect(at('more')).topCenter;
      await t.tapAt(edge + const Offset(0, 4));
      await t.pump(const Duration(milliseconds: 100));
      await t.tapAt(edge - const Offset(0, 4));
      await t.pump(const Duration(milliseconds: 100));
      expect((s.more, s.sent), (1, 1));
      // 押した所のものが替わっていても、離れた所はすぐに押せる。
      await t.tap(at('more'));
      await t.pump();
      expect(s.more, 2);
    });

    testWidgets('同じ名前のボタンは、続けて押せる', (t) async {
      final s = await _turns(t);
      for (var i = 0; i < 4; i++) {
        await t.tap(at('more'));
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(s.more, 4);
    });

    testWidgets('押した直後でも、同じ所から送れる。送った後に押したものは受ける', (t) async {
      final s = await _turns(t);
      final place = t.getCenter(at('send'));
      await t.tapAt(place);
      await t.pump(const Duration(milliseconds: 100));
      await t.dragFrom(place, const Offset(0, -40));
      await t.pump();
      final list = t.state<ScrollableState>(find.byType(Scrollable).first);
      expect(list.position.pixels, greaterThan(0));
      list.position.jumpTo(0);
      await t.pump();
      await t.tapAt(place);
      await t.pump();
      expect((s.sent, s.undone), (1, 1));
    });

    for (final (name, move) in [
      (
        'ホイールで送った',
        (Offset place) => [
          PointerScrollEvent(position: place, scrollDelta: Offset.zero),
        ],
      ),
      (
        'マウスを別の所へ動かして戻った',
        (Offset place) => [
          PointerHoverEvent(position: place + const Offset(0, 200)),
          PointerHoverEvent(position: place),
        ],
      ),
    ]) {
      testWidgets('$name後に押したものも受ける', (t) async {
        final s = await _turns(t);
        final place = t.getCenter(at('send'));
        await t.tapAt(place);
        await t.pump();
        for (final event in move(place)) {
          await t.sendEventToBinding(event);
        }
        await t.tapAt(place);
        await t.pump();
        expect((s.sent, s.undone), (1, 1));
      });
    }

    testWidgets('EnterとSpaceも、止まるところがひとりでに移ったら受けない。自分で移れば受ける', (t) async {
      final s = await _turns(t);
      s.send.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(s.sent, 1);
      // 替わって出たボタンに、ひとりでに止まった。
      s.undo.requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pump();
      expect(s.undone, 0);
      // 矢印やTabで動いてから押したものは、選んで押したもの。
      await t.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pump();
      expect(s.undone, 1);
    });

    testWidgets('書く欄では、続けて押しても受ける', (t) async {
      await _turns(t);
      await t.enterText(at('words'), 'hello world');
      final place = t.getTopLeft(at('words')) + const Offset(20, 20);
      await t.tapAt(place);
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(place);
      await t.pump();
      final words = t
          .state<EditableTextState>(find.byType(EditableText))
          .textEditingValue;
      expect(words.selection.isCollapsed, isFalse);
    });
  });

  for (final (name, size) in [
    ('広い画面', const Size(1280, 800)),
    ('広い画面（大）', const Size(1440, 900)),
    ('電話', const Size(390, 844)),
  ]) {
    testWidgets('$name: 「期日」の札を続けて押しても、ずれてきた「完了」を送らない', (t) async {
      const seeds = [Seed('苗を注文する', day: 20), Seed('本を返す', day: 21)];
      final (_, access) = await startNext(t, seeds, size: size);
      await settleRows(t);
      await openNextRow(t, seedTag(seeds, 0));
      await tapShown(t, at('pane-due'));
      await settleRows(t);
      await _tapAgain(t, at('pane-due-${hubToday()}'), gap: 200, times: 3);
      expect(_sent(access), [('item-schedule', null)]);
    });
  }

  testWidgets('「ほか」の「取りかかり中にする」を続けて押しても、替わって出た操作を送らない', (t) async {
    const seeds = [Seed('苗を注文する', day: 20), Seed('本を返す', day: 21)];
    final (c, access) = await startNext(t, seeds, size: const Size(1280, 800));
    await settleRows(t);
    final tag = seedTag(seeds, 0);
    await openNextRow(t, tag);
    await openItemMore(t, tag);
    await settleRows(t);
    await _tapAgain(t, at('progress-start-$tag'));
    expect(_sent(access), [('item-progress', null)]);
    expect(c.today.picks, isEmpty);
  });

  testWidgets('キーボードで続けて押しても、ひとりでに移った先の操作を送らない', (t) async {
    const seeds = [Seed('苗を注文する', day: 20), Seed('本を返す', day: 21)];
    final (c, access) = await startNext(t, seeds, size: const Size(1280, 800));
    await settleRows(t);
    await openNextRow(t, seedTag(seeds, 0));
    await tapShown(t, at('pane-due'));
    await settleRows(t);
    await focusOn(t, 'pane-due-${hubToday()}');
    for (var i = 0; i < 3; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await _wait(t, 300);
    }
    await settleRows(t);
    expect(_sent(access), [('item-schedule', null)]);
    expect(c.today.picks, isEmpty);
  });

  testWidgets('「反映待ち」が2件並んでいても、「取り消す」を続けて押して両方を取り消さない', (t) async {
    final (c, access) = await startConfirm(t, size: const Size(1280, 1600));
    final item = c.repository!.projects[confirmProject]!.nowItems.firstWhere(
      (i) => i.key == seedKey(confirmSeeds(), ConfirmSeed.settled.index),
    );
    await c.requestItemEffort(confirmProject, item.key, 'quick');
    await c.requestItemContexts(confirmProject, item.key, [
      '電話',
    ], seen: item.contexts);
    await t.pumpAndSettle();
    await openItemPane(t, confirmProject, item);
    await settleRows(t);
    final lines = find.byWidgetPredicate(
      (w) => '${w.key}'.contains('pane-withdraw-'),
    );
    expect(lines, findsNWidgets(2));
    await _tapAgain(t, lines.first);
    expect(access.requests, hasLength(1));
  });

  testWidgets('電話: 行を続けて押しても、出てきた面を閉じない', (t) async {
    const seeds = [Seed('苗を注文する', day: 20), Seed('本を返す', day: 21)];
    await startNext(t, seeds, size: const Size(390, 844));
    await settleRows(t);
    final row = at('next-row-${seedTag(seeds, 0)}'), place = t.getCenter(row);
    await t.tapAt(place);
    await _wait(t, 300);
    // 出てきた面の外側（覆い）に当たっている。
    expect(place.dy, lessThan(t.getTopLeft(at('next-sheet')).dy));
    await t.tapAt(place);
    await settleRows(t);
    expect(at('next-sheet'), findsOneWidget);
    await t.tapAt(place);
    await settleRows(t);
    expect(at('next-sheet'), findsNothing);
  });

  testWidgets('記録の「ほか」で「読んだ」を続けて押しても、「資料から外す」を送らない', (t) async {
    final files = withRevisit(
          shelfVault(),
          n: 1,
          input: ulidId('IN', 801),
          on: hubToday(),
          note: '続きを考える',
        ),
        access = SeedAccess(files),
        c = HubController(access, sampleLoader: () async => access.files);
    t.view.physicalSize = const Size(1280, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    await openPage(t, 'recent');
    await openRecordRow(t, '集約の設計を決めたときのメモ');
    await openRecordMore(t);
    await settleRows(t);
    await _tapAgain(t, at('revisit-read'), times: 3);
    expect([for (final (op, _) in _sent(access)) op], ['record-revisit']);
  });

  for (final gap in [100, 300]) {
    testWidgets('「このままでいい」を$gapミリ秒あけて続けて押しても、次のメモには答えない', (t) async {
      const seeds = [
        Seed('買い物と返事の話', kind: SeedKind.proposal, day: 28),
        Seed('旅行と家の話', kind: SeedKind.proposal, day: 27),
        Seed('仕事と庭の話', kind: SeedKind.proposal, day: 26),
      ];
      final (_, access) = await startNext(
        t,
        seeds,
        projects: {'context-hub': (title: '案内の冊子', moved: on(1))},
        change: (files) => {
          ...files,
          mixedMemosPath: jsonEncode({
            'schema_version': 1,
            'total': 3,
            'memos': [
              for (var i = 0; i < 3; i++)
                {
                  ...mixedRow,
                  'text': seeds[i].text,
                  'input_id': seedInput(i),
                  'text_input_id': seedInput(i),
                  'path': '00_inbox/2026-11-${28 - i}_${seedInput(i)}.md',
                },
            ],
          }),
        },
      );
      await openPage(t, 'weekly');
      await settleRows(t);
      await _tapAgain(t, at('weekly-mixed-keep-${seedInput(0)}'), gap: gap);
      expect(access.sent.single.meta['input_id'], seedInput(0));
      // 間をあければ、次のメモにも答えられる。
      await settleRows(t);
      await t.tap(at('weekly-mixed-keep-${seedInput(1)}'));
      await settleRows(t);
      expect(access.requests, hasLength(2));
    });
  }
}
