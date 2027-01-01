import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/look/select.dart';
import 'package:context_hub_client/ui/review_view.dart';

import 'widget_test.dart' show MemoryUIAccess;
import 'policy_test.dart' show scopedFiles;

void main() {
  for (final mode in ['explicit', 'inferred', 'unknown']) {
    testWidgets('使う場所のはじめの選択（$mode）', (t) async {
      t.view.physicalSize = const Size(1280, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      final files = scopedFiles(),
          root = jsonDecode(files['90_system/review/index.json']!) as Map;
      final row = (root['items'] as List).firstWhere(
        (i) => i['status'] == 'pending',
      ) as Map;
      if (mode == 'unknown') {
        row.remove('suggestedTarget');
        row['projectSuggestions'] = [];
      }
      if (mode == 'inferred') {
        for (final p in row['projectSuggestions'] as List) {
          p['source'] = 'inferred';
        }
      }
      files['90_system/review/index.json'] = jsonEncode(root);
      final a = MemoryUIAccess();
      a.current = VaultSnapshot(files);
      final c = HubController(a, sampleLoader: () async => files);
      addTearDown(c.dispose);
      await c.useSample();
      final item = c.review!.pending.single;
      await t.pumpWidget(
        MaterialApp(
          home: ReviewDetail(
            controller: c,
            id: item.id,
            identity: c.location!.identity,
          ),
        ),
      );
      await t.pumpAndSettle();
      final approve = t.widget<FilledButton>(
        find.byKey(const Key('review-approve')),
      );
      final place = t.widget<HubSelect<String?>>(
        find.byKey(const Key('review-target')),
      );
      expect(place.value, mode == 'unknown' ? isNull : 'example');
      expect(approve.onPressed == null, mode == 'unknown');
      expect(
        find.byKey(const Key('review-place-first')),
        mode == 'unknown' ? findsOneWidget : findsNothing,
      );
      // AIが推測しただけの場所には、そのことを添える。
      expect(place.options.map((o) => o.label), [
        mode == 'inferred' ? '対象の例（AIの推測）' : '対象の例',
        'すべてのメモ',
      ]);
      expect(a.writes, 0);
      if (mode == 'unknown') {
        // 外すだけなら、使う場所を選ばなくてよい。
        await t.ensureVisible(find.byKey(const Key('review-reject')));
        await t.tap(find.byKey(const Key('review-reject')));
        await t.pumpAndSettle();
        expect(
          parseMarkdown(a.requests.values.single).meta['operation'],
          'knowledge-reject',
        );
      }
    });
  }
}
