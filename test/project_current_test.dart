import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/hub/project_current.dart';

import 'actions_test.dart' show withRequest;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';

import 'package:context_hub_client/ui/look/buttons.dart';

import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

const _operation = '11111111-2222-4333-8444-888888888888';
const _itemsPath = '90_system/now-items/$projectId.json';
const _own = 'PCU-01KDFA0000000000000000000A';

/// 本体が書く形で、書いた現在地をNOWと項目一覧に載せる（NOWのhashも合わせる）。
Map<String, String> withCurrent(
  Map<String, String> files, {
  List<String> lines = const ['原稿は半分まで', '会場の返事を待っている'],
  String writtenAt = '2026-12-27T01:00:00.000Z',
  String id = _own,
}) {
  final items = jsonDecode(files[_itemsPath]!) as Map<String, dynamic>;
  items['current'] = {'id': id, 'lines': lines, 'written_at': writtenAt};
  final on = hubToday(DateTime.parse(writtenAt));
  final now = files[nowPath]!, old = autoRegion(parseMarkdown(now).body)!.auto;
  final auto = old.replaceFirst(
    '# 現在地\n',
    '# 現在地\n${lines.map((l) => '- 本人が書いた（$on）: $l\n').join()}',
  );
  return {
    ...files,
    _itemsPath: jsonEncode(items),
    nowPath: now
        .replaceFirst(old, auto)
        .replaceFirst(
          'generated_hash: sha256:${digest(old)}',
          'generated_hash: sha256:${digest(auto)}',
        ),
  };
}

Map<String, String> withoutSupport(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map
    ..remove('project_current');
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

Future<(HubController, MemoryUIAccess)> openProject(
  WidgetTester tester,
  Map<String, String> files,
) async {
  tester.view.physicalSize = const Size(1280, 1600);
  tester.view.devicePixelRatio = 1;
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
  await tester.tap(find.byKey(const Key('project-$projectId')).first);
  await tester.pumpAndSettle();
  return (c, access);
}

void main() {
  test('書いた現在地を、AIが読み取った行と分けて読む', () {
    final files = withCurrent(fixtureFiles()),
        repo = HubRepository(fixture(files)),
        project = repo.projects[projectId]!;
    expect(repo.warnings, isEmpty);
    expect(
      project.warnings,
      HubRepository(fixture()).projects[projectId]!.warnings,
    );
    expect(project.ownCurrent!.lines, ['原稿は半分まで', '会場の返事を待っている']);
    expect(project.ownCurrent!.writtenOn, '2026-12-27');
    expect(project.sections['current']!.map((e) => e.own), [true, true, false]);
    // 本人が書いた行は、「前回見てから」の変化に数えない。
    expect(
      HubController.seenItemsOf(project).length,
      HubController.seenItemsOf(HubRepository(fixture()).projects[projectId]!)
          .length,
    );
    // 出典の付いた行は、文が同じ形で始まってもAIの読み取りとして扱う。
    final fake = files[nowPath]!.replaceFirst(
      '- サンプルで原文保存を確認した。 [',
      '- 本人が書いた（2026-12-27）: 済んだ [',
    );
    expect(
      HubRepository(fixture({...files, nowPath: fake}))
          .projects[projectId]!
          .sections['current']!
          .last
          .own,
      isFalse,
    );
    // 書いていない・形の合わない現在地はnull（項目の操作は止めない）。
    expect(HubRepository(fixture()).projects[projectId]!.ownCurrent, isNull);
    final broken = jsonDecode(files[_itemsPath]!) as Map<String, dynamic>;
    broken['current'] = {'id': 'x', 'lines': []};
    final kept = HubRepository(
      fixture({...files, _itemsPath: jsonEncode(broken)}),
    );
    expect(kept.projects[projectId]!.ownCurrent, isNull);
    expect(kept.projects[projectId]!.nowItems, isNotEmpty);
    expect(kept.warnings, isNotEmpty);
  });

  test('現在地の依頼を本体が受理して載せ、下げる依頼で外れる。古い表示からの依頼は本体が断る', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final service = CaptureService(access, location);
    for (final lines in [
      ['一', '二', '三', '四'],
      ['あ' * 101],
      ['前後の空白 '],
    ]) {
      await expectLater(
        service.saveProjectCurrent(_operation, projectId, null, lines),
        throwsFormatException,
      );
    }
    final saved = await service.saveProjectCurrent(
      _operation,
      projectId,
      null,
      ['原稿は半分まで', '会場の返事を待っている'],
    );
    final pending = await withRequest(access, fixtureFiles(), saved.requestId);
    expect(pending.warnings, isEmpty);
    expect(pending.pendingCurrentOf(projectId)!.lines, [
      '原稿は半分まで',
      '会場の返事を待っている',
    ]);
    expect(
      pending.intake.firstWhere((i) => i.id == saved.requestId).title,
      startsWith('現在地の依頼: 原稿は半分まで / 会場の返事を待っている'),
    );

    final files = await protocol(
      access,
      saved.requestId,
      'assets/sample.json',
      'one',
    );
    final repo = HubRepository(fixture(files)),
        project = repo.projects[projectId]!;
    expect(repo.warnings, isEmpty);
    expect(
      project.warnings,
      HubRepository(fixture()).projects[projectId]!.warnings,
    );
    expect(repo.pendingCurrentOf(projectId), isNull);
    expect(project.ownCurrent!.lines, ['原稿は半分まで', '会場の返事を待っている']);
    expect(project.sections['current']!.take(2).every((e) => e.own), isTrue);
    expect(
      repo.intake.firstWhere((i) => i.id == saved.requestId).detail,
      '現在地をMac miniが反映しました。',
    );
    // 受け付けの記録だけが先に届いた間は、反映待ちのまま示す。
    final halfway = HubRepository(
      fixture({
        ...files,
        nowPath: fixtureFiles()[nowPath]!,
        _itemsPath: jsonEncode({
          ...jsonDecode(fixtureFiles()[_itemsPath]!) as Map,
          'generated_at': '2026-12-01T00:00:00.000Z',
        }),
      }),
    );
    expect(halfway.pendingCurrentOf(projectId), isNotNull);

    final next = File('${access.directory.path}/next.json')
      ..writeAsStringSync(jsonEncode(files));
    final cleared = await service.saveProjectCurrent(
      '21111111-2222-4333-8444-888888888888',
      projectId,
      project.ownCurrent!.id,
      [],
    );
    final after = HubRepository(
      fixture(await protocol(access, cleared.requestId, next.path, 'two')),
    );
    expect(after.projects[projectId]!.ownCurrent, isNull);
    expect(after.pendingCurrentOf(projectId), isNull);
    expect(
      after.projects[projectId]!.sections['current']!.any((e) => e.own),
      isFalse,
    );
  });

  test('書いた後に記録が増えて14日以上たったら、件数を添えて書き直しを促す', () {
    final today = hubToday();
    String at(int daysAgo) =>
        '${addScheduleDays(today, -daysAgo)}T00:00:00.000Z';
    // サンプルの記録（2026-09-14）より前に書いた現在地。
    HubRepository read(String writtenAt, [Map<String, String>? files]) =>
        HubRepository(
          fixture(withCurrent(files ?? fixtureFiles(), writtenAt: writtenAt)),
        );
    final old = read('2026-09-01T00:00:00.000Z');
    final count = old.recordsSinceCurrent(
      projectId,
      old.projects[projectId]!.ownCurrent!,
    );
    expect(count, greaterThan(0));
    expect(staleCurrentRecords(old, old.projects[projectId]!), count);
    // 書いた後の記録がなければ促さない。
    final fresh = read(at(15));
    expect(
      fresh.recordsSinceCurrent(
        projectId,
        fresh.projects[projectId]!.ownCurrent!,
      ),
      0,
    );
    expect(staleCurrentRecords(fresh, fresh.projects[projectId]!), isNull);
    // 対応前の本体では、日数が分からないので促さない。
    final unsupported = read(
      '2026-09-01T00:00:00.000Z',
      withoutSupport(fixtureFiles()),
    );
    expect(
      staleCurrentRecords(unsupported, unsupported.projects[projectId]!),
      isNull,
    );
  });

  testWidgets('「現在地を書く」から依頼し、反映待ち・載った後・書き直し・下げるを示す', (tester) async {
    final files = fixtureFiles();
    final (c, access) = await openProject(tester, files);
    await tester.tap(find.byKey(const Key('project-current-edit')));
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('project-current-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(
      find.byKey(const Key('project-current-text')),
      '一\n二\n三\n四',
    );
    await tester.pumpAndSettle();
    expect(find.text('3行までにしてください。'), findsOneWidget);
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.enterText(
      find.byKey(const Key('project-current-text')),
      '- 原稿は半分まで\n\n会場の返事を待っている',
    );
    await tester.pumpAndSettle();
    await tester.tap(submit);
    await tester.pumpAndSettle();
    final request = access.requests.entries.single,
        doc = parseMarkdown(request.value);
    expect(
      (
        doc.meta['operation'],
        doc.meta['base'],
        doc.meta['confirmed'],
        doc.body,
      ),
      ('project-current', null, true, '原稿は半分まで\n会場の返事を待っている'),
    );

    access.current = fixture({
      ...files,
      'Input/${request.key}.md': request.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('own-current-pending')), findsOneWidget);
    expect(
      tester
          .widget<HubLink>(find.byKey(const Key('project-current-edit')))
          .onPressed,
      isNull,
    );

    access.requests.clear();
    access.current = fixture(
      withCurrent(files, writtenAt: '2026-09-01T00:00:00.000Z'),
    );
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('own-current')), findsOneWidget);
    final on = nextWritten('2026-09-01', hubToday());
    expect(find.text('自分で書いた・$on'), findsOneWidget);
    expect(find.textContaining('原稿は半分まで'), findsOneWidget);
    expect(find.byKey(const Key('own-current-stale')), findsOneWidget);
    expect(find.text('書き直す'), findsOneWidget);

    // 書いている間に別の端末で書き直されたら、保存せず、今の文を示して書いた内容を残す。
    await tester.tap(find.byKey(const Key('project-current-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('project-current-text')),
      '原稿を書き終えた',
    );
    await tester.pumpAndSettle();
    access.current = fixture(
      withCurrent(
        files,
        lines: ['別の端末で書いた'],
        id: 'PCU-01KDFA0000000000000000000B',
      ),
    );
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    expect(find.textContaining('今の現在地: 別の端末で書いた'), findsOneWidget);
    expect(find.text('原稿を書き終えた'), findsOneWidget);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(
      parseMarkdown(access.requests.values.single).meta['base'],
      'PCU-01KDFA0000000000000000000B',
    );

    // 下げるときは確かめる。
    access.requests.clear();
    access.current = fixture(withCurrent(files));
    await c.reload();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('project-current-edit')));
    await tester.pumpAndSettle();
    // 確認で「やめる」なら、書きかけの文のまま入力の画面に残る。
    await tester.enterText(
      find.byKey(const Key('project-current-text')),
      '書きかけの文',
    );
    await tester.tap(find.byKey(const Key('project-current-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('やめる').last);
    await tester.pumpAndSettle();
    expect(find.text('書きかけの文'), findsOneWidget);
    await tester.tap(find.byKey(const Key('project-current-clear')));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    await tester.tap(find.byKey(const Key('project-current-clear-confirm')));
    await tester.pumpAndSettle();
    final clear = parseMarkdown(access.requests.values.single);
    expect((clear.meta['base'], clear.body), (_own, ''));
  });

  testWidgets('対応前の本体では「現在地を書く」を出さない', (tester) async {
    await openProject(tester, withoutSupport(fixtureFiles()));
    expect(find.byKey(const Key('project-current-edit')), findsNothing);
  });
}
