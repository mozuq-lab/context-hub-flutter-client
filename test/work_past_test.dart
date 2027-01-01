import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/work_screen.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/work_board.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'work_fixture.dart';

void main() {
  test('移行した判断と履歴に対応しないIDや不正な日付があれば切り替えない', () {
    for (final corrupt in <void Function(Map)>[
      (v) => v['past_candidate_ids'] = ['別の候補'],
      (v) => v['items'][0]['legacy_marks'] = {
        'resolutions': [
          {'action': 'resolve'},
        ],
      },
      (v) => v['decisions'][0]['legacy_judgment'] = {
        'resolution_id': 'RES-${'0' * 26}',
        'question': 'どこ？',
        'decided_on': '2026-02-30',
      },
      (v) => v['tracked'].add({
        'item_key': '1' * 64,
        'input_id': 'IN-${'0' * 26}',
        'marks': [],
        'due': '2026-02-30',
        'project_id': null,
      }),
    ]) {
      expect(
        readWorkView(workFixture(edit: (s) => corrupt(s['view']))).updating,
        isTrue,
      );
    }
  });
  for (final width in [320.0, 1200.0]) {
    testWidgets('過去の問い・印を残件と分け、期限と原文を検索する $width', (t) async {
      t.view.physicalSize = Size(width, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final a = SeedAccess(
            workFixture(
              edit: (s) {
                final v = s['view'];
                v['past_candidate_ids'] = [v['candidates'][0]['candidate_id']];
                v['tracked'].add({
                  'item_key': '1' * 64,
                  'input_id': 'IN-${'0' * 26}',
                  'marks': ['schedule'],
                  'due': s['day'],
                  'project_id': null,
                });
              },
            ),
          ),
          c = HubController(a, sampleLoader: () async => {});
      addTearDown(c.dispose);
      await c.activate(const VaultLocation('trial', '見本'));
      await c.refreshWork();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: WorkBoard(c))),
        ),
      );
      Future<void> tap(String label) async {
        final f = find.text(label);
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('未所属');
      expect(find.text('検討中（1）'), findsOneWidget);
      expect(find.text('AIからの提案 0件'), findsOneWidget);
      await tap('以前から追っている項目 1件');
      expect(
        find.textContaining('期日 ${c.work.view.screen!['day']}'),
        findsWidgets,
      );
      await tap('過去の読み取り');
      await tap('以前の問いの候補 1件');
      expect(find.text('雨の日の開催場所'), findsOneWidget);
      await t.enterText(find.byKey(const Key('work-past-search')), '該当なし');
      await t.pumpAndSettle();
      expect(find.text('以前の問いの候補 0件'), findsOneWidget);
      expect(find.text('雨の日の開催場所'), findsNothing);
      expect(a.requests, isEmpty);
      expect(t.takeException(), isNull);
    });
  }
}
