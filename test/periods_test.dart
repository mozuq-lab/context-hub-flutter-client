import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/periods.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'decisions_test.dart' show request, res, syncRequests, write;
import 'fixtures.dart';
import 'item_options_test.dart' show open, refused;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

/// 月と年のふりかえり（`90_system/periods/`）と、本人のひとこと（`90_system/period-notes/`）。
Map<String, Object?> month(
  String month, {
  int inputs = 0,
  int occurrences = 0,
  int extraResolved = 0,
  bool complete = true,
  Map<String, Object?> lists = const {},
}) {
  final resolved = lists['resolved'] as List? ?? const [];
  return {
    'schema_version': 1,
    'month': month,
    'timezone': 'Asia/Tokyo',
    'complete': complete,
    'generated_at': '2026-12-25T00:00:00.000Z',
    'counts': {
      'inputs': inputs,
      'resolved': resolved.length + extraResolved,
      'occurrences': occurrences,
    },
    for (final k in const [
      'finished',
      'milestones',
      'goals',
      'decisions',
      'checks',
      'metrics',
      'resolved',
    ])
      k: lists[k] ?? const [],
    'projects': [
      {
        'project_id': projectId,
        'project': '庭の計画',
        'inputs': inputs,
        'resolved': resolved.length,
        'occurrences': occurrences,
      },
    ],
  };
}

const inProject = {'project_id': projectId, 'project': '庭の計画'};
Map<String, Object?> done(String text, String on, {int? days, String? reason}) => {
  ...inProject,
  'section': 'next',
  'text': text,
  'on': on,
  'progress_days': ?days,
  'reason': ?reason,
};
Map<String, Object?> metric(String start, num from, String end, num to) => {
  ...inProject,
  'metric_id': 'MET-1',
  'name': '模試',
  'unit': '点',
  'direction': 'up',
  'start': {'on': start, 'value': from},
  'end': {'on': end, 'value': to},
};

Map<String, String> withPeriods(
  Map<String, String> files,
  List<Map<String, Object?>> months, {
  List<(int, String, String?)> notes = const [],
}) => {
  for (final e in files.entries)
    if (!e.key.startsWith('$periodsPath/')) e.key: e.value,
  for (final m in months) '$periodsPath/${m['month']}.json': jsonEncode(m),
  for (final (n, period, note) in notes)
    '90_system/period-notes/${noteId(n)}.json': jsonEncode({
      'schema_version': 1,
      'id': noteId(n),
      'period': period,
      'note': note,
      'source': 'cli',
      'created_at': '2026-12-01T00:00:00.000Z',
    }),
};
String noteId(int n) => 'PN-01M7${'$n'.padLeft(22, '0')}';

Future<(HubController, MemoryUIAccess)> pumpDays(
  WidgetTester tester,
  Map<String, String> files, {
  String page = 'days',
}) async {
  tester.view.physicalSize = const Size(1200, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final access = MemoryUIAccess()..current = fixture(files);
  await access.init();
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await tester.pumpWidget(ContextHubApp(controller: c));
  await c.useSample();
  c.openPage(page);
  await tester.pumpAndSettle();
  return (c, access);
}

void main() {
  test('月のまとめを読み、年は足し合わせる', () {
    final repo = HubRepository(
      fixture(
        withPeriods(fixtureFiles(), [
          month(
            '2026-08',
            inputs: 3,
            lists: {
              'finished': [
                {...inProject, 'on': '2026-08-03', 'note': '一度終えた'},
              ],
              'metrics': [metric('2026-08-01', 40, '2026-08-30', 52.5)],
              'resolved': [done('短い用事', '2026-08-02')],
            },
          ),
          month(
            '2026-11',
            inputs: 2,
            occurrences: 1,
            extraResolved: 4,
            lists: {
              'finished': [
                {...inProject, 'on': '2026-11-20', 'note': 'もう一度終えた'},
              ],
              'goals': [
                {'title': '冬まで', 'outcome': 'achieved', 'on': '2026-11-30'},
              ],
              'decisions': [
                {
                  ...inProject,
                  'resolution_id': res(1),
                  'question': 'どこに植えるか',
                  'on': '2026-11-05',
                  'chosen': '南側',
                  'reason': '日当たり',
                },
              ],
              'checks': [
                {
                  ...inProject,
                  'resolution_id': res(2),
                  'question': '苗を買うか',
                  'decided_on': '2026-08-05',
                  'outcome': 'good',
                  'on': '2026-11-06',
                  'note': '早く育った',
                },
              ],
              'metrics': [metric('2026-08-30', 52.5, '2026-11-20', 72)],
              'resolved': [
                done('長い用事', '2026-11-20', days: 9),
                done('決めた用事', '2026-11-21', reason: '日当たり'),
                done('短い用事', '2026-11-02', days: 2),
              ],
            },
          ),
        ]),
      ),
    );
    expect(repo.warnings, isEmpty);
    expect(repo.periodMonths, ['2026-08', '2026-11']);
    final m = repo.periodSummary('2026-11');
    expect(m.counts.text, 'メモ2件・片付けたこと7件・繰り返しの回1件');
    expect(m.decisions.single.detail, '「南側」・理由: 日当たり');
    expect(m.checks.single.detail, 'よかった・早く育った');
    expect(m.goals.single.detail, '達成');
    expect(m.metrics.single.text, '52.5 → 72点（2026-08-30〜2026-11-20）');
    expect(
      [for (final r in m.resolved) (r.text, r.detail, r.highlight)],
      [
        ('長い用事', '取りかかり中9日', true),
        ('決めた用事', '理由: 日当たり', true),
        ('短い用事', null, false),
      ],
    );
    final y = repo.periodSummary('2026', now: DateTime.utc(2027, 1, 2));
    expect(y.complete, isTrue);
    expect(y.months.length, 12);
    expect(y.months['2026-09']!.total, 0);
    expect((y.counts.inputs, y.counts.resolved), (5, 8));
    // もう一度終えたプロジェクトは後の1件だけ、数字は最初の月の始めと最後の月の終わり。
    expect(y.finished.single.on, '2026-11-20');
    expect(y.metrics.single.text, '40 → 72点（2026-08-01〜2026-11-20）');
    expect(y.projects.single.counts.inputs, 5);
    expect(
      [for (final r in y.resolved) r.text],
      ['長い用事', '決めた用事', '短い用事', '短い用事'],
    );
    expect(repo.periodSummary('2025').isEmpty, isTrue);
  });

  test('形の違うまとめは注意を出して除き、ひとことは最後の記録を使う', () {
    final repo = HubRepository(
      fixture({
        ...withPeriods(
          fixtureFiles(),
          [month('2026-10', inputs: 1)],
          notes: [
            (1, '2026-09', '最初'),
            (2, '2026-09', '書き直した'),
            (3, '2026-10', '消す前'),
            (4, '2026-10', null),
            (5, '2025', '去年'),
          ],
        ),
        '$periodsPath/2026-08.json': '{"schema_version":1,"month":"2026-07"}',
      }),
    );
    expect(repo.warnings.single, contains('$periodsPath/2026-08.json'));
    expect(repo.periodNotes, {'2026-09': '書き直した', '2025': '去年'});
    // 前のひとことは、同じ種類（月なら月）の期間から選ぶ。
    expect(previousPeriodNote(repo.periodNotes, '2026-11')!.period, '2026-09');
    expect(previousPeriodNote(repo.periodNotes, '2026')!.note, '去年');
    expect(previousPeriodNote(repo.periodNotes, '2026-09'), isNull);
  });

  test('入口は、月替わりの最初の3日と年末年始だけ、本体と同じ期間を出す', () {
    final limits = HubRepository(
      fixture(fixtureFiles()),
    ).intakeFeatures.periodReview!;
    for (final (today, expected) in [
      ('2026-11-03', ['2026-10']),
      ('2026-11-04', <String>[]),
      ('2026-12-27', <String>[]),
      ('2026-12-28', ['2026']),
      ('2027-01-01', ['2026', '2026-12']),
      ('2027-01-07', ['2026']),
      ('2027-01-08', <String>[]),
    ]) {
      expect(periodEntries(today, limits), expected, reason: today);
    }
    // 記録のない期間の入口は出さない。
    final repo = HubRepository(
      fixture(withPeriods(fixtureFiles(), [month('2026-10', inputs: 1)])),
    );
    List<String> shown(DateTime now) => [
      for (final s in repo.periodEntrySummaries(now)) s.period,
    ];
    expect(shown(DateTime.utc(2026, 11, 2)), ['2026-10']);
    expect(shown(DateTime.utc(2026, 12, 2)), isEmpty);
  });

  test('対応前の本体・まだ始まっていない期間・同じひとことには、依頼を送らない', () async {
    final files = withPeriods(
      fixtureFiles(),
      [month('2026-09', inputs: 1)],
      notes: [(1, '2026-09', '前のまま')],
    );
    final features = jsonDecode(files[intakeFeaturesPath]!) as Map
      ..remove('period_review');
    final (old, oldAccess) = await open({
      ...files,
      intakeFeaturesPath: jsonEncode(features),
    });
    expect(old.repository!.periodMonths, isEmpty);
    await refused(
      () => old.requestPeriodNote('2026-09', 'x', seen: null),
      oldAccess,
      'Mac miniの本体が月と年のふりかえりに対応していません。本体を更新してください。',
    );
    final (c, access) = await open(files);
    await refused(
      () => c.requestPeriodNote(
        shiftPeriod(hubToday().substring(0, 4), 1),
        'x',
        seen: null,
      ),
      access,
      'まだ始まっていない月・年には、ひとことを残せません。',
    );
    final seen = c.repository!.lastPeriodNoteIds['2026-09'];
    expect(seen, isNotNull);
    // 見ていたひとことが別の端末で書き直された後は、上書きも消すこともしない。
    for (final note in ['書き直す', null]) {
      await refused(
        () => c.requestPeriodNote('2026-09', note, seen: null),
        access,
        '別の端末でひとことが書き直されています。今のひとことを確かめてください。',
      );
    }
    await refused(
      () => c.requestPeriodNote('2026-09', '前のまま\n', seen: seen),
      access,
      'ひとことは今のままです。',
    );
    await refused(
      () => c.requestPeriodNote('2026-09', 'a\nb\nc\nd', seen: seen),
      access,
      'ひとことは3行・300文字以内で入力してください。',
    );
  });

  test('ひとことの依頼（書く・消す）を、固定参照の本体が受け付ける', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      final saved = await service.savePeriodNote(
        'e2222222-2222-4333-8444-555555555551',
        '2026-09',
        '水やりが続いた\n来月は植え替え\n',
      );
      final written = await protocol(
        access,
        saved.requestId,
        await write(access, 'note', fixtureFiles()),
        'note',
      );
      final repo = HubRepository(fixture(written));
      expect(repo.warnings, isEmpty);
      expect(repo.periodNotes['2026-09'], '水やりが続いた\n来月は植え替え');
      final status = repo.intake.firstWhere((i) => i.id == saved.requestId);
      expect(
        (status.state, status.detail),
        ('accepted', '2026年9月のひとことをMac miniが記録しました。'),
      );
      expect(repo.periodNoteRequestIdFor('2026-09'), isNull);
      final cleared = await service.savePeriodNote(
        'e2222222-2222-4333-8444-555555555552',
        '2026-09',
        null,
      );
      final after = HubRepository(
        fixture(
          await protocol(
            access,
            cleared.requestId,
            await write(access, 'clear', written),
            'clear',
          ),
        ),
      );
      expect(after.warnings, isEmpty);
      expect(after.periodNotes, isEmpty);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('月・年へ切り替えて読み、多い月は先に読むものだけを出す', (tester) async {
    final this_ = hubToday().substring(0, 7), last = shiftPeriod(this_, -1);
    final (_, _) = await pumpDays(
      tester,
      withPeriods(
        fixtureFiles(),
        [
          month(last, inputs: 4),
          month(
            this_,
            inputs: 2,
            complete: false,
            lists: {
              'resolved': [
                done('長い用事', '$this_-01', days: 9),
                for (var i = 0; i < 11; i++) done('短い用事$i', '$this_-01'),
              ],
            },
          ),
        ],
        notes: [(1, last, '前の月のひとこと')],
      ),
    );
    expect(find.byKey(const Key('period-title')), findsNothing);
    await tester.tap(find.byKey(const Key('day-span-month')));
    await tester.pumpAndSettle();
    expect(find.text('${periodLabel(this_)}（途中）'), findsOneWidget);
    expect(find.text('前の月のひとこと'), findsOneWidget);
    expect(find.text('長い用事'), findsOneWidget);
    expect(find.text('短い用事0'), findsNothing);
    await tester.tap(find.byKey(const Key('period-resolved-more')));
    await tester.pumpAndSettle();
    expect(find.text('短い用事10'), findsOneWidget);
    // 前の月へ移ると、そのひとことは「今回のひとこと」に出る。
    await tester.tap(find.byKey(const Key('day-month-previous')));
    await tester.pumpAndSettle();
    expect(find.text(periodLabel(last)), findsWidgets);
    expect(find.byKey(const Key('period-note-text')), findsOneWidget);
    expect(find.byKey(const Key('period-previous-note')), findsNothing);
    // 年の棒から月へ、行から日へ移る。
    await tester.tap(find.byKey(const Key('day-month-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('day-span-year')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('period-year-chart')), findsOneWidget);
    await tester.tap(find.byKey(Key('period-month-$this_')));
    await tester.pumpAndSettle();
    expect(find.text('${periodLabel(this_)}（途中）'), findsOneWidget);
    await tester.tap(find.text('長い用事'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('day-title')), findsOneWidget);
    expect(find.byKey(const Key('period-title')), findsNothing);
  });

  testWidgets('ひとことは秘密らしい文字列を確かめてから保存し、反映を待つ間は重ねない', (tester) async {
    final files = withPeriods(fixtureFiles(), [month('2026-09', inputs: 1)]);
    final (c, access) = await pumpDays(tester, files);
    await tester.tap(find.byKey(const Key('day-span-month')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('period-note-edit')));
    await tester.pumpAndSettle();
    final secret = 'ghp_${'a1B2' * 9}';
    await tester.enterText(
      find.byKey(const Key('period-note-input')),
      '鍵は $secret',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('period-note-submit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('secret-warning')), findsOneWidget);
    expect(access.requests, isEmpty);
    await tester.tap(find.byKey(const Key('secret-redact')));
    await tester.pumpAndSettle();
    expect(request(access, 0), containsPair('operation', 'period-note'));
    expect(
      request(access, 0),
      containsPair('period', hubToday().substring(0, 7)),
    );
    expect(access.requests.values.single, isNot(contains(secret)));
    await syncRequests(c, access, files);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('period-note-edit')), findsNothing);
    expect(find.textContaining('反映待ち'), findsWidgets);
  });

  testWidgets('対応前の本体では、日だけを読む', (tester) async {
    final files = fixtureFiles();
    final features = jsonDecode(files[intakeFeaturesPath]!) as Map
      ..remove('period_review');
    await pumpDays(tester, {
      ...files,
      intakeFeaturesPath: jsonEncode(features),
    });
    expect(find.byKey(const Key('day-title')), findsOneWidget);
    expect(find.byKey(const Key('day-span')), findsNothing);
  });
}
