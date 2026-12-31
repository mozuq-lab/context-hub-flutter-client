import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/templates.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';

import 'nav_helpers.dart';
import 'blocks_day_close_withdraw_test.dart' show nextKey, openKey;
import 'capture_test.dart' show TempAccess, location;
import 'done_search_test.dart' show withDone;
import 'fixtures.dart';
import 'package:context_hub_client/ui/look/select.dart' show HubSelect;
import 'project_status_note_test.dart' show projectPath, statusChange, withStatus;
import 'recurring_ask_preferences_test.dart' show openMore;
import 'unassigned_records_test.dart' show writeFixture;
import 'unassigned_proposals_test.dart' show inboxFiles;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

const memoOp = 'a2221111-2222-4333-8444-555555555555';

/// 項目一覧の項目（[key]）に、本体が書く形のメモのまとめを付ける。
Map<String, String> withNotes(
  Map<String, String> files,
  String key,
  Object? notes,
) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>;
  for (final item in items['items'] as List) {
    if (item['key'] == key) item['notes'] = notes;
  }
  return {...files, path: jsonEncode(items)};
}

/// 対応表から、項目についてのメモと再開を考える日を外す（対応前の本体）。
Map<String, String> withoutNewFeatures(Map<String, String> files) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['capture_fields'] = [
    for (final f in features['capture_fields'] as List)
      if (f != 'about_item') f,
  ];
  features.remove('project_resume');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

const pst = 'PST-01KB0000000000000000000001';

/// サンプルのプロジェクトを休止にし、「いつかやる」の一覧に載せる。[resumeOn]は再開を考える日。
Map<String, String> withPaused({
  String? resumeOn,
  String since = '2026-09-01',
  String? reviewed,
}) {
  final files = withStatus(fixtureFiles(), 'paused');
  return {
    ...files,
    '90_system/project-status/$pst.json': jsonEncode({
      ...jsonDecode(
            statusChange(
              pst,
              'paused',
              '${since}T00:00:00.000Z',
              note: '比較表の更新から再開する',
            ),
          )
          as Map,
      'resume_on': ?resumeOn,
    }),
    '90_system/someday.json': jsonEncode({
      'schema_version': 1,
      'generated_at': '2026-11-02T00:00:00.000Z',
      'review_days': 30,
      'entries': [
        {
          'kind': 'project',
          'project_id': projectId,
          'title': 'AI Context Hub',
          'since': since,
          'reviewed': reviewed ?? since,
          'resume_on': ?resumeOn,
        },
      ],
    }),
  };
}

Future<(HubController, MemoryUIAccess)> openApp(
  WidgetTester tester,
  Map<String, String> files, {
  double height = 2400,
}) async {
  tester.view.physicalSize = Size(1280, height);
  tester.view.devicePixelRatio = 1;
  final access = MemoryUIAccess();
  await access.init();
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
  return (c, access);
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key)).last;
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  test('項目一覧のメモを読み、形の合わないメモだけを捨てる', () {
    final memo = HubRepository(fixture()).records.values.firstWhere(
      (r) => r.kind == 'memo',
    );
    final good = {
      'count': 21,
      'on': '2026-12-20',
      'input_ids': [memo.sourceId],
    };
    final repo = HubRepository(
      fixture(withNotes(fixtureFiles(), nextKey, good)),
    );
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.aboutItem, isTrue);
    final item = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == nextKey,
    );
    expect(item.notes!.label, 'メモ21件（最後は2026-12-20）');
    expect(repo.notesOf(item).single.record?.id, memo.id);
    expect(repo.itemOfNote(memo.sourceId)?.item.key, nextKey);
    expect(
      repo.itemTimeline(projectId, item).map((e) => (e.kind, e.label, e.id)),
      contains(('note', 'メモを書いた', memo.sourceId)),
    );
    for (final bad in [
      null,
      'x',
      {...good, 'count': 0},
      {...good, 'on': '2026-13-01'},
      {...good, 'input_ids': []},
      {
        ...good,
        'input_ids': ['IN-x'],
      },
    ]) {
      final read = HubRepository(
        fixture(withNotes(fixtureFiles(), nextKey, bad)),
      ).projects[projectId]!.nowItems;
      expect(read, hasLength(3), reason: '$bad');
      expect(read.every((i) => i.notes == null), isTrue, reason: '$bad');
    }
  });

  test('項目についてのメモのREQを本体が受理し、その項目に並ぶ', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      // 項目についてのメモは、続き・作業要約と一緒に使わない。
      for (final bad in [
        const CaptureDraft(operationId: memoOp, text: 'x', aboutItem: 'abc'),
        const CaptureDraft(
          operationId: memoOp,
          text: 'x',
          kind: 'work-summary',
          aboutItem: nextKey,
        ),
        const CaptureDraft(
          operationId: memoOp,
          text: 'x',
          continues: 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
          aboutItem: nextKey,
        ),
      ]) {
        await expectLater(service.save(bad), throwsFormatException);
      }
      final saved = await service.save(
        const CaptureDraft(
          operationId: memoOp,
          text: '索引を作り直すと直った。原因は辞書の版違い。',
          project: projectId,
          aboutItem: nextKey,
        ),
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['about_item'], nextKey);
      // 届くまでは、その項目に反映待ちとして数える。
      final pending = HubRepository(
        fixture({...fixtureFiles(), 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.pendingNotesFor(nextKey), 1);
      final waiting = pending.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == nextKey,
      );
      expect(pending.pendingFor(waiting), contains('メモ1件'));

      final synced = HubRepository(
        VaultSnapshot(
          await protocol(access, saved.requestId, 'assets/sample.json', 'note'),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.pendingNotesFor(nextKey), 0);
      final item = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == nextKey,
      );
      expect(item.notes!.count, 1);
      expect(
        synced.notesOf(item).single.latest!.body.trim(),
        '索引を作り直すと直った。原因は辞書の版違い。',
      );
      expect(item.resolved, isFalse);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('行の「…」からメモを書くと、種類とプロジェクトを固定して項目のキーを送る', (tester) async {
    final (c, access) = await openApp(
      tester,
      withNotes(fixtureFiles(), nextKey, {
        'count': 1,
        'on': '2026-12-19',
        'input_ids': ['IN-01M2DSFVRRA5MFS95MKFPP2CCM'],
      }),
    );
    await tapKey(tester, 'project-$projectId');
    // 右の欄には、書いたメモが並ぶ。
    final tag = nextKey.substring(0, 12);
    await openNextRow(tester, tag);
    expect(
      find.descendant(
        of: find.byKey(const Key('detail-notes')),
        matching: find.byKey(
          const Key('detail-note-IN-01M2DSFVRRA5MFS95MKFPP2CCM'),
        ),
      ),
      findsOneWidget,
    );
    await openMore(tester, tag);
    await tapKey(tester, 'note-$tag');
    expect(find.text('この件のメモ'), findsWidgets);
    expect(find.byKey(const Key('about-item')), findsOneWidget);
    // 種類は選ばせず、プロジェクトは項目の置き場に固定する。書き方も、メモから替えない。
    await openWriteMore(tester);
    expect(find.byKey(const Key('memo-kind-work-summary')), findsNothing);
    expect(find.byKey(const Key('write-ways')), findsNothing);
    final field = tester.widget<HubSelect<String>>(
      find.byKey(const Key('memo-project')),
    );
    expect((field.value, field.onChanged), (projectId, null));
    await tester.enterText(find.byKey(const Key('memo-text')), '調べた結果のメモ');
    await tester.pumpAndSettle();
    await tapKey(tester, 'save-memo');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(
      (meta['operation'], meta['kind'], meta['project'], meta['about_item']),
      ('capture', 'memo', projectId, nextKey),
    );
    expect(tester.takeException(), isNull);
    expect(c.repository, isNotNull);
  });

  testWidgets('片付いた項目にもこの件のメモを並べ、メモの画面から項目へ移れる', (tester) async {
    final memo = HubRepository(fixture()).records.values.firstWhere(
      (r) => r.kind == 'memo',
    );
    final doc = parseMarkdown(fixtureFiles()[memo.path]!);
    final files = withNotes(
      {
        ...withDone(fixtureFiles()),
        memo.path: encodePacket({
          ...doc.meta,
          'about_item': {
            'project_id': projectId,
            'item_key': openKey,
            'section': 'open',
            'input_id': 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
            'text': '書いたときの項目の文',
          },
        }, doc.body),
      },
      openKey,
      {
        'count': 3,
        'on': '2026-12-20',
        'input_ids': [memo.sourceId],
      },
    );
    await openApp(tester, files, height: 3200);
    // 片付いた項目は、「記録」で探して、その行を押す。
    await openPage(tester, 'search');
    await tester.enterText(
      find.byKey(const Key('search-query')),
      'Discord実機接続',
    );
    await tester.pumpAndSettle();
    await openRecordRow(tester, 'Discord実機接続');
    // 一覧の項目は、まだ別のときの記録のまま（同期の途中など）。いまの中身へは、リンクで移る。
    await tapKey(tester, 'record-item');
    expect(find.byKey(const Key('detail-notes')), findsOneWidget);
    expect(find.text('さらに古い2件は、「記録」で探せます。'), findsOneWidget);
    expect(find.byKey(const Key('pane-note')), findsOneWidget);
    await tapKey(tester, 'detail-note-${memo.sourceId}');
    expect(find.byKey(const Key('record-about-item')), findsOneWidget);
    await tapKey(tester, 'record-about-item-open');
    // メモの画面の上に、下から出る面で重ねる。
    expect(
      find.descendant(
        of: find.byKey(const Key('next-sheet')),
        matching: find.byKey(const Key('detail-notes')),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('対応していない本体では、メモを書く操作も再開を考える日も出さない', (tester) async {
    final (c, access) = await openApp(
      tester,
      withoutNewFeatures(fixtureFiles()),
    );
    expect(c.repository!.intakeFeatures.aboutItem, isFalse);
    expect(c.repository!.intakeFeatures.projectResume, isFalse);
    await tapKey(tester, 'project-$projectId');
    final tag = nextKey.substring(0, 12);
    await openMore(tester, tag);
    expect(find.byKey(Key('note-$tag')), findsNothing);
    final project = c.repository!.projects[projectId]!;
    await expectLater(
      c.requestProjectStatus(
        projectId,
        project.definitionHash!,
        'paused',
        resumeOn: addScheduleDays(hubToday(), 30),
      ),
      throwsStateError,
    );
    expect(access.requests, isEmpty);
  });

  test('休止と見直しに付けた再開を考える日を本体が受理し、一覧に載る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location), today = hubToday();
      final project = HubRepository(fixture()).projects[projectId]!;
      const op = 'b2221111-2222-4333-8444-555555555555';
      final first = addScheduleDays(today, 30),
          second = addScheduleDays(today, 90);
      await expectLater(
        service.saveProjectStatus(op, project, 'done', resumeOn: first),
        throwsFormatException,
      );
      final paused = await service.saveProjectStatus(
        op,
        project,
        'paused',
        resumeOn: first,
      );
      final raw = (await access.readRequest(location, paused.requestId))!;
      expect(parseMarkdown(raw).meta['resume_on'], first);
      expect(
        HubRepository(
          fixture({...fixtureFiles(), 'Input/${paused.requestId}.md': raw}),
        ).intake.firstWhere((i) => i.id == paused.requestId).title,
        contains('（また始めるかを考える日 $first）'),
      );
      final out = File('${access.directory.path}/paused.json');
      final result = await Process.run('node', [
        'scripts/check_project_status_protocol.mjs',
        access.request(location, paused.requestId).path,
        'assets/sample.json',
        out.path,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      var files = Map<String, String>.from(
        jsonDecode(await out.readAsString()) as Map,
      );
      var repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.pausedEntryOf(projectId)?.resumeOn, first);

      // 次の日に変え、外す。
      final moved = await service.saveSomedayReview(
        'b3221111-2222-4333-8444-555555555555',
        'project',
        projectId,
        'keep',
        today,
        resume: (on: second),
      );
      files = await protocol(
        access,
        moved.requestId,
        await writeFixture(access, files),
        'moved',
      );
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.pausedEntryOf(projectId)?.resumeOn, second);
      expect(repo.somedayReviewRequestIdFor('project', projectId), isNull);
      final cleared = await service.saveSomedayReview(
        'b4221111-2222-4333-8444-555555555555',
        'project',
        projectId,
        'keep',
        today,
        resume: (on: null),
      );
      files = await protocol(
        access,
        cleared.requestId,
        await writeFixture(access, files),
        'cleared',
      );
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.pausedEntryOf(projectId)?.resumeOn, isNull);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('日が来たものだけを出し、日を決めた間は見直していない件数に数えない', () {
    final repo = HubRepository(fixture(withPaused(resumeOn: '2026-12-22')));
    expect(repo.warnings, isEmpty);
    expect(repo.dueResumes('2026-12-21'), isEmpty);
    expect(repo.dueResumes('2026-12-22').single.id, projectId);
    expect(repo.staleSomedayEntries('2026-12-21'), isEmpty);
    expect(
      HubRepository(fixture(withPaused())).staleSomedayEntries('2026-12-21'),
      hasLength(1),
    );
    // 一覧ができた後に再開したプロジェクトは出さない。
    final active = {
      ...withPaused(resumeOn: '2026-12-22'),
      projectPath: fixtureFiles()[projectPath]!,
    };
    expect(HubRepository(fixture(active)).dueResumes('2026-12-22'), isEmpty);
  });

  test('今日見直した後でも日は変えられ、範囲の外と同じ日は送らない', () async {
    final today = hubToday(),
        files = withPaused(
          resumeOn: addScheduleDays(today, 10),
          reviewed: today,
        );
    final access = MemoryUIAccess()..current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    Future<void> keep(({String? on})? resume) =>
        c.requestSomedayReview('project', projectId, 'keep', resume: resume);
    await expectLater(keep(null), throwsStateError);
    await expectLater(
      keep((on: addScheduleDays(today, 10))),
      throwsStateError,
    );
    await expectLater(keep((on: today)), throwsStateError);
    await expectLater(
      keep((on: addScheduleDays(today, projectResumeMaxDays + 1))),
      throwsStateError,
    );
    expect(access.requests, isEmpty);
    await keep((on: null));
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(meta.containsKey('resume_on'), isTrue);
    expect(meta['resume_on'], isNull);
  });

  testWidgets('「確認」で、また始めるときの手がかりを添えて聞き、まだ休む日を選び直せる', (tester) async {
    final (_, access) = await openApp(
      tester,
      withPaused(resumeOn: '2026-10-01'),
    );
    await openCard(tester, 'また始めるかを考える日');
    expect(cardTitle(tester), '「AI Context Hub」を、また始めますか？');
    expect(
      tester
          .widget<Text>(find.byKey(const Key('confirm-resume-note')))
          .data,
      '比較表の更新から再開する',
    );
    await tapKey(tester, 'confirm-rest');
    expect(find.byKey(const Key('project-rest-dialog')), findsOneWidget);
    await tapKey(tester, 'project-resume-3か月後');
    await tapKey(tester, 'project-rest-submit');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(
      (meta['operation'], meta['action'], meta['on']),
      ('someday-review', 'keep', hubToday()),
    );
    expect(
      projectResumeDateAllowed(meta['resume_on'] as String, hubToday()),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('「確認」の「また始める」は、1回で送る', (tester) async {
    final (_, access) = await openApp(
      tester,
      withPaused(resumeOn: '2026-10-01'),
    );
    await openCard(tester, 'また始めるかを考える日');
    await tapKey(tester, 'confirm-resume');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(
      (meta['operation'], meta['status']),
      ('project-status', 'active'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('「確認」の「終わりにする」は、完了を選んだ状態の変更の画面を開く', (tester) async {
    final (_, access) = await openApp(
      tester,
      withPaused(resumeOn: '2026-10-01'),
    );
    await openCard(tester, 'また始めるかを考える日');
    await tapKey(tester, 'confirm-finish');
    expect(find.byKey(const Key('project-resume-date')), findsNothing);
    await tapKey(tester, 'project-status-submit');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect((meta['status'], meta.containsKey('resume_on')), ('done', false));
    expect(tester.takeException(), isNull);
  });

  testWidgets('休止で日を選んだ後に完了へ変えたら、日を送らない', (tester) async {
    final (_, access) = await openApp(tester, fixtureFiles());
    await tapKey(tester, 'project-$projectId');
    await tapKey(tester, 'project-more');
    await tapKey(tester, 'project-status');
    await tapKey(tester, 'project-status-paused');
    await tapKey(tester, 'project-resume-1か月後');
    await tapKey(tester, 'project-status-done');
    expect(find.byKey(const Key('project-resume-date')), findsNothing);
    await tapKey(tester, 'project-status-submit');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect((meta['status'], meta.containsKey('resume_on')), ('done', false));
  });

  testWidgets('プロジェクト未定の項目のメモでは、ひな形の既定のプロジェクトを使わない', (tester) async {
    final (c, access) = await openApp(tester, inboxFiles());
    await c.saveTemplates([
      MemoTemplate(
        id: 't-mine',
        name: '自作',
        body: '## 自作\n',
        projects: {
          c.location!.identity: c.repository!.projects.values.first.id,
        },
      ),
    ]);
    final repo = c.repository!,
        memo = repo.unassignedMemos.firstWhere((m) => m.suggestions.isNotEmpty),
        item = repo.unassignedRow(memo.inputId, memo.suggestions.first)!;
    final tag = item.key.substring(0, 12);
    await openPage(tester, 'next');
    await openCandidates(tester);
    await openNextRow(tester, tag);
    await tapKey(tester, 'unassigned-more-$tag');
    await tapKey(tester, 'note-unassigned-$tag');
    await openWriteMore(tester);
    await tapKey(tester, 'template-item-t-mine');
    await tester.enterText(find.byType(TextField).first, '電話で聞いた内容');
    await tester.pumpAndSettle();
    await tapKey(tester, 'save-memo');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(
      (meta['about_item'], meta.containsKey('project')),
      (item.key, false),
    );
    expect(tester.takeException(), isNull);
  });

  test('一覧に載らない古いメモは、原文に残る項目から今の項目を探す', () {
    final memo = HubRepository(fixture()).records.values.firstWhere(
      (r) => r.kind == 'memo',
    );
    final item = HubRepository(
      fixture(),
    ).projects[projectId]!.nowItems.firstWhere((i) => i.key == nextKey);
    HubRepository read(String key, String text) {
      final doc = parseMarkdown(fixtureFiles()[memo.path]!);
      return HubRepository(
        fixture({
          ...fixtureFiles(),
          memo.path: encodePacket({
            ...doc.meta,
            'about_item': {
              'project_id': projectId,
              'item_key': key,
              'section': 'next',
              'input_id': item.inputId,
              'text': text,
            },
          }, doc.body),
        }),
      );
    }

    expect(read(nextKey, 'x').itemOfNote(memo.sourceId)?.item.key, nextKey);
    // 作業要約が届いてキーが変わっていても、同じ欄・同じ本文の項目へ移れる。
    expect(
      read('a' * 64, item.text).itemOfNote(memo.sourceId)?.item.key,
      nextKey,
    );
    expect(read('a' * 64, '別の文').itemOfNote(memo.sourceId), isNull);
  });

  testWidgets('進行中から休止にするとき、再開を考える日を添える', (tester) async {
    final (_, access) = await openApp(tester, fixtureFiles());
    await tapKey(tester, 'project-$projectId');
    await tapKey(tester, 'project-more');
    await tapKey(tester, 'project-status');
    await tapKey(tester, 'project-status-paused');
    await tapKey(tester, 'project-resume-1か月後');
    await tapKey(tester, 'project-status-submit');
    final meta = parseMarkdown(access.requests.values.single).meta;
    expect(meta['status'], 'paused');
    expect(validScheduleDate(meta['resume_on']), isTrue);
    expect(tester.takeException(), isNull);
  });
}
