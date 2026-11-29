import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/views.dart' show menuProjectLimit;

import 'widget_test.dart' show MemoryUIAccess;
import 'next_actions_test.dart' show multiProjectFiles, withProject;

/// 進行中9件・休止1件に、統合済み1件（merged-one → context-hub）を加えたVault。
Map<String, String> manyProjectFiles() {
  var files = multiProjectFiles();
  for (var i = 0; i < 7; i++) {
    files = withProject(files, 'p$i', '計画$i');
  }
  files = withProject(files, 'merged-one', '統合した計画');
  const path = '10_projects/merged-one/project.md';
  final doc = parseMarkdown(files[path]!);
  files[path] = encodePacket({
    ...doc.meta,
    'merged_into': 'context-hub',
  }, doc.body);
  return files;
}

/// 本文の領域の題名。
String topTitle(WidgetTester tester) =>
    (tester.widgetList<AppBar>(find.byType(AppBar)).last.title as Text).data!;

Future<HubController> open(
  WidgetTester tester,
  Size size,
  MemoryUIAccess access,
  Map<String, String> files,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await tester.tap(find.text('サンプルで試す'));
  await tester.pumpAndSettle();
  return c;
}

/// メニューに並んだプロジェクトの行のID。最近のメモの画面で数える（ホームの札と同じキーのため）。
Set<String> menuProjectIds(WidgetTester tester, HubController c) => {
  for (final id in c.repository!.projects.keys)
    if (find.byKey(Key('project-$id')).evaluate().isNotEmpty) id,
};

void main() {
  testWidgets('メニューには統合済みを除いた先頭7件を並べ、残りと統合済みは「すべて表示」の一覧から開ける', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(1280, 1400), access, files);
    final repo = c.repository!;
    expect(repo.projects, hasLength(11));
    expect(repo.projects['merged-one']!.merged, isTrue);
    await tester.tap(find.byKey(const Key('nav-recent')));
    await tester.pumpAndSettle();
    final listed = repo.orderedProjects.where((p) => !p.merged).toList();
    expect(menuProjectIds(tester, c), {
      for (final p in listed.take(menuProjectLimit)) p.id,
    });
    expect(menuProjectIds(tester, c), isNot(contains('merged-one')));
    expect(find.text('すべて表示（ほか3件）'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-projects')));
    await tester.pumpAndSettle();
    expect(topTitle(tester), 'プロジェクト一覧');
    for (final id in repo.projects.keys) {
      expect(find.byKey(Key('all-project-$id')), findsOneWidget);
    }
    expect(find.text('統合済み（1件）'), findsOneWidget);
    expect(find.text('休止・完了（1件）'), findsOneWidget);
    // 統合済みのプロジェクトを開くと、取り消しの操作がある。メニューでは「すべて表示」を選んでいる印にする。
    await tester.ensureVisible(find.byKey(const Key('all-project-merged-one')));
    await tester.tap(find.byKey(const Key('all-project-merged-one')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-unmerge')), findsOneWidget);
    expect(
      tester.widget<ListTile>(find.byKey(const Key('nav-projects'))).selected,
      isTrue,
    );
    // 統合先の画面からも統合元を開ける。
    await tester.tap(find.byKey(const Key('project-merge-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-merge-source-merged-one')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-unmerge')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('メニューの欄は見出しで畳め、開いている画面の行だけを残し、次の起動でも畳んだまま', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final first = await open(tester, const Size(1280, 1400), access, files);
    var c = first;
    await tester.tap(find.byKey(const Key('nav-recent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-toggle-projects')));
    await tester.pumpAndSettle();
    expect(menuProjectIds(tester, c), isEmpty);
    expect(find.byKey(const Key('nav-projects')), findsNothing);
    expect(find.byKey(const Key('new-project')), findsOneWidget);
    await tester.tap(find.byKey(const Key('nav-toggle-browse')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nav-ideas')), findsNothing);
    expect(find.byKey(const Key('nav-digest')), findsNothing);
    final saved = jsonDecode(access.states['settings.json']!) as Map;
    expect(saved['navCollapsed'], ['browse', 'projects']);

    // 畳んでいても、ホームから開いたプロジェクトの行は残す。
    await tester.tap(find.byKey(const Key('nav-home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-side-app')).last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-side-app')), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const Key('project-side-app')))
          .selected,
      isTrue,
    );

    // 設定を読み直した次の起動でも畳んだまま。開き直せる。
    // 最初のコントローラーは後片付けで閉じる。
    await tester.pumpWidget(const SizedBox());
    c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    if (find.text('サンプルで試す').evaluate().isNotEmpty) {
      await tester.tap(find.text('サンプルで試す'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('nav-recent')));
    await tester.pumpAndSettle();
    expect(c.navCollapsed, {'projects', 'browse'});
    expect(menuProjectIds(tester, c), isEmpty);
    await tester.tap(find.byKey(const Key('nav-toggle-projects')));
    await tester.pumpAndSettle();
    expect(menuProjectIds(tester, c), hasLength(menuProjectLimit));
    expect(tester.takeException(), isNull);
  });

  testWidgets('狭い画面の「その他」のメニューでも7件までで、「すべて表示」から一覧を開ける', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(390, 844), access, files);
    await tester.tap(find.byKey(const Key('nav-recent')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-more')));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(menuProjectIds(tester, c), hasLength(menuProjectLimit));
    await tester.scrollUntilVisible(
      find.byKey(const Key('nav-projects')),
      100,
      scrollable: find
          .descendant(
            of: find.byType(Drawer),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('nav-projects')));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(topTitle(tester), 'プロジェクト一覧');
    expect(find.byKey(const Key('all-project-p6')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('統合済みだけが外れたときは件数を添えて示し、8件以上のピン留めは先頭7件だけを並べる', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    var files = withProject(multiProjectFiles(), 'merged-one', '統合した計画');
    const path = '10_projects/merged-one/project.md';
    final doc = parseMarkdown(files[path]!);
    files = {
      ...files,
      path: encodePacket({...doc.meta, 'merged_into': 'context-hub'}, doc.body),
    };
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(1280, 1400), access, files);
    await tester.tap(find.byKey(const Key('nav-recent')));
    await tester.pumpAndSettle();
    expect(menuProjectIds(tester, c), {'context-hub', 'side-app', 'old-plan'});
    expect(find.text('すべて表示（統合済み1件）'), findsOneWidget);

    // ピン留めが7件を超えても、メニューはピン留めの順で先頭7件まで。
    final many = manyProjectFiles();
    access.current = VaultSnapshot(many);
    await c.reload();
    await tester.pumpAndSettle();
    final pins = ['old-plan', for (var i = 6; i >= 0; i--) 'p$i', 'side-app'];
    for (final id in pins) {
      await c.setPinned(id, true);
    }
    await tester.pumpAndSettle();
    expect(menuProjectIds(tester, c), pins.take(menuProjectLimit).toSet());
    expect(find.text('すべて表示（ほか3件）'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
