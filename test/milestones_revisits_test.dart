import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart' show digest;
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/views.dart' show RecordView;

import 'bundle_test.dart' show withCorrection;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';

import 'package:context_hub_client/ui/look/buttons.dart';

import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'recurring_ask_preferences_test.dart' show openMore;

/// ULIDの文字だけを使う、末尾が[n]のID。
String ulidId(String prefix, int n) =>
    '$prefix-01KB${n.toString().padLeft(22, '0')}';

/// 本体が書く形の、節目の並びの記録を足す。
Map<String, String> withMilestones(
  Map<String, String> files,
  List<Map<String, Object?>> milestones, {
  int n = 1,
  String project = projectId,
  String? base,
}) {
  final id = ulidId('PMS', n);
  return {
    ...files,
    '90_system/project-milestones/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'project_id': project,
      'milestones': milestones,
      'base': base,
      'source': 'cli',
      'changed_at': '2026-12-01T00:00:00.000Z',
    }),
  };
}

/// 本体が書く形で、項目一覧の[index]番目の項目を節目[milestone]に振り分ける。
Map<String, String> withItemMilestone(
  Map<String, String> files,
  int index,
  String milestone, {
  bool resolved = false,
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['milestone'] = {'id': ulidId('IMS', index), 'milestone': milestone};
  return {...files, path: jsonEncode(items)};
}

/// 本体が書く形の、読み返しの予約の記録を足す。
Map<String, String> withRevisit(
  Map<String, String> files, {
  required int n,
  String input = inputId,
  String? on,
  String? note,
  String? reason,
  String decidedAt = '2026-12-01T00:00:00.000Z',
}) {
  final id = ulidId('RRV', n);
  return {
    ...files,
    '90_system/record-revisits/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'input_id': input,
      'on': on,
      'note': ?note,
      'reason': ?reason,
      'decided_at': decidedAt,
      'source': 'cli',
      'created_at': decidedAt,
    }),
  };
}

/// 対応表から[operations]を外す（対応前の本体）。
Map<String, String> withoutOperations(
  Map<String, String> files,
  List<String> operations,
) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (!operations.contains(o)) o,
  ];
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

final ms1 = ulidId('MS', 1), ms2 = ulidId('MS', 2), ms3 = ulidId('MS', 3);

/// 越えた節目1つ・今の節目・その次の、3つの並び。
Map<String, String> threeMilestones([Map<String, String>? files]) =>
    withMilestones(files ?? fixtureFiles(), [
      {'id': ms1, 'title': '試作', 'passed_on': '2026-11-20', 'note': '動いた'},
      {'id': ms2, 'title': 'β版を配る', 'target': '2026-12-20'},
      {'id': ms3, 'title': '公開'},
    ]);

void main() {
  test('節目の並びを読み、新しい記録を今の並びとし、今の節目までの残りを本体と同じ言い方で示す', () {
    final plain = HubRepository(fixture());
    expect(plain.intakeFeatures.milestones, isTrue);
    expect(plain.intakeFeatures.itemMilestones, isTrue);
    expect(plain.intakeFeatures.milestoneLimits, (
      max: 6,
      titleMaxChars: 40,
      noteMaxChars: 80,
    ));
    expect(plain.milestonesOf(projectId), isNull);
    expect(
      HubRepository(
        fixture(withoutOperations(fixtureFiles(), ['project-milestones'])),
      ).intakeFeatures.milestones,
      isFalse,
    );

    // 古い記録の後に新しい記録を置くと、新しい記録が効く。
    final files = withMilestones(threeMilestones(), [
      {'id': ms1, 'title': '試作'},
    ], n: 0);
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    final list = repo.milestonesOf(projectId)!;
    expect(list.recordId, ulidId('PMS', 1));
    expect(list.milestones.map((m) => m.title), ['試作', 'β版を配る', '公開']);
    expect(list.current!.id, ms2);
    final summary = repo.milestoneSummaryOf(projectId, '2026-12-11')!;
    expect(summary.label, '節目 2/3: β版を配る・残り0件・目標日まであと9日');
    expect(summary.ready, isFalse);

    // 今の節目に入れた項目を数える。片付けた項目は片付いたものとして数える。
    final assigned = withItemMilestone(
      withItemMilestone(files, 0, ms2),
      1,
      ms2,
    );
    final withItems = HubRepository(fixture(assigned));
    expect(withItems.warnings, isEmpty);
    final items = withItems.projects[projectId]!.nowItems;
    expect(items[0].milestoneId, ms2);
    expect(items[0].milestoneMarkId, ulidId('IMS', 0));
    expect(withItems.milestoneOfItem(projectId, items[0])!.title, 'β版を配る');
    expect(
      withItems.milestoneSummaryOf(projectId, '2026-12-21')!.label,
      '節目 2/3: β版を配る・残り2件・目標日を1日過ぎています',
    );

    // 形の合わない記録は注意に出し、使わない。
    final broken = withMilestones(fixtureFiles(), [
      {'id': ms1, 'title': '試作', 'note': '越えていないのにひとこと'},
    ]);
    final bad = HubRepository(fixture(broken));
    expect(bad.milestonesOf(projectId), isNull);
    expect(
      bad.problemPaths,
      contains('90_system/project-milestones/${ulidId('PMS', 1)}.json'),
    );
    // 項目一覧の節目の欄の形が違えば、壊れた一覧として扱う。
    final path = '90_system/now-items/$projectId.json',
        list2 = jsonDecode(fixtureFiles()[path]!) as Map<String, dynamic>;
    ((list2['items'] as List).first as Map)['milestone'] = {
      'id': ulidId('IMS', 0),
      'milestone': 'bad',
    };
    final badItems = HubRepository(
      fixture({...fixtureFiles(), path: jsonEncode(list2)}),
    );
    expect(badItems.projects[projectId]!.nowItems, isEmpty);
    expect(badItems.warnings, isNotEmpty);
  });

  test('読み返しの予約を読み、訂正からも元の記録の予約を引き、その日が来たものを古い順に並べる', () {
    final plain = HubRepository(fixture());
    expect(plain.intakeFeatures.revisits, isTrue);
    expect(plain.intakeFeatures.revisitLimits, (
      noteMaxChars: 80,
      homeLimit: 5,
      overdueDays: 7,
    ));
    expect(plain.revisitOf(inputId), isNull);

    var files = withRevisit(
      withCorrection(),
      n: 1,
      on: '2026-12-10',
      note: '条件を確かめる',
      decidedAt: '2026-12-01T03:00:00.000Z',
    );
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.revisitOf(inputId)!.on, '2026-12-10');
    // 訂正のIDからも、元の記録の予約を引く。
    expect(repo.revisitRootOf(correctionId), inputId);
    expect(repo.revisitOf(correctionId)!.note, '条件を確かめる');
    expect(repo.latestRevisitIdFor(correctionId), ulidId('RRV', 1));

    final early = repo.dueRevisits('2026-12-09');
    expect(early.due, isEmpty);
    expect((early.upcoming, early.missing), (1, 0));
    final due = repo.dueRevisits('2026-12-18');
    expect(due.due.single.revisit.inputId, inputId);
    expect(due.due.single.reservedOn, '2026-12-01');
    expect(due.due.single.overdueDays, 8);
    // 訂正があれば、題は最新の訂正のもの。
    expect(due.due.single.latest.sourceId, correctionId);

    // 読んだ記録が後に来ると、予約は外れる（判断した日時の順）。
    files = withRevisit(
      files,
      n: 0,
      reason: 'read',
      decidedAt: '2026-12-11T00:00:00.000Z',
    );
    final read = HubRepository(fixture(files));
    expect(read.revisitOf(inputId), isNull);
    expect(read.dueRevisits('2026-12-18').due, isEmpty);
    expect(read.latestRevisitIdFor(inputId), ulidId('RRV', 0));

    // 元の記録が届いていない予約は数だけ示す。形が合わない記録は注意に出す。
    final lost = HubRepository(
      fixture(
        withRevisit(
          withRevisit(
            fixtureFiles(),
            n: 2,
            input: 'IN-01KB0000000000000000000009',
            on: '2026-12-01',
          ),
          n: 3,
          on: '2026-12-01',
          reason: 'read',
        ),
      ),
    );
    expect(lost.dueRevisits('2026-12-18').missing, 1);
    expect(
      lost.problemPaths,
      contains('90_system/record-revisits/${ulidId('RRV', 3)}.json'),
    );
  });

  test('Dartの節目の依頼と振り分けの依頼を本体が受理し、並びと項目一覧に届き、経緯に残る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles();
      final service = CaptureService(access, location);
      // 同じ名前の節目・越えていない節目のひとことは送らない。
      await expectLater(
        service.saveProjectMilestones(
          'c1111111-2222-4333-8444-555555555555',
          projectId,
          null,
          const [
            Milestone(id: null, title: 'β版'),
            Milestone(id: null, title: 'Β版'),
          ],
        ),
        throwsFormatException,
      );
      await expectLater(
        service.saveProjectMilestones(
          'c1111111-2222-4333-8444-555555555555',
          projectId,
          null,
          const [Milestone(id: null, title: 'β版', note: 'まだ')],
        ),
        throwsFormatException,
      );
      final saved = await service.saveProjectMilestones(
        'c1111111-2222-4333-8444-555555555555',
        projectId,
        null,
        const [
          Milestone(id: null, title: '試作', passedOn: '2026-11-20', note: '動いた'),
          Milestone(id: null, title: 'β版を配る', target: '2026-12-20'),
        ],
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['operation'], 'project-milestones');
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.milestonesRequestIdFor(projectId), saved.requestId);
      expect(
        pending.intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('節目の依頼（2件）'),
      );
      final synced = await protocol(
        access,
        saved.requestId,
        await writeFixture(access, files),
        'milestones',
      );
      final repo = HubRepository(fixture(synced));
      expect(repo.warnings, isEmpty);
      expect(repo.milestonesRequestIdFor(projectId), isNull);
      expect(
        repo.intake.firstWhere((i) => i.id == saved.requestId).detail,
        '節目をMac miniが反映しました。',
      );
      final list = repo.milestonesOf(projectId)!;
      expect(list.milestones.map((m) => (m.title, m.passed)), [
        ('試作', true),
        ('β版を配る', false),
      ]);
      final current = list.current!;

      // 項目を今の節目に入れる。
      final item = repo.projects[projectId]!.nowItems.first;
      await expectLater(
        service.saveItemMilestone(
          'c2222222-2222-4333-8444-555555555555',
          projectId,
          item,
          null,
        ),
        throwsFormatException,
      );
      final assign = await service.saveItemMilestone(
        'c2222222-2222-4333-8444-555555555555',
        projectId,
        item,
        current.id,
      );
      final raw2 = (await access.readRequest(location, assign.requestId))!;
      final pending2 = HubRepository(
        fixture({...synced, 'Input/${assign.requestId}.md': raw2}),
      );
      expect(pending2.itemMilestoneRequestIdFor(item.key), assign.requestId);
      expect(pending2.pendingFor(item), contains('節目'));
      expect(
        pending2.intake.firstWhere((i) => i.id == assign.requestId).title,
        startsWith('節目に入れる依頼（β版を配る）'),
      );
      final synced2 = HubRepository(
        fixture(
          await protocol(
            access,
            assign.requestId,
            await writeFixture(access, synced),
            'item-milestone',
          ),
        ),
      );
      expect(synced2.warnings, isEmpty);
      final now = synced2.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(now.milestoneId, current.id);
      expect(synced2.itemMilestoneRequestIdFor(item.key), isNull);
      expect(synced2.latestItemMilestoneIdFor(item.key), now.milestoneMarkId);
      expect(
        synced2.milestoneSummaryOf(projectId, '2026-12-11')!.label,
        '節目 2/2: β版を配る・残り1件・目標日まであと9日',
      );
      expect(
        synced2.itemTimeline(projectId, now).map((e) => e.label),
        contains('節目に入れた'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('Dartの「また読む日」の依頼を本体が受理し、元の記録に予約が付く', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles();
      final service = CaptureService(access, location);
      // 外すときは理由が要り、ひとことは付けない。
      await expectLater(
        service.saveRecordRevisit(
          'd1111111-2222-4333-8444-555555555555',
          inputId,
          on: null,
        ),
        throwsFormatException,
      );
      await expectLater(
        service.saveRecordRevisit(
          'd1111111-2222-4333-8444-555555555555',
          inputId,
          on: '2026-13-01',
        ),
        throwsFormatException,
      );
      final saved = await service.saveRecordRevisit(
        'd1111111-2222-4333-8444-555555555555',
        inputId,
        on: '2027-01-10',
        note: '見積もりの前に読む',
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.revisitRequestIdFor(inputId), saved.requestId);
      expect(
        pending.intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('読み返す日の依頼（2027-01-10）'),
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'revisit',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.revisitRequestIdFor(inputId), isNull);
      final revisit = synced.revisitOf(inputId)!;
      expect(
        (revisit.inputId, revisit.on, revisit.note),
        (inputId, '2027-01-10', '見積もりの前に読む'),
      );
      expect(
        synced.dueRevisits('2027-01-10').due.single.revisit.id,
        revisit.id,
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応していない本体・変わらない並び・越えた節目・付いていない予約は依頼しない', () async {
    final old = withoutOperations(fixtureFiles(), [
      'project-milestones',
      'item-milestone',
      'record-revisit',
    ]);
    final a = MemoryUIAccess()..current = fixture(old);
    final c = HubController(a, sampleLoader: () async => old);
    addTearDown(c.dispose);
    await c.useSample();
    final key = c.repository!.projects[projectId]!.nowItems.first.key;
    await expectLater(
      c.requestProjectMilestones(projectId, null, const [
        Milestone(id: null, title: '試作'),
      ]),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      c.requestItemMilestone(projectId, key, ms2),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      c.requestRecordRevisit(inputId, on: '2027-01-10'),
      throwsA(isA<StateError>()),
    );

    final files = threeMilestones();
    final b = MemoryUIAccess()..current = fixture(files);
    final d = HubController(b, sampleLoader: () async => files);
    addTearDown(d.dispose);
    await d.useSample();
    final list = d.repository!.milestonesOf(projectId)!;
    // 確かめた並びが違う・変わらない並び・同じ名前は送らない。
    await expectLater(
      d.requestProjectMilestones(projectId, null, list.milestones),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      d.requestProjectMilestones(projectId, list.recordId, list.milestones),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      d.requestProjectMilestones(projectId, list.recordId, [
        ...list.milestones,
        const Milestone(id: null, title: '公開'),
      ]),
      throwsA(isA<StateError>()),
    );
    // 越えた節目と、並びにない節目には入れない。
    await expectLater(
      d.requestItemMilestone(projectId, key, ms1),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      d.requestItemMilestone(projectId, key, ulidId('MS', 9)),
      throwsA(isA<StateError>()),
    );
    // 付いていない予約は外せない。
    await expectLater(
      d.requestRecordRevisit(inputId, on: null, reason: 'read'),
      throwsA(isA<StateError>()),
    );
    expect(a.requests, isEmpty);
    expect(b.requests, isEmpty);

    // 並べ替えて送れる。並びの記録IDを確かめた並びとして送る。
    await d.requestProjectMilestones(projectId, list.recordId, [
      list.milestones[0],
      list.milestones[2],
      list.milestones[1],
    ]);
    final sent = parseMarkdown(b.requests.values.single).meta;
    expect(sent['base'], list.recordId);
    expect(
      [for (final m in sent['milestones'] as List) m['id']],
      [ms1, ms3, ms2],
    );
  });

  test('本体が断った節目・振り分け・読み返しの依頼は、理由を示し、次の依頼を妨げない', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = threeMilestones();
      final repo = HubRepository(fixture(files));
      final item = repo.projects[projectId]!.nowItems.first;
      final service = CaptureService(access, location);
      final saved = [
        await service.saveProjectMilestones(
          'e1111111-2222-4333-8444-555555555555',
          projectId,
          repo.milestonesOf(projectId)!.recordId,
          const [
            Milestone(id: null, title: '試作'),
            Milestone(id: null, title: '公開'),
          ],
        ),
        await service.saveItemMilestone(
          'e2222222-2222-4333-8444-555555555555',
          projectId,
          item,
          ms1,
        ),
        await service.saveRecordRevisit(
          'e3333333-2222-4333-8444-555555555555',
          inputId,
          on: null,
          reason: 'read',
        ),
      ];
      final reasons = [
        {'code': 'milestone-refused', 'cause': 'duplicate'},
        {'code': 'milestone-refused', 'cause': 'passed'},
        {'code': 'revisit-refused', 'cause': 'unchanged'},
      ];
      final withErrors = {...files};
      for (final (i, r) in saved.indexed) {
        final path = 'Input/${r.requestId}.md';
        withErrors[path] = (await access.readRequest(location, r.requestId))!;
        withErrors['90_system/intake-errors/${digest(path)}.json'] = jsonEncode(
          {
            'schema_version': 1,
            'path': path,
            'file_hash': digest(withErrors[path]!),
            'status': 'error',
            'code': 'x',
            'updated_at': '2026-12-12T10:00:00Z',
            'reason': reasons[i],
          },
        );
      }
      final refused = HubRepository(fixture(withErrors));
      expect(refused.milestonesRequestIdFor(projectId), isNull);
      expect(refused.itemMilestoneRequestIdFor(item.key), isNull);
      expect(refused.revisitRequestIdFor(inputId), isNull);
      String detail(int i) =>
          refused.intake.firstWhere((x) => x.id == saved[i].requestId).detail;
      expect(detail(0), contains('同じ名前の節目が2つあります'));
      expect(detail(1), contains('越えた節目には、項目を入れられません'));
      expect(detail(2), contains('外す読み返しの予約はありません'));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('本体が読まない形の節目の記録（目標日のnull・上限を超える数）は今の並びにしない', () {
    for (final milestones in [
      [
        {'id': ms1, 'title': '試作', 'target': null},
      ],
      [
        for (var i = 1; i <= 7; i++) {'id': ulidId('MS', i), 'title': '節目$i'},
      ],
    ]) {
      final repo = HubRepository(
        fixture(withMilestones(fixtureFiles(), milestones)),
      );
      expect(repo.milestonesOf(projectId), isNull);
      expect(repo.problemPaths, isNotEmpty);
    }
  });

  testWidgets('プロジェクトの画面で節目を足し、項目を節目に入れる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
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
    expect(find.byKey(const Key('project-milestones')), findsNothing);
    await openProjectMore(tester);
    expect(
      tester
          .widget<HubLine>(find.byKey(const Key('project-milestones-edit')))
          .note,
      'なし',
    );
    await tapShown(tester, find.byKey(const Key('project-milestones-edit')));
    await tester.tap(find.byKey(const Key('milestone-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('milestone-title')), 'β版を配る');
    await tester.enterText(
      find.byKey(const Key('milestone-target')),
      '2027-01-20',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('milestone-fields-submit')));
    await tester.pumpAndSettle();
    expect(find.text('1. β版を配る'), findsOneWidget);
    await tester.tap(find.byKey(const Key('milestones-submit')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'project-milestones');
    expect(request['milestones'], [
      {
        'title': 'β版を配る',
        'target': '2027-01-20',
        'passed_on': null,
        'note': null,
      },
    ]);
    access.requests.clear();

    // 反映後は、頭の下に節目と目標日が出て、項目の「ほか」から節目に入れられる。
    final applied = withMilestones(files, [
      {'id': ms2, 'title': 'β版を配る', 'target': '2027-01-20'},
    ]);
    access.current = fixture(applied);
    await c.reload();
    await tester.pumpAndSettle();
    final line = find.byKey(const Key('project-milestones'));
    expect(
      find.descendant(of: line, matching: find.text('β版を配る')),
      findsOneWidget,
    );
    // 項目を1つも入れていない間は、残りの件数を言わない。
    expect(find.byKey(const Key('project-milestones-summary')), findsNothing);
    final item = c.repository!.projects[projectId]!.nowItems.first,
        short = item.key.substring(0, 12);
    await openMore(tester, short);
    await tester.tap(find.byKey(Key('milestone-item-$short')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('milestone-choice-$ms2')));
    await tester.pumpAndSettle();
    final assign = parseMarkdown(access.requests.values.single).meta;
    expect(
      (assign['operation'], assign['item_key'], assign['milestone']),
      ('item-milestone', item.key, ms2),
    );
    access.requests.clear();

    access.current = fixture(withItemMilestone(applied, 0, ms2));
    await c.reload();
    await tester.pumpAndSettle();
    await openNextRow(tester, short);
    expect(find.byKey(Key('milestone-label-$short')), findsOneWidget);
    expect(find.text('「β版を配る」まで、残り1件です。'), findsOneWidget);
  });

  testWidgets('「確認」の「また読む日」で読んだことを送り、記録の画面で予約を付ける', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withRevisit(
      fixtureFiles(),
      n: 1,
      on: '2026-12-01',
      note: '条件を確かめる',
    );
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
    await openCard(tester, 'また読む日');
    expect(find.textContaining('2026-12-01に予約「条件を確かめる」'), findsOneWidget);
    await tapShown(tester, find.byKey(const Key('confirm-read')));
    final read = parseMarkdown(access.requests.values.single).meta;
    expect(
      (read['operation'], read['input_id'], read['on'], read['reason']),
      ('record-revisit', inputId, null, 'read'),
    );

    // 答えたら、反映を待つ間も、同じことをもう一度聞かない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    access.requests.clear();
    await c.reload();
    await settleRows(tester);
    expect(find.text('また読む日'), findsNothing);
    expect(find.byKey(const Key('confirm-answers')), findsOneWidget);

    // 予約のない記録の画面から、また読む日を付ける。
    access.current = fixture(fixtureFiles());
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.text('また読む日'), findsNothing);
    final record = c.repository!.records.values.firstWhere(
      (r) => r.sourceId == inputId,
    );
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.push(
      MaterialPageRoute(
        builder: (_) => RecordView(controller: c, record: record),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('また読む日は付いていません。'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('revisit-set')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('revisit-set')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('revisit-on')), '2099-01-10');
    await tester.enterText(find.byKey(const Key('revisit-note')), '読み直す');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('revisit-submit')));
    await tester.pumpAndSettle();
    final set = parseMarkdown(access.requests.values.single).meta;
    expect((set['on'], set['note']), ('2099-01-10', '読み直す'));
  });

  testWidgets('また読む日が来たメモが何件あっても、「確認」に1件ずつ全部出す', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    var files = fixtureFiles();
    // 元の記録が同じ予約は1件にまとまるので、記録を変えて6件の予約を作る。
    final memo = parseMarkdown(files[inputPath]!);
    for (var i = 1; i <= 6; i++) {
      final id = 'IN-01KB${i.toString().padLeft(22, '0')}';
      files['00_inbox/2026-09-14_$id.md'] = encodePacket({
        ...memo.meta,
        'id': id,
        'source_event_id': 'fixture-$i',
      }, 'メモ$i');
      files = withRevisit(files, n: i, input: id, on: '2026-12-0$i');
    }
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
    final due = c.confirmCount;
    for (var left = 6; left > 0; left--) {
      await openCard(tester, 'また読む日');
      await tapShown(tester, find.byKey(const Key('confirm-read')));
      access.current = fixture({
        ...files,
        for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
      });
      await c.reload();
      await settleRows(tester);
      expect(c.confirmCount, due - (7 - left));
    }
    expect(find.text('また読む日'), findsNothing);
    expect(
      {
        for (final text in access.requests.values)
          parseMarkdown(text).meta['input_id'],
      },
      {for (var i = 1; i <= 6; i++) 'IN-01KB${i.toString().padLeft(22, '0')}'},
    );
  });
}
