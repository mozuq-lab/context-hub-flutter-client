import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/due_notice.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId, withoutOperations;
import 'nav_helpers.dart';
import 'unassigned_proposals_test.dart' show sample;
import 'unassigned_records_test.dart' show dateAfter, writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

final gl1 = ulidId('GL', 1), gl2 = ulidId('GL', 2);

/// サンプルのプロジェクトの項目に、本体が書く形の期日（と必ず・目安）を付ける。[dates]は項目の並び順ごとの（期日, 重み）。
Map<String, String> withDue(
  Map<String, String> files,
  List<(String?, String?)> dates,
) {
  final path = '90_system/now-items/$projectId.json';
  final list = jsonDecode(files[path]!) as Map<String, dynamic>;
  for (final (i, raw) in (list['items'] as List).indexed) {
    if (i >= dates.length || dates[i].$1 == null) continue;
    (raw as Map<String, dynamic>)['schedule'] = {
      'id': 'SCH-${'0' * 25}$i',
      'due': dates[i].$1,
      'review_after': null,
      'firmness': ?dates[i].$2,
    };
  }
  return {...files, path: jsonEncode(list)};
}

/// 本体が書く形の、目標の並びの記録を足す。
Map<String, String> withGoals(
  Map<String, String> files,
  List<Map<String, Object?>> goals, {
  int n = 1,
  String? base,
  List<Map<String, Object?>> closed = const [],
}) {
  final id = ulidId('GLS', n);
  return {
    ...files,
    '90_system/goals/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'goals': goals,
      'closed': closed,
      'base': base,
      'source': 'cli',
      'changed_at': '2026-12-01T00:00:00.000Z',
    }),
  };
}

Map<String, Object?> goalJson(
  String id,
  String title, {
  String? start,
  String? end,
  String? doneWhen,
}) => {
  'id': id,
  'title': title,
  'done_when': ?doneWhen,
  'start': start ?? dateAfter(-30),
  'end': end ?? dateAfter(60),
  'project_ids': [projectId],
  'since': dateAfter(-30),
};

void main() {
  test('期日の「必ず」「目安」を依頼し、本体が記録して項目一覧に載る。送らなければ保つ・期日を外すと外れる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems
              .first;
      final service = CaptureService(access, location);
      // 期日のない「必ず」・知らない値は送らない。
      await expectLater(
        service.saveItemSchedule(
          '91111111-2222-4333-8444-555555555500',
          projectId,
          item,
          null,
          '2026-12-20',
          withFirmness: true,
          firmness: 'firm',
        ),
        throwsFormatException,
      );
      final firm = await service.saveItemSchedule(
        '91111111-2222-4333-8444-555555555501',
        projectId,
        item,
        '2026-12-24',
        null,
        withFirmness: true,
        firmness: 'firm',
      );
      final pending = HubRepository(
        fixture({
          ...files,
          'Input/${firm.requestId}.md': (await access.readRequest(
            location,
            firm.requestId,
          ))!,
        }),
      );
      expect(pending.warnings, isEmpty);
      expect(
        pending.intake.firstWhere((i) => i.id == firm.requestId).title,
        contains('期日 2026-12-24・必ず'),
      );
      final one = await protocol(
        access,
        firm.requestId,
        'assets/sample.json',
        'firm',
      );
      var listed = HubRepository(fixture(one)).projects[projectId]!.nowItems
          .firstWhere((i) => i.key == item.key);
      expect(
        (listed.due, listed.firmness, listed.firm),
        ('2026-12-24', 'firm', true),
      );
      expect(itemRecordLabel(listed), '期日 2026-12-24（必ず）');
      // 期日だけを変える依頼は「必ず」を送らず、本体が保つ。
      final moved = await service.saveItemSchedule(
        '91111111-2222-4333-8444-555555555502',
        projectId,
        listed,
        '2026-12-26',
        null,
      );
      expect(
        parseMarkdown((await access.readRequest(location, moved.requestId))!)
            .meta
            .containsKey('firmness'),
        isFalse,
      );
      final two = await protocol(
        access,
        moved.requestId,
        await writeFixture(access, one),
        'moved',
      );
      listed = HubRepository(fixture(two)).projects[projectId]!.nowItems
          .firstWhere((i) => i.key == item.key);
      expect((listed.due, listed.firmness), ('2026-12-26', 'firm'));
      // 「目安」に変え、続けて「なし」で外す。
      final soft = await service.saveItemSchedule(
        '91111111-2222-4333-8444-555555555503',
        projectId,
        listed,
        '2026-12-26',
        null,
        withFirmness: true,
        firmness: 'soft',
      );
      final three = await protocol(
        access,
        soft.requestId,
        await writeFixture(access, two),
        'soft',
      );
      listed = HubRepository(fixture(three)).projects[projectId]!.nowItems
          .firstWhere((i) => i.key == item.key);
      expect(listed.firmness, 'soft');
      final none = await service.saveItemSchedule(
        '91111111-2222-4333-8444-555555555504',
        projectId,
        listed,
        '2026-12-26',
        null,
        withFirmness: true,
      );
      expect(
        parseMarkdown((await access.readRequest(location, none.requestId))!)
            .meta['firmness'],
        isNull,
      );
      final four = HubRepository(
        fixture(
          await protocol(
            access,
            none.requestId,
            await writeFixture(access, three),
            'none',
          ),
        ),
      );
      expect(four.warnings, isEmpty);
      listed = four.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect((listed.due, listed.firmness), ('2026-12-26', null));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('「必ず」を付けて行動を追加すると、本体が期日と一緒に記録する', () async {
    final access = TempAccess();
    await access.init();
    try {
      final saved = await CaptureService(access, location).saveAction(
        '92111111-2222-4333-8444-555555555501',
        projectId,
        '見積もりを送る',
        due: '2026-12-24',
        firmness: 'firm',
      );
      final repo = HubRepository(
        fixture(
          await protocol(access, saved.requestId, 'assets/sample.json', 'act'),
        ),
      );
      expect(repo.warnings, isEmpty);
      final item = repo.projects[projectId]!.nowItems.firstWhere(
        (i) => i.text == '見積もりを送る',
      );
      expect((item.due, item.firmness), ('2026-12-24', 'firm'));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('「目安」の期限切れは期日の通知に数えず、「必ず」は数える', () {
    final repo = HubRepository(
      fixture(
        withDue(fixtureFiles(), [
          (dateAfter(-3), 'soft'),
          (dateAfter(-1), 'firm'),
          (dateAfter(-2), null),
        ]),
      ),
    );
    final items = dueItems(repo, hubToday());
    expect(items, hasLength(2));
    expect(dueNotice(items, hubToday())!.text, contains('過ぎたもの 2件'));
  });

  testWidgets('次の一手の画面: 「必ず」の期限切れを先頭に、「目安」の期限切れは1行にたたむ。日付の画面で「必ず」を選べる', (
    t,
  ) async {
    final files = withDue(fixtureFiles(), [(dateAfter(-2), 'firm')]);
    final a = MemoryUIAccess(), c = await sample(t, a, files);
    await openPage(t, 'next');
    expect(find.byKey(const Key('next-due')), findsOneWidget);
    expect(find.byKey(const Key('next-soft-late')), findsNothing);
    expect(find.text('2日過ぎ'), findsOneWidget);
    expect(find.textContaining('必ず'), findsOneWidget);

    // 同じ項目を「目安」の期限切れにすると、期日のあるものには並べず1行にたたむ。
    a.current = fixture(withDue(fixtureFiles(), [(dateAfter(-2), 'soft')]));
    await c.reload();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('next-due')), findsNothing);
    expect(find.byKey(const Key('next-soft-late')), findsOneWidget);
    expect(find.text('目安を過ぎた 1件'), findsOneWidget);
  });

  test('目標の記録を読み、残りの日数・結んだプロジェクトの動き・結んでいないプロジェクトを本体と同じ言い方で示す', () {
    final files = withGoals(fixtureFiles(), [
      goalJson(gl1, '本を出す', doneWhen: '入稿が終わる'),
      goalJson(gl2, '終わった目標', start: dateAfter(-90), end: dateAfter(-1)),
    ]);
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    final goals = repo.goals!;
    expect(goals.recordId, ulidId('GLS', 1));
    expect(goals.goals.map((g) => g.title), ['本を出す', '終わった目標']);
    final rows = repo.goalSummariesAt(DateTime.now());
    expect(rows.first.phase, GoalPhase.active);
    expect(rows.first.daysLeft, 60);
    expect(goalSummaryLabel(rows.first), startsWith('残り60日・結んだプロジェクトは14日'));
    expect(rows.last.ended, isTrue);
    expect(
      goalSummaryLabel(rows.last),
      startsWith('期間が終わりました（${dateAfter(-1)}）'),
    );
    expect(repo.goalsOf(projectId), hasLength(2));
    expect(repo.unlinkedToGoals(), isEmpty);
    // 動きの言い方（本体のgoals.test.tsと同じ文）。置いたばかりの目標は動いていないと数えない。
    final p = repo.projects[projectId]!;
    GoalSummary row(List<bool> moved, {bool settled = true}) => GoalSummary(
      goal: goals.goals.first,
      phase: GoalPhase.active,
      daysLeft: 41,
      settled: settled,
      projects: [for (final m in moved) (project: p, moved: m)],
    );
    expect(
      goalSummaryLabel(row([true, false])),
      '残り41日・結んだ2プロジェクトのうち14日で動いたのは1つ',
    );
    expect(
      goalSummaryLabel(row([false, false])),
      '残り41日・結んだ2プロジェクトはどれも14日動いていない',
    );
    expect(goalSummaryLabel(row([false])), '残り41日・結んだプロジェクトは14日動いていない');
    expect(goalSummaryLabel(row([true])), '残り41日・結んだプロジェクトは14日以内に動いた');
    expect(row([false]).quiet, isTrue);
    expect(row([false], settled: false).quiet, isFalse);
    // 目標がなければ、結んでいないプロジェクトの数を出さない。
    expect(HubRepository(fixture()).unlinkedToGoals(), isEmpty);
    // 形の合わない記録は問題として示す。
    final broken = HubRepository(
      fixture(
        withGoals(fixtureFiles(), [
          {...goalJson(gl1, '本を出す'), 'project_ids': <String>[]},
        ]),
      ),
    );
    expect(broken.goals, isNull);
    expect(broken.warnings, isNotEmpty);
  });

  test('Dartの目標の依頼（置く・閉じる）を本体が受理し、今の並びになる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles();
      final service = CaptureService(access, location);
      // 名前の重なり・期間の誤り・結ぶプロジェクトなしは送らない。
      for (final bad in [
        [
          Goal(
            id: null,
            title: '本',
            start: '2026-12-01',
            end: '2027-01-01',
            projectIds: const [projectId],
          ),
          Goal(
            id: null,
            title: '本 ',
            start: '2026-12-01',
            end: '2027-01-01',
            projectIds: const [projectId],
          ),
        ],
        [
          Goal(
            id: null,
            title: '本',
            start: '2027-01-02',
            end: '2027-01-01',
            projectIds: const [projectId],
          ),
        ],
        [
          Goal(
            id: null,
            title: '本',
            start: '2026-12-01',
            end: '2027-12-01',
            projectIds: const [projectId],
          ),
        ],
        [
          const Goal(
            id: null,
            title: '本',
            start: '2026-12-01',
            end: '2027-01-01',
            projectIds: [],
          ),
        ],
      ]) {
        await expectLater(
          service.saveGoals('93111111-2222-4333-8444-555555555500', null, bad),
          throwsFormatException,
        );
      }
      final saved = await service.saveGoals(
        '93111111-2222-4333-8444-555555555501',
        null,
        const [
          Goal(
            id: null,
            title: '本を出す',
            doneWhen: '入稿が終わる',
            start: '2026-12-01',
            end: '2027-03-31',
            projectIds: [projectId],
          ),
        ],
      );
      final pending = HubRepository(
        fixture({
          ...files,
          'Input/${saved.requestId}.md': (await access.readRequest(
            location,
            saved.requestId,
          ))!,
        }),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.goalsRequestId, saved.requestId);
      final one = await protocol(
        access,
        saved.requestId,
        await writeFixture(access, files),
        'goals',
      );
      final synced = HubRepository(fixture(one));
      expect(synced.warnings, isEmpty);
      expect(synced.goalsRequestId, isNull);
      expect(
        synced.intake.firstWhere((i) => i.id == saved.requestId).detail,
        '目標をMac miniが反映しました。',
      );
      final goal = synced.goals!.goals.single;
      expect(
        [goal.title, goal.doneWhen, goal.end, goal.projectIds],
        [
          '本を出す',
          '入稿が終わる',
          '2027-03-31',
          [projectId],
        ],
      );
      // 「達成」で閉じる（ひとことを添える）。
      final closed = await service.saveGoals(
        '93111111-2222-4333-8444-555555555502',
        synced.goals!.recordId,
        const [],
        closed: [(id: goal.id!, outcome: 'achieved', note: '無事に入稿した')],
      );
      final two = HubRepository(
        fixture(
          await protocol(
            access,
            closed.requestId,
            await writeFixture(access, one),
            'goals-close',
          ),
        ),
      );
      expect(two.warnings, isEmpty);
      expect(two.goals!.goals, isEmpty);
      expect(two.goals!.closed.single.outcome, 'achieved');
      expect(two.goals!.closed.single.note, '無事に入稿した');
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応していない本体・変わった並び・多すぎる・同じ名前・変わらない並び・新しく結ぶ休止中のプロジェクトは依頼しない', () async {
    Future<String> refusal(
      Map<String, String> files,
      Future<Object?> Function(HubController c) op,
    ) async {
      final access = MemoryUIAccess();
      await access.init();
      access.current = fixture(files);
      final c = HubController(access, sampleLoader: () async => files);
      try {
        await c.useSample();
        await op(c);
        return '';
      } catch (e) {
        return HubController.message(e);
      } finally {
        c.dispose();
      }
    }

    Goal draft(String title) => Goal(
      id: null,
      title: title,
      start: hubToday(),
      end: dateAfter(30),
      projectIds: const [projectId],
    );
    expect(
      await refusal(
        withoutOperations(fixtureFiles(), ['goals']),
        (c) => c.requestGoals(null, [draft('本')]),
      ),
      contains('目標に対応していません'),
    );
    final files = withGoals(fixtureFiles(), [goalJson(gl1, '本を出す')]);
    expect(
      await refusal(files, (c) => c.requestGoals(null, [draft('本')])),
      contains('別の端末などで変わっています'),
    );
    expect(
      await refusal(
        fixtureFiles(),
        (c) =>
            c.requestGoals(null, [for (var i = 0; i < 4; i++) draft('目標$i')]),
      ),
      contains('3件まで'),
    );
    expect(
      await refusal(
        fixtureFiles(),
        (c) => c.requestGoals(null, [draft('Ａ'), draft('a')]),
      ),
      contains('同じ名前の目標が2つあります'),
    );
    final current = HubRepository(fixture(files)).goals!;
    expect(
      await refusal(
        files,
        (c) => c.requestGoals(current.recordId, current.goals),
      ),
      contains('目標は今と同じです'),
    );
    final paused = {
      ...fixtureFiles(),
      '10_projects/$projectId/project.md':
          fixtureFiles()['10_projects/$projectId/project.md']!.replaceFirst(
            'status: active',
            'status: paused',
          ),
    };
    expect(
      await refusal(paused, (c) => c.requestGoals(null, [draft('本')])),
      contains('新しく結べるのは進行中のプロジェクトだけです'),
    );
    // 前から結んでいるプロジェクトが休止しても、ほかの欄は書き直せる。
    final pausedWithGoal = withGoals(paused, [goalJson(gl1, '本を出す')]);
    final linked = HubRepository(fixture(pausedWithGoal)).goals!;
    expect(
      await refusal(
        pausedWithGoal,
        (c) => c.requestGoals(linked.recordId, [
          linked.goals.first.copyWith(title: '本を出し直す'),
        ]),
      ),
      '',
    );
    // 同じ目標を残しつつ閉じることはできない。
    expect(
      await refusal(
        files,
        (c) => c.requestGoals(
          current.recordId,
          current.goals,
          closed: [(id: gl1, outcome: 'achieved', note: null)],
        ),
      ),
      contains('同じ目標を2回選んでいます'),
    );
  });

  test('画面で選んだプロジェクトを記録のIDへ戻す（統合したものは元のIDのまま、見つからないIDも残す）', () {
    final repo = HubRepository(fixture(fixtureFiles()));
    final p = repo.projects[projectId]!;
    final projects = {projectId: p};
    // 統合元の'old'は記録に残し、画面では統合先として選ばれている。
    final old = HubRepository(fixture(fixtureFiles())).projects[projectId]!
      ..mergeTarget = projectId;
    final withMerged = {...projects, 'old': old};
    expect(restoreGoalProjectIds(['old', 'gone'], [projectId], withMerged), [
      'old',
      'gone',
    ]);
    // 統合先を外せば元のIDも外れ、新しく選んだものは画面のIDで足す。
    expect(restoreGoalProjectIds(['old'], const [], withMerged), isEmpty);
    expect(restoreGoalProjectIds(const [], [projectId], projects), [projectId]);
  });

  testWidgets('プロジェクトの一覧の目標の欄から閉じ、プロジェクトの画面から目標を置く', (t) async {
    final files = withGoals(fixtureFiles(), [goalJson(gl1, '本を出す')]);
    final a = MemoryUIAccess(), c = await sample(t, a, files);
    await openPage(t, 'projects');
    expect(find.byKey(const Key('all-projects-goals')), findsOneWidget);
    expect(find.textContaining('残り60日'), findsOneWidget);
    // 目標を押すと、閉じる・書き直すが、その下に出る。
    expect(find.byKey(Key('goal-close-$gl1')), findsNothing);
    await tapShown(t, find.byKey(Key('goal-$gl1')));
    expect(find.byKey(Key('goal-edit-$gl1')), findsOneWidget);
    await tapShown(t, find.byKey(Key('goal-close-$gl1')));
    // 選ぶものに「やめる」があるので、閉じるほうは「戻る」。
    expect(find.text('やめる'), findsOneWidget);
    expect(find.widgetWithText(TextButton, '戻る'), findsOneWidget);
    await t.tap(find.byKey(const Key('goal-close-dropped')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('goal-close-note')), ' 優先を変えた ');
    await t.pump();
    await t.tap(find.byKey(const Key('goal-close-save')));
    await t.pumpAndSettle();
    final sent = parseMarkdown(a.requests.values.single).meta;
    expect((sent['operation'], sent['base']), ('goals', ulidId('GLS', 1)));
    expect(sent['goals'], isEmpty);
    expect(sent['closed'], [
      {'id': gl1, 'outcome': 'dropped', 'note': '優先を変えた'},
    ]);
    a.requests.clear();

    // 目標のないVaultでは、プロジェクト一覧の「目標を置く」から置く。
    a.current = fixture(fixtureFiles());
    await c.reload();
    await t.pumpAndSettle();
    expect(find.byKey(Key('goal-$gl1')), findsNothing);
    expect(find.byKey(const Key('goals-add')), findsOneWidget);
    // プロジェクトの画面の「…」から、そのプロジェクトを結んだ目標を置く。
    await t.tap(find.byKey(const Key('project-$projectId')).first);
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('project-more')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('project-goal-add')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('goal-title')), '本を出す');
    await t.pump();
    await t.tap(find.byKey(const Key('goal-save')));
    await t.pumpAndSettle();
    final added = parseMarkdown(a.requests.values.single).meta;
    expect((added['operation'], added['base']), ('goals', null));
    expect(added['goals'], [
      {
        'title': '本を出す',
        'done_when': null,
        'start': hubToday(),
        'end': dateAfter(90),
        'project_ids': [projectId],
      },
    ]);
  });
}
