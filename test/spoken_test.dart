import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/models.dart' show hubToday;
import 'package:context_hub_client/ui/hub/screen_head.dart' show monthDay;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, startConfirm;
import 'confirm_vault.dart';
import 'nav_helpers.dart';
import 'next_access.dart' show press;

/// 読み上げで、見出し・文・入力欄・ボタンが、1つずつ別の部品になっていることと、同じ言葉のボタンが、どの項目のものかまで読まれ
/// ることを確かめる。

/// 読み上げの部品を、読む順に集める（画面の外にあるものは除く）。
List<SemanticsNode> _parts() {
  final found = <SemanticsNode>[];
  void visit(SemanticsNode node) {
    if (node.getSemanticsData().flagsCollection.isHidden) return;
    found.add(node);
    for (final child in node.debugListChildrenInOrder(
      DebugSemanticsDumpOrder.traversalOrder,
    )) {
      visit(child);
    }
  }

  for (final view in RendererBinding.instance.renderViews) {
    visit(view.owner!.semanticsOwner!.rootSemanticsNode!);
  }
  return found;
}

List<String> _labels(bool Function(SemanticsFlags) test) => [
  for (final node in _parts())
    if (test(node.getSemanticsData().flagsCollection)) node.label,
];

void main() {
  final both = TargetPlatformVariant({
    TargetPlatform.macOS,
    TargetPlatform.android,
  });

  for (final size in [const Size(1280, 2400), const Size(390, 2400)]) {
    testWidgets('「今日」では、見出しと文と入力欄を分けて読む（幅${size.width.round()}）', (t) async {
      final semantics = t.ensureSemantics();
      await startConfirm(t, size: size);
      await openPage(t, 'home');
      await settleRows(t);
      final headers = _labels((f) => f.isHeader);
      expect(headers, contains('今日やること'));
      expect(headers, contains('ひとつだけ確認'));
      // 日付も、見出しとして選べる。
      expect(
        headers.where((l) => l.startsWith(monthDay(hubToday()))),
        hasLength(1),
      );
      // 見出しに、下の文やボタンが混ざらない。
      expect(headers.where((l) => l.contains('\n')), isEmpty);
      expect(_labels((f) => f.isTextField), ['今日やることを足す']);
      semantics.dispose();
    }, variant: both);
  }

  testWidgets('同じ言葉のボタンは、どの項目のものかまで読む', (t) async {
    final semantics = t.ensureSemantics();
    await startConfirm(t, size: const Size(1280, 2400));
    // どのボタンの名前も、同じ画面の中で重ならない。
    Future<void> check(String where, List<Pattern> names) async {
      // 同じメモが2か所に出るのは、同じところを開くボタンなので数えない。
      final buttons = _labels((f) => f.isButton)
          .where((l) => l.isNotEmpty && !l.contains('もとのメモ'));
      final twice = {
        for (final label in buttons)
          if (buttons.where((l) => l == label).length > 1) label,
      };
      expect(twice, isEmpty, reason: '$where: 名前が同じボタン');
      for (final name in names) {
        expect(
          buttons.where((l) => l.startsWith(name)),
          isNotEmpty,
          reason: '$where: $name（$buttons）',
        );
      }
    }

    await openPage(t, 'home');
    await settleRows(t);
    await check('今日', ['今日やる: ', '完了にする: ']);
    await press(t, at('today-pick'));
    await settleRows(t);
    final parts = [for (final node in _parts()) node.label];
    expect(parts, containsAllInOrder(['今日やることを選ぶ', '0件', 'まだ選んでいません。']));
    for (final group in confirmVaultGroups) {
      await openPage(t, 'review');
      await settleRows(t);
      await press(t, at('confirm-group-${group.name}'));
      await settleRows(t);
      await check(group.title, switch (group) {
        ConfirmGroup.done => ['片付いた: ', 'まだ: '],
        ConfirmGroup.policy => ['使う場所: 短い説明を好む', 'くわしく: 短い説明を好む'],
        _ => [],
      });
    }
    semantics.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
