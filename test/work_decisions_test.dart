import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/work_history.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/work_decisions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'record_vault.dart';
import 'work_fixture.dart';

final _question = 'WI-${'0' * 25}4';
final _decision = 'WD-${'0' * 25}1';

void _review(Map s, {bool closed = false}) {
  final v = s['view'], summary = s['summary'];
  v['series'][0]['revision'] = 2;
  v['items'].add(<String, dynamic>{
    ...v['items'][2] as Map<String, dynamic>,
    'item_id': _question,
    'revision': 3,
    'state': closed ? 'closed' : 'open',
    'text': '順番を見直す？',
    'base_decision_id': _decision,
    'series_id': v['series'][0]['series_id'],
    'options': ['地域順に並べる', '作者順に並べる'],
  });
  if (!closed) {
    summary['item_ids'].add(_question);
    summary['counts']['questions']++;
    summary['reconsidering'].add(_decision);
  }
  v['history'].insert(0, <String, dynamic>{
    'action': closed ? 'close' : 'reconsider',
    'item_id': _question,
    'revision': 3,
    'sequence': 7,
    'request_id': 'REQ-${'0' * 31}7',
    'recorded_at': s['generated_at'],
    if (!closed) 'decision_id': _decision,
    'series_id': v['series'][0]['series_id'],
    'series_revision': 2,
  });
}

Future<SeedAccess> _open(
  WidgetTester t, {
  void Function(Map s)? edit,
  Size size = const Size(390, 780),
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final a = SeedAccess(workFixture(edit: edit)),
      c = HubController(a, sampleLoader: () async => {});
  addTearDown(c.dispose);
  await c.activate(const VaultLocation('work', '展示会'));
  await c.refreshWork();
  expect(c.work.view.updating, isFalse);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            WorkDecisions(controller: c, projectId: 'gallery'),
            WorkHistory(controller: c, projectId: 'gallery'),
            if (edit != null)
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => showWorkDecision(
                    context,
                    c,
                    c.work.view.screen!['view']['items'].last,
                  ),
                  child: const Text('テストの問いから開く'),
                ),
              ),
          ],
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return a;
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(Key(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

Map _sent(SeedAccess a) =>
    jsonDecode(parseMarkdown(a.requests.values.single).body);
void main() {
  test('決定を端末保存した直後に確認情報を読み直せなくても同じ入力を重ねて送らない', () async {
    final a = SeedAccess(workFixture()),
        c = HubController(a, sampleLoader: () async => {});
    addTearDown(c.dispose);
    await c.activate(const VaultLocation('work', '展示会'));
    await c.refreshWork();
    final generation = c.work.view.generation!;
    const cmd = {
      'action': 'record_decision',
      'project_id': 'gallery',
      'conclusion': '白い台紙を使う',
    };
    a.afterWrite = () => a.noRead.add('work-picks.json');
    await c.sendWork(cmd, generation);
    a.noRead.clear();
    await expectLater(c.sendWork(cmd, generation), throwsStateError);
    expect(a.requests, hasLength(1));
    await c.refreshWork();
    expect(c.work.pending.single.command, cmd);
  });

  testWidgets('端末保存後の再読込に失敗しても送信済みの決定フォームは閉じる', (t) async {
    final a = await _open(t);
    await _tap(t, 'work-record-decision');
    await t.enterText(find.byKey(const Key('work-conclusion')), '通路を広げる');
    a.afterWrite = () => a.noRead.add('work-picks.json');
    await _tap(t, 'work-decision-send');
    expect(_sent(a)['conclusion'], '通路を広げる');
    expect(find.byKey(const Key('work-decision-send')), findsNothing);
    a.noRead.clear();
    final c = t.widget<WorkDecisions>(find.byType(WorkDecisions)).controller;
    await c.refreshWork();
    await t.pumpAndSettle();
    expect(find.byKey(const Key('work-conclusion')), findsNothing);
    expect(a.requests, hasLength(1));
  });

  testWidgets('旧版の判断は後から変わった作業名でなく判断したときの原文を表示する', (t) async {
    final id = 'RES-${'0' * 26}';
    await _open(
      t,
      edit: (s) {
        final v = s['view'];
        v['judgments'].add({
          'resolution_id': id,
          'input_id': 'IN-${'0' * 26}',
          'project_id': 'gallery',
          'item_id': v['items'][0]['item_id'],
          'question': '何部印刷する？',
          'decided_on': s['day'],
          'state': 'legacy',
        });
      },
    );
    await _tap(t, 'work-history');
    await _tap(t, 'work-history-$id');
    expect(find.text('元の問い　何部印刷する？'), findsOneWidget);
    expect(find.text('元の問い　案内図を印刷する'), findsNothing);
  });

  testWidgets('直接の決定は結論が必須。問いを作らず理由と見送った案を一度だけ送る', (t) async {
    final a = await _open(t, size: const Size(320, 700));
    expect(find.bySemanticsLabel(RegExp('決定を直接記録')), findsOneWidget);
    await _tap(t, 'work-record-decision');
    expect(
      t
          .widget<FilledButton>(find.byKey(const Key('work-decision-send')))
          .onPressed,
      isNull,
    );
    await t.enterText(find.byKey(const Key('work-conclusion')), '通路を広げる');
    await t.enterText(find.byKey(const Key('work-reason')), '展示を見やすくする');
    await t.enterText(
      find.byKey(const Key('work-alternatives')),
      '台を増やす\n入口を変える',
    );
    await _tap(t, 'work-decision-send');
    expect(_sent(a), {
      'action': 'record_decision',
      'project_id': 'gallery',
      'conclusion': '通路を広げる',
      'reason': '展示を見やすくする',
      'alternatives': ['台を増やす', '入口を変える'],
    });
  });
  testWidgets('T17 履歴に一つの決定が1行。各画面から同じ理由と結論を開ける', (t) async {
    final a = await _open(t, size: const Size(1200, 880));
    expect(find.text('決まった問い'), findsNothing);
    await _tap(t, 'work-history');
    expect(find.byKey(const Key('work-history-6')), findsOneWidget);
    await _tap(t, 'work-history-6');
    expect(find.text('色の変化を見せたい'), findsOneWidget);
    await _tap(t, 'work-reconsider');
    await _tap(t, 'work-decision-send');
    expect(_sent(a), {
      'action': 'reconsider',
      'decision_id': _decision,
      'expected_series_revision': 1,
    });
  });
  testWidgets('T09 再検討中も旧結論だけが有効。撤回は系列と開いた問いの両方の版を送る', (t) async {
    final a = await _open(t, edit: _review);
    expect(find.textContaining('見直し中'), findsWidgets);
    await _tap(t, 'work-decision-$_decision');
    expect(find.byKey(const Key('work-reconsider')), findsNothing);
    await _tap(t, 'work-withdraw');
    expect(find.textContaining('独立した問い'), findsOneWidget);
    await _tap(t, 'work-decision-send');
    expect(_sent(a), {
      'action': 'withdraw',
      'decision_id': _decision,
      'expected_series_revision': 2,
      'expected_item_revision': 3,
    });
  });
  testWidgets('T08 結論なしで閉じた検討に追記。選択肢を押しただけでは送らない', (t) async {
    final a = await _open(t, edit: (s) => _review(s, closed: true));
    await _tap(t, 'work-history');
    await _tap(t, 'work-history-7');
    await t.ensureVisible(find.text('結論を追記'));
    await t.pumpAndSettle();
    await t.tap(find.text('結論を追記'));
    await t.pumpAndSettle();
    expect(find.text('結論を追記'), findsWidgets);
    await t.tap(find.text('作者順に並べる'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    await _tap(t, 'work-decision-send');
    expect(_sent(a), {
      'action': 'decide',
      'item_id': _question,
      'expected_revision': 3,
      'expected_series_revision': 2,
      'conclusion': '作者順に並べる',
    });
  });
  testWidgets('画面を開いた後の変更は本人が確認。入力を残し、送らない', (t) async {
    final a = await _open(t, edit: _review);
    await t.tap(find.text('テストの問いから開く'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('work-conclusion')), '新しい案');
    a.files = workFixture(
      edit: (s) {
        _review(s);
        s['view']['head'] = digest('変更');
      },
    );
    await _tap(t, 'work-decision-send');
    expect(a.requests, isEmpty);
    expect(find.text('新しい案'), findsOneWidget);
    expect(find.text('表示を更新'), findsWidgets);
  });

  test('T09・T20 決め直し後に古い再検討を使わない。撤回しても過去の結論を復活させない', () {
    final s = workExample('screen');
    _review(s, closed: true);
    final v = s['view'], first = v['decisions'][0], series = v['series'][0];
    final next = 'WD-${'0' * 25}2';
    v['decisions'].add(<String, dynamic>{
      ...first as Map,
      'decision_id': next,
      'previous_id': _decision,
      'conclusion': '地域順に並べる',
    });
    first['state'] = 'superseded';
    series['head_id'] = next;
    s['summary']['decision_ids'] = [next];
    final index = WorkHistoryIndex(s);
    expect(index.active('gallery').single['conclusion'], '地域順に並べる');
    expect(index.stale(index.items[_question]!), isTrue);
    expect(index.decisions[_decision]!['conclusion'], '季節順に並べる');
    v['decisions'].last['state'] = 'withdrawn';
    series['head_id'] = null;
    s['summary']['decision_ids'] = [];
    expect(WorkHistoryIndex(s).active('gallery'), isEmpty);
  });

  test('T08 終了後の追記では検討の終了を二重に数えず、再開後の決定と区別する', () {
    final s = workExample('screen');
    final history = s['view']['history'] as List;
    final decide = history.first as Map<String, dynamic>;
    history.insert(
      1,
      {...decide, 'action': 'close', 'sequence': 5}..remove('decision_id'),
    );
    List<WorkEvent> events() => WorkHistoryIndex(s).events('gallery', null);
    expect(
      events().where((e) => e.matches(HistoryKind.close)).single.action,
      'close',
    );
    expect(
      events().where((e) => e.matches(HistoryKind.decision)).single.label,
      '結論を追記',
    );
    history.insert(
      1,
      {...decide, 'action': 'reopen', 'sequence': 6}..remove('decision_id'),
    );
    expect(events().where((e) => e.matches(HistoryKind.close)), hasLength(2));
    expect(
      events().where((e) => e.matches(HistoryKind.decision)).single.label,
      '結論を記録',
    );
  });

  test('作業報告と結論のない旧判断は履歴だけ。完了と問いの終了を別々に絞り込める', () {
    final s = workExample('screen'), v = s['view'];
    _review(s, closed: true);
    v['judgments'].add(<String, dynamic>{
      'resolution_id': 'RES-${'0' * 26}',
      'project_id': 'gallery',
      'question': '展示物の数は？',
      'decided_on': s['day'],
      'state': 'legacy',
    });
    v['history'].insert(0, <String, dynamic>{
      'sequence': 8,
      'item_id': v['items'][0]['item_id'],
      'action': 'complete',
      'recorded_at': s['generated_at'],
    });
    final index = WorkHistoryIndex(s);
    final repo = HubRepository(
      VaultSnapshot(
        withMemoList({}, [
          const Memo(16, '看板を追加した', at: '2026-10-05T03:00:00Z', work: true),
        ]),
      ),
    );
    final rows = index.events('gallery', repo);
    expect(index.active('gallery'), hasLength(1));
    expect(
      rows.where((r) => r.matches(HistoryKind.complete)).single.action,
      'complete',
    );
    expect(
      rows.where((r) => r.matches(HistoryKind.decision)).single.action,
      'decide',
    );
    expect(
      rows.where((r) => r.matches(HistoryKind.close)).map((r) => r.action),
      containsAll(['decide', 'close']),
    );
    expect(rows.where((r) => r.action == 'legacy').single.text, '展示物の数は？');
    final records = index
        .events(null, repo)
        .where((r) => r.matches(HistoryKind.record));
    expect(records.single.record?.body, contains('看板を追加した'));
    expect(records.single.matches(HistoryKind.decision), isFalse);
  });

  testWidgets('T20 別の再検討が先に始まっても古い問いには送信せず、書きかけを今の問いに移せる', (t) async {
    final a = await _open(t, edit: (s) => _review(s, closed: true));
    await t.tap(find.text('テストの問いから開く'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('work-conclusion')), '季節ごとに色を分ける');
    final old = jsonDecode(
      a.files['90_system/work/views/a/screen.json']!,
    )['view'];
    final newer = 'WI-${'0' * 25}5';
    a.files = workFixture(
      edit: (s) {
        _review(s, closed: true);
        final v = s['view'], summary = s['summary'];
        v['history'] = old['history'];
        v['history'].insert(0, {
          'action': 'reconsider',
          'item_id': newer,
          'revision': 1,
          'decision_id': _decision,
          'series_id': v['series'][0]['series_id'],
          'series_revision': 3,
          'recorded_at': s['generated_at'],
          'request_id': 'REQ-${'0' * 31}8',
          'sequence': 8,
        });
        v['series'][0]['revision'] = 3;
        v['head'] = digest('再検討');
        v['items'].add({
          ...v['items'].last as Map,
          'item_id': newer,
          'revision': 1,
          'state': 'open',
          'text': '色も考慮する？',
        });
        summary['item_ids'].add(newer);
        summary['counts']['questions']++;
        summary['reconsidering'].add(_decision);
      },
    );
    await _tap(t, 'work-decision-send');
    await t.tap(find.text('表示を更新'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    expect(
      t
          .widget<FilledButton>(find.byKey(const Key('work-decision-send')))
          .onPressed,
      isNull,
    );
    await t.tap(find.textContaining('入力を残して今の問いへ'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    await _tap(t, 'work-decision-send');
    expect(_sent(a), {
      'action': 'decide',
      'item_id': newer,
      'expected_revision': 1,
      'expected_series_revision': 3,
      'conclusion': '季節ごとに色を分ける',
    });
  });
}
