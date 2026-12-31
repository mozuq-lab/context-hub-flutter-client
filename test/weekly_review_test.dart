import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/week_checks.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'next_access.dart' show press;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

const weeklyPath = '90_system/weekly-review.json';
const recordId = 'WRV-01M2DSFVQMH65989604KSVE1PV';

/// 本体が書く形で、見直した記録と、それを載せた点検の一覧を足す。
Map<String, String> withWeeklyReview(
  Map<String, String> files,
  String on, {
  String id = recordId,
}) {
  final list = jsonDecode(files[weeklyPath]!) as Map<String, dynamic>;
  final now = DateTime.now().toUtc();
  list['generated_at'] = now.toIso8601String();
  list['last_review'] = {
    'id': id,
    'on': on,
    'created_at': now.toIso8601String(),
  };
  return {
    ...files,
    weeklyPath: jsonEncode(list),
    '90_system/weekly-reviews/$id.json': jsonEncode({
      'schema_version': 1,
      'id': id,
      'on': on,
      'source': 'cli',
      'created_at': now.toIso8601String(),
    }),
  };
}

/// 対応表から週次レビューの依頼を外し、一覧も消す（対応前の本体）。
Map<String, String> withoutWeeklyReview(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != 'weekly-review') o,
  ];
  return {
    for (final e in files.entries)
      if (e.key != weeklyPath) e.key: e.value,
    intakeFeaturesPath: jsonEncode(features),
  };
}

Finder _at(String key) => find.byKey(Key(key));
String _said(WidgetTester t, String key) => t.widget<Text>(_at(key)).data!;

/// サンプルを開く。
Future<(HubController, MemoryUIAccess)> _open(
  WidgetTester t,
  Map<String, String> files,
) async {
  t.view
    ..physicalSize = const Size(1280, 900)
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final access = MemoryUIAccess();
  await access.init();
  access.current = fixture(files);
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await t.tap(find.text('サンプルで試す'));
  await t.pumpAndSettle();
  return (c, access);
}

Iterable<(String, HubFold)> _folds(WidgetTester t) => [
  for (final f in t.widgetList<HubFold>(find.byType(HubFold)))
    if (f.tapKey case ValueKey(:final String value)
        when value.startsWith('weekly-step-'))
      (value.substring('weekly-step-'.length), f),
];

/// 並んでいる段の名前と、右の短い説明。
Map<String, String?> _steps(WidgetTester t) => {
  for (final (name, fold) in _folds(t)) name: fold.note,
};

/// 開いている段。
List<String> _opened(WidgetTester t) => [
  for (final (name, fold) in _folds(t))
    if (fold.open) name,
];

void main() {
  test('本体の点検の一覧を読み、最後の見直しからの日数と促すかどうかを決める', () {
    final files = fixtureFiles();
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.weeklyReview, isTrue);
    final review = repo.weeklyReview!;
    expect(review.intervalDays, 7);
    expect(review.lastReviewOn, isNull);
    expect(review.daysSinceReview('2026-11-22'), isNull);
    expect(review.due('2026-11-22'), isTrue);
    expect(review.projects.single.id, projectId);
    expect(review.projects.single.stale, isTrue);
    expect(review.lingering, hasLength(3));
    expect(review.lingeringTotal, 3);
    expect(review.lingering.first.section, 'next');

    final reviewed = HubRepository(fixture(withWeeklyReview(files, '2026-11-15'))).weeklyReview!;
    expect(reviewed.lastReviewId, recordId);
    expect(reviewed.daysSinceReview('2026-11-21'), 6);
    expect(reviewed.due('2026-11-21'), isFalse);
    expect(reviewed.daysSinceReview('2026-11-22'), 7);
    expect(reviewed.due('2026-11-22'), isTrue);

    // 壊れた一覧は読まずに問題として示し、新しい形式は更新を促す。
    final broken = HubRepository(fixture({...files, weeklyPath: '{"schema_version":1}'}));
    expect(broken.weeklyReview, isNull);
    expect(broken.warnings.join(), contains(weeklyPath));
    final newer = jsonDecode(files[weeklyPath]!) as Map<String, dynamic>
      ..['schema_version'] = 2;
    final future = HubRepository(fixture({...files, weeklyPath: jsonEncode(newer)}));
    expect(future.weeklyReview, isNull);
    expect(future.warnings.join(), contains('新しい形式'));

    // 対応前の本体では一覧も依頼もない。
    final old = HubRepository(fixture(withoutWeeklyReview(files)));
    expect(old.weeklyReview, isNull);
    expect(old.intakeFeatures.weeklyReview, isFalse);
  });

  test('Dartの「見直した」の依頼を本体が受理し、点検の一覧の最後の見直しに反映される', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location), today = hubToday();
      await expectLater(
        service.saveWeeklyReview('c1111111-2222-4333-8444-555555555555', '2026-13-01'),
        throwsFormatException,
      );
      final saved = await service.saveWeeklyReview('c1111111-2222-4333-8444-555555555555', today);
      final raw = (await access.readRequest(location, saved.requestId))!;
      final request = parseMarkdown(raw);
      expect(request.meta, allOf(containsPair('operation', 'weekly-review'), containsPair('on', today), containsPair('confirmed', true)));
      expect(request.body.trim(), isEmpty);

      final files = await protocol(access, saved.requestId, 'assets/sample.json', 'weekly');
      final repo = HubRepository(VaultSnapshot(files));
      expect(repo.warnings, isEmpty);
      expect(repo.weeklyReview!.lastReviewOn, today);
      expect(repo.weeklyReview!.daysSinceReview(today), 0);
      expect(repo.weeklyReviewRequestId, isNull);
      final item = repo.intake.singleWhere((i) => i.id == saved.requestId);
      expect(item.title, '週次レビューを見直した（$today）');
      expect(item.detail, '週次レビューの見直しをMac miniが記録しました。');

      // 受理の後、一覧がまだ同期されていなければ反映待ちとして扱い、重ねて送らない。
      final stale = HubRepository(VaultSnapshot({...files, weeklyPath: fixtureFiles()[weeklyPath]!}));
      expect(stale.weeklyReviewRequestId, saved.requestId);
      expect(stale.intake.singleWhere((i) => i.id == saved.requestId).detail, 'Mac miniが受け取り済み。現状の同期を待っています。');
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('見終えた段は、段の名前で端末に残す。前の版が残した「いまいる段」も続きから読む', () {
    // 段の名前は、画面の段と同じ並び。
    expect(weekStepNames, [for (final s in WeekStep.values) s.name]);
    WeeklyProgress? read(Map<String, Object?> value) => WeeklyProgress.fromJson(
      {'started': '2026-12-29', 'base': recordId, ...value},
    );
    final kept = read({
      'seen': ['stale', 'inbox', '知らない段'],
    })!;
    expect(kept.seen, {'inbox', 'stale'});
    expect((kept.started, kept.base), ('2026-12-29', recordId));
    expect(read(kept.toJson())!.seen, kept.seen);

    // 前の版は、いまいる段だけを残していた。それより前の段を、見終えたものとして読む。
    Set<String>? before(String step) => read({'step': step})?.seen;
    expect(before('insights'), isEmpty);
    expect(before('inbox'), isEmpty);
    expect(before('stale'), {'inbox', 'unassigned', 'projects'});
    expect(before('finish'), {...weekStepNames});
    expect(before('知らない段'), isNull);

    // 前の版に戻しても、次に見る段から続けられる。
    String step(Iterable<String> seen) =>
        read({'seen': [...seen]})!.toJson()['step'] as String;
    expect(step([]), 'inbox');
    expect(step(['inbox', 'projects']), 'unassigned');
    expect(step(weekStepNames), 'finish');

    // 壊れたものは使わない。
    expect(read({}), isNull);
    expect(read({'seen': 'inbox'}), isNull);
    expect(read({'seen': const <String>[], 'started': 'きのう'}), isNull);
    expect(read({'seen': const <String>[], 'base': null}), isNull);
    expect(WeeklyProgress.fromJson('inbox'), isNull);
  });

  testWidgets('「見直す」を段ごとに見終え、最後に見直したと残す。見終えた段は端末に残り、続きから始められる', (t) async {
    final files = fixtureFiles();
    final (c, access) = await _open(t, files);
    Finder nudge(String text) => find.descendant(
      of: _at('records-weekly'),
      matching: find.textContaining(text),
    );
    // 「記録」: 見直した記録がないので、入口を出す。
    await openPage(t, 'recent');
    expect(nudge('週次レビュー'), findsOneWidget);
    expect(nudge('まだ見直した記録がありません'), findsOneWidget);
    await tapShown(t, _at('records-weekly'));
    await settleRows(t);

    // 見直すもののある段だけが並び、まだ見ていない最初の段が開いている。
    expect(_at('weekly-step-inbox').hitTestable(), findsOneWidget);
    expect(_steps(t), {'inbox': '4件', 'stale': '1件'});
    expect(_opened(t), ['inbox']);
    expect(_said(t, 'weekly-none'), contains('「進行中のプロジェクト」「返事待ち」'));
    // 途中までは「見直した」を目立たせず、押すまで何も送らない。
    expect(t.widget(_at('weekly-done')), isA<OutlinedButton>());

    // 見終えると、閉じて次の段が開く。見終えたことは端末に残る。
    await press(t, _at('weekly-seen-inbox'));
    await settleRows(t);
    expect(_steps(t), {'inbox': '見終えた・残り4件', 'stale': '1件'});
    expect(_opened(t), ['stale']);
    expect(_said(t, 'weekly-finish-left'), startsWith('まだ見ていないもの: 「止まっているもの」。'));
    expect(c.weeklyProgress?.seen, {'inbox'});
    expect(c.weeklyProgress?.started, hubToday());
    expect(access.states['settings.json'], contains('weeklyReview'));

    // 離れて戻っても、続きから始められる。
    await openPage(t, 'recent');
    expect(nudge('週次レビューの続き'), findsOneWidget);
    await tapShown(t, _at('records-weekly'));
    await settleRows(t);
    expect(_opened(t), ['stale']);

    // ひととおり見終えたら「見直した」が主なボタンになる。依頼は本人が押したときだけ作る。
    await press(t, _at('weekly-seen-stale'));
    await settleRows(t);
    expect(_opened(t), isEmpty);
    expect(_at('weekly-finish-left'), findsNothing);
    expect(t.widget(_at('weekly-done')), isA<FilledButton>());
    expect(_at('weekly-done').hitTestable(), findsOneWidget);
    expect(access.requests, isEmpty);
    await press(t, _at('weekly-done'));
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'weekly-review');
    expect(request['on'], hubToday());

    // 反映されるまでは、待っていることを示し、重ねて送らない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await t.pumpAndSettle();
    expect(_at('weekly-sent'), findsOneWidget);
    expect(_at('weekly-done'), findsNothing);
    await expectLater(c.requestWeeklyReview(), throwsStateError);

    // 反映されると、今日見直したと出て、入口もなくなる。途中の進み具合も使わない。
    access.current = fixture(withWeeklyReview(files, hubToday()));
    await c.reload();
    await t.pumpAndSettle();
    expect(_said(t, 'weekly-last'), '今日、見直しました。');
    expect(_steps(t), {'inbox': '4件', 'stale': '1件'});
    expect(_at('weekly-sent'), findsNothing);
    expect(_at('weekly-done'), findsNothing);
    expect(c.weeklyProgress, isNull);
    await expectLater(c.requestWeeklyReview(), throwsStateError);
    await openPage(t, 'recent');
    expect(_at('records-weekly'), findsNothing);
  });

  testWidgets('別の端末で見直したら、この端末の途中の進み具合は使わない', (t) async {
    final files = fixtureFiles();
    final (c, access) = await _open(t, files);
    await c.markWeekSeen('waiting');
    await c.markWeekSeen('知らない段');
    expect(c.weeklyProgress?.seen, {'waiting'});

    // アプリを開き直しても、続きから始められる。
    Future<WeeklyProgress?> reopened() async {
      final again = HubController(access, sampleLoader: () async => files);
      addTearDown(again.dispose);
      await again.useSample();
      return again.weeklyProgress;
    }

    expect((await reopened())?.seen, {'waiting'});

    // 始めてから7日以上たった進み具合は使わない。
    final kept = access.states['settings.json']!,
        settings = jsonDecode(kept) as Map<String, dynamic>,
        weekly = settings['weeklyReview'] as Map<String, dynamic>;
    (weekly.values.single as Map<String, dynamic>)['started'] =
        addScheduleDays(hubToday(), -7);
    access.states['settings.json'] = jsonEncode(settings);
    expect(await reopened(), isNull);
    access.states['settings.json'] = kept;

    // 昨日、別の端末で見直していた。
    access.current = fixture(
      withWeeklyReview(files, addScheduleDays(hubToday(), -1)),
    );
    await c.reload();
    await t.pumpAndSettle();
    expect(c.weeklyProgress, isNull);
    await openPage(t, 'recent');
    expect(_at('records-weekly'), findsNothing);
    await openPage(t, 'digest');
    expect(_said(t, 'weekly-last'), contains('（1日前）です。'));
    // 「見直す」は、いつでも始められる（開いただけでは、どの段も開かない）。
    expect(_opened(t), isEmpty);
    expect(_at('weekly-done'), findsOneWidget);
  });

  testWidgets('対応前の本体では、「見直す」も、「記録」の入口も出さない', (t) async {
    final (c, _) = await _open(t, withoutWeeklyReview(fixtureFiles()));
    await openPage(t, 'recent');
    expect(_at('records-weekly'), findsNothing);
    await openPage(t, 'weekly');
    expect(find.text('この7日間'), findsWidgets);
    expect(_at('weekly-review'), findsNothing);
    expect(_at('weekly-done'), findsNothing);
    await expectLater(c.requestWeeklyReview(), throwsStateError);
  });
}
