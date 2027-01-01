import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/decisions.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/row.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'item_options_test.dart' show open, refused;
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

/// 決めたことの一覧（`90_system/decisions.json`）と、「前に決めています」。
String res(int n) => 'RES-01M7${'$n'.padLeft(22, '0')}';
const input = 'IN-01JABCDEFGHJKMNPQRSTVWXYZ9';

Map<String, Object?> decision(
  int n, {
  String question = 'APKの配布方法をどうするか',
  String? chosen = '直接渡す',
  String? redecided,
}) => {
  'resolution_id': res(n),
  'project_id': projectId,
  'item_key': '$n'.padLeft(64, '0'),
  'input_id': input,
  'question': question,
  'decided_on': '2026-09-21',
  if (chosen != null) ...{
    'chosen': chosen,
    'reason': '審査を待たずに試せる',
    'passed': ['Google Play'],
  },
  'check': {
    'state': 'good',
    'check_on': '2026-12-21',
    'note': '早く試せた',
    'answered_on': '2026-12-21',
  },
  if (redecided != null)
    'redecided': {'resolution_id': res(99), 'on': redecided},
};

Map<String, String> withDecisions(
  Map<String, String> files, {
  List<Map<String, Object?>> decisions = const [],
  int plain = 0,
  List<Map<String, Object?>> repeats = const [],
}) => {
  ...files,
  decisionsPath: jsonEncode({
    'schema_version': 1,
    'generated_at': '2026-12-25T00:00:00.000Z',
    'projects': [
      {
        'project_id': projectId,
        'total': decisions.where((d) => d['redecided'] == null).length,
        'redecided_total': decisions
            .where((d) => d['redecided'] != null)
            .length,
        'decisions': decisions,
        'plain_total': plain,
        'plain': [
          for (var i = 0; i < plain; i++)
            {
              'resolution_id': res(50 + i),
              'item_key': '${50 + i}'.padLeft(64, '0'),
              'question': 'ふつうの問い$i',
              'decided_on': '2026-10-0${i + 1}',
            },
        ],
      },
    ],
    'repeats': repeats,
  }),
};

Map<String, Object?> repeat(String key, {String state = 'new'}) => {
  'project_id': projectId,
  'item_key': key,
  'state': state,
  'decision': decision(1),
};

NowItemRef openItem(Map<String, String> files) =>
    HubRepository(fixture(files)).projects[projectId]!.nowItems[1];

Map<String, dynamic> request(MemoryUIAccess access, int index) =>
    parseMarkdown(access.requests.values.elementAt(index)).meta;

/// 保存した依頼が同期された形にして読み直す（まだMac miniが処理していない）。
Future<void> syncRequests(
  HubController c,
  MemoryUIAccess access,
  Map<String, String> files,
) async {
  access.current = fixture({
    ...files,
    for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
  });
  await c.reload();
}

Future<String> write(TempAccess access, String name, Object files) async {
  final file = File('${access.directory.path}/$name-in.json');
  await file.writeAsString(jsonEncode(files));
  return file.path;
}

Future<(HubController, MemoryUIAccess)> pumpProject(
  WidgetTester tester,
  Map<String, String> files,
) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final access = MemoryUIAccess()..current = fixture(files);
  await access.init();
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await tester.pumpWidget(ContextHubApp(controller: c));
  await c.useSample();
  c.openPage('project:$projectId');
  await tester.pumpAndSettle();
  return (c, access);
}

void main() {
  test('一覧を読み、結論・答え合わせ・前の結論の文を本体と同じ言い方で出す', () {
    final files = fixtureFiles(), key = openItem(files).key;
    final repo = HubRepository(
      fixture(
        withDecisions(
          files,
          decisions: [
            decision(1),
            decision(2, chosen: null, redecided: '2026-11-01'),
          ],
          plain: 2,
          repeats: [repeat(key)],
        ),
      ),
    );
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.decisions, isTrue);
    expect(repo.intakeFeatures.decisionsListed, 100);
    final list = repo.decisionsFor(projectId)!;
    expect((list.total, list.redecidedTotal, list.plainTotal), (1, 1, 2));
    final d = list.decisions.first;
    expect((d.outcome, d.reason), ('「直接渡す」', '審査を待たずに試せる'));
    expect(d.passed, ['Google Play']);
    expect(d.checkText, '答え合わせ: よかった（早く試せた）');
    expect(list.decisions.last.outcome, '決まった');
    expect(list.decisions.last.redecidedOn, '2026-11-01');
    final item = repo.projects[projectId]!.nowItems[1];
    expect(
      repo.decisionRepeatFor(projectId, item)!.text('2026-12-25'),
      '前に決めています: 「直接渡す」（2026-09-21・3か月前）',
    );
    // 次の一手には出さない。
    expect(
      repo.decisionRepeatFor(projectId, repo.projects[projectId]!.nowItems[0]),
      isNull,
    );
    // 形の違う一覧は、注意を出して使わない。
    final broken = HubRepository(
      fixture({...files, decisionsPath: '{"schema_version":1}'}),
    );
    expect(broken.decisions, isNull);
    expect(broken.warnings.single, contains(decisionsPath));
  });

  test('対応前の本体では一覧を読まず、依頼も送らない', () async {
    final files = withDecisions(fixtureFiles(), decisions: [decision(1)]);
    final features = jsonDecode(files[intakeFeaturesPath]!) as Map
      ..remove('item_decisions');
    final (c, access) = await open({
      ...files,
      intakeFeaturesPath: jsonEncode(features),
    });
    expect(c.repository!.decisions, isNull);
    await refused(
      () => c.requestDecisionList(projectId, res(1), 'exclude'),
      access,
      'Mac miniの本体が決めたことの一覧に対応していません。本体を更新してください。',
    );
  });

  test('一覧にないもの・返事を依頼済みの未解決には、依頼を重ねない', () async {
    final files = fixtureFiles(), key = openItem(files).key;
    final shown = withDecisions(
      files,
      decisions: [decision(1)],
      plain: 1,
      repeats: [repeat(key)],
    );
    final (c, access) = await open(shown);
    const stale = '現状が更新されています。表示を確認してから操作してください。';
    await refused(
      () => c.requestDecisionList(projectId, res(1), 'include'),
      access,
      stale,
    );
    // 考え直していないものは、取り消せない。
    await refused(
      () => c.requestDecisionReply(projectId, key, res(1), 'keep'),
      access,
      stale,
    );
    await c.requestDecisionReply(projectId, key, res(1), 'revisit');
    await syncRequests(c, access, shown);
    expect(c.repository!.decisionReplyRequestFor(key)!.action, 'revisit');
    await refused(
      () => c.requestDecisionReply(projectId, key, res(1), 'different'),
      access,
      'この問いへの返事は依頼済みです。「反映待ち」で確かめてください。',
    );
  });

  test('一覧へ入れる依頼と似た未解決への返事を、固定参照の本体が受け付ける', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          items = HubRepository(fixture(files)).projects[projectId]!.nowItems,
          service = CaptureService(access, location);
      final done = await service.saveItemResolution(
        'e1111111-2222-4333-8444-555555555551',
        projectId,
        items[1],
        'resolve',
      );
      final resolved = await protocol(
        access,
        done.requestId,
        await write(access, 'plain', files),
        'plain',
      );
      final before = HubRepository(fixture(resolved));
      expect(before.warnings, isEmpty);
      final plain = before.decisionsFor(projectId)!.plain.single;
      expect(plain.itemKey, items[1].key);

      final include = await service.saveDecisionMark(
        'e1111111-2222-4333-8444-555555555552',
        projectId,
        plain.resolution,
        'include',
      );
      final included = await protocol(
        access,
        include.requestId,
        await write(access, 'include', resolved),
        'include',
      );
      final listed = HubRepository(fixture(included));
      expect(listed.warnings, isEmpty);
      expect(
        listed.decisionsFor(projectId)!.decisions.single.resolution,
        plain.resolution,
      );
      final status = listed.intake.firstWhere((i) => i.id == include.requestId);
      expect(status.state, 'accepted');
      expect(status.detail, '「決めたことに入れる」をMac miniが反映しました。');

      final reply = await service.saveDecisionMark(
        'e1111111-2222-4333-8444-555555555553',
        projectId,
        plain.resolution,
        'revisit',
        itemKey: items[2].key,
      );
      final replied = HubRepository(
        fixture(
          await protocol(
            access,
            reply.requestId,
            await write(access, 'reply', included),
            'reply',
          ),
        ),
      );
      expect(replied.warnings, isEmpty);
      final r = replied.decisionRepeatFor(
        projectId,
        replied.projects[projectId]!.nowItems.firstWhere(
          (i) => i.key == items[2].key,
        ),
      )!;
      expect(r.revisiting, isTrue);
      expect(r.text(hubToday()), startsWith('考え直し中。前の結論: '));
      // 項目を指定する操作と、しない操作を取り違えた依頼は作らない。
      for (final (action, key) in [
        ('revisit', null),
        ('include', items[2].key),
      ]) {
        await expectLater(
          service.saveDecisionMark(
            'e1111111-2222-4333-8444-555555555554',
            projectId,
            plain.resolution,
            action,
            itemKey: key,
          ),
          throwsFormatException,
        );
      }
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('プロジェクトの画面に決めたことを並べ、ほかの決まった問いを一覧へ入れる', (tester) async {
    final files = withDecisions(
      fixtureFiles(),
      decisions: [for (var i = 1; i <= 7; i++) decision(i, question: '問い$i')],
      plain: 1,
    );
    final (c, access) = await pumpProject(tester, files);
    final head = find.byKey(const Key('project-decisions'));
    expect(tester.widget<HubSection>(head).count, 7);
    Finder row(int i) => find.byKey(Key('decision-${res(i)}'));
    HubRow shown(int i) => tester.widget<HubRow>(row(i));
    // 決めたことを先に、もとの問いと答え合わせをその下に出す。
    expect(shown(1).text, '直接渡す');
    expect(shown(1).note, startsWith('問い1・'));
    expect(row(5), findsOneWidget);
    expect(row(6), findsNothing);
    // 行を押すと、理由と見送った案を右に出す。
    await openRow(tester, row(1));
    expect(find.textContaining('Google Play'), findsOneWidget);
    expect(find.textContaining('審査を待たずに試せる'), findsOneWidget);
    await tapShown(tester, find.byKey(const Key('decisions-more')));
    expect(row(7), findsOneWidget);
    expect(find.text('ふつうの問い0'), findsNothing);
    await tester.tap(find.byKey(const Key('decisions-plain')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('decision-include-${res(50)}')));
    await tester.pumpAndSettle();
    expect(request(access, 0), containsPair('action', 'include'));
    await syncRequests(c, access, files);
    await tester.pumpAndSettle();
    expect(find.text('反映待ち'), findsOneWidget);
    expect(find.byKey(Key('decision-include-${res(50)}')), findsNothing);
  });

  testWidgets('似た未解決の行に前の結論を出し、「別の問い」で出さなくする', (tester) async {
    final files = fixtureFiles(), key = openItem(files).key;
    final tag = key.substring(0, 12);
    final shown = withDecisions(
      files,
      decisions: [decision(1)],
      repeats: [repeat(key)],
    );
    final (c, access) = await pumpProject(tester, shown);
    expect(find.textContaining('前に決めています: 「直接渡す」'), findsOneWidget);
    await settleRows(tester);
    await tester.tap(find.byKey(Key('decision-different-$tag')));
    await tester.pumpAndSettle();
    expect(request(access, 0), {
      ...request(access, 0),
      'operation': 'item-decision-mark',
      'action': 'different',
      'item_key': key,
      'resolution_id': res(1),
    });
    await syncRequests(c, access, shown);
    await tester.pumpAndSettle();
    expect(find.byKey(Key('decision-repeat-$tag')), findsNothing);
  });

  testWidgets('考え直すとした後の「前の結論のまま」は、先に取り消してから決まったことにする', (tester) async {
    final files = fixtureFiles(), key = openItem(files).key;
    final tag = key.substring(0, 12);
    final (_, access) = await pumpProject(
      tester,
      withDecisions(
        files,
        decisions: [decision(1)],
        repeats: [repeat(key, state: 'revisiting')],
      ),
    );
    expect(find.textContaining('考え直し中。前の結論: 「直接渡す」'), findsOneWidget);
    expect(find.byKey(Key('decision-revisit-$tag')), findsNothing);
    await settleRows(tester);
    await tester.tap(find.byKey(Key('decision-keep-$tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-action')));
    await tester.pumpAndSettle();
    expect(
      [
        for (var i = 0; i < access.requests.length; i++)
          (request(access, i)['operation'], request(access, i)['action']),
      ],
      [('item-decision-mark', 'keep'), ('item-resolution', 'resolve')],
    );
  });

  test('別の端末で考え直すとした後の、古い画面からの「前の結論のまま」は断る', () async {
    final files = fixtureFiles(), key = openItem(files).key;
    Map<String, String> state(String s) => withDecisions(
      files,
      decisions: [decision(1)],
      repeats: [repeat(key, state: s)],
    );
    final (c, access) = await open(state('new'));
    final seen = c.repository!.decisionRepeatFor(projectId, openItem(files))!;
    access.current = fixture(state('revisiting'));
    await refused(
      () => c.requestItemResolution(projectId, key, 'resolve', keeping: seen),
      access,
      '現状が更新されています。表示を確認してから操作してください。',
    );
    // 「考え直す」が反映されるまでは、決まったことにもしない。
    access.current = fixture(state('new'));
    await c.reload();
    await c.requestDecisionReply(projectId, key, res(1), 'revisit');
    await syncRequests(c, access, state('new'));
    await expectLater(
      c.requestItemResolution(projectId, key, 'resolve'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('反映されるまで待って'),
        ),
      ),
    );
  });

  test('外してから入れ直しても、古い依頼を反映待ちに戻さない', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location),
          files = withDecisions(fixtureFiles(), decisions: [decision(1)]);
      final saved = await service.saveDecisionMark(
        'e5555555-2222-4333-8444-555555555551',
        projectId,
        res(1),
        'exclude',
      );
      final raw = await access
          .request(location, saved.requestId)
          .readAsString();
      HubRepository read(String received) => HubRepository(
        fixture({
          ...files,
          'Input/${saved.requestId}.md': raw,
          '90_system/intake/${saved.requestId}.json': jsonEncode({
            'schema_version': 1,
            'request_id': saved.requestId,
            'request_hash': digest(raw),
            'path': 'Input/${saved.requestId}.md',
            'operation': 'item-decision-mark',
            'status': 'accepted',
            'received_at': received,
            'result': {
              'projectId': projectId,
              'resolutionId': res(1),
              'action': 'exclude',
              'decisionMarkId': 'DMK-01M7SP00000000000000000001',
              'deduped': false,
            },
          }),
        }),
      );
      // 一覧（2026-12-25T00:00Z作成）がまだ古い間は待ち、後で作り直した一覧に載っているなら、入れ直したもの。
      expect(
        read('2026-12-25T01:00:00Z').decisionListRequestIdFor(res(1)),
        saved.requestId,
      );
      expect(
        read('2026-12-24T23:00:00Z').decisionListRequestIdFor(res(1)),
        isNull,
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('狭い画面と大きな文字でも、ほかの決まった問いを読める', (tester) async {
    await pumpProject(
      tester,
      withDecisions(fixtureFiles(), decisions: [decision(1)], plain: 1),
    );
    await tester.tap(find.byKey(const Key('decisions-plain')));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(360, 9000);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('ふつうの問い0')).width, greaterThan(150));
  });
}
