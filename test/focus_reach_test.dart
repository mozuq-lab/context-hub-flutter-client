import 'package:context_hub_client/ui/look/focus_block.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart' show at, startConfirm;
import 'confirm_vault.dart';
import 'nav_helpers.dart';
import 'next_access.dart' show press;

/// どの画面でも、Tabだけで、どの区画にも止まれ、どこからでも出られることを確かめる。
///
/// 区画（[FocusBlock]）はTabで1回だけ止まり、中は矢印で動く。区画の中に別のまとまりを入れると、外から着けなくなったり、中から
/// 出られなくなったりするので、見本のVaultで開ける画面を1つずつ、ひと回りする。

/// 止まれるところ[node]の、いちばん外の区画。区画の外にあるものは、それ自身を1つと数える。
Element _part(FocusNode node) {
  var part = node.context! as Element;
  node.context!.visitAncestorElements((e) {
    if (e.widget case FocusBlock(whole: true)) part = e;
    return true;
  });
  return part;
}

/// 画面にある区画（と、区画の外の止まれるところ）。
Set<Element> _parts() => {
  for (final node in FocusManager.instance.rootScope.traversalDescendants)
    if (node is! FocusScopeNode && (node.context?.mounted ?? false))
      _part(node),
};

/// 失敗したときに、どこのことかが分かる名前。
String _name(Element part) {
  final keys = <String>[];
  void take(Element e) {
    if (e.widget.key case ValueKey<String>(:final value)) keys.add(value);
  }

  void inside(Element e) {
    if (keys.length > 3) return;
    take(e);
    e.visitChildren(inside);
  }

  inside(part);
  return '${part.widget.runtimeType}(${keys.join(', ')})';
}

/// 止まれるところ[node]の名前（すぐ外の鍵）。
String _at(FocusNode node) {
  final keys = <String>[];
  node.context!.visitAncestorElements((e) {
    if (e.widget.key case ValueKey<String>(:final value)) keys.add(value);
    return keys.length < 3;
  });
  return '${keys.join(' < ')} ${node.rect}';
}

/// Tab（[back]ならShift+Tab）を1回押し、止まったところを返す。
Future<FocusNode> _tab(WidgetTester tester, {bool back = false}) async {
  if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
  expect(tester.takeException(), isNull);
  return FocusManager.instance.primaryFocus!;
}

/// Tabでひと回りして、止まった区画を集める。
Future<Set<Element>> _round(WidgetTester tester, {bool back = false}) async {
  final seen = <Element>{};
  Object? first;
  for (var i = 0; i < 80; i++) {
    final now = await _tab(tester, back: back);
    if (now == first) break;
    first ??= now;
    seen.add(_part(now));
  }
  return seen;
}

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<void> check(WidgetTester tester, String where) async {
    for (final back in [false, true]) {
      final parts = _parts(), seen = await _round(tester, back: back);
      expect(parts, isNotEmpty, reason: where);
      expect(
        [
          for (final part in parts)
            if (!seen.contains(part)) _name(part),
        ],
        isEmpty,
        reason: '$where: ${back ? 'Shift+Tab' : 'Tab'}で止まれない区画',
      );
    }
    // 区画の中のどこに止まっていても、Tabで次の区画へ出て、Shift+Tabで元のところへ戻れる。
    for (final part in _parts().where((e) => e.widget is FocusBlock)) {
      final stops = [
        for (final node in FocusManager.instance.rootScope.traversalDescendants)
          if (node is! FocusScopeNode &&
              (node.context?.mounted ?? false) &&
              _part(node) == part)
            node,
      ];
      for (final (i, node) in stops.indexed) {
        node.requestFocus();
        await tester.pump();
        final reason = '$where: ${_name(part)}の${i + 1}つめ';
        final next = await _tab(tester);
        expect(_part(next), isNot(part), reason: reason);
        // 左の並びと画面の間を移るときは、移った先の、前に止まっていたところから続く。
        if (next.nearestScope != node.nearestScope) continue;
        final back = await _tab(tester, back: true);
        expect(
          back == node ? null : '${_at(back)} ← ${_at(node)}',
          isNull,
          reason: reason,
        );
      }
    }
  }

  testWidgets('主な画面では、Tabでどの区画にも止まれる', (t) async {
    await startConfirm(t, size: const Size(1280, 3000));
    for (final page in ['home', 'review', 'next', 'recent', 'projects']) {
      await openPage(t, page);
      await settleRows(t);
      await check(t, page);
    }
  }, variant: mac);

  testWidgets('今日の3つを選ぶ画面と、「確認」の種類の画面でも、Tabでどの区画にも止まれる', (t) async {
    await startConfirm(t, size: const Size(1280, 3000));
    for (final group in confirmVaultGroups) {
      await openPage(t, 'review');
      await settleRows(t);
      await press(t, at('confirm-group-${group.name}'));
      await settleRows(t);
      await check(t, group.title);
      await press(t, at('confirm-group-back'));
    }
    await openPage(t, 'home');
    await press(t, at('today-pick'));
    await settleRows(t);
    await check(t, '選ぶ画面');
  }, variant: mac);

  testWidgets('候補を選んでいる間は、一覧のどの行からも、Tab1回で下の帯へ着き、Shift+Tabで元の行へ戻る', (t) async {
    await startConfirm(t, size: const Size(1280, 3000));
    await press(t, at('confirm-group-candidate'));
    await settleRows(t);
    await focusOn(t, 'candidate-pick-start');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await settleRows(t);
    for (var i = 0; i < 3; i++) {
      final row = FocusManager.instance.primaryFocus!;
      expect(_at(row), contains('next-row-'));
      // 何も選んでいない間は、送るボタンは押せないので、その隣に着く。
      if (i > 0) await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(_at(await _tab(t)), contains('candidate-bar'));
      expect(await _tab(t, back: true), row);
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
    }
    await check(t, '候補を選ぶ間');
  }, variant: mac);

  testWidgets('低い窓でも、Tabで止まったところは、いつも見えるところにある', (t) async {
    const height = 480.0;
    await startConfirm(t, size: const Size(1280, height));
    var scrolled = 0;
    // 2周する。戻ったときの先頭は、上に隠れている。
    Future<void> rounds(String where) async {
      for (final back in [false, true]) {
        Object? first;
        for (var i = 0, times = 0; i < 80 && times < 2; i++) {
          final now = await _tab(t, back: back), at = now.rect;
          if (now == first) times++;
          first ??= now;
          if ((Scrollable.maybeOf(now.context!)?.position.pixels ?? 0) > 0) {
            scrolled++;
          }
          expect(
            at.top >= -.1 && at.bottom <= height + .1
                ? null
                : '${back ? 'Shift+Tab' : 'Tab'}で ${_at(now)}',
            isNull,
            reason: where,
          );
        }
      }
    }

    for (final page in ['home', 'next', 'projects']) {
      await openPage(t, page);
      await settleRows(t);
      await rounds(page);
    }
    expect(scrolled, greaterThan(20), reason: '一覧を送って確かめている');
    // マウスで下まで送った後に、左の並びからTabで入ったときも同じ。
    await openPage(t, 'next');
    await settleRows(t);
    FocusManager.instance.primaryFocus?.unfocus();
    await tapShown(t, find.byKey(const Key('nav-next')));
    await t.drag(at('part-add'), const Offset(0, -900));
    await t.pumpAndSettle();
    await rounds('送った後の「次の一手」');
  }, variant: mac);

  testWidgets('矢印で来た入力欄は、空なら矢印で出られ、書いているときは欄の中を動く', (t) async {
    await startConfirm(t, size: const Size(1280, 2000));
    Future<void> arrow(LogicalKeyboardKey key) async {
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
    }

    await openPage(t, 'next');
    await settleRows(t);
    final add = find.byKey(const Key('next-quick-add')),
        field = t.widget<TextField>(add);
    field.focusNode!.requestFocus();
    await t.pumpAndSettle();
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    await arrow(LogicalKeyboardKey.arrowDown);
    final below = FocusManager.instance.primaryFocus!;
    expect(below, isNot(field.focusNode));
    expect(below.rect.top, greaterThan(field.focusNode!.rect.bottom));
    await arrow(LogicalKeyboardKey.arrowUp);
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
    await arrow(LogicalKeyboardKey.arrowUp);
    expect(
      FocusManager.instance.primaryFocus!.rect.bottom,
      lessThan(field.focusNode!.rect.top),
    );
    // 書きかけがあれば、欄から出ない。
    field.focusNode!.requestFocus();
    await t.pumpAndSettle();
    await t.enterText(add, '書きかけ');
    await t.pumpAndSettle();
    await arrow(LogicalKeyboardKey.arrowUp);
    await arrow(LogicalKeyboardKey.arrowDown);
    expect(field.focusNode!.hasPrimaryFocus, isTrue);
  }, variant: mac);
}
