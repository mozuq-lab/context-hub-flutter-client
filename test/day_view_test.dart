import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/pick.dart';
import 'package:context_hub_client/ui/look/tap.dart';

import 'blocks_day_close_withdraw_test.dart'
    show nextKey, openKey, withDayClose, withResolved;
import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId;

/// サンプルに、出来事の日付で記録したメモ・完了・定例の回・締め・週次レビューを足す。
Map<String, String> withDays(Map<String, String> files) => {
  ...withDayClose(
    withResolved(files, nextKey),
    'DAY-01KAXQZ0000000000000000001',
    '2026-11-24',
    '見積もりの返事を確かめる',
  ),
  // 9/16に書いた「9/14の会議」（発生日時はその日の正午）。
  '00_inbox/2026-09-16_IN-01M2DSFVTTTTTTTTTTTTTTTTTT.md': '''---
schema_version: 1
id: IN-01M2DSFVTTTTTTTTTTTTTTTTTT
kind: memo
source: cli
source_event_id: sample-happened
occurred_at: 2026-09-14T03:00:00.000Z
received_at: 2026-09-16T01:00:00.000Z
happened_on: 2026-09-14
recorded_at: 2026-09-16T01:00:00.000Z
origin: user-note
---
会議で配布方法を決めた
''',
  ...Map.fromEntries([
    // 定例の回を片付けると、本体は同じ繰り返しの次の期日の記録を書く。
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000001',
      openKey,
      '2026-11-10T01:00:00Z',
      {
        'due': '2026-11-20',
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 1},
      },
      section: 'open',
    ),
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000002',
      openKey,
      '2026-11-20T03:00:00Z',
      {
        'due': '2026-11-27',
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 1},
      },
      section: 'open',
    ),
    // 完了・解決の報告の記録。項目一覧にない項目（完了の後で本文が変わったなど）も、報告した日に数える。
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000001',
      nextKey,
      '2026-11-24T03:00:00Z',
      {'action': 'resolve'},
    ),
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000002',
      'a' * 64,
      '2026-11-24T04:00:00Z',
      {'action': 'resolve', 'text': '今は一覧にない項目'},
    ),
    // 完了にした後で戻した項目は数えない。
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000003',
      'b' * 64,
      '2026-11-24T05:00:00Z',
      {'action': 'resolve', 'text': '戻した項目'},
    ),
    itemRecord(
      'item-resolutions',
      'RES-01KAXQZ0000000000000000004',
      'b' * 64,
      '2026-11-25T05:00:00Z',
      {'action': 'reopen', 'text': '戻した項目'},
    ),
    // 本人の依頼で期日を後ろへずらした記録（受付IDが付く）は、回を片付けたものとはみなさない。
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000004',
      openKey,
      '2026-11-22T03:00:00Z',
      {
        'due': '2026-12-06',
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 2},
      },
      section: 'open',
      event: 'REQ-01KAXQZ0000000000000000001',
    ),
    // 繰り返しを変えた記録は、回を片付けたものとはみなさない。
    itemRecord(
      'item-schedules',
      'SCH-01KAXQZ0000000000000000003',
      openKey,
      '2026-11-21T03:00:00Z',
      {
        'due': '2026-12-04',
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 2},
      },
      section: 'open',
    ),
  ]),
  '90_system/weekly-reviews/WRV-01KAXQZ0000000000000000001.json': jsonEncode({
    'schema_version': 1,
    'id': 'WRV-01KAXQZ0000000000000000001',
    'on': '2026-11-23',
    'source': 'cli',
    'created_at': '2026-11-23T10:00:00Z',
  }),
};

void main() {
  test('その日に書いたメモ（出来事の日付はその日）・完了・定例の回・締め・週次レビューを日ごとに集める', () {
    final repo = HubRepository(fixture(withDays(fixtureFiles())));

    final memo = repo.dayView('2026-09-14');
    // 発生日時の順。出来事の日付のメモは、その日の正午に置かれる。
    expect(memo.inputs.map((i) => i.latest.body.trim()).toList(), [
      '数日ぶりの開発再開を助ける仕組み、面白そう。\nhttps://example.com/context',
      startsWith('## 現在地'),
      '同期とバックアップを分けるにはどうする？',
      '会議で配布方法を決めた',
    ]);
    final happened = memo.inputs[3];
    expect(happened.recordedOn, '2026-09-16');
    expect(memo.inputs[1].projects, [projectId]);
    expect(memo.inputs.first.recordedOn, isNull);
    // 実際に書いた日には数えない。
    expect(repo.dayView('2026-09-16').inputs, isEmpty);
    expect(memo.previous, isNull);
    expect(memo.next, '2026-11-20');

    final routine = repo.dayView('2026-11-20');
    expect(routine.routines.map((r) => (r.text, r.due, r.place)).toList(), [
      ('サンプルの検索を確認する。', '2026-11-27', 'AI Context Hub'),
    ]);
    expect(repo.dayView('2026-11-21').routines, isEmpty);
    expect(repo.dayView('2026-11-22').routines, isEmpty);

    final closed = repo.dayView('2026-11-24');
    expect(
      closed.done.map((d) => (d.scope, d.text, d.item?.key)).toList(),
      [
        (projectId, 'サンプルの検索を確認する。', nextKey),
        (projectId, '今は一覧にない項目', null),
      ],
    );
    expect(closed.close?.note, '見積もりの返事を確かめる');
    expect(closed.previous, '2026-11-23');
    expect(repo.dayView('2026-11-23').weeklyReview, isTrue);

    // 記録のない日も開け、前後の記録のある日を示す。
    final empty = repo.dayView('2026-10-01');
    expect(empty.isEmpty, isTrue);
    expect((empty.previous, empty.next), ('2026-09-14', '2026-11-20'));

    expect(repo.dayCounts('2026-11'), {
      '2026-11-20': 1,
      '2026-11-23': 1,
      '2026-11-24': 3,
    });
    expect(repo.dayCounts('2026-09'), {'2026-09-14': 4});
  });

  test('外した項目は、片付けたこととして数えない', () {
    final repo = HubRepository(
      fixture({
        ...withResolved(fixtureFiles(), nextKey, exclude: true),
        ...Map.fromEntries([
          itemRecord(
            'item-resolutions',
            'RES-01KAXQZ0000000000000000001',
            nextKey,
            '2026-11-24T03:00:00Z',
            {'action': 'exclude', 'reason': 'outdated'},
          ),
        ]),
      }),
    );
    expect(repo.dayView('2026-11-24').done, isEmpty);
  });

  test('行動の文面を直してキーが変わった直後の回も、同じ根拠の入力の前の記録と比べて数える', () {
    final repo = HubRepository(
      fixture({
        ...fixtureFiles(),
        ...Map.fromEntries([
          itemRecord(
            'item-schedules',
            'SCH-01KAXQZ0000000000000000001',
            'c' * 64,
            '2026-11-10T01:00:00Z',
            {
              'due': '2026-11-20',
              'review_after': null,
              'repeat': {'unit': 'week', 'every': 1},
            },
            event: 'REQ-01KAXQZ0000000000000000001',
          ),
          itemRecord(
            'item-schedules',
            'SCH-01KAXQZ0000000000000000002',
            'd' * 64,
            '2026-11-20T03:00:00Z',
            {
              'due': '2026-11-27',
              'review_after': null,
              'repeat': {'unit': 'week', 'every': 1},
            },
          ),
        ]),
      }),
    );
    expect(repo.dayView('2026-11-20').routines.map((r) => r.due).toList(), [
      '2026-11-27',
    ]);
  });

  test('同じメモから出た、期日の同じ2つの繰り返しは、片方の回を取り消しても、もう片方を片付けたままにする', () {
    // 一覧にある項目と、文面を直す前のキー（一覧にはもうない）。
    final keys = {'いまの行': nextKey, '直す前の行': 'c' * 64, '直した後の行': 'd' * 64};
    MapEntry<String, String> schedule(
      int n,
      String text,
      String due, {
      String? event,
    }) => itemRecord(
      'item-schedules',
      'SCH-01KAXQZ000000000000000000$n',
      keys[text]!,
      '2026-11-20T0$n:00:00Z',
      {
        'due': due,
        'review_after': null,
        'repeat': {'unit': 'week', 'every': 1},
        'text': text,
      },
      event: event,
    );
    // 2つとも片付けてから、片方を取り消す。
    List<String> rounds(String undone, {required List<String> order}) => [
      for (final r
          in HubRepository(
            fixture({
              ...fixtureFiles(),
              ...Map.fromEntries([
                for (final (i, text) in order.indexed) ...[
                  schedule(
                    1 + i,
                    text,
                    '2026-11-20',
                    event: 'REQ-01KAXQZ000000000000000000$i',
                  ),
                  schedule(3 + i, text, '2026-11-27'),
                ],
                schedule(
                  5,
                  undone,
                  '2026-11-20',
                  event: 'answer-undo:OCC-01KAXQZ0000000000000000003',
                ),
              ]),
            }),
          ).dayView('2026-11-20').routines)
        r.text,
    ];
    for (final order in [
      ['いまの行', '直す前の行'],
      ['直す前の行', 'いまの行'],
    ]) {
      expect(rounds('いまの行', order: order), ['直す前の行']);
      expect(rounds('直す前の行', order: order), ['いまの行']);
      // 片付けた後に文面を直してから取り消したときは、直す前のキーで片付けた回がなくなる。
      expect(rounds('直した後の行', order: order), ['いまの行']);
    }
  });

  testWidgets('「記録」のカレンダーから日を選び、その日の記録を開ける', (tester) async {
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withDays(fixtureFiles());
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
    await openPage(tester, 'recent');
    String title() =>
        tester.widget<HubSection>(find.byKey(const Key('day-title'))).title;
    String rows() => tester
        .widgetList<HubPick>(find.byType(HubPick))
        .map((r) => r.label)
        .join('\n');
    HubTap cell(String day) =>
        tester.widget<HubTap>(find.byKey(Key('day-cell-$day')));
    // まだ日を選んでいないので、月ごとの一覧が出ている。
    expect(find.byKey(const Key('day-title')), findsNothing);
    final month = find.byKey(const Key('day-month'));
    Future<void> back(String to) async {
      for (var i = 0; i < 200; i++) {
        if (find.byKey(Key('day-cell-$to-01')).evaluate().isNotEmpty) return;
        await tapShown(tester, find.byKey(const Key('day-month-previous')));
      }
    }

    // 11/24の締めと完了を読む。
    await back('2026-11');
    expect(tester.widget<HubLink>(month).label, endsWith('11月'));
    await tapShown(tester, find.byKey(const Key('day-cell-2026-11-24')));
    expect(title(), endsWith('11月24日 火曜日'));
    expect(cell('2026-11-24').selected, isTrue);
    expect(rows(), contains('見積もりの返事を確かめる'));
    expect(rows(), contains('今は一覧にない項目'));

    // 前の、記録のある日へ移る（11/23の週次レビュー）。
    await tapShown(tester, find.byKey(const Key('day-previous')));
    expect(title(), endsWith('11月23日 月曜日'));
    expect(cell('2026-11-23').selected, isTrue);

    // 前の月へ移って9/14を選ぶと、出来事の日付で記録したメモも出る。
    await back('2026-09');
    await tapShown(tester, find.byKey(const Key('day-cell-2026-09-14')));
    expect(title(), endsWith('9月14日 月曜日'));
    expect(rows(), contains('会議で配布方法を決めた'));

    // 記録のない日は、押せない。
    expect(cell('2026-09-15').onTap, isNull);
    expect(cell('2026-09-15').label, endsWith('記録なし'));

    // メモを押すと、右の欄で読める。書いた日も分かる。
    await openRecordRow(tester, '会議で配布方法を決めた');
    final kind = find.byKey(const Key('record-kind'));
    expect(
      find.descendant(of: kind, matching: find.textContaining('9月14日のこと')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: kind, matching: find.textContaining('9月16日')),
      findsOneWidget,
    );

    // 選んだ日をもう一度押すと、月ごとの一覧に戻る。
    await openRecordNav(tester);
    await tapShown(tester, find.byKey(const Key('day-cell-2026-09-14')));
    expect(find.byKey(const Key('day-title')), findsNothing);
  });
}
