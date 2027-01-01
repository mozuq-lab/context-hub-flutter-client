import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/work_sync.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/work_items.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'record_vault.dart';
import 'work_fixture.dart';

void main() {
  late HubController hub;
  late SeedAccess access;
  late BuildContext context;
  late WorkRow view;
  const memo = Memo(3, '入口の相談。\n雨の日はどこで開く？', at: '2026-10-05T03:00:00Z');
  Future<void> start(
    WidgetTester t, {
    bool wide = false,
    bool corrected = false,
    void Function(WorkRow)? edit,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(wide ? 1200 : 320, 800);
    addTearDown(t.view.reset);
    final files = workFixture(
      edit: (screen) {
        final source = screen['view']['candidates'].single['source_ref'];
        source['input_id'] = source['revision'] = memo.id;
        source['start'] = 7;
        source['end'] = memo.text.runes.length;
        edit?.call(screen);
      },
    );
    access = SeedAccess(
      withMemoList(files, [
        memo,
        if (corrected)
          const Memo(4, '会場を体育館に変更。', at: '2026-10-06T09:00:00Z', edits: 3),
      ]),
    );
    hub = HubController(access, sampleLoader: () async => {});
    addTearDown(hub.dispose);
    await hub.activate(const VaultLocation('trial', '見本'));
    await hub.refreshWork();
    view = hub.work.view.screen!['view'];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              context = ctx;
              return const Text('比較');
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester t,
    WorkRow row, {
    bool candidate = false,
    Future<void> Function()? decide,
  }) async {
    unawaited(
      showWorkItem(context, hub, row, candidate: candidate, decide: decide),
    );
    await t.pumpAndSettle();
  }

  Finder by(String key) => find.byKey(Key(key));
  Future<void> tap(WidgetTester t, String key) => tapShown(t, by(key));
  WorkRow sent() =>
      jsonDecode(parseMarkdown(access.requests.values.single).body);

  testWidgets('未所属の提案の見出しと原文を確認し、種類と文を直して今日に加える。端末だけの選択は送らない', (t) async {
    await start(t);
    final semantics = t.ensureSemantics();
    final candidate = view['candidates'].single;
    await open(t, candidate, candidate: true);
    expect(find.text('雨の日の開催場所'), findsOneWidget);
    expect(find.textContaining('雨の日はどこで開く？'), findsWidgets);
    expect(find.text('AIに相談'), findsOneWidget);
    expect(find.text('検討する'), findsOneWidget);
    await t.ensureVisible(by('work-accept-today'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel(RegExp('検討に加えて今日選ぶ')), findsWidgets);
    semantics.dispose();
    await tapShown(t, find.text('元のメモを見る'));
    expect(find.textContaining('入口の相談。'), findsWidgets);
    Navigator.pop(t.element(find.textContaining('入口の相談。').last));
    await t.pumpAndSettle();
    expect(access.requests, isEmpty);
    await tap(t, 'work-adjust');
    await tap(t, 'work-kind-task');
    await t.enterText(by('work-item-text'), '会場を予約する');
    await t.pumpAndSettle();
    await tap(t, 'work-accept-today');
    expect(sent(), {
      'action': 'accept',
      'candidate_id': candidate['candidate_id'],
      'revision_id': memo.id,
      'expected_revision': 0,
      'kind': 'task',
      'text': '会場を予約する',
      'project_id': null,
    });
    expect(hub.work.pending.single.localDay, view['day']);
    expect(t.takeException(), isNull);
  });

  testWidgets('T11 訂正が先に届いたら元の提案からの採用を止め、編集後の原文も読める', (t) async {
    await start(t, corrected: true);
    await open(t, view['candidates'].single, candidate: true);
    expect(t.widget<FilledButton>(by('work-accept')).onPressed, isNull);
    expect(t.widget<TextButton>(by('work-link')).onPressed, isNull);
    await tapShown(t, find.text('編集後の記録を見る'));
    expect(find.textContaining('会場を体育館に変更。'), findsWidgets);
    expect(access.requests, isEmpty);
  });

  testWidgets('既存の同じ種類の項目だけに関連付け、両方の版を送る', (t) async {
    await start(t, wide: true);
    await open(t, view['candidates'].single, candidate: true);
    await tap(t, 'work-link');
    final question = view['items'][1];
    expect(find.text(view['items'][0]['text']), findsNothing);
    await tapShown(t, find.text(question['text']));
    expect(access.requests, isEmpty);
    await tap(t, 'confirm-action');
    expect(sent(), containsPair('action', 'link'));
    expect(sent()['item_id'], question['item_id']);
    expect(sent()['expected_item_revision'], 2);
  });

  testWidgets('直接入力は本人の項目。保存先が変わったときにも記入中の内容を残す', (t) async {
    await start(t);
    unawaited(addWorkItem(context, hub, 'gallery', 'task'));
    await t.pumpAndSettle();
    await t.enterText(by('work-item-text'), '入口を確認する');
    access.files.remove('90_system/work/current.json');
    await tap(t, 'work-save-item');
    expect(access.requests, isEmpty);
    expect(
      t.widget<TextField>(by('work-item-text')).controller!.text,
      '入口を確認する',
    );
    access.files.addAll(workFixture());
    // 別の世代を、確認した世代の代わりに使わない。
    await tap(t, 'work-save-item');
    expect(access.requests, isEmpty);
  });

  testWidgets('直接書いた問いには候補IDや根拠を足さない', (t) async {
    await start(t, wide: true);
    unawaited(addWorkItem(context, hub, null, 'question'));
    await t.pumpAndSettle();
    await t.enterText(by('work-item-text'), 'どの色を使う？');
    await tap(t, 'work-save-item');
    expect(sent(), {
      'action': 'create',
      'kind': 'question',
      'text': 'どの色を使う？',
      'project_id': null,
    });
  });

  testWidgets('検討中の問いは案・保留・終了・結論を区別。見直し日なしで保留できる', (t) async {
    await start(t);
    var decisions = 0;
    await open(
      t,
      view['items'][1],
      decide: () async {
        decisions++;
      },
    );
    expect(find.text('結論を記録'), findsOneWidget);
    expect(find.text('結論なしで閉じる'), findsOneWidget);
    expect(find.text('選択肢を編集'), findsOneWidget);
    await tap(t, 'work-hold');
    expect(access.requests, isEmpty);
    await tap(t, 'work-hold-submit');
    expect(sent()['action'], 'hold');
    expect(sent().containsKey('review_on'), isFalse);
    expect(decisions, 0);
  });

  testWidgets('今日の選択の解除だけでは本人の項目を変更しない', (t) async {
    await start(t);
    final task = view['items'][0];
    await hub.setLocalWorkToday(task['item_id'], true);
    await open(t, task);
    await tap(t, 'work-toggle-today');
    expect(hub.work.local, isEmpty);
    expect(access.requests, isEmpty);
  });

  testWidgets('完了は定例の今回の期日に限り、追記や検討の操作を出さない', (t) async {
    await start(
      t,
      edit: (s) {
        final v = s['view'];
        v['items'][0]['repeat'] = {'unit': 'day', 'every': 1};
        v['picks'][0]['due'] = v['day'];
      },
    );
    await open(t, view['items'][0]);
    expect(find.text('結論を追記'), findsNothing);
    await tap(t, 'work-complete');
    expect(sent()['due'], view['day']);
    expect(sent()['action'], 'complete');
  });

  testWidgets('見送った提案は見送りの版を使って戻す', (t) async {
    await start(
      t,
      edit: (s) {
        final v = s['view'];
        v['replies'] = [
          {
            'candidate': v['candidates'].removeLast(),
            'revision': 3,
            'state': 'dismissed',
          },
        ];
        s['summary']['candidate_ids'] = [];
      },
    );
    await open(t, view['replies'].single, candidate: true);
    expect(find.text('検討する'), findsNothing);
    await tapShown(t, find.text('見送った候補を戻す'));
    expect(sent()['action'], 'restore');
    expect(sent()['expected_revision'], 3);
  });

  for (final changed in [false, true]) {
    testWidgets('T21 採用直後だけ本人が確認して取り消せる（採用後に期日を設定 $changed）', (t) async {
      await start(
        t,
        edit: (s) {
          final v = s['view'], summary = s['summary'];
          final candidate = v['candidates'].removeLast();
          candidate['kind'] = 'task';
          const id = 'WI-00000000000000000000000009';
          v['replies'] = [
            {
              'candidate': candidate,
              'item_id': id,
              'revision': 1,
              'state': 'accepted',
            },
          ];
          v['items'].add({
            'item_id': id,
            'candidate_id': candidate['candidate_id'],
            'revision': changed ? 2 : 1,
            'kind': 'task',
            'text': '会場を確認する',
            'project_id': null,
            'state': 'open',
            'marks': [],
            'legacy_keys': [],
            'sources': [candidate['source_ref']],
            if (changed) 'due': '2099-01-01',
          });
          summary['candidate_ids'] = [];
          summary['item_ids'].add(id);
          summary['counts']['tasks'] = 2;
        },
      );
      await open(t, view['replies'].single, candidate: true);
      final button = find.widgetWithText(OutlinedButton, '採用を取り消す');
      if (changed) {
        expect(t.widget<OutlinedButton>(button).onPressed, isNull);
        expect(find.textContaining('取り消せません'), findsOneWidget);
        expect(access.requests, isEmpty);
      } else {
        await tapShown(t, button);
        expect(access.requests, isEmpty);
        await tap(t, 'confirm-action');
        expect(sent()['action'], 'undo_accept');
        expect(sent()['expected_item_revision'], 1);
      }
    });
  }

  testWidgets('終了した問いは検討の再開と結論の追記を区別する', (t) async {
    await start(
      t,
      edit: (s) {
        s['view']['items'][1]['state'] = 'closed';
        final summary = s['summary'];
        summary['item_ids'].removeLast();
        summary['waiting'] = [];
        summary['counts']['questions'] = 0;
      },
    );
    var decisions = 0;
    await open(
      t,
      view['items'][1],
      decide: () async {
        decisions++;
      },
    );
    expect(find.text('検討を再開'), findsOneWidget);
    await tapShown(t, find.text('結論を追記'));
    expect(decisions, 1);
    expect(access.requests, isEmpty);
  });
}
