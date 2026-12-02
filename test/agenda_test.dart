import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/people.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/views.dart' show withoutAgendaSection;

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'people_test.dart' show personFiles;
import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'recurring_ask_preferences_test.dart' show openMore;

/// 本体が書く形で、項目一覧の項目に「次に話すこと」の印を付ける。
Map<String, String> withAgenda(
  Map<String, String> files,
  int index, {
  String person = 'tanaka',
  String project = projectId,
}) {
  final path = '90_system/now-items/$project.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['agenda'] = {
    'id': 'AGD-${'0' * 24}${index.toString().padLeft(2, '0')}',
    'person': person,
  };
  return {...files, path: jsonEncode(items)};
}

/// 対応表から「次に話すこと」の依頼を外す（対応前の本体）。
Map<String, String> withoutAgenda(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != 'item-agenda') o,
  ];
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// 田中さんを登録した、サンプルのVault。
Map<String, String> withPerson([Map<String, String>? files]) => {
  ...(files ?? fixtureFiles()),
  ...personFiles(),
};

void main() {
  test('項目一覧の「次に話すこと」を読み、人ごとに集める（片付いた項目と不正な印は使わない）', () {
    final plain = HubRepository(fixture(withPerson()));
    expect(plain.intakeFeatures.agenda, isTrue);
    expect(
      HubRepository(fixture(withoutAgenda(withPerson()))).intakeFeatures.agenda,
      isFalse,
    );
    expect(plain.agendaFor('tanaka'), isEmpty);

    final repo = HubRepository(fixture(withAgenda(withPerson(), 1)));
    expect(repo.warnings, isEmpty);
    final item = repo.projects[projectId]!.nowItems[1];
    expect((item.agendaId, item.agendaPerson), ('AGD-${'0' * 24}01', 'tanaka'));
    expect([for (final a in repo.agendaFor('tanaka')) a.item.key], [item.key]);
    expect(repo.agendaFor('tanaka').single.scope, projectId);

    // メモに名前か呼び名が出てくる人のうち、次に話すことがある人を返す。
    expect(
      [
        for (final a in repo.agendaPeopleIn('今日は田中と打ち合わせ'))
          (a.person.id, a.count),
      ],
      [('tanaka', 1)],
    );
    expect(repo.agendaPeopleIn('今日は佐藤さんと打ち合わせ'), isEmpty);

    // 不正な印は壊れた一覧として扱う。
    final bad = withAgenda(withPerson(), 1, person: 'Bad Id');
    expect(HubRepository(fixture(bad)).projects[projectId]!.nowItems, isEmpty);
    expect(HubRepository(fixture(bad)).warnings, isNotEmpty);
  });

  test('名前の一致は本体と同じく、全角・半角をそろえ、英数字の呼び名は語の途中に一致させない', () {
    final ken = HubPerson(
      id: 'ken',
      name: '佐藤健',
      aliases: ['Ken'],
      definitionHash: '',
    );
    expect(mentionsPerson('ＫＥＮに確認する', ken), isTrue);
    expect(mentionsPerson('ken-sanに確認', ken), isTrue);
    expect(mentionsPerson('Kenjiに確認', ken), isFalse);
    expect(mentionsPerson('佐藤健さんと話した', ken), isTrue);
    expect(mentionsPerson('佐藤さんと話した', ken), isFalse);
  });

  test('人の一覧から本体の「次に話すこと」の欄を除く（アプリは操作付きの欄を出す）', () {
    const body = '# 田中さん\n\n## 次に話すこと（1件）\n- 見積もり\n\n## 最近の記録（1件）\n- メモ\n';
    expect(withoutAgendaSection(body), '# 田中さん\n\n## 最近の記録（1件）\n- メモ\n');
    expect(
      withoutAgendaSection('# 田中さん\n\n## 次に話すこと（2件）\n- a\n- b\n'),
      '# 田中さん\n',
    );
    expect(withoutAgendaSection('# 田中さん\n'), '# 田中さん\n');
  });

  test('Dartの「次に話すこと」の依頼を本体が受理し、NOWには相手を載せず、項目一覧と人の画面に届く', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = withPerson(),
          item = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems
              .first;
      final service = CaptureService(access, location);
      // 付いていない印は外せず、不正な相手は送らない。
      await expectLater(
        service.saveItemAgenda(
          'b1111111-2222-4333-8444-555555555555',
          projectId,
          item,
          null,
        ),
        throwsFormatException,
      );
      await expectLater(
        service.saveItemAgenda(
          'b1111111-2222-4333-8444-555555555555',
          projectId,
          item,
          'Bad Id',
        ),
        throwsFormatException,
      );
      final saved = await service.saveItemAgenda(
        'b1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        'tanaka',
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(
        parseMarkdown(raw).meta,
        allOf(
          containsPair('operation', 'item-agenda'),
          containsPair('person', 'tanaka'),
        ),
      );
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.agendaRequestIdFor(item.key), saved.requestId);
      expect(pending.pendingFor(item), contains('次に話すこと'));
      expect(
        pending.intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('「次に話すこと」の依頼（相手: 田中さん）'),
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'agenda',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final now = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(now.agendaPerson, 'tanaka');
      expect(synced.agendaRequestIdFor(item.key), isNull);
      expect(synced.latestAgendaIdFor(item.key), now.agendaId);
      // 経緯に相手の名前で残る。
      expect(
        synced.itemTimeline(projectId, now).map((e) => e.label),
        contains('次に話すことにした（相手 田中さん）'),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('対応していない本体・登録していない相手・変わらない印は依頼しない', () async {
    final old = withoutAgenda(withPerson());
    final a = MemoryUIAccess()..current = fixture(old);
    final c = HubController(a, sampleLoader: () async => old);
    addTearDown(c.dispose);
    await c.useSample();
    final key = c.repository!.projects[projectId]!.nowItems.first.key;
    await expectLater(
      c.requestItemAgenda(projectId, key, 'tanaka'),
      throwsA(isA<StateError>()),
    );

    final files = withAgenda(withPerson(), 0);
    final b = MemoryUIAccess()..current = fixture(files);
    final d = HubController(b, sampleLoader: () async => files);
    addTearDown(d.dispose);
    await d.useSample();
    await expectLater(
      d.requestItemAgenda(projectId, key, 'tanaka'),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      d.requestItemAgenda(projectId, key, 'sato'),
      throwsA(isA<StateError>()),
    );
    expect(
      () => d.requestItemAgenda(projectId, key, 'Bad Id'),
      throwsStateError,
    );
    expect(a.requests, isEmpty);
    expect(b.requests, isEmpty);
    // 外す依頼は送れる。
    await d.requestItemAgenda(projectId, key, null);
    expect(parseMarkdown(b.requests.values.single).meta['person'], isNull);
  });

  testWidgets('項目の「…」から話す相手を選び、人の画面にまとまり、メモに名前が出ると知らせる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withPerson();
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
    final item = c.repository!.projects[projectId]!.nowItems.first,
        short = item.key.substring(0, 12);
    await openMore(tester, short);
    expect(find.byKey(Key('agenda-done-$short')), findsNothing);
    await tester.tap(find.byKey(Key('agenda-$short')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('agenda-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('agenda-person-tanaka')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-agenda');
    expect(request['item_key'], item.key);
    expect(request['person'], 'tanaka');

    // 反映待ちの間は、行に示し、操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(Key('agenda-pending-$short')), findsOneWidget);
    await openMore(tester, short);
    expect(find.byKey(Key('agenda-$short')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuItem<VoidCallback>), findsNothing);

    // 反映後は行に相手が出て、押すと人の画面へ移る。人の画面の先頭に「次に話すこと」がまとまる。
    final applied = withAgenda(files, 0);
    access.current = fixture(applied);
    access.requests.clear();
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.text('次に話すこと: 田中さん'), findsOneWidget);
    await tester.ensureVisible(find.byKey(Key('agenda-label-$short')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('agenda-label-$short')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('person-agenda')), findsOneWidget);
    expect(find.byKey(Key('person-agenda-$short')), findsOneWidget);
    await tester.tap(find.byKey(Key('person-agenda-done-$short')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外す').last);
    await tester.pumpAndSettle();
    final removal = parseMarkdown(access.requests.values.single).meta;
    expect((removal['operation'], removal['person']), ('item-agenda', null));
    access.requests.clear();

    // メモに田中さんの名前が出ると、保存後に次に話すことがあると知らせ、人の画面を開ける。
    await tester.tap(find.byKey(const Key('nav-home')).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-memo')).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '田中さんから電話があった');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(find.text('田中さんと次に話すことが1件あります'), findsOneWidget);
    await tester.tap(find.byKey(const Key('capture-agenda-open-tanaka')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('person-agenda')), findsOneWidget);
  });
}
