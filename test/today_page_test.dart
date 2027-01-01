import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/today.dart' show TodayPick;
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/hub/confirm_card.dart';
import 'package:context_hub_client/ui/hub/screen_head.dart' show monthDay;
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'blocks_day_close_withdraw_test.dart' show withDayClose;
import 'confirm_vault.dart';
import 'correction_search_test.dart' show op1;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_list_test.dart' show waitMark;
import 'next_vault.dart';
import 'pending_memos_test.dart' show capture, req;
import 'record_vault.dart';

/// 「今日」の画面。今日やることを選ぶ・足す・片付ける・締める、期日が近いもの、確認を1つだけ出すことを確かめる。
///
/// 何を並べるかの計算は`today_view_test.dart`、選んだものの記録と前の日の残りは`today_test.dart`、今週の気づきは
/// `insights_test.dart`、最近のメモの反映待ちは`pending_memos_test.dart`が確かめる。

String _on(int days) => addScheduleDays(hubToday(), days);

final _seeds = [
  const Seed('会場の見積もりを頼む'),
  const Seed('案内の文を直す', day: 3),
  const Seed('冊子の表紙を決める', day: 4),
  const Seed('参加者の名簿を作る', day: 5),
  Seed('印刷所の返事を待つ', day: 6, marks: waitMark(_on(-2))),
  const Seed('AIが拾っただけの行', day: 7, kind: SeedKind.summary),
];

const _phone = Size(390, 844);

Finder at(String key) => find.byKey(Key(key));
String _tag(int index) => seedTag(_seeds, index);

/// 見本の行[seeds]を開いたアプリを、「今日」から始める。
Future<(HubController, SeedAccess)> startToday(
  WidgetTester tester, {
  List<Seed>? seeds,
  Size size = const Size(1280, 1600),
  Map<String, String> Function(Map<String, String> files)? change,
  void Function(SeedAccess access)? before,
  SeedAccess? access,
}) async {
  final opened = await startNext(
    tester,
    seeds ?? _seeds,
    size: size,
    change: change,
    before: before,
    using: access,
  );
  await openPage(tester, 'home');
  await settleRows(tester);
  return opened;
}

/// 「今日やること」の見出しに添える件数。選んでいなければnull。
String? count(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(of: at('today'), matching: find.byType(Text)),
    )
    .map((w) => w.data ?? '')
    .where((s) => s.endsWith('件'))
    .firstOrNull;

/// 今日やることに選んだ項目の文。
List<String> picks(HubController c) => [for (final p in c.today.picks) p.text];

/// 画面下の案内の「取り消す」を押す。
Future<void> undo(WidgetTester tester) async {
  await tester.tap(
    find.descendant(of: find.byType(SnackBar), matching: find.text('取り消す')),
  );
  await settleRows(tester);
}

/// Androidの「戻る」。
Future<void> back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await settleRows(tester);
}

void main() {
  group('今日やることを選ぶ', () {
    testWidgets('まだ選んでいなければ3件をすすめ、「今日やる」で選ぶ。Vaultには何も書かない', (t) async {
      final (c, access) = await startToday(t);
      expect(at('today-none'), findsOneWidget);
      expect(count(t), isNull);
      for (final i in [0, 1, 2]) {
        expect(at('today-offer-${_tag(i)}'), findsOneWidget);
      }
      // 待っているもの・AIが拾っただけの行は、すすめない。
      for (final i in [3, 4, 5]) {
        expect(at('today-offer-${_tag(i)}'), findsNothing);
      }
      await press(t, at('today-offer-${_tag(1)}'));
      await settleRows(t);
      expect(at('today-none'), findsNothing);
      expect(at('today-row-${_tag(1)}'), findsOneWidget);
      expect(count(t), '1件');
      // 残りから続けて選べる。
      expect(at('today-offer-${_tag(1)}'), findsNothing);
      await press(t, at('today-offer-${_tag(0)}'));
      await settleRows(t);
      expect(count(t), '2件');
      expect(at('today-offer-${_tag(2)}'), findsOneWidget);
      expect(picks(c), ['案内の文を直す', '会場の見積もりを頼む']);

      // ほかの画面へ行って戻ったら、選んだものだけを出す（もう、すすめない）。
      await openPage(t, 'next');
      await openPage(t, 'home');
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      expect(at('today-offer-${_tag(2)}'), findsNothing);
      expect(access.requests, isEmpty);
    });

    testWidgets('「次の一手から選ぶ」で4つ選び、並べ替え、上の枠から外せる', (t) async {
      final (c, access) = await startToday(t);
      await press(t, at('today-pick'));
      await settleRows(t);
      expect(t.widget<Text>(at('pick-count')).data, '0件');
      // 待っているもの・AIが拾っただけの行は、選ぶ列に並べない。
      expect(at('pick-row-${_tag(4)}'), findsNothing);
      expect(at('pick-row-${_tag(5)}'), findsNothing);
      for (final i in [0, 1, 2]) {
        await press(t, at('pick-row-${_tag(i)}'));
      }
      expect(t.widget<Text>(at('pick-count')).data, '3件');
      await press(t, at('pick-row-${_tag(3)}'));
      expect(t.widget<Text>(at('pick-count')).data, '4件');
      expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す', '冊子の表紙を決める', '参加者の名簿を作る']);
      await press(t, at('pick-up-1'));
      expect(picks(c), ['案内の文を直す', '会場の見積もりを頼む', '冊子の表紙を決める', '参加者の名簿を作る']);
      await press(t, at('pick-remove-1'));
      // もう一度押すと外れる。
      await press(t, at('pick-row-${_tag(1)}'));
      expect(picks(c), ['冊子の表紙を決める', '参加者の名簿を作る']);
      await press(t, at('pick-done'));
      await settleRows(t);
      expect(at('pick-count'), findsNothing);
      expect(count(t), '2件');
      expect(at('today-row-${_tag(2)}'), findsOneWidget);
      expect(at('today-row-${_tag(3)}'), findsOneWidget);
      expect(access.requests, isEmpty);
    });

    testWidgets('選ぶ画面で「戻る」を押すと、選んだまま「今日」に戻る', (t) async {
      final (c, _) = await startToday(t, size: _phone);
      await press(t, at('today-pick'));
      await settleRows(t);
      await press(t, at('pick-row-${_tag(0)}'));
      await back(t);
      expect(at('pick-count'), findsNothing);
      expect(topTitle(t), '今日');
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      expect(picks(c), ['会場の見積もりを頼む']);
    });

    for (final (size, scale) in [
      (const Size(844, 390), 1.0),
      (const Size(844, 390), 1.5),
      (const Size(915, 412), 2.0),
      (const Size(640, 360), 2.0),
      (const Size(360, 640), 2.0),
    ]) {
      testWidgets(
        '高さの足りない画面では、選んだ一覧も一緒に流れ、下の行を選べる（${size.width.toInt()}×${size.height.toInt()}・文字$scale倍）',
        (t) async {
          t.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
          final (c, _) = await startToday(t, size: size);
          await showInNext(t, at('today-pick'));
          await t.tap(at('today-pick'));
          await settleRows(t);
          final row = at('pick-row-${_tag(3)}');
          await showInNext(t, row);
          await t.tapAt(t.getTopLeft(row) + const Offset(80, 16));
          await settleRows(t);
          expect(picks(c), ['参加者の名簿を作る']);
          // 送ると、枠は上へ流れる。
          expect(at('pick-count').hitTestable(), findsNothing);
          expect(t.takeException(), isNull);
        },
      );
    }

    testWidgets('高さの足りる画面では、送っても選んだ一覧を上に出しておく', (t) async {
      for (final size in [_phone, const Size(1280, 700)]) {
        final (c, _) = await startToday(
          t,
          size: size,
          seeds: [for (var i = 0; i < 24; i++) Seed('やること$i', day: i % 28 + 1)],
        );
        await press(t, at('today-pick'));
        await settleRows(t);
        await showInNext(t, find.textContaining('やること0'));
        expect(at('pick-count').hitTestable(), findsOneWidget, reason: '$size');
        expect(at('pick-list').hitTestable(), findsOneWidget, reason: '$size');
        expect(c.today.isEmpty, isTrue);
      }
    });

    testWidgets('自分で足した文を編集しても、選んだままにする', (t) async {
      final (c, access) = await startToday(t);
      await press(t, at('today-offer-${_tag(0)}'));
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      // 編集した文の項目は、キーが変わる。元の記録は同じ。
      final edited = [const Seed('会場の見積もりを2社に頼む'), ..._seeds.skip(1)];
      access.files = nextVault(edited);
      await c.reload();
      await settleRows(t);
      expect(seedTag(edited, 0), isNot(_tag(0)));
      expect(at('today-row-${seedTag(edited, 0)}'), findsOneWidget);
      expect(at('today-lost-${_tag(0)}'), findsNothing);
      expect(count(t), '1件');
      // アプリを開き直しても、同じ行のまま。
      expect(
        TodayPick.fromJson(
          ((jsonDecode(access.states['settings.json']!) as Map)['today']
              as Map)['sample']['picks'][0],
        )!.input,
        seedInput(0),
      );
    });

    testWidgets('選んだ行をほかのプロジェクトへ移しても、今日やることに残し、取り消すと元の行に戻る', (t) async {
      final (c, access) = await startNext(
        t,
        [..._seeds, const Seed('苗を注文する', project: 'garden', day: 8)],
        projects: {
          'garden': (title: '庭の手入れ', moved: '2026-11-20T09:00:00+09:00'),
        },
      );
      await openPage(t, 'home');
      await settleRows(t);
      await press(t, at('today-offer-${_tag(0)}'));
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      final moved = await c.requestMoveAction(
        'context-hub',
        seedKey(_seeds, 0),
        'garden',
      );
      expect(moved.saved, isTrue);
      await settleRows(t);
      // 反映を待つ間は、元の行が一覧から外れ、移す先に「反映待ち」の行が並ぶ。今日やることでも、その行として見せる。
      expect(at('today-lost-${_tag(0)}'), findsNothing);
      expect(at('pending-action-${moved.requestId}'), findsOneWidget);
      expect(count(t), '1件');
      expect(picks(c), ['会場の見積もりを頼む']);

      await c.withdrawRequest(moved.requestId);
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(at('pending-action-${moved.requestId}'), findsNothing);
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      expect(count(t), '1件');
    });

    testWidgets('選んだ後に見当たらなくなった項目は、そう伝えて外せる', (t) async {
      final (c, access) = await startToday(t);
      await press(t, at('today-offer-${_tag(0)}'));
      // 項目のキーも、元の記録も、一覧から消える。
      access.files = nextVault([
        const Seed('会場の見積もりを頼み直す', kind: SeedKind.summary),
        ..._seeds.skip(1),
      ]);
      await c.reload();
      await settleRows(t);
      final lost = at('today-lost-${_tag(0)}');
      expect(lost, findsOneWidget);
      expect(t.widget<HubRow>(lost).note, '見つかりません。言い換えられたか、片付いた可能性があります。');
      await press(t, at('today-remove-${_tag(0)}'));
      await settleRows(t);
      expect(lost, findsNothing);
      expect(c.today.isEmpty, isTrue);
    });

    testWidgets('1つ外した直後に続けて押しても、位置のずれた別の行は外さない', (t) async {
      final (c, access) = await startToday(t);
      for (final i in [0, 1, 2]) {
        await press(t, at('today-offer-${_tag(i)}'));
        await settleRows(t);
      }
      // 選んだ3つが、どれも一覧から消える。
      access.files = nextVault([
        for (final text in ['印刷所を探す', '紙の色を比べる', '会場を見に行く'])
          Seed(text, kind: SeedKind.summary),
        ..._seeds.skip(3),
      ]);
      await c.reload();
      await settleRows(t);
      final tags = [for (final p in c.today.picks) p.itemKey.substring(0, 12)];
      await t.tap(at('today-remove-${tags[0]}'));
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(at('today-remove-${tags[2]}'));
      await settleRows(t);
      expect(picks(c), hasLength(2));
      await t.tap(at('today-remove-${tags[2]}'));
      await settleRows(t);
      expect(picks(c), hasLength(1));
    });

    testWidgets('前の日の残りを1つ外した直後に続けて押しても、「残りをすべて外す」は受けない', (t) async {
      final (c, _) = await startToday(
        t,
        before: (access) => access.states['settings.json'] = leftFromYesterday(
          _seeds,
          [0, 1, 2],
        ),
      );
      await t.tap(at('today-drop-${_tag(0)}'));
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(at('today-carry-clear'));
      await settleRows(t);
      expect(c.today.carry, hasLength(2));
      await t.tap(at('today-carry-clear'));
      await settleRows(t);
      expect(c.today.carry, isEmpty);
    });
  });

  group('足す', () {
    testWidgets('足したものは今日やることに入り、取り消すと外れて、書いた文が欄に戻る', (t) async {
      final (c, access) = await startToday(t);
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      final sent = access.sent.single, id = access.requests.keys.single;
      expect((sent.meta['kind'], sent.body.trim()), ('action', '花を買う'));
      expect(picks(c), ['花を買う']);
      expect(count(t), '1件');
      expect(at('pending-action-$id'), findsOneWidget);

      await undo(t);
      expect(access.requests, isEmpty);
      expect(c.today.isEmpty, isTrue);
      expect(count(t), isNull);
      expect(
        t.widget<TextField>(at('next-quick-add')).controller!.text,
        '花を買う',
      );
    });

    testWidgets('取り消しの返事が切れても今日やることから外れ、送り直しても2つ並ばない', (t) async {
      final (c, access) = await startToday(t);
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      access.loseReply = true;
      await undo(t);
      expect(c.today.isEmpty, isTrue);
      access
        ..loseReply = false
        ..unsure = false;
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      expect(access.sent.single.body.trim(), '花を買う');
      expect(picks(c), ['花を買う']);
    });

    testWidgets('足したものが一覧に載ると、その項目を選んだままになる', (t) async {
      final (c, access) = await startToday(t);
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      final id = access.requests.keys.single;

      // 受け取られただけで、まだ一覧に載っていない間も、選んだままにする。
      access.accept(id, input: 'IN-01KB9999999999999999999999');
      await c.reload();
      await settleRows(t);
      expect(count(t), '1件');
      expect(picks(c), ['花を買う']);

      final seeds = [
        ..._seeds,
        const Seed('花を買う', project: unassignedScope, day: 9),
      ];
      access.files = nextVault(seeds);
      access.accept(id, input: seedInput(6));
      await c.reload();
      await settleRows(t);
      expect(c.today.picks.single.itemKey, seedKey(seeds, 6));
      expect(at('today-row-${seedTag(seeds, 6)}'), findsOneWidget);
      expect(count(t), '1件');
    });

    testWidgets('3つ選んであっても、足す欄も選ぶボタンも出す', (t) async {
      final (c, _) = await startToday(t);
      for (final i in [0, 1, 2]) {
        await c.setToday('context-hub', seedKey(_seeds, i), true);
      }
      await settleRows(t);
      expect(count(t), '3件');
      expect(at('next-quick-add'), findsOneWidget);
      expect(at('today-pick'), findsOneWidget);
    });
  });

  group('片付ける・締める', () {
    testWidgets('丸を押すと完了を送り、取り消すと戻る。全部片付けると、そう伝える', (t) async {
      final (c, access) = await startToday(t);
      await c.setToday('context-hub', seedKey(_seeds, 0), true);
      await settleRows(t);
      await press(t, at('resolve-${_tag(0)}'));
      await settleRows(t);
      expect(access.sent.single.meta['action'], 'resolve');
      expect(noticeText(t), '「会場の見積もりを頼む」を完了にしました。');
      expect(at('today-all-done'), findsOneWidget);
      // 線を引いた行は、締めるまで残す。
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      expect(count(t), '1件');
      await undo(t);
      expect(access.requests, isEmpty);
      expect(at('today-all-done'), findsNothing);
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
    });

    testWidgets('締めると、残りを「明日も」と「外す」に分け、ひとことを残す。取り消すと書き直せる', (t) async {
      final (c, access) = await startToday(t);
      for (final i in [0, 1, 2]) {
        await c.setToday('context-hub', seedKey(_seeds, i), true);
      }
      await settleRows(t);
      await press(t, at('resolve-${_tag(0)}'));
      await settleRows(t);
      await press(t, at('today-close'));
      expect(at('day-close-done-${_tag(0)}'), findsOneWidget);
      expect(at('day-close-pick-${_tag(0)}'), findsNothing);
      expect(at('day-close-pick-${_tag(1)}'), findsOneWidget);
      await press(t, at('day-close-pick-${_tag(2)}-1'));
      await t.enterText(at('day-close-note'), '見積もりの返事から始める');
      await t.pump();
      await press(t, at('day-close-submit'));
      await settleRows(t);
      final close = access.sent.last;
      expect(
        (close.meta['operation'], close.meta['action']),
        ('day-close', 'close'),
      );
      expect(close.body.trim(), '見積もりの返事から始める');
      expect(noticeText(t), '今日を締めました。ひとことは、明日の朝、いちばん上に出ます。');
      expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す']);
      expect(c.today.keep, {seedKey(_seeds, 1)});
      expect(at('today-closed'), findsOneWidget);
      expect(
        t.widget<SelectableText>(at('today-closed-note')).data,
        '見積もりの返事から始める',
      );
      expect(at('today-close'), findsNothing);

      // 取り消すと、選んでいた3つも、書いたひとことも、締める前に戻る（失うものがないので、確かめない）。
      ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
      await press(t, at('today-close-cancel'));
      await settleRows(t);
      expect(find.byType(AlertDialog), findsNothing);
      expect(noticeText(t), '取り消しました。書いたひとことは、「今日を締める」に戻しました。');
      expect(
        access.sent.where((d) => d.meta['operation'] == 'day-close'),
        isEmpty,
      );
      expect(at('today-closed'), findsNothing);
      expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す', '冊子の表紙を決める']);
      expect(c.today.keep, isEmpty);
      await press(t, at('today-close'));
      expect(
        t.widget<TextField>(at('day-close-note')).controller!.text,
        '見積もりの返事から始める',
      );
    });

    testWidgets('締めを保存した後にVaultが切り替わったら、別のVaultの今日やることには触らない', (t) async {
      final (c, access) = await startToday(t);
      Future<void> choose() async {
        for (final i in [0, 1]) {
          await c.setToday('context-hub', seedKey(_seeds, i), true);
        }
      }

      await c.activate(const VaultLocation('other', '別のVault'));
      await choose();
      await c.useSample();
      await choose();
      await settleRows(t);
      await press(t, at('today-close'));
      await press(t, at('day-close-pick-${_tag(1)}-1'));
      access.delay = const Duration(milliseconds: 500);
      await t.tap(at('day-close-submit'));
      await switchWhileReading(t, c, access);
      expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す']);
      expect(c.today.keep, isEmpty);
      expect(noticeText(t), '今日を締めました。\n今日やることを変えられませんでした: Vaultが切り替わりました。');
    });

    testWidgets('締めの取り消しの返事が切れても、ひとことと今日やることを、締める前に戻す', (t) async {
      final (c, access) = await startToday(t);
      for (final i in [0, 1, 2]) {
        await c.setToday('context-hub', seedKey(_seeds, i), true);
      }
      await settleRows(t);
      await press(t, at('today-close'));
      await press(t, at('day-close-pick-${_tag(1)}-1'));
      await t.enterText(at('day-close-note'), '見積もりの返事から始める');
      await t.pump();
      await press(t, at('day-close-submit'));
      await settleRows(t);
      expect(picks(c), ['会場の見積もりを頼む', '冊子の表紙を決める']);
      await c.setToday('context-hub', seedKey(_seeds, 3), true);
      await settleRows(t);
      ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
      access.loseReply = true;
      await press(t, at('today-close-cancel'));
      await settleRows(t);
      // 締めた後に選んだものも残す。「取り消しました」とは言わない。
      expect(
        noticeText(t),
        allOf(
          contains('まだ確かめられません。書いたひとことは、「今日を締める」に戻しました。'),
          isNot(contains('取り消しました')),
        ),
      );
      expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す', '冊子の表紙を決める', '参加者の名簿を作る']);
      access
        ..loseReply = false
        ..unsure = false;
      await press(t, at('today-close'));
      expect(
        t.widget<TextField>(at('day-close-note')).controller!.text,
        '見積もりの返事から始める',
      );
    });

    testWidgets('締めを取り消せたか分からず、もう一度取り消しても、その間に選び直した今日やることは替えない', (t) async {
      for (final listed in [false, true]) {
        final (c, access) = await startToday(t);
        for (final i in [0, 1]) {
          await c.setToday('context-hub', seedKey(_seeds, i), true);
        }
        await settleRows(t);
        await press(t, at('today-close'));
        await press(t, at('day-close-submit'));
        await settleRows(t);
        access.noReply = true;
        if (listed) {
          ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
          await press(t, at('today-close-cancel'));
          await settleRows(t);
        } else {
          await undo(t);
        }
        expect(picks(c), ['会場の見積もりを頼む', '案内の文を直す']);
        access
          ..noReply = false
          ..unsure = false;
        await c.setToday('context-hub', seedKey(_seeds, 0), false);
        await c.setToday('context-hub', seedKey(_seeds, 3), true);
        await c.reload();
        await settleRows(t);
        final chosen = picks(c);
        expect(chosen, hasLength(2));
        ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
        await press(t, at('today-close-cancel'));
        await settleRows(t);
        expect(at('today-closed'), findsNothing);
        expect(picks(c), chosen, reason: '$listed');
      }
    });

    testWidgets('前の日の残りに答えないまま締めても、「明日も」と「外す」に分け、取り消すと残りに戻す', (t) async {
      final (c, access) = await startToday(
        t,
        before: (access) =>
            access.states['settings.json'] = leftFromYesterday(_seeds, [0, 1]),
      );
      expect(at('today-carry'), findsOneWidget);
      expect(
        [for (final p in c.today.carry) p.text],
        ['会場の見積もりを頼む', '案内の文を直す'],
      );
      await c.setToday('context-hub', seedKey(_seeds, 2), true);
      await settleRows(t);
      await press(t, at('today-close'));
      for (final i in [0, 1, 2]) {
        expect(at('day-close-pick-${_tag(i)}'), findsOneWidget, reason: '$i');
      }
      // 1つは外す。答えなかったものは「明日も」のまま。
      await press(t, at('day-close-pick-${_tag(1)}-1'));
      await press(t, at('day-close-submit'));
      await settleRows(t);
      expect(at('today-closed'), findsOneWidget);
      expect(at('today-carry'), findsNothing);
      expect(picks(c), unorderedEquals(['会場の見積もりを頼む', '冊子の表紙を決める']));
      expect(c.today.keep, {seedKey(_seeds, 0), seedKey(_seeds, 2)});
      expect(c.today.carry, isEmpty);

      ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
      await press(t, at('today-close-cancel'));
      await settleRows(t);
      expect(access.requests, isEmpty);
      expect(picks(c), ['冊子の表紙を決める']);
      for (final i in [0, 1]) {
        expect(at('today-carried-${_tag(i)}'), findsOneWidget, reason: '$i');
      }
      expect(c.today.keep, isEmpty);
    });

    testWidgets('締めた案内の「取り消す」でも、選んでいた3つとひとことが戻る', (t) async {
      final (c, access) = await startToday(t);
      await c.setToday('context-hub', seedKey(_seeds, 0), true);
      await settleRows(t);
      await press(t, at('today-close'));
      await press(t, at('day-close-pick-${_tag(0)}-1'));
      await t.enterText(at('day-close-note'), '見積もりから');
      await t.pump();
      await press(t, at('day-close-submit'));
      expect(c.today.isEmpty, isTrue);
      await undo(t);
      expect(access.requests, isEmpty);
      expect(picks(c), ['会場の見積もりを頼む']);
      expect(at('today-row-${_tag(0)}'), findsOneWidget);
      await press(t, at('today-close'));
      expect(
        t.widget<TextField>(at('day-close-note')).controller!.text,
        '見積もりから',
      );
    });

    testWidgets('締めた後も、足す・選ぶ・今日やることから外すことができる', (t) async {
      final (c, access) = await startToday(t);
      await c.setToday('context-hub', seedKey(_seeds, 0), true);
      await settleRows(t);
      await press(t, at('today-close'));
      await press(t, at('day-close-submit'));
      await settleRows(t);
      expect(at('today-closed'), findsOneWidget);
      ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      expect(picks(c), ['会場の見積もりを頼む', '花を買う']);
      expect(at('today-closed'), findsOneWidget);
      ScaffoldMessenger.of(t.element(at('today-closed'))).clearSnackBars();
      await press(t, at('today-pick'));
      await settleRows(t);
      await press(t, at('pick-row-${_tag(1)}'));
      await press(t, at('pick-done'));
      await settleRows(t);
      expect(at('today-row-${_tag(1)}'), findsOneWidget);
      expect(at('today-pick'), findsOneWidget);

      // 締めを取り消すと、締める前のものに、締めた後に選んだものを足して残す。
      await press(t, at('today-close-cancel'));
      await settleRows(t);
      expect(picks(c), ['会場の見積もりを頼む', '花を買う', '案内の文を直す']);
      expect(access.sent.map((d) => d.meta['kind']), ['action']);
    });

    testWidgets('前の締めの反映を待っている間は、締められない理由を伝える', (t) async {
      final (_, access) = await startToday(
        t,
        change: (files) => withDayClose(
          files,
          'DAY-01KAXQZ0000000000000000001',
          _on(-1),
          '電話から始める',
        ),
      );
      expect(t.widget<SelectableText>(at('day-note-text')).data, '電話から始める');
      await press(t, at('day-note-dismiss'));
      ScaffoldMessenger.of(t.element(at('today-close'))).clearSnackBars();
      await press(t, at('today-close'));
      expect(at('day-close-dialog'), findsNothing);
      expect(noticeText(t), 'ひとことを消す依頼の反映を待っています。反映されると、締められます。');
      expect(access.requests, hasLength(1));
    });

    testWidgets('締める画面には、どの日を締めるかを出し、できたことは書いたメモだけを数える', (t) async {
      final (_, access) = await startToday(t);
      await t.enterText(at('next-quick-add'), '花を買う');
      await t.pump();
      await press(t, at('next-quick-submit'));
      await settleRows(t);
      await press(t, at('today-close'));
      expect(
        find.descendant(
          of: at('day-close-dialog'),
          matching: find.text('今日（${monthDay(hubToday())}）を締める'),
        ),
        findsOneWidget,
      );
      // 足したやることは、書いたメモには数えない。
      expect(at('day-close-memos'), findsNothing);
      expect(access.requests, hasLength(1));
    });

    testWidgets('保存している間に画面を移っても、締め終わったことと残したひとことを失わない', (t) async {
      final (c, access) = await startToday(t);
      await c.setToday('context-hub', seedKey(_seeds, 0), true);
      await settleRows(t);
      await press(t, at('today-close'));
      await press(t, at('day-close-pick-${_tag(0)}-1'));
      await t.enterText(at('day-close-note'), '見積もりから');
      await t.pump();
      access.delay = const Duration(seconds: 2);
      await t.tap(at('day-close-submit'));
      await passTime(t, const Duration(milliseconds: 500));
      // 保存を待つ間は、もう一度は始められない。
      if (at('today-close').evaluate().isNotEmpty) {
        await t.tap(at('today-close'));
        await passTime(t, const Duration(milliseconds: 300));
        expect(at('day-close-dialog'), findsNothing);
        expect(noticeText(t), '締めを保存しています。終わってから、もう一度押してください。');
      }
      await passTime(t, const Duration(seconds: 8));
      access.delay = Duration.zero;
      await settleRows(t);
      expect(access.sent.single.body.trim(), '見積もりから');
      expect(c.today.isEmpty, isTrue);
      expect(at('today-closed'), findsOneWidget);
    });

    testWidgets('締める画面を外側や×で閉じると書きかけを残してそう伝え、「やめる」で消す', (t) async {
      final (_, access) = await startToday(t);
      await press(t, at('today-close'));
      expect(
        find.descendant(
          of: at('day-close-dialog'),
          matching: find.text('片付けたものは、まだありません。'),
        ),
        findsOneWidget,
      );
      await t.enterText(at('day-close-note'), '書きかけのひとこと');
      await t.pump();
      await t.tapAt(const Offset(5, 5));
      await settleRows(t);
      expect(at('day-close-dialog'), findsNothing);
      const kept = '書いたひとことは、残してあります。「今日を締める」から続けて書けます。';
      expect(noticeText(t), kept);
      ScaffoldMessenger.of(t.element(at('today-close'))).clearSnackBars();
      await press(t, at('today-close'));
      await press(
        t,
        find.descendant(
          of: at('day-close-dialog'),
          matching: find.byType(IconButton),
        ),
      );
      expect(noticeText(t), kept);
      ScaffoldMessenger.of(t.element(at('today-close'))).clearSnackBars();
      // 設定を開いて戻っても残る。
      await openPage(t, 'settings');
      await openPage(t, 'home');
      await press(t, at('today-close'));
      expect(
        t.widget<TextField>(at('day-close-note')).controller!.text,
        '書きかけのひとこと',
      );
      await press(t, at('day-close-cancel'));
      await press(t, at('today-close'));
      expect(
        t.widget<TextField>(at('day-close-note')).controller!.text,
        isEmpty,
      );
      expect(access.requests, isEmpty);
    });
  });

  group('そのほかの欄', () {
    testWidgets('期日が近いものは5件まで並べ、「ほかN件」で残りを開く', (t) async {
      final seeds = [
        for (var i = 0; i < 8; i++)
          Seed('期日の近い項目$i', day: i + 1, marks: dueMark(_on(i ~/ 4))),
      ];
      await startToday(t, seeds: seeds);
      expect(at('today-near'), findsOneWidget);
      for (var i = 0; i < 8; i++) {
        expect(
          at('next-row-${seedTag(seeds, i)}'),
          i < 5 ? findsWidgets : findsNothing,
          reason: '$i',
        );
      }
      expect(
        find.descendant(of: at('today-near-more'), matching: find.text('ほか3件')),
        findsOneWidget,
      );
      await press(t, at('today-near-more'));
      expect(topTitle(t), '今日');
      expect(at('today-near-more'), findsNothing);
      expect(at('next-row-${seedTag(seeds, 7)}'), findsWidgets);
    });

    testWidgets('期日の近い「まだ決めていないこと」も並べ、押すと右の欄で決められる', (t) async {
      final seeds = [
        const Seed('会場の見積もりを頼む'),
        Seed(
          '会場はどちらにするか',
          day: 2,
          kind: SeedKind.question,
          marks: dueMark(_on(-1)),
        ),
      ];
      await startToday(t, seeds: seeds);
      await openNextRow(t, seedTag(seeds, 1));
      expect(
        find.descendant(
          of: at('next-pane'),
          matching: find.textContaining('決まった'),
        ),
        findsWidgets,
      );
      // 期日の過ぎたものがあるのに、「急ぐものはない」とは言わない。
      expect(find.textContaining('急ぐものはありません'), findsNothing);
    });

    testWidgets('確認は1日に1件だけ出し、答えるか「あとで」にすると、残りの件数だけにする', (t) async {
      for (final name in ['retry', 'later']) {
        final (c, access) = await startToday(
          t,
          change: (_) => confirmVault(),
          size: const Size(1280, 2400),
        );
        expect(at('confirm-card'), findsOneWidget);
        expect(
          find.descendant(
            of: at('today-confirm-more'),
            matching: find.text('ほかに8件'),
          ),
          findsOneWidget,
        );
        await press(t, at('confirm-$name'));
        await t.pump(HubConfirmCard.sentShown);
        await settleRows(t);
        expect(at('confirm-card'), findsNothing, reason: name);
        final line = find.descendant(
          of: at('today-confirm-open'),
          matching: find.byType(PhraseText),
        );
        // 「あとで」に回したものも、まだ答えていないので数える（左の並びと同じ件数）。
        final left = name == 'retry' ? 8 : 9;
        // あとに回しただけのときは、「答えました」とは言わない。
        expect(
          t.widget<PhraseText>(line.first).data,
          name == 'retry'
              ? '今日のぶんは答えました。ほかに$left件あります。'
              : 'あとに回しました。答えるものは、ぜんぶで$left件あります。',
        );
        expect(access.requests.length, name == 'retry' ? 1 : 0);
        expect(c.confirmCount, left);
        await press(t, at('today-confirm-open'));
        expect(topTitle(t), '確認');
        expect(at('confirm-card'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('「今日」で答えた確認を取り消すと、また同じことを聞く', (t) async {
      final (c, access) = await startToday(
        t,
        change: (_) => confirmVault(),
        size: const Size(1280, 2400),
      );
      await press(t, at('confirm-retry'));
      await t.pump(HubConfirmCard.sentShown);
      await settleRows(t);
      expect(at('confirm-card'), findsNothing);
      await undo(t);
      expect(access.requests, isEmpty);
      expect(c.confirmCount, 9);
      expect(at('confirm-retry'), findsOneWidget);
    });

    testWidgets('キーで確認に答えると、替わって出た行に止まる', (t) async {
      await startToday(
        t,
        change: (_) => confirmVault(),
        size: const Size(1280, 2400),
      );
      t
          .widget<ButtonStyleButton>(at('confirm-retry'))
          .focusNode!
          .requestFocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      await t.pump(HubConfirmCard.sentShown);
      await settleRows(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(topTitle(t), '確認');
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('12時間より長く反映がないと、いちばん上に出し、反映の様子を開ける', (t) async {
      const index = '90_system/review/index.json';
      final listed = DateTime.now().toUtc().subtract(const Duration(hours: 13));
      final (c, _) = await startToday(
        t,
        change: (files) => {
          ...files,
          index: jsonEncode({
            ...jsonDecode(files[index]!) as Map,
            'generated_at': listed.toIso8601String(),
          }),
        },
      );
      // サンプルにはMac miniがないので、遅れを数えない。
      expect(at('today-late'), findsNothing);
      await c.activate(const VaultLocation('vault', '見本のVault'));
      await settleRows(t);
      expect(at('today-late'), findsOneWidget);
      expect(
        t.getTopLeft(at('today-late')).dy,
        lessThan(t.getTopLeft(at('today')).dy),
      );
      await press(t, at('today-late-open'));
      expect(at('sync-panel'), findsOneWidget);
    });

    // 電話では、プロジェクトの画面の「最近のメモ」に、同じ行を出す。
    for (final (size, page) in const [
      (Size(1280, 1600), null),
      (Size(390, 4000), 'project:context-hub'),
    ]) {
      testWidgets('最近のメモは、長くても、日付と「反映待ち」が切れない（幅${size.width.toInt()}）', (
        t,
      ) async {
        final long = '会場の人と電話で話した。${'机の数と並べ方は前の日までに決める。' * 6}',
            at = '${_on(-1)}T03:00:00.000Z';
        final (c, _) = await startToday(
          t,
          size: size,
          change: (files) => {
            ...withMemoList(files, [
              Memo(901, long, at: at, project: 'context-hub'),
              Memo(902, '短いメモ', at: at, project: 'context-hub'),
            ]),
            'Input/${req(op1)}.md': capture(
              op1,
              '$long（2通目）',
              at: at,
              extra: const {'project': 'context-hub'},
            ),
          },
        );
        if (page != null) await openDirect(t, page);

        /// 行に出した文ごとの、文と、終わりが切れたか。
        List<(String, bool)> shown(HubRecord memo) => [
          for (final p in t.renderObjectList<RenderParagraph>(
            find.descendant(
              of: find.byKey(ValueKey('memo-line-${memo.id}')),
              matching: find.byType(RichText),
            ),
          ))
            (
              p.text.toPlainText().replaceAll('\u2060', ''),
              p.didExceedMaxLines,
            ),
        ];
        HubRecord memo(String start) => c.repository!.recentMemos
            .map((m) => m.shown)
            .firstWhere((r) => r.body.startsWith(start));
        final pending = c.repository!.pendingMemos.single;
        for (final (record, written) in [
          (pending, '昨日・反映待ち'),
          (memo('会場の人と'), '昨日'),
        ]) {
          final [(words, cut), line] = shown(record);
          expect(words, startsWith('会場の人と電話で話した。'));
          expect(cut, isTrue, reason: '見本の文が短く、切れていない');
          expect(line, (written, false));
        }
        // 入りきる文は、前と同じく、文の続きに日付を添える。
        expect(shown(memo('短いメモ')), [('短いメモ\u3000昨日', false)]);
      });
    }

    testWidgets('まだ何も書いていなければ、書くところへ案内する', (t) async {
      await startToday(
        t,
        change: (files) => {
          for (final MapEntry(:key, :value) in files.entries)
            if (!key.startsWith('00_inbox/') &&
                !key.startsWith('10_projects/') &&
                !key.startsWith('30_') &&
                !key.startsWith('90_system/now-items/') &&
                key != '90_system/unassigned-actions.json')
              key: value,
        },
      );
      expect(at('today-start'), findsOneWidget);
      expect(at('today-blank'), findsOneWidget);
      expect(at('today-continue'), findsNothing);
      expect(at('today-close'), findsNothing);
      expect(at('today-memos-empty'), findsOneWidget);
      await press(t, at('today-write'));
      expect(at('memo-text'), findsOneWidget);
    });

    testWidgets('狭い画面では、行を押すと下から中身を出し、切り替えで「次の一手」へ移る', (t) async {
      final (c, _) = await startToday(t, size: _phone);
      expect(at('nav-next'), findsNothing);
      await press(t, at('today-offer-${_tag(0)}'));
      await settleRows(t);
      await openNextRow(t, _tag(0));
      expect(at('next-sheet'), findsOneWidget);
      await back(t);
      expect(at('next-sheet'), findsNothing);
      expect(topTitle(t), '今日');
      await showInNext(t, at('day-switch-1'), up: true);
      await press(t, at('day-switch-1'));
      expect(topTitle(t), '次の一手');
      await back(t);
      expect(topTitle(t), '今日');
      expect(picks(c), ['会場の見積もりを頼む']);
    });
  });
}
