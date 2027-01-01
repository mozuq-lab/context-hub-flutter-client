import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/item_ops.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/item_op_store.dart';
import 'package:context_hub_client/ui/app.dart';

import 'blocks_day_close_withdraw_test.dart' show nextKey;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'progress_test.dart' show withProgress;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

class _Unreadable extends MemoryUIAccess {
  bool failing = true;
  @override
  Future<String?> readState(String name) async {
    if (failing && name == ItemOpStore.fileName) throw StateError('読めない');
    return super.readState(name);
  }
}

final _tag = nextKey.substring(0, 12);

/// 取りかかり中の印を付けた（候補ではない）次の一手のある、架空の記録。
Map<String, String> _files() =>
    withProgress(fixtureFiles(), 0, since: '2026-11-24');

/// 架空の記録でプロジェクトの画面を開き、次の一手の1件を選ぶ。
Future<(HubController, MemoryUIAccess)> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 1000),
  double textScale = 1,
  ItemOpHabits? habits,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  final access = MemoryUIAccess();
  await access.init();
  final files = _files();
  access.current = fixture(files);
  if (habits != null) {
    access.states[ItemOpStore.fileName] = jsonEncode(habits.toJson());
  }
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await c.useSample();
  await tester.pumpAndSettle();
  c.openPage('project:$projectId');
  await tester.pumpAndSettle();
  await openNextRow(tester, _tag);
  return (c, access);
}

/// 「ほか」に並ぶ操作の鍵（画面の上から順。同じ高さでは左から）。
List<String> _choices(WidgetTester tester) {
  final all =
      [
        for (final e
            in find
                .descendant(
                  of: find.byKey(const Key('pane-more-choices')),
                  matching: find.byType(TextButton),
                )
                .evaluate())
          if (e.widget.key case ValueKey<String>(:final value))
            (value, tester.getTopLeft(find.byKey(Key(value)))),
      ]..sort((a, b) {
        final down = a.$2.dy.compareTo(b.$2.dy);
        return down != 0 ? down : a.$2.dx.compareTo(b.$2.dx);
      });
  return [for (final c in all) c.$1];
}

/// 「ほか」のまとまりの見出しのうち、出ているもの（画面の上から順）。
List<String> _groups(WidgetTester tester) {
  final all = [
    for (final label in ['よく使う', for (final g in ItemOpGroup.values) g.label])
      if (find
          .descendant(
            of: find.byKey(const Key('pane-more-choices')),
            matching: find.text(label),
          )
          .evaluate()
          .isNotEmpty)
        (label, tester.getTopLeft(find.text(label)).dy),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final g in all) g.$1];
}

void main() {
  group('よく使う操作の並び', () {
    test('回数の多い順に、同じ回数なら最近使った順に並べ、その日の間は変えない', () {
      var habits = const ItemOpHabits();
      for (final op in [
        ItemOp.effort,
        ItemOp.wait,
        ItemOp.schedule,
        ItemOp.schedule,
        ItemOp.agenda,
      ]) {
        habits = habits.use(op, '2026-12-22');
      }
      // その日に決めた並びは、使っても変わらない。
      expect(habits.order, isEmpty);
      final next = habits.on('2026-12-23');
      expect(next.order, [
        ItemOp.schedule,
        ItemOp.agenda,
        ItemOp.wait,
        ItemOp.effort,
      ]);
      final used = next
          .use(ItemOp.effort, '2026-12-23')
          .use(ItemOp.effort, '2026-12-23');
      expect(used.order, next.order);
      expect(used.on('2026-12-24').order.first, ItemOp.effort);
      // 出せない操作は飛ばして、次の操作で埋める。
      expect(next.frequent({ItemOp.wait, ItemOp.effort, ItemOp.note}), [
        ItemOp.wait,
        ItemOp.effort,
      ]);
    });

    test('固定したものを先に出し、4つを超えて固定しない', () {
      var habits = const ItemOpHabits(
        order: [ItemOp.schedule, ItemOp.wait],
        orderedOn: '2026-12-23',
      ).pin(ItemOp.note, true).pin(ItemOp.wait, true);
      expect(habits.frequent(ItemOp.values.toSet()), [
        ItemOp.note,
        ItemOp.wait,
        ItemOp.schedule,
      ]);
      habits = habits
          .pin(ItemOp.steps, true)
          .pin(ItemOp.effort, true)
          .pin(ItemOp.exclude, true);
      expect(habits.pinned, hasLength(ItemOpHabits.maxFrequent));
      expect(habits.pinned, isNot(contains(ItemOp.exclude)));
      expect(habits.pin(ItemOp.note, false).pinned.first, ItemOp.wait);
    });

    test('使った記録は直近の分だけを残す', () {
      var habits = const ItemOpHabits();
      for (var i = 0; i < ItemOpHabits.maxUsed; i++) {
        habits = habits.use(ItemOp.schedule, '2026-12-22');
      }
      for (var i = 0; i < ItemOpHabits.maxUsed; i++) {
        habits = habits.use(ItemOp.wait, '2026-12-22');
      }
      expect(habits.on('2026-12-23').order, [ItemOp.wait]);
    });

    test('操作の名前は重ならず、どのまとまりにも操作がある', () {
      expect({
        for (final op in ItemOp.values) op.id,
      }, hasLength(ItemOp.values.length));
      expect(
        {for (final op in ItemOp.values) op.group},
        {...ItemOpGroup.values},
      );
    });
  });

  group('ItemOpStore', () {
    test('書いた記録を読み戻し、知らない名前と壊れた記録は読み飛ばす', () async {
      final access = MemoryUIAccess(), store = ItemOpStore(access);
      expect((await store.read())!.used, isEmpty);
      await store.update(
        (h) => h.use(ItemOp.schedule, '2026-12-23').pin(ItemOp.note, true),
      );
      final raw = jsonDecode(access.states[ItemOpStore.fileName]!) as Map;
      expect(raw.keys, {'version', 'used', 'pinned', 'order', 'ordered_on'});
      raw['pinned'] = ['note', '新しい版の操作', 3, 'note'];
      raw['ordered_on'] = 'いつか';
      // 前の版が書いた、続けて選ぶ設定。
      raw['keep_open'] = true;
      access.states[ItemOpStore.fileName] = jsonEncode(raw);
      final read = (await ItemOpStore(access).read())!;
      expect(read.pinned, [ItemOp.note]);
      expect(read.used, [ItemOp.schedule]);
      expect(read.orderedOn, isNull);
      access.states[ItemOpStore.fileName] = '{壊れた';
      expect((await store.read())!.pinned, isEmpty);
    });

    test('読めなかった間の操作で、端末に残した固定を消さない', () async {
      final access = _Unreadable();
      final kept = jsonEncode(
        const ItemOpHabits(pinned: [ItemOp.note]).toJson(),
      );
      access.states[ItemOpStore.fileName] = kept;
      final c = HubController(access, sampleLoader: () async => const {});
      addTearDown(c.dispose);
      await c.loadItemOps();
      await c.rememberItemOp(ItemOp.wait);
      expect(access.states[ItemOpStore.fileName], kept);
      access.failing = false;
      await c.rememberItemOp(ItemOp.schedule);
      expect(c.itemOps.pinned, [ItemOp.note]);
      expect((await c.itemOpStore.read())!.used, [ItemOp.schedule]);
    });

    test('操作journalとして扱わない', () {
      expect(CaptureService.nonJournalStates, contains(ItemOpStore.fileName));
    });
  });

  testWidgets('「ほか」に、操作をまとまりごとに決まった順で並べ、選んだものを端末に残す', (t) async {
    final (c, access) = await _open(t);
    await openItemMore(t, _tag);
    // 先頭に置く操作を選ぶまでは、よく使う操作の欄を出さない。
    expect(_groups(t), [for (final g in ItemOpGroup.values) g.label]);
    final all = _choices(t);
    expect(all.first, 'progress-note-$_tag');
    expect(all.last, 'exclude-$_tag');
    expect(all.indexOf('wait-$_tag'), lessThan(all.indexOf('effort-$_tag')));
    // 期日は4つの操作にあるので、重ねて出さない。
    expect(all, isNot(contains('schedule-$_tag')));

    await tapShown(t, find.byKey(Key('effort-$_tag')));
    await tapShown(t, find.byKey(const Key('effort-choice-quick')));
    await tapShown(t, find.byKey(const Key('effort-submit')));
    expect(jsonDecode(access.states[ItemOpStore.fileName]!)['used'], [
      'effort',
    ]);
    access.current = fixture({
      ..._files(),
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await t.pumpAndSettle();
    final id = c.repository!.effortRequestIdFor(nextKey);
    expect(id, isNotNull);
    // 続けて選べる。反映を待っている操作は出さず、待っていることを上に示す。
    await openItemMore(t, _tag);
    expect(_choices(t), isNot(contains('effort-$_tag')));
    expect(find.byKey(Key('pane-pending-$id')), findsOne);
    expect(t.takeException(), isNull);
  });

  testWidgets('「ほか」の先頭に置く操作を選べる。もとの場所にも残る', (t) async {
    final (c, access) = await _open(t);
    await openItemMore(t, _tag);
    await tapShown(t, find.byKey(const Key('item-ops-choose')));
    expect(find.byKey(const Key('pane-more-choices')), findsNothing);
    // 期日と「やることにする」は「ほか」に並ばないので、選ぶ中にも出さない。
    for (final op in [ItemOp.schedule, ItemOp.take]) {
      expect(find.byKey(Key('pin-op-${op.id}')), findsNothing);
    }
    FilterChip chip(ItemOp op) => t.widget(find.byKey(Key('pin-op-${op.id}')));
    for (final op in [ItemOp.wait, ItemOp.effort, ItemOp.steps, ItemOp.move]) {
      expect(chip(op).onSelected, isNotNull);
      await tapShown(t, find.byKey(Key('pin-op-${op.id}')));
      expect(chip(op).selected, isTrue);
    }
    // 4つ選んだら、外すまでほかは選べない。
    expect(chip(ItemOp.agenda).onSelected, isNull);
    await tapShown(t, find.byKey(const Key('pin-op-move')));
    expect(chip(ItemOp.agenda).onSelected, isNotNull);
    await tapShown(t, find.byKey(const Key('item-ops-chosen')));
    expect(_groups(t).first, 'よく使う');
    expect(_choices(t).take(3), [
      'frequent-wait',
      'frequent-effort',
      'frequent-steps',
    ]);
    // もとのまとまりにも残す（場所で覚えた操作を動かさない）。
    expect(_choices(t), containsAll(['wait-$_tag', 'effort-$_tag']));
    expect(jsonDecode(access.states[ItemOpStore.fileName]!)['pinned'], [
      'wait',
      'effort',
      'steps',
    ]);
    await tapShown(t, find.byKey(const Key('frequent-effort')));
    expect(find.byKey(const Key('effort-choice-quick')), findsOne);
    expect(c.itemOps.used, [ItemOp.effort]);
    expect(t.takeException(), isNull);
  });

  testWidgets('前に先頭へ置いた「期日」は、外すまで、選ぶ中に出す', (t) async {
    final (c, _) = await _open(
      t,
      habits: const ItemOpHabits(pinned: [ItemOp.schedule, ItemOp.note]),
    );
    await openItemMore(t, _tag);
    expect(_choices(t).first, 'frequent-note');
    await tapShown(t, find.byKey(const Key('item-ops-choose')));
    await tapShown(t, find.byKey(const Key('pin-op-schedule')));
    expect(c.itemOps.pinned, [ItemOp.note]);
    expect(find.byKey(const Key('pin-op-schedule')), findsNothing);
  });

  testWidgets('幅360px・文字2倍でもはみ出さず、まとまりの見出しを読み上げに伝える', (t) async {
    final semantics = t.ensureSemantics();
    await _open(
      t,
      size: const Size(360, 740),
      textScale: 2,
      habits: const ItemOpHabits(pinned: [ItemOp.wait, ItemOp.note]),
    );
    await openItemMore(t, _tag);
    expect(t.takeException(), isNull);
    expect(t.getSemantics(find.text('よく使う')), isSemantics(isHeader: true));
    // 上から順に読み上げる。
    final labels = <String>[];
    void visit(SemanticsNode node) {
      labels.add(node.label);
      node
          .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
          .forEach(visit);
    }

    visit(t.getSemantics(find.byKey(const Key('next-sheet'))));
    int at(String text) => labels.indexWhere((l) => l.startsWith(text));
    expect(at('よく使う'), greaterThanOrEqualTo(0));
    expect(at('よく使う'), lessThan(at('進める')));
    expect(at('進める'), lessThan(at('いつ')));
    await tapShown(t, find.byKey(const Key('item-ops-choose')));
    expect(t.takeException(), isNull);
    semantics.dispose();
  });
}
