import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/markdown_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'project_work_fixture.dart';
import 'work_activation_test.dart' show declare, open;

Finder _key(String name) => find.byKey(Key(name));

Future<(HubController, SeedAccess)> _start(
  WidgetTester t, {
  required bool active,
  bool completed = false,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1280, 1600);
  addTearDown(t.view.reset);
  final a = SeedAccess(projectWorkFixture(completed: completed));
  if (active) declare(a);
  final c = await open(a);
  if (active) await c.enableWork();
  expect(c.workActive, active);
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  return (c, a);
}

void main() {
  testWidgets('切替前の同じ解決報告を「決まった問い」と「片付けたこと」の両方で開ける例を使う', (t) async {
    final (c, _) = await _start(t, active: false);
    c.openPage('project:gallery');
    await t.pumpAndSettle();
    await tapShown(t, _key('decisions-plain'));
    await tapShown(t, _key('resolved-items'));
    expect(_key('decision-include-$oldResolution'), findsOneWidget);
    expect(find.text(oldQuestion, findRichText: true), findsNWidgets(2));
  });

  for (final active in [false, true]) {
    testWidgets('最近のメモの読み取りと「この件」から、切替${active ? '後は旧項目に移らない' : '前は旧項目に移れる'}', (
      t,
    ) async {
      final (c, a) = await _start(t, active: active);
      c.openPage('project:gallery');
      await t.pumpAndSettle();
      final repo = c.repository!, input = seedInput(0);
      final memo = repo.inputRecord(input)!;
      expect(repo.itemOfNote(input)!.item.text, '案内板を設置する');
      final picked = repo.itemsFromInput(input).single.item;
      await tapShown(t, _key('memo-line-${memo.id}'));
      void checkMemo() {
        expect(
          t.widget<SafeMarkdown>(_key('record-body')).text,
          contains(oldQuestion),
        );
        final shown = active ? findsNothing : findsOneWidget;
        expect(_key('record-item-${picked.key.substring(0, 12)}'), shown);
        expect(_key('record-about-item-open'), shown);
        if (active) {
          expect(find.text('記録したときの項目「入口に看板を置く」'), findsOneWidget);
          expect(find.text('今の項目の一覧では見つかりませんでした。'), findsNothing);
        }
      }

      checkMemo();
      await tapShown(t, _key('record-widen'));
      expect(find.text('記録の詳細'), findsOneWidget);
      checkMemo();
      expect(a.requests, isEmpty);
    });
    testWidgets('プロジェクトを休みにするとき、切替${active ? "後は従来の項目を移さない" : "前は従来の項目を移せる"}', (
      t,
    ) async {
      final (c, a) = await _start(t, active: active);
      c.openPage('project:gallery');
      await t.pumpAndSettle();
      await openProjectMore(t);
      await tapShown(t, _key('project-status'));
      await tapShown(t, _key('project-status-paused'));
      final shown = active ? findsNothing : findsOneWidget;
      expect(find.text('残っている次の一手・まだ決めていないこと（2件）'), shown);
      final openItems = c.repository!.projects['gallery']!.nowItems.where(
        (item) => !item.resolved,
      );
      expect(openItems, hasLength(2));
      for (final item in openItems) {
        expect(
          _key('project-status-choice-${item.key.substring(0, 12)}'),
          shown,
        );
      }
      expect(
        t.widget<FilledButton>(_key('project-status-submit')).enabled,
        isTrue,
      );
      expect(a.requests, isEmpty);
    });
  }

  for (final detail in [true, false]) {
    for (final completed in [false, true]) {
      final from = detail ? 'プロジェクト一覧' : '今日の本人の一覧';
      final count = completed ? 1 : 0;
      testWidgets('$fromから開いた展示会の決定は$count件。旧形式の解決報告は履歴だけに1件', (t) async {
        final (c, a) = await _start(t, active: true, completed: completed);
        expect(
          c.repository!.decisionsFor('gallery')!.plain.single.question,
          oldQuestion,
        );
        expect(
          c.repository!.projects['gallery']!.resolvedItems.single.text,
          oldQuestion,
        );
        if (detail) {
          await tapShown(t, find.widgetWithText(TextButton, 'プロジェクト'));
          await tapShown(t, _key('all-project-gallery'));
        } else {
          await tapShown(t, find.widgetWithText(ChoiceChip, '展示会'));
        }
        expect(find.text('決めたこと（$count）'), findsOneWidget);
        expect(find.text('やること（${completed ? 0 : 1}）'), findsOneWidget);
        expect(find.text('検討中（0）'), findsOneWidget);
        expect(find.text('季節順に並べる'), completed ? findsOneWidget : findsNothing);
        expect(
          t.widget<TextButton>(_key('work-record-decision')).enabled,
          isTrue,
        );
        if (completed) {
          await tapShown(t, find.text('季節順に並べる'));
          expect(
            t.widget<OutlinedButton>(_key('work-reconsider')).enabled,
            isTrue,
          );
          expect(t.widget<TextButton>(_key('work-withdraw')).enabled, isTrue);
          await tapShown(t, _key('work-decision-close'));
        }
        expect(_key('decisions-plain'), findsNothing);
        expect(_key('resolved-items'), findsNothing);
        expect(find.text('決まった問い'), findsNothing);
        expect(find.text('片付けたこと'), findsNothing);
        expect(find.text('決めたことに入れる'), findsNothing);
        expect(find.text('元に戻す'), findsNothing);
        expect(find.text(oldQuestion, findRichText: true), findsNothing);
        await tapShown(t, _key('work-history'));
        expect(find.text('旧版で解決を報告'), findsOneWidget);
        // メモ本文にも同じ問いが含まれる。解決報告の行だけを数える。
        expect(
          find.descendant(
            of: _key('work-history-$oldResolution'),
            matching: find.textContaining(oldQuestion),
          ),
          findsOneWidget,
        );
        expect(find.text('作業を完了'), completed ? findsOneWidget : findsNothing);
        if (completed) {
          await tapShown(t, find.text('作業を完了'));
          expect(
            t
                .widget<OutlinedButton>(
                  find.widgetWithText(OutlinedButton, 'やることに戻す'),
                )
                .enabled,
            isTrue,
          );
          await tapShown(t, find.widgetWithText(TextButton, '閉じる'));
        }
        await tapShown(t, find.widgetWithText(ChoiceChip, '決定・変更'));
        expect(_key('work-history-$oldResolution'), findsNothing);
        await tapShown(t, find.widgetWithText(ChoiceChip, 'すべて'));
        await tapShown(t, _key('work-history-$oldResolution'));
        expect(find.text('元の項目　$oldQuestion'), findsOneWidget);
        expect(
          t.widget<OutlinedButton>(_key('work-confirm-report')).enabled,
          isTrue,
        );
        expect(find.text('決めたことに入れる'), findsNothing);
        expect(find.text('元に戻す'), findsNothing);
        expect(a.requests, isEmpty);
        expect(t.takeException(), isNull);
      });
    }
  }
}
