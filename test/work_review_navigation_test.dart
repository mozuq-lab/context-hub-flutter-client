import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart' show HubLine;
import 'package:context_hub_client/ui/work_board.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, text, tagOf;
import 'confirm_vault.dart';
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'record_vault.dart' show Memo, withMemoList;
import 'work_activation_test.dart' show declare, open;
import 'work_fixture.dart';

// 本体は切り替え後も従来の操作名を対応表に載せる。操作名の有無だけで隠れていないことを確かめる。
SeedAccess _sample() {
  final old = confirmVault(), work = workFixture();
  final features = jsonDecode(old[intakeFeaturesPath]!) as Map;
  final current = jsonDecode(work[intakeFeaturesPath]!) as Map;
  return SeedAccess({
    ...old,
    ...work,
    intakeFeaturesPath: jsonEncode({
      ...features,
      'operations': {
        ...features['operations'] as List,
        ...current['operations'] as List,
      }.toList(),
      'work': current['work'],
    }),
  });
}

void main() {
  testWidgets('確認の旧項目を開いたまま切り替えても、同期中や停止中に旧操作へ戻らない', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1350, 2200);
    addTearDown(t.view.reset);
    final a = _sample();
    final c = await open(a);
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    c.openPage('review');
    await t.pumpAndSettle();
    final cards = confirmCardsOf(
      c.repository!,
      reflection: c.reflection,
      now: hubNow(),
    );
    final other = cards.where((card) => card is! ItemCard).length;
    expect(cards.whereType<ItemCard>(), hasLength(3));
    expect(c.confirmCount, cards.length);
    expect(find.byType(WorkBoard), findsNothing);
    for (final name in ['done', 'candidate', 'open', 'check']) {
      expect(at('confirm-group-$name'), findsOneWidget);
    }
    await tapShown(t, at('confirm-group-open'));
    expect(at('confirm-group-title'), findsOneWidget);
    await openEntry(t, tagOf(ConfirmSeed.choosing));
    expect(at('pane-close'), findsOneWidget);
    Future<void> check({bool active = false}) async {
      await t.pumpAndSettle();
      expect(at('pane-close'), findsNothing);
      expect(c.confirmCount, other);
      expect(text(t, 'confirm-count'), '残り$other件');
      expect(at('confirm-group-title'), findsNothing);
      for (final name in ['done', 'candidate', 'open', 'check']) {
        expect(at('confirm-group-$name'), findsNothing);
      }
      expect(at('confirm-dropped'), findsNothing);
      expect(at('confirm-group-policy'), findsOneWidget);
      expect(at('confirm-group-proposal'), findsOneWidget);
      expect(at('confirm-kind'), findsOneWidget);
      expect(find.byType(WorkBoard), active ? findsOneWidget : findsNothing);
      expect(a.requests, isEmpty);
    }

    declare(a, 'staging', 1);
    await c.reload();
    await check();
    declare(a);
    await c.reload();
    await check();
    await c.enableWork();
    await check(active: true);
    declare(a, 'paused', 3);
    await c.reload();
    await check();
    declare(a, 'legacy', 4);
    await c.reload();
    await t.pumpAndSettle();
    expect(at('confirm-group-open'), findsOneWidget);
    expect(c.confirmCount, cards.length);
  });

  testWidgets('止まっているプロジェクトは以前の項目を数えず、現在の詳細へ案内する', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 1850);
    addTearDown(t.view.reset);
    final a = _sample();
    declare(a);
    final c = await open(a);
    await c.enableWork();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    c.openPage('review');
    await t.pumpAndSettle();
    await tapShown(t, at('confirm-group-stall'));
    expect(at('stall-next-garden'), findsNothing);
    expect(find.textContaining('次の一手 1件'), findsNothing);
    expect(find.textContaining('次の一手からも外れます'), findsNothing);
    await tapShown(t, at('stall-open-garden'));
    expect(topTitle(t), 'プロジェクト');
    expect(a.requests, isEmpty);
  });

  for (final enabled in [false, true]) {
    testWidgets(
      '確認からアイデアを始めても、本人の一覧の利用開始後だけやることを足せる（利用開始${enabled ? '後' : '前'}）',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(1280, 1850);
        addTearDown(t.view.reset);
        final since = addScheduleDays(hubToday(), -45), id = ulidId('IDEA', 87);
        const idea = '展示会で模型を動かす';
        final files = withMemoList(_sample().files, [
          Memo(87, idea, at: '${since}T01:00:00Z', idea: idea),
        ]);
        files['90_system/someday.json'] = jsonEncode({
          'schema_version': 1,
          'generated_at': hubNow().toUtc().toIso8601String(),
          'review_days': 30,
          'entries': [
            {
              'kind': 'idea',
              'since': since,
              'reviewed': since,
              'idea_id': id,
              'summary': idea,
              'path': '20_ideas/$id.md',
            },
          ],
        });
        final a = SeedAccess(files);
        declare(a);
        final c = await open(a);
        if (enabled) await c.enableWork();
        c.confirmComplete = false;
        await t.pumpWidget(ContextHubApp(controller: c));
        await t.pumpAndSettle();
        c.openPage('review');
        await t.pumpAndSettle();
        await tapShown(t, at('confirm-group-someday'));
        await settleRows(t);
        final tag = digest('idea:$id').substring(0, 12);
        await tapShown(t, at('someday-start-$tag'));
        expect(a.sent.single.meta['operation'], 'someday-review');
        expect(at('action-dialog'), findsNothing);
        expect(at('work-item-text'), enabled ? findsOneWidget : findsNothing);
        if (enabled) {
          await t.enterText(at('work-item-text'), '模型の動作を試す');
          await tapShown(t, at('work-save-item'));
          expect(a.sent.map((r) => r.meta['operation']), [
            'someday-review',
            'work-change',
          ]);
          expect(jsonDecode(a.sent.last.body)['action'], 'create');
        }
      },
    );
  }

  for (final wide in [false, true]) {
    testWidgets('いつかやるを直接開いて切り替えても、旧項目と操作は残らない（${wide ? '右の欄' : '下から出る面'}）', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = wide
          ? const Size(1280, 1500)
          : const Size(390, 844);
      addTearDown(t.view.reset);
      final a = _sample(), since = addScheduleDays(hubToday(), -45);
      const path = '90_system/someday.json',
          items = '90_system/now-items/$confirmProject.json';
      final list = jsonDecode(a.files[items]!);
      final item = list['items'][0];
      item['someday'] = {
        'id': ulidId('SMD', 1),
        'since': since,
        'reviewed': since,
      };
      a.files[items] = jsonEncode(list);
      final someday = jsonDecode(a.files[path]!);
      someday['entries'] = [
        {
          'kind': 'item',
          'scope': confirmProject,
          'title': '案内の冊子',
          'item_key': item['key'],
          'section': item['section'],
          'label': item['label'],
          'text': item['text'],
          'since': since,
          'reviewed': since,
        },
        if (wide) ...someday['entries'] as List,
      ];
      a.files[path] = jsonEncode(someday);
      final c = await open(a);
      await t.pumpWidget(ContextHubApp(controller: c));
      await t.pumpAndSettle();
      c.openPage('someday');
      await t.pumpAndSettle();
      final tag = digest('item:$confirmProject:${item['key']}')
          .substring(0, 12);
      expect(at('someday-items'), findsOneWidget);
      await openRow(t, at('someday-$tag'));
      expect(at('pane-someday-start'), findsOneWidget);
      declare(a);
      await c.reload();
      await t.pumpAndSettle();
      void check() {
        expect(at('someday-items'), findsNothing);
        expect(at('pane-someday-start'), findsNothing);
        expect(at('next-sheet'), findsNothing);
        if (wide) {
          expect(text(t, 'someday-count'), '2件');
          expect(t.widget<HubLine>(at('someday-stale')).note, '1件');
          expect(at('someday-projects'), findsOneWidget);
        } else {
          expect(at('someday-empty'), findsOneWidget);
          expect(text(t, 'someday-empty'), isNot(contains('「いつかやる」へ移す')));
          expect(at('someday-stale'), findsNothing);
        }
      }

      check();
      await c.enableWork();
      await t.pumpAndSettle();
      check();
      c.openPage('next');
      await t.pumpAndSettle();
      if (wide) {
        await showInNext(t, at('next-someday'));
        await tapShown(t, at('next-someday'));
        check();
      } else {
        expect(at('next-someday'), findsNothing);
      }
      expect(a.requests, isEmpty);
    });
  }

  testWidgets('狭い確認の一覧からも新しい提案へ進め、先に答えるカードへ戻れる', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 820);
    addTearDown(t.view.reset);
    final a = _sample();
    declare(a);
    final c = await open(a);
    await c.enableWork();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    c.openPage('review');
    await t.pumpAndSettle();
    expect(at('confirm-kind'), findsOneWidget);
    await tapShown(t, at('confirm-list-open'));
    expect(find.byType(WorkBoard), findsOneWidget);
    expect(find.text('雨の日はどこで開く？'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(at('confirm-kind'), findsOneWidget);
    await tapShown(t, at('confirm-list-open'));
    await tapShown(t, at('confirm-back-to-card'));
    expect(at('confirm-kind'), findsOneWidget);
    expect(a.requests, isEmpty);
  });
}
