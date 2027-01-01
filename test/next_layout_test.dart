import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/confirm_list.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:context_hub_client/ui/save_checks.dart' show NoticeBox;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';

String _day(int days) => addScheduleDays(hubToday(), days);
final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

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
      final body = tester.getRect(find.byType(HubView));
      for (final key in ['new-memo', 'nav-home', 'nav-next', 'nav-look']) {
        final rect = tester.getRect(find.byKey(Key(key)));
        expect(rect.size, const Size(48, 48), reason: key);
        expect(rect.left, greaterThanOrEqualTo(48), reason: key);
        expect(rect.right, lessThanOrEqualTo(body.left), reason: key);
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

  testWidgets('上に時計などの帯があれば、右の欄の地は上の端まで伸ばし、中身だけを下げる。知らせがあれば、その下から始める', (
    tester,
  ) async {
    const inset = 24.0;
    final (c, access) = await _open(
      tester,
      const Size(1280, 800),
      pad: const FakeViewPadding(top: inset),
    );
    Rect at(String key) => tester.getRect(find.byKey(Key(key)));
    for (final page in hubMainPages) {
      c.openPage(page);
      await tester.pumpAndSettle();
      expect(at('next-pane').top, 0, reason: page);
      expect(at('next-pane').bottom, 800, reason: page);
      // 見出しと右の欄の中身は、帯の下から始まる。
      expect(at('screen-title').top, greaterThan(inset), reason: page);
      for (final text
          in find
              .descendant(
                of: find.byKey(const Key('next-pane')),
                matching: find.byType(RichText),
              )
              .evaluate()) {
        final box = text.renderObject! as RenderBox;
        expect(
          box.localToGlobal(Offset.zero).dy,
          greaterThan(inset),
          reason: page,
        );
      }
      expect(tester.takeException(), isNull, reason: page);
    }

    // 読めないときの知らせは、帯の下・右の欄の上に、画面の幅いっぱいに出す。
    access.broken = true;
    await c.reload().catchError((_) {});
    await tester.pumpAndSettle();
    final notice = find.byType(NoticeBox);
    expect(notice, findsOneWidget);
    expect(tester.getRect(notice).top, greaterThanOrEqualTo(inset));
    expect(
      at('next-pane').top,
      greaterThanOrEqualTo(tester.getRect(notice).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('読み直している間も、画面の中身は動かない', (tester) async {
    final (c, access) = await _open(tester, const Size(1280, 800));
    final row = find.byKey(ValueKey('next-row-${seedTag(_seeds, 0)}'));
    final target = row.evaluate().isEmpty
        ? find.byKey(const Key('next-quick-add'))
        : row;
    final before = tester.getRect(target);
    access.delay = const Duration(milliseconds: 300);
    final reading = c.reload();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.getRect(target), before);
    await passTime(tester, const Duration(milliseconds: 600));
    await reading;
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.getRect(target), before);
  });

  testWidgets('読めない記録の知らせは、3件から1つの囲みにまとめ、押すと中身を並べる', (tester) async {
    final (c, access) = await _open(tester, const Size(1280, 800));
    final files = access.files,
        box = find.byKey(const Key('vault-warnings')),
        list = find.byKey(const Key('vault-warnings-list')),
        toggle = find.byKey(const Key('vault-warnings-open'));
    Future<void> broken(int count) async {
      access.files = {
        ...files,
        for (var i = 1; i <= count; i++)
          '00_inbox/2026-11-01_${ulidId('IN', 500 + i)}.md': '形の違う記録',
      };
      await c.reload();
      await tester.pumpAndSettle();
    }

    Iterable<String> notes() =>
        tester.widgetList<NoticeBox>(find.byType(NoticeBox)).map((n) => n.text);
    await broken(2);
    expect(box, findsNothing);
    expect(notes().where((t) => t.contains('形式・参照・整合性')), hasLength(2));
    await broken(32);
    expect(notes().single, contains('32件あります。'));
    expect(notes().single, isNot(contains('形式・参照・整合性')));
    // 一覧は、囲みのすぐ下にそのまま見えている。
    expect(
      find.byKey(const Key('next-quick-add')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final lines = tester.widget<NoticeBox>(list).text.split('\n');
    expect(lines.take(30), everyElement(startsWith('・00_inbox/')));
    expect(lines.skip(30), ['ほか2件']);
    expect(tester.takeException(), isNull);
    // 同じ所をもう一度押すと、閉じる。
    await settleRows(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(list, findsNothing);
    expect(notes(), hasLength(1));
    await broken(0);
    expect(box, findsNothing);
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
    for (final (page, mark) in const [
      ('projects', 'projects'),
      ('home', 'home'),
      ('review', 'review'),
      // 下位の画面を開いている間は、もとの主な画面の印を選んだことにする。
      ('ideas', 'recent'),
      ('someday', 'next'),
      ('project:context-hub', 'projects'),
    ]) {
      c.openPage(page);
      await tester.pumpAndSettle();
      final rect = shown('nav-$mark');
      expect(rect.top, greaterThanOrEqualTo(0), reason: page);
      expect(rect.bottom, lessThanOrEqualTo(360), reason: page);
    }
    // 反映の様子は流さずに下へ残すので、どの画面を開いていても、送らずに見えて押せる。
    final sync = find.byKey(const Key('nav-sync'));
    for (final page in ['home', 'projects', 'settings', 'ideas']) {
      c.openPage(page);
      await tester.pumpAndSettle();
      expect(sync.hitTestable(), findsOne, reason: page);
      expect(shown('nav-sync').bottom, lessThanOrEqualTo(360), reason: page);
    }
    await openIntake(tester);
    expect(topTitle(tester), '送ったものの一覧');
    expect(sync.hitTestable(), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部が入る高さの印だけの並びは、反映の様子・見た目の順に下へ並べ、流さない', (tester) async {
    await _open(tester, const Size(915, 700));
    double at(String key) => tester.getCenter(find.byKey(Key(key))).dy;
    expect(
      Scrollable.of(tester.element(find.byKey(const Key('nav-recent'))))
          .position
          .maxScrollExtent,
      0,
    );
    expect(at('nav-recent'), lessThan(at('nav-projects')));
    expect(at('nav-projects'), lessThan(at('nav-sync')));
    expect(at('nav-sync'), lessThan(at('nav-look')));
    expect(tester.takeException(), isNull);
  });

  for (final (name, size, keyboard, scale, mac) in const [
    ('Androidの広い画面のキーボードの上', Size(1280, 800), 380.0, 1.0, false),
    ('文字を1.3倍にしたAndroidの広い画面のキーボードの上', Size(1280, 800), 380.0, 1.3, false),
    ('Macの低い窓', Size(1100, 420), 0.0, 1.0, true),
  ]) {
    testWidgets('$nameでも、左の並びの反映の様子と見た目の印は見えて押せ、ほかの画面へは送れば届く', (tester) async {
      await _open(tester, size, scale: scale);
      if (keyboard > 0) {
        await tester.tap(find.byKey(const Key('next-quick-add')));
        tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
      }
      for (final key in ['nav-sync', 'nav-look']) {
        final at = find.byKey(Key(key));
        expect(at.hitTestable(), findsOne, reason: key);
        expect(
          tester.getRect(at).bottom,
          lessThanOrEqualTo(size.height - keyboard),
          reason: key,
        );
      }
      for (final key in ['nav-recent', 'nav-projects', 'new-memo']) {
        final at = find.byKey(Key(key));
        await tester.ensureVisible(at);
        await tester.pumpAndSettle();
        expect(at.hitTestable(), findsOne, reason: key);
      }
      expect(tester.takeException(), isNull);
    }, variant: mac ? _mac : const DefaultTestVariant());
  }

  group('右の欄や面の中で開いたものは、見えるところまで送る', () {
    final seeds = [
      Seed(
        '見積もりを出す',
        marks: {
          ...dueMark(_day(3), firmness: 'firm'),
          'effort': 'hour',
          'contexts': ['家', '電話'],
        },
      ),
      const Seed('ふつうの行動'),
      const Seed('会場の候補を比べる', kind: SeedKind.unverified),
    ];
    for (final (name, size, mac) in const [
      ('Macの低い窓', Size(1000, 500), true),
      ('横向きのスマートフォン', Size(915, 412), false),
    ]) {
      testWidgets('$nameの右の欄の「期日」と「ほか」', (tester) async {
        await startNext(tester, seeds, size: size);
        final tag = seedTag(seeds, 0);
        await openNextRow(tester, tag);
        for (final (button, choices) in [
          ('pane-due', 'pane-due-choices'),
          ('item-more-$tag', 'pane-more-choices'),
        ]) {
          await press(tester, find.byKey(Key(button)));
          final rect = tester.getRect(find.byKey(Key(choices)));
          expect(rect.top, greaterThanOrEqualTo(0), reason: choices);
          // 入りきらない高さなら、先頭から見せる。
          expect(
            rect.bottom <= size.height || rect.top == 0,
            isTrue,
            reason: '$choices $rect',
          );
        }
        expect(tester.takeException(), isNull);
      }, variant: mac ? _mac : const DefaultTestVariant());
    }

    for (final (name, size) in const [
      ('小さいスマートフォン', Size(360, 640)),
      ('横向きのスマートフォン', Size(800, 360)),
    ]) {
      for (final (kind, index) in [('自分のやること', 0), ('候補', 2)]) {
        testWidgets('$nameの、下から出る面の「ほか」（$kind）', (tester) async {
          await startNext(tester, seeds, size: size);
          if (index == 2) {
            // 低い画面では、候補への行はまだ組み立てられていない。
            await showInNext(tester, find.byKey(const Key('next-candidates')));
            await openCandidates(tester);
          }
          final tag = seedTag(seeds, index);
          await openNextRow(tester, tag);
          await press(tester, find.byKey(Key('item-more-$tag')));
          final choices = find.byKey(const Key('pane-more-choices')),
              first = find
                  .descendant(of: choices, matching: find.byType(TextButton))
                  .first;
          expect(first.hitTestable(), findsOne);
          expect(
            tester.getRect(first).top,
            greaterThanOrEqualTo(
              tester
                  .getRect(
                    find
                        .ancestor(
                          of: choices,
                          matching: find.byType(Scrollable),
                        )
                        .first,
                  )
                  .top,
            ),
          );
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  for (final (name, size) in const [
    ('タブレットの縦', Size(800, 1280)),
    ('スマートフォン', Size(411, 915)),
    ('横向きのスマートフォン', Size(915, 412)),
  ]) {
    testWidgets('$name: 日の帯と札は、端に見えているところまで押せて流せる', (tester) async {
      await startNext(tester, [
        Seed('期日の行', marks: dueMark(_day(1))),
        for (final (i, tag) in [
          '家',
          '電話',
          'パソコン',
          '外出',
          '会社',
          '駅前',
          '図書館',
          '買い物',
        ].indexed)
          Seed(
            '札の行$i',
            marks: {
              'effort': i.isEven ? 'quick' : 'hour',
              'contexts': [tag],
            },
          ),
      ], size: size);
      final list = tester.getRect(find.byType(ListView).first);
      // 札の末尾の「…」は、札を流しても右の端に残す。札は、そのすぐ手前まで流せる。
      final more = tester.getRect(find.byKey(const Key('next-filters-more')));
      expect(more.right, lessThanOrEqualTo(list.right));
      for (final (what, finder, right) in [
        ('帯', find.byKey(Key('next-day-${_day(1)}')), list.right),
        ('札', find.byKey(const Key('effort-filter-all')), more.left),
      ]) {
        final view = tester.getRect(
          find
              .ancestor(
                of: finder,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is SingleChildScrollView &&
                      w.scrollDirection == Axis.horizontal,
                ),
              )
              .first,
        );
        expect(view.left, list.left, reason: what);
        expect(view.right, right, reason: what);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('右の欄を開いたまま窓を狭めたら、選んだ印も外し、Escは候補の画面をすぐに閉じる', (tester) async {
    final seeds = [
      ..._seeds,
      const Seed('会場の候補を比べる', kind: SeedKind.unverified, day: 4),
    ];
    await startNext(tester, seeds, size: const Size(1280, 800));
    await openCandidates(tester);
    await openNextRow(tester, seedTag(seeds, 3));
    HubViewState hub() => tester.state<HubViewState>(find.byType(HubView));
    expect(hub().nextPicked, isNotNull);
    tester.view.physicalSize = const Size(700, 800);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('next-pane')), findsNothing);
    expect(hub().nextPicked, isNull);
    expect(hub().confirmGroup, ConfirmGroup.candidate);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(hub().confirmGroup, isNull);
    expect(tester.takeException(), isNull);
  }, variant: _mac);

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
  }, variant: _mac);

  testWidgets('狭い画面で文字を打っている間は、下のタブが欄を覆わない', (tester) async {
    await _open(tester, const Size(390, 844));
    final tabs = find.byKey(const Key('tab-bar')),
        field = find.byKey(const Key('next-quick-add'));
    expect(tabs.hitTestable(), findsOne);
    await tester.tap(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(field, '取引先に電話して、見積もりの期限を確かめる');
    await tester.pumpAndSettle();
    // 下のタブは画面のいちばん下（キーボードの後ろ）に残り、欄はキーボードの上に出る。
    expect(tester.getRect(tabs).top, greaterThan(844 - 336));
    expect(field.hitTestable(), findsOne);
    expect(tester.getRect(field).bottom, lessThanOrEqualTo(844 - 336));
    // 打ち終わってキーボードを閉じると戻り、書きかけも残る。
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    expect(tabs.hitTestable(), findsOne);
    expect(tester.widget<TextField>(field).controller!.text, isNotEmpty);
    expect(tester.takeException(), isNull);
  });

  group('狭い画面の見出しと上の帯', () {
    /// 見出し（主な画面）や帯の題名（下位の画面）が、切れも折り返しもせずに出ているか。「今日」と「次の一手」は、切り替えの日付を見る。
    bool whole(WidgetTester tester) {
      final title = topTitle(tester),
          bar = find.byType(AppBar),
          head = bar.evaluate().isNotEmpty
              ? find.descendant(of: bar.last, matching: find.text(title))
              : switch (tester.widget<HubView>(find.byType(HubView)).page) {
                  'home' || 'next' => find.byKey(const Key('day-date')),
                  // 題は、いま開いている月か年。
                  'days' => find.byKey(const Key('period-title')),
                  _ => find.byWidgetPredicate(
                    (w) => w is PhraseText && w.data == title,
                  ),
                };
      if (head.evaluate().isEmpty) return false;
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(of: head.first, matching: find.byType(RichText)).first,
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
        expect(labelled, contains('review'));
        expect(icons, isNotEmpty);
        // 見た目の印は、右端に寄せてあっても、48の幅のどこでも押せる。
        c.openPage('home');
        await tester.pumpAndSettle();
        final look = tester.getRect(find.byKey(const Key('nav-look')));
        expect(look.width, 48);
        for (final x in [look.left + 2, look.right - 2]) {
          await tester.tapAt(Offset(x, look.center.dy));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('look-panel')), findsOne, reason: '$x');
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
        }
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
