import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'project_work_fixture.dart';
import 'work_activation_test.dart' show declare, open;

final _history = find.byKey(const Key('work-history'));
final _filters = find.widgetWithText(ChoiceChip, '決定・変更');
final _report = find.byKey(const Key('work-history-$oldResolution'));

/// 左右の欄や中の横スクロールではなく、本文の一覧の縦位置。
ScrollPosition _position(WidgetTester t, String page) {
  final list = find.byWidgetPredicate(
    (w) =>
        w is ListView &&
        w.key is PageStorageKey<String> &&
        (w.key! as PageStorageKey<String>).value.endsWith(':$page'),
  );
  expect(list, findsOneWidget);
  final scroll = find
      .descendant(of: list, matching: find.byType(Scrollable))
      .first;
  return t.state<ScrollableState>(scroll).position;
}

Future<void> _go(WidgetTester t, HubController c, String project) async {
  c.openPage('project:$project');
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
  expect(_position(t, 'project:$project').pixels, 0);
  expect(_history, findsOneWidget);
  expect(_filters, findsNothing);
}

Future<void> _back(WidgetTester t) async {
  await t.tap(find.byKey(const Key('page-back')));
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<double> _scroll(WidgetTester t, String page) async {
  final position = _position(t, page);
  expect(position.maxScrollExtent, greaterThan(0));
  position.jumpTo(position.maxScrollExtent);
  await t.pumpAndSettle();
  expect(position.pixels, greaterThan(0));
  return position.pixels;
}

void main() {
  for (final home in [false, true]) {
    for (final expand in [true, false]) {
      final place = home ? '今日' : 'プロジェクト';
      final operation = expand ? '履歴を開いた' : 'スクロールした';
      testWidgets('$placeで$operation後に別のプロジェクトと往復しても開閉と位置を保つ', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = home && !expand
            ? const Size(640, 500)
            : Size(1280, expand ? 1600 : 620);
        addTearDown(t.view.reset);
        final access = SeedAccess(projectWorkFixture());
        declare(access);
        final c = await open(access);
        await c.enableWork();
        expect(c.workActive, isTrue);
        await t.pumpWidget(ContextHubApp(controller: c));
        await t.pumpAndSettle();
        if (!home) {
          await _go(t, c, 'gallery');
        } else if (expand) {
          await tapShown(t, find.byKey(const Key('work-project-gallery')));
          expect(_history, findsOneWidget);
          expect(_filters, findsNothing);
        }
        final page = home && !expand ? 'work-home' : 'project:gallery';
        if (expand) {
          await tapShown(t, _history);
          expect(_report, findsOneWidget);
          expect(_filters, findsOneWidget);
        }
        final offset = expand
            ? _position(t, page).pixels
            : await _scroll(t, page);
        await _go(t, c, 'context-hub');
        if (!expand) {
          // 一方の履歴を開いても、戻った先まで開かない。
          await tapShown(t, _history);
          expect(_filters, findsOneWidget);
          // 戻るボタンは本文の先頭にある。
          _position(t, 'project:context-hub').jumpTo(0);
          await t.pumpAndSettle();
        }
        await _back(t);
        expect(_position(t, page).pixels, closeTo(offset, 0.5));
        expect(_report, expand ? findsOneWidget : findsNothing);
        expect(_filters, expand ? findsOneWidget : findsNothing);
        if (home && expand) {
          await _back(t);
          expect(_position(t, 'work-home').pixels, 0);
        }
        expect(access.requests, isEmpty);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }
  testWidgets('反映待ちの依頼を一件だけ開き、詳細から戻っても他の依頼まで開かない', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 1200);
    addTearDown(t.view.reset);
    final access = SeedAccess(projectWorkFixture());
    declare(access);
    final c = await open(access);
    await c.enableWork();
    for (final text in ['展示台をどこに置く？', '会場は何時に開く？']) {
      await c.sendWork({
        'action': 'create',
        'kind': 'question',
        'text': text,
        'project_id': null,
      }, c.work.view.generation!);
    }
    final pending = c.work.pending;
    expect(pending, hasLength(2));
    Finder tile(int i) =>
        find.byKey(PageStorageKey(('work-pending', pending[i].id)));
    Finder body(int i) =>
        find.descendant(of: tile(i), matching: find.byType(SelectableText));
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    expect(body(0), findsNothing);
    expect(body(1), findsNothing);
    await tapShown(t, tile(0));
    expect(body(0), findsWidgets);
    expect(body(1), findsNothing);
    await tapShown(t, find.byKey(const Key('work-project-gallery')));
    expect(_history, findsOneWidget);
    await _back(t);
    expect(tile(1), findsOneWidget);
    expect(body(0), findsWidgets);
    expect(body(1), findsNothing);
    expect(access.requests, hasLength(2));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('記録の札を横に送って戻っても、本文の縦位置に混ざらない', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 720);
    addTearDown(t.view.reset);
    final access = SeedAccess(projectWorkFixture());
    declare(access);
    final c = await open(access);
    await c.enableWork();
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await openPage(t, 'recent');
    ScrollPosition chips() => t
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const Key('search-kinds')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(chips().maxScrollExtent, greaterThan(0));
    chips().jumpTo(chips().maxScrollExtent);
    await t.pumpAndSettle();
    final offset = chips().pixels;
    expect(offset, greaterThan(0));
    expect(_position(t, 'recent').pixels, 0);
    c.openPage('project:gallery');
    await t.pumpAndSettle();
    await _back(t);
    expect(_position(t, 'recent').pixels, 0);
    expect(chips().pixels, closeTo(offset, 0.5));
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
