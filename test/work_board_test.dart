import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/work_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'work_fixture.dart';

void main() {
  for (final width in [320.0, 1200.0]) {
    testWidgets('本人の項目と未所属のAI案を分け、今日の選択と期日を1行で読む $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 960);
      addTearDown(t.view.reset);
      final a = SeedAccess(workFixture()),
          c = HubController(a, sampleLoader: () async => {});
      addTearDown(c.dispose);
      await c.activate(const VaultLocation('trial', '見本'));
      await c.refreshWork();
      await c.setLocalWorkToday(
        c.work.view.screen!['view']['items'][0]['item_id'],
        true,
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 960),
                textScaler: TextScaler.linear(width == 320 ? 1.5 : 1),
              ),
              child: SingleChildScrollView(child: WorkBoard(c)),
            ),
          ),
        ),
      );

      expect(find.text('案内図を印刷する'), findsOneWidget);
      expect(find.text('決まった問い'), findsNothing);
      expect(find.text('決めたこと（1）'), findsOneWidget);
      expect(find.text('季節順に並べる'), findsOneWidget);
      expect(find.text('履歴'), findsOneWidget);
      Future<void> tap(String label) async {
        final f = find.text(label);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('未所属');
      expect(find.text('検討中（1）'), findsOneWidget);
      expect(find.text('決めたこと（0）'), findsOneWidget);
      expect(find.text('やること（0）'), findsOneWidget);
      await tap('AIからの提案 1件');
      expect(find.text('雨の日の開催場所'), findsOneWidget);
      expect(find.text('雨の日はどこで開く？'), findsOneWidget);
      await tap('今日');
      expect(find.text('案内図を印刷する'), findsOneWidget);
      expect(find.textContaining('本人の選択・今日が期日'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('案内図を印刷する')), findsWidgets);
      expect(a.requests, isEmpty);
      expect(t.takeException(), isNull);
    });
  }

  test('送信の直前に根拠の原文が見つからなければ、採用も通常メモへの代替も行わない', () async {
    final a = SeedAccess(workFixture()),
        c = HubController(a, sampleLoader: () async => {});
    addTearDown(c.dispose);
    await c.activate(const VaultLocation('trial', '見本'));
    await c.refreshWork();
    final s = c.work.view.screen!, r = s['view']['candidates'].single;
    await expectLater(
      c.sendWork({
        'action': 'accept',
        'project_id': null,
        'candidate_id': r['candidate_id'],
        'revision_id': r['source_ref']['revision'],
        'expected_revision': 0,
      }, s['generation']),
      throwsStateError,
    );
    expect(a.requests, isEmpty);
  });

  test('4件を超えても、この端末で選んだ順と並べ替えが残る', () async {
    final a = SeedAccess(
      workFixture(
        edit: (s) {
          final v = s['view'], summary = s['summary'];
          for (var n = 4; n <= 8; n++) {
            final id = 'WI-${n.toString().padLeft(26, '0')}';
            v['items'].add(
              {...v['items'][0], 'item_id': id, 'text': '会場$n'}..remove('due'),
            );
            summary['item_ids'].add(id);
          }
          summary['counts']['tasks'] = 6;
        },
      ),
    );
    final c = HubController(a, sampleLoader: () async => {});
    addTearDown(c.dispose);
    await c.activate(const VaultLocation('trial', '見本'));
    await c.refreshWork();
    final order = [
      for (final n in [7, 4, 8, 6, 5]) 'WI-${n.toString().padLeft(26, '0')}',
    ];
    for (final id in order) {
      await c.setLocalWorkToday(id, true);
    }
    expect(c.work.local, order);
    await c.moveWorkToday(order.last, null);
    await c.refreshWork();
    expect(c.work.local, [order.last, ...order.take(4)]);
    expect(a.requests, isEmpty);
    expect(c.work.view.screen!['day'], hubToday());
  });
}
