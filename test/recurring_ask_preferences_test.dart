import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/preferences.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/templates.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/record_view.dart';
import 'capture_test.dart' show TempAccess, location;
import 'draft_test.dart' show FailingWriteAccess, LosingAccess;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'next_actions_test.dart' show multiProjectFiles;
import 'fixtures.dart';
import 'nav_helpers.dart';

/// 本体が書く形で、項目一覧の項目に繰り返しの付いた期日を付ける。
Map<String, String> withRepeat(
  Map<String, String> files,
  int index, {
  String due = '2026-11-23',
  Object? repeat = const {'unit': 'week', 'every': 1},
}) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['schedule'] = {
    'id': 'SCH-01M7AAAAAAAAAAAAAAAAAAAA${index.toString().padLeft(2, '0')}',
    'due': due,
    'review_after': null,
    'repeat': repeat,
  };
  return {...files, path: jsonEncode(items)};
}

/// 本体の対応表（`intake-features.json`）を書き換える。nullなら対応表のない古い本体。
/// [features]は、新しい依頼のうち受け付けるもの（item-repeat・item-occurrence・ask・client-preferences）。
Map<String, String> withFeatures(
  Map<String, String> files,
  List<String>? features,
) {
  final next = {...files}..remove(intakeFeaturesPath);
  if (features != null) {
    next[intakeFeaturesPath] = jsonEncode({
      'schema_version': 1,
      'operations': [
        'capture',
        'item-schedule',
        for (final f in features)
          if (f != 'item-repeat') f,
      ],
      'capture_fields': ['happened_on'],
      'item_schedule_fields': [if (features.contains('item-repeat')) 'repeat'],
      'ask': {'enabled': features.contains('ask'), 'max_question_chars': 500},
    });
  }
  return next;
}

String preferencesFile(Map<String, Map<String, Object?>> groups) =>
    jsonEncode({'schema_version': 1, 'groups': groups});

/// 項目の「…」を開く。「次の一手」の画面では、行を押して、右の欄（下から出る面）の「ほか」を開く。
Future<void> openMore(WidgetTester tester, String tag) async {
  // 右の欄の「ほか」は、もう一度押すと閉じる。この行の分が開いていれば、そのまま使う。
  if (find.byKey(const Key('pane-more-choices')).evaluate().isNotEmpty &&
      find.byKey(Key('item-detail-$tag')).evaluate().isNotEmpty) {
    return;
  }
  final more = find.byKey(Key('item-more-$tag'));
  if (more.evaluate().isEmpty) await openNextRow(tester, tag);
  await tester.ensureVisible(more);
  await tester.pumpAndSettle();
  await tester.tap(more);
  await tester.pumpAndSettle();
}

/// 項目の期日と見直す日の画面を開く。「次の一手」の画面では、「ほか」ではなく「期日」の中にある。
Future<void> openSchedule(WidgetTester tester, String tag) async {
  final schedule = find.byKey(Key('schedule-$tag'));
  if (find.byKey(Key('item-more-$tag')).evaluate().isEmpty) {
    await openNextRow(tester, tag);
  }
  final due = find.byKey(const Key('pane-due'));
  if (due.evaluate().isEmpty) {
    await openMore(tester, tag);
  } else if (schedule.evaluate().isEmpty) {
    await tester.ensureVisible(due);
    await tester.pumpAndSettle();
    await tester.tap(due);
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(schedule);
  await tester.pumpAndSettle();
  await tester.tap(schedule);
  await tester.pumpAndSettle();
}

void main() {
  test('項目一覧の繰り返しと本体の対応表を読み、不正な繰り返しの一覧は使わない', () {
    final repo = HubRepository(fixture(withRepeat(fixtureFiles(), 0)));
    final item = repo.projects[projectId]!.nowItems.first;
    expect(
      (item.due, item.repeat?.label, item.repeating),
      ('2026-11-23', '毎週', true),
    );
    expect(const RepeatRule('month', 3).label, '3か月ごと');
    expect(const RepeatRule('day', 1).label, '毎日');
    // 生成したfixtureの本体は、新しい依頼をすべて受け付ける。
    expect(repo.intakeFeatures.repeat, isTrue);
    expect(repo.intakeFeatures.occurrence, isTrue);
    expect(repo.intakeFeatures.ask, isTrue);
    expect(repo.intakeFeatures.preferences, isTrue);
    // 対応表のない古い本体では、どれも使わない。
    final old = HubRepository(fixture(withFeatures(fixtureFiles(), null)));
    expect(old.intakeFeatures.repeat || old.intakeFeatures.ask, isFalse);
    expect(old.warnings, isEmpty);
    for (final bad in [
      {'unit': 'year', 'every': 1},
      {'unit': 'week', 'every': 13},
      {'unit': 'week', 'every': 1, 'extra': true},
    ]) {
      final broken = HubRepository(
        fixture(withRepeat(fixtureFiles(), 0, repeat: bad)),
      );
      expect(broken.projects[projectId]!.nowItems, isEmpty, reason: '$bad');
      expect(broken.warnings, isNotEmpty);
    }
  });

  test('Dartの繰り返しと今回の完了の依頼を本体が受理し、次の回の期日が届く', () async {
    final access = TempAccess();
    await access.init();
    try {
      final files = fixtureFiles(),
          item = HubRepository(
            fixture(files),
          ).projects[projectId]!.nowItems.first;
      final service = CaptureService(access, location);
      // 繰り返しは期日がなければ付けられない。
      await expectLater(
        service.saveItemSchedule(
          '81111111-2222-4333-8444-555555555555',
          projectId,
          item,
          null,
          '2026-11-20',
          withRepeat: true,
          repeat: const RepeatRule('week', 1),
        ),
        throwsFormatException,
      );
      final saved = await service.saveItemSchedule(
        '81111111-2222-4333-8444-555555555555',
        projectId,
        item,
        '2026-11-16',
        null,
        withRepeat: true,
        repeat: const RepeatRule('week', 1),
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      expect(parseMarkdown(raw).meta['repeat'], {'unit': 'week', 'every': 1});
      expect(
        HubRepository(
          fixture({...files, 'Input/${saved.requestId}.md': raw}),
        ).intake.firstWhere((i) => i.id == saved.requestId).title,
        startsWith('日付の依頼（期日 2026-11-16・毎週）'),
      );
      final scheduled = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            'assets/sample.json',
            'repeat-one',
          ),
        ),
      );
      expect(scheduled.warnings, isEmpty);
      final now = scheduled.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(
        (now.due, now.repeat),
        ('2026-11-16', const RepeatRule('week', 1)),
      );
      expect(
        scheduled.projects[projectId]!.sections['next']!.single.text,
        contains('期日 2026-11-16（毎週）'),
      );

      final done = await service.saveItemOccurrence(
        '91111111-2222-4333-8444-555555555555',
        projectId,
        now,
        'done',
      );
      final doneRaw = (await access.readRequest(location, done.requestId))!;
      expect(
        parseMarkdown(doneRaw).meta,
        allOf(
          containsPair('operation', 'item-occurrence'),
          containsPair('action', 'done'),
          containsPair('due', '2026-11-16'),
        ),
      );
      final previous = Map<String, String>.from(
        jsonDecode(
              await File(
                '${access.directory.path}/repeat-one.json',
              ).readAsString(),
            )
            as Map,
      );
      final waiting = HubRepository(
        fixture({...previous, 'Input/${done.requestId}.md': doneRaw}),
      );
      expect(waiting.scheduleRequestIdFor(item.key), done.requestId);
      expect(
        waiting.intake.firstWhere((i) => i.id == done.requestId).title,
        startsWith('繰り返しの「今回を完了」（期日 2026-11-16）'),
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            done.requestId,
            '${access.directory.path}/repeat-one.json',
            'repeat-two',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final next = synced.projects[projectId]!.nowItems.firstWhere(
        (i) => i.key == item.key,
      );
      expect(next.resolved, isFalse);
      expect(next.due!.compareTo('2026-11-16'), greaterThan(0));
      expect(next.repeat, const RepeatRule('week', 1));
      expect(synced.scheduleRequestIdFor(item.key), isNull);
      expect(
        synced.intake.firstWhere((i) => i.id == done.requestId).detail,
        '繰り返しの回をMac miniが反映しました。次の期日は ${next.due} です。',
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('Dartの問いを本体が受理して答え、答えと根拠を問いに結び付けて読む', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      await expectLater(
        service.saveAsk('a1111111-2222-4333-8444-555555555555', '  ', null),
        throwsFormatException,
      );
      await expectLater(
        service.saveAsk(
          'a1111111-2222-4333-8444-555555555555',
          'あ' * (askQuestionChars + 1),
          null,
        ),
        throwsFormatException,
      );
      final saved = await service.saveAsk(
        'a1111111-2222-4333-8444-555555555555',
        'Discordの通知はどう決めた？',
        projectId,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final files = fixtureFiles();
      final waiting = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(waiting.asks.single.question, 'Discordの通知はどう決めた？');
      expect(waiting.asks.single.request?.state, 'waiting');
      expect(waiting.asks.single.answer, isNull);
      expect(waiting.intake.single.title, 'AIに聞く: Discordの通知はどう決めた？');
      final synced = HubRepository(
        fixture(
          await protocol(access, saved.requestId, 'assets/sample.json', 'ask'),
        ),
      );
      expect(synced.warnings, isEmpty);
      final thread = synced.asks.single;
      expect(thread.request?.state, 'accepted');
      expect(thread.answer, isNotNull);
      expect(thread.answer!.pending, isFalse);
      expect(thread.answer!.project, projectId);
      // 答えの根拠は、届いている記録へたどれる。
      for (final s in thread.answer!.sentences) {
        for (final e in s.evidence) {
          expect(synced.inputRecord(e.inputId), isNotNull);
        }
      }
      expect(thread.request!.detail, askStatusLabels[thread.answer!.status]);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('答えの記録の形式が合わなければ使わず、問題として示す', () {
    const path = '90_system/answers/ASK-01M7AAAAAAAAAAAAAAAAAAAA00.json';
    Map<String, Object?> record([Map<String, Object?> extra = const {}]) => {
      'schema_version': 1,
      'id': 'ASK-01M7AAAAAAAAAAAAAAAAAAAA00',
      'status': 'answered',
      'question': 'バックアップは？',
      'project': null,
      'source': 'cli',
      'asked_at': '2026-11-20T00:00:00.000Z',
      'attempts': 1,
      'last_attempt_at': '2026-11-20T00:00:01.000Z',
      'answered_at': '2026-11-20T00:00:02.000Z',
      'sentences': [
        {
          'text': '週1回まとめて取ります。',
          'evidence': [
            {'input_id': inputId, 'quote': '週1回'},
          ],
        },
      ],
      'candidates': [
        {
          'input_id': inputId,
          'root_id': inputId,
          'occurred_at': '2026-09-14T00:00:00Z',
          'kind': 'work-summary',
        },
      ],
      'dropped': 0,
      'model': 'mock',
      'error': null,
      ...extra,
    };
    final ok = HubRepository(
      fixture({...fixtureFiles(), path: jsonEncode(record())}),
    );
    expect(ok.warnings, isEmpty);
    // CLIから聞いた問いの答えも並べる。
    expect(
      ok.asks.single.answer?.sentences.single.evidence.single.inputId,
      inputId,
    );
    expect(ok.asks.single.request, isNull);
    for (final bad in [
      {'status': 'done'},
      {
        'sentences': [
          {'text': '根拠なし', 'evidence': []},
        ],
      },
      {'id': 'ASK-01M7AAAAAAAAAAAAAAAAAAAA01'},
    ]) {
      final broken = HubRepository(
        fixture({...fixtureFiles(), path: jsonEncode(record(bad))}),
      );
      expect(broken.asks, isEmpty, reason: '$bad');
      expect(broken.problemPaths, contains(path));
    }
  });

  test('Dartの好みの依頼を本体が受理し、まとまりごとに記録したものを読む', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      final at = DateTime.utc(2026, 11, 21, 1);
      final payload = encodePreferencesPayload('app-mac', {
        'pins': (
          at: at,
          value: {
            'ids': [projectId],
          },
        ),
        'templates': (
          at: at,
          value: {
            'items': [
              {
                'id': 'default-meeting',
                'name': '会議',
                'body': '## 決まったこと\n',
                'project': projectId,
              },
            ],
          },
        ),
        'basket': (at: at, value: {'max_chars': 12000}),
      });
      expect(preferenceGroupsOf(payload), ['pins', 'templates', 'basket']);
      expect(preferenceGroupsOf(payload.replaceFirst('12000', '5000')), isNull);
      await expectLater(
        service.savePreferences('b1111111-2222-4333-8444-555555555555', '{}'),
        throwsFormatException,
      );
      final saved = await service.savePreferences(
        'b1111111-2222-4333-8444-555555555555',
        payload,
      );
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            'assets/sample.json',
            'preferences',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.sharedPreferences.keys, ['pins', 'templates', 'basket']);
      expect(pinsValue(synced.sharedPreferences['pins']!.value), [projectId]);
      expect(
        templatesValue(
          synced.sharedPreferences['templates']!.value,
        )!.single.project,
        projectId,
      );
      expect(basketValue(synced.sharedPreferences['basket']!.value), 12000);
      expect(synced.sharedPreferences['pins']!.updatedAt, at);
      expect(
        synced.intake.single.detail,
        'Mac miniが記録しました（ピン留めと並び順・メモのひな形・文脈かごの上限）。',
      );
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('好みをそろえると、Vaultの新しい好みを取り込み、この端末の変更を送る', () async {
    final access = MemoryUIAccess();
    await access.init();
    final files = multiProjectFiles();
    final older = DateTime.utc(2026, 11, 20, 1).toIso8601String();
    final shared = preferencesFile({
      'pins': {
        'updated_at': older,
        'device': 'app-android',
        'request_id': 'REQ-${'a' * 32}',
        'value': {
          'ids': ['side-app'],
        },
      },
    });
    access.current = fixture({...files, clientPreferencesPath: shared});
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    expect(c.preferenceSyncSupported, isTrue);
    expect(c.preferenceSyncEnabled, isFalse);
    await c.setPinned('context-hub', true);
    await c.saveTemplates([
      const MemoTemplate(id: 'week', name: '週のまとめ', body: '今週は'),
    ]);
    await c.setBasketLimit(12000);
    // そろえる前の変更は送らない。
    expect(access.requests, isEmpty);

    await c.enablePreferenceSync(useVault: true);
    expect(c.preferenceSyncEnabled, isTrue);
    expect(c.pinnedProjectIds, ['side-app']);
    // Vaultにないまとまり（ひな形・かごの上限）は、この端末で決めたものを、まとまりごとに送る。
    final first = access.requests.values.map(parseMarkdown).toList();
    expect(first.map((d) => d.meta['operation']).toSet(), {
      'client-preferences',
    });
    expect(first.map((d) => preferenceGroupsOf(d.body)).toSet(), {
      ['templates'],
      ['basket'],
    });

    await c.setBasketLimit(30000);
    await c.sendPreferences();
    final second = access.requests.values
        .map(parseMarkdown)
        .where((d) => d.body.contains('30000'))
        .single;
    expect(preferenceGroupsOf(second.body), ['basket']);

    // ほかの端末の新しいピン留めは、再読込のときに取り込む。古いものは取り込まない。
    final newer = DateTime.now().toUtc().add(const Duration(minutes: 1));
    access.current = fixture({
      ...files,
      clientPreferencesPath: preferencesFile({
        'pins': {
          'updated_at': newer.toIso8601String(),
          'device': 'app-android',
          'request_id': 'REQ-${'b' * 32}',
          'value': {
            'ids': ['old-plan', 'context-hub'],
          },
        },
        'basket': {
          'updated_at': older,
          'device': 'app-android',
          'request_id': 'REQ-${'c' * 32}',
          'value': {'max_chars': 6000},
        },
      }),
    });
    await c.reload();
    expect(c.pinnedProjectIds, ['old-plan', 'context-hub']);
    expect(c.basket.maxChars, 30000);

    // 自動の読込でも、ほかの端末の新しいピン留めを取り込む。
    access.current = fixture({
      ...files,
      clientPreferencesPath: preferencesFile({
        'pins': {
          'updated_at': newer.add(const Duration(minutes: 1)).toIso8601String(),
          'device': 'app-android',
          'request_id': 'REQ-${'d' * 32}',
          'value': {
            'ids': ['side-app', 'old-plan'],
          },
        },
      }),
    });
    expect(await c.refreshQuietly(), isTrue);
    expect(c.pinnedProjectIds, ['side-app', 'old-plan']);

    // ひな形に秘密情報らしい文字列があれば、ひな形は送らずに知らせる。
    await c.saveTemplates([
      const MemoTemplate(
        id: 'keys',
        name: '鍵',
        body: 'token: ghp_abcdefghijklmnopqrstuvwxyz0123456789',
      ),
    ]);
    final before = access.requests.length;
    await c.sendPreferences();
    expect(access.requests.length, before);
    expect(c.preferenceNotice, contains('秘密情報らしい文字列'));

    await c.disablePreferenceSync();
    expect(c.preferenceSyncEnabled, isFalse);
    final settings = jsonDecode(access.states['settings.json']!) as Map;
    expect((settings['preferenceSync'] as Map)['device'], startsWith('app-'));
  });

  test('好みの依頼は、保存結果が不明になっても重ねて作らず、同じ操作の保存を確かめてから続きを送る', () async {
    final access = LosingAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    await c.saveTemplates([
      const MemoTemplate(id: 'week', name: '週のまとめ', body: '今週は'),
    ]);
    await c.enablePreferenceSync(useVault: false);
    final sent = access.requests.length;
    expect(sent, 1);

    // 書き込みの応答が届かず、読み返しもできない（保存結果が不明）。
    access.lose = true;
    await c.setBasketLimit(30000);
    await c.sendPreferences();
    expect(access.requests.length, sent + 1);
    final waiting = c.pending.single;
    expect(waiting.missing, isFalse);
    // 送る前に、操作IDを端末の設定へ残してある（アプリが終了しても、同じ操作の確認へ戻れる）。
    Map syncState() =>
        ((jsonDecode(access.states['settings.json']!)
                        as Map)['preferenceSync']
                    as Map)['vaults']
                as Map;
    expect(
      ((syncState().values.single as Map)['ops'] as Map)['basket'],
      containsPair('id', waiting.operationId),
    );
    expect(c.preferenceRequest(waiting), isTrue);
    // 確かめられていないことを、好みの画面で伝える。
    expect(
      c.preferenceNotice,
      HubControllerPreferences.preferencesUnsureNotice,
    );
    // 保存確認待ちの間は、同じまとまりもほかのまとまりも送らない（依頼と操作の記録を増やさない）。
    await c.setPinned('context-hub', true);
    await c.sendPreferences();
    await c.sendPreferences();
    expect(
      c.preferenceNotice,
      HubControllerPreferences.preferencesUnsureNotice,
    );
    expect(access.requests.length, sent + 1);
    final journals = access.states.keys.where((n) => n.length == 41).length;
    expect(journals, sent + 1);

    // 同じ操作の保存を確かめた後は、同じ内容を作り直さず、残りのまとまりだけを送る。
    access.lose = false;
    expect((await c.confirm(waiting.operationId)).saved, isTrue);
    await c.sendPreferences();
    final bodies = access.requests.values.map((r) => parseMarkdown(r).body);
    expect(bodies.where((b) => b.contains('30000')).length, 1);
    expect(access.requests.length, sent + 2);
    expect(
      preferenceGroupsOf(parseMarkdown(access.requests.values.last).body),
      ['pins'],
    );
    expect(c.pending, isEmpty);
    expect(c.preferenceNotice, isNull);
    // 送り終えた操作IDは残さない。送ったかごの上限は「送った」と記録する。
    final vault = syncState().values.single as Map;
    expect(vault.containsKey('ops'), isFalse);
    expect(vault['dirty'], isEmpty);
    expect((vault['sent'] as Map)['basket'], waiting.requestId);
    // 送るものがないときは、操作の記録も読まない（再読込のたびに呼ばれるため）。
    final reads = access.journalLists;
    await c.sendPreferences();
    expect(access.journalLists, reads);
  });

  test('本人の操作の間に自動で送った好みの依頼は、その操作で保存した依頼に数えない', () async {
    final access = LosingAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    await c.enablePreferenceSync(useVault: false);
    final sent = access.requests.length, saved = <CaptureResult>[];
    await c.collectSaved(saved, () async {
      await c.setBasketLimit(30000);
      await c.sendPreferences();
      await c.save(
        const CaptureDraft(
          operationId: '0b9d4c3a-1111-4222-8333-444455556668',
          text: '帰りに牛乳を買う',
        ),
      );
    });
    expect(access.requests, hasLength(sent + 2));
    expect(saved.map((r) => r.operationId), [
      '0b9d4c3a-1111-4222-8333-444455556668',
    ]);
    // 終わった後に保存したものは入れない。
    await c.save(
      const CaptureDraft(
        operationId: '0b9d4c3a-1111-4222-8333-444455556669',
        text: '卵も買う',
      ),
    );
    expect(saved, hasLength(1));
  });

  test('Vaultに書けなかった好みの依頼は、本人の操作を止めずに片付け、新しい操作として送り直す', () async {
    final access = FailingWriteAccess();
    await access.init();
    final files = multiProjectFiles();
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    await c.enablePreferenceSync(useVault: false);
    final sent = access.requests.length;

    Set<String> journals() => access.states.keys
        .where((n) => n.length == 41 && !n.startsWith('0b9d4c3a'))
        .toSet();
    final before = journals();
    access.fail = true;
    await c.setBasketLimit(30000);
    await c.sendPreferences();
    expect(c.pending, isEmpty);
    expect(access.requests.length, sent);
    // 続きを送れていないことは、好みの画面で伝える。
    expect(
      c.preferenceNotice,
      HubControllerPreferences.preferencesUnsavedNotice,
    );
    final failed = journals().difference(before).single;
    expect(jsonDecode(access.states[failed]!)['state'], 'discarded');

    // 本人の操作は、そのまま保存できる。
    access.fail = false;
    final memo = await c.save(
      const CaptureDraft(
        operationId: '0b9d4c3a-1111-4222-8333-444455556670',
        text: '帰りに牛乳を買う',
      ),
    );
    expect(memo.saved, isTrue);
    await c.sendPreferences();
    expect(c.preferenceNotice, isNull);
    final requests = access.requests.keys.toSet()..remove(memo.requestId);
    expect(requests, hasLength(sent + 1));
    expect(
      requests,
      isNot(contains('REQ-${failed.substring(0, 36).replaceAll('-', '')}')),
    );
    expect(
      [
        for (final id in requests)
          if (access.requests[id]!.contains('30000')) id,
      ],
      hasLength(1),
    );
  });

  testWidgets('定例の項目で今回を完了でき、日付の画面で繰り返しを選べる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withRepeat(fixtureFiles(), 0, due: '2026-11-16');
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
    // 定例は「今回を完了」を出し、やめる操作は「…」にまとめる。
    expect(find.byKey(Key('round-done-$short')), findsOneWidget);
    await openMore(tester, short);
    expect(find.text('繰り返しをやめる'), findsOneWidget);
    // 日付の画面では、今の繰り返しが選ばれ、期日を外すと繰り返しは選べない。
    await openSchedule(tester, short);
    ChoiceChip chip(String key) =>
        tester.widget<ChoiceChip>(find.byKey(Key('schedule-repeat-$key')));
    expect(chip('week-1').selected, isTrue);
    await tester.tap(find.byKey(const Key('schedule-repeat-month-1')));
    await tester.pumpAndSettle();
    expect(chip('month-1').selected, isTrue);
    await tester.tap(find.byKey(const Key('schedule-due-clear')));
    await tester.pumpAndSettle();
    expect(chip('none').selected, isTrue);
    expect(chip('week-1').onSelected, isNull);
    await tester.tap(find.text('やめる'));
    await tester.pumpAndSettle();
    expect(access.requests, isEmpty);
    await tester.ensureVisible(find.byKey(Key('round-done-$short')));
    await tester.tap(find.byKey(Key('round-done-$short')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single).meta;
    expect(request['operation'], 'item-occurrence');
    expect(request['due'], '2026-11-16');

    // 依頼が同期されて反映待ちの間は、日付と今回の操作を重ねて出さない。
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(Key('round-done-$short')), findsNothing);
    await openNextRow(tester, short);
    expect(find.text('今回の完了・見送りは、まだ反映されていません。'), findsOneWidget);
    expect(find.byKey(Key('schedule-$short')), findsNothing);
  });

  testWidgets('「AIに聞く」で問いを送り、届いた答えの根拠から元の記録を開ける', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final record = {
      'schema_version': 1,
      'id': 'ASK-01M7AAAAAAAAAAAAAAAAAAAA00',
      'status': 'answered',
      'question': '前の問い',
      'project': null,
      'source': 'cli',
      'asked_at': '2026-11-20T00:00:00.000Z',
      'attempts': 1,
      'last_attempt_at': '2026-11-20T00:00:01.000Z',
      'answered_at': '2026-11-20T00:00:02.000Z',
      'sentences': [
        {
          'text': '週1回まとめて取ります。',
          'evidence': [
            {'input_id': inputId, 'quote': '引用した一節'},
          ],
        },
      ],
      'candidates': [],
      'dropped': 0,
      'model': 'mock',
      'error': null,
    };
    final files = {
      ...fixtureFiles(),
      '90_system/answers/ASK-01M7AAAAAAAAAAAAAAAAAAAA00.json': jsonEncode(
        record,
      ),
    };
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
    await openPage(tester, 'ask');
    await openAsked(tester, '前の問い');
    expect(find.text('週1回まとめて取ります。'), findsOneWidget);
    final evidence = find.byKey(const Key('ask-evidence-$inputId'));
    expect(
      find.descendant(of: evidence, matching: find.textContaining('「引用した一節」')),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const Key('ask-question')), '通知はどう決めた？');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ask-send')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single);
    expect(request.meta['operation'], 'ask');
    expect(request.body, '通知はどう決めた？');
    expect(request.meta.containsKey('project'), isFalse);
    await tapShown(tester, evidence);
    expect(
      tester.widget<RecordView>(recordPage).record.sourceId,
      inputId,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();

    // 本体が対応していなければ、聞く欄を出さない。これまでの答えは読める。
    access.current = fixture(withFeatures(files, const []));
    await c.reload();
    await tester.pumpAndSettle();
    expect(c.repository!.intakeFeatures.ask, isFalse);
    await openPage(tester, 'ask');
    expect(find.byKey(const Key('ask-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('ask-question')), findsNothing);
    await openAsked(tester, '前の問い');
    expect(evidence, findsOneWidget);
  });

  test('好みの新しさは本体の記録の日時で決め、時計のずれた端末でも本人の変更とほかの端末の変更を失わない', () async {
    final access = MemoryUIAccess();
    await access.init();
    final files = multiProjectFiles();
    String entry(DateTime at, String request, List<String> ids) => jsonEncode({
      'updated_at': at.toUtc().toIso8601String(),
      'device': 'app-other',
      'request_id': request,
      'value': {'ids': ids},
    });
    Map<String, String> vaultWith(Map<String, Object?> groups) => {
      ...files,
      clientPreferencesPath: jsonEncode({
        'schema_version': 1,
        'groups': groups,
      }),
    };
    // ほかの端末の版は、この端末の時計より先の日時で記録されている（この端末の時計が遅れている）。
    final ahead = DateTime.now().toUtc().add(const Duration(minutes: 5));
    access.current = fixture(
      vaultWith({
        'pins': jsonDecode(entry(ahead, 'REQ-${'a' * 32}', ['side-app'])),
      }),
    );
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    await c.enablePreferenceSync(useVault: true);
    expect(c.pinnedProjectIds, ['side-app']);
    await c.setPinned('context-hub', true);
    await c.sendPreferences();
    final sent = access.requests.entries
        .map((e) => (id: e.key, doc: parseMarkdown(e.value)))
        .where((r) => preferenceGroupsOf(r.doc.body)?.contains('pins') ?? false)
        .single;
    final body = jsonDecode(sent.doc.body) as Map;
    final stamped = DateTime.parse(
      (body['groups'] as Map)['pins']['updated_at'] as String,
    );
    // 本人の変更は、知っている版より後の日時で送る（本体に古い変更として捨てられない）。
    expect(stamped.isAfter(ahead), isTrue);

    // 本体が丸めた日時で記録した自分の版は取り込み直さず、その後のほかの端末の変更は取り込む。
    final clamped = DateTime.now().toUtc().subtract(const Duration(hours: 1));
    final own = jsonDecode(entry(clamped, sent.id, ['side-app', 'context-hub']))
      ..['device'] =
          (jsonDecode(access.states['settings.json']!)
              as Map)['preferenceSync']['device'];
    access.current = fixture(vaultWith({'pins': own}));
    await c.reload();
    expect(c.pinnedProjectIds, ['side-app', 'context-hub']);
    final later = clamped.add(const Duration(minutes: 10));
    access.current = fixture(
      vaultWith({
        'pins': jsonDecode(entry(later, 'REQ-${'b' * 32}', ['old-plan'])),
      }),
    );
    await c.reload();
    expect(c.pinnedProjectIds, ['old-plan']);

    // ひな形が受付ファイルの上限を超えるときは、ひな形だけを送らずに知らせ、ほかのまとまりは送る。
    await c.saveTemplates([
      for (var i = 0; i < 12; i++)
        MemoTemplate(id: 't$i', name: 'ひな形$i', body: 'あ' * 1000),
    ]);
    await c.setBasketLimit(12000);
    final before = access.requests.length;
    await c.sendPreferences();
    final added = access.requests.values
        .skip(before)
        .map((r) => preferenceGroupsOf(parseMarkdown(r).body))
        .toList();
    expect(added, [
      ['basket'],
    ]);
    expect(c.preferenceNotice, contains('大きすぎる'));
  });

  test('保存期間を過ぎて片付けられた答えを、答え待ちとして示さない', () {
    const id = 'REQ-0123456789abcdef0123456789abcdef';
    const raw =
        '---\n{"schema_version":1,"request_id":"$id","source":"context-hub-client/x","occurred_at":"2026-09-01T00:00:00.000Z","operation":"ask"}\n---\n前の問い';
    Map<String, String> files(String receivedAt) => {
      ...fixtureFiles(),
      'Input/$id.md': raw,
      '90_system/intake/$id.json': jsonEncode({
        'schema_version': 1,
        'request_id': id,
        'request_hash': digest(raw),
        'path': 'Input/$id.md',
        'operation': 'ask',
        'status': 'accepted',
        'received_at': receivedAt,
        'result': {'askId': 'ASK-01M7AAAAAAAAAAAAAAAAAAAA00', 'deduped': false},
      }),
    };
    // fixtureの読込は2026-10-30。
    final old = HubRepository(fixture(files('2026-09-01T00:00:00.000Z')));
    expect(old.warnings, isEmpty);
    expect(old.asks.single.request?.detail, contains('保存期間（30日）を過ぎた'));
    final fresh = HubRepository(fixture(files('2026-10-29T00:00:00.000Z')));
    expect(fresh.asks.single.request?.detail, contains('次のAI読み取り'));
    // 本体の設定で無効にした間は、次の整理で答えるとは示さない（本体は有効に戻すと答える）。
    // 本体は受け付けたときに答え待ちの記録を書くので、記録が届いた後と、同期される前の両方を確かめる。
    final off = withFeatures(files('2026-10-29T00:00:00.000Z'), ['ask']);
    off[intakeFeaturesPath] = jsonEncode({
      ...jsonDecode(off[intakeFeaturesPath]!) as Map,
      'ask': {'enabled': false, 'max_question_chars': 500},
    });
    expect(
      HubRepository(fixture(off)).asks.single.request?.detail,
      askDisabledWaiting,
    );
    const askId = 'ASK-01M7AAAAAAAAAAAAAAAAAAAA00';
    final pending = {
      'schema_version': 1,
      'id': askId,
      'status': 'pending',
      'question': '前の問い',
      'project': null,
      'source': 'context-hub-client/x',
      'source_event_id': id,
      'asked_at': '2026-10-29T00:00:00.000Z',
      'attempts': 0,
      'last_attempt_at': null,
      'answered_at': null,
      'sentences': <Object>[],
      'candidates': <Object>[],
      'dropped': 0,
      'model': null,
      'error': null,
    };
    off['90_system/answers/$askId.json'] = jsonEncode(pending);
    final withRecord = HubRepository(fixture(off));
    expect(withRecord.warnings, isEmpty);
    expect(withRecord.asks.single.answer?.status, 'pending');
    expect(withRecord.asks.single.request?.detail, askDisabledWaiting);
    expect(
      askAnswerStatus(withRecord.asks.single.answer!, askOff: true),
      askDisabledWaiting,
    );
    // 有効なら、答え待ちの記録はそのまま「答え待ち」と示す。
    final on = {...off}
      ..[intakeFeaturesPath] = withFeatures(fixtureFiles(), [
        'ask',
      ])[intakeFeaturesPath]!;
    expect(HubRepository(fixture(on)).asks.single.request?.detail, '答え待ち');
  });

  test('答えを作れなかった理由のうち、本人が対処できるものを添える', () {
    AskAnswer answer(String status, String? error) => AskAnswer(
      id: 'ASK-01M7AAAAAAAAAAAAAAAAAAAA00',
      status: status,
      question: '問い',
      project: 'hub',
      requestId: null,
      askedAt: DateTime(2026, 11, 1),
      answeredAt: DateTime(2026, 11, 1),
      sentences: const [],
      candidates: const [],
      dropped: 0,
      error: error,
    );
    expect(
      askAnswerStatus(answer('failed', 'project-missing')),
      '答えを作れませんでした（選んだプロジェクトが見つからなくなりました。選び直して聞き直してください）',
    );
    expect(askAnswerStatus(answer('failed', 'llm-error')), '答えを作れませんでした');
    expect(askAnswerStatus(answer('answered', null)), '答えあり');
  });
}
