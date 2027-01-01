import 'dart:convert';

import 'package:context_hub_client/core/confirm_list.dart' show ConfirmGroup;
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/next_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show answer, at, phone, startConfirm, text;
import 'confirm_vault.dart';
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

import 'package:context_hub_client/core/record_list.dart';

import 'shortcuts_test.dart' as keys show press;
import 'today_page_test.dart' show back, startToday;

/// 画面の中で開いているところ（「確認」の種類の画面・「今日やること」を選ぶ画面など）と、ほかの画面との行き来。
/// 画面どうしの道のりは`shell_navigation_test.dart`が確かめる。

HubViewState _hub(WidgetTester tester) =>
    tester.state<HubViewState>(find.byType(HubView));

/// まん中の列が、どこまで送られているか。
double _offset(WidgetTester tester) => tester
    .state<ScrollableState>(
      find
          .descendant(
            of: find.byType(HubView),
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first,
    )
    .position
    .pixels;

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

/// 自分のやることの1つに、手間の目安を付ける。
Map<String, String> _withEffort(Map<String, String> files) {
  const path = '90_system/now-items/context-hub.json';
  final list = jsonDecode(files[path]!) as Map<String, dynamic>,
      own = [
        for (final item in list['items'] as List<dynamic>)
          if (item case {'action': Map()}) item as Map<String, dynamic>,
      ];
  own.first['effort'] = 'quick';
  return {...files, path: jsonEncode(list)};
}

void main() {
  group('主な画面をもう一度選ぶと、中で開いているところを閉じて先頭から見せる', () {
    for (final size in [const Size(1280, 700), phone]) {
      testWidgets('「確認」の種類の画面（${size.width.toInt()}幅）', (t) async {
        await startConfirm(t, size: size);
        if (size == phone) await press(t, at('confirm-list-open'));
        await press(t, at('confirm-group-policy'));
        await settleRows(t);
        expect(at('confirm-group-title'), findsOneWidget);
        await openPage(t, 'review');
        expect(at('confirm-group-title'), findsNothing);
        expect(at('confirm-card'), findsOneWidget);
        expect(_offset(t), 0);
      });
    }

    testWidgets('「今日やること」を選ぶ画面', (t) async {
      await startToday(t);
      await press(t, at('today-pick'));
      expect(at('pick-count'), findsOneWidget);
      await openPage(t, 'home');
      expect(at('pick-count'), findsNothing);
      expect(at('today'), findsOneWidget);
    });

    testWidgets('キーで選んでも同じ', (t) async {
      await startConfirm(t);
      await press(t, at('confirm-group-stall'));
      await keys.press(t, LogicalKeyboardKey.digit2);
      expect(at('confirm-group-title'), findsNothing);
      expect(at('confirm-card'), findsOneWidget);
    }, variant: _mac);
  });

  testWidgets('「失敗」を押すと、種類の画面を開いていても、あとに回した失敗を先頭に出す', (t) async {
    await startConfirm(t);
    expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
    await answer(t, 'later');
    expect(text(t, 'confirm-kind'), 'バックアップ');
    await press(t, at('confirm-group-policy'));
    await press(t, at('nav-failures'));
    await settleRows(t);
    expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');

    // ほかの画面と、反映待ちの面からも。
    await answer(t, 'later');
    await openPage(t, 'recent');
    await press(t, at('nav-failures'));
    await settleRows(t);
    expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');
    await answer(t, 'later');
    await press(t, at('nav-sync'));
    await press(t, at('sync-review'));
    await settleRows(t);
    expect(text(t, 'confirm-kind'), 'AIが読めなかったメモ');

    // 左の並びから開いたときは、あとに回したままにする。
    await answer(t, 'later');
    await openPage(t, 'review');
    expect(text(t, 'confirm-kind'), 'バックアップ');
  });

  testWidgets('種類の画面からほかの画面を開いて戻ると、同じ種類の、送ったところに戻る', (t) async {
    await startConfirm(t, size: const Size(1280, 500));
    await press(t, at('confirm-group-open'));
    await settleRows(t);
    await t.drag(at('confirm-group-title'), const Offset(0, -200));
    await t.pumpAndSettle();
    final offset = _offset(t);
    expect(offset, greaterThan(100));

    await press(t, at('project-garden'));
    expect(topTitle(t), 'プロジェクト');
    await press(t, at('page-back'));
    await settleRows(t);
    expect(_hub(t).confirmGroup, ConfirmGroup.open);
    expect(_offset(t), offset);

    // 設定を開くと画面を作り直すが、それでも戻る。
    await press(t, at('nav-look'));
    await press(t, at('nav-settings'));
    expect(find.byType(HubView), findsNothing);
    await press(t, at('page-back'));
    await settleRows(t);
    expect(_hub(t).confirmGroup, ConfirmGroup.open);
    expect(_offset(t), offset);

    // 種類の画面を閉じれば、「確認」の、開いた行が見えるところへ。
    await showInNext(t, at('confirm-group-back'), up: true);
    await press(t, at('confirm-group-back'));
    expect(topTitle(t), '確認');
    expect(at('confirm-group-title'), findsNothing);
    expect(at('confirm-group-open').hitTestable(), findsOneWidget);
  });

  testWidgets('今日やることを選ぶ画面で設定を開いて戻ると、選んでいるところに戻る', (t) async {
    await startToday(t);
    await press(t, at('today-pick'));
    await press(t, at('nav-look'));
    await press(t, at('nav-settings'));
    await press(t, at('page-back'));
    expect(at('pick-count'), findsOneWidget);
    await press(t, at('pick-done'));
    expect(at('today'), findsOneWidget);
  });

  testWidgets('狭い画面で「次の一手を見る」から戻ると、「今日」ではなく、押した種類の画面に戻る', (t) async {
    await startConfirm(t, size: phone);
    await press(t, at('confirm-list-open'));
    await press(t, at('confirm-group-stall'));
    await settleRows(t);
    await press(t, at('stall-next-garden'));
    expect(topTitle(t), '次の一手');
    await back(t);
    expect(topTitle(t), '確認');
    expect(_hub(t).confirmGroup, ConfirmGroup.stall);
    // その先は、いつもどおり1つずつ戻る（種類の画面 → 一覧 → カード → 「今日」）。
    await back(t);
    expect(at('confirm-groups'), findsOneWidget);
    await back(t);
    expect(at('confirm-card'), findsOneWidget);
    await back(t);
    expect(topTitle(t), '今日');
  });

  testWidgets('直接開いた画面から、さらに別の画面を直接開いても、「戻る」は1つずつ戻る', (t) async {
    await startConfirm(t, size: phone);
    await press(t, at('confirm-list-open'));
    await press(t, at('confirm-group-stall'));
    await settleRows(t);
    await press(t, at('stall-next-garden'));
    await openCandidates(t);
    expect(_hub(t).confirmGroup, ConfirmGroup.candidate);
    // 途中で下位の画面を通っても、同じように戻る。
    await openDirect(t, 'project:garden');
    await back(t);
    expect(_hub(t).confirmGroup, ConfirmGroup.candidate);
    await back(t);
    expect(topTitle(t), '次の一手');
    await back(t);
    expect(topTitle(t), '確認');
    expect(_hub(t).confirmGroup, ConfirmGroup.stall);

    // 下のタブから開いたときは、直接開いた画面へは戻さず、いつもどおり「今日」へ戻る。
    await press(t, at('stall-next-garden'));
    await openPage(t, 'recent');
    await back(t);
    expect(topTitle(t), '今日');
  });

  testWidgets('「次の一手」の絞り込みは、目当てのまとまりを見せに来たときは外し、設定を開いて戻ったときは残す', (t) async {
    await startConfirm(t, files: _withEffort(confirmVault()));
    await openPage(t, 'next');
    await showInNext(t, at('effort-filter-quick'));
    await t.tap(at('effort-filter-quick'));
    await settleRows(t);
    final shown = _hub(t).nextListNow().rows.length;
    expect(at('next-stale-garden'), findsNothing);
    await press(t, at('nav-look'));
    await press(t, at('nav-settings'));
    expect(find.byType(HubView), findsNothing);
    await press(t, at('page-back'));
    expect(topTitle(t), '次の一手');
    expect(_hub(t).narrowing.effort, 'quick');
    expect(_hub(t).nextListNow().rows, hasLength(shown));

    // 絞り込んだままだと、止まっているプロジェクトのまとまりが0件になる。
    await openPage(t, 'review');
    await press(t, at('confirm-group-stall'));
    await settleRows(t);
    await press(t, at('stall-next-garden'));
    await settleRows(t);
    expect(topTitle(t), '次の一手');
    expect(_hub(t).narrowing.effort, isNull);
    expect(at('next-stale-garden').hitTestable(), findsOneWidget);
  });

  testWidgets('広い画面のAndroidでは、「戻る」で右の欄を閉じてから、画面を1つずつ戻る', (t) async {
    const seeds = [Seed('会場の見積もりを頼む'), Seed('参加者の名簿を作る')];
    final tag = seedTag(seeds, 0);
    await startToday(t, seeds: seeds);
    await press(t, at('today-offer-$tag'));
    await settleRows(t);
    await openRow(t, at('today-row-$tag'));
    expect(at('pane-close'), findsOneWidget);
    await back(t);
    expect(at('pane-close'), findsNothing);
    expect(at('today'), findsOneWidget);

    // 画面の中で開いたところでも、右の欄が先。
    await openPage(t, 'next');
    await openNextRow(t, tag);
    expect(at('pane-close'), findsOneWidget);
    await back(t);
    expect(at('pane-close'), findsNothing);
    expect(topTitle(t), '次の一手');
    await back(t);
    expect(topTitle(t), '今日');
  });

  testWidgets('「次の一手」から開いた候補の画面は、途中で設定を開いても、「次の一手」へ戻る', (t) async {
    await startConfirm(t);
    await openPage(t, 'next');
    await openCandidates(t);
    expect(_hub(t).confirmGroup, ConfirmGroup.candidate);
    expect(find.byTooltip('戻る'), findsOneWidget);
    expect(find.byTooltip('確認に戻る'), findsNothing);
    await press(t, at('nav-look'));
    await press(t, at('nav-settings'));
    await press(t, at('page-back'));
    expect(_hub(t).confirmGroup, ConfirmGroup.candidate);
    await press(t, at('confirm-group-back'));
    expect(topTitle(t), '次の一手');

    // 「確認」の中から開いたときは、「確認」へ戻る。
    await openPage(t, 'review');
    await press(t, at('confirm-group-candidate'));
    expect(find.byTooltip('確認に戻る'), findsOneWidget);
    await press(t, at('confirm-group-back'));
    expect(at('confirm-card'), findsOneWidget);
  });

  testWidgets('キーで開いて閉じると、開いた行に止まる', (t) async {
    await startConfirm(t);
    Future<void> key(LogicalKeyboardKey key) async {
      await t.sendKeyEvent(key);
      await settleRows(t);
    }

    bool held(String name) => Focus.of(
      t.element(
        find.descendant(of: at(name), matching: find.byType(DecoratedBox)).last,
      ),
    ).hasPrimaryFocus;
    // 種類の一覧まで進み、2つ目を開く。
    for (var i = 0; i < 40 && !held('confirm-group-done'); i++) {
      await key(LogicalKeyboardKey.tab);
    }
    await key(LogicalKeyboardKey.arrowDown);
    expect(held('confirm-group-stall'), isTrue);
    await key(LogicalKeyboardKey.enter);
    expect(_hub(t).confirmGroup, ConfirmGroup.stall);
    await key(LogicalKeyboardKey.tab);
    await key(LogicalKeyboardKey.escape);
    expect(_hub(t).confirmGroup, isNull);
    expect(held('confirm-group-stall'), isTrue);
  }, variant: _mac);

  testWidgets('検索で語を書いて設定を開いても、戻ると同じ条件が残る', (t) async {
    await startConfirm(t);
    await openPage(t, 'search');
    await t.enterText(at('search-query'), '見積もり');
    await t.pumpAndSettle();
    await press(t, at('search-kind-memo'));
    await press(t, at('nav-look'));
    await press(t, at('nav-settings'));
    await press(t, at('page-back'));
    expect(t.widget<TextField>(at('search-query')).controller!.text, '見積もり');
    expect(_hub(t).find, const RecordQuery(words: '見積もり', tab: RecordTab.memo));
  });

  testWidgets('ほかの画面から条件を付けて開いた「記録」では、足した語を先に外してから、開いた画面へ戻る', (t) async {
    const came = RecordQuery(project: confirmProject);
    await startConfirm(t);
    await openDirect(t, 'project:$confirmProject');
    await press(t, at('project-memos-all'));
    expect(topTitle(t), '記録');
    expect(_hub(t).find, came);
    expect(at('page-back'), findsOneWidget);
    Future<void> escape() async {
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
    }

    await t.enterText(at('search-query'), '見積もり');
    await t.pumpAndSettle();
    // 欄から離れ、足した語を外し、開いた画面へ戻る。
    await escape();
    expect(_hub(t).find, came.put(words: '見積もり'));
    await escape();
    expect(_hub(t).find, came);
    expect(t.widget<TextField>(at('search-query')).controller!.text, isEmpty);
    await escape();
    expect(at('project-title'), findsOneWidget);
    // 条件を全部外したときは、外す前には戻さず、開いた画面へ戻る。
    await press(t, at('project-memos-all'));
    await press(t, at('search-on-project'));
    expect(_hub(t).find.active, isFalse);
    await escape();
    expect(at('project-title'), findsOneWidget);

    // 左の並びから開いた「記録」には、戻る印を付けない。
    await openPage(t, 'recent');
    expect(at('page-back'), findsNothing);
  }, variant: _mac);

  testWidgets('Vaultを切り替えたら、前のVaultで開いていたところへは戻らない', (t) async {
    final (c, _) = await startConfirm(t);
    await press(t, at('confirm-group-stall'));
    await press(t, at('project-garden'));
    await press(t, at('nav-look'));
    await press(t, at('nav-settings'));
    await c.activate(const VaultLocation('other', '別のVault'));
    await t.pumpAndSettle();
    await press(t, at('page-back'));
    expect(topTitle(t), '今日');
  });
}
