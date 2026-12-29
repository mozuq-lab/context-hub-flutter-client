import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

String _day(int days) => addScheduleDays(hubToday(), days);

final _seeds = [
  Seed('会場の見積もりを頼む', marks: dueMark(_day(1))),
  const Seed('次の会の議題を決める', day: 2),
  const Seed('掲示の文面を決める', day: 3),
];

/// 大きい画面で「次の一手」を開いてから、[size]の画面と、端の余白[pad]（切り欠き・状態の帯・動作の帯）に変える。
Future<(HubController, SeedAccess)> _open(
  WidgetTester tester,
  Size size, {
  FakeViewPadding? pad,
  double scale = 1,
}) async {
  final opened = await startNext(tester, _seeds);
  tester.view.physicalSize = size;
  if (pad != null) {
    tester.view.padding = pad;
    tester.view.viewPadding = pad;
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
  }
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpAndSettle();
  return opened;
}

/// 画面の幅・切り欠き・キーボードで、操作や文が隠れたり縮んだりしないことを確かめる。
void main() {
  group('横向きのスマートフォンの切り欠き', () {
    const size = Size(915, 412);

    testWidgets('左にあれば、印だけの並びを内側へ寄せ、押せる範囲は縮めない', (tester) async {
      await _open(
        tester,
        size,
        pad: const FakeViewPadding(left: 48, top: 24, bottom: 24),
      );
      final list = tester.getRect(find.byKey(const Key('next-section')));
      for (final key in ['nav-more', 'nav-search', 'new-memo', 'nav-next']) {
        final rect = tester.getRect(find.byKey(Key(key)));
        expect(rect.size, const Size(48, 48), reason: key);
        expect(rect.left, greaterThanOrEqualTo(48), reason: key);
        expect(rect.right, lessThanOrEqualTo(list.left), reason: key);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('右にあれば、右の欄の地は端まで伸ばし、中身だけを内側へ寄せる', (tester) async {
      await _open(tester, size, pad: const FakeViewPadding(right: 48, top: 24));
      await openNextRow(tester, seedTag(_seeds, 0));
      final pane = find.byKey(const Key('next-pane'));
      expect(tester.getRect(pane).right, 915);
      for (final key in ['pane-close', 'pane-done', 'pane-due']) {
        expect(
          tester
              .getRect(
                find.descendant(of: pane, matching: find.byKey(Key(key))),
              )
              .right,
          lessThanOrEqualTo(915 - 48),
          reason: key,
        );
      }
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('低い画面の印だけの並びは、選んだ画面の印が見えるところまで送り、反映の様子にも届く', (tester) async {
    final (c, _) = await _open(tester, const Size(915, 360));
    Rect shown(String key) => tester.getRect(find.byKey(Key(key)));
    // 印は360の高さに入りきらず、流れる。
    expect(
      Scrollable.of(tester.element(find.byKey(const Key('nav-recent'))))
          .position
          .maxScrollExtent,
      greaterThan(0),
    );
    for (final page in ['recent', 'home', 'review', 'settings', 'next']) {
      c.openPage(page);
      await tester.pumpAndSettle();
      final rect = shown('nav-$page');
      expect(rect.top, greaterThanOrEqualTo(0), reason: page);
      expect(rect.bottom, lessThanOrEqualTo(360), reason: page);
    }
    // メニューの中の画面を開いている間は、メニューの印を選んだことにする。
    c.openPage('ideas');
    await tester.pumpAndSettle();
    expect(shown('nav-more').top, greaterThanOrEqualTo(0));
    // 反映の様子は流さずに下へ残すので、どの画面を開いていても、送らずに見えて押せる。
    final sync = find.byKey(const Key('nav-sync'));
    for (final page in ['home', 'next', 'settings', 'ideas']) {
      c.openPage(page);
      await tester.pumpAndSettle();
      expect(sync.hitTestable(), findsOne, reason: page);
      expect(shown('nav-sync').bottom, lessThanOrEqualTo(360), reason: page);
    }
    await openIntake(tester);
    expect(topTitle(tester), '保存と反映');
    expect(sync.hitTestable(), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部が入る高さの印だけの並びは、設定・反映の様子・見た目の順に下へ並べ、流さない', (tester) async {
    await _open(tester, const Size(915, 700));
    double at(String key) => tester.getCenter(find.byKey(Key(key))).dy;
    expect(
      Scrollable.of(tester.element(find.byKey(const Key('nav-recent'))))
          .position
          .maxScrollExtent,
      0,
    );
    expect(at('nav-recent'), lessThan(at('nav-settings')));
    expect(at('nav-settings'), lessThan(at('nav-sync')));
    expect(at('nav-sync'), lessThan(at('nav-look')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('札が次の行へ折り返しても、「…」だけを次の行に残さない', (tester) async {
    await startNext(tester, [
      const Seed('席の札を書く', marks: {'effort': 'quick'}),
      const Seed(
        '席の並べ方を決める',
        marks: {
          'effort': 'hour',
          'contexts': ['家', '外出先'],
        },
      ),
    ]);
    final more = find.byKey(const Key('next-filters-more')),
        last = find.byKey(const Key('context-filter-tag-外出先')),
        first = find.byKey(const Key('effort-filter-all'));
    final wrapped = <double>{};
    for (var width = 820.0; width <= 1280; width += 10) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(more).dy,
        moreOrLessEquals(tester.getCenter(last).dy, epsilon: 1),
        reason: '$width',
      );
      if (tester.getCenter(last).dy > tester.getCenter(first).dy + 1) {
        wrapped.add(width);
      }
    }
    // 折り返す幅と、1行に収まる幅の両方を通っている。
    expect(wrapped, isNotEmpty);
    expect(wrapped, isNot(contains(1280)));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('狭い画面で文字を打っている間は、右下の「メモを追加」が欄を覆わないよう隠す', (tester) async {
    await _open(tester, const Size(390, 844));
    final memo = find.byKey(const Key('new-memo')),
        field = find.byKey(const Key('next-quick-add'));
    expect(memo.hitTestable(), findsOne);
    await tester.tap(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(field, '取引先に電話して、見積もりの期限を確かめる');
    await tester.pumpAndSettle();
    expect(memo, findsNothing);
    expect(field.hitTestable(), findsOne);
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(844 - 336));
    // 打ち終わってキーボードを閉じると戻り、書きかけも残る。
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(memo.hitTestable(), findsOne);
    expect(tester.widget<TextField>(field).controller!.text, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  group('狭い画面の上の帯', () {
    /// 帯の題名が、切れずに出ているか。
    bool whole(WidgetTester tester) {
      final bar = find.byType(AppBar).last,
          text = tester.renderObject<RenderParagraph>(
            find
                .descendant(
                  of: find.descendant(
                    of: bar,
                    matching: find.text(topTitle(tester)),
                  ),
                  matching: find.byType(RichText),
                )
                .first,
          );
      return text.getMaxIntrinsicWidth(double.infinity) <= text.size.width + .5;
    }

    for (final (width, scale) in const [
      (360.0, 1.0),
      (390.0, 1.0),
      (412.0, 1.3),
    ]) {
      testWidgets('反映待ちがあっても題名を切らない（${width.round()}幅・文字$scale倍）', (
        tester,
      ) async {
        final (c, _) = await _open(tester, Size(width, 844), scale: scale);
        final sync = find.byKey(const Key('bar-sync')),
            label = find.descendant(
              of: sync,
              matching: find.byKey(const Key('sync-label')),
            );
        expect(sync, findsNothing);
        await tester.enterText(
          find.byKey(const Key('next-quick-add')),
          '席の並べ方の案を二つ書く',
        );
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        final labelled = <String>{}, icons = <String>{};
        for (final page in hubPageTitles.keys) {
          c.openPage(page);
          await tester.pumpAndSettle();
          expect(whole(tester), isTrue, reason: '$page ${topTitle(tester)}');
          // 件数は、題名の長さによって、文か印のどちらかで必ず示す。
          expect(sync.hitTestable(), findsOne, reason: page);
          (label.evaluate().isEmpty ? icons : labelled).add(page);
        }
        expect(labelled, contains('home'));
        expect(icons, isNotEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('行の並べ方は、窓を狭めても文字を大きくしてもはみ出さない', (tester) async {
    await _open(tester, const Size(1280, 900));
    for (final (width, scale) in const [
      (1280.0, 1.0),
      (1080.0, 2.0),
      (820.0, 1.3),
      (600.0, 2.0),
      (320.0, 2.0),
    ]) {
      tester.view.physicalSize = Size(width, 900);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      expect(find.byType(HubRow), findsWidgets, reason: '$width $scale');
      expect(tester.takeException(), isNull, reason: '$width $scale');
    }
  });
}
