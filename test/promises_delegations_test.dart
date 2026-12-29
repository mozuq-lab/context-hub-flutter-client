import 'dart:convert';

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
import 'package:context_hub_client/ui/views.dart' show withoutPromiseSection;

import 'agenda_test.dart' show withAgenda, withPerson;
import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'recurring_ask_preferences_test.dart' show openMore;
import 'unassigned_records_test.dart' show writeFixture;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;

/// 本体が書く形で、項目一覧の項目に「頼まれたこと」の印を付ける（[person]か[who]のどちらか）。
Map<String, String> withPromise(
  Map<String, String> files,
  int index, {
  String? person = 'tanaka',
  String? who,
  String since = '2026-11-10',
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['promise'] = {
    'id': 'PROM-${'0' * 24}${index.toString().padLeft(2, '0')}',
    'since': since,
    'person': ?person,
    'who': ?who,
  };
  return {...files, path: jsonEncode(items)};
}

/// 本体が書く形で、項目一覧の項目に「AIに任せる」の印を付ける。
Map<String, String> withDelegation(
  Map<String, String> files,
  int index, {
  String since = '2026-11-10',
  String? to = 'Claude Code',
  String? note = 'READMEの手順を確かめる',
  String? worked,
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['delegation'] = {
    'id': 'DELEG-${'0' * 24}${index.toString().padLeft(2, '0')}',
    'since': since,
    'to': ?to,
    'note': ?note,
  };
  if (worked != null) {
    item['worked'] = {
      'on': worked,
      'input_id': 'IN-01M2DSFVQMH65989604KSVE1PV',
      'state': 'progressed',
      'tool': 'Claude Code',
    };
  }
  return {...files, path: jsonEncode(items)};
}

/// 対応表から頼まれたこと・AIに任せるの依頼を外す（対応前の本体）。
Map<String, String> withoutPromiseDelegation(Map<String, String> files) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  features['operations'] = [
    for (final o in features['operations'] as List)
      if (o != 'item-promise' && o != 'item-delegation') o,
  ];
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

void main() {
  test('項目一覧の「頼まれたこと」「AIに任せる」を読み、相手ごと・置き場ごとに集める', () {
    final plain = HubRepository(fixture(withPerson()));
    expect(plain.intakeFeatures.promise, isTrue);
    expect(plain.intakeFeatures.delegation, isTrue);
    expect(plain.intakeFeatures.promiseLimits?.undatedDays, 14);
    expect(plain.intakeFeatures.delegationLimits?.noteMaxChars, 200);
    final old = HubRepository(fixture(withoutPromiseDelegation(withPerson())))
        .intakeFeatures;
    expect((old.promise, old.delegation), (false, false));

    final files = withDelegation(
      withPromise(withAgenda(withPerson(), 1), 1),
      2,
      worked: '2026-11-20',
    );
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    final items = repo.projects[projectId]!.nowItems;
    final promised = items[1], delegated = items[2];
    expect(
      (promised.promiseId, promised.promiseSince, promised.promisePerson),
      ('PROM-${'0' * 24}01', '2026-11-10', 'tanaka'),
    );
    expect(promised.promised, isTrue);
    expect(promised.delegated, isFalse);
    expect(
      (delegated.delegationTo, delegated.delegationNote, delegated.delegated),
      ('Claude Code', 'READMEの手順を確かめる', true),
    );
    // 最後に動いた日は、任せた日と作業要約で名指しされた日の新しいほう。
    expect(delegationMoved(delegated), '2026-11-20');
    expect([for (final r in repo.promisedItems()) r.item.key], [promised.key]);
    expect(
      [for (final r in repo.promisedItems('tanaka')) r.item.key],
      [promised.key],
    );
    expect([for (final r in repo.delegatedItems) r.item.key], [delegated.key]);
    // 同じ人に頼まれた項目は「次に話すこと」に重ねない。
    expect(repo.agendaFor('tanaka'), isEmpty);
    expect(repo.latestPromiseIdFor(promised.key), isNull);

    // 名前で書いた相手は、名前か呼び名が出てくる人の画面に集める。
    final byName = HubRepository(
      fixture(withPromise(withPerson(), 0, person: null, who: '田中さん（営業）')),
    );
    final first = byName.projects[projectId]!.nowItems.first;
    expect(first.promiseWho, '田中さん（営業）');
    expect(byName.promisedBy(first), ['tanaka']);

    // 相手が両方ある・どちらもない・日付が不正な印は使わない。
    for (final bad in [
      {'since': '2026-11-10', 'person': 'tanaka', 'who': '山田さん'},
      {'since': '2026-11-10'},
      {'since': 'x', 'who': '山田さん'},
    ]) {
      final path = '90_system/now-items/$projectId.json',
          raw = jsonDecode(fixtureFiles()[path]!) as Map<String, dynamic>;
      ((raw['items'] as List)[0] as Map)['promise'] = {
        'id': 'PROM-${'0' * 26}',
        ...bad,
      };
      final r = HubRepository(
        fixture({...fixtureFiles(), path: jsonEncode(raw)}),
      );
      expect(r.projects[projectId]!.nowItems.any((i) => i.promised), isFalse);
    }
  });

  test('人の一覧から本体の「この人に頼まれていること」を除き、返したことは見出しを上げて残す', () {
    const body =
        '# 田中さん\n\n## この人に頼まれていること（1件）\n- 見積もり\n\n### 返したこと（30日以内に完了・解決にしたもの）\n- 12月1日に返した: 資料\n\n## 最近の記録（1件）\n- メモ\n';
    expect(
      withoutPromiseSection(body),
      '# 田中さん\n\n## 返したこと（30日以内に完了・解決にしたもの）\n- 12月1日に返した: 資料\n\n## 最近の記録（1件）\n- メモ\n',
    );
    expect(
      withoutPromiseSection('# 田中さん\n\n## この人に頼まれていること（2件）\n- a\n- b\n'),
      '# 田中さん\n',
    );
    expect(withoutPromiseSection('# 田中さん\n'), '# 田中さん\n');
  });

  test('Dartの「頼まれたこと」の依頼を本体が受理し、NOWに相手を載せず、人の画面に届く', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = withPerson(),
          item = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems
              .first;
      final service = CaptureService(access, location);
      // 付いていない印は外せず、相手が両方・どちらもない依頼は送らない。
      for (final bad in [
        null,
        (since: '2026-11-10', person: 'tanaka', who: '山田さん'),
        (since: '2026-11-10', person: null, who: null),
        (since: '2026-11-10', person: 'Bad Id', who: null),
      ]) {
        await expectLater(
          service.saveItemPromise(
            'c1111111-2222-4333-8444-555555555555',
            projectId,
            item,
            bad,
          ),
          throwsFormatException,
        );
      }
      final saved = await service.saveItemPromise(
        'c1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        (since: '2026-11-10', person: 'tanaka', who: null),
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['operation'], 'item-promise');
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.promiseRequestIdFor(item.key), saved.requestId);
      expect(pending.pendingFor(item), contains('頼まれたこと'));
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'promise',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final now = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect((now.promisePerson, now.promiseSince), ('tanaka', '2026-11-10'));
      expect(synced.promiseRequestIdFor(item.key), isNull);
      expect(synced.latestPromiseIdFor(item.key), now.promiseId);
      expect(
        synced.itemTimeline(projectId, now).map((e) => e.label),
        contains(startsWith('頼まれたことにした')),
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('Dartの「AIに任せる」の依頼を本体が受理し、NOWに相手とひとことを載せず、HOMEにまとまる', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(fixture(files))
              .projects[projectId]!
              .nowItems
              .first;
      final service = CaptureService(access, location);
      for (final bad in [
        null,
        (since: '2026-11-10', to: 'a\nb', note: null),
        (since: '2026-11-10', to: null, note: 'x' * 201),
        (since: '2026/11/10', to: null, note: null),
      ]) {
        await expectLater(
          service.saveItemDelegation(
            'd1111111-2222-4333-8444-555555555555',
            projectId,
            item,
            bad,
          ),
          throwsFormatException,
        );
      }
      final saved = await service.saveItemDelegation(
        'd1111111-2222-4333-8444-555555555555',
        projectId,
        item,
        (since: '2026-11-10', to: 'Claude Code', note: 'READMEの手順を確かめる'),
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['operation'], 'item-delegation');
      final pending = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(pending.warnings, isEmpty);
      expect(pending.delegationRequestIdFor(item.key), saved.requestId);
      expect(pending.pendingFor(item), contains('AIに任せる'));
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            await writeFixture(access, files),
            'delegation',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final now = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(
        (now.delegationSince, now.delegationTo, now.delegationNote),
        ('2026-11-10', 'Claude Code', 'READMEの手順を確かめる'),
      );
      expect(synced.delegationRequestIdFor(item.key), isNull);
      expect(synced.latestDelegationIdFor(item.key), now.delegationId);
      expect(synced.delegatedItems.single.item.key, item.key);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('登録していない相手・長すぎる名前・変わらない印・未来の日付は依頼しない', () async {
    final files = withDelegation(withPromise(withPerson(), 0), 1);
    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final items = c.repository!.projects[projectId]!.nowItems;
    final first = items[0].key, second = items[1].key;
    await expectLater(
      c.requestItemPromise(
        projectId,
        second,
        since: '2026-11-10',
        person: 'sato',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      () => c.requestItemPromise(
        projectId,
        second,
        since: '2026-11-10',
        who: 'x' * 41,
      ),
      throwsStateError,
    );
    await expectLater(
      c.requestItemPromise(
        projectId,
        first,
        since: '2026-11-10',
        person: 'tanaka',
      ),
      throwsA(isA<StateError>()),
    );
    expect(
      () => c.requestItemPromise(
        projectId,
        second,
        since: '2999-01-01',
        who: '山田さん',
      ),
      throwsStateError,
    );
    await expectLater(
      c.requestItemDelegation(
        projectId,
        second,
        since: '2026-11-10',
        to: 'Claude Code',
        note: 'READMEの手順を確かめる',
      ),
      throwsA(isA<StateError>()),
    );
    // 付いていない印は外せない。
    await expectLater(
      c.requestItemDelegation(projectId, first),
      throwsA(isA<StateError>()),
    );
    expect(a.requests, isEmpty);
    // 外す依頼と、相手を名前に変える依頼は送れる。
    await c.requestItemDelegation(projectId, second);
    expect(parseMarkdown(a.requests.values.single).meta['delegation'], isNull);
  });

  testWidgets('項目の「…」から頼まれたこと・AIに任せるを依頼し、ホーム・人の画面・次の一手にまとまる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1600);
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
    expect(find.byKey(const Key('home-promised')), findsNothing);
    await tester.tap(find.byKey(const Key('project-$projectId')).first);
    await tester.pumpAndSettle();
    final items = c.repository!.projects[projectId]!.nowItems,
        first = items[0],
        second = items[1],
        short = first.key.substring(0, 12),
        short2 = second.key.substring(0, 12);

    // 頼まれたこと: 登録した人を選んで依頼する。
    await openMore(tester, short);
    expect(find.byKey(Key('promise-clear-$short')), findsNothing);
    await tester.tap(find.byKey(Key('promise-$short')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('promise-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const Key('promise-person-tanaka')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('promise-submit')));
    await tester.pumpAndSettle();
    var request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-promise');
    expect(request['item_key'], first.key);
    expect((request['promise'] as Map)['person'], 'tanaka');
    // 同期して反映待ちになると、行に示し、操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(Key('promise-pending-$short')), findsOneWidget);
    await openMore(tester, short);
    expect(find.byKey(Key('promise-$short')), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    // AIに任せる: 相手とひとことを書いて依頼する。
    await openMore(tester, short2);
    await tester.tap(find.byKey(Key('delegate-$short2')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('delegation-to')),
      'Claude Code',
    );
    await tester.enterText(
      find.byKey(const Key('delegation-note')),
      'READMEの手順を確かめる',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('delegation-submit')));
    await tester.pumpAndSettle();
    expect(access.requests, hasLength(2));
    request = [for (final r in access.requests.values) parseMarkdown(r).meta]
        .firstWhere((m) => m['operation'] == 'item-delegation');
    expect(request['item_key'], second.key);
    expect(request['delegation'], {
      'since': hubToday(),
      'to': 'Claude Code',
      'note': 'READMEの手順を確かめる',
    });

    // 反映後: ホームに「AIに任せた」「頼まれたこと」、人の画面の先頭に「この人に頼まれていること」。
    final marked = withDelegation(
      withPromise(files, 0, since: hubToday()),
      1,
      since: hubToday(),
    );
    access.current = fixture(marked);
    access.requests.clear();
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(Key('promise-label-$short')), findsOneWidget);
    expect(find.byKey(Key('delegation-label-$short2')), findsOneWidget);
    expect(find.textContaining('ひとこと: READMEの手順を確かめる'), findsWidgets);
    await openMore(tester, short);
    expect(find.byKey(Key('promise-clear-$short')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('nav-home')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home-delegated')), findsOneWidget);
    expect(find.byKey(const Key('home-promised')), findsOneWidget);
    expect(find.byKey(Key('home-promised-$short')), findsOneWidget);

    await tester.tap(find.byKey(const Key('nav-next')).last);
    await tester.pumpAndSettle();
    // AIに任せた項目は「待っているもの」に入る。
    expect(find.byKey(const Key('next-waiting')), findsOneWidget);
    expect(find.byKey(const Key('next-promised')), findsOneWidget);

    // 右の欄の相手を押すと、人の画面の先頭に「この人に頼まれていること」がまとまる。
    await openNextRow(tester, short);
    await tester.tap(
      find.descendant(
        of: find.byKey(Key('promise-label-$short')),
        matching: find.byType(InkWell),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('person-promised')), findsOneWidget);
    await tester.ensureVisible(find.byKey(Key('person-promised-clear-$short')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(Key('person-promised-clear-$short')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('外す').last);
    await tester.pumpAndSettle();
    request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-promise');
    expect(request['promise'], isNull);
  });

  testWidgets('週次レビューの「進行中のプロジェクト」に動きのないAIに任せた項目、「連絡待ち」に期日のない頼まれたことを出す', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    final marked = withDelegation(
      withPromise(withPerson(), 0, since: '2026-10-01'),
      1,
      since: '2026-10-01',
    );
    final items =
        (jsonDecode(marked['90_system/now-items/$projectId.json']!)
                as Map)['items']
            as List;
    Map<String, Object?> ref(Map i, Map<String, Object?> extra) => {
      'scope': projectId,
      'item_key': i['key'],
      'section': i['section'],
      'label': i['section'] == 'next' ? '' : '未解決: ',
      'text': i['text'],
      ...extra,
    };
    final list = jsonDecode(
      marked['90_system/weekly-review.json']!,
    ) as Map<String, dynamic>;
    list['delegated_stale'] = [
      ref(items[1] as Map, {
        'since': '2026-10-01',
        'moved': '2026-10-01',
        'to': 'Claude Code',
      }),
    ];
    list['delegated_stale_total'] = 2;
    list['delegated_stale_days'] = 14;
    list['promise_undated'] = [
      ref(items[0] as Map, {'since': '2026-10-01', 'person': 'tanaka'}),
    ];
    list['promise_undated_total'] = 1;
    list['promise_undated_days'] = 14;
    final files = {...marked, '90_system/weekly-review.json': jsonEncode(list)};
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.weeklyReview!.delegatedStale.single.date, '2026-10-01');
    expect(repo.weeklyReview!.delegatedStaleTotal, 2);
    expect(repo.weeklyReview!.promiseUndated.single.key, items[0]['key']);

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
    await tester.tap(find.byKey(const Key('nav-digest')).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('digest-weekly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('weekly-step-projects')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly-delegated-stale')), findsOneWidget);
    expect(find.textContaining('ほかに1件あります'), findsOneWidget);
    await tester.tap(find.byKey(const Key('weekly-step-waiting')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly-promise-undated')), findsOneWidget);
    expect(find.textContaining('田中さんに頼まれてから'), findsOneWidget);
  });

  test('頼まれたこと・AIに任せた項目は「いつかやる」へ移さない', () async {
    final files = withDelegation(withPromise(withPerson(), 0), 1);
    final a = MemoryUIAccess()..current = fixture(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final items = c.repository!.projects[projectId]!.nowItems;
    await expectLater(
      c.requestItemSomeday(projectId, items[0].key, 'move'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          startsWith('頼まれたことは「いつかやる」へ移せません'),
        ),
      ),
    );
    await expectLater(
      c.requestItemSomeday(projectId, items[1].key, 'move'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          startsWith('AIに任せた項目は「いつかやる」へ移せません'),
        ),
      ),
    );
    expect(a.requests, isEmpty);
  });

  testWidgets('頼まれたことをAIに任せた項目は、「次の一手」では「頼まれたこと」にだけ出し、任せたことを添える', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1600);
    tester.view.devicePixelRatio = 1;
    final files = withDelegation(withPromise(withPerson(), 0), 0);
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
    await tester.tap(find.byKey(const Key('nav-next')).last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('next-promised')), findsOneWidget);
    expect(find.byKey(const Key('next-waiting')), findsNothing);
    final tag = c.repository!.projects[projectId]!.nowItems.first.key.substring(
      0,
      12,
    );
    expect(find.byKey(Key('next-row-$tag')), findsOneWidget);
    expect(find.textContaining('から頼まれた'), findsOneWidget);
    // 右の欄には、頼まれた相手と任せた相手の両方が出る。
    await openNextRow(tester, tag);
    expect(find.byKey(Key('promise-label-$tag')), findsOneWidget);
    expect(find.byKey(Key('delegation-label-$tag')), findsOneWidget);
  });

  test('NowItemRefの印は、片付いた・「いつかやる」の項目では効かない', () {
    final files = withSomedayPromise();
    final repo = HubRepository(fixture(files));
    final item = repo.projects[projectId]!.nowItems.first;
    expect(item.promiseSince, isNotNull);
    expect(item.promised, isFalse);
    expect(repo.promisedItems(), isEmpty);
  });
}

/// 頼まれたことの印が付いたまま「いつかやる」へ移した項目。
Map<String, String> withSomedayPromise() {
  final files = withPromise(withPerson(), 0),
      path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[0] as Map<String, dynamic>;
  item['someday'] = {
    'id': 'SMD-${'0' * 26}',
    'since': '2026-11-20',
    'reviewed': '2026-11-20',
  };
  return {...files, path: jsonEncode(items)};
}
