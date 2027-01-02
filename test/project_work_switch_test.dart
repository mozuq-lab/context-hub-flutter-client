import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'project_work_fixture.dart';
import 'work_activation_test.dart' show declare, open;
import 'work_fixture.dart';

SeedAccess _example() => SeedAccess({
  ...nextVault(
    const [
      Seed('以前の設営作業', project: 'gallery'),
      Seed('以前の印刷作業', project: 'gallery'),
    ],
    projects: const {
      'gallery': (title: '展示会', moved: '2026-11-28T09:00:00+09:00'),
    },
  ),
  ...workFixture(),
});

void main() {
  final add = find.byKey(const Key('work-record-decision'));
  final old = find.byKey(const Key('part-project-next'));
  final status = find.byKey(const Key('project-status-gallery'));

  testWidgets('一覧の件数は開いた先と同じ。切り替え前だけ従来の件数を使う', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 1200);
    addTearDown(t.view.reset);
    final access = _example(), c = await open(access);
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    c.openPage('projects');
    await t.pumpAndSettle();
    expect(t.widget<Text>(status).data, '次の一手 2件');
    declare(access);
    await c.reload();
    await c.enableWork();
    await t.pumpAndSettle();
    expect(t.widget<Text>(status).data, 'やること 1件・検討中 0件・決めたこと 1件');
    expect(find.byKey(const Key('project-due-gallery')), findsOneWidget);
    expect(access.requests, isEmpty);
  });

  for (final (platform, size) in [
    (TargetPlatform.android, const Size(320, 850)),
    (TargetPlatform.macOS, const Size(1360, 980)),
  ]) {
    testWidgets('リンクで詳細を開いたまま切り替え、利用確認後だけ項目を変更できる', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      if (platform == TargetPlatform.android) {
        t.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final access = _example(), c = await open(access);
      await t.pumpWidget(ContextHubApp(controller: c));
      await t.pumpAndSettle();
      c.openPage('project:gallery');
      await t.pumpAndSettle();
      expect(old, findsOneWidget);
      expect(add, findsNothing);
      Future<void> check(bool editable) async {
        await t.pumpAndSettle();
        expect(old, findsNothing);
        expect(find.text('やること（1）'), findsOneWidget);
        expect(find.text('案内図を印刷する'), findsOneWidget);
        expect(find.text('検討中（0）'), findsOneWidget);
        expect(find.text('決めたこと（1）'), findsOneWidget);
        expect(find.text('季節順に並べる'), findsOneWidget);
        expect(find.text('資料・関連メモ'), findsOneWidget);
        expect(find.text('現在地'), findsOneWidget);
        expect(t.widget<TextButton>(add).enabled, editable);
        expect(t.takeException(), isNull);
      }

      declare(access, 'staging', 1);
      await c.reload();
      await check(false);
      declare(access);
      await c.reload();
      await check(false);
      await c.enableWork();
      await check(true);
      // 別のリンクから移動しても、直前に見たプロジェクトの項目を残さない。
      c.openPage('project:context-hub');
      await t.pumpAndSettle();
      expect(find.text('決めたこと（0）'), findsOneWidget);
      expect(find.text('案内図を印刷する'), findsNothing);
      c.openPage('project:gallery');
      await check(true);
      declare(access, 'paused', 3);
      await c.reload();
      await check(false);
      declare(access, 'legacy', 4);
      await c.reload();
      await t.pumpAndSettle();
      expect(old, findsOneWidget);
      expect(add, findsNothing);
      expect(access.requests, isEmpty);
    }, variant: TargetPlatformVariant.only(platform));
  }

  testWidgets('一式がそろわない場合は古い詳細に戻らない', (t) async {
    final access = _example();
    declare(access);
    access.files.remove('90_system/work/views/a/HOME.md');
    final c = await open(access);
    expect(c.work.view.screen, isNull);
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    c.openPage('project:gallery');
    await t.pumpAndSettle();
    expect(find.text(c.workStatus), findsOneWidget);
    expect(old, findsNothing);
    expect(add, findsNothing);
    expect(access.requests, isEmpty);
  });

  testWidgets('今日から詳細へ進み、資料・目標・節目・懸念を開ける', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1360, 1380);
    addTearDown(t.view.reset);
    final access = SeedAccess(projectWorkFixture());
    declare(access);
    final c = await open(access);
    await c.enableWork();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await tapShown(t, find.byKey(const Key('work-project-gallery')));
    expect(find.byKey(const Key('work-project-gallery')), findsNothing);
    expect(find.text('決めたこと（0）'), findsOneWidget);
    await tapShown(t, find.text('資料・関連メモ'));
    expect(find.byKey(const Key('work-search')), findsOneWidget);
    await tapShown(t, find.widgetWithText(TextButton, '閉じる'));
    await tapShown(t, find.byKey(const Key('project-more')));
    for (final name in ['goal-add', 'milestones-edit', 'concerns-add']) {
      final line = find.byKey(Key('project-$name'));
      expect(t.widget<HubLine>(line).onPressed, isNotNull, reason: name);
    }
    expect(access.requests, isEmpty);
  });

  testWidgets('送った現在地の文を今日とプロジェクト詳細の両方で反映まで残す', (t) async {
    final access = SeedAccess(projectWorkFixture());
    declare(access);
    final c = await open(access);
    await c.enableWork();
    const text = '案内板の印刷を依頼済み';
    await c.requestProjectCurrent('gallery', null, [text]);
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    for (final page in ['home', 'project:gallery']) {
      c.openPage(page);
      await t.pumpAndSettle();
      expect(find.textContaining(text), findsOneWidget, reason: page);
      expect(find.textContaining('反映待ち'), findsWidgets);
    }
    expect(access.sent, hasLength(1));
  });
}
