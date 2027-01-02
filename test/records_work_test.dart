import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/decisions.dart';
import 'package:context_hub_client/core/record_list.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart' show HubSection;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart' show fixtureFiles;
import 'item_detail_test.dart' show itemRecord;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'project_work_fixture.dart';
import 'records_page_test.dart' show at, row, rows, write;
import 'work_activation_test.dart' show declare, open;
import 'work_fixture.dart' show workFixture;

const _report = '展示会に長い説明を追加した。';

SeedAccess _access({
  bool completed = false,
  void Function(Map<String, dynamic>)? edit,
}) {
  final files = projectWorkFixture(
    completed: completed,
    question: _report,
    kind: SeedKind.reading,
    edit: edit,
  );
  final plain = jsonDecode(files[decisionsPath]!)['projects'][0]['plain'][0];
  files.addEntries([
    itemRecord(
      'item-resolutions',
      oldResolution,
      plain['item_key'],
      '2026-11-02T09:00:00+09:00',
      {
        'text': _report,
        'project_id': 'gallery',
        'input_id': seedInput(0),
        'action': 'resolve',
      },
      section: 'open',
    ),
  ]);
  final a = SeedAccess(files);
  declare(a);
  return a;
}

void main() {
  for (final completed in [false, true]) {
    test(
      '結論のない読み取りを決定にも作業完了にも数えず、履歴には1件だけ残す（別件の決定${completed ? 1 : 0}件）',
      () async {
        final c = await open(_access(completed: completed));
        await c.enableWork();
        expect(c.workActive, isTrue);
        final book = RecordBook.of(c.repository!);
        expect(book.repo.doneItems.single.text, _report);
        expect(
          book
              .search(const RecordQuery(tab: RecordTab.decided))
              .map((h) => h.entry.text),
          [if (completed) '季節順に並べる'],
        );
        expect(
          book
              .search(const RecordQuery(tab: RecordTab.done))
              .map((h) => h.entry.text),
          [if (completed) '案内図を印刷する'],
        );
        expect(
          book
              .search(const RecordQuery(words: '長い説明'))
              .where((h) => h.entry.text == _report),
          hasLength(1),
        );
      },
    );
  }
  test('利用開始後の検索は本人のやること・検討中だけを今の項目にする', () async {
    final c = await open(_access());
    await c.enableWork();
    final book = RecordBook.of(c.repository!);
    expect(book.nowOf(const RecordQuery(words: '案内板'))?.next ?? [], isEmpty);
    expect(
      book.nowOf(const RecordQuery(words: '案内図'))?.next.single.text,
      '案内図を印刷する',
    );
    expect(
      book.nowOf(const RecordQuery(words: '展示係'))?.open.single.text,
      '展示係サンプルに何を頼む？',
    );
  });

  test('同じ置き場の旧項目を現在の項目にせず、同文の別件は両方とも探せる', () async {
    const id = 'context-hub';
    final a = SeedAccess({
      ...fixtureFiles(),
      ...workFixture(
        edit: (s) {
          final v = s['view'], summary = s['summary'];
          v['past_candidate_ids'] = [];
          v['project_ids'].add(id);
          final item = v['items'][0];
          item['project_id'] = id;
          final another = 'WI-${'4' * 26}';
          v['items'].add({...item as Map, 'item_id': another}..remove('due'));
          summary['counts']['tasks']++;
          summary['item_ids'].add(another);
        },
      ),
    });
    const before = RecordQuery(words: 'サンプルの検索を確認する', project: id);
    const after = RecordQuery(words: '案内図', project: id);
    final c = await open(a);
    expect(RecordBook.of(c.repository!).nowOf(before)!.next, hasLength(1));
    declare(a);
    await c.reload();
    await c.enableWork();
    final b = RecordBook.of(c.repository!);
    expect(b.nowOf(before)?.next ?? [], isEmpty);
    expect(b.nowOf(after)!.next.map((r) => r.id).toSet(), hasLength(2));
    expect(
      b.nowOf(const RecordQuery(words: '案内図', project: 'gallery'))?.next ?? [],
      isEmpty,
    );
    // 一式が一部だけ届いても前回の項目を閲覧し、新旧を混ぜない。
    a.files.remove('90_system/work/views/a/screen.json');
    await c.reload();
    expect(c.workActive, isFalse);
    final waiting = RecordBook.of(c.repository!);
    expect(waiting.nowOf(before)?.next ?? [], isEmpty);
    expect(waiting.nowOf(after)!.next, hasLength(2));
  });

  test('切り替え前だけ従来の表示を使う。一式の未着中は、元の記録は読めるが今の項目を推測しない', () async {
    final a = _access();
    final signal = a.files.remove('90_system/work/activation.json')!;
    final c = await open(a);
    expect(c.workSwitching, isFalse);
    final old = RecordBook.of(c.repository!);
    const q = RecordQuery(words: '案内板');
    expect(old.nowOf(q)!.next.single.text, '案内板を設置する');
    expect(old.search(const RecordQuery(tab: RecordTab.decided)), hasLength(1));
    a.files['90_system/work/activation.json'] = signal;
    a.files.remove('90_system/work/views/a/screen.json');
    await c.reload();
    expect(c.workSwitching, isTrue);
    final book = RecordBook.of(c.repository!);
    expect(book.nowOf(q)?.next ?? [], isEmpty);
    expect(book.search(const RecordQuery(tab: RecordTab.decided)), isEmpty);
    expect(
      book.search(const RecordQuery(words: '長い説明')).single.entry.memo,
      isNotNull,
    );
  });

  test('同文の別解決・過去の正規の決定を区別し、プロジェクト・日付・問いの文でも探せる', () async {
    final c = await open(
      _access(
        completed: true,
        edit: (s) {
          final v = s['view'];
          final j = v['judgments'][0];
          v['judgments'].add({...j as Map, 'resolution_id': 'RES-${'2' * 26}'});
          v['judgments'].add(
            {
              ...j,
              'resolution_id': 'RES-${'3' * 26}',
              'question': 'どの会場を使う？',
              'conclusion': '会議室を使う',
              'state': 'superseded',
              'decision_id': 'WD-${'3' * 26}',
              'series_id': 'WS-${'3' * 26}',
            }..remove('report'),
          );
        },
      ),
    );
    await c.enableWork();
    final b = RecordBook.of(c.repository!);
    const reports = RecordQuery(tab: RecordTab.history, words: '長い説明');
    expect(b.search(reports).map((h) => h.entry.id).toSet(), hasLength(2));
    expect(
      b.search(const RecordQuery(tab: RecordTab.decided, words: 'どの会場')),
      isEmpty,
    );
    expect(
      b
          .search(
            const RecordQuery(
              tab: RecordTab.history,
              words: 'どの会場',
              project: 'gallery',
            ),
          )
          .single
          .entry
          .text,
      '会議室を使う',
    );
    expect(
      b
          .search(const RecordQuery(tab: RecordTab.decided, words: '展示の順番'))
          .single
          .entry
          .text,
      '季節順に並べる',
    );
    const day = '2026-11-02';
    expect(
      b
          .search(const RecordQuery(day: day, tab: RecordTab.history))
          .where((h) => h.entry.text == _report),
      hasLength(2),
    );
    expect(
      b.dayCounts('2026-11')[day],
      b.search(const RecordQuery(day: day)).length,
    );
  });

  test('撤回された決定と撤回操作は別々の履歴。今の結論に数えない', () async {
    final c = await open(
      _access(
        completed: true,
        edit: (s) {
          final v = s['view'],
              summary = s['summary'],
              d = v['decisions'][0],
              series = v['series'][0];
          d['state'] = 'withdrawn';
          series['revision'] = 2;
          series['head_id'] = null;
          v['active_decision_ids'] = [];
          summary['counts']['decisions'] = 0;
          summary['decision_ids'] = [];
          v['history'].insert(0, {
            'sequence': 8,
            'action': 'withdraw',
            'recorded_at': s['generated_at'],
            'request_id': 'REQ-${'8' * 32}',
            'decision_id': d['decision_id'],
            'series_id': d['series_id'],
            'series_revision': 2,
          });
        },
      ),
    );
    await c.enableWork();
    final book = RecordBook.of(c.repository!);
    expect(book.search(const RecordQuery(tab: RecordTab.decided)), isEmpty);
    expect(
      book
          .search(const RecordQuery(tab: RecordTab.history, words: '季節順'))
          .map((h) => h.entry.event!.action),
      unorderedEquals(['decide', 'withdraw']),
    );
  });

  test('再開後も完了と再開の履歴を別に残し、今の項目は一つだけにする', () async {
    final c = await open(
      _access(
        edit: (s) {
          final v = s['view'], item = v['items'][0];
          item['revision'] = 4;
          for (final (n, action) in [(7, 'complete'), (8, 'reopen')]) {
            v['history'].insert(0, {
              'sequence': n,
              'action': action,
              'recorded_at': s['generated_at'],
              'request_id': 'REQ-${'$n' * 32}',
              'item_id': item['item_id'],
              'revision': n - 4,
            });
          }
        },
      ),
    );
    await c.enableWork();
    final b = RecordBook.of(c.repository!);
    expect(b.nowOf(const RecordQuery(words: '案内図'))!.next, hasLength(1));
    expect(
      b
          .search(const RecordQuery(tab: RecordTab.history, words: '案内図'))
          .map((h) => h.entry.event!.action),
      ['reopen', 'complete'],
    );
  });

  Future<HubController> screen(
    WidgetTester t,
    SeedAccess a, {
    bool enable = true,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 1600);
    addTearDown(t.view.reset);
    final c = await open(a);
    if (enable) await c.enableWork();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    c.openPage('recent');
    await t.pumpAndSettle();
    return c;
  }

  testWidgets('決定・作業完了・旧報告を絞り込み、本人の一覧と同じ詳細へ進める', (t) async {
    final a = _access(completed: true);
    await screen(t, a);
    await tapShown(t, at('search-kind-decided'));
    expect(row(_report), findsNothing);
    expect(rows(t).single, contains('現在の決定'));
    await tapShown(t, row('季節順に並べる'));
    expect(at('work-reconsider'), findsOneWidget);
    await tapShown(t, at('work-decision-close'));
    await tapShown(t, at('search-kind-done'));
    await tapShown(t, row('案内図を印刷する'));
    expect(find.text('やることに戻す'), findsOneWidget);
    await tapShown(t, find.text('閉じる').last);
    await t.pumpAndSettle();
    await tapShown(t, at('search-more'));
    await tapShown(t, at('search-kind-history'));
    expect(row(_report), findsOneWidget);
    await tapShown(t, row(_report));
    expect(find.text('旧版で解決を報告'), findsOneWidget);
    expect(a.requests, isEmpty);
  });

  testWidgets('検討中の問いは本人の一覧と同じ保留・結論の操作を持つ', (t) async {
    final a = _access();
    final c = await screen(t, a);
    await write(t, '展示係');
    expect(t.widget<HubSection>(at('record-now-open')).count, 1);
    final id = c.work.view.screen!['view']['items'][1]['item_id'];
    await tapShown(t, at('record-now-$id'));
    expect(at('work-hold'), findsOneWidget);
    expect(find.text('結論を記録'), findsOneWidget);
    expect(a.requests, isEmpty);
  });

  testWidgets('保留中の問いを検討中に含めず別の欄から開く', (t) async {
    final a = _access(
      edit: (s) {
        final item = s['view']['items'][1], summary = s['summary'];
        item['state'] = 'held';
        summary['held'] = [item['item_id']];
        summary['counts']['questions'] = 0;
      },
    );
    final c = await screen(t, a);
    final id = c.work.view.screen!['view']['items'][1]['item_id'];
    final b = RecordBook.of(c.repository!);
    expect(b.nowOf(const RecordQuery(words: '展示係'))?.open ?? [], isEmpty);
    await write(t, '展示係');
    expect(at('record-now-$id'), findsOneWidget);
    expect(t.widget<HubSection>(at('record-now-held')).count, 1);
    expect(at('record-now-open'), findsNothing);
    await tapShown(t, at('record-now-$id'));
    expect(find.text('検討を再開'), findsOneWidget);
    expect(a.requests, isEmpty);
  });

  for (final enabled in [false, true]) {
    testWidgets('検索から本人のやることを開く（利用開始${enabled ? '後' : '前'}）', (t) async {
      final a = _access();
      final c = await screen(t, a, enable: enabled);
      await write(t, '案内図');
      expect(t.widget<HubSection>(at('record-now-next')).count, 1);
      final id = c.work.view.screen!['view']['items'][0]['item_id'];
      await tapShown(t, at('record-now-$id'));
      final complete = at('work-complete');
      if (enabled) {
        expect(t.widget<FilledButton>(complete).onPressed, isNotNull);
        await tapShown(t, complete);
        expect(jsonDecode(a.sent.single.body)['action'], 'complete');
        expect(jsonDecode(a.sent.single.body)['item_id'], id);
      } else {
        if (complete.evaluate().isNotEmpty) {
          expect(t.widget<FilledButton>(complete).onPressed, isNull);
        }
        expect(a.requests, isEmpty);
      }
    });
  }
}
