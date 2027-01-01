import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart'
    show addScheduleDays, digest, hubToday;
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';

import 'capture_test.dart' show TempAccess, location;
import 'confirm_page_test.dart' show settleCard, startConfirm, text;
import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId, withoutOperations;
import 'nav_helpers.dart';
import 'next_access.dart' show press;
import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

final cn1 = ulidId('CN', 1), cn2 = ulidId('CN', 2), cn3 = ulidId('CN', 3);

/// 本体が書く形の、懸念の並びの記録を足す。
Map<String, String> withConcerns(
  Map<String, String> files,
  List<Map<String, Object?>> concerns, {
  int n = 1,
  String? base,
  List<Map<String, Object?>> closed = const [],
}) {
  final id = ulidId('PCN', n);
  return {
    ...files,
    '90_system/project-concerns/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'project_id': projectId,
      'concerns': concerns,
      'closed': closed,
      'base': base,
      'source': 'cli',
      'changed_at': '2026-12-01T00:00:00.000Z',
    }),
  };
}

/// 締切（重さ大・見直す日が[reviewOn]・備えあり）と、体調（重さ小・見直す日なし）の2つの並び。
Map<String, String> twoConcerns({
  Map<String, String>? files,
  String reviewOn = '2026-12-10',
  String since = '2026-11-01',
}) => withConcerns(files ?? fixtureFiles(), [
  {
    'id': cn1,
    'text': '印刷所の締切に間に合わない',
    'sign': '第3章が月末に終わっていない',
    'prep': '印刷所に1週間の延長を相談する',
    'weight': 'high',
    'review_on': reviewOn,
    'since': since,
  },
  {'id': cn2, 'text': '体調を崩す', 'weight': 'low', 'since': since},
]);

void main() {
  test('前の今ごろの日の選び方は本体（lookingBackDates）と同じ', () {
    // 本体で同じ日から求めた結果。
    expect(lookingBackDates('2026-12-15', 1), ['2026-11-15']);
    expect(lookingBackDates('2026-12-15', 12), ['2025-12-15']);
    // その月にない日にちは出さない。
    expect(lookingBackDates('2027-03-31', 1), isEmpty);
    expect(lookingBackDates('2028-02-29', 12), isEmpty);
    expect(lookingBackDates('2026-12-31', 6), isEmpty);
    expect(lookingBackDates('2026-05-31', 3), isEmpty);
    // 今日が月の最終日なら、前の月の残りの日をまとめて出す。
    expect(lookingBackDates('2027-02-28', 1), [
      '2027-01-28',
      '2027-01-29',
      '2027-01-30',
      '2027-01-31',
    ]);
    expect(lookingBackDates('2027-02-28', 12), ['2026-02-28']);
    expect([1, 3, 6, 12, 24].map(lookingBackLabel), [
      '1か月前',
      '3か月前',
      '半年前',
      '1年前',
      '2年前',
    ]);
  });

  test('前の今ごろは、その日のメモ・作業要約を1日に決まった数まで出す', () {
    final repo = HubRepository(fixture());
    final features = repo.intakeFeatures.lookingBack!;
    expect(features.months, [1, 3, 6, 12]);
    expect(features.perDay, 2);
    final month = repo.lookingBack('2026-10-14');
    expect(month.map((d) => (d.months, d.label, d.date)), [
      (1, '1か月前', '2026-09-14'),
    ]);
    final day = month.single;
    expect(day.inputs, hasLength(2));
    expect(day.total, greaterThan(2));
    expect(
      day.inputs.every(
        (i) => i.root.kind == 'memo' || i.root.kind == 'work-summary',
      ),
      isTrue,
    );
    expect(repo.lookingBack('2026-12-14').single.months, 3);
    expect(repo.lookingBack('2026-10-13'), isEmpty);
  });

  test('懸念の並びを読み、見直す日が来たもの・長く見直していない重いものを選ぶ', () {
    final repo = HubRepository(fixture(twoConcerns()));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.concerns, isTrue);
    final list = repo.concernsOf(projectId)!;
    expect(list.concerns.map((c) => (c.id, c.weight, c.reviewOn)), [
      (cn1, 'high', '2026-12-10'),
      (cn2, 'low', null),
    ]);
    final high = list.concerns.first;
    expect(high.due('2026-12-09'), isFalse);
    expect(high.due('2026-12-10'), isTrue);
    // 見直す日の後に「まだある」と見直したなら、日を付け直していなくても来ていない（本体と同じ）。
    final reviewed = Concern.tryParse({
      'id': cn1,
      'text': 'a',
      'weight': 'high',
      'review_on': '2026-12-10',
      'since': '2026-11-01',
      'reviewed_on': '2026-12-11',
    })!;
    expect(reviewed.due('2026-12-20'), isFalse);
    expect(reviewed.lastLooked, '2026-12-11');
    // 重さ「大」で30日見直していなければ、見直す日が来ていなくても週次レビューに出す。
    final quiet = Concern.tryParse({
      'id': cn1,
      'text': 'a',
      'weight': 'high',
      'since': '2026-11-01',
    })!;
    expect(quiet.quiet('2026-11-30'), isFalse);
    expect(quiet.quiet('2026-12-01'), isTrue);
    expect(list.concerns.last.quiet('2027-12-01'), isFalse);
    expect(repo.dueConcernsAll('2026-12-10').map((r) => r.concern.id), [cn1]);
    expect(repo.dueConcernsAll('2026-12-09'), isEmpty);

    // 後の記録が効く。
    final later = HubRepository(
      fixture(
        withConcerns(
          twoConcerns(),
          [
            {
              'id': cn2,
              'text': '体調を崩す',
              'weight': 'low',
              'since': '2026-11-01',
            },
          ],
          n: 2,
          base: ulidId('PCN', 1),
          closed: [
            {
              'id': cn1,
              'text': '印刷所の締切に間に合わない',
              'weight': 'high',
              'outcome': 'occurred',
              'on': '2026-12-12',
            },
          ],
        ),
      ),
    );
    expect(later.concernsOf(projectId)!.concerns.single.id, cn2);
    expect(later.concernsOf(projectId)!.closed.single.outcome, 'occurred');

    // 本体が読まない形（6件・同じID・知らない重さ）は使わない。
    for (final broken in [
      withConcerns(fixtureFiles(), [
        for (var i = 1; i <= 6; i++)
          {
            'id': ulidId('CN', i),
            'text': '懸念$i',
            'weight': 'low',
            'since': '2026-11-01',
          },
      ]),
      withConcerns(fixtureFiles(), [
        {'id': cn1, 'text': 'a', 'weight': 'low', 'since': '2026-11-01'},
        {'id': cn1, 'text': 'b', 'weight': 'low', 'since': '2026-11-01'},
      ]),
      withConcerns(fixtureFiles(), [
        {'id': cn1, 'text': 'a', 'weight': 'huge', 'since': '2026-11-01'},
      ]),
    ]) {
      final r = HubRepository(fixture(broken));
      expect(r.concernsOf(projectId), isNull);
      expect(r.problemPaths, isNotEmpty);
    }
  });

  test('Dartの懸念の依頼（置く・まだある・起きた）を本体が受理し、今の並びになる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles();
      final service = CaptureService(access, location);
      // 同じ文の懸念・知らない結果は送らない。
      await expectLater(
        service.saveProjectConcerns(
          'c1111111-2222-4333-8444-555555555555',
          projectId,
          null,
          const [
            Concern(id: null, text: '締切', weight: 'high'),
            Concern(id: null, text: '締切 ', weight: 'low'),
          ],
        ),
        throwsFormatException,
      );
      final saved = await service.saveProjectConcerns(
        'c1111111-2222-4333-8444-555555555555',
        projectId,
        null,
        const [
          Concern(
            id: null,
            text: '印刷所の締切に間に合わない',
            weight: 'high',
            sign: '第3章が月末に終わっていない',
            prep: '印刷所に1週間の延長を相談する',
            reviewOn: '2027-01-10',
          ),
          Concern(id: null, text: '体調を崩す', weight: 'low'),
        ],
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.concernsRequestIdFor(projectId), saved.requestId);
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'concerns',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.concernsRequestIdFor(projectId), isNull);
      expect(
        synced
            .concernsOf(projectId)!
            .concerns
            .map((c) => (c.text, c.weight, c.reviewOn, c.prep)),
        [
          ('印刷所の締切に間に合わない', 'high', '2027-01-10', '印刷所に1週間の延長を相談する'),
          ('体調を崩す', 'low', null, null),
        ],
      );

      // 見直し: 1つは「まだある」（次の見直す日）、もう1つは「起きた」で閉じる。
      final base = twoConcerns(files: files);
      final review = await service.saveProjectConcerns(
        'c2222222-2222-4333-8444-555555555555',
        projectId,
        ulidId('PCN', 1),
        [
          Concern(
            id: cn2,
            text: '体調を崩す',
            weight: 'low',
            reviewOn: '2027-02-01',
          ),
        ],
        reviewed: {cn2},
        closed: [(id: cn1, outcome: 'occurred')],
      );
      final reviewedRepo = HubRepository(
        fixture(
          await protocol(
            access,
            review.requestId,
            await writeFixture(access, base),
            'concerns-review',
          ),
        ),
      );
      expect(reviewedRepo.warnings, isEmpty);
      final now = reviewedRepo.concernsOf(projectId)!;
      expect(now.concerns.single.id, cn2);
      expect(now.concerns.single.reviewOn, '2027-02-01');
      expect(now.concerns.single.reviewedOn, isNotNull);
      expect(now.closed.single.id, cn1);
      expect(now.closed.single.prep, '印刷所に1週間の延長を相談する');
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応していない本体・変わった並び・多すぎる・同じ文・変わらない並びは依頼しない', () async {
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

    const one = Concern(id: null, text: '締切', weight: 'high');
    expect(
      await refusal(
        withoutOperations(fixtureFiles(), ['project-concerns']),
        (c) => c.requestProjectConcerns(projectId, null, const [one]),
      ),
      contains('懸念に対応していません'),
    );
    expect(
      await refusal(
        twoConcerns(),
        (c) => c.requestProjectConcerns(projectId, null, const [one]),
      ),
      contains('別の端末などで変わっています'),
    );
    expect(
      await refusal(
        fixtureFiles(),
        (c) => c.requestProjectConcerns(projectId, null, [
          for (var i = 0; i < 6; i++)
            Concern(id: null, text: '懸念$i', weight: 'low'),
        ]),
      ),
      contains('5件まで'),
    );
    expect(
      await refusal(
        fixtureFiles(),
        (c) => c.requestProjectConcerns(projectId, null, const [
          Concern(id: null, text: 'Ａ', weight: 'low'),
          Concern(id: null, text: 'a', weight: 'high'),
        ]),
      ),
      contains('同じ文の懸念が2つあります'),
    );
    final files = twoConcerns();
    final current = HubRepository(fixture(files)).concernsOf(projectId)!;
    expect(
      await refusal(
        files,
        (c) => c.requestProjectConcerns(
          projectId,
          current.recordId,
          current.concerns,
        ),
      ),
      contains('懸念は今と同じです'),
    );
    expect(
      await refusal(
        files,
        (c) => c.requestProjectConcerns(
          projectId,
          current.recordId,
          current.concerns.take(1).toList(),
          closed: [(id: cn3, outcome: 'cleared')],
        ),
      ),
      contains('選んだ懸念がありません'),
    );
  });

  test('本体が断った懸念の依頼は、本体と同じ文で理由を示し、週次レビューの見直す懸念を読む', () async {
    final access = TempAccess();
    await access.init();
    try {
      final saved = await CaptureService(access, location).saveProjectConcerns(
        'c3333333-2222-4333-8444-555555555555',
        projectId,
        null,
        const [Concern(id: null, text: '締切', weight: 'high')],
      );
      final path = 'Input/${saved.requestId}.md';
      final files = {...fixtureFiles()};
      files[path] = (await access.readRequest(location, saved.requestId))!;
      files['90_system/intake-errors/${digest(path)}.json'] = jsonEncode({
        'schema_version': 1,
        'path': path,
        'file_hash': digest(files[path]!),
        'status': 'error',
        'code': 'x',
        'updated_at': '2026-12-14T10:00:00Z',
        'reason': {'code': 'concern-refused', 'cause': 'duplicate'},
      });
      final refused = HubRepository(fixture(files));
      expect(refused.concernsRequestIdFor(projectId), isNull);
      expect(
        refused.intake.firstWhere((x) => x.id == saved.requestId).detail,
        contains('同じ文の懸念'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }

    final files = twoConcerns();
    final list = jsonDecode(
      files['90_system/weekly-review.json']!,
    ) as Map<String, dynamic>;
    list['concerns'] = [
      {
        'project_id': projectId,
        'title': 'AI Context Hub',
        'concern_id': cn1,
        'text': '印刷所の締切に間に合わない',
        'weight': 'high',
        'review_on': '2026-12-10',
        'last_looked': '2026-11-01',
        'due': true,
        'quiet': false,
      },
    ];
    list['concerns_total'] = 2;
    list['concern_quiet_days'] = 45;
    final review = HubRepository(
      fixture({...files, '90_system/weekly-review.json': jsonEncode(list)}),
    ).weeklyReview!;
    expect(review.concerns.single.concernId, cn1);
    expect((review.concernsTotal, review.concernQuietDays), (2, 45));
    list['concerns'] = [
      {...(list['concerns'] as List).single as Map, 'weight': 'huge'},
    ];
    final broken = HubRepository(
      fixture({...files, '90_system/weekly-review.json': jsonEncode(list)}),
    );
    expect(broken.weeklyReview, isNull);
    expect(broken.problemPaths, contains('90_system/weekly-review.json'));
  });

  testWidgets('同じプロジェクトの2件目の懸念は、前の答えが反映されるまで、あることだけを出す', (tester) async {
    final yesterday = addScheduleDays(hubToday(), -1),
        files = twoConcerns(reviewOn: yesterday),
        path = files.keys.singleWhere(
          (p) => p.startsWith('90_system/project-concerns/'),
        ),
        record = jsonDecode(files[path]!) as Map<String, dynamic>;
    ((record['concerns'] as List)[1] as Map)['review_on'] = yesterday;
    final (c, access) = await startConfirm(
      tester,
      files: {...files, path: jsonEncode(record)},
    );
    expect(text(tester, 'confirm-count'), '残り2件');
    final held = find.byKey(const Key('confirm-held-concerns'));
    expect(held, findsNothing);
    await press(tester, find.byKey(const Key('confirm-review')));
    await tester.tap(find.byKey(const Key('concern-review-cleared')));
    await tester.pumpAndSettle();
    await settleCard(tester);
    expect(access.requests, hasLength(1));
    // 答えた1件は数えない。残りの1件は、並ぶ順番を待っていることを知らせる。
    expect(find.byKey(const Key('confirm-count')), findsNothing);
    expect(
      text(tester, 'confirm-held-concerns'),
      '見直す日が来た懸念が、ほかに1件あります（「AI Context Hub」）。前の答えが反映されると、ここに並びます。',
    );
    // 取り消すと、2件とも答えられる。
    await c.withdrawRequest(access.requests.keys.single);
    await settleRows(tester);
    expect(text(tester, 'confirm-count'), '残り2件');
    expect(held, findsNothing);
  });

  testWidgets('「確認」の見直す懸念で「起きた」を選び、備えを次の一手に足す。プロジェクトの画面で懸念を置く', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = twoConcerns(reviewOn: addScheduleDays(hubToday(), -3));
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

    await openCard(tester, '見直す日が来た懸念');
    expect(find.textContaining('3日過ぎています'), findsOneWidget);
    await tapShown(tester, find.byKey(const Key('confirm-review')));
    await tester.tap(find.byKey(const Key('concern-review-occurred')));
    await tester.pumpAndSettle();
    final closed = parseMarkdown(access.requests.values.single).meta;
    expect(
      (closed['operation'], closed['base']),
      ('project-concerns', ulidId('PCN', 1)),
    );
    expect(closed['closed'], [
      {'id': cn1, 'outcome': 'occurred'},
    ]);
    expect(
      [for (final c in closed['concerns'] as List) (c as Map)['id']],
      [cn2],
    );
    access.requests.clear();
    // 備えを次の一手に足す（追加の画面に備えの文が入っている）。
    await tester.tap(find.byKey(const Key('concern-prep-action-add')));
    await tester.pumpAndSettle();
    expect(find.text('印刷所に1週間の延長を相談する'), findsWidgets);
    // 前に保存できなかった内容を戻したのではないので、その注意は出さない。
    expect(find.byKey(const Key('action-restored')), findsNothing);
    await tester.tap(find.text('やめる').last);
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);

    // プロジェクトの画面で懸念を置き直す（反映前は依頼済みで編集できない）。
    access.current = fixture(fixtureFiles());
    await c.reload();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    // 懸念のないプロジェクトでは欄を出さず、「…」から置く。
    expect(find.byKey(const Key('project-concerns')), findsNothing);
    await tester.tap(find.byKey(const Key('project-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-concerns-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concern-add')));
    await tester.pumpAndSettle();
    // 懸念の文が要ることは、足したばかりの行では言わず、備えだけを書いた行で伝える。
    String? problem() => tester
        .widget<TextField>(find.byKey(const Key('concern-text-0')))
        .decoration!
        .errorText;
    expect(problem(), isNull);
    await tester.enterText(find.byKey(const Key('concern-prep-0')), '延長を相談');
    await tester.pumpAndSettle();
    expect(problem(), isNotNull);
    await tester.enterText(find.byKey(const Key('concern-text-0')), ' 締切 ');
    await tester.enterText(
      find.byKey(const Key('concern-review-on-0')),
      addScheduleDays(hubToday(), -1),
    );
    await tester.pumpAndSettle();
    expect(find.text('明日以降の日を選んでください。'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('concern-review-on-0')),
      addScheduleDays(hubToday(), 14),
    );
    await tester.tap(find.text('重さ大'));
    await tester.enterText(
      find.byKey(const Key('concern-sign-0')),
      'キー sk-ant-api03-abcdefghijklmnopqrstuvwxyz0123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concerns-submit')));
    await tester.pumpAndSettle();
    // 秘密情報の確認から戻ると、書いた内容のまま開き直す。
    expect(find.byKey(const Key('secret-warning')), findsOneWidget);
    await tester.tap(find.text('戻って直す'));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(find.byKey(const Key('concerns-dialog')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('concern-prep-0')))
          .controller!
          .text,
      '延長を相談',
    );
    await tester.enterText(find.byKey(const Key('concern-sign-0')), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('concerns-submit')));
    await tester.pumpAndSettle();
    final put = parseMarkdown(access.requests.values.single).meta;
    expect(put['operation'], 'project-concerns');
    expect(put['base'], isNull);
    expect(put['concerns'], [
      {
        'text': '締切',
        'sign': null,
        'prep': '延長を相談',
        'weight': 'high',
        'review_on': addScheduleDays(hubToday(), 14),
      },
    ]);
  });
}
