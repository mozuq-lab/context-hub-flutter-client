import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'nav_helpers.dart';
import 'fixtures.dart' show UnassignedRows;
import 'action_moves_test.dart' show projectId, withOwnAction;
import 'capture_test.dart' show TempAccess, location;
import 'package:context_hub_client/core/today.dart';
import 'project_tools_test.dart' show runNode, writeFixture;
import 'unassigned_actions_test.dart' show fixturePath;
import 'unassigned_proposals_test.dart' show inboxFiles, sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol;

const createOp = '71111111-2222-4333-8444-777777777777';

/// 対応表から、作成に添える最初の次の一手への対応を外す（古い本体）。
Map<String, String> withoutFirstAction(Map<String, String> files) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features.remove('project_create_fields');
  // 項目についてのメモもない（どの項目にも書けるので、残すと「…」が出る）。
  features['capture_fields'] = [
    for (final f in features['capture_fields'] as List)
      if (f != 'about_item') f,
  ];
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

ActionSource sourceOf(NowItemRef item) =>
    ActionSource(inputId: item.inputId, text: item.text, key: item.key);

void main() {
  test('対応した本体は、作成と一緒に最初の次の一手を足せると示す', () {
    expect(
      HubRepository(
        VaultSnapshot(inboxFiles()),
      ).intakeFeatures.projectFirstAction,
      isTrue,
    );
    expect(
      HubRepository(
        VaultSnapshot(withoutFirstAction(inboxFiles())),
      ).intakeFeatures.projectFirstAction,
      isFalse,
    );
  });

  test('最初の次の一手は1行の行動の形で送り、引き継ぐ行だけを指す依頼は作らない', () {
    final id = newProjectId();
    NewProjectRequest request(String action, {ActionSource? from}) =>
        NewProjectRequest(
          operationId: createOp,
          projectId: id,
          title: '引っ越し',
          firstAction: action,
          actionFrom: from,
        );
    const from = ActionSource(
      inputId: 'IN-01JC3B7Q8K9M0N1P2Q3R4S5T6V',
      text: '引っ越しの準備を進める',
    );
    expect(request('見積もりを頼む').formatError, isNull);
    expect(request('見積もりを頼む').fields['action_text'], '見積もりを頼む');
    expect(
      request('見積もりを頼む').fields.keys.where((k) => k.startsWith('action_from')),
      isEmpty,
    );
    expect(request('見積もりを頼む', from: from).fields, {
      'operation': 'project-create',
      'project_id': id,
      'title': '引っ越し',
      'aliases': <String>[],
      'keywords': <String>[],
      'action_text': '見積もりを頼む',
      'action_from_input': from.inputId,
      'action_from_text': from.text,
      'confirmed': true,
    });
    // 次の一手を書かなければ、今までと同じ依頼になる。
    expect(request('').fields.containsKey('action_text'), isFalse);
    expect(request('1行目\n2行目').formatError, contains('最初の次の一手'));
    expect(request('あ' * 201).formatError, contains('最初の次の一手'));
    expect(request('', from: from).formatError, contains('次の一手の文面'));
  });

  test('プロジェクト未定の行動から作る依頼を本体が受理し、行動は新しいプロジェクトの次の一手へ移る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = await withOwnAction(access, '引っ越しの準備を進める');
      final item = HubRepository(
        VaultSnapshot(files),
      ).unassignedOwnActions.single;
      final id = newProjectId();
      final saved = await CaptureService(access, location).saveProjectCreate(
        NewProjectRequest(
          operationId: createOp,
          projectId: id,
          title: '引っ越し',
          firstAction: '引っ越し業者に見積もりを頼む',
          actionFrom: sourceOf(item),
        ),
      );
      expect(saved.saved, isTrue);
      final raw = (await access.readRequest(location, saved.requestId))!;
      final meta = parseMarkdown(raw).meta;
      expect(meta['action_text'], '引っ越し業者に見積もりを頼む');
      expect(meta['action_from_input'], item.inputId);
      expect(meta['action_from_text'], item.text);
      expect(meta['action_from_key'], item.key);
      // 反映待ちの間は、元の行動を一覧に残し、新しいプロジェクトの次の一手にすると示す
      // （プロジェクトが届くまで、移した先には出せないため）。
      final pending = HubRepository(
        VaultSnapshot({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      final waiting = pending.unassignedOwnActions.single;
      expect(waiting.key, item.key);
      expect(pending.projectCreationTaking(waiting), '引っ越し');
      expect(pending.pendingProjectCreations.single.title, '引っ越し');
      final syncedFiles = await runNode([
        'ingest',
        access.request(location, saved.requestId).path,
        (await writeFixture(access.directory, 'own-base', files)).path,
      ], access.directory);
      // 受付結果だけが先に届いた間も、行動が新しいプロジェクトの一覧に載るまで、元の行に知らせを出し続ける。
      final ackPath = '90_system/intake/${saved.requestId}.json';
      final accepted = HubRepository(
        VaultSnapshot({
          ...files,
          'Input/${saved.requestId}.md': raw,
          ackPath: syncedFiles[ackPath]!,
        }),
      );
      expect(accepted.warnings, isEmpty);
      expect(accepted.pendingProjectCreations.single.state, 'accepted');
      expect(
        accepted.projectCreationTaking(accepted.unassignedOwnActions.single),
        '引っ越し',
      );
      // 行動を足さずに作成を完了した受付結果（作成の後に止まり、再送までに元の行が片付いたとき）では、行を引き継いでいない。
      final ack = jsonDecode(syncedFiles[ackPath]!) as Map<String, dynamic>;
      expect((ack['result'] as Map).remove('firstActionInputId'), isNotNull);
      final without = HubRepository(
        VaultSnapshot({
          ...files,
          'Input/${saved.requestId}.md': raw,
          ackPath: jsonEncode(ack),
        }),
      );
      expect(without.warnings, isEmpty);
      expect(
        without.projectCreationTaking(without.unassignedOwnActions.single),
        isNull,
      );
      final synced = HubRepository(VaultSnapshot(syncedFiles));
      expect(synced.warnings, isEmpty);
      expect(synced.unassignedOwnActions, isEmpty);
      expect(synced.pendingProjectCreations, isEmpty);
      final moved = synced.projects[id]!.nowItems.single;
      expect(moved.action, isTrue);
      expect(moved.text, '引っ越し業者に見積もりを頼む');
      expect(moved.fromInputId, item.inputId);
      expect(
        synced.projects[id]!.sections['next']!.single.itemKey,
        moved.key,
      );
      // 今日の3つに選んでいたら、新しいプロジェクトの行に当てる。
      final pick = settledPick(synced, TodayPick.of(unassignedScope, item))!;
      expect((pick.projectId, pick.itemKey), (id, moved.key));
      final status = synced.intake.firstWhere((i) => i.id == saved.requestId);
      expect(status.state, 'accepted');
      expect(status.detail, 'プロジェクトを作成しました。');
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('AIが読み取ったプロジェクト未定の行からも作れ、反映されると行は一覧から外れる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = inboxFiles();
      final row = HubRepository(
        VaultSnapshot(files),
      ).unassignedItems.firstWhere((i) => !i.action && !i.resolved);
      final id = newProjectId();
      final saved = await CaptureService(access, location).saveProjectCreate(
        NewProjectRequest(
          operationId: createOp,
          projectId: id,
          title: '架空の新しい取り組み',
          firstAction: '最初の一歩を決める',
          actionFrom: sourceOf(row),
        ),
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final pending = HubRepository(
        VaultSnapshot({...files, 'Input/${saved.requestId}.md': raw}),
      );
      final waiting = pending.unassignedRow(row.inputId, row.text)!;
      expect(pending.projectCreationTaking(waiting), '架空の新しい取り組み');
      // ほかの置き場の行動にする依頼を重ねない。
      expect(pending.takenOver(row.inputId, row.text), isTrue);
      final synced = HubRepository(
        VaultSnapshot(
          await runNode([
            'ingest',
            access.request(location, saved.requestId).path,
            fixturePath,
          ], access.directory),
        ),
      );
      expect(synced.warnings, isEmpty);
      final action = synced.projects[id]!.nowItems.single;
      expect(action.action, isTrue);
      expect(action.text, '最初の一歩を決める');
      expect(action.fromInputId, row.inputId);
      expect(action.fromText, row.text);
      // 引き取った行は、プロジェクト未定の一覧から外れる。
      expect(
        synced.unassignedItems.where((i) => i.key == row.key && !i.resolved),
        isEmpty,
      );
      expect(synced.projectCreationTaking(row), isNull);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('断られた作成依頼では、元の行をそのまま操作できる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = await withOwnAction(access, '引っ越しの準備を進める');
      final item = HubRepository(
        VaultSnapshot(files),
      ).unassignedOwnActions.single;
      final saved = await CaptureService(access, location).saveProjectCreate(
        NewProjectRequest(
          operationId: createOp,
          projectId: newProjectId(),
          title: '引っ越し',
          firstAction: '見積もりを頼む',
          actionFrom: sourceOf(item),
        ),
      );
      final raw = (await access.readRequest(location, saved.requestId))!,
          path = 'Input/${saved.requestId}.md';
      final refused = HubRepository(
        VaultSnapshot({
          ...files,
          path: raw,
          '90_system/intake-errors/${digest(path)}.json': jsonEncode({
            'schema_version': 1,
            'path': path,
            'file_hash': digest(raw),
            'status': 'error',
            'code': 'この行動は既に完了しています。未解決へ戻してから移してください',
            'updated_at': '2026-11-29T10:00:00Z',
            'reason': {'code': 'item-closed', 'state': 'resolved'},
          }),
        }),
      );
      final status = refused.intake.firstWhere(
        (i) => i.id == saved.requestId,
      );
      expect(status.state, 'rejected');
      expect(status.detail, contains('既に完了しているか、外されていました'));
      expect(status.detail, contains('プロジェクトは作成していません'));
      final missing = HubRepository(
        VaultSnapshot({
          ...files,
          path: raw,
          '90_system/intake-errors/${digest(path)}.json': jsonEncode({
            'schema_version': 1,
            'path': path,
            'file_hash': digest(raw),
            'status': 'error',
            'code': 'NOWにこの項目がありませんでした。',
            'updated_at': '2026-11-29T10:00:00Z',
            'reason': {'code': 'item-missing'},
          }),
        }),
      );
      final missed = missing.intake.firstWhere((i) => i.id == saved.requestId);
      expect(missed.detail, contains('一覧に見当たりませんでした'));
      expect(missed.detail, contains('プロジェクトは作成していません'));
      expect(
        refused.projectCreationTaking(refused.unassignedOwnActions.single),
        isNull,
      );
      expect(refused.pendingProjectCreations, isEmpty);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('作成の依頼は、対応した本体へ、今の一覧にある未解決の行だけを添えて送る', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final files = await withOwnAction(access, '引っ越しの準備を進める');
    final a = MemoryUIAccess()..current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final own = c.repository!.unassignedOwnActions.single;
    NewProjectRequest request({ActionSource? from, String op = createOp}) =>
        NewProjectRequest(
          operationId: op,
          projectId: newProjectId(),
          title: '引っ越し',
          firstAction: '見積もりを頼む',
          actionFrom: from ?? sourceOf(own),
        );
    // 一覧にない行（キーが違う・文面が違う）は添えない。
    await expectLater(
      c.requestProjectCreate(
        request(
          from: ActionSource(
            inputId: own.inputId,
            text: own.text,
            key: 'f' * 64,
          ),
        ),
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      c.requestProjectCreate(
        request(
          from: ActionSource(
            inputId: own.inputId,
            text: '別の文面',
            key: own.key,
          ),
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(a.requests, isEmpty);

    // 期日の依頼が反映待ちの行動と、片付けた行動は添えない（本体が断る依頼を作らない）。
    final service = CaptureService(access, location);
    final schedule = await service.saveItemSchedule(
      '73111111-2222-4333-8444-777777777777',
      unassignedScope,
      own,
      '2026-12-01',
      null,
    );
    final scheduling = {
      ...files,
      'Input/${schedule.requestId}.md': (await access.readRequest(
        location,
        schedule.requestId,
      ))!,
    };
    final resolved = await protocol(
      access,
      (await service.saveItemResolution(
        '74111111-2222-4333-8444-777777777777',
        unassignedScope,
        own,
        'resolve',
      )).requestId,
      (await writeFixture(access.directory, 'resolve-base', files)).path,
      'resolved',
    );
    for (final (state, message) in [
      (scheduling, '反映待ち'),
      (resolved, '片付けた行'),
    ]) {
      final x = MemoryUIAccess()..current = VaultSnapshot(state);
      final y = HubController(x, sampleLoader: () async => state);
      addTearDown(y.dispose);
      await y.useSample();
      await expectLater(
        y.requestProjectCreate(request()),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
      expect(x.requests, isEmpty);
    }

    // 対応前の本体には送らない（作成の依頼ごと断られるため）。
    final old = withoutFirstAction(files);
    final b = MemoryUIAccess()..current = VaultSnapshot(old);
    final d = HubController(b, sampleLoader: () async => old);
    addTearDown(d.dispose);
    await d.useSample();
    await expectLater(
      d.requestProjectCreate(request()),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('次の一手を足すことに対応していません'),
        ),
      ),
    );
    expect(b.requests, isEmpty);

    final saved = await c.requestProjectCreate(request());
    expect(saved.saved, isTrue);
    final raw = a.requests.values.single, meta = parseMarkdown(raw).meta;
    expect(meta['operation'], 'project-create');
    expect(meta['action_from_key'], own.key);
    // 作成を依頼した行は、反映されるまで、移す・別の作成に添える依頼を重ねない。
    final withRequest = {...files, 'Input/${meta['request_id']}.md': raw};
    a.current = VaultSnapshot(withRequest);
    await c.reload();
    c.pending = [];
    await expectLater(
      c.requestMoveAction(unassignedScope, own.key, projectId),
      throwsA(isA<StateError>()),
    );
    for (final refused in [
      () => c.requestItemResolution(unassignedScope, own.key, 'resolve'),
      () => c.requestItemSchedule(unassignedScope, own.key, '2026-12-01', null),
    ]) {
      await expectLater(
        refused(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('新しいプロジェクトの次の一手にする依頼'),
          ),
        ),
      );
    }
    await expectLater(
      c.requestProjectCreate(
        NewProjectRequest(
          operationId: '72111111-2222-4333-8444-777777777777',
          projectId: newProjectId(),
          title: '別の引っ越し',
          firstAction: '見積もりを頼む',
          actionFrom: sourceOf(own),
        ),
      ),
      throwsA(isA<StateError>()),
    );
    expect(a.requests, hasLength(1));
  });

  testWidgets(
    'プロジェクト未定の行動の「…」から「新しいプロジェクトにする」で、行を最初の次の一手にした作成を依頼する',
    (t) async {
      final files = (await t.runAsync(() async {
        final access = TempAccess();
        await access.init();
        try {
          return await withOwnAction(access, '引っ越しの準備を進める');
        } finally {
          await access.directory.delete(recursive: true);
        }
      }))!;
      final a = MemoryUIAccess(), c = await sample(t, a, files);
      final item = c.repository!.unassignedOwnActions.single,
          tag = item.key.substring(0, 12);
      // 今日の3つに選んでいた行動。
      await c.setToday(unassignedScope, item.key, true);
      await t.pumpAndSettle();
      expect(c.today.picked(item.key), isTrue);
      await openPage(t, 'next');
      await openNextRow(t, tag);
      await t.tap(find.byKey(Key('unassigned-more-$tag')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(Key('unassigned-new-project-$tag')));
      await t.pumpAndSettle();
      // 名前と最初の次の一手に、行の文面を入れておく。
      expect(find.byKey(const Key('project-create-from')), findsOneWidget);
      TextField field(String key) => t.widget<TextField>(find.byKey(Key(key)));
      expect(field('project-create-title').controller!.text, item.text);
      expect(field('project-create-action').controller!.text, item.text);
      await t.enterText(find.byKey(const Key('project-create-title')), '引っ越し');
      // 次の一手を空にすると、行を引き継げないので送らない。
      await t.enterText(find.byKey(const Key('project-create-action')), '');
      await t.ensureVisible(find.byKey(const Key('project-create-submit')));
      await t.tap(find.byKey(const Key('project-create-submit')));
      await t.pumpAndSettle();
      expect(find.textContaining('次の一手の文面を入力してください'), findsOneWidget);
      expect(a.requests, isEmpty);
      await t.enterText(
        find.byKey(const Key('project-create-action')),
        '引っ越し業者に見積もりを頼む',
      );
      await t.tap(find.byKey(const Key('project-create-submit')));
      await t.pumpAndSettle();
      expect(find.text('この端末に作成の依頼を保存しました'), findsOneWidget);
      final request = a.requests.values.single,
          meta = parseMarkdown(request).meta;
      expect(meta['operation'], 'project-create');
      expect(meta['title'], '引っ越し');
      expect(meta['action_text'], '引っ越し業者に見積もりを頼む');
      expect(meta['action_from_input'], item.inputId);
      expect(meta['action_from_text'], item.text);
      expect(meta['action_from_key'], item.key);
      // 端末の「戻る」で閉じても、保存した依頼として扱う。今日の3つには、選んだままにする（引き継いだ先の行に当たる）。
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('project-create-from')), findsNothing);
      expect(c.today.picked(item.key), isTrue);
      // 反映待ちの間は、元の行に操作の代わりに知らせを出す。
      a.current = VaultSnapshot({
        ...files,
        'Input/${meta['request_id']}.md': request,
      });
      await c.reload();
      await t.pumpAndSettle();
      expect(find.byKey(Key('next-row-$tag')), findsOneWidget);
      expect(find.byKey(Key('unassigned-creating-$tag')), findsOneWidget);
      expect(find.textContaining('新しいプロジェクト「引っ越し」の次の一手にします'), findsWidgets);
      expect(find.byKey(Key('unassigned-more-$tag')), findsNothing);
      expect(find.byKey(Key('unassigned-resolve-$tag')), findsNothing);
      // 今日の3つに選んだままの行にも、完了の操作を出さない。
      await openPage(t, 'home');
      final today = find.byKey(Key('today-row-$tag'));
      expect(
        find.descendant(
          of: today,
          matching: find.textContaining('新しいプロジェクト「引っ越し」の次の一手にします'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(Key('unassigned-resolve-$tag')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('AIが読み取った行の「…」にも出し、対応前の本体では出さない', (t) async {
    final a = MemoryUIAccess(), c = await sample(t, a, inboxFiles());
    await openPage(t, 'next');
    final repo = c.repository!,
        memo = repo.unassignedMemos.firstWhere((m) => m.suggestions.isNotEmpty),
        row = repo.unassignedRow(memo.inputId, memo.suggestions.first)!,
        tag = row.key.substring(0, 12);
    await openCandidates(t);
    await openNextRow(t, tag);
    await t.tap(find.byKey(Key('unassigned-more-$tag')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('unassigned-new-project-$tag')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('project-create-from')), findsOneWidget);
    expect(
      t
          .widget<TextField>(find.byKey(const Key('project-create-action')))
          .controller!
          .text,
      row.text,
    );
    await t.tap(find.text('フォームを閉じる'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);

    // 対応前の本体では、作成と一緒に行を引き継げないので、操作を出さない。
    final old = withoutFirstAction(inboxFiles());
    a.current = VaultSnapshot(old);
    await c.reload();
    await t.pumpAndSettle();
    expect(c.repository!.intakeFeatures.projectFirstAction, isFalse);
    expect(find.byKey(Key('unassigned-take-$tag')), findsOneWidget);
    // 開いたままの「ほかの操作」の中からも、なくなる。
    expect(find.byKey(const Key('pane-more-choices')), findsOneWidget);
    expect(find.byKey(Key('unassigned-new-project-$tag')), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('「新しいプロジェクト」でも、対応した本体なら最初の次の一手を書ける', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, inboxFiles(), size: const Size(1280, 2400));
    await openPage(t, 'projects');
    await tapShown(t, find.byKey(const Key('new-project')));
    await t.pumpAndSettle();
    expect(find.text('新しいプロジェクト'), findsWidgets);
    expect(find.byKey(const Key('project-create-from')), findsNothing);
    await t.enterText(find.byKey(const Key('project-create-title')), '架空の読書会');
    await t.enterText(
      find.byKey(const Key('project-create-action')),
      '課題の本を決める',
    );
    await t.ensureVisible(find.byKey(const Key('project-create-submit')));
    await t.tap(find.byKey(const Key('project-create-submit')));
    await t.pumpAndSettle();
    final meta = parseMarkdown(a.requests.values.single).meta;
    expect(meta['title'], '架空の読書会');
    expect(meta['action_text'], '課題の本を決める');
    expect(meta.containsKey('action_from_input'), isFalse);
    expect(t.takeException(), isNull);
  });
}
