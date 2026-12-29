import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/due_load.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'package:context_hub_client/ui/look/buttons.dart' show HubLink;

import 'blocks_day_close_withdraw_test.dart' show nextKey;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'progress_test.dart' show withProgress;
import 'recurring_ask_preferences_test.dart' show openSchedule;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// 本体の`due_load`（既定の数え方。[maxItems]だけ変えられる）を対応表に書く。
Map<String, String> withDueLoad(Map<String, String> files, {int maxItems = 5}) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['due_load'] = {
    'days': 14,
    'max_items': maxItems,
    'max_hours': 4,
    'effort_hours': {'quick': 0.25, 'hour': 1, 'half-day': 4},
  };
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// 項目一覧の[index]番目の項目に、期日（と繰り返し・手間の目安）を付ける。
Map<String, String> withDue(
  Map<String, String> files,
  int index,
  String due, {
  String? effort,
  Map<String, Object?>? repeat,
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['schedule'] = {
    'id': 'SCH-01M7AAAAAAAAAAAAAAAAAAAA${index.toString().padLeft(2, '0')}',
    'due': due,
    'review_after': null,
    'repeat': ?repeat,
  };
  if (effort != null) item['effort'] = effort;
  return {...files, path: jsonEncode(items)};
}

NowItemRef ref(
  String key,
  String? due, {
  RepeatRule? repeat,
  String? effort,
  String? firmness,
}) => NowItemRef(
  key: key,
  section: 'next',
  label: '',
  text: key,
  inputId: 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
  due: due,
  repeat: repeat,
  effort: effort,
  firmness: firmness,
);

const settings = DueLoadSettings(
  days: 14,
  maxItems: 3,
  maxHours: 4,
  effortHours: {'quick': 0.25, 'hour': 1, 'half-day': 4},
);

void main() {
  test('本体の数え方を読み、形の合わない数え方は使わない', () {
    final parsed = DueLoadSettings.tryParse({
      'days': 14,
      'max_items': 5,
      'max_hours': 4,
      'effort_hours': {'quick': 0.25, 'hour': 1, 'half-day': 4, 'later': 8},
    })!;
    expect((parsed.days, parsed.maxItems, parsed.maxHours), (14, 5, 4.0));
    expect(parsed.effortHours['half-day'], 4.0);
    for (final bad in [
      null,
      {'days': 0, 'max_items': 5, 'max_hours': 4, 'effort_hours': {}},
      {'days': 61, 'max_items': 5, 'max_hours': 4, 'effort_hours': {}},
      // 知っている3段階がそろっていない。
      {
        'days': 14,
        'max_items': 5,
        'max_hours': 4,
        'effort_hours': {'quick': 0.25},
      },
      {
        'days': 14,
        'max_items': '5',
        'max_hours': 4,
        'effort_hours': {'quick': 0.25, 'hour': 1, 'half-day': 4},
      },
    ]) {
      expect(DueLoadSettings.tryParse(bad), isNull, reason: '$bad');
    }
    // 対応表に数え方のない（対応前の）本体では、重なる日を示さない。
    final files = fixtureFiles();
    final features =
        jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>
          ..remove('due_load');
    files[intakeFeaturesPath] = jsonEncode(features);
    expect(
      HubRepository(fixture()).intakeFeatures.dueLoad?.days,
      14,
      reason: '本体が書くサンプルには数え方がある',
    );
    final repo = HubRepository(fixture(files));
    expect(repo.intakeFeatures.dueLoad, isNull);
    expect(dueLoadOf(repo, '2026-12-14'), isNull);
  });

  test('日ごとの件数と手間を本体と同じ規則で数える（定例の次の回・毎月の日・毎日の定例・期限切れ）', () {
    // 本体のdueLoad（packages/core/src/item-load.ts）に同じ項目を渡した結果と同じになる。
    final load = dueLoad(
      [
        (scope: 'p', item: ref('a', '2026-12-16', effort: 'half-day')),
        (scope: 'p', item: ref('b', '2026-12-16', effort: 'hour')),
        (
          scope: 'p',
          item: ref('c', '2026-12-10', repeat: const RepeatRule('week', 1)),
        ),
        (
          scope: 'p',
          item: ref(
            'd',
            '2026-12-16',
            repeat: const RepeatRule('day', 1),
            effort: 'hour',
          ),
        ),
        (
          scope: 'p',
          item: ref(
            'e',
            '2026-11-16',
            repeat: const RepeatRule('month', 1, null, 16),
          ),
        ),
        (scope: 'p', item: ref('f', '2026-12-13', effort: 'quick')),
        (scope: unassignedScope, item: ref('g', '2026-12-16', effort: 'quick')),
        (
          scope: 'p',
          item: ref(
            'h',
            '2026-12-14',
            repeat: RepeatRule.onWeekdays(const [1, 3]),
            effort: 'quick',
          ),
        ),
      ],
      '2026-12-14',
      settings,
    );
    expect(load.days, hasLength(14));
    expect(
      [
        for (final d in load.days)
          if (d.count > 0)
            '${d.date} ${d.items.map((x) => x.item.key + (x.round ? '*' : '')).join(',')} ${d.label} ${d.crowded}',
      ],
      [
        '2026-12-14 h 1件・手間 約15分 false',
        '2026-12-16 g,a,b,e*,h* 5件・手間 約5.5時間（目安なし1件） true',
        '2026-12-17 c* 1件（手間の目安なし） false',
        '2026-12-21 h* 1件・手間 約15分 false',
        '2026-12-23 h* 1件・手間 約15分 false',
        '2026-12-24 c* 1件（手間の目安なし） false',
      ],
    );
    expect(load.everyDay.map((x) => x.item.key), ['d']);
    expect(load.crowded.map((d) => d.date), ['2026-12-16']);
    expect(
      load.rule,
      '今後14日のうち、期日が1日3件を超えるか、手間の目安の合計が4時間を超えるか、「必ず」の期日が2件以上ある日',
    );
  });

  test('毎月の定例は本人が付けた日を覚え、短い月は月末に丸めて次の月で戻す', () {
    const monthly = RepeatRule('month', 1, null, 31);
    expect(advanceDue('2027-01-31', monthly), '2027-02-28');
    expect(advanceDue('2027-02-28', monthly), '2027-03-31');
    // 日を覚えていない記録は、期日の日を使う。
    expect(
      advanceDue('2027-02-28', const RepeatRule('month', 1)),
      '2027-03-28',
    );
    expect(
      RepeatRule.parse({'unit': 'month', 'every': 1, 'day': 31}).monthDay,
      31,
    );
    // 日は依頼に送らず、繰り返しの比べ方にも使わない。
    expect(monthly.toJson(), {'unit': 'month', 'every': 1});
    expect(monthly, const RepeatRule('month', 1));
    expect(hoursLabel(0.25), '15分');
    expect(hoursLabel(5.25), '5.3時間');
    expect(hoursLabel(4), '4時間');
  });

  test('期日を選んだ日にこの項目を置いたときの件数と、重なるなら近くの空いている日', () {
    final load = dueLoad(
      [
        for (final k in ['a', 'b', 'c'])
          (scope: 'p', item: ref(k, '2026-12-16', effort: 'hour')),
        (scope: 'p', item: ref('x', '2026-12-17')),
        for (final k in ['y1', 'y2', 'y3'])
          (scope: 'p', item: ref(k, '2026-12-15')),
      ],
      '2026-12-14',
      settings,
    );
    final item = ref('new', null, effort: 'quick');
    final crowded = dueLoadPlacement(load, '2026-12-16', 'p', item)!;
    expect(
      (crowded.count, crowded.hours, crowded.crowded, crowded.others),
      (4, 3.25, true, 3),
    );
    // 近い順（同じ近さなら後の日）。12-15は3件あって入れると重なるので選ばない。
    expect(crowded.free, ['2026-12-17', '2026-12-18']);
    // すでにその日に数えている項目自身は二重に数えない。
    final a = load.on('2026-12-16')!.items.first.item;
    final same = dueLoadPlacement(load, '2026-12-16', 'p', a)!;
    expect((same.count, same.crowded), (3, false));
    expect(same.free, isEmpty);
    // 期間の外は示さない。
    expect(dueLoadPlacement(load, '2027-02-01', 'p', item), isNull);
    // 「必ず」を選んでいるときは、その日の「必ず」と合わせて数える（2件で重なる日）。
    final firmLoad = dueLoad(
      [(scope: 'p', item: ref('f', '2026-12-17', firmness: 'firm'))],
      '2026-12-14',
      settings,
    );
    final soft = dueLoadPlacement(firmLoad, '2026-12-17', 'p', item)!;
    expect((soft.crowded, soft.firm), (false, 1));
    final firm = dueLoadPlacement(
      firmLoad,
      '2026-12-17',
      'p',
      item,
      firm: true,
    )!;
    expect((firm.crowded, firm.firm), (true, 2));
    expect(firm.free, ['2026-12-18', '2026-12-16']);
    // 毎日・平日の定例は日ごとの判定に数えないので示さない。
    expect(
      dueLoadPlacement(
        load,
        '2026-12-16',
        'p',
        item,
        repeat: RepeatRule.workdays,
      ),
      isNull,
    );
    // 定例の項目は、後の回も含めてどの日からも自分を除いてから置く。
    final weekly = ref(
      'w',
      '2026-12-15',
      repeat: const RepeatRule('week', 1),
      effort: 'hour',
    );
    final withWeekly = dueLoad(
      [
        (scope: 'p', item: weekly),
        for (final k in ['a', 'b', 'c'])
          (scope: 'p', item: ref(k, '2026-12-22')),
      ],
      '2026-12-14',
      settings,
    );
    expect(withWeekly.on('2026-12-22')!.count, 4);
    final moved = dueLoadPlacement(withWeekly, '2026-12-22', 'p', weekly)!;
    expect((moved.count, moved.crowded), (4, true));
    expect(dueLoadPlacement(withWeekly, '2026-12-15', 'p', weekly)!.count, 1);
  });

  test('作業したAIの名指しを読み、取りかかり中の止まった日数はその日からも数える', () {
    var files = withProgress(fixtureFiles(), 0, since: '2026-11-01');
    final path = '90_system/now-items/$projectId.json',
        items = jsonDecode(files[path]!) as Map<String, dynamic>;
    final list = items['items'] as List;
    (list[0] as Map)['worked'] = {
      'on': '2026-11-20',
      'input_id': 'IN-01M2DSFVQMH65989604KSVE1PV',
      'state': 'progressed',
      'tool': 'Claude Code',
    };
    // 形の合わない名指しは、その項目の名指しだけを出さない。
    (list[1] as Map)['worked'] = {'on': '11/20', 'state': 'progressed'};
    files = {...files, path: jsonEncode(items)};
    final repo = HubRepository(fixture(files));
    final item = repo.projects[projectId]!.nowItems.first;
    expect(repo.problemPaths, isEmpty);
    expect(item.worked?.state, 'progressed');
    expect(workedLabel(item), '作業したAI（Claude Code）が2026-11-20に「進めた」と添えた');
    expect(repo.projects[projectId]!.nowItems[1].worked, isNull);
    expect(progressMoved(item), '2026-11-20');
    // 印は11-01のまま。名指しから13日なら止まっていない、14日で止まっている。
    expect(progressStale(item, '2026-12-03', 14), isFalse);
    expect(progressStale(item, '2026-12-04', 14), isTrue);
    expect(
      progressDetail(item, '2026-12-04', 14),
      '取りかかり中 2026-11-01から33日・14日更新なし',
    );
  });

  test('作業要約が名指しした項目の経緯に、作業したAIの作業を並べる', () {
    var files = fixtureFiles();
    const summaryId = 'IN-01M7AAAAAAAAAAAAAAAAAAAW01';
    files['00_inbox/2026-11-21_$summaryId.md'] = [
      '---',
      'schema_version: 1',
      'id: $summaryId',
      'kind: work-summary',
      'origin: ai-self-report',
      'project: $projectId',
      'tool: Claude Code',
      'source: mcp',
      'source_event_id: work-1',
      'occurred_at: 2026-11-21T01:00:00Z',
      'received_at: 2026-11-21T01:00:01Z',
      'worked_items:',
      '  - key: $nextKey',
      '    state: maybe-done',
      '    quote: 検索の確認を終えた',
      '  - key: ${'0' * 64}',
      '    state: progressed',
      '---',
      '検索の確認を終えた。',
      '',
    ].join('\n');
    // ほかのプロジェクトの作業要約は数えない。
    files['00_inbox/2026-11-22_IN-01M7AAAAAAAAAAAAAAAAAAAW02.md'] =
        files['00_inbox/2026-11-21_$summaryId.md']!
            .replaceAll(summaryId, 'IN-01M7AAAAAAAAAAAAAAAAAAAW02')
            .replaceAll('project: $projectId', 'project: other-project');
    final repo = HubRepository(fixture(files));
    expect(repo.problemPaths, isEmpty);
    final item = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == nextKey,
    );
    final work = [
      for (final e in repo.itemTimeline(projectId, item))
        if (e.kind == 'work') e,
    ];
    expect(work.map((e) => (e.label, e.id, e.former)), [
      ('作業したAI（Claude Code）が作業要約で「終えたかも」と添えた', summaryId, false),
    ]);
  });

  testWidgets('期日が重なる日をホーム・次の一手・期日の画面で示し、空いている日を選べる', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final today = hubToday(), crowdedDay = addScheduleDays(today, 2);
    // 1日1件を目安にし、2件を同じ日に置く。
    var files = withDueLoad(fixtureFiles(), maxItems: 1);
    files = withDue(files, 0, crowdedDay, effort: 'hour');
    files = withDue(files, 1, crowdedDay);
    // 作業したAIが1つめの項目を進めたと名指ししている。
    final path = '90_system/now-items/$projectId.json',
        items = jsonDecode(files[path]!) as Map<String, dynamic>;
    ((items['items'] as List)[0] as Map)['worked'] = {
      'on': today,
      'input_id': 'IN-01M2DSFVQMH65989604KSVE1PV',
      'state': 'progressed',
    };
    files = {...files, path: jsonEncode(items)};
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
    expect(find.byKey(const Key('home-due-load')), findsOneWidget);
    expect(find.byKey(Key('home-due-load-$crowdedDay')), findsOneWidget);
    expect(find.textContaining('2件・手間 約1時間（目安なし1件）'), findsOneWidget);
    await tester.tap(find.byKey(Key('home-due-load-$crowdedDay')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('next-due-load')), findsOneWidget);
    expect(
      tester
          .widget<HubLink>(find.byKey(Key('next-due-load-$crowdedDay')))
          .label,
      '${nextDate(crowdedDay, today, weekday: true)} 2件・手間 約1時間（目安なし1件）',
    );
    // 作業したAIが進めたことは、行を押した右の欄に出す。
    final first = c.repository!.projects[projectId]!.nowItems.first;
    await openNextRow(tester, first.key.substring(0, 12));
    expect(
      tester
          .widget<Text>(
            find.byKey(Key('worked-label-${first.key.substring(0, 12)}')),
          )
          .data,
      '作業したAIが$todayに「進めた」と添えた',
    );

    // 3つめの項目（未解決）に同じ日を選ぶと、重なることと近くの空いている日を示す。
    final open = c.repository!.projects[projectId]!.nowItems[2],
        tag = open.key.substring(0, 12);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('next-section')),
        matching: find.textContaining('未解決'),
      ),
    );
    await tester.pumpAndSettle();
    await openSchedule(tester, tag);
    await tester.enterText(find.byKey(const Key('schedule-due')), crowdedDay);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('schedule-load'))).data,
      contains('この項目を入れて3件・手間 約1時間になり、期日が重なる日です'),
    );
    final next = addScheduleDays(crowdedDay, 1);
    await tester.tap(find.byKey(Key('schedule-load-free-$next')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('schedule-due')))
          .controller!
          .text,
      next,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('schedule-load'))).data,
      contains('にほかの期日はありません'),
    );
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();

    // 週次レビューの「期日」の段にも、重なる日と項目を並べる。
    await tester.tap(find.byKey(const Key('nav-digest')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('digest-weekly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('weekly-step-dates')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly-due-load')), findsOneWidget);
    expect(find.byKey(Key('weekly-due-load-$crowdedDay')), findsOneWidget);
  });
}
