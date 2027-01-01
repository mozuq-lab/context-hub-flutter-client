import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/work_trial.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'next_access.dart';
import 'work_fixture.dart';

void main() {
  for (final width in [320.0, 1200.0]) {
    testWidgets('比較は本人が選んだときだけ開き、更新中も直前の内容を読める $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 820);
      addTearDown(t.view.reset);
      final a = SeedAccess(workFixture()),
          c = HubController(a, sampleLoader: () async => {});
      addTearDown(c.dispose);
      await c.activate(const VaultLocation('trial', '見本'));
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => openWorkTrial(ctx, c),
                child: const Text('開く'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('開く'));
      await t.pumpAndSettle();
      expect(find.text('一時Vaultで試す'), findsOneWidget);
      expect(a.requests, isEmpty);
      await t.tap(find.text('一時Vaultで試す'));
      await t.pumpAndSettle();
      expect(find.textContaining('やること 1'), findsOneWidget);
      a.files.remove('90_system/work/current.json');
      await t.tap(find.byTooltip('表示を更新'));
      await t.pumpAndSettle();
      expect(find.textContaining('更新中'), findsWidgets);
      expect(find.textContaining('やること 1'), findsOneWidget);
      expect(a.requests, isEmpty);
      await t.tap(find.byType(CloseButton));
      await t.pumpAndSettle();
      expect(find.text('開く'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
