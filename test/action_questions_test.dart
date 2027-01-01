import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';

import 'actions_test.dart' show withRequest;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

/// 対応表から、未解決への直接追加の対応を外す（対応前の本体）。
Map<String, String> withoutQuestions(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map
    ..remove('action_sections');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

void main() {
  test('対応した本体（action_sectionsにopen）だけが、「まだ決めていないこと」へ直接足せると示す', () {
    final files = fixtureFiles();
    expect(
      HubRepository(fixture(files)).intakeFeatures.actionQuestions,
      isTrue,
    );
    expect(
      HubRepository(fixture(withoutQuestions(files)))
          .intakeFeatures
          .actionQuestions,
      isFalse,
    );
  });

  test('決めたい問いの依頼を本体が受理し、「まだ決めていないこと」の先頭に自分の言葉のまま載る。次の一手には数えない', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final files = fixtureFiles(), service = CaptureService(access, location);
    final before = HubRepository(fixture(files)).projects[projectId]!;
    // プロジェクト未定に未解決の欄はないので、依頼を保存しない。
    await expectLater(
      service.saveAction(
        '11111111-2222-4333-8444-777777777777',
        unassignedScope,
        '会場をどこにするか',
        question: true,
      ),
      throwsFormatException,
    );
    final saved = await service.saveAction(
      '11111111-2222-4333-8444-777777777777',
      projectId,
      '会場をどこにするか',
      due: '2099-12-31',
      question: true,
    );
    final meta = parseMarkdown(
      (await access.readRequest(location, saved.requestId))!,
    ).meta;
    expect((meta['kind'], meta['project']), ('action', projectId));
    expect(meta['meta'], {'action_section': 'open'});

    final pending = await withRequest(access, files, saved.requestId);
    expect(pending.warnings, isEmpty);
    final waiting = pending.projects[projectId]!;
    expect(waiting.pendingActions, isEmpty);
    expect(
      waiting.activeEntries('next').length,
      before.activeEntries('next').length,
    );
    expect(
      (
        waiting.pendingQuestions.single.display,
        waiting.pendingQuestions.single.due,
      ),
      ('本人が追加した問い: 会場をどこにするか', '2099-12-31'),
    );
    expect(
      pending.intake.firstWhere((i) => i.id == saved.requestId).title,
      startsWith('まだ決めていないことに足す: 会場をどこにするか'),
    );

    final synced = HubRepository(
      fixture(
        await protocol(access, saved.requestId, 'assets/sample.json', 'one'),
      ),
    );
    expect(synced.warnings, isEmpty);
    final p = synced.projects[projectId]!;
    expect(p.pendingQuestions, isEmpty);
    expect(p.activeEntries('next').length, before.activeEntries('next').length);
    final item = p.nowItems.singleWhere((i) => i.action);
    expect(
      (item.section, item.label, item.due),
      ('open', questionLabel, '2099-12-31'),
    );
    expect(p.sections['open']!.first.itemKey, item.key);
    expect(synced.questionInputs[saved.requestId], item.inputId);
    // 文脈かごでは、本体の`ctx bundle`と同じく、行動でなく問いとして示す。
    final record = synced.records.values.singleWhere((r) => r.isQuestion);
    expect(
      synced.bundleContext([record.id]).text,
      contains('種類: 本人が追加した問い / 状態: 本人が追加した問い（整理しません）'),
    );
    expect(
      synced.intake.firstWhere((i) => i.id == saved.requestId).detail,
      'Mac miniが、「まだ決めていないこと」に足しました。',
    );
  });

  test('形の合わない区分・プロジェクトのない問いの依頼は、依頼として読まない', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final service = CaptureService(access, location);
    final saved = await service.saveAction(
      '11111111-2222-4333-8444-777777777777',
      projectId,
      '会場をどこにするか',
      question: true,
    );
    final raw = (await access.readRequest(location, saved.requestId))!;
    for (final broken in [
      raw.replaceFirst('"action_section":"open"', '"action_section":"next"'),
      raw.replaceFirst('"project":"$projectId",', ''),
    ]) {
      expect(broken, isNot(raw));
      final repo = HubRepository(
        fixture({...fixtureFiles(), 'Input/${saved.requestId}.md': broken}),
      );
      expect(repo.projects[projectId]!.pendingQuestions, isEmpty);
      expect(repo.projects[projectId]!.pendingActions, isEmpty);
    }
  });

  testWidgets('「次の一手を足す」で「まだ決めていないこと」に切り替えて足し、載ったら「選択肢を並べる」を案内する', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    var files = fixtureFiles();
    access.current = fixture(files);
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
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();

    // 既定は次の一手。切り替えると、手間の目安・繰り返しは出さない。
    await tester.ensureVisible(find.byKey(const Key('project-add-action')));
    await tester.tap(find.byKey(const Key('project-add-action')));
    await tester.pumpAndSettle();
    expect(find.text('次の一手を足す'), findsWidgets);
    await openWriteMore(tester);
    expect(find.byKey(const Key('action-effort-quick')), findsOneWidget);
    await tapShown(tester, find.byKey(const Key('action-section-open')));
    expect(
      find.descendant(
        of: find.byKey(const Key('action-dialog')),
        matching: find.text('決めたいことを足す'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('action-effort-quick')), findsNothing);
    await tester.enterText(find.byKey(const Key('action-text')), '会場をどこにするか');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action-submit')));
    await tester.pumpAndSettle();
    final request = access.requests.entries.single;
    expect(parseMarkdown(request.value).meta['meta'], {
      'action_section': 'open',
    });
    expect(find.textContaining('「まだ決めていないこと」に足しました。'), findsOneWidget);

    // 反映待ちの間も、「まだ決めていないこと」に示す。答えられるのは、載ってから。
    access.current = fixture({
      ...files,
      'Input/${request.key}.md': request.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    final waiting = find.byKey(
      Key('confirm-entry-${digest('pending:${request.key}').substring(0, 12)}'),
    );
    expect(
      find.descendant(of: waiting, matching: find.text('会場をどこにするか')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: waiting, matching: find.text('反映されると、決められます。')),
      findsOneWidget,
    );
    expect(c.hasOptionsOffer, isTrue);
    // 「反映待ち」と、「確認」の「まだ決めていないこと」にも並ぶ。
    await tapShown(tester, find.byKey(const Key('nav-sync')));
    expect(find.byKey(Key('sync-item-${request.key}')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sync-panel')), findsNothing);
    await openPage(tester, 'review');
    final undecided = find.byKey(const Key('confirm-group-open'));
    await showInNext(tester, undecided);
    await tapShown(tester, undecided);
    await settleRows(tester);
    expect(find.text('会場をどこにするか'), findsOneWidget);
    c.openPage('project:$projectId');
    await tester.pumpAndSettle();

    // 載ったら、そのまま選択肢を並べる画面へ進める。
    late final Map<String, String> synced;
    await tester.runAsync(() async {
      final temp = TempAccess();
      await temp.init();
      await temp.writeRequest(location, request.key, request.value);
      synced = await protocol(temp, request.key, 'assets/sample.json', 'one');
      await temp.directory.delete(recursive: true);
    });
    access.current = fixture(files = synced);
    await c.reload();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(find.textContaining('が「まだ決めていないこと」に載りました。'), findsOneWidget);
    await tester.tap(find.widgetWithText(SnackBarAction, '選択肢を並べる'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('options-dialog')), findsOneWidget);
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();

    // 選択肢の反映待ちの間は移せない（先に移すと、並べた選択肢が失われる）。
    final item = c.repository!.projects[projectId]!.nowItems.singleWhere(
      (i) => i.action,
    );
    access.requests.clear();
    await c.requestItemOptions(projectId, item.key, const [
      ItemOption('公民館'),
      ItemOption('オンライン'),
    ], seen: const []);
    final options = access.requests.entries.single;
    access.current = fixture({
      ...files,
      'Input/${options.key}.md': options.value,
      '10_projects/reading/project.md': '---\nid: reading\ntitle: 読書会\nstatus: active\naliases: []\nkeywords: []\n---\n',
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(c.repository!.optionsRequestIdFor(item.key), options.key);
    await expectLater(
      c.requestMoveAction(projectId, item.key, 'reading'),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('反映待ち')),
      ),
    );
    access.current = fixture(files);
    await c.reload();
    await tester.pumpAndSettle();

    // 決まったことにするとき、続けて次の一手を足せる。
    access.requests.clear();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    await tapShown(
      tester,
      find.byKey(Key('decided-${item.key.substring(0, 12)}')),
    );
    await tapShown(tester, find.byKey(const Key('resolve-follow-up')));
    await tapShown(tester, find.byKey(const Key('confirm-action')));
    expect(
      parseMarkdown(access.requests.values.single).meta['operation'],
      'item-resolution',
    );
    expect(find.byKey(const Key('action-dialog')), findsOneWidget);
    expect(find.byKey(const Key('action-section-open')), findsNothing);
    await tester.enterText(find.byKey(const Key('action-text')), '会場を予約する');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('action-submit')));
    await tester.pumpAndSettle();
    final added = parseMarkdown(access.requests.values.last).meta;
    expect((added['kind'], added['meta']), ('action', null));
  });

  testWidgets('対応前の本体では、切り替えと「決めたいことを追加」を出さない', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withoutQuestions(fixtureFiles());
    access.current = fixture(files);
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
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-add-question')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('project-add-action')));
    await tester.tap(find.byKey(const Key('project-add-action')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('action-section-open')), findsNothing);
    await expectLater(
      c.requestActions(projectId, ['会場をどこにするか'], question: true),
      throwsA(isA<StateError>()),
    );
  });
}
