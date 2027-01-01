import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'recurring_ask_preferences_test.dart' show openMore;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'nav_helpers.dart';

const twoOptions = [
  ItemOption('直接渡す', pros: '確実に届く', cons: '往復で半日かかる'),
  ItemOption('郵送する', pros: '手間が少ない'),
];

/// 本体が書く形で、項目一覧の項目に選択肢を並べる。
Map<String, String> withOptions(
  Map<String, String> files,
  int index, {
  String since = '2026-11-10',
  List<ItemOption> list = twoOptions,
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['options'] = {
    'id': 'OPT-${'0' * 24}${index.toString().padLeft(2, '0')}',
    'since': since,
    'list': [for (final o in list) o.toJson()],
  };
  return {...files, path: jsonEncode(items)};
}

/// 対応表から選択肢の依頼を外す（対応前の本体）。
Map<String, String> withoutOptions(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != 'item-options') o,
  ];
  features.remove('item_options');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

Future<(HubController, MemoryUIAccess)> open(Map<String, String> files) async {
  final access = MemoryUIAccess()..current = fixture(files);
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await c.useSample();
  return (c, access);
}

Future<void> refused(
  Future<CaptureResult> Function() call,
  MemoryUIAccess access,
  String message,
) async {
  final before = access.requests.length;
  // 前提の確かめで同期して断るものもあるので、Future.syncで受ける。
  await expectLater(
    Future.sync(call),
    throwsA(isA<StateError>().having((e) => e.message, 'message', message)),
  );
  expect(access.requests.length, before);
}

void main() {
  test('項目一覧の選択肢と本体の上限を読み、対応前の本体では使わない', () {
    final plain = HubRepository(fixture(fixtureFiles()));
    expect(plain.intakeFeatures.options, isTrue);
    expect(plain.intakeFeatures.optionsLimits, (
      min: 2,
      max: 4,
      labelMaxChars: 40,
      noteMaxChars: 80,
      reasonMaxChars: 200,
      undecidedDays: 14,
    ));
    final old = HubRepository(fixture(withoutOptions(fixtureFiles())));
    expect(old.intakeFeatures.options, isFalse);
    expect(old.intakeFeatures.optionsLimits, isNull);

    final repo = HubRepository(fixture(withOptions(fixtureFiles(), 1)));
    expect(repo.warnings, isEmpty);
    final item = repo.projects[projectId]!.nowItems[1];
    expect(item.choosing, isTrue);
    expect(
      (item.optionsId, item.optionsSince),
      ('OPT-${'0' * 24}01', '2026-11-10'),
    );
    expect(item.options, twoOptions);
    expect(
      decisionLabel('直接渡す', '先方の都合に合わせやすい', ['郵送する']),
      '「直接渡す」にした（理由: 先方の都合に合わせやすい）。見送った案: 郵送する',
    );

    // 同じ名前が重なる・1個だけの並びは、形の合わない一覧として読まない。
    for (final bad in [
      [twoOptions[0], twoOptions[0]],
      [twoOptions[0]],
    ]) {
      final broken = HubRepository(
        fixture(withOptions(fixtureFiles(), 1, list: bad)),
      );
      expect(broken.warnings, isNotEmpty);
    }
  });

  test('文面が変わる前のキーで並べた選択肢も、「これまでの動き」に出る', () {
    final files = withOptions(fixtureFiles(), 1);
    final item = HubRepository(fixture(files)).projects[projectId]!.nowItems[1];
    final id = item.optionsId!;
    final repo = HubRepository(
      fixture({
        ...files,
        '90_system/item-options/$id.json': jsonEncode({
          'schema_version': 1,
          'id': id,
          'project_id': projectId,
          'item_key': 'f' * 64,
          'section': 'open',
          'text': item.text,
          'input_id': item.inputId,
          'options': {
            'since': '2026-11-10',
            'list': [for (final o in twoOptions) o.toJson()],
          },
          'source': 'cli',
          'created_at': '2026-11-10T00:00:00.000Z',
        }),
      }),
    );
    expect(repo.warnings, isEmpty);
    final now = repo.projects[projectId]!.nowItems[1];
    expect(
      repo.itemTimeline(projectId, now).map((e) => e.label),
      contains('選択肢を並べた（2個）'),
    );
  });

  test('送れる選択肢の並びと文字の形を本体と同じに確かめる', () {
    expect(validOptionList(twoOptions), isTrue);
    expect(validOptionList([...twoOptions, ...twoOptions]), isFalse);
    expect(validOptionList([twoOptions[0]]), isFalse);
    expect(
      validOptionList([for (var i = 0; i < 5; i++) ItemOption('案$i')]),
      isFalse,
    );
    expect(validOptionText(' 前に空白', 40), isFalse);
    expect(validOptionText('改行\nあり', 40), isFalse);
    expect(validOptionText('x' * 41, 40), isFalse);
    expect(validOptionText('x' * 40, 40), isTrue);
  });

  test('Dartの選択肢の依頼と、選んで決めた報告を本体が受理し、NOWには個数だけ・経緯に選んだ理由が残る', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(fixture(files)).projects[projectId]!.nowItems[1];
      expect(item.section, 'open');
      final service = CaptureService(access, location);
      // 形の合わない並び・次の一手・選択肢のない項目の「外す」は保存しない。
      final next = HubRepository(fixture(files))
          .projects[projectId]!
          .nowItems
          .first;
      for (final (target, list) in [
        (item, [twoOptions[0]]),
        (item, [twoOptions[0], twoOptions[0]]),
        (next, twoOptions),
        (item, null),
      ]) {
        await expectLater(
          service.saveItemOptions(
            'e1111111-2222-4333-8444-555555555555',
            projectId,
            target,
            list,
          ),
          throwsFormatException,
        );
      }
      final saved = await service.saveItemOptions(
        'e1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        twoOptions,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['operation'], 'item-options');
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.optionsRequestIdFor(item.key), saved.requestId);
      expect(pending.pendingFor(item), contains('選択肢'));
      final listed = await protocol(
        access,
        saved.requestId,
        await _write(access, 'options', files),
        'options',
      );
      final synced = HubRepository(fixture(listed));
      expect(synced.warnings, isEmpty);
      final now = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(now.options, twoOptions);
      expect(synced.optionsRequestIdFor(item.key), isNull);
      expect(synced.latestOptionsIdFor(item.key), now.optionsId);
      expect(
        synced.itemTimeline(projectId, now).map((e) => e.label),
        contains(startsWith('選択肢を並べた')),
      );

      // 選んだ名前が並びにない・解決以外の報告には添えない。
      for (final (action, chosen) in [('resolve', 'ない案'), ('reopen', '直接渡す')]) {
        await expectLater(
          service.saveItemResolution(
            'e2222222-2222-4333-8444-555555555555',
            projectId,
            now,
            action,
            chosen: chosen,
          ),
          throwsFormatException,
        );
      }
      final decided = await service.saveItemResolution(
        'e2222222-2222-4333-8444-555555555555',
        projectId,
        now,
        'resolve',
        chosen: '直接渡す',
        decisionReason: '先方の都合に合わせやすい',
      );
      final resolved = HubRepository(
        fixture(
          await protocol(
            access,
            decided.requestId,
            await _write(access, 'decided', listed),
            'decided',
          ),
        ),
      );
      expect(resolved.warnings, isEmpty);
      final done = resolved.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(done.resolved, isTrue);
      expect(
        resolved.itemTimeline(projectId, done).map((e) => e.label),
        contains('決まった：「直接渡す」にした（理由: 先方の都合に合わせやすい）。見送った案: 郵送する'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  group('選択肢の依頼の前提', () {
    test('対応前の本体・次の一手・変わらない並び・選択肢のない項目の「外す」は送らない', () async {
      final (old, oldAccess) = await open(withoutOptions(fixtureFiles()));
      final oldItem = old.repository!.projects[projectId]!.nowItems[1];
      await refused(
        () => old.requestItemOptions(
          projectId,
          oldItem.key,
          twoOptions,
          seen: const [],
        ),
        oldAccess,
        'Mac miniの本体が選択肢に対応していません。本体を更新してください。',
      );

      final files = withOptions(fixtureFiles(), 1);
      final (c, access) = await open(files);
      final items = c.repository!.projects[projectId]!.nowItems;
      await refused(
        () => c.requestItemOptions(
          projectId,
          items[0].key,
          twoOptions,
          seen: const [],
        ),
        access,
        '選択肢を並べられるのは「まだ決めていないこと」の項目だけです。',
      );
      await refused(
        () => c.requestItemOptions(
          projectId,
          items[1].key,
          twoOptions,
          seen: twoOptions,
        ),
        access,
        '選択肢は変わっていません。',
      );
      await refused(
        () =>
            c.requestItemOptions(projectId, items[2].key, null, seen: const []),
        access,
        'この項目には選択肢が並んでいません。',
      );
      await refused(
        () => c.requestItemOptions(
          unassignedScope,
          items[1].key,
          twoOptions,
          seen: const [],
        ),
        access,
        'プロジェクト未定の行には選択肢を並べられません。',
      );
      // 並びを直す・外す依頼は送れ、依頼済みなら重ねない。
      expect(
        (await c.requestItemOptions(projectId, items[1].key, [
          ...twoOptions,
          const ItemOption('先送りする'),
        ], seen: twoOptions)).saved,
        isTrue,
      );
      access.current = fixture({
        ...files,
        for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
      });
      await c.reload();
      await refused(
        () => c.requestItemOptions(
          projectId,
          items[1].key,
          null,
          seen: twoOptions,
        ),
        access,
        'この項目の選択肢は依頼済みです。「反映待ち」で確かめてください。',
      );
      // 選択肢の依頼が反映されるまでは、選んで決めない。
      await refused(
        () => c.requestItemResolution(
          projectId,
          items[1].key,
          'resolve',
          chosen: '直接渡す',
        ),
        access,
        'この項目の選択肢の依頼が反映されるまで待ってから決めてください。',
      );
    });

    test('選んだ名前が今の並びにない・理由が長い・決まった以外の報告には添えない', () async {
      final (c, access) = await open(withOptions(fixtureFiles(), 1));
      final key = c.repository!.projects[projectId]!.nowItems[1].key;
      await refused(
        () => c.requestItemResolution(projectId, key, 'resolve', chosen: 'ない案'),
        access,
        '現状が更新されています。表示を確認してから操作してください。',
      );
      await refused(
        () => c.requestItemResolution(
          projectId,
          key,
          'resolve',
          chosen: '直接渡す',
          decisionReason: 'x' * 201,
        ),
        access,
        '理由は200文字までの1行で入力してください。',
      );
      await refused(
        () => c.requestItemResolution(projectId, key, 'reopen', chosen: '直接渡す'),
        access,
        '項目と操作を確認してください。',
      );
      final saved = await c.requestItemResolution(
        projectId,
        key,
        'resolve',
        chosen: '直接渡す',
        decisionReason: '先方の都合に合わせやすい',
      );
      expect(saved.saved, isTrue);
      final meta = parseMarkdown(access.requests.values.single).meta;
      expect(
        (meta['operation'], meta['chosen'], meta['decision_reason']),
        ('item-resolution', '直接渡す', '先方の都合に合わせやすい'),
      );
    });
  });

  testWidgets('「まだ決めていないこと」の「…」から選択肢を並べ、行に名前を示し、詳細の「これにする」から理由ごと決める', (
    tester,
  ) async {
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
    final items = c.repository!.projects[projectId]!.nowItems,
        next = items[0].key.substring(0, 12),
        open = items[1],
        short = open.key.substring(0, 12);

    // 次の一手には出さない。
    await openMore(tester, next);
    expect(find.byKey(Key('options-$next')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await settleRows(tester);
    await tapShown(tester, find.byKey(Key('options-$short')));
    expect(find.byKey(const Key('options-dialog')), findsOneWidget);
    // 名前が要ることは、書く前からは言わず、良い点だけを書いた行で伝える。
    List<String?> problems() => [
      for (final i in [0, 1])
        tester
            .widget<TextField>(find.byKey(Key('option-label-$i')))
            .decoration!
            .errorText,
    ];
    expect(problems(), [null, null]);
    await tester.enterText(find.byKey(const Key('option-pros-0')), '確実に届く');
    await tester.pumpAndSettle();
    expect(problems(), [isNotNull, null]);
    await tester.enterText(find.byKey(const Key('option-label-0')), '直接渡す');
    await tester.enterText(find.byKey(const Key('option-cons-0')), '往復で半日かかる');
    await tester.enterText(find.byKey(const Key('option-label-1')), '直接渡す');
    await tester.pumpAndSettle();
    // 同じ名前は送れない。
    expect(find.text('同じ名前の選択肢があります。'), findsWidgets);
    await tester.enterText(find.byKey(const Key('option-label-1')), '郵送する');
    await tester.enterText(find.byKey(const Key('option-pros-1')), '手間が少ない');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('options-submit')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-options');
    expect(request['item_key'], open.key);
    expect(request['options'], [for (final o in twoOptions) o.toJson()]);

    // 同期して反映待ちになると、行に示し、操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    final entry = find.byKey(Key('confirm-entry-$short'));
    expect(
      find.descendant(of: entry, matching: find.textContaining('選択肢は反映待ち')),
      findsOneWidget,
    );
    expect(find.byKey(Key('options-$short')), findsNothing);

    // 反映後: 行に選択肢を並べ、「ほか」に直す・外す。
    final marked = withOptions(files, 1, since: hubToday());
    access.current = fixture(marked);
    access.requests.clear();
    await c.reload();
    await tester.pumpAndSettle();
    for (final (i, label) in ['直接渡す', '郵送する'].indexed) {
      expect(
        find.descendant(
          of: find.byKey(Key('option-$i-$short')),
          matching: find.text(label),
        ),
        findsOneWidget,
      );
    }
    await openMore(tester, short);
    expect(find.text('選択肢を直す'), findsOneWidget);
    expect(find.byKey(Key('options-clear-$short')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // 右の欄の選択肢の「これにする」で、理由を添えて決める。
    await openNextRow(tester, short);
    expect(find.byKey(Key('options-label-$short')), findsOneWidget);
    expect(find.text('良い点: 確実に届く'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('detail-option-choose-0')));
    await tester.tap(find.byKey(const Key('detail-option-choose-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('decision-dialog')), findsOneWidget);
    expect(find.textContaining('見送った案（郵送する）'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('decision-reason')),
      '先方の都合に合わせやすい',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('decision-submit')));
    await tester.pumpAndSettle();
    final decided = parseMarkdown(access.requests.values.single).meta;
    expect(
      (
        decided['operation'],
        decided['action'],
        decided['chosen'],
        decided['decision_reason'],
      ),
      ('item-resolution', 'resolve', '直接渡す', '先方の都合に合わせやすい'),
    );
  });
}

Future<String> _write(
  TempAccess access,
  String name,
  Map<String, String> files,
) async {
  final file = File('${access.directory.path}/base-$name.json');
  await file.writeAsString(jsonEncode(files));
  return file.path;
}
