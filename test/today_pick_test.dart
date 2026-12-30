import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_list_test.dart' show doing;
import 'next_vault.dart';
import 'today_page_test.dart' show at, back, count, picks, startToday;

/// 「今日」の3つの出し入れ。片付いたものとの入れ替え・前の日の残り・選ぶ画面の並びと動きを確かめる。
///
/// 選ぶ・足す・締めるの基本は`today_page_test.dart`、記録の計算は`today_test.dart`が確かめる。

const _phone = Size(390, 844);

final _seeds = [
  const Seed('会場の見積もりを頼む'),
  const Seed('案内の文を直す', day: 3),
  const Seed('冊子の表紙を決める', day: 4),
  const Seed('参加者の名簿を作る', day: 5),
  const Seed('AIが拾っただけの行', day: 7, kind: SeedKind.summary),
];

String _tag(int i) => seedTag(_seeds, i);
TodayPick _pick(int i, {int carried = 0}) => TodayPick(
  'context-hub',
  seedKey(_seeds, i),
  _seeds[i].text,
  carried: carried,
);

/// 完了済みにした行の印。
Map<String, Object?> _resolved(int n) => {
  'resolution': {
    'id': 'RES-${'$n' * 26}',
    'at': DateTime.now().toUtc().toIso8601String(),
    'source': 'cli',
  },
};

/// [_seeds]のうち[done]を、完了済みにした見本。
Map<String, String> _done(Set<int> done) => nextVault([
  for (final (i, s) in _seeds.indexed)
    done.contains(i) ? Seed(s.text, day: s.day, marks: _resolved(i + 1)) : s,
]);

/// 端末に残した今日の3つが[focus]のときに、アプリを開く前の用意。
void Function(SeedAccess) _left(TodayFocus focus) =>
    (access) => access.states['settings.json'] = jsonEncode({
      'handle': 'sample',
      'name': 'サンプル',
      'identity': 'sample',
      'today': {'sample': focus.toJson()},
    });

String? _asked(WidgetTester t) => at('today-carry').evaluate().isEmpty
    ? null
    : t.widget<PhraseText>(at('today-carry')).data;

void main() {
  final yesterday = addScheduleDays(hubToday(), -1);

  group('片付いたもの', () {
    testWidgets('3つとも片付けたら、次を選べる・足せる。先に片付けたものから入れ替わる', (t) async {
      final (c, access) = await startToday(t, seeds: _seeds);
      for (final i in [0, 1, 2]) {
        await c.setToday('context-hub', seedKey(_seeds, i), true);
      }
      await settleRows(t);
      expect(at('today-pick'), findsNothing);
      access.files = _done({0, 1, 2});
      await c.reload();
      await settleRows(t);
      expect(at('today-all-done'), findsOneWidget);
      expect(at('today-pick'), findsOneWidget);

      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      expect(picks(c), ['案内の文を直す', '冊子の表紙を決める', '花を買う']);
      expect(at('today-all-done'), findsNothing);

      // 選ぶ画面の枠には、残っているものだけを出す。
      await press(t, at('today-pick'));
      await settleRows(t);
      expect(t.widget<Text>(at('pick-count')).data, '1 / 3');
      await press(t, at('pick-row-${_tag(3)}'));
      expect(t.widget<Text>(at('pick-count')).data, '2 / 3');
      expect(picks(c), ['冊子の表紙を決める', '花を買う', '参加者の名簿を作る']);
    });

    testWidgets('片付いた行も、開いて今日の3つから外せる', (t) async {
      final (c, access) = await startToday(t, seeds: _seeds);
      await c.setToday('context-hub', seedKey(_seeds, 0), true);
      access.files = _done({0});
      await c.reload();
      await settleRows(t);
      await openNextRow(t, _tag(0));
      expect(at('resolve-${_tag(0)}'), findsNothing);
      await press(t, at('pane-today-remove'));
      await settleRows(t);
      expect(c.today.isEmpty, isTrue);
      expect(at('today-row-${_tag(0)}'), findsNothing);
    });

    testWidgets('3つ埋まってから足したものは、足したうえで「次の一手」に入れたと伝える', (t) async {
      final (c, access) = await startToday(t, seeds: _seeds);
      for (final i in [0, 1]) {
        await c.setToday('context-hub', seedKey(_seeds, i), true);
      }
      await settleRows(t);
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      // 書いている間に3つ埋まっても、書きかけの欄は残す。
      await c.setToday('context-hub', seedKey(_seeds, 2), true);
      await settleRows(t);
      expect(count(t), '3 / 3');
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      expect(access.sent.single.body.trim(), '花を買う');
      expect(noticeText(t), '「花を買う」を足しました。今日の3つは埋まっているので、「次の一手」に入れました。');
      expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す', '冊子の表紙を決める']);
    });
  });

  group('前の日の残り', () {
    testWidgets('昨日のものは「昨日の残り」、何日か開かなかった後は「前の日の残り」と言う', (t) async {
      for (final (date, says, since) in [
        (yesterday, '昨日の残りです。今日もやりますか？', '昨日から'),
        (addScheduleDays(yesterday, -3), '前の日の残りです。今日もやりますか？', '前の日から'),
      ]) {
        await startToday(
          t,
          seeds: _seeds,
          before: _left(TodayFocus(date: date, picks: [_pick(0)])),
        );
        expect(_asked(t), says);
        await press(t, at('today-keep-${_tag(0)}'));
        await settleRows(t);
        expect(_asked(t), isNull);
        final row = t.widget<HubRow>(
          find.descendant(
            of: at('today-row-${_tag(0)}'),
            matching: find.byType(HubRow),
          ),
        );
        expect(row.note, contains(since));
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('3つ選んであれば、先に外すよう伝える。片付いたものがあれば、入れ替えて続けられる', (t) async {
      final (c, access) = await startToday(
        t,
        seeds: _seeds,
        before: _left(
          TodayFocus(
            date: hubToday(),
            from: yesterday,
            picks: [_pick(0), _pick(1), _pick(2)],
            carry: [_pick(3, carried: 1)],
          ),
        ),
      );
      expect(_asked(t), '昨日の残りです。3つ選んであるので、続けるときは、先にどれかを外してください。');
      await press(t, at('today-keep-${_tag(3)}'));
      expect(noticeText(t), contains('3つ'));
      expect(picks(c), hasLength(3));
      expect(c.today.carry, hasLength(1));

      ScaffoldMessenger.of(t.element(at('today-carry'))).clearSnackBars();
      access.files = _done({1});
      await c.reload();
      await settleRows(t);
      expect(_asked(t), '昨日の残りです。今日もやりますか？');
      await press(t, at('today-keep-${_tag(3)}'));
      await settleRows(t);
      expect(picks(c), ['会場の見積もりを頼む', '冊子の表紙を決める', '参加者の名簿を作る']);
      expect(c.today.carry, isEmpty);
    });

    testWidgets('足したばかりで日付が変わったものにも聞き、続けると決めても、足した依頼を忘れない', (t) async {
      final (first, sent) = await startToday(t, seeds: _seeds);
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      final MapEntry(key: id, value: raw) = sent.requests.entries.single;
      final added = first.today.picks.single,
          tag = added.itemKey.substring(0, 12);
      await t.pumpWidget(const SizedBox());
      final (c, access) = await startToday(
        t,
        seeds: _seeds,
        before: (access) {
          _left(TodayFocus(date: yesterday, picks: [added]))(access);
          access.requests[id] = raw;
        },
      );
      expect(_asked(t), '昨日の残りです。今日もやりますか？');
      expect(at('today-lost-$tag'), findsNothing);
      await press(t, at('today-keep-$tag'));
      await settleRows(t);
      expect(_asked(t), isNull);
      expect(c.today.picks.single.request, id);
      expect(at('pending-action-$id'), findsOneWidget);

      // 一覧に載ったら、その項目の選択になる。
      final seeds = [
        ..._seeds,
        const Seed('花を買う', project: unassignedScope, day: 9),
      ];
      access.files = nextVault(seeds);
      access.accept(id, input: seedInput(5));
      await c.reload();
      await settleRows(t);
      expect(c.today.picks.single.itemKey, seedKey(seeds, 5));
    });

    testWidgets('足した依頼を受け取った後・受け付けられなかった後は、見つからない理由をそう言う', (t) async {
      for (final (refused, says) in [
        (false, 'Mac miniが受け取りました。次の反映で、一覧に載ります。'),
        (true, '受け付けられませんでした。「確認」で、理由を読めます。'),
      ]) {
        final (c, access) = await startToday(t, seeds: _seeds);
        await t.enterText(at('next-quick-add'), '花を買う');
        await t.pump();
        await press(t, at('next-quick-submit'));
        final id = access.requests.keys.single,
            tag = c.today.picks.single.itemKey.substring(0, 12);
        if (refused) {
          access.refuse(id);
        } else {
          // 受け取ったことだけが先に届き、足した行の載った一覧はまだのとき。
          access.accept(id, input: 'IN-01KB9999999999999999999999');
        }
        await c.reload();
        await settleRows(t);
        final lost = at('today-lost-$tag');
        if (lost.evaluate().isEmpty) {
          // 受け取った後も、一覧に載るまでは反映待ちの行として出せる。
          expect(refused, isFalse);
          expect(at('pending-action-$id'), findsOneWidget);
        } else {
          expect(t.widget<HubRow>(lost).note, says);
        }
        await t.pumpWidget(const SizedBox());
      }
    });
  });

  group('選ぶ画面', () {
    testWidgets('選んでも外しても、下の行の位置は変わらない', (t) async {
      for (final size in [const Size(1280, 1200), _phone]) {
        final (c, _) = await startToday(t, seeds: _seeds, size: size);
        await press(t, at('today-pick'));
        await settleRows(t);
        final row = at('pick-row-${_tag(0)}');
        for (final i in [0, 1, 2]) {
          final pressed = at('pick-row-${_tag(i)}');
          await t.ensureVisible(pressed);
          await t.pumpAndSettle();
          final top = t.getTopLeft(row).dy;
          await t.tap(pressed);
          await t.pumpAndSettle();
          expect(t.getTopLeft(row).dy, top, reason: '$size $i');
        }
        expect(at('pick-full'), findsOneWidget);
        final top = t.getTopLeft(row).dy;
        // ×を続けて押しても、前に詰まった隣のものまで外さない。
        await t.tap(at('pick-remove-0'));
        await t.pump();
        await t.tap(at('pick-remove-0'), warnIfMissed: false);
        await t.pumpAndSettle();
        expect(picks(c), ['案内の文を直す', '冊子の表紙を決める']);
        expect(t.getTopLeft(row).dy, top, reason: '$size');
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('置き場ごとのまとまりでは、行に置き場の名前を繰り返さない', (t) async {
      final seeds = [const Seed('会場の見積もりを頼む', marks: doing), ..._seeds.skip(1)];
      await startToday(t, seeds: seeds);
      await press(t, at('today-pick'));
      await settleRows(t);
      String? project(int i) =>
          t.widget<HubRow>(at('pick-row-${seedTag(seeds, i)}')).project;
      expect(project(0), isNotNull);
      expect(project(1), isNull);
    });

    testWidgets('狭い画面では、やることの候補も下に並べ、選ぶとやることになる', (t) async {
      final (c, _) = await startToday(t, seeds: _seeds, size: _phone);
      await press(t, at('today-pick'));
      await settleRows(t);
      final row = at('pick-row-${_tag(4)}');
      await showInNext(t, row);
      await press(t, row);
      expect(picks(c), ['AIが拾っただけの行']);
      // 選んでも、その場に残る（もう一度押すと外せる）。
      expect(row, findsOneWidget);
      await press(t, row);
      expect(picks(c), isEmpty);
      await back(t);
      expect(topTitle(t), '今日');
    });
  });

  testWidgets('取りかかり中のものは「続きから」の先頭に出し、今日の3つに選ぶとそちらへ移る', (t) async {
    final seeds = [
      ..._seeds,
      const Seed('名札を作る', day: 8, marks: doing),
      const Seed('会計をまとめる', day: 9, marks: doing),
      const Seed('写真を選ぶ', day: 10, marks: doing),
      const Seed('礼状を書く', day: 11, marks: doing),
    ];
    final (c, _) = await startToday(t, seeds: seeds);
    // 候補として上に出ているものは、二重に出さない。
    final offered = [
      for (var i = 5; i < 9; i++)
        if (at('today-offer-${seedTag(seeds, i)}').evaluate().isNotEmpty) i,
    ];
    expect(offered, hasLength(3));
    for (var i = 5; i < 9; i++) {
      expect(at('next-row-${seedTag(seeds, i)}'), findsOneWidget, reason: '$i');
    }
    await c.setToday('context-hub', seedKey(seeds, 5), true);
    await settleRows(t);
    expect(at('today-row-${seedTag(seeds, 5)}'), findsOneWidget);
    final heading = t.getTopLeft(at('today-continue')).dy;
    for (final i in [6, 7, 8]) {
      final row = at('next-row-${seedTag(seeds, i)}');
      expect(row, findsOneWidget);
      expect(t.getTopLeft(row).dy, greaterThan(heading));
    }
    expect(
      t.getTopLeft(at('today-continue-context-hub')).dy,
      greaterThan(t.getTopLeft(at('next-row-${seedTag(seeds, 8)}')).dy),
    );
  });
}
