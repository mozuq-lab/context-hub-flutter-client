import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'project_work_fixture.dart';
import 'work_activation_test.dart' show declare, open;

Finder _key(String name) => find.byKey(Key(name));

void main() {
  for (final (platform, size) in [
    (TargetPlatform.android, const Size(320, 820)),
    (TargetPlatform.macOS, const Size(960, 900)),
    (TargetPlatform.macOS, const Size(1360, 980)),
  ]) {
    final narrow = platform == TargetPlatform.android;
    testWidgets('利用開始後に今日と次の一手を分け、5画面を行き来できる ${size.width}', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      if (narrow) {
        t.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      }
      final access = SeedAccess(projectWorkFixture());
      declare(access);
      final c = await open(access);
      await c.enableWork();
      await t.pumpWidget(ContextHubApp(controller: c));
      await t.pumpAndSettle();

      void checkMenu() {
        for (final target in [
          'home',
          'review',
          'projects',
          'recent',
          if (!narrow) 'next',
        ]) {
          expect(_key('nav-$target'), findsOneWidget, reason: target);
        }
        expect(_key('tab-bar'), narrow ? findsOneWidget : findsNothing);
        expect(find.text('本人の一覧'), findsNothing);
        expect(_key('work-enable'), findsNothing);
        expect(t.takeException(), isNull);
      }

      void checkHome() {
        checkMenu();
        expect(topTitle(t), '今日');
        expect(_key('work-choose-today'), findsOneWidget);
        expect(find.text('案内図を印刷する'), findsOneWidget);
        expect(find.textContaining('今日が期日'), findsOneWidget);
        expect(_key('work-history'), findsNothing);
        expect(find.text('案内板を設置する'), findsNothing);
      }

      checkHome();
      await openPage(t, 'next');
      checkMenu();
      expect(topTitle(t), '次の一手');
      expect(_key('work-choose-today'), findsNothing);
      expect(find.text('案内図を印刷する'), findsOneWidget);
      expect(find.text('案内板を設置する'), findsNothing);
      for (final page in ['review', 'recent', 'projects']) {
        await openPage(t, page);
        checkMenu();
      }
      await openPage(t, 'home');
      checkHome();
      await tapShown(t, _key('work-choose-today'));
      expect(topTitle(t), '次の一手');
      await openPage(t, 'home');
      checkHome();
      await openPage(t, 'next');
      declare(access, 'paused', 3);
      await c.reload();
      await t.pumpAndSettle();
      expect(find.text('一覧の切り替え'), findsOneWidget);
      expect(_key('work-enable'), findsNothing);
      expect(c.work.view.can('create'), isFalse);
      expect(t.takeException(), isNull);
      declare(access, 'active', 4);
      await c.reload();
      await t.pumpAndSettle();
      expect(_key('work-enable'), findsOneWidget);
      expect(c.work.view.can('create'), isFalse);
      await c.enableWork();
      await t.pumpAndSettle();
      checkMenu();
      expect(topTitle(t), '次の一手');
      expect(access.requests, isEmpty);
    }, variant: TargetPlatformVariant.only(platform));
  }
}
