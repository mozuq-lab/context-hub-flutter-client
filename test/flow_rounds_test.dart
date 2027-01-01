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
import 'package:context_hub_client/ui/views.dart' show flowWeekOf;

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'recurring_ask_preferences_test.dart' show withRepeat, openMore;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

const flowPath = '90_system/item-flow.json';

/// 本体が書く形で、項目一覧の[index]番目の項目を定例にし、続き具合を付ける。
Map<String, String> withRounds(
  Map<String, String> files,
  int index,
  Map<String, Object?> rounds,
) {
  final repeated = withRepeat(files, index),
      path = '90_system/now-items/$projectId.json',
      items = jsonDecode(repeated[path]!) as Map<String, dynamic>;
  ((items['items'] as List)[index] as Map<String, dynamic>)['rounds'] = rounds;
  return {...repeated, path: jsonEncode(items)};
}

const laggingRounds = {
  'recent': ['done', 'done', 'skip', 'skip', 'skip'],
  'skip_streak': 3,
  'delay_days': 1,
  'lagging': true,
};

Map<String, Object?> week(
  String week, {
  int? open,
  int? added,
  int resolved = 0,
  int rounds = 0,
  int someday = 0,
}) => {
  'week': week,
  'open': open,
  'added': added,
  'closed': {
    'resolved': resolved,
    'excluded': 0,
    'rounds': rounds,
    'someday': someday,
  },
};

/// 本体が書く形の増えた・片付けたの推移。プロジェクトは残りが続けて増えている。
Map<String, String> withFlow(Map<String, String> files) {
  final weeks = [
    week('2026-10-05', open: 3),
    week('2026-10-12', open: 4, added: 2, resolved: 1),
    week('2026-10-19', open: 5, added: 1),
    week('2026-10-26', open: 6, added: 2, resolved: 1),
    week('2026-11-02', open: 8, added: 3, rounds: 1, someday: 1),
  ];
  return {
    ...files,
    flowPath: jsonEncode({
      'schema_version': 1,
      'generated_at': '2026-11-02T00:00:00.000Z',
      'weeks_shown': 8,
      'growing_weeks': 4,
      'weeks': weeks,
      'scopes': [
        {
          'scope': projectId,
          'title': 'ContextHub',
          'growing': true,
          'weeks': weeks,
        },
      ],
      'snapshots': [],
    }),
  };
}

void main() {
  test('増えた・片付けたの推移を読み、形の合わない推移は使わずに注意を出す', () {
    final sample = HubRepository(fixture());
    expect(sample.warnings, isEmpty);
    // 本体が作ったサンプルの推移（週は古い順、8週）。
    expect(sample.itemFlow!.weeks, hasLength(8));
    expect(sample.itemFlow!.growingWeeks, 4);

    final repo = HubRepository(fixture(withFlow(fixtureFiles())));
    final flow = repo.itemFlow!;
    expect(flow.weeks.last.closed, 2);
    expect(flow.weeks.first.added, isNull);
    expect(flow.scopeOf(projectId)!.growing, isTrue);
    expect(flow.scopeOf('none'), isNull);
    // 週の区切りは本体と同じ月曜日。
    expect(flowWeekOf('2026-12-05'), '2026-11-30');
    expect(flowWeekOf('2026-11-30'), '2026-11-30');
    expect(flowWeekOf('2027-01-03'), '2026-12-28');

    final broken = jsonDecode(withFlow(fixtureFiles())[flowPath]!) as Map;
    ((broken['weeks'] as List).first as Map)['open'] = -1;
    final bad = HubRepository(
      fixture({...fixtureFiles(), flowPath: jsonEncode(broken)}),
    );
    expect(bad.itemFlow, isNull);
    expect(bad.warnings.join(), contains(flowPath));
    final newer = HubRepository(
      fixture({
        ...fixtureFiles(),
        flowPath: jsonEncode({...broken, 'schema_version': 2}),
      }),
    );
    expect(newer.itemFlow, isNull);
    // 推移のない古い本体でも、ほかは読める。
    final old = HubRepository(
      fixture({
        for (final e in fixtureFiles().entries)
          if (e.key != flowPath) e.key: e.value,
      }),
    );
    expect(old.itemFlow, isNull);
    expect(old.warnings, isEmpty);
  });

  test('項目一覧の定例の続き具合を読み、形の合わない続き具合だけを使わない', () {
    final repo = HubRepository(
      fixture(withRounds(fixtureFiles(), 0, laggingRounds)),
    );
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.roundKeep, isTrue);
    final item = repo.projects[projectId]!.nowItems.first;
    expect(item.lagging, isTrue);
    expect(item.rounds!.done, 2);
    expect(item.rounds!.label, '直近5回で完了2回・見送り3回続く・遅れ1日ほど');

    for (final bad in [
      {
        ...laggingRounds,
        'recent': ['done', 'later'],
      },
      {...laggingRounds, 'skip_streak': 9},
      {...laggingRounds, 'delay_days': -1},
      {...laggingRounds, 'lagging': 'yes'},
      {...laggingRounds, 'kept_on': '2026-13-01'},
    ]) {
      final r = HubRepository(fixture(withRounds(fixtureFiles(), 0, bad)));
      final i = r.projects[projectId]!.nowItems.first;
      expect(i.rounds, isNull, reason: '$bad');
      expect(i.lagging, isFalse);
      expect(i.repeating, isTrue);
    }
    // 対応前の本体では「そのまま」を出さない。
    final features =
        jsonDecode(fixtureFiles()[intakeFeaturesPath]!) as Map<String, dynamic>;
    features['operations'] = [
      for (final o in features['operations'] as List)
        if (o != 'item-round-keep') o,
    ];
    expect(
      HubRepository(
        fixture({...fixtureFiles(), intakeFeaturesPath: jsonEncode(features)}),
      ).intakeFeatures.roundKeep,
      isFalse,
    );
  });

  test('Dartの「そのまま」の依頼を本体が受理し、期日と繰り返しは変わらず、経緯に残る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location),
          plain = HubRepository(fixture(fixtureFiles())),
          first = plain.projects[projectId]!.nowItems.first;
      // 先に本体へ毎週の定例を付けてもらい、その一覧から「そのまま」を頼む。
      final scheduled = await service.saveItemSchedule(
        'a2111111-2222-4333-8444-555555555554',
        projectId,
        first,
        '2026-12-04',
        null,
        withRepeat: true,
        repeat: const RepeatRule('week', 1),
      );
      final files = await protocol(
        access,
        scheduled.requestId,
        'assets/sample.json',
        'round-scheduled',
      );
      final item = HubRepository(VaultSnapshot(files))
          .projects[projectId]!
          .nowItems
          .firstWhere((i) => i.key == first.key);
      expect(item.repeating, isTrue);
      // 繰り返しのない項目は依頼にしない。
      await expectLater(
        service.saveItemRoundKeep(
          'a2111111-2222-4333-8444-555555555556',
          projectId,
          first,
        ),
        throwsFormatException,
      );
      final saved = await service.saveItemRoundKeep(
        'a2111111-2222-4333-8444-555555555555',
        projectId,
        item,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final request = parseMarkdown(raw);
      expect(
        request.meta,
        allOf(
          containsPair('operation', 'item-round-keep'),
          containsPair('project_id', projectId),
          containsPair('item_key', item.key),
          containsPair('confirmed', true),
        ),
      );
      final pending = HubRepository(
        VaultSnapshot({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.roundKeepRequestIdFor(item.key), saved.requestId);

      final synced = await protocol(
        access,
        saved.requestId,
        '${access.directory.path}/round-scheduled.json',
        'round-keep',
      );
      final repo = HubRepository(VaultSnapshot(synced));
      expect(repo.warnings, isEmpty);
      expect(repo.roundKeepRequestIdFor(item.key), isNull);
      final now = repo.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect((now.due, now.repeat), (item.due, item.repeat));
      expect(
        repo.itemTimeline(projectId, now).map((e) => e.label),
        contains('続いていない繰り返しを、そのままにした'),
      );
      // 受理の後、記録がまだ同期されていなければ反映待ちとして扱い、重ねて送らない。
      final stale = HubRepository(
        VaultSnapshot({
          for (final e in synced.entries)
            if (!e.key.startsWith('90_system/item-round-keeps/'))
              e.key: e.value,
        }),
      );
      expect(stale.roundKeepRequestIdFor(item.key), saved.requestId);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('週次レビューの期日の段に続いていない定例を出し、「そのまま続ける」で依頼する', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withRounds(fixtureFiles(), 0, laggingRounds);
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
    final key = c.repository!.projects[projectId]!.nowItems.first.key,
        tag = key.substring(0, 12);

    // 行の「…」にも「そのまま」がある。
    await openPage(tester, 'next');
    await openMore(tester, tag);
    expect(find.byKey(Key('round-keep-$tag')), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    await openWeekStep(tester, 'dates');
    expect(find.byKey(const Key('weekly-lagging')), findsOneWidget);
    expect(find.textContaining('直近5回で完了2回・見送り3回続く'), findsOneWidget);
    await tester.ensureVisible(find.byKey(Key('weekly-round-keep-$tag')));
    await tester.tap(find.byKey(Key('weekly-round-keep-$tag')));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    await tester.tap(find.byKey(const Key('confirm-action')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-round-keep');
    expect(request['item_key'], key);
  });

  testWidgets('ふりかえりとプロジェクトの画面に増えた・片付けたの推移を出す', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withFlow(fixtureFiles());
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

    await openPage(tester, 'digest');
    expect(find.byKey(const Key('flow-all-chart')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('flow-all-summary'))).data,
      // サンプルの最後の週は今週ではないので、週の日付で示す。
      // 「片付けた」には外したものなども入るので、内訳を添える。
      '11/2の週（最後の集計）: 増えた3件・片付けた2件（繰り返しの回1・いつかやる1）・残り8件',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('flow-all-growing'))).data,
      '「ContextHub」は、残りが4週続けて増えています。',
    );
    // 色だけに頼らず、週ごとの数を読み上げと表で確かめられる。
    expect(
      find.bySemanticsLabel('11/2の週: 増えた3件・片付けた2件（繰り返しの回1・いつかやる1）・残り8件'),
      findsOneWidget,
    );
    // 分からない数は、記号でなく言葉で伝える。
    expect(
      find.bySemanticsLabel('10/5の週: 片付けた0件・残り3件。増えた数は、数えられていません'),
      findsOneWidget,
    );
    const line = '11/2の週: 増えた3件・片付けた2件（繰り返しの回1・いつかやる1）・残り8件';
    expect(find.text(line), findsNothing);
    await tapShown(tester, find.byKey(const Key('flow-all-table')));
    expect(find.text(line), findsOneWidget);

    await openPage(tester, 'home');
    await tester.ensureVisible(find.byKey(Key('project-$projectId')).first);
    await tester.tap(find.byKey(Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    // プロジェクトの画面では、右の欄のいちばん下に畳んでおく。
    expect(find.byKey(Key('flow-$projectId-growing')), findsNothing);
    await tapShown(tester, find.byKey(Key('flow-$projectId')));
    expect(find.byKey(Key('flow-$projectId-growing')), findsOneWidget);
  });
}
