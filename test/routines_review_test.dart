import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'next_actions_test.dart' show multiProjectFiles;
import 'recurring_ask_preferences_test.dart' show openMore;
import 'routines_test.dart' show withRoutine, nextIndex, withoutWeekdays;
import 'unassigned_proposals_test.dart' show sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

/// サンプルを開いたアプリ。[size]は画面の大きさ。
Future<HubController> openSample(
  WidgetTester tester,
  MemoryUIAccess access,
  Map<String, String> files, {
  Size size = const Size(1280, 2600),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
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
  return c;
}

/// プロジェクトの項目に手間の目安を付ける（本体が書く項目一覧の形）。
Map<String, String> withEffort(
  Map<String, String> files,
  String project,
  int index,
  String effort,
) {
  final path = '90_system/now-items/$project.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>;
  ((items['items'] as List)[index] as Map<String, dynamic>)['effort'] = effort;
  return {...files, path: jsonEncode(items)};
}

/// 本体の週次レビューの一覧の期日の段に、プロジェクトの項目を1件載せる。
Map<String, String> withWeeklyDated(
  Map<String, String> files,
  String project,
  int index,
  String due,
) {
  const path = '90_system/weekly-review.json';
  final list = jsonDecode(files[path]!) as Map<String, dynamic>,
      item =
          ((jsonDecode(files['90_system/now-items/$project.json']!)
                      as Map)['items']
                  as List)[index]
              as Map;
  list['dated'] = [
    {
      'scope': project,
      'item_key': item['key'],
      'section': item['section'],
      'label': item['label'],
      'text': item['text'],
      'due': due,
      'bucket': 'week',
      'review_after': null,
    },
  ];
  list['dated_total'] = 1;
  list['dated_counts'] = {'overdue': 0, 'today': 0, 'week': 1};
  return {...files, path: jsonEncode(list)};
}

void main() {
  test('間隔が7日以内の定例だけを「次の回を待っている定例」にする（本体のshortRepeatと同じ）', () {
    expect(
      [
        for (final r in [
          const RepeatRule('day', 1),
          const RepeatRule('day', 7),
          const RepeatRule('day', 8),
          const RepeatRule('week', 1),
          RepeatRule.workdays,
          const RepeatRule('week', 2),
          const RepeatRule('month', 1),
          const RepeatRule('month', 3),
        ])
          r.shortInterval,
      ],
      [true, true, false, true, true, false, false, false],
    );
    final tomorrow = addScheduleDays(hubToday(), 1);
    final files = multiProjectFiles(), index = nextIndex(files, projectId);
    NowItemRef routine(Map<String, Object> repeat) =>
        HubRepository(
          fixture(
            withRoutine(files, projectId, index, due: tomorrow, repeat: repeat),
          ),
        ).projects[projectId]!.nowItems[index];
    expect(
      awaitingRound(routine(const {'unit': 'week', 'every': 1}), hubToday()),
      isTrue,
    );
    expect(
      awaitingRound(
        routine(const {'unit': 'month', 'every': 1, 'day': 1}),
        hubToday(),
      ),
      isFalse,
    );
    expect(
      awaitingRound(routine(const {'unit': 'week', 'every': 2}), hubToday()),
      isFalse,
    );
  });

  test('曜日を外す依頼にはweekdays: nullを添え、本体は曜日のない毎週として記録する', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(
            fixture(files),
          ).projects[projectId]!.nowItems.first;
      final service = CaptureService(access, location);
      final weekday = await service.saveItemSchedule(
        '81111111-2222-4333-8444-555555555571',
        projectId,
        item,
        '2026-12-04',
        null,
        withRepeat: true,
        repeat: RepeatRule.workdays,
      );
      final scheduled = HubRepository(
        fixture(
          await protocol(
            access,
            weekday.requestId,
            'assets/sample.json',
            'drop-one',
          ),
        ),
      );
      final listed = scheduled.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(listed.repeat, RepeatRule.workdays);
      // 曜日のない毎週を送ると本体は今の曜日を保つので、曜日を外すことをnullで示す。
      final dropped = await service.saveItemSchedule(
        '81111111-2222-4333-8444-555555555572',
        projectId,
        listed,
        '2026-12-04',
        null,
        withRepeat: true,
        repeat: const RepeatRule('week', 1),
      );
      expect(
        parseMarkdown(
          (await access.readRequest(location, dropped.requestId))!,
        ).meta['repeat'],
        {'unit': 'week', 'every': 1, 'weekdays': null},
      );
      final synced = await protocol(
        access,
        dropped.requestId,
        '${access.directory.path}/drop-one.json',
        'drop-two',
      );
      final schedule =
          ((jsonDecode(synced['90_system/now-items/$projectId.json']!)
                      as Map)['items']
                  as List)
              .cast<Map>()
              .firstWhere((i) => i['key'] == item.key)['schedule'];
      expect(schedule['repeat'], {'unit': 'week', 'every': 1});
      expect((schedule as Map).containsKey('weekdays'), isFalse);
      final repo = HubRepository(fixture(synced));
      expect(repo.warnings, isEmpty);
      expect(
        repo.projects[projectId]!.nowItems
            .firstWhere((i) => i.key == item.key)
            .repeat,
        const RepeatRule('week', 1),
      );
      // 曜日の付いていない項目では、これまでどおりweekdaysを添えない。
      final plain = await service.saveItemSchedule(
        '81111111-2222-4333-8444-555555555573',
        projectId,
        item,
        '2026-12-04',
        null,
        withRepeat: true,
        repeat: const RepeatRule('week', 1),
      );
      expect(
        parseMarkdown(
          (await access.readRequest(location, plain.requestId))!,
        ).meta['repeat'],
        {'unit': 'week', 'every': 1},
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('曜日を知らない本体でも、曜日の付いた定例の期日だけを直せる（繰り返しは送らない）', (tester) async {
    final access = MemoryUIAccess();
    // 2026-12-07は月曜。
    final files = withoutWeekdays(
      withRoutine(
        fixtureFiles(),
        projectId,
        0,
        due: '2026-12-07',
        weekdays: [1, 2, 3, 4, 5],
      ),
    );
    final c = await openSample(
      tester,
      access,
      files,
      size: const Size(1280, 1200),
    );
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    final short = c.repository!.projects[projectId]!.nowItems.first.key
        .substring(0, 12);
    await openMore(tester, short);
    await tester.tap(find.byKey(Key('schedule-$short')));
    await tester.pumpAndSettle();
    // 付いている曜日の指定は、選べる札にない繰り返しとしてそのまま示す。
    expect(
      tester
          .widget<ChoiceChip>(
            find.byKey(const Key('schedule-repeat-week-1-12345')),
          )
          .selected,
      isTrue,
    );
    await tester.enterText(find.byKey(const Key('schedule-due')), '2026-12-09');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('schedule-save')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['due'], '2026-12-09');
    expect(request.containsKey('repeat'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('曜日の定例を選んだまま期日を変えると曜日に合わせ、期日を消すと繰り返しの選択も外す', (tester) async {
    final access = MemoryUIAccess();
    final files = withRoutine(fixtureFiles(), projectId, 0, due: '2026-12-05');
    final c = await openSample(
      tester,
      access,
      files,
      size: const Size(1280, 1200),
    );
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
    await tester.tap(find.byKey(const Key('schedule-repeat-workdays')));
    await tester.pumpAndSettle();
    // 平日も曜日の指定なので、曜日の札を出している間は「曜日を選ぶ」も点く。
    expect((chip('workdays').selected, chip('weekdays').selected), (
      true,
      true,
    ));
    // 2026-12-12は土曜。平日の定例では次の月曜に合わせる。
    await tester.enterText(find.byKey(const Key('schedule-due')), '2026-12-12');
    await tester.pumpAndSettle();
    expect(due(), '2026-12-14');
    // 期日を消すと繰り返しの選択も外れ、入れ直しても前の選択は戻らない。
    await tester.tap(find.byKey(const Key('schedule-due-clear')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('schedule-due')), '2026-12-12');
    await tester.pumpAndSettle();
    expect(due(), '2026-12-12');
    expect(chip('none').selected, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2週ごと・毎月の定例は、ふつうの期日と同じく「期日のあるもの」に出す', (tester) async {
    final today = hubToday(), soon = addScheduleDays(today, 3);
    var files = multiProjectFiles();
    files = withRoutine(
      files,
      'side-app',
      nextIndex(files, 'side-app'),
      due: soon,
      repeat: {'unit': 'month', 'every': 1, 'day': int.parse(soon.substring(8))},
    );
    await openSample(tester, MemoryUIAccess(), files);
    await tester.tap(find.byKey(const Key('home-next')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('next-due')), findsOneWidget);
    expect(find.textContaining('設定画面を作る。'), findsOneWidget);
    expect(find.byKey(const Key('next-routines')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('次の回を待っている定例だけに付いた目安は、絞り込みの札に出さない', (tester) async {
    final tomorrow = addScheduleDays(hubToday(), 1);
    var files = multiProjectFiles();
    final index = nextIndex(files, projectId);
    files = withEffort(
      withRoutine(files, projectId, index, due: tomorrow),
      projectId,
      index,
      'quick',
    );
    await openSample(tester, MemoryUIAccess(), files);
    await tester.tap(find.byKey(const Key('home-next')));
    await tester.pumpAndSettle();
    // 選んでも何も並ばない札は出さない。定例は、下にたたんだまま残る。
    expect(find.byKey(const Key('next-filters')), findsNothing);
    expect(find.text('次の回を待っている定例 1件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('プロジェクト未定の定例も「次の回を待っている定例」にたたみ、開くとプロジェクト未定と示す', (t) async {
    final tomorrow = addScheduleDays(hubToday(), 1);
    final synced = (await t.runAsync(() async {
      final access = TempAccess();
      await access.init();
      try {
        final saved = await CaptureService(access, location).saveAction(
          'a1111111-2222-4333-8444-777777777781',
          unassignedScope,
          '燃えるゴミを出す',
          due: tomorrow,
          repeat: const RepeatRule('day', 1),
        );
        return await protocol(
          access,
          saved.requestId,
          'test/fixtures/unassigned-and-proposals.json',
          'routine-unassigned',
        );
      } finally {
        await access.directory.delete(recursive: true);
      }
    }))!;
    final a = MemoryUIAccess(), c = await sample(t, a, synced);
    final item = c.repository!.unassignedOwnActions.single;
    expect(awaitingRound(item, hubToday()), isTrue);
    await t.tap(find.byKey(const Key('home-unassigned')));
    await t.pumpAndSettle();
    expect(find.text('次の回を待っている定例 1件'), findsOneWidget);
    expect(find.byKey(const Key('next-unassigned')), findsNothing);
    final row = find.byKey(Key('next-row-${item.key.substring(0, 12)}'));
    expect(row, findsNothing);
    await t.tap(find.byKey(const Key('next-routines')));
    await t.pumpAndSettle();
    expect(
      find.descendant(of: row, matching: find.textContaining('プロジェクト未定')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('週次レビューの期日の段に、次の回を待っている定例を出さない（古い本体の一覧でも）', (tester) async {
    final tomorrow = addScheduleDays(hubToday(), 1);
    for (final (repeat, shown) in [
      (const <String, Object>{'unit': 'week', 'every': 1}, false),
      (<String, Object>{
        'unit': 'month',
        'every': 1,
        'day': int.parse(tomorrow.substring(8)),
      }, true),
    ]) {
      final base = fixtureFiles(), index = nextIndex(base, projectId);
      final files = withWeeklyDated(
        withRoutine(base, projectId, index, due: tomorrow, repeat: repeat),
        projectId,
        index,
        tomorrow,
      );
      await openSample(
        tester,
        MemoryUIAccess(),
        files,
        size: const Size(1280, 1600),
      );
      await tester.tap(find.byKey(const Key('nav-digest')).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('digest-weekly')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('weekly-step-dates')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('weekly-dates-empty')),
        shown ? findsNothing : findsOneWidget,
      );
      expect(find.textContaining('7日以内 $tomorrow'), shown ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
    expect(tester.takeException(), isNull);
  });
}
