import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/item_ops.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/item_op_store.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/item_action_panel.dart';

import 'fixtures.dart';
import 'blocks_day_close_withdraw_test.dart' show nextKey;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// 状態ファイルの読み込みに時間のかかる端末。
class _Slow extends MemoryUIAccess {
  @override
  Future<String?> readState(String name) async {
    if (name == ItemOpStore.fileName) {
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    return super.readState(name);
  }
}

class _Unreadable extends MemoryUIAccess {
  bool failing = true;
  @override
  Future<String?> readState(String name) async {
    if (failing && name == ItemOpStore.fileName) throw StateError('読めない');
    return super.readState(name);
  }
}

final _tag = nextKey.substring(0, 12);

/// 架空の記録でプロジェクトの画面を開く。
Future<(HubController, MemoryUIAccess)> _open(
  WidgetTester tester, {
  Size size = const Size(1280, 1000),
  double textScale = 1,
  ItemOpHabits? habits,
  MemoryUIAccess? device,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  final access = device ?? MemoryUIAccess();
  await access.init();
  final files = fixtureFiles();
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
  return (c, access);
}

/// 手間の目安を選んで依頼し、依頼が同期されたことにして読み直す。
Future<void> _effort(
  WidgetTester tester,
  HubController c,
  MemoryUIAccess access,
  String effort,
) async {
  await _tap(tester, Key('effort-choice-$effort'));
  await _tap(tester, const Key('effort-submit'));
  access.current = fixture({
    ...fixtureFiles(),
    for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
  });
  await c.reload();
  await tester.pumpAndSettle();
}

Future<void> _more(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(Key('item-more-$_tag')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('item-more-$_tag')));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

/// 一覧に並ぶ操作の鍵（画面の上から順）。
List<String> _rows(WidgetTester tester) {
  final tiles = [
    for (final e in find.byType(ListTile).evaluate())
      if (e.widget.key case ValueKey<String>(:final value)
          when value.endsWith(_tag) || value.startsWith('frequent-'))
        (value, tester.getTopLeft(find.byWidget(e.widget)).dy),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final t in tiles) t.$1];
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
        (h) => h
            .use(ItemOp.schedule, '2026-12-23')
            .pin(ItemOp.note, true)
            .keepingOpen(true),
      );
      final raw = jsonDecode(access.states[ItemOpStore.fileName]!) as Map;
      expect(raw.keys, {
        'version',
        'used',
        'pinned',
        'order',
        'ordered_on',
        'keep_open',
      });
      raw['pinned'] = ['note', '新しい版の操作', 3, 'note'];
      raw['ordered_on'] = 'いつか';
      access.states[ItemOpStore.fileName] = jsonEncode(raw);
      final read = (await ItemOpStore(access).read())!;
      expect(read.pinned, [ItemOp.note]);
      expect(read.used, [ItemOp.schedule]);
      expect(read.orderedOn, isNull);
      expect(read.keepOpen, isTrue);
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

  testWidgets('「…」で、操作をまとまりごとに決まった順で並べ、選ぶと閉じてから行う', (tester) async {
    final (c, access) = await _open(tester);
    await _more(tester);
    expect(find.byKey(const Key('item-actions-popover')), findsNothing);
    // 使った記録がないうちは、よく使う操作の欄を出さない。
    expect(find.byKey(const Key('item-ops-frequent')), findsNothing);
    final tops = [
      for (final g in ItemOpGroup.values)
        if (find.byKey(Key('item-ops-${g.name}')).evaluate().isNotEmpty)
          tester.getTopLeft(find.byKey(Key('item-ops-${g.name}'))).dy,
    ];
    expect(tops.length, greaterThanOrEqualTo(4));
    expect(tops, [...tops]..sort());
    final rows = _rows(tester);
    expect(rows.first, 'progress-start-$_tag');
    expect(rows.last, 'exclude-$_tag');
    expect(
      rows.indexOf('schedule-$_tag'),
      lessThan(rows.indexOf('wait-$_tag')),
    );
    expect(rows.indexOf('wait-$_tag'), lessThan(rows.indexOf('effort-$_tag')));

    await _tap(tester, Key('effort-$_tag'));
    expect(find.byKey(const Key('item-actions-close')), findsNothing);
    await _effort(tester, c, access, 'quick');
    expect(c.repository!.effortRequestIdFor(nextKey), isNotNull);
    expect(jsonDecode(access.states[ItemOpStore.fileName]!)['used'], [
      'effort',
    ]);
    // 反映を待っている操作は出さず、待っていることを示す。
    await _more(tester);
    expect(find.byKey(Key('effort-$_tag')), findsNothing);
    expect(find.text('反映待ち: 手間の目安'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('先頭に置く操作を選び、閉じずに続けて選べる', (tester) async {
    final (c, access) = await _open(tester);
    await _more(tester);
    await _tap(tester, const Key('item-actions-choose'));
    await _tap(tester, const Key('pin-op-wait'));
    await _tap(tester, const Key('pin-op-effort'));
    await _tap(tester, const Key('item-ops-chosen'));
    expect(_rows(tester).take(2), ['frequent-wait', 'frequent-effort']);
    // もとのまとまりにも残す（場所で覚えた操作を動かさない）。
    expect(find.byKey(Key('effort-$_tag')), findsOneWidget);
    await _tap(tester, const Key('item-actions-keep-open'));

    await _tap(tester, const Key('frequent-effort'));
    await _effort(tester, c, access, 'hour');
    expect(c.repository!.effortRequestIdFor(nextKey), isNotNull);
    // 一覧は開いたままで、結果と反映待ちを一覧の中に示す。
    expect(find.byKey(const Key('item-actions-close')), findsOneWidget);
    expect(find.byKey(const Key('item-actions-result')), findsOneWidget);
    expect(find.text('反映待ち: 手間の目安'), findsOneWidget);
    expect(_rows(tester).first, 'frequent-wait');
    // 片付ける・移すは、続けて選ぶときも閉じてから行う。
    await _tap(tester, Key('exclude-$_tag'));
    expect(find.byKey(const Key('item-actions-close')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('幅360px・文字2倍でもはみ出さず、見出しを読み上げに伝える', (tester) async {
    final semantics = tester.ensureSemantics();
    await _open(
      tester,
      size: const Size(360, 740),
      textScale: 2,
      habits: const ItemOpHabits(pinned: [ItemOp.schedule, ItemOp.note]),
    );
    await tester.scrollUntilVisible(
      find.byKey(Key('item-more-$_tag')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await _more(tester);
    expect(tester.takeException(), isNull);
    expect(
      tester.getSemantics(find.text('よく使う操作')),
      isSemantics(isHeader: true),
    );
    // 上から順に読み上げる。
    final labels = <String>[];
    void visit(SemanticsNode node) {
      labels.add(node.label);
      node
          .debugListChildrenInOrder(DebugSemanticsDumpOrder.traversalOrder)
          .forEach(visit);
    }

    visit(tester.getSemantics(find.byType(ItemActionPanel)));
    int at(String text) => labels.indexWhere((l) => l.startsWith(text));
    expect(at('よく使う操作'), greaterThanOrEqualTo(0));
    expect(at('よく使う操作'), lessThan(at('進める')));
    expect(at('進める'), lessThan(at('いつ')));
    await _tap(tester, const Key('item-actions-choose'));
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('Macではボタンの横に出し、文字で絞り込んで矢印とReturnで選ぶ', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await _open(tester);
      final button = tester.getRect(find.byKey(Key('item-more-$_tag')));
      await _more(tester);
      final panel = tester.getRect(
        find.byKey(const Key('item-actions-popover')),
      );
      expect(panel.width, lessThanOrEqualTo(380));
      expect(panel.right, lessThanOrEqualTo(1280));
      expect(panel.bottom, lessThanOrEqualTo(1000));
      expect(panel.left, lessThan(button.right));

      // カタカナ・ひらがなの違いを吸収し、まとまりの名前でも当たる。
      await tester.enterText(
        find.byKey(const Key('item-actions-filter')),
        'メモ',
      );
      await tester.pumpAndSettle();
      expect(_rows(tester), ['note-$_tag']);
      await tester.enterText(
        find.byKey(const Key('item-actions-filter')),
        'だれと',
      );
      await tester.pumpAndSettle();
      final rows = _rows(tester);
      expect(rows, contains('wait-$_tag'));
      expect(rows, isNot(contains('effort-$_tag')));
      ListTile tile(String key) => tester.widget(find.byKey(Key(key)));
      expect(tile(rows.first).selected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(tile(rows.last).selected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(tile(rows.first).selected, isTrue);

      await tester.enterText(
        find.byKey(const Key('item-actions-filter')),
        '手間',
      );
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('effort-choice-quick')), findsOneWidget);
      expect(find.byKey(const Key('item-actions-popover')), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('下のナビゲーションバーに最後の行を隠さず、続けて2回押しても1つだけ開く', (tester) async {
    tester.view.padding = const FakeViewPadding(bottom: 48);
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    await _open(tester, size: const Size(400, 800), device: _Slow());
    final more = find.byKey(Key('item-more-$_tag'));
    await tester.scrollUntilVisible(
      more,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pump(const Duration(milliseconds: 30));
    await tester.tap(more);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.byType(ItemActionPanel), findsOneWidget);
    final last = find.byKey(const Key('item-actions-choose'));
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    expect(tester.getRect(last).bottom, lessThanOrEqualTo(800 - 48));
    await tester.tap(find.byKey(const Key('item-actions-close')));
    await tester.pumpAndSettle();
    // 閉じた後は、また開ける。
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(find.byType(ItemActionPanel), findsOneWidget);
  });

  testWidgets('矢印で選んでいる間に一覧が変わっても、選んだ操作は別の操作に移らない', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final (c, access) = await _open(tester);
      await _more(tester);
      ListTile tile(String key) => tester.widget(find.byKey(Key(key)));
      final rows = _rows(tester), last = rows.last;
      expect(rows, contains('effort-$_tag'));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(tile(last).selected, isTrue);
      // 手間の目安が反映待ちになって、上の行が一覧から消える。
      final key = c.repository!.projects[projectId]!.nowItems
          .firstWhere((i) => i.key == nextKey)
          .key;
      await c.requestItemEffort(projectId, key, 'quick');
      access.current = fixture({
        ...fixtureFiles(),
        for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
      });
      await c.reload();
      await tester.pumpAndSettle();
      expect(_rows(tester), isNot(contains('effort-$_tag')));
      expect(tile(last).selected, isTrue);
      expect(
        tester
            .widgetList<ListTile>(find.byType(ListTile))
            .where(
              (t) =>
                  t.selected &&
                  t.key != Key(last) &&
                  t.key.toString().contains(_tag),
            ),
        isEmpty,
      );
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
