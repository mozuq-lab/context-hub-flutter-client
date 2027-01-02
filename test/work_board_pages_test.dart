import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/work_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'project_work_fixture.dart';
import 'record_vault.dart';
import 'work_activation_test.dart' show declare, open;

const _rain = Memo(33, '雨の日はどこで開く？', at: '2026-11-01T03:20:00Z');
const _entry = Memo(34, '受付を設置する', at: '2026-11-01T03:25:00Z');

SeedAccess _sample() {
  final files = projectWorkFixture(
    edit: (s) {
      final v = s['view'], summary = s['summary'];
      final q = v['items'][1];
      final id = 'WI-${'4' * 26}';
      v['items'].add({
        ...q as Map,
        'item_id': id,
        'text': '何時に閉める？',
        'state': 'held',
        'project_id': 'gallery',
      });
      summary['item_ids'].add(id);
      summary['held'] = [id];

      Map<String, dynamic> ref(Memo m) => {
        'input_id': m.id,
        'revision': m.id,
        'start': 0,
        'end': m.text.runes.length,
      };
      v['candidates'][0]['source_ref'] = ref(_rain);
      final past = 'CA-${'4' * 64}';
      v['candidates'].add({
        'candidate_id': past,
        'source_ref': ref(_entry),
        'kind': 'task',
        'quote': _entry.text,
        'project_id': 'gallery',
        'legacy_keys': [],
      });
      summary['candidate_ids'].add(past);
      v['past_candidate_ids'] = [past];
    },
  );
  final a = SeedAccess(withMemoList(files, [_rain, _entry]));
  declare(a);
  return a;
}

Future<HubController> _start(
  WidgetTester t,
  SeedAccess a, {
  bool approved = true,
  double width = 360,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 1100);
  addTearDown(t.view.reset);
  final c = await open(a);
  if (approved) await c.enableWork();
  expect(c.workActive, approved);
  expect(c.work.view.screen, isNotNull);
  return c;
}

Future<void> _show(WidgetTester t, HubController c, String page) async {
  // 親のスクロール位置と開閉状態を同じ場所に保存してしまう不具合を検出する。
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          key: const PageStorageKey('main'),
          children: [
            ListenableBuilder(
              listenable: c,
              builder: (_, _) => WorkBoard(c, page: page),
            ),
            const SizedBox(height: 1200),
          ],
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Finder _key(String name) => find.byKey(Key(name));

void main() {
  testWidgets('今日を最初に開き、端末で選んだ順・重なった理由・選び直す入口を保つ', (t) async {
    final a = _sample(), c = await _start(t, a);
    final items = c.work.view.screen!['view']['items'];
    for (final i in [1, 0]) {
      await c.setLocalWorkToday(items[i]['item_id'], true);
    }
    await _show(t, c, 'home');
    expect(find.text('今日（2）'), findsOneWidget);
    expect(find.textContaining('本人の選択・今日が期日'), findsOneWidget);
    expect(find.text('案内図を印刷する'), findsOneWidget);
    expect(find.text('現在地'), findsNothing);
    expect(
      t.getTopLeft(find.text('展示係サンプルに何を頼む？')).dy,
      lessThan(t.getTopLeft(find.text('案内図を印刷する')).dy),
    );
    await tapShown(t, find.byTooltip('案内図を印刷するを上へ'));
    expect(c.work.local.first, items[0]['item_id']);
    await tapShown(t, _key('work-choose-today'));
    expect(c.pageRequest, 'next');
    expect(a.requests, isEmpty);
  });

  testWidgets('全所属のやること・検討中・保留と未所属の記録を分け、項目から今日を選ぶ', (t) async {
    final a = _sample(), c = await _start(t, a, width: 320);
    await _show(t, c, 'next');
    expect(find.text('やること（1）'), findsOneWidget);
    expect(find.text('検討中（1）'), findsOneWidget);
    expect(find.text('何時に閉める？'), findsNothing);
    expect(find.textContaining('展示会'), findsWidgets);
    expect(find.textContaining('未所属'), findsWidgets);
    expect(find.text('AIからの提案 1件'), findsNothing);
    await tapShown(t, find.text('保留中 1件'));
    expect(find.text('何時に閉める？'), findsOneWidget);
    await tapShown(t, find.text('展示係サンプルに何を頼む？'));
    await tapShown(t, _key('work-toggle-today'));
    expect(
      c.work.local.single,
      c.work.view.screen!['view']['items'][1]['item_id'],
    );
    await tapShown(t, find.text('未所属の決定・履歴と資料'));
    expect(find.text('資料・関連メモ'), findsOneWidget);
    expect(find.text('決めたこと（0）'), findsOneWidget);
    expect(find.text('履歴'), findsOneWidget);
    expect(a.requests, isEmpty);
  });

  testWidgets('横断一覧での追加も本人が選んだ所属を一度だけ送る', (t) async {
    final a = _sample(), c = await _start(t, a);
    await _show(t, c, 'next');
    await tapShown(t, find.text('＋追加'));
    await t.enterText(_key('work-item-text'), '順路を決める');
    await tapShown(t, _key('work-project'));
    await tapShown(t, find.text('展示会').last);
    await tapShown(t, _key('work-save-item'));
    final command = jsonDecode(a.sent.single.body);
    expect(command['action'], 'create');
    expect(command['project_id'], 'gallery');
    expect(command['kind'], 'task');
    expect(command['text'], '順路を決める');
  });

  testWidgets('未所属の未採用の問いを確認。別のプロジェクトの過去の読み取りは分け、明示して採用できる', (t) async {
    final a = _sample(), c = await _start(t, a);
    await _show(t, c, 'review');
    expect(find.text('AIからの提案（1）'), findsOneWidget);
    expect(find.text('雨の日の開催場所'), findsOneWidget);
    expect(find.text(_entry.text), findsNothing);
    await tapShown(t, find.text('過去の読み取り'));
    await tapShown(t, find.text('以前の行動の候補 1件'));
    await tapShown(t, find.text(_entry.text));
    expect(a.requests, isEmpty);
    await tapShown(t, _key('work-accept'));
    final cmd = jsonDecode(a.sent.single.body);
    expect(cmd['action'], 'accept');
    expect(cmd['project_id'], 'gallery');
    expect(
      cmd['candidate_id'],
      c.work.view.screen!['view']['past_candidate_ids'].single,
    );
  });

  testWidgets('確認の未所属の候補を開き、選んだ候補だけ見送りを送る', (t) async {
    final a = _sample(), c = await _start(t, a);
    await _show(t, c, 'review');
    await tapShown(t, find.text('雨の日の開催場所'));
    expect(a.requests, isEmpty);
    await tapShown(t, find.text('見送る'));
    final cmd = jsonDecode(a.sent.single.body);
    expect(cmd['action'], 'dismiss');
    expect(
      cmd['candidate_id'],
      c.work.view.screen!['view']['candidates'][0]['candidate_id'],
    );
  });

  testWidgets('開閉とスクロールを繰り返し、確認と一覧を入れ替えても保存先が重ならない', (t) async {
    final a = _sample(), c = await _start(t, a);
    await _show(t, c, 'review');
    final list = t.state<ScrollableState>(find.byType(Scrollable).first);
    list.position.jumpTo(32);
    await t.pumpAndSettle();
    await tapShown(t, find.text('過去の読み取り'));
    await tapShown(t, find.text('以前の行動の候補 1件'));
    await t.enterText(_key('work-past-search'), '受付');
    await t.pumpAndSettle();
    await _show(t, c, 'next');
    await tapShown(t, find.text('保留中 1件'));
    await _show(t, c, 'review');
    expect(find.text(_entry.text), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(a.requests, isEmpty);
  });

  testWidgets('過去の読み取りを閉じて開いたとき、空の検索欄に前の絞り込みを残さない', (t) async {
    final a = _sample(), c = await _start(t, a);
    await _show(t, c, 'review');
    final past = find.text('過去の読み取り');
    await tapShown(t, past);
    await t.enterText(_key('work-past-search'), '別の話');
    await t.pumpAndSettle();
    expect(find.text('以前の行動の候補 0件'), findsOneWidget);
    await tapShown(t, past);
    await tapShown(t, past);
    expect(find.text('以前の行動の候補 1件'), findsOneWidget);
    expect(a.requests, isEmpty);
  });

  testWidgets('比較画面の候補の開閉は所属ごとに覚える', (t) async {
    final a = _sample(), c = await _start(t, a);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            key: const PageStorageKey('comparison'),
            children: [WorkBoard(c)],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await tapShown(t, find.text('AIからの提案 0件'));
    await tapShown(t, find.text('未所属'));
    expect(find.text('雨の日の開催場所'), findsNothing);
    await tapShown(t, find.text('AIからの提案 1件'));
    expect(find.text('雨の日の開催場所'), findsOneWidget);
    await tapShown(t, find.text('展示会'));
    await tapShown(t, find.text('未所属'));
    expect(find.text('雨の日の開催場所'), findsOneWidget);
    expect(t.takeException(), isNull);
    expect(a.requests, isEmpty);
  });

  for (final merged in [false, true]) {
    testWidgets('本人の一覧だけに残る所属が${merged ? '統合済み' : '定義未着'}でも決定・履歴・資料を開ける', (
      t,
    ) async {
      final files = projectWorkFixture(
        completed: true,
        edit: (s) {
          // gallery は項目と判断から、もう一件は所属のリストからだけ引ける。
          s['view']['project_ids'] = ['context-hub', 'workshop'];
        },
      );
      const path = '10_projects/gallery/project.md';
      if (merged) {
        files[path] = files[path]!.replaceFirst(
          'title: 展示会',
          'title: 展示会\nmerged_into: context-hub',
        );
      } else {
        files.remove(path);
      }
      final a = SeedAccess(files);
      declare(a);
      final c = await _start(t, a);
      await _show(t, c, 'next');
      expect(find.textContaining('AI Context Hubの決定'), findsNothing);
      expect(find.text('workshop（定義未着）の決定・履歴と資料'), findsOneWidget);
      final name = merged ? '展示会（統合済み）' : 'gallery（定義未着）';
      await tapShown(t, find.text('$nameの決定・履歴と資料'));
      expect(find.text('季節順に並べる'), findsOneWidget);
      // 履歴にしかない所属は、本人の一覧で直接の記録先として選べない。
      final record = _key('work-record-decision');
      expect(t.widget<TextButton>(record).enabled, isFalse);
      expect(find.text('履歴'), findsOneWidget);
      expect(find.text('資料・関連メモ'), findsOneWidget);
      await tapShown(t, find.text('履歴'));
      await tapShown(t, _key('work-history-$oldResolution'));
      expect(find.text('元の項目　$oldQuestion'), findsOneWidget);
      expect(
        t.widget<OutlinedButton>(_key('work-confirm-report')).enabled,
        isFalse,
      );
      await tapShown(t, _key('work-decision-close'));
      await tapShown(t, find.text('作業の完了'));
      expect(find.text('作業を完了'), findsOneWidget);
      await tapShown(t, find.text('未所属の決定・履歴と資料'));
      expect(find.text('履歴'), findsNWidgets(2));
      final unassigned = find.widgetWithText(ExpansionTile, '未所属の決定・履歴と資料');
      expect(
        t
            .widget<TextButton>(
              find.descendant(of: unassigned, matching: record),
            )
            .enabled,
        isTrue,
      );
      expect(find.text('作業を完了'), findsOneWidget);
      expect(t.takeException(), isNull);
      expect(a.requests, isEmpty);
    });
  }
  testWidgets('利用開始前でも横断一覧を読めるが追加も今日の変更も行えない', (t) async {
    final a = _sample(), c = await _start(t, a, approved: false);
    await _show(t, c, 'next');
    expect(
      t.widget<TextButton>(find.widgetWithText(TextButton, '＋問い')).onPressed,
      isNull,
    );
    await tapShown(t, find.text('案内図を印刷する'));
    expect(
      t.widget<OutlinedButton>(_key('work-toggle-today')).onPressed,
      isNull,
    );
    expect(a.requests, isEmpty);
  });
}
