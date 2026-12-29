import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'confirm_page_test.dart'
    show answer, at, phone, request, settleCard, startConfirm, text;
import 'confirm_vault.dart';
import 'item_questions_test.dart' show withQuestion;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'today_page_test.dart' show startToday;

const _enter = LogicalKeyboardKey.enter, _space = LogicalKeyboardKey.space;
final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);

/// キーを押し続ける（1回押してから、[repeats]回くり返しが届く）。
Future<void> _holdKey(
  WidgetTester t,
  LogicalKeyboardKey key, {
  int repeats = 40,
}) async {
  await t.sendKeyDownEvent(key);
  for (var i = 0; i < repeats; i++) {
    await t.pump(const Duration(milliseconds: 50));
    await t.sendKeyRepeatEvent(key);
  }
  await t.sendKeyUpEvent(key);
  await settleCard(t);
}

/// 同じところを、続けて2回押す。
Future<void> _twice(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.pumpAndSettle();
  final center = t.getCenter(target);
  await t.tapAt(center);
  await t.pump(const Duration(milliseconds: 100));
  await t.tapAt(center);
  await settleCard(t);
}

/// メモを書く画面を開く（⌘N）。
Future<void> _write(WidgetTester t) async {
  await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await t.sendKeyEvent(LogicalKeyboardKey.keyN);
  await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
}

/// 「確認」と「今日」で、続けて押した・押し続けた・すぐ別のことを始めたときに、見ていない別のものへ答えないことを確かめる。
void main() {
  group('キーボード', () {
    testWidgets('答えた直後にメモを書き始めたら、そこに止まったままにし、見えていない次のカードへは答えない', (t) async {
      final (_, access) = await startConfirm(t);
      await focusOn(t, 'confirm-retry');
      await t.sendKeyEvent(_enter);
      await t.pump(const Duration(milliseconds: 50));
      expect(access.requests, hasLength(1));
      await _write(t);
      await settleCard(t);
      expect(focusedIn('memo-text'), isTrue);
      for (final key in [_space, _enter]) {
        await t.sendKeyEvent(key);
        await settleCard(t);
      }
      expect(access.requests, hasLength(1));
      expect(focusedIn('memo-text'), isTrue);
    }, variant: _mac);

    testWidgets('答えた直後に「今日やることを足す」へ移ったら、そこに止まったままにする', (t) async {
      final (_, access) = await startConfirm(t);
      await openPage(t, 'home');
      await focusOn(t, 'confirm-retry');
      await t.sendKeyEvent(_enter);
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(at('next-quick-add'));
      await settleCard(t);
      expect(access.requests, hasLength(1));
      expect(focusedIn('next-quick-add'), isTrue);
    }, variant: _mac);

    testWidgets('候補をやることにした直後にメモを書き始めたら、そこに止まったままにする', (t) async {
      const seeds = [
        Seed('自分のやること'),
        Seed('候補一', kind: SeedKind.unverified, day: 2),
        Seed('候補二', kind: SeedKind.unverified, day: 3),
      ];
      final (_, access) = await startNext(t, seeds);
      await openCandidates(t);
      await openNextRow(t, seedTag(seeds, 1));
      await focusOn(t, 'pane-take');
      access.delay = const Duration(milliseconds: 300);
      await t.sendKeyEvent(_enter);
      await t.pump(const Duration(milliseconds: 50));
      await _write(t);
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await settleRows(t);
      expect(access.requests, hasLength(1));
      expect(focusedIn('memo-text'), isTrue);
    }, variant: _mac);

    testWidgets('押し続けても、次のカードまでは答えない', (t) async {
      final (_, access) = await startConfirm(t);
      await focusOn(t, 'confirm-retry');
      await _holdKey(t, _enter);
      expect(access.requests, hasLength(1));
      expect(text(t, 'confirm-kind'), 'バックアップ');
      await _holdKey(t, _space);
      expect(text(t, 'confirm-kind'), 'まとめの更新が止まっています');
      expect(access.requests, hasLength(1));
    }, variant: _mac);

    testWidgets('種類の画面で丸を押し続けても、次の1件までは答えない', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-candidate'));
      await settleRows(t);
      final rings = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && '${w.key}'.contains('take-action-'),
      );
      final before = rings.evaluate().length;
      expect(before, greaterThan(2));
      await focusOn(t, (t.widget(rings.first).key! as ValueKey<String>).value);
      await _holdKey(t, _enter);
      expect(access.requests, hasLength(1));
      expect(rings, findsNWidgets(before - 1));
    }, variant: _mac);

    for (final (name, key) in [
      ('読み違い', 'pane-misread'),
      ('別のプロジェクトの話', 'pane-wrong-project'),
    ]) {
      testWidgets('候補の「$name」で開いた確かめる画面に止まり、やめると右の欄へ戻る', (t) async {
        const seeds = [
          Seed('自分のやること'),
          Seed('候補一', kind: SeedKind.unverified, day: 2),
        ];
        final (_, access) = await startNext(t, seeds);
        await openCandidates(t);
        await openNextRow(t, seedTag(seeds, 1));
        await focusOn(t, key);
        await t.sendKeyEvent(_enter);
        await t.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        expect(dialog, findsOneWidget);
        // Tabは、開いた画面の中を動く。
        await t.sendKeyEvent(LogicalKeyboardKey.tab);
        await t.pumpAndSettle();
        final now = FocusManager.instance.primaryFocus!.context!;
        expect(now.findAncestorWidgetOfExactType<AlertDialog>(), isNotNull);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settleRows(t);
        expect(dialog, findsNothing);
        expect(access.requests, isEmpty);
        expect(focusedIn('next-pane'), isTrue);
      }, variant: _mac);
    }

    testWidgets('「もう少し待つ」と「戻る」で答えが入れ替わったら、最初の答えに止まる', (t) async {
      final (_, access) = await startConfirm(t);
      await openCard(t, '見直す日が来た返事待ち');
      await focusOn(t, 'confirm-wait');
      await t.sendKeyEvent(_enter);
      await settleCard(t);
      expect(focusedIn('confirm-days-3'), isTrue);
      await focusOn(t, 'confirm-back');
      await t.sendKeyEvent(_enter);
      await settleCard(t);
      expect(focusedIn('confirm-came'), isTrue);
      expect(access.requests, isEmpty);
    }, variant: _mac);

    testWidgets('方針の「ぜんぶ外す」を押したら、確かめるボタンに止まる', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-policy'));
      await settleRows(t);
      await focusOn(t, 'policy-drop-rest');
      await t.sendKeyEvent(_enter);
      await t.pumpAndSettle();
      expect(focusedIn('policy-drop-sure'), isTrue);
      await focusOn(t, 'policy-drop-cancel');
      await settleRows(t);
      await t.sendKeyEvent(_enter);
      await t.pumpAndSettle();
      expect(focusedIn('policy-drop-rest'), isTrue);
      expect(access.requests, isEmpty);
    }, variant: _mac);

    testWidgets('「今日やる」「今日もやる」をキーで選んだら、選んだ行に止まる', (t) async {
      const seeds = [Seed('一つ目'), Seed('二つ目', day: 2), Seed('三つ目', day: 3)];
      final (c, _) = await startToday(t, seeds: seeds);
      await focusOn(t, 'today-offer-${seedTag(seeds, 1)}');
      await t.sendKeyEvent(_enter);
      await settleRows(t);
      expect(c.today.picks, hasLength(1));
      expect(focusedIn('today-row-${seedTag(seeds, 1)}'), isTrue);
    }, variant: _mac);

    testWidgets('書いた文のある欄からも、文の端で矢印を押せば出られる', (t) async {
      await startToday(t);
      await t.tap(at('next-quick-add'));
      await t.enterText(at('next-quick-add'), '牛乳');
      final field = t.widget<TextField>(at('next-quick-add')).controller!;
      Future<void> press(LogicalKeyboardKey key) async {
        await t.sendKeyEvent(key);
        await t.pumpAndSettle();
      }

      field.selection = const TextSelection.collapsed(offset: 1);
      await t.pump();
      await press(LogicalKeyboardKey.arrowUp);
      expect(focusedIn('next-quick-add'), isTrue);
      field.selection = const TextSelection.collapsed(offset: 0);
      await t.pump();
      await press(LogicalKeyboardKey.arrowUp);
      expect(focusedIn('next-quick-add'), isFalse);
      expect(field.text, '牛乳');
      // 変換の途中では、欄から出ない。
      await t.tap(at('next-quick-add'));
      await t.pump();
      field.value = const TextEditingValue(
        text: '牛乳',
        selection: TextSelection.collapsed(offset: 2),
        composing: TextRange(start: 0, end: 2),
      );
      await t.pump();
      await press(LogicalKeyboardKey.arrowDown);
      expect(focusedIn('next-quick-add'), isTrue);
    }, variant: _mac);
  });

  group('続けて押した2回目', () {
    testWidgets('「もう少し待つ」を続けて押しても、替わって出た日付では送らない', (t) async {
      final (_, access) = await startConfirm(t);
      await openCard(t, '見直す日が来た返事待ち');
      await _twice(t, at('confirm-wait'));
      expect(access.requests, isEmpty);
      expect(at('confirm-days-3'), findsOneWidget);
      // 少し後なら、選べる。
      await answer(t, 'days-7');
      expect(request(access), containsPair('operation', 'item-schedule'));
    });

    testWidgets('方針の「ぜんぶ外す」を続けて押しても、確かめを飛ばさない', (t) async {
      final (_, access) = await startConfirm(t);
      await press(t, at('confirm-group-policy'));
      await settleRows(t);
      final rest = at('policy-drop-rest');
      final spot = t.getTopLeft(rest) + const Offset(12, 14);
      await t.tapAt(spot);
      await t.pump(const Duration(milliseconds: 100));
      await t.tapAt(spot);
      await t.pump(const Duration(milliseconds: 100));
      final sure = at('policy-drop-sure');
      expect(sure, findsOneWidget);
      await t.tapAt(t.getCenter(sure));
      await settleRows(t);
      expect(access.requests, isEmpty);
      await press(t, sure);
      await settleRows(t);
      expect(access.requests, hasLength(3));
    });

    testWidgets('「今回の答え」の「取り消す」を続けて押しても、上がってきた別の答えは取り消さない', (t) async {
      final (_, access) = await startConfirm(t);
      await answer(t, 'retry');
      await openCard(t, 'また読む日');
      await answer(t, 'read');
      expect(access.requests, hasLength(2));
      final last = access.requests.keys.last;
      ScaffoldMessenger.of(t.element(at('confirm-count'))).clearSnackBars();
      await _twice(t, at('answer-cancel-$last'));
      expect(access.requests, hasLength(1));
      expect(access.requests.keys.single, isNot(last));
    });

    testWidgets('「反映待ち」の「取り消す」を続けて押しても、上がってきた別の依頼は取り消さない', (t) async {
      const seeds = [Seed('一つ目'), Seed('二つ目', day: 2), Seed('三つ目', day: 3)];
      final (_, access) = await startNext(t, seeds);
      for (final i in [0, 1, 2]) {
        await press(t, at('resolve-${seedTag(seeds, i)}'));
        await settleRows(t);
      }
      expect(access.requests, hasLength(3));
      await press(t, at('nav-sync'));
      final top = find
          .byWidgetPredicate((w) => '${w.key}'.contains('sync-withdraw-'))
          .first;
      await _twice(t, top);
      expect(access.requests, hasLength(2));
      // どれを取り消したのかを、案内で言う。
      expect(noticeText(t), matches(RegExp(r'^「.つ目」を取り消しました。$')));
    });

    testWidgets('前の日の残りの「外す」を続けて押しても、次の1件は外さない', (t) async {
      const seeds = [Seed('一つ目'), Seed('二つ目', day: 2), Seed('三つ目', day: 3)];
      final (c, _) = await startToday(
        t,
        seeds: seeds,
        before: (access) => access.states['settings.json'] = leftFromYesterday(
          seeds,
          [0, 1, 2],
        ),
      );
      expect(c.today.carry, hasLength(3));
      await _twice(t, at('today-drop-${seedTag(seeds, 0)}'));
      expect(c.today.carry, hasLength(2));
      await _twice(t, at('today-keep-${seedTag(seeds, 1)}'));
      expect(c.today.picks, hasLength(1));
      expect(c.today.carry, hasLength(1));
    });

    testWidgets('「ほかに」を続けて押しても、替わって出た「確認」の答えには当たらない', (t) async {
      final (_, access) = await startConfirm(t);
      await openPage(t, 'home');
      await t.ensureVisible(at('today-confirm-more'));
      await t.pumpAndSettle();
      await t.tap(at('today-confirm-more'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(topTitle(t), '確認');
      await t.tap(at('confirm-retry'));
      await t.pump(const Duration(milliseconds: 50));
      expect(access.requests, isEmpty);
      await t.pump(HubViewState.shiftHold);
      await answer(t, 'retry');
      expect(access.requests, hasLength(1));
    });

    testWidgets('候補を確定している間は、「今日やる」を受けない', (t) async {
      const seeds = [
        Seed('自分のやること'),
        Seed('候補一', kind: SeedKind.unverified, day: 2),
      ];
      final (c, access) = await startNext(t, seeds);
      await openCandidates(t);
      await openNextRow(t, seedTag(seeds, 1));
      final today = at('today-${seedTag(seeds, 1)}');
      expect(t.widget<OutlinedButton>(today).enabled, isTrue);
      access.delay = const Duration(milliseconds: 300);
      await t.tap(at('pane-take'));
      await t.pump(const Duration(milliseconds: 50));
      expect(t.widget<OutlinedButton>(today).enabled, isFalse);
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await settleRows(t);
      expect(access.requests, hasLength(1));
      expect(c.today.isEmpty, isTrue);
    });
  });

  group('画面のキーボード', () {
    for (final (size, keyboard) in [
      (phone, 336.0),
      (const Size(360, 640), 280.0),
      (const Size(844, 390), 210.0),
      // タブレット（広い並び）。
      (const Size(1280, 800), 380.0),
    ]) {
      testWidgets(
        '${size.width.toInt()}×${size.height.toInt()}: 質問に書いて答える間、欄が隠れない',
        (t) async {
          await startConfirm(
            t,
            size: size,
            files: withQuestion(
              confirmVault(),
              ConfirmSeed.asked.index,
              question: {
                'ask_id': ulidId('QST', 1),
                'state': 'open',
                'text': '掲示の大きさはどうしますか',
                'choices': <String>['A3', 'A2'],
                'by': 'claude-code',
                'asked_on': addScheduleDays(hubToday(), -1),
              },
            ),
          );
          await openCard(t, 'Claude Codeからの質問');
          await t.ensureVisible(at('confirm-words'));
          await t.pumpAndSettle();
          await t.tap(at('confirm-words'));
          await t.pump();
          t.view.viewInsets = FakeViewPadding(bottom: keyboard);
          addTearDown(t.view.resetViewInsets);
          await t.pumpAndSettle();
          final body = t.getRect(find.byType(HubView)),
              field = t.getRect(at('confirm-words'));
          expect(body.bottom, size.height - keyboard);
          expect(field.bottom, lessThanOrEqualTo(body.bottom));
          expect(field.top, greaterThanOrEqualTo(body.top));
          expect(t.takeException(), isNull);
        },
      );
    }
  });
}
