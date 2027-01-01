import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/hub/project_actions.dart';
import 'capture_test.dart' show TempAccess, location;
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'fixtures.dart';

const noteOp = '41111111-2222-4333-8444-555555555555';
const projectPath = '10_projects/context-hub/project.md';

/// 状態変更の記録（PST）。[note]を渡すと締めのひとことを付ける。
String statusChange(String id, String to, String at, {Object? note}) =>
    jsonEncode({
      'schema_version': 1,
      'id': id,
      'project_id': 'context-hub',
      'from': 'active',
      'to': to,
      'before_hash': 'a' * 64,
      'after_hash': 'b' * 64,
      'source': 'cli',
      'changed_at': at,
      'note': ?note,
    });

/// サンプルのプロジェクトを[status]にしたファイル一式。
Map<String, String> withStatus(Map<String, String> files, String status) {
  final doc = parseMarkdown(files[projectPath]!);
  return {
    ...files,
    projectPath: encodePacket({...doc.meta, 'status': status}, doc.body),
  };
}

void main() {
  test('本体の機能一覧から締めのひとことの対応と上限を読む', () {
    final files = fixtureFiles();
    final repo = HubRepository(fixture(files));
    expect(repo.intakeFeatures.statusNote, isTrue);
    expect(repo.intakeFeatures.statusNoteLimits, (maxChars: 300, maxLines: 3));
    final features =
        jsonDecode(files['90_system/intake-features.json']!)
            as Map<String, dynamic>
          ..remove('project_status_note');
    files['90_system/intake-features.json'] = jsonEncode(features);
    expect(HubRepository(fixture(files)).intakeFeatures.statusNote, isFalse);
  });

  test('今の状態にした最後の切り替えのひとことだけを示し、壊れたひとことは読めない記録にする', () {
    const pst1 = 'PST-01KB0000000000000000000001',
        pst2 = 'PST-01KB0000000000000000000002';
    final paused = withStatus(fixtureFiles(), 'paused');
    final files = {
      ...paused,
      '90_system/project-status/$pst1.json': statusChange(
        pst1,
        'paused',
        '2026-11-01T00:00:00.000Z',
        note: '見積もりの返事待ち\n再開は比較表から',
      ),
    };
    final repo = HubRepository(fixture(files));
    expect(repo.statusNoteFor('context-hub'), (
      status: 'paused',
      note: '見積もりの返事待ち\n再開は比較表から',
      changedAt: '2026-11-01T00:00:00.000Z',
    ));
    expect(repo.warnings, isEmpty);
    // 再開した（進行中に戻した）後は出さない。
    expect(
      HubRepository(
        fixture({...files, projectPath: fixtureFiles()[projectPath]!}),
      ).statusNoteFor('context-hub'),
      isNull,
    );
    // 後の切り替えにひとことがなければ、前のひとことを持ち越さない。
    final later = {
      ...withStatus(files, 'done'),
      '90_system/project-status/$pst2.json': statusChange(
        pst2,
        'done',
        '2026-11-05T00:00:00.000Z',
      ),
    };
    expect(HubRepository(fixture(later)).statusNoteFor('context-hub'), isNull);
    // 上限を超える・整っていない・進行中への記録に付いたひとことは、読めない記録にする。
    for (final bad in [
      statusChange(pst2, 'paused', '2026-11-05T00:00:00.000Z', note: 'あ' * 301),
      statusChange(pst2, 'paused', '2026-11-05T00:00:00.000Z', note: '末尾に空白 '),
      statusChange(pst2, 'active', '2026-11-05T00:00:00.000Z', note: '再開'),
      statusChange(pst2, 'paused', '2026-11-05T00:00:00.000Z', note: 3),
    ]) {
      final broken = HubRepository(
        fixture({...files, '90_system/project-status/$pst2.json': bad}),
      );
      expect(broken.warnings.join('\n'), contains(pst2), reason: bad);
    }
  });

  test('ひとことを添えた状態変更のREQを本体が受理し、プロジェクトのひとことになる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final project = HubRepository(
        fixture(fixtureFiles()),
      ).projects['context-hub']!;
      final service = CaptureService(access, location);
      // 進行中へ戻す依頼・上限を超えるひとことは保存しない。
      await expectLater(
        service.saveProjectStatus(noteOp, project, 'done', note: 'あ' * 301),
        throwsFormatException,
      );
      expect(access.writes, 0);
      final saved = await service.saveProjectStatus(
        noteOp,
        project,
        'paused',
        note: '\n見積もりの返事待ち  \n再開は比較表から\n',
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).body.trim(), '見積もりの返事待ち\n再開は比較表から');
      // 同じ操作IDで別のひとことには使えない（保存結果を確かめてから送り直す）。
      await expectLater(
        service.saveProjectStatus(noteOp, project, 'paused', note: '別のひとこと'),
        throwsStateError,
      );
      final pending = HubRepository(
        fixture({...fixtureFiles(), 'Input/${saved.requestId}.md': raw}),
      );
      expect(
        pending.intake.firstWhere((i) => i.id == saved.requestId).title,
        '状態変更依頼: AI Context Hub → 休み（見積もりの返事待ち / 再開は比較表から）',
      );
      final out = File('${access.directory.path}/snapshot.json');
      final result = await Process.run('node', [
        'scripts/check_project_status_protocol.mjs',
        access.request(location, saved.requestId).path,
        'assets/sample.json',
        out.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final synced = HubRepository(
        fixture(
          Map<String, String>.from(jsonDecode(await out.readAsString()) as Map),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.statusNoteFor('context-hub')?.note, '見積もりの返事待ち\n再開は比較表から');
      expect(
        synced.intake.firstWhere((i) => i.id == saved.requestId).state,
        'accepted',
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('進行中へ戻す依頼の本文と、上限を超える本文は、読めない依頼として扱う', () {
    for (final (status, body) in [('active', '再開する'), ('paused', '1\n2\n3\n4')]) {
      final files = withStatus(fixtureFiles(), status == 'active' ? 'paused' : 'active');
      final hash = digest(files[projectPath]!);
      const op = '51111111-2222-4333-8444-555555555555',
          id = 'REQ-51111111222243338444555555555555';
      files['Input/$id.md'] = encodePacket({
        'schema_version': 1,
        'request_id': id,
        'operation': 'project-status',
        'source': 'context-hub-client/$op',
        'occurred_at': '2026-11-02T00:00:00Z',
        'project_id': 'context-hub',
        'project_hash': hash,
        'status': status,
        'confirmed': true,
      }, body);
      final repo = HubRepository(fixture(files));
      expect(repo.projectStatusRequestIdFor('context-hub'), isNull, reason: status);
      // 本文を空にすれば、依頼済みとして読む。
      files['Input/$id.md'] = encodePacket(
        parseMarkdown(files['Input/$id.md']!).meta,
        '',
      );
      expect(
        HubRepository(fixture(files)).projectStatusRequestIdFor('context-hub'),
        id,
        reason: status,
      );
    }
  });

  testWidgets('休みにする画面でひとことを書き、残っている項目を完了にしてから状態の変更を依頼する', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final c = HubController(access, sampleLoader: () async => fixture().files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    final leftover = c.repository!.projects['context-hub']!.nowItems
        .where((i) => !i.resolved && i.section == 'next')
        .first;
    await tapShown(tester, find.byKey(const Key('project-context-hub')).first);
    await openProjectMore(tester);
    await tester.tap(find.byKey(const Key('project-status')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-status-note-field')), findsNothing);
    await tester.tap(find.byKey(const Key('project-status-paused')));
    await tester.pumpAndSettle();
    expect(find.text('また始めるときの手がかり（任意）'), findsOneWidget);
    final submit = find.byKey(const Key('project-status-submit'));
    // 上限を超えるひとことは送れない。
    await tester.enterText(
      find.byKey(const Key('project-status-note-field')),
      '1\n2\n3\n4',
    );
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    expect(find.text('3行以内にしてください。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('project-status-note-field')),
      '比較表の更新から再開する',
    );
    await tester.pump();
    final choice = find.byKey(
      Key('project-status-choice-${leftover.key.substring(0, 12)}'),
    );
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('完了にする').last);
    await tester.pumpAndSettle();
    expect(find.text('1件の操作と変更を依頼'), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(
      find.text('残っていた1件を片付けて、「AI Context Hub」を休みにしました。'),
      findsOneWidget,
    );
    expect(access.writes, 2);
    final requests = [
      for (final raw in access.requests.values) parseMarkdown(raw),
    ];
    final resolution = requests.singleWhere(
      (r) => r.meta['operation'] == 'item-resolution',
    );
    expect(resolution.meta['item_key'], leftover.key);
    final status = requests.singleWhere(
      (r) => r.meta['operation'] == 'project-status',
    );
    expect(status.meta['status'], 'paused');
    expect(status.body.trim(), '比較表の更新から再開する');
    expect(tester.takeException(), isNull);
  });

  testWidgets('休んでいるプロジェクトの画面に、また始めるときの手がかりを出す', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    const pst = 'PST-01KB0000000000000000000001';
    final files = {
      ...withStatus(fixtureFiles(), 'paused'),
      '90_system/project-status/$pst.json': statusChange(
        pst,
        'paused',
        '2026-11-01T00:00:00.000Z',
        note: '比較表の更新から再開する',
      ),
    };
    final access = MemoryUIAccess();
    await access.init();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    // 左の並びには、進行中のプロジェクトだけを出す。休んでいるものは、プロジェクトの一覧から開く。
    expect(find.byKey(const Key('project-context-hub')), findsNothing);
    await openPage(tester, 'projects');
    await tapShown(tester, find.byKey(const Key('all-project-context-hub')));
    expect(find.text('休んでいます。'), findsOneWidget);
    // ひとことの下に、何の文かと、いつ書いたか。
    expect(
      find.descendant(
        of: find.byKey(const Key('project-status-note')),
        matching: find.text(
          'また始めるときの手がかり・${nextWritten('2026-11-01', hubToday())}',
        ),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('比較表の更新から再開する'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('呼び名の変更が反映待ちなら、残っている項目の操作も保存せずに断る。対応前の本体ではひとことの欄を出さない', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final base = fixtureFiles(),
        project = HubRepository(fixture(base)).projects['context-hub']!;
    // 実際のファイルの読み書きは、テストの時計の外で行う。
    final (saved, raw) = (await tester.runAsync(() async {
      final temp = TempAccess();
      await temp.init();
      try {
        final saved = await CaptureService(temp, location)
            .saveProjectDefinition(
              '61111111-2222-4333-8444-555555555555',
              project,
              ProjectDefinitionDraft(
                title: project.title,
                aliases: [...project.aliases, 'ContextHub'],
                keywords: project.keywords,
              ),
            );
        return (saved, (await temp.readRequest(location, saved.requestId))!);
      } finally {
        await temp.directory.delete(recursive: true);
      }
    }))!;
    final features =
        jsonDecode(base['90_system/intake-features.json']!)
            as Map<String, dynamic>
          ..remove('project_status_note');
    final files = {
      ...base,
      'Input/${saved.requestId}.md': raw,
      '90_system/intake-features.json': jsonEncode(features),
    };
    final access = MemoryUIAccess();
    await access.init();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() async {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    expect(c.repository!.projectDefinitionRequestIdFor('context-hub'), saved.requestId);
    final leftover = c.repository!.projects['context-hub']!.nowItems
        .where((i) => !i.resolved && i.section == 'next')
        .first;
    final state = tester.state(find.byType(HubView)) as HubViewState;
    final opened = state.changeStatus(c.repository!.projects['context-hub']!);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-status-paused')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('project-status-note-field')), findsNothing);
    final choice = find.byKey(
      Key('project-status-choice-${leftover.key.substring(0, 12)}'),
    );
    await tester.ensureVisible(choice);
    await tester.tap(choice);
    await tester.pumpAndSettle();
    await tester.tap(find.text('完了にする').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-status-submit')));
    await tester.pumpAndSettle();
    await opened;
    expect(find.textContaining('呼び名とキーワード・領域の変更が反映されるまで'), findsOneWidget);
    expect(access.writes, 0);
    expect(tester.takeException(), isNull);
  });
}

