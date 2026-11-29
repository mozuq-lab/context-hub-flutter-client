import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';

import 'blocks_day_close_withdraw_test.dart' show withAfter, nextKey, openKey;
import 'fixtures.dart';
import 'progress_test.dart' show withProgress;
import 'recurring_ask_preferences_test.dart' show withRepeat;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// 本体が書く形の、項目の印・報告の記録。[fields]に印の値を入れる。
MapEntry<String, String> itemRecord(
  String dir,
  String id,
  String key,
  String at,
  Map<String, Object?> fields, {
  String section = 'next',
  String? event,
}) => MapEntry(
  '90_system/$dir/$id.json',
  jsonEncode({
    'schema_version': 1,
    'id': id,
    'project_id': projectId,
    'item_key': key,
    'section': section,
    'text': 'サンプルの検索を確認する。',
    'input_id': 'IN-01M2DSFVRRA5MFS95MKFPP2CCM',
    ...fields,
    'source': 'test',
    'source_event_id': ?event,
    'created_at': at,
  }),
);

/// 次の一手（項目一覧の先頭）に、期日・手順・取りかかり中を付けて変えてきた記録。
Map<String, String> withHistory(Map<String, String> files) => {
  ...files,
  ...Map.fromEntries([
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000001',
      nextKey,
      '2026-11-20T01:00:00Z',
      {'due': '2026-12-05', 'review_after': null},
    ),
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000002',
      nextKey,
      '2026-11-21T01:00:00Z',
      {
        'due': '2026-12-08',
        'review_after': '2026-12-01',
        'repeat': {'unit': 'week', 'every': 1},
      },
    ),
    itemRecord(
      'item-steps',
      'STP-01KAXQZ0000000000000000001',
      nextKey,
      '2026-11-22T01:00:00Z',
      {
        'steps': {
          'items': ['仕様を固める', '見積もりを頼む', '比べる'],
          'done': 0,
        },
      },
    ),
    itemRecord(
      'item-steps',
      'STP-01KAXQZ0000000000000000002',
      nextKey,
      '2026-11-23T01:00:00Z',
      {
        'steps': {
          'items': ['仕様を固める', '見積もりを頼む', '比べる'],
          'done': 1,
        },
      },
    ),
    itemRecord(
      'item-progress',
      'PROG-01KAXQZ0000000000000000001',
      nextKey,
      '2026-11-24T01:00:00Z',
      {
        'progress': {'since': '2026-11-24'},
      },
    ),
    itemRecord(
      'item-progress',
      'PROG-01KAXQZ0000000000000000002',
      nextKey,
      '2026-11-27T01:00:00Z',
      {
        'progress': {'since': '2026-11-24', 'note': 'A社分まで済'},
      },
    ),
    // 形の合わない記録は経緯に出さない（注意は各読み取りが出す）。
    itemRecord(
      'item-efforts',
      'EFF-01KAXQZ0000000000000000001',
      nextKey,
      '2026-11-25T01:00:00Z',
      {'effort': 'forever'},
    ),
    // ほかの項目の記録は混ぜない。
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000009',
      openKey,
      '2026-11-26T01:00:00Z',
      {'action': 'resolve'},
      section: 'open',
    ),
  ]),
};

void main() {
  test('項目の経緯を古い順に読み、付けた・変えた・進めたを1つ前の記録と比べて決める', () {
    final repo = HubRepository(fixture(withHistory(fixtureFiles())));
    final item = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == nextKey,
    );
    final timeline = repo.itemTimeline(projectId, item);
    expect(timeline.first.kind, 'origin');
    expect(timeline.first.label, startsWith('メモ「'));
    expect(timeline.skip(1).map((e) => e.label).toList(), [
      '期日・見直す日を付けた（期日 2026-12-05）',
      '期日・見直す日を変えた（期日 2026-12-08・定例 毎週・見直す日 2026-12-01）',
      '手順に分けた（3個）',
      '手順を終えた（1/3）',
      '取りかかった',
      'どこまで進んだかを書いた：「A社分まで済」',
    ]);
    expect(timeline.every((e) => !e.former), isTrue);
    expect(repo.pendingFor(item), isEmpty);

    // ほかの項目の記録は、その項目の経緯に出る。
    final open = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == openKey,
    );
    expect(repo.itemTimeline(projectId, open).last.label, '解決にした');
  });

  test('外した・戻した記録と、「いつかやる」の見直しを経緯の文にする', () {
    final files = {
      ...fixtureFiles(),
      ...Map.fromEntries([
        itemRecord(
          'item-resolutions',
          'RES-01KAXQZ0000000000000000001',
          nextKey,
          '2026-11-20T01:00:00Z',
          {'action': 'exclude', 'reason': 'misread', 'project_id': projectId},
        ),
        itemRecord(
          'item-resolutions',
          'RES-01KAXQZ0000000000000000002',
          nextKey,
          '2026-11-21T01:00:00Z',
          {'action': 'reopen'},
        ),
        itemRecord(
          'item-somedays',
          'SMD-01KAXQZ0000000000000000001',
          nextKey,
          '2026-11-22T01:00:00Z',
          {
            'someday': {'since': '2026-11-22'},
          },
        ),
        itemRecord(
          'item-somedays',
          'SMD-01KAXQZ0000000000000000002',
          nextKey,
          '2026-11-23T01:00:00Z',
          {
            'someday': {'since': '2026-11-22', 'reviewed': '2026-11-23'},
          },
        ),
        itemRecord(
          'item-somedays',
          'SMD-01KAXQZ0000000000000000003',
          nextKey,
          '2026-11-24T01:00:00Z',
          {'someday': null},
        ),
        itemRecord(
          'item-waits',
          'WAIT-01KAXQZ0000000000000000001',
          nextKey,
          '2026-11-25T01:00:00Z',
          {
            'waiting': {'since': '2026-11-25', 'who': '田中さん'},
          },
        ),
        itemRecord(
          'item-contexts',
          'CTX-01KAXQZ0000000000000000001',
          nextKey,
          '2026-11-26T01:00:00Z',
          {
            'contexts': ['PC', '家'],
          },
        ),
        itemRecord(
          'item-efforts',
          'EFF-01KAXQZ0000000000000000001',
          nextKey,
          '2026-11-27T01:00:00Z',
          {'effort': 'hour'},
        ),
        itemRecord(
          'item-efforts',
          'EFF-01KAXQZ0000000000000000002',
          nextKey,
          '2026-11-28T01:00:00Z',
          {'effort': null},
        ),
      ]),
    };
    final repo = HubRepository(fixture(files));
    final item = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == nextKey,
    );
    expect(repo.itemTimeline(projectId, item).skip(1).map((e) => e.label), [
      '誤りとして外した（読み違い）',
      '未解決に戻した',
      '「いつかやる」へ移した',
      '「いつかやる」で見直した（そのまま）',
      '「いつかやる」から戻した',
      '連絡待ちにした（頼んだ日 2026-11-25・相手 田中さん）',
      '場所・道具の札を「PC・家」にした',
      '手間の目安を「1時間ほど」にした',
      '手間の目安を外した',
    ]);
  });

  test('本体が印を引き継ぐ先のキーの記録と定例の回の記録を経緯に入れ、写しは重ねない', () {
    const other =
        'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f9';
    // 同じ本文の行が別のメモから出直して、前のキーに付けた期日が効いている（いま効いている記録のIDでたどる）。
    var files = withRepeat(fixtureFiles(), 0, due: '2026-12-08');
    final items = jsonDecode(
      files['90_system/now-items/$projectId.json']!,
    ) as Map<String, dynamic>;
    final scheduleId =
        ((items['items'] as List)[0] as Map)['schedule']['id'] as String;
    files = {
      ...files,
      ...Map.fromEntries([
        itemRecord(
          'item-schedules',
          scheduleId.replaceFirst('01M7', '01M6'),
          other,
          '2026-11-20T01:00:00Z',
          {
            'due': '2026-12-01',
            'review_after': null,
            'repeat': {'unit': 'week', 'every': 1},
          },
        ),
        // 定例の回を片付けて、本体が書いた次の回の期日と、最初に戻した手順。
        itemRecord(
          'item-schedules',
          scheduleId,
          other,
          '2026-11-21T01:00:00Z',
          {
            'due': '2026-12-08',
            'review_after': null,
            'repeat': {'unit': 'week', 'every': 1},
          },
        ),
        itemRecord(
          'item-steps',
          'STP-01M7AAAAAAAAAAAAAAAAAAAA01',
          nextKey,
          '2026-11-21T01:00:00Z',
          {
            'steps': {
              'items': ['仕様を固める', '比べる'],
              'done': 0,
            },
          },
          event: 'occurrence:OCC-01M7AAAAAAAAAAAAAAAAAAAA01',
        ),
        // 前のキーの取りかかり中と、それを行動へ写した記録（同じ状態なので重ねない）。
        itemRecord(
          'item-progress',
          'PROG-01M7AAAAAAAAAAAAAAAAAAAA01',
          other,
          '2026-11-22T01:00:00Z',
          {
            'progress': {'since': '2026-11-22'},
          },
        ),
        itemRecord(
          'item-progress',
          'PROG-01M7AAAAAAAAAAAAAAAAAAAA02',
          nextKey,
          '2026-11-22T01:00:00Z',
          {
            'progress': {'since': '2026-11-22'},
          },
          event: 'take-over:IN-01M2DSFVRRA5MFS95MKFPP2CCM:PROG-01M7AAAAAAAAAAAAAAAAAAAA01',
        ),
        // 写したあとのひとことの書き直しは、写す元の記録と比べる。
        itemRecord(
          'item-progress',
          'PROG-01M7AAAAAAAAAAAAAAAAAAAA03',
          nextKey,
          '2026-11-23T01:00:00Z',
          {
            'progress': {'since': '2026-11-22', 'note': '半分'},
          },
        ),
      ]),
    };
    final path = '90_system/now-items/$projectId.json',
        list = jsonDecode(files[path]!) as Map<String, dynamic>;
    ((list['items'] as List)[0] as Map)['progress'] = {
      'id': 'PROG-01M7AAAAAAAAAAAAAAAAAAAA03',
      'since': '2026-11-22',
      'updated': '2026-11-23',
      'note': '半分',
    };
    files = {...files, path: jsonEncode(list)};
    final repo = HubRepository(fixture(files));
    final item = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == nextKey,
    );
    final timeline = repo.itemTimeline(projectId, item).skip(1).toList();
    expect(timeline.map((e) => e.label), [
      '期日・見直す日を付けた（期日 2026-12-01・定例 毎週）',
      '定例の次の回へ進んだ（期日 2026-12-08）',
      '定例の回を終えて、手順を最初に戻した',
      '取りかかった',
      'どこまで進んだかを書いた：「半分」',
    ]);
    expect(timeline.map((e) => e.former), [true, true, false, true, false]);
  });

  test('移した行動の写しを何段でもたどり、取りかかった日の変更とひとことの変更を書き分ける', () {
    const moved =
        'b1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f9';
    const line =
        'c1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4e5f60718293a4b5c6d7e8f9';
    const take = 'take-over:IN-01M2DSFVRRA5MFS95MKFPP2CCM';
    final files = {
      ...fixtureFiles(),
      ...Map.fromEntries([
        // 元の行（line）で連絡待ちにし、行動にして（moved）、さらに今の置き場へ移した（nextKey）。
        itemRecord(
          'item-waits',
          'WAIT-01M7AAAAAAAAAAAAAAAAAAAA01',
          line,
          '2026-11-20T01:00:00Z',
          {
            'waiting': {'since': '2026-11-20', 'who': '田中さん'},
          },
        ),
        itemRecord(
          'item-waits',
          'WAIT-01M7AAAAAAAAAAAAAAAAAAAA02',
          moved,
          '2026-11-21T01:00:00Z',
          {
            'waiting': {'since': '2026-11-20', 'who': '田中さん'},
          },
          event: '$take:WAIT-01M7AAAAAAAAAAAAAAAAAAAA01',
        ),
        itemRecord(
          'item-waits',
          'WAIT-01M7AAAAAAAAAAAAAAAAAAAA03',
          nextKey,
          '2026-11-22T01:00:00Z',
          {
            'waiting': {'since': '2026-11-20', 'who': '田中さん'},
          },
          event: '$take:WAIT-01M7AAAAAAAAAAAAAAAAAAAA02',
        ),
        itemRecord(
          'item-progress',
          'PROG-01M7AAAAAAAAAAAAAAAAAAAA01',
          nextKey,
          '2026-11-24T01:00:00Z',
          {
            'progress': {'since': '2026-11-24', 'note': '半分'},
          },
        ),
        itemRecord(
          'item-progress',
          'PROG-01M7AAAAAAAAAAAAAAAAAAAA02',
          nextKey,
          '2026-11-26T01:00:00Z',
          {
            'progress': {'since': '2026-11-26', 'note': '半分'},
          },
        ),
        // 何も変わっていない記録は経緯に出さない。
        itemRecord(
          'item-progress',
          'PROG-01M7AAAAAAAAAAAAAAAAAAAA03',
          nextKey,
          '2026-11-27T01:00:00Z',
          {
            'progress': {'since': '2026-11-26', 'note': '半分'},
          },
        ),
      ]),
    };
    final repo = HubRepository(fixture(files));
    final item = repo.projects[projectId]!.nowItems.firstWhere(
      (i) => i.key == nextKey,
    );
    final timeline = repo.itemTimeline(projectId, item).skip(1).toList();
    expect(timeline.map((e) => e.label), [
      '連絡待ちにした（頼んだ日 2026-11-20・相手 田中さん）',
      '取りかかった：「半分」',
      '取りかかった日を2026-11-26にした：「半分」',
    ]);
    expect(timeline.map((e) => e.former), [true, false, false]);
  });

  test('この項目を先に済ませることに選んでいる、残っている項目を逆向きに探す', () {
    final files = withAfter(fixtureFiles(), 0, [(projectId, openKey)]);
    final repo = HubRepository(fixture(files));
    final items = repo.projects[projectId]!.nowItems;
    final open = items.firstWhere((i) => i.key == openKey),
        next = items.firstWhere((i) => i.key == nextKey);
    expect(
      repo.dependentsOf(projectId, open).map((d) => (d.scope, d.item.key)),
      [(projectId, nextKey)],
    );
    // 待っている側の項目には、待っている項目はない。
    expect(repo.dependentsOf(projectId, next), isEmpty);
  });

  testWidgets('行の「詳しく見る」から詳細を開き、印・経緯・待っている項目を示し、印の横から変えられる', (tester) async {
    tester.view.physicalSize = const Size(1280, 3200);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withProgress(
      withAfter(withHistory(fixtureFiles()), 0, [(projectId, openKey)]),
      0,
      since: '2026-11-24',
      updated: '2026-11-27',
      note: 'A社分まで済',
    );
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
    await tester.tap(find.byKey(const Key('project-$projectId')).last);
    await tester.pumpAndSettle();

    final tag = nextKey.substring(0, 12), openTag = openKey.substring(0, 12);
    await tester.ensureVisible(find.byKey(Key('item-detail-$tag')));
    await tester.tap(find.byKey(Key('item-detail-$tag')));
    await tester.pumpAndSettle();
    expect(find.text('項目の詳細'), findsOneWidget);
    final detail = find.byKey(Key('item-detail-$tag'));
    expect(detail, findsOneWidget);
    // 印（取りかかり中のひとこと、先に済ませること）と経緯。
    expect(
      find.descendant(
        of: detail,
        matching: find.textContaining('どこまで: A社分まで済'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('detail-mark-blocks')),
        matching: find.textContaining('Discord実機接続は承認後に確認する。'),
      ),
      findsOneWidget,
    );
    expect(find.text('手順に分けた（3個）'), findsOneWidget);
    expect(find.text('どこまで進んだかを書いた：「A社分まで済」'), findsOneWidget);
    // 詳細の中には、詳細を開くボタンを重ねない。行と同じ操作は並べる。
    expect(find.byKey(Key('item-detail-$tag')), findsOneWidget);
    expect(find.byKey(Key('item-more-$tag')), findsOneWidget);

    // 印の横の「変える」は、行の「…」と同じダイアログを開く。
    await tester.tap(find.byKey(Key('detail-schedule-$tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-save')), findsOneWidget);
    await tester.tap(find.text('やめる').last);
    await tester.pumpAndSettle();

    // 詳細から完了を報告すると、反映を待つ間は印を変える操作を出さない（本体が断るため）。
    await tester.tap(find.byKey(Key('resolve-$tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-action')));
    await tester.pumpAndSettle();
    access.current = fixture({
      ...files,
      for (final e in access.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('detail-pending')), findsOneWidget);
    expect(find.byKey(Key('detail-schedule-$tag')), findsNothing);
    expect(find.byKey(Key('resolve-$tag')), findsNothing);
    access.current = fixture(files);
    access.requests.clear();
    await c.reload();
    await tester.pumpAndSettle();

    // 戻って、先の項目の詳細では「この項目が済むと動ける項目」に待っている項目が出る。
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(Key('item-detail-$openTag')));
    await tester.tap(find.byKey(Key('item-detail-$openTag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('detail-dependents')), findsOneWidget);
    expect(find.textContaining('サンプルの検索を確認する。'), findsWidgets);
  });
}
