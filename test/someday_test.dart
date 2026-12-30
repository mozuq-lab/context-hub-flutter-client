import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/home_widget.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'idea_links_test.dart' show runNode;
import 'nav_helpers.dart';
import 'package:context_hub_client/core/confirm_list.dart';
import 'unassigned_actions_test.dart' show fixturePath;
import 'unassigned_records_test.dart' show writeFixture;
import 'waiting_test.dart' show withWaiting;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'recurring_ask_preferences_test.dart' show openMore;

const ideaId = 'IDEA-01M2DSFVQMH65989604KSVE1PV';

/// 対応表から「いつかやる」の依頼を外す（対応前の本体）。
Map<String, String> withoutSomeday(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != 'item-someday' && o != 'someday-review') o,
  ];
  features.remove('someday_review_days');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// 本体が書く形で、項目一覧の項目を「いつかやる」へ移し、一覧に載せる。
Map<String, String> withSomeday(
  Map<String, String> files,
  int index, {
  String since = '2026-09-01',
  String? reviewed,
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['someday'] = {
    'id': 'SMD-${'0' * 24}${index.toString().padLeft(2, '0')}',
    'since': since,
    'reviewed': reviewed ?? since,
  };
  final list = {
    'schema_version': 1,
    'generated_at': '2026-11-02T00:00:00.000Z',
    'review_days': 30,
    'entries': [
      {
        'kind': 'item',
        'scope': projectId,
        'title': 'AI Context Hub',
        'item_key': item['key'],
        'section': item['section'],
        'label': item['label'],
        'text': item['text'],
        'since': since,
        'reviewed': reviewed ?? since,
      },
    ],
  };
  return {
    ...files,
    path: jsonEncode(items),
    '90_system/someday.json': jsonEncode(list),
  };
}

/// アイデアをしまう操作に対応する前の本体が書いた形にする（対応表の`idea_close`と、一覧の`closed_ideas`がない）。
Map<String, String> withoutIdeaClose(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map..remove('idea_close');
  final list = jsonDecode(files['90_system/someday.json']!) as Map..remove('closed_ideas');
  return {
    ...files,
    intakeFeaturesPath: jsonEncode(features),
    '90_system/someday.json': jsonEncode(list),
  };
}

/// しまったアイデアのあるVaultにする（対応表の`idea_close`と、一覧の`closed_ideas`）。
/// [closed]は、しまったアイデアのID → (判断, しまった日)。
Map<String, String> withIdeaClose(
  Map<String, String> files, {
  Map<String, (String, String)> closed = const {},
}) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['idea_close'] = true;
  final list = jsonDecode(files['90_system/someday.json']!) as Map<String, dynamic>;
  list['closed_ideas'] = [
    for (final e in closed.entries)
      {'idea_id': e.key, 'action': e.value.$1, 'on': e.value.$2},
  ];
  return {
    ...files,
    intakeFeaturesPath: jsonEncode(features),
    '90_system/someday.json': jsonEncode(list),
  };
}

void main() {
  // プロジェクト未定の行動を本体で「いつかやる」へ移したVault（画面のテストで使う）。
  late Map<String, String> unassignedSomeday;
  setUpAll(() async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location), today = hubToday();
      final added = await service.saveAction('e1111111-2222-4333-8444-666666666666', unassignedScope, '物置の棚を作る');
      final files = await protocol(access, added.requestId, fixturePath, 'add');
      final item = HubRepository(VaultSnapshot(files)).unassignedOwnActions.single;
      final moved = await service.saveItemSomeday('e2111111-2222-4333-8444-666666666666', unassignedScope, item, (since: today, reviewed: today));
      unassignedSomeday = await protocol(access, moved.requestId, await writeFixture(access, files), 'someday');
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('項目一覧の「いつかやる」を読み、次の一手の件数・ウィジェットから外し、見直していない行を数える', () {
    final plain = HubRepository(fixture());
    expect(plain.intakeFeatures.someday, isTrue);
    expect(plain.intakeFeatures.somedayReviewDays, 30);
    expect(plain.somedayEntries, isEmpty);
    expect(plain.somedayGeneratedAt, isNotNull);
    final old = HubRepository(fixture(withoutSomeday(fixtureFiles())));
    expect(old.intakeFeatures.someday, isFalse);
    expect(old.intakeFeatures.somedayReviewDays, somedayReviewDaysDefault);

    final repo = HubRepository(fixture(withSomeday(fixtureFiles(), 0)));
    expect(repo.warnings, isEmpty);
    final project = repo.projects[projectId]!, item = project.nowItems.first;
    expect((item.someday, item.waiting, item.somedaySince), (true, false, '2026-09-01'));
    expect(project.nextCount, 0);
    expect(project.activeEntries('next'), isEmpty);
    final entry = repo.somedayEntries.single;
    expect((entry.kind, entry.id, entry.place), ('item', item.key, 'AI Context Hub'));
    expect(entry.days('2026-10-01'), 30);
    expect(repo.staleSomedayEntries('2026-09-30'), isEmpty);
    expect(repo.staleSomedayEntries('2026-10-01'), hasLength(1));
    final content = homeWidgetContent(repo, confirm: 0, settings: const HomeWidgetSettings(showText: true));
    expect(content['counts'], startsWith('次の一手 0件'));
    expect(content['lines'], isEmpty);
    // 今日の3つに選んでいた項目も、移した後は持ち越さない。
    final pick = TodayPick(projectId, item.key, item.text);
    expect(todayOpen(plain, pick), isTrue);
    expect(todayOpen(repo, pick), isFalse);
    // 連絡待ちの印と重なった項目は「いつかやる」として扱う（本体は重ねて付けない）。
    final both = HubRepository(fixture(withWaiting(withSomeday(fixtureFiles(), 0), 0)));
    expect(both.projects[projectId]!.nowItems.first.waiting, isFalse);
    // 壊れた一覧は使わず、警告を出す。
    final broken = HubRepository(
      fixture({...fixtureFiles(), '90_system/someday.json': '{"schema_version":1}'}),
    );
    expect(broken.somedayEntries, isEmpty);
    expect(broken.warnings, isNotEmpty);
  });

  test('Dartの「いつかやる」の依頼を本体が受理し、移す・見直す・戻すが項目一覧と一覧に反映される', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      var files = fixtureFiles();
      var repo = HubRepository(fixture(files));
      final item = repo.projects[projectId]!.nowItems.first, today = hubToday();
      // 移していない項目は戻せず、移した日より前の見直しは送らない。
      await expectLater(
        service.saveItemSomeday('b1111111-2222-4333-8444-555555555555', projectId, item, null),
        throwsFormatException,
      );
      await expectLater(
        service.saveItemSomeday('b1111111-2222-4333-8444-555555555555', projectId, item, (since: today, reviewed: '2026-01-01')),
        throwsFormatException,
      );
      final moved = await service.saveItemSomeday(
        'b1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        (since: today, reviewed: today),
      );
      final raw = (await access.readRequest(location, moved.requestId))!;
      expect(parseMarkdown(raw).meta, allOf(containsPair('operation', 'item-someday'), containsPair('someday', {'since': today})));
      final pending = HubRepository(fixture({...files, 'Input/${moved.requestId}.md': raw}));
      expect(pending.warnings, isEmpty);
      expect(pending.somedayRequestIdFor(item.key), moved.requestId);
      expect(pending.intake.firstWhere((i) => i.id == moved.requestId).title, contains('「いつかやる」'));

      files = await protocol(access, moved.requestId, 'assets/sample.json', 'move');
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      final now = repo.projects[projectId]!.nowItems.firstWhere((i) => i.key == item.key);
      expect((now.someday, now.somedaySince, now.somedayReviewed), (true, today, today));
      expect(repo.somedayRequestIdFor(item.key), isNull);
      expect(repo.latestSomedayIdFor(item.key), startsWith('SMD-'));
      expect(repo.projects[projectId]!.nextCount, 0);
      expect(repo.somedayEntries.single.id, item.key);
      // NOWの行は項目に結び付いたまま、行末に「いつかやる」が付く。
      final line = repo.projects[projectId]!.sections['next']!.single;
      expect(line.itemKey, item.key);
      expect(line.text, contains('いつかやる'));

      // 戻すと元の欄へ戻り、一覧から外れる。
      final back = await service.saveItemSomeday('b2111111-2222-4333-8444-555555555555', projectId, now, null);
      files = await protocol(access, back.requestId, await writeFixture(access, files), 'back');
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.projects[projectId]!.nowItems.firstWhere((i) => i.key == item.key).someday, isFalse);
      expect(repo.projects[projectId]!.nextCount, 1);
      expect(repo.somedayEntries, isEmpty);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('アイデアを置く・やめる依頼を本体が受理し、一覧の書き直しで反映を確かめる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location), today = hubToday();
      expect(HubRepository(fixture()).ideaRecord(ideaId), isNotNull);
      await expectLater(
        service.saveSomedayReview('c1111111-2222-4333-8444-555555555555', 'project', projectId, 'drop', today),
        throwsFormatException,
      );
      final added = await service.saveSomedayReview('c1111111-2222-4333-8444-555555555555', 'idea', ideaId, 'add', today);
      final raw = (await access.readRequest(location, added.requestId))!;
      final pending = HubRepository(fixture({...fixtureFiles(), 'Input/${added.requestId}.md': raw}));
      expect(pending.warnings, isEmpty);
      expect(pending.somedayReviewRequestIdFor('idea', ideaId), added.requestId);
      var files = await protocol(access, added.requestId, 'assets/sample.json', 'idea-add');
      var repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.somedayReviewRequestIdFor('idea', ideaId), isNull);
      expect(repo.somedayIdea(ideaId), isTrue);
      expect(repo.somedayEntries.single.kind, 'idea');

      final dropped = await service.saveSomedayReview('c2111111-2222-4333-8444-555555555555', 'idea', ideaId, 'drop', today);
      files = await protocol(access, dropped.requestId, await writeFixture(access, files), 'idea-drop');
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.somedayIdea(ideaId), isFalse);
      expect(repo.somedayEntries, isEmpty);
      // やめたアイデアは、しまったアイデアとしてアイデアの一覧から外れる。
      expect(repo.closedIdeas[ideaId]?.action, 'drop');
      expect(repo.ideas.any((r) => r.sourceId == ideaId), isFalse);
      expect(repo.closedIdeaRecords.single.sourceId, ideaId);

      // 戻すと一覧へ戻り（「いつかやる」には置かない）、置いていないアイデアをそのまましまえる。
      final reopened = await service.saveSomedayReview('c3111111-2222-4333-8444-555555555555', 'idea', ideaId, 'reopen', today);
      files = await protocol(access, reopened.requestId, await writeFixture(access, files), 'idea-reopen');
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect((repo.closedIdea(ideaId), repo.somedayIdea(ideaId)), (false, false));
      expect(repo.ideas.any((r) => r.sourceId == ideaId), isTrue);
      expect(repo.somedayReviewRequestIdFor('idea', ideaId), isNull);
      final closed = await service.saveSomedayReview('c4111111-2222-4333-8444-555555555555', 'idea', ideaId, 'start', today);
      files = await protocol(access, closed.requestId, await writeFixture(access, files), 'idea-close');
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.closedIdeas[ideaId]?.action, 'start');
      expect(repo.somedayReviewRequestIdFor('idea', ideaId), isNull);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('プロジェクト未定の行動も移せて、行動の件数から外れる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location), today = hubToday();
      final added = await service.saveAction('d1111111-2222-4333-8444-666666666666', unassignedScope, '庭の物置を片付ける');
      var files = await protocol(access, added.requestId, fixturePath, 'add');
      var repo = HubRepository(VaultSnapshot(files));
      final item = repo.unassignedOwnActions.single;
      final moved = await service.saveItemSomeday('d2111111-2222-4333-8444-666666666666', unassignedScope, item, (since: today, reviewed: today));
      files = await protocol(access, moved.requestId, await writeFixture(access, files), 'someday');
      repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.unassignedOwnActions, isEmpty);
      expect(repo.unassignedActionCount, 0);
      final entry = repo.somedayEntries.single;
      expect((entry.kind, entry.scope, entry.id), ('item', unassignedScope, item.key));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応していない本体・連絡待ちの項目・今日見直した項目には依頼しない', () async {
    final files = withoutSomeday(fixtureFiles());
    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final key = c.repository!.projects[projectId]!.nowItems.first.key;
    await expectLater(c.requestItemSomeday(projectId, key, 'move'), throwsA(isA<StateError>()));
    await expectLater(c.requestSomedayReview('idea', ideaId, 'add'), throwsA(isA<StateError>()));
    expect(() => c.requestSomedayReview('project', projectId, 'drop'), throwsA(isA<StateError>()));

    final waiting = withWaiting(fixtureFiles(), 0);
    final b = MemoryUIAccess()..current = fixture(waiting);
    final d = HubController(b, sampleLoader: () async => waiting);
    addTearDown(d.dispose);
    await d.useSample();
    await expectLater(d.requestItemSomeday(projectId, key, 'move'), throwsA(isA<StateError>()));
    // 移していない項目は見直せず、戻せない。進行中のプロジェクトは見直さない。
    await expectLater(d.requestItemSomeday(projectId, key, 'back'), throwsA(isA<StateError>()));
    await expectLater(d.requestSomedayReview('project', projectId, 'keep'), throwsA(isA<StateError>()));

    final today = hubToday(), moved = withSomeday(fixtureFiles(), 0, since: today);
    final e = MemoryUIAccess()..current = fixture(moved);
    final f = HubController(e, sampleLoader: () async => moved);
    addTearDown(f.dispose);
    await f.useSample();
    await expectLater(f.requestItemSomeday(projectId, key, 'keep'), throwsA(isA<StateError>()));
    await expectLater(f.requestItemSomeday(projectId, key, 'move'), throwsA(isA<StateError>()));
    // 「いつかやる」の項目には連絡待ちの印を付けない。
    await expectLater(f.requestItemWait(projectId, key, since: today), throwsA(isA<StateError>()));
    expect(a.requests, isEmpty);
    expect(b.requests, isEmpty);
    expect(e.requests, isEmpty);
  });

  testWidgets('項目の「…」から「いつかやる」へ移し、「いつかやる」の画面と「確認」で見直して戻せる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = fixtureFiles();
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
    final item = c.repository!.projects[projectId]!.nowItems.first,
        short = item.key.substring(0, 12);
    await openMore(tester, short);
    await tester.tap(find.byKey(Key('someday-$short')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移す').last);
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-someday');
    expect(request['item_key'], item.key);
    expect(request['someday'], {'since': hubToday()});

    // 依頼が同期されて反映待ちの間は、操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.text('「いつかやる」を依頼済み（反映待ち）'), findsOneWidget);
    await openMore(tester, short);
    expect(find.byKey(Key('someday-$short')), findsNothing);
    expect(find.byKey(Key('wait-$short')), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // 反映後は次の一手から外れ、「次の一手」のいちばん下に件数が出る。30日以上見直していなければ、「確認」でも聞く。
    access.current = fixture(withSomeday(files, 0));
    await c.reload();
    await tester.pumpAndSettle();
    await openPage(tester, 'next');
    expect(nextCount(tester), '0件');
    expect(find.byKey(const Key('next-someday')), findsOneWidget);
    expect(
      ConfirmGroups(c.repository!, now: DateTime.now()).someday.single.id,
      item.key,
    );
    await openPage(tester, 'someday');
    expect(find.textContaining('30日以上見直していないもの: 1件'), findsOneWidget);
    final tag = digest(c.repository!.somedayEntries.single.ref).substring(0, 12);
    expect(find.byKey(Key('someday-$tag')), findsOneWidget);
    expect(find.textContaining('移した日 2026-09-01'), findsOneWidget);

    // このまま置く: 見直した日だけを今日にする。
    await tester.tap(find.byKey(Key('someday-keep-$tag')));
    await tester.pumpAndSettle();
    final keep = parseMarkdown(access.requests.values.last).meta;
    expect(keep['operation'], 'item-someday');
    expect(keep['someday'], {'since': '2026-09-01', 'reviewed': hubToday()});

    // いまやる: 元の欄へ戻す（見直しが反映待ちの間は操作を出さないため、反映後の状態で試す）。
    access.current = fixture(withSomeday(files, 0, reviewed: '2026-10-01'));
    await c.reload();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('someday-start-$tag')));
    await tester.pumpAndSettle();
    final back = parseMarkdown(access.requests.values.last).meta;
    expect((back['operation'], back['someday']), ('item-someday', null));
  });

  testWidgets('アイデアの画面から「いつかやる」に置ける', (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = fixtureFiles();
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
    await openPage(tester, 'ideas');
    await tester.tap(find.text(c.repository!.ideaRecord(ideaId)!.title).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('idea-someday')));
    await tester.tap(find.byKey(const Key('idea-someday')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('idea-someday-confirm')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(
      (request['operation'], request['target'], request['target_id'], request['action']),
      ('someday-review', 'idea', ideaId, 'add'),
    );
  });

  test('しまったアイデアを含む組は似ているアイデアの候補に出さず、しまったアイデアはしまった日の新しい順に並べる', () async {
    // 本体が作った、似ているアイデアの組があるVault。
    final dir = await Directory.systemTemp.createTemp('ctx-closed-ideas-');
    addTearDown(() => dir.delete(recursive: true));
    final prepared = await runNode(['prepare'], dir);
    final open = HubRepository(VaultSnapshot(prepared)), pair = open.ideaCandidates.single;
    final a = pair.a, b = pair.b;
    expect(open.similarIdeas(a).single.other(a), b);
    expect(open.similarIdeas(b).single.other(b), a);
    // 片方だけしまうと、残ったアイデアの側にも候補を出さない。
    final half = HubRepository(VaultSnapshot(withIdeaClose(prepared, closed: {a: ('drop', '2026-11-18')})));
    expect(half.warnings, isEmpty);
    expect(half.similarIdeas(a), isEmpty);
    expect(half.similarIdeas(b), isEmpty);
    expect(half.ideas.map((r) => r.sourceId), allOf(contains(b), isNot(contains(a))));
    // 先にしまったaより、後でしまったbを上に並べる（アイデアの一覧の並びとは別）。
    for (final days in [('2026-11-18', '2026-11-20'), ('2026-11-20', '2026-11-18')]) {
      final both = HubRepository(
        VaultSnapshot(withIdeaClose(prepared, closed: {a: ('drop', days.$1), b: ('start', days.$2)})),
      );
      expect(
        both.closedIdeaRecords.map((r) => r.sourceId),
        days.$1.compareTo(days.$2) < 0 ? [b, a] : [a, b],
      );
      expect(both.ideas.map((r) => r.sourceId), allOf(isNot(contains(a)), isNot(contains(b))));
    }
  });

  test('しまったアイデアの一覧は、形の合わない行を読み飛ばし、対応前の本体のVaultも読める', () {
    // 対応する前の本体のVaultも、今までどおり読める。
    final plain = HubRepository(fixture(withoutIdeaClose(fixtureFiles())));
    expect(plain.warnings, isEmpty);
    expect(plain.intakeFeatures.ideaClose, isFalse);
    expect(plain.closedIdeas, isEmpty);
    // 固定参照の本体は対応を書き出している。
    expect(HubRepository(fixture()).intakeFeatures.ideaClose, isTrue);
    final all = plain.ideas.map((r) => r.sourceId).toList();
    expect(all, contains(ideaId));
    expect(plain.closedIdeaRecords, isEmpty);

    final files = withIdeaClose(fixtureFiles(), closed: {ideaId: ('drop', '2026-11-20')});
    // 形の合わない行と、知らない判断の行は読み飛ばす（一覧は捨てない）。
    final list = jsonDecode(files['90_system/someday.json']!) as Map<String, dynamic>;
    (list['closed_ideas'] as List).addAll([
      {'idea_id': 'IDEA-x', 'action': 'drop', 'on': '2026-11-20'},
      {'idea_id': ideaId.replaceFirst('01M', '01N'), 'action': 'archive', 'on': '2026-11-20'},
      'broken',
    ]);
    final repo = HubRepository(fixture({...files, '90_system/someday.json': jsonEncode(list)}));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.ideaClose, isTrue);
    expect(repo.closedIdeas.keys, [ideaId]);
    expect(repo.closedIdea(ideaId), isTrue);
    expect(repo.ideas.map((r) => r.sourceId), all.where((id) => id != ideaId));
    expect(repo.closedIdeaRecords.map((r) => r.sourceId), [ideaId]);
    // 記録そのものは残り、検索では見つかる。
    expect(repo.ideaRecord(ideaId), isNotNull);
    expect(repo.similarIdeas(ideaId), isEmpty);
    for (final c in repo.ideaCandidates) {
      if (c.has(ideaId)) expect(repo.similarIdeas(c.other(ideaId)).contains(c), isFalse);
    }
    // 対応表にidea_closeのない本体では、しまう操作を出さない（一覧の欄があれば表示には使う）。
    final old = jsonDecode(files[intakeFeaturesPath]!) as Map..remove('idea_close');
    expect(HubRepository(fixture({...files, intakeFeaturesPath: jsonEncode(old)})).intakeFeatures.ideaClose, isFalse);
  });

  test('アイデアをしまう・戻す依頼は、対応する本体と今の状態に合うときだけ保存する', () async {
    Future<(HubController, MemoryUIAccess)> open(Map<String, String> files) async {
      final access = MemoryUIAccess()..current = fixture(files);
      final c = HubController(access, sampleLoader: () async => files);
      addTearDown(c.dispose);
      await c.useSample();
      return (c, access);
    }

    // 対応前の本体: 「いつかやる」に置いていないアイデアはしまえず、戻す依頼も出さない。
    final (old, oldAccess) = await open(withoutIdeaClose(fixtureFiles()));
    await expectLater(old.requestSomedayReview('idea', ideaId, 'drop'), throwsA(isA<StateError>()));
    await expectLater(old.requestSomedayReview('idea', ideaId, 'reopen'), throwsA(isA<StateError>()));
    expect(oldAccess.requests, isEmpty);

    // 対応する本体: 置いていないアイデアをそのまましまえる。しまっていないアイデアは戻せない。
    final (c, access) = await open(withIdeaClose(fixtureFiles()));
    await expectLater(c.requestSomedayReview('idea', ideaId, 'reopen'), throwsA(isA<StateError>()));
    expect((await c.requestSomedayReview('idea', ideaId, 'drop')).saved, isTrue);
    final drop = parseMarkdown(access.requests.values.single).meta;
    expect(
      (drop['operation'], drop['target'], drop['target_id'], drop['action'], drop['on']),
      ('someday-review', 'idea', ideaId, 'drop', hubToday()),
    );

    // しまったアイデアは、戻さずに「いつかやる」に置き直すこともできる（本体は、置くとしまったアイデアから外す）。
    final (e, addAccess) = await open(withIdeaClose(fixtureFiles(), closed: {ideaId: ('drop', '2026-11-20')}));
    expect((await e.requestSomedayReview('idea', ideaId, 'add')).saved, isTrue);
    expect(parseMarkdown(addAccess.requests.values.single).meta['action'], 'add');

    // しまったアイデア: もう一度しまえず、見直せず、戻せる。
    final (d, closedAccess) = await open(withIdeaClose(fixtureFiles(), closed: {ideaId: ('drop', '2026-11-20')}));
    await expectLater(d.requestSomedayReview('idea', ideaId, 'drop'), throwsA(isA<StateError>()));
    await expectLater(d.requestSomedayReview('idea', ideaId, 'start'), throwsA(isA<StateError>()));
    await expectLater(d.requestSomedayReview('idea', ideaId, 'keep'), throwsA(isA<StateError>()));
    expect((await d.requestSomedayReview('idea', ideaId, 'reopen')).saved, isTrue);
    expect(parseMarkdown(closedAccess.requests.values.single).meta['action'], 'reopen');
  });

  testWidgets('アイデアの画面からしまい、しまったアイデアの欄から一覧へ戻せる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withIdeaClose(fixtureFiles());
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
    await openPage(tester, 'ideas');
    final title = c.repository!.ideaRecord(ideaId)!.title;
    expect(find.byKey(const Key('closed-ideas-toggle')), findsNothing);
    await tester.tap(find.text(title).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('idea-close')));
    await tester.tap(find.byKey(const Key('idea-close')));
    await tester.pumpAndSettle();
    expect(find.textContaining('検索では見つかります'), findsOneWidget);
    await tester.tap(find.byKey(const Key('idea-close-confirm')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(
      (request['operation'], request['target'], request['target_id'], request['action']),
      ('someday-review', 'idea', ideaId, 'drop'),
    );

    // 依頼が同期されて反映待ちの間は、操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.text('このアイデアへの依頼を保存済み（反映待ち）'), findsOneWidget);
    expect(find.byKey(const Key('idea-close')), findsNothing);
    expect(find.byKey(const Key('idea-someday')), findsNothing);

    // 反映後は一覧から外れ、末尾の「しまったアイデア」に並ぶ。
    final closed = withIdeaClose(fixtureFiles(), closed: {ideaId: ('drop', hubToday())});
    access.current = fixture(closed);
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('idea-closed')), findsOneWidget);
    expect(find.byKey(const Key('idea-someday')), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text(title), findsNothing);
    expect(find.text('しまったアイデア（1件）'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('closed-ideas-toggle')));
    await tester.tap(find.byKey(const Key('closed-ideas-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('しまった（${hubToday()}）'), findsOneWidget);
    await tester.ensureVisible(find.text(title).first);
    await tester.tap(find.text(title).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('idea-reopen')));
    await tester.tap(find.byKey(const Key('idea-reopen')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('idea-close-confirm')));
    await tester.pumpAndSettle();
    final reopen = parseMarkdown(access.requests.values.last).meta;
    expect((reopen['target_id'], reopen['action']), (ideaId, 'reopen'));
  });

  testWidgets('プロジェクト未定の行動も「いつかやる」の画面から戻せる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = unassignedSomeday;
    access.current = VaultSnapshot(files);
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
    await openPage(tester, 'someday');
    final entry = c.repository!.somedayEntries.single,
        tag = digest(entry.ref).substring(0, 12);
    expect(entry.scope, unassignedScope);
    // 自分で足した行の頭に本体が付ける「本人が追加: 」は、画面には出さない。
    expect(entry.label, actionLabel);
    expect(find.text('物置の棚を作る'), findsOneWidget);
    expect(find.textContaining(actionLabel), findsNothing);
    // 今日移したので「このまま置く」は押せない。「いまやる」「もうやらない」は出る。
    expect(tester.widget<TextButton>(find.byKey(Key('someday-keep-$tag'))).onPressed, isNull);
    // 題が「もうやらない」の確かめでは、閉じるほうを「戻る」にして紛れないようにする。
    await c.setConfirmComplete(true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('someday-drop-$tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-action')), findsOneWidget);
    await tester.tap(find.text('戻る'));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    await c.setConfirmComplete(false);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('someday-start-$tag')));
    await tester.pumpAndSettle();
    final back = parseMarkdown(access.requests.values.single).meta;
    expect((back['operation'], back['project_id'], back['item_key'], back['someday']), ('item-someday', unassignedScope, entry.id, null));
  });
}
