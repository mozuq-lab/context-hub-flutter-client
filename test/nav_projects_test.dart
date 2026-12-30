import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/tap.dart' show HubTap;

import 'nav_helpers.dart';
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

/// 左の並びに名前を出しているプロジェクトのID（並んでいる順）。
List<String> menuProjectIds(WidgetTester tester, HubController c) {
  final shown = [
    for (final id in c.repository!.projects.keys)
      if (find.byKey(Key('project-$id')).evaluate().isNotEmpty) id,
  ];
  double top(String id) => tester.getTopLeft(find.byKey(Key('project-$id'))).dy;
  return shown..sort((a, b) => top(a).compareTo(top(b)));
}

/// 選んでいる印の付いた、左の並び（狭い画面では下のタブ）の行。
Set<String> selectedMenus(WidgetTester tester) => {
  for (final tap in tester.widgetList<HubTap>(find.byType(HubTap)))
    if (tap.selected ?? false)
      if (tap.key case ValueKey<String>(:final value)
          when value.startsWith('nav-') || value.startsWith('project-'))
        value,
};

void main() {
  testWidgets('左の並びに名前を出すのは進めているプロジェクトの先頭5つまでで、ほかは「プロジェクト」から開く', (
    tester,
  ) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(1280, 1400), access, files);
    final repo = c.repository!;
    expect(repo.projects, hasLength(11));
    expect(repo.projects['merged-one']!.merged, isTrue);
    await openPage(tester, 'recent');
    // 休んでいるもの・統合したものは、名前を並べない。
    expect(menuProjectIds(tester, c), [
      for (final p in repo.actionableProjects.take(5)) p.id,
    ]);
    expect(menuProjectIds(tester, c), isNot(contains('merged-one')));
    expect(menuProjectIds(tester, c), isNot(contains('old-plan')));
    expect(selectedMenus(tester), {'nav-recent'});

    // 名前を並べているプロジェクトを開くと、その行だけが選んでいる印になる。
    final first = menuProjectIds(tester, c).first;
    await tapShown(tester, find.byKey(Key('project-$first')));
    expect(topTitle(tester), 'プロジェクト');
    expect(selectedMenus(tester), {'project-$first'});

    // 一覧には、休んでいるもの・統合したものも並ぶ。
    await openPage(tester, 'projects');
    expect(topTitle(tester), 'プロジェクト');
    // 統合したものは、いちばん下に畳んでおく。
    expect(find.byKey(const Key('all-project-merged-one')), findsNothing);
    await tapShown(tester, find.byKey(const Key('all-projects-merged')));
    for (final id in repo.projects.keys) {
      expect(find.byKey(Key('all-project-$id')), findsOneWidget, reason: id);
    }
    // 統合したプロジェクトを開くと、取り消しの操作がある。左の並びでは「プロジェクト」を選んでいる印にする。
    await tapShown(tester, find.byKey(const Key('all-project-merged-one')));
    expect(find.byKey(const Key('project-unmerge')), findsOneWidget);
    expect(selectedMenus(tester), {'nav-projects'});
    // 統合先の画面からも、統合元を開ける。
    await tapShown(tester, find.byKey(const Key('project-merge-target')));
    await tapShown(
      tester,
      find.byKey(const Key('project-merge-source-merged-one')),
    );
    expect(find.byKey(const Key('project-unmerge')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ピン留めしたものを先頭に並べ、5つを超えたらピン留めの順で先頭5つまでにする', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(1280, 1400), access, files);
    await openPage(tester, 'recent');
    await c.setPinned('p6', true);
    await tester.pumpAndSettle();
    expect(menuProjectIds(tester, c).first, 'p6');
    expect(menuProjectIds(tester, c), hasLength(5));

    // 休んでいるものは、ピン留めしても並べない。
    final pins = ['old-plan', for (var i = 5; i >= 0; i--) 'p$i', 'side-app'];
    for (final id in pins) {
      await c.setPinned(id, true);
    }
    await tester.pumpAndSettle();
    expect(menuProjectIds(tester, c), ['p6', 'p5', 'p4', 'p3', 'p2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('幅の狭い窓では印だけに縮め、プロジェクトの名前は「プロジェクト」から開く', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(960, 900), access, files);
    await openPage(tester, 'recent');
    expect(menuProjectIds(tester, c), isEmpty);
    expect(tester.getSize(find.byKey(const Key('nav-recent'))).width, 48);
    await openPage(tester, 'projects');
    await tapShown(tester, find.byKey(const Key('all-project-p6')));
    expect(topTitle(tester), 'プロジェクト');
    // 名前を並べていないので、「プロジェクト」が選んでいる印になる。
    expect(selectedMenus(tester), {'nav-projects'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('狭い画面では、下のタブの「プロジェクト」から全部の一覧を開ける', (tester) async {
    final access = MemoryUIAccess();
    await access.init();
    final files = manyProjectFiles();
    access.current = VaultSnapshot(files);
    final c = await open(tester, const Size(390, 844), access, files);
    await openPage(tester, 'recent');
    expect(menuProjectIds(tester, c), isEmpty);
    await openPage(tester, 'projects');
    expect(selectedMenus(tester), {'nav-projects'});
    final merged = find.byKey(const Key('all-projects-merged'));
    await showInNext(tester, merged);
    await tapShown(tester, merged);
    await tapShown(tester, find.byKey(const Key('all-project-merged-one')));
    expect(find.byKey(const Key('project-unmerge')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
