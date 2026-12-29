import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/home_widget.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'action_add_test.dart' show controllerOf, requestsOf;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'next_actions_test.dart' show multiProjectFiles;
import 'next_vault.dart' show ownRows;
import 'recurring_ask_preferences_test.dart' show withFeatures, openMore;
import 'unassigned_proposals_test.dart' show inboxFiles, sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

/// 本体が書く形で、プロジェクトの項目一覧の項目に定例の期日を付ける。曜日はrepeatの外（scheduleのweekdays）に書く。
Map<String, String> withRoutine(
  Map<String, String> files,
  String project,
  int index, {
  required String due,
  Map<String, Object> repeat = const {'unit': 'week', 'every': 1},
  Object? weekdays,
}) {
  final path = '90_system/now-items/$project.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['schedule'] = {
    'id': 'SCH-01M7AAAAAAAAAAAAAAAAAAAA${index.toString().padLeft(2, '0')}',
    'due': due,
    'review_after': null,
    'repeat': repeat,
    'weekdays': ?weekdays,
  };
  return {...files, path: jsonEncode(items)};
}

/// プロジェクトの「次の一手」の項目の位置。
int nextIndex(Map<String, String> files, String project) =>
    HubRepository(fixture(files)).projects[project]!.nowItems.indexWhere(
      (i) => i.section == 'next',
    );

/// NOWのfrontmatterに、定例の回を最後に完了した日時を書く（本体のlast_occurrence_at）。
Map<String, String> withLastOccurrence(Map<String, String> files, String at) =>
    {
      ...files,
      nowPath: files[nowPath]!.replaceFirstMapped(
        RegExp(r'^last_evidence_at: .*$', multiLine: true),
        (m) => '${m[0]}\nlast_occurrence_at: $at',
      ),
    };

/// 対応表（`intake-features.json`）の繰り返しの欄から曜日を外す（曜日の指定を知らない本体）。
Map<String, String> withoutWeekdays(Map<String, String> files) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['item_schedule_fields'] = ['repeat'];
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

void main() {
  test('曜日を指定した繰り返しの表示・形・期日の合わせ方を本体とそろえる', () {
    expect(RepeatRule.workdays.label, '平日');
    expect(RepeatRule.onWeekdays([5, 1, 3, 3]).weekdays, [1, 3, 5]);
    expect(RepeatRule.onWeekdays([5, 1, 3]).label, '毎週 月・水・金');
    expect(RepeatRule.onWeekdays([7, 6]).label, '土日');
    expect(RepeatRule.onWeekdays([1, 2, 3, 4, 5, 6, 7]).label, '毎日');
    expect(RepeatRule.workdays.toJson(), {
      'unit': 'week',
      'every': 1,
      'weekdays': [1, 2, 3, 4, 5],
    });
    // 曜日のない繰り返しは、これまでどおりweekdaysを書かない（曜日を知らない本体にも送れる）。
    expect(const RepeatRule('week', 1).toJson(), {'unit': 'week', 'every': 1});
    expect(RepeatRule.workdays == const RepeatRule('week', 1), isFalse);
    expect(
      RepeatRule.onWeekdays([1, 3]),
      RepeatRule.parse({
        'unit': 'week',
        'every': 1,
        'weekdays': [1, 3],
      }),
    );
    // 項目一覧では曜日がrepeatの外にある。
    expect(
      RepeatRule.parse(const {
        'unit': 'week',
        'every': 1,
      }, listedWeekdays: const [1, 2, 3, 4, 5]),
      RepeatRule.workdays,
    );
    for (final bad in <Object>[
      {
        'unit': 'month',
        'every': 1,
        'weekdays': [1],
      },
      {
        'unit': 'week',
        'every': 2,
        'weekdays': [1],
      },
      for (final days in [
        <Object>[],
        [3, 1],
        [1, 1],
        [0],
        [8],
        ['1'],
        [1, 2, 3, 4, 5, 6, 7, 7],
      ])
        {'unit': 'week', 'every': 1, 'weekdays': days},
    ]) {
      expect(() => RepeatRule.parse(bad), throwsFormatException, reason: '$bad');
    }
    expect(
      () => RepeatRule.parse(const {
        'unit': 'month',
        'every': 1,
      }, listedWeekdays: const [1]),
      throwsFormatException,
    );
    expect(RepeatRule.workdays.wellFormed, isTrue);
    expect(const RepeatRule('month', 1, [1]).wellFormed, isFalse);
    expect(const RepeatRule('week', 1, [2, 1]).wellFormed, isFalse);
    expect(const RepeatRule('week', 13).wellFormed, isFalse);
    // 曜日を選んだら、期日をその曜日の最初の日に合わせる（土曜の期日に平日を選ぶと月曜）。
    expect(alignToWeekdays('2026-12-05', [1, 2, 3, 4, 5]), '2026-12-07');
    expect(alignToWeekdays('2026-12-07', [1, 2, 3, 4, 5]), '2026-12-07');
    expect(alignToWeekdays('2026-12-05', [3]), '2026-12-09');
    expect(dateWithWeekday('2026-11-23'), '2026-11-23（月）');
  });

  test('項目一覧の曜日を読み、曜日を知らない本体と不正な曜日を見分ける', () {
    final files = withRoutine(
      fixtureFiles(),
      projectId,
      0,
      due: '2026-11-23',
      weekdays: [1, 2, 3, 4, 5],
    );
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    final item = repo.projects[projectId]!.nowItems.first;
    expect((item.repeat, item.repeat?.label), (RepeatRule.workdays, '平日'));
    expect(itemRecordLabel(item), startsWith('期日 2026-11-23（平日）'));
    // 生成したfixtureの本体は曜日の指定に対応している。古い本体では選ばせない。
    expect(repo.intakeFeatures.repeatWeekdays, isTrue);
    final old = HubRepository(fixture(withoutWeekdays(fixtureFiles())));
    expect(old.intakeFeatures.repeat, isTrue);
    expect(old.intakeFeatures.repeatWeekdays, isFalse);
    final older = HubRepository(
      fixture(withFeatures(fixtureFiles(), ['item-repeat', 'item-occurrence'])),
    );
    expect(older.intakeFeatures.repeatWeekdays, isFalse);
    // 毎月の繰り返しに曜日が付いた一覧や、並びの崩れた曜日は使わない。
    for (final (repeat, weekdays) in <(Map<String, Object>, Object)>[
      ({'unit': 'month', 'every': 1}, [1]),
      ({'unit': 'week', 'every': 1}, [5, 1]),
      ({'unit': 'week', 'every': 1}, 'weekdays'),
    ]) {
      final broken = HubRepository(
        fixture(
          withRoutine(
            fixtureFiles(),
            projectId,
            0,
            due: '2026-11-23',
            repeat: repeat,
            weekdays: weekdays,
          ),
        ),
      );
      expect(
        broken.projects[projectId]!.nowItems,
        isEmpty,
        reason: '$weekdays',
      );
      expect(broken.warnings, isNotEmpty);
    }
  });

  test('平日の定例の依頼を本体が受理し、一覧ではrepeatの外に曜日が載り、今回を完了すると次の平日へ進む', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(
            fixture(files),
          ).projects[projectId]!.nowItems.first;
      final service = CaptureService(access, location);
      // 形の合わない繰り返しは依頼にしない。
      await expectLater(
        service.saveItemSchedule(
          '81111111-2222-4333-8444-555555555556',
          projectId,
          item,
          '2099-12-04',
          null,
          withRepeat: true,
          repeat: const RepeatRule('month', 1, [1]),
        ),
        throwsFormatException,
      );
      // 2099-12-04は金曜。本体は次の回を今日より後の日にするため、実行日より先の日付で確かめる。
      final saved = await service.saveItemSchedule(
        '81111111-2222-4333-8444-555555555555',
        projectId,
        item,
        '2099-12-04',
        null,
        withRepeat: true,
        repeat: RepeatRule.workdays,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['repeat'], {
        'unit': 'week',
        'every': 1,
        'weekdays': [1, 2, 3, 4, 5],
      });
      expect(
        HubRepository(
          fixture({...files, 'Input/${saved.requestId}.md': raw}),
        ).intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('日付の依頼（期日 2099-12-04・平日）'),
      );
      final scheduledFiles = await protocol(
        access,
        saved.requestId,
        'assets/sample.json',
        'weekday-one',
      );
      // 曜日を知らない版のアプリでも一覧を読めるよう、本体は曜日をrepeatの外に書く。
      final listed =
          ((jsonDecode(scheduledFiles['90_system/now-items/$projectId.json']!)
                      as Map)['items']
                  as List)
              .cast<Map>()
              .firstWhere((i) => i['key'] == item.key)['schedule'];
      expect(listed['repeat'], {'unit': 'week', 'every': 1});
      expect(listed['weekdays'], [1, 2, 3, 4, 5]);
      final scheduled = HubRepository(fixture(scheduledFiles));
      expect(scheduled.warnings, isEmpty);
      final now = scheduled.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect((now.due, now.repeat), ('2099-12-04', RepeatRule.workdays));
      expect(
        scheduled.projects[projectId]!.sections['next']!.single.text,
        contains('期日 2099-12-04（平日）'),
      );
      expect(scheduled.projects[projectId]!.lastOccurrenceAt, isNull);

      final done = await service.saveItemOccurrence(
        '91111111-2222-4333-8444-555555555555',
        projectId,
        now,
        'done',
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            done.requestId,
            '${access.directory.path}/weekday-one.json',
            'weekday-two',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final next = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      // 金曜の次の平日は月曜。
      expect((next.due, next.repeat), ('2099-12-07', RepeatRule.workdays));
      // 定例の回を完了した日時がNOWに載り、停滞の判断に使われる。
      final project = synced.projects[projectId]!;
      expect(project.lastOccurrenceAt, isNotNull);
      expect(project.routineActive, isTrue);
      expect(project.stale(DateTime.now()), isFalse);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('曜日を付けた行動の追加を本体が受理し、プロジェクト未定の定例として載せる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      final saved = await service.saveAction(
        'a1111111-2222-4333-8444-777777777777',
        unassignedScope,
        '燃えるゴミを出す',
        due: '2026-12-01',
        repeat: RepeatRule.onWeekdays([2, 5]),
      );
      final meta = parseMarkdown(
        (await access.readRequest(location, saved.requestId))!,
      ).meta;
      expect(meta['repeat'], {
        'unit': 'week',
        'every': 1,
        'weekdays': [2, 5],
      });
      final synced = HubRepository(
        VaultSnapshot(
          await protocol(
            access,
            saved.requestId,
            'test/fixtures/unassigned-and-proposals.json',
            'weekday-action',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final item = synced.unassignedOwnActions.single;
      expect((item.due, item.repeat?.label), ('2026-12-01', '毎週 火・金'));
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('曜日を知らない本体には、曜日を付けた日付の依頼も行動の追加も送らない', () async {
    final access = MemoryUIAccess(),
        c = await controllerOf(access, withoutWeekdays(inboxFiles()));
    Matcher refused = throwsA(
      isA<StateError>().having(
        (e) => e.message,
        'message',
        contains('曜日の指定に対応していません'),
      ),
    );
    await expectLater(
      c.requestActions(
        unassignedScope,
        ['牛乳を買う'],
        due: '2026-12-01',
        repeat: RepeatRule.workdays,
      ),
      refused,
    );
    final scheduleAccess = MemoryUIAccess(),
        scheduling = await controllerOf(
          scheduleAccess,
          withoutWeekdays(fixtureFiles()),
        ),
        item = scheduling.repository!.projects[projectId]!.nowItems.first;
    await expectLater(
      scheduling.requestItemSchedule(
        projectId,
        item.key,
        '2026-12-01',
        null,
        withRepeat: true,
        repeat: RepeatRule.workdays,
      ),
      refused,
    );
    expect(access.requests, isEmpty);
    expect(scheduleAccess.requests, isEmpty);
    // 曜日のない繰り返しは、これまでどおり送れる。
    final plain = await c.requestActions(
      unassignedScope,
      ['牛乳を買う'],
      due: '2026-12-01',
      repeat: const RepeatRule('week', 1),
    );
    expect(plain.saved, 1);
    expect(requestsOf(access).single['repeat'], {'unit': 'week', 'every': 1});
  });

  test('定例の回の完了を最後に動いた日時に数え、新しいメモがなくても停滞としない', () {
    // サンプルの最終根拠は2026-09-14。
    final routine = HubRepository(
      fixture(withLastOccurrence(fixtureFiles(), '2026-10-30T00:00:00.000Z')),
    );
    expect(routine.warnings, isEmpty);
    final project = routine.projects[projectId]!;
    expect(project.lastOccurrenceAt, DateTime.utc(2026, 10, 30));
    expect(project.lastActivityAt, DateTime.utc(2026, 10, 30));
    expect(project.routineActive, isTrue);
    expect(project.daysSinceRoutine(DateTime.utc(2026, 11, 2)), 3);
    expect(project.stale(DateTime.utc(2026, 11, 2)), isFalse);
    // 定例の完了からも14日を超えれば停滞。
    expect(project.stale(DateTime.utc(2026, 11, 20)), isTrue);
    // 最終根拠より古い完了は、日数の起点にしない。
    final old = HubRepository(
      fixture(withLastOccurrence(fixtureFiles(), '2026-09-01T00:00:00.000Z')),
    ).projects[projectId]!;
    expect(old.routineActive, isFalse);
    expect(old.daysSinceRoutine(DateTime.utc(2026, 11, 2)), isNull);
    expect(old.lastActivityAt, old.lastEvidenceAt);
    expect(old.stale(DateTime.utc(2026, 11, 2)), isTrue);
    // この欄を知らない本体のNOWでは、これまでどおり最終根拠で判断する。
    final plain = HubRepository(fixture()).projects[projectId]!;
    expect(plain.lastOccurrenceAt, isNull);
    expect(plain.lastActivityAt, plain.lastEvidenceAt);
    // 「最近動いた順」も、定例の完了を含めて並べる（別のアプリの最終根拠は2026-10-01）。
    expect(
      HubRepository(
        fixture(multiProjectFiles()),
      ).actionableProjects.map((p) => p.id).take(2),
      ['side-app', projectId],
    );
    expect(
      HubRepository(
        fixture(
          withLastOccurrence(multiProjectFiles(), '2026-10-30T00:00:00.000Z'),
        ),
      ).actionableProjects.map((p) => p.id).take(2),
      [projectId, 'side-app'],
    );
  });

  test('ホーム画面の部品は、次の回を待っている定例を出さず、期日が来た回だけを出す', () {
    final now = DateTime.utc(2026, 11, 16, 3);
    const shown = HomeWidgetSettings(showText: true);
    final files = ownRows(multiProjectFiles()),
        index = nextIndex(files, projectId);
    final waiting = homeWidgetContent(
      HubRepository(
        fixture(withRoutine(files, projectId, index, due: '2026-11-17')),
      ), confirm: 0,
      settings: shown,
      now: now,
    );
    // 件数は、「次の一手」の画面の見出しと同じに数える（次の回を待っている定例も入る）。
    expect(waiting['counts'], startsWith('次の一手 2件'));
    expect(waiting['lines'], ['設定画面を作る。（別のアプリ）']);
    final due = homeWidgetContent(
      HubRepository(
        fixture(withRoutine(files, projectId, index, due: '2026-11-16')),
      ), confirm: 0,
      settings: shown,
      now: now,
    );
    expect(due['counts'], startsWith('次の一手 2件'));
    expect((due['lines'] as List).first, startsWith('サンプルの検索を確認する。'));
  });

  testWidgets('次の一手では、次の回を待っている定例を下にたたみ、期日が来た回は「期日のあるもの」に出す', (tester) async {
    tester.view.physicalSize = const Size(1280, 2600);
    tester.view.devicePixelRatio = 1;
    final today = hubToday(), tomorrow = addScheduleDays(today, 1);
    var files = multiProjectFiles();
    files = withRoutine(
      files,
      projectId,
      nextIndex(files, projectId),
      due: tomorrow,
      weekdays: [1, 2, 3, 4, 5, 6, 7],
    );
    files = withRoutine(
      files,
      'side-app',
      nextIndex(files, 'side-app'),
      due: today,
    );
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
    await tester.tap(find.byKey(const Key('home-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('next-due')), findsOneWidget);
    expect(find.text('今日'), findsWidgets);
    expect(find.textContaining('設定画面を作る。'), findsOneWidget);
    expect(find.text('次の回を待っている繰り返し 1件'), findsOneWidget);
    expect(find.text('最も近い回 ${nextDate(tomorrow, today)}'), findsOneWidget);
    // 待っている回は、プロジェクトの欄にも出さず、開くまでたたんでおく。
    expect(find.byKey(const Key('next-project-context-hub')), findsNothing);
    expect(find.textContaining('サンプルの検索を確認する。'), findsNothing);
    await tester.tap(find.byKey(const Key('next-routines')));
    await tester.pumpAndSettle();
    expect(find.textContaining('サンプルの検索を確認する。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('日付の画面で平日や曜日を選ぶと期日を合わせ、曜日の付いた繰り返しを依頼する', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    // 2026-12-05は土曜。
    final files = withRoutine(fixtureFiles(), projectId, 0, due: '2026-12-05');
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
    final short = c.repository!.projects[projectId]!.nowItems.first.key
        .substring(0, 12);
    await openMore(tester, short);
    await tester.tap(find.byKey(Key('schedule-$short')));
    await tester.pumpAndSettle();
    ChoiceChip chip(String key) =>
        tester.widget<ChoiceChip>(find.byKey(Key('schedule-repeat-$key')));
    String due() => tester
        .widget<TextField>(find.byKey(const Key('schedule-due')))
        .controller!
        .text;
    expect(chip('week-1').selected, isTrue);
    expect(find.byKey(const Key('schedule-repeat-weekday-1')), findsNothing);
    // 平日を選ぶと、土曜の期日を次の月曜に合わせ、曜日の札を出す。
    await tester.tap(find.byKey(const Key('schedule-repeat-workdays')));
    await tester.pumpAndSettle();
    expect(chip('workdays').selected, isTrue);
    expect(due(), '2026-12-07');
    expect(
      tester.widget<Text>(find.byKey(const Key('schedule-repeat-help'))).data,
      contains('選んだ曜日ごとに回が来ます'),
    );
    FilterChip day(int d) => tester.widget<FilterChip>(
      find.byKey(Key('schedule-repeat-weekday-$d')),
    );
    expect([for (var d = 1; d <= 7; d++) day(d).selected], [
      true,
      true,
      true,
      true,
      true,
      false,
      false,
    ]);
    // 曜日を足すと「曜日を選ぶ」に移り、外すと平日に戻る。最後の1つは外せない。
    await tester.tap(find.byKey(const Key('schedule-repeat-weekday-6')));
    await tester.pumpAndSettle();
    expect((chip('workdays').selected, chip('weekdays').selected), (
      false,
      true,
    ));
    await tester.tap(find.byKey(const Key('schedule-repeat-weekday-6')));
    await tester.pumpAndSettle();
    expect(chip('workdays').selected, isTrue);
    // なしから「曜日を選ぶ」を押すと、期日の曜日（月曜）から始める。
    await tester.tap(find.byKey(const Key('schedule-repeat-none')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schedule-repeat-weekdays')));
    await tester.pumpAndSettle();
    expect([for (var d = 1; d <= 7; d++) day(d).selected], [
      true,
      false,
      false,
      false,
      false,
      false,
      false,
    ]);
    await tester.tap(find.byKey(const Key('schedule-repeat-weekday-1')));
    await tester.pumpAndSettle();
    expect(day(1).selected, isTrue);
    await tester.tap(find.byKey(const Key('schedule-repeat-weekday-3')));
    await tester.pumpAndSettle();
    expect((chip('weekdays').selected, day(1).selected, day(3).selected), (
      true,
      true,
      true,
    ));
    await tester.tap(find.byKey(const Key('schedule-save')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-schedule');
    expect(request['due'], '2026-12-07');
    expect(request['repeat'], {
      'unit': 'week',
      'every': 1,
      'weekdays': [1, 3],
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('曜日の指定を知らない本体では、日付の画面に平日と曜日を出さない', (tester) async {
    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withoutWeekdays(
      withRoutine(fixtureFiles(), projectId, 0, due: '2026-12-05'),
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
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    final short = c.repository!.projects[projectId]!.nowItems.first.key
        .substring(0, 12);
    await openMore(tester, short);
    await tester.tap(find.byKey(Key('schedule-$short')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-repeat-week-1')), findsOneWidget);
    expect(find.byKey(const Key('schedule-repeat-workdays')), findsNothing);
    expect(find.byKey(const Key('schedule-repeat-weekdays')), findsNothing);
  });

  testWidgets('行動の追加でも平日を選ぶと期日を合わせ、曜日の付いた繰り返しを添える', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, inboxFiles());
    await t.tap(find.byKey(const Key('new-action')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('action-text')), '朝のメールを片付ける');
    await t.enterText(find.byKey(const Key('action-due')), '2026-12-05');
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('action-repeat-workdays')));
    await t.tap(find.byKey(const Key('action-repeat-workdays')));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byKey(const Key('action-due'))).controller!.text,
      '2026-12-07',
    );
    expect(
      t.widget<Text>(find.byKey(const Key('action-repeat-help'))).data,
      contains('選んだ曜日ごとに回が来ます'),
    );
    await t.tap(find.byKey(const Key('action-submit')));
    await t.pumpAndSettle();
    final request = requestsOf(a).single;
    expect(request['due'], '2026-12-07');
    expect(request['repeat'], {
      'unit': 'week',
      'every': 1,
      'weekdays': [1, 2, 3, 4, 5],
    });
    expect(t.takeException(), isNull);
  });

  testWidgets('曜日の指定を知らない本体では、行動の追加にも平日と曜日を出さない', (t) async {
    final a = MemoryUIAccess();
    await sample(t, a, withoutWeekdays(inboxFiles()));
    await t.tap(find.byKey(const Key('new-action')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('action-due')), '2026-12-05');
    await t.pumpAndSettle();
    expect(find.byKey(const Key('action-repeat-week-1')), findsOneWidget);
    expect(find.byKey(const Key('action-repeat-workdays')), findsNothing);
    expect(find.byKey(const Key('action-repeat-weekdays')), findsNothing);
  });
}
