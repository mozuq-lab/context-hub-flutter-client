import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart'
    show unassignedScope;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart' show nextDate;
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/look.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'due_load_worked_test.dart' show withDueLoad;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart';
import 'unassigned_proposals_test.dart' show inboxFiles, sample;
import 'widget_test.dart' show MemoryUIAccess;

const _wide = Size(1280, 1600), _phone = Size(390, 844);

/// 今日から[days]日後（日本時間）。画面は実際の時刻で動くので、期日も今日から数える。
String _day(int days) => addScheduleDays(hubToday(), days);

/// 狭い画面の、下から出る面。
final _sheet = find.byKey(const Key('next-sheet'));
Finder _inSheet(Finder finder) => find.descendant(of: _sheet, matching: finder);

/// 見出しに出ている「次の一手」の件数。
int _count(WidgetTester tester) => int.parse(
  tester
      .widget<Text>(find.byKey(const Key('next-count')))
      .data!
      .replaceFirst('件', ''),
);

Future<void> _escape(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.escape);
  await tester.pumpAndSettle();
}

void main() {
  final undo = find.widgetWithText(SnackBarAction, '取り消す'),
      mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  group('右の欄', () {
    const seeds = [
      Seed('掲示の文面を決める'),
      Seed('会場に電話する'),
      Seed('駐車場の台数を確かめる', kind: SeedKind.summary),
    ];

    testWidgets('行を押すと中身と操作が出て、別の行に入れ替わり、閉じると候補に戻る', (tester) async {
      await startNext(tester, seeds);
      final pane = find.byKey(const Key('next-pane'));
      Finder inPane(Finder finder) =>
          find.descendant(of: pane, matching: finder);
      // 何も選んでいないときは、AIが拾った候補を出す。
      expect(inPane(find.byKey(const Key('next-pane-candidates'))), findsOne);
      expect(inPane(find.text('駐車場の台数を確かめる')), findsOne);

      await openNextRow(tester, seedTag(seeds, 0));
      expect(inPane(find.text('掲示の文面を決める')), findsOne);
      expect(inPane(find.text('自分のやること')), findsOne);
      expect(inPane(find.byKey(const Key('pane-project'))), findsOne);
      for (final key in ['pane-done', 'pane-due']) {
        expect(inPane(find.byKey(Key(key))), findsOne);
      }
      expect(find.byKey(const Key('next-pane-candidates')), findsNothing);

      await openNextRow(tester, seedTag(seeds, 1));
      expect(inPane(find.text('会場に電話する')), findsOne);
      expect(inPane(find.text('掲示の文面を決める')), findsNothing);

      await press(tester, find.byKey(const Key('pane-close')));
      expect(inPane(find.byKey(const Key('next-pane-candidates'))), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AIが拾った行には、もとのメモを添え、押すと記録を開く', (tester) async {
      await startNext(tester, seeds);
      await openRow(tester, find.byKey(Key('next-row-${seedTag(seeds, 2)}')));
      // 作業の記録から拾った行を、自分のメモから拾ったものと読み違えない。
      expect(find.text('AIの作業の記録から拾った候補'), findsOne);
      final source = find.byKey(const Key('source-record'));
      expect(source, findsOne);
      await press(tester, source);
      expect(topTitle(tester), isNot('次の一手'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Escで、足す欄・右の欄・候補の一覧の順に1つずつ閉じる', (tester) async {
      await startNext(tester, seeds);
      await openCandidates(tester);
      expect(find.byKey(const Key('next-candidates-note')), findsOne);
      await openRow(tester, find.byKey(Key('next-row-${seedTag(seeds, 2)}')));
      expect(find.byKey(const Key('pane-take')), findsOne);
      await _escape(tester);
      expect(find.byKey(const Key('pane-take')), findsNothing);
      expect(find.byKey(const Key('next-candidates-note')), findsOne);
      await _escape(tester);
      expect(find.byKey(const Key('next-candidates-note')), findsNothing);

      await openNextRow(tester, seedTag(seeds, 0));
      await press(tester, find.byKey(const Key('next-quick-add')));
      await tester.enterText(find.byKey(const Key('next-quick-add')), '途中の文');
      await _escape(tester);
      // 書きかけの文と、選んでいた行は残る。
      expect(
        FocusManager.instance.primaryFocus?.context?.widget,
        isNot(isA<EditableText>()),
      );
      expect(find.text('途中の文'), findsOne);
      expect(find.byKey(const Key('pane-done')), findsOne);
      await _escape(tester);
      expect(find.byKey(const Key('pane-done')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('完了を送った行は、反映されるまで残して示し、件数には数えない', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      expect(_count(tester), 2);
      await openNextRow(tester, seedTag(seeds, 0));
      await press(tester, find.byKey(const Key('pane-done')));
      expect(access.sent.single.meta['action'], 'resolve');
      expect(access.sent.single.meta['item_key'], seedKey(seeds, 0));
      expect(_count(tester), 1);
      expect(find.byKey(Key('next-row-${seedTag(seeds, 0)}')), findsOne);
      expect(find.text('反映待ち'), findsOne);
      // 送った行では、同じ操作をもう一度出さず、1件ずつ取り消せるようにする。
      expect(find.byKey(const Key('pane-done')), findsNothing);
      final id = access.requests.keys.single;
      expect(find.byKey(Key('pane-pending-$id')), findsOne);
      await press(tester, find.byKey(Key('pane-withdraw-$id')));
      expect(access.requests, isEmpty);
      expect(_count(tester), 2);
      expect(find.byKey(const Key('pane-done')), findsOne);
      expect(tester.takeException(), isNull);
    });
  });

  group('期日の札', () {
    testWidgets('日を1回押すだけで変え、「必ず」はそのまま保つ', (tester) async {
      final seeds = [Seed('申請書を出す', marks: dueMark(_day(5), firmness: 'firm'))];
      final (_, access) = await startNext(tester, seeds);
      await openNextRow(tester, seedTag(seeds, 0));
      expect(find.byKey(const Key('pane-due-choices')), findsNothing);
      await press(tester, find.byKey(const Key('pane-due')));
      await press(tester, find.byKey(Key('pane-due-${_day(1)}')));
      final meta = access.sent.single.meta;
      expect(meta['operation'], 'item-schedule');
      expect('${meta['due']}', _day(1));
      // 「必ず」は送らない（送らなければ、本体は今の印を保つ）。
      expect(meta.containsKey('firmness'), isFalse);
      // 選び終えたら畳み、反映を待っていることを示す。
      expect(find.byKey(const Key('pane-due-choices')), findsNothing);
      expect(find.text('期日・見直す日は、まだ反映されていません。'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('0時から1日の区切りまでは、「明日」にどの日かを添え、その日を送る', (tester) async {
      addTearDown(() => hubNow = DateTime.now);
      hubNow = () => DateTime.parse('2026-12-31T00:30:00+09:00');
      final seeds = [Seed('申請書を出す', marks: dueMark(_day(5)))];
      final (_, access) = await startNext(tester, seeds);
      expect(hubToday(), '2026-12-30');
      await openNextRow(tester, seedTag(seeds, 0));
      await press(tester, find.byKey(const Key('pane-due')));
      expect(find.text('今日（12月30日）'), findsOne);
      await press(tester, find.text('明日（12月31日）'));
      expect('${access.sent.single.meta['due']}', '2026-12-31');
      expect(tester.takeException(), isNull);
    });

    testWidgets('新しい期日より後の見直す日は外し、期日だけを外すこともできる', (tester) async {
      final seeds = [
        Seed('資料を直す', marks: dueMark(_day(9), review: _day(4))),
        Seed('見積もりを頼む', marks: dueMark(_day(9), review: _day(0))),
      ];
      final (_, access) = await startNext(tester, seeds);
      // 見直す日まで休ませている行は、畳んだ中にある。
      await showInNext(tester, find.byKey(const Key('next-resting')));
      await press(tester, find.byKey(const Key('next-resting')));
      await openNextRow(tester, seedTag(seeds, 0));
      await press(tester, find.byKey(const Key('pane-due')));
      await press(tester, find.byKey(Key('pane-due-${_day(1)}')));
      expect('${access.sent.last.meta['due']}', _day(1));
      expect(access.sent.last.meta['review_after'], isNull);

      await openNextRow(tester, seedTag(seeds, 1));
      await press(tester, find.byKey(const Key('pane-due')));
      await press(tester, find.byKey(const Key('pane-due-none')));
      expect(access.sent.last.meta['item_key'], seedKey(seeds, 1));
      expect(access.sent.last.meta['due'], isNull);
      expect('${access.sent.last.meta['review_after']}', _day(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('やることの候補', () {
    const seeds = [
      Seed('自分で足したこと'),
      Seed('庭の柵を直す', kind: SeedKind.summary, day: 2),
      Seed('壁の色を選ぶ', kind: SeedKind.unverified, day: 3),
      Seed('網戸を張り替える', kind: SeedKind.proposal, day: 4),
      Seed('保険の書類を送る', kind: SeedKind.summary, project: unassignedScope),
    ];

    testWidgets('まん中の一覧に混ぜず、丸を1回押すと自分のやることになる（12秒は取り消せる）', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      expect(_count(tester), 1);
      await openCandidates(tester);
      for (final i in [1, 2, 4]) {
        expect(find.byKey(Key('next-row-${seedTag(seeds, i)}')), findsOne);
      }
      expect(find.text('網戸を張り替える'), findsOne);
      expect(find.text('自分で足したこと'), findsNothing);

      final row = find.byKey(Key('next-row-${seedTag(seeds, 1)}'));
      final ring = find.descendant(
        of: row,
        matching: find.byWidgetPredicate(
          (w) => w.key.toString().contains('take-action-'),
        ),
      );
      await press(tester, ring.first);
      final sent = access.sent.single;
      expect(sent.meta['kind'], 'action');
      expect(sent.meta['project'], 'context-hub');
      expect(sent.body.trim(), '庭の柵を直す');
      expect(find.byKey(const Key('action-dialog')), findsNothing);
      expect(find.textContaining('「庭の柵を直す」を、自分のやることにしました。'), findsOne);
      expect(row, findsNothing);
      // 確定した行は、反映されるまでも、まん中の一覧に「反映待ち」として並ぶ。
      await press(tester, find.byKey(const Key('confirm-group-back')));
      expect(_count(tester), 2);
      expect(
        find.byKey(Key('pending-action-${access.requests.keys.single}')),
        findsOne,
      );

      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(_count(tester), 1);
      await openCandidates(tester);
      expect(row, findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('「やらない」は候補を断る依頼を送り、反映を待たずに消える。AIの提案も断れる', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      await openCandidates(tester);
      expect(find.text('やらない'), findsNWidgets(4));
      // 確かめていない読み取り・提案・プロジェクト未定の行。
      for (final i in [2, 3, 4]) {
        final drop = find.byKey(Key('candidate-drop-${seedTag(seeds, i)}'));
        await press(tester, drop);
        final meta = access.sent.single.meta;
        expect(meta['operation'], 'candidate-decline');
        expect(meta['action'], 'decline');
        expect(meta['confirmed'], true);
        expect(meta['candidates'], [
          {'project_id': seeds[i].project, 'item_key': seedKey(seeds, i)},
        ]);
        expect(access.sent.single.body.trim(), isEmpty);
        expect(
          noticeText(tester),
          '「${seeds[i].text}」を候補から外しました。Mac miniで処理されると反映されます。',
        );
        expect(drop, findsNothing);
        await tester.tap(undo);
        // 行がずれた直後に押した分は受けないので、落ち着くまで待つ。
        await settleRows(tester);
        expect(access.requests, isEmpty);
        expect(drop, findsOne);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('AIの作業の記録で確かめた次の一手は、候補を断る依頼で断れないので、「もう古い」として外す', (
      tester,
    ) async {
      final (_, access) = await startNext(tester, seeds);
      await openCandidates(tester);
      await press(
        tester,
        find.byKey(Key('candidate-drop-${seedTag(seeds, 1)}')),
      );
      final meta = access.sent.single.meta;
      expect(meta['operation'], 'item-resolution');
      expect(meta['item_key'], seedKey(seeds, 1));
      expect(meta['action'], 'exclude');
      expect(meta['reason'], 'outdated');
      expect(tester.takeException(), isNull);
    });

    testWidgets('断る依頼に対応する前の本体では、項目になっている行だけを「もう古い」として外せる', (tester) async {
      final (_, access) = await startNext(
        tester,
        seeds,
        change: withoutDeclines,
      );
      await openCandidates(tester);
      expect(find.text('やらない'), findsNWidgets(3));
      await press(
        tester,
        find.byKey(Key('candidate-drop-${seedTag(seeds, 2)}')),
      );
      final meta = access.sent.single.meta;
      expect(meta['operation'], 'item-resolution');
      expect(meta['item_key'], seedKey(seeds, 2));
      expect(meta['action'], 'exclude');
      expect(meta['reason'], 'outdated');
      expect(find.byKey(Key('next-row-${seedTag(seeds, 2)}')), findsNothing);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(find.byKey(Key('next-row-${seedTag(seeds, 2)}')), findsOne);

      await openRow(tester, find.text('網戸を張り替える'));
      expect(find.byKey(const Key('pane-proposal')), findsOne);
      expect(find.byKey(const Key('pane-drop')), findsNothing);
      expect(find.byKey(const Key('pane-take')), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('理由を伝えて外すときは、選んだ理由から始める', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      await openCandidates(tester);
      await openRow(tester, find.byKey(Key('next-row-${seedTag(seeds, 1)}')));
      await press(tester, find.byKey(const Key('pane-misread')));
      expect(find.byKey(const Key('exclude-dialog')), findsOne);
      await press(tester, find.byKey(const Key('exclude-submit')));
      expect(access.sent.single.meta['action'], 'exclude');
      expect(access.sent.single.meta['reason'], 'misread');
      expect(find.byKey(const Key('pane-misread')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('「今日やる」を押した候補は、まん中の一覧へ移る', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      expect(find.byKey(Key('next-row-${seedTag(seeds, 1)}')), findsOne);
      await openRow(tester, find.byKey(Key('next-row-${seedTag(seeds, 1)}')));
      await press(tester, find.byKey(Key('today-${seedTag(seeds, 1)}')));
      expect(c.today.picked(seedKey(seeds, 1)), isTrue);
      expect(access.requests, isEmpty);
      expect(_count(tester), 2);
      expect(find.byKey(const Key('pane-take')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('そのままでは送れない長い文は、文を直せる画面を開く', (tester) async {
      final long = [Seed('長い文${'あ' * 230}', kind: SeedKind.summary)];
      final (_, access) = await startNext(tester, long);
      await openCandidates(tester);
      await press(
        tester,
        find
            .byWidgetPredicate((w) => w.key.toString().contains('take-action-'))
            .first,
      );
      expect(find.byKey(const Key('action-dialog')), findsOne);
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('同じメモから拾った候補が続くときは、メモの文を繰り返さない', (tester) async {
      await sample(tester, MemoryUIAccess(), inboxFiles());
      await openPage(tester, 'next');
      await openCandidates(tester);
      final rows = tester.widgetList<HubRow>(find.byType(HubRow)).toList(),
          same = [
            for (final (i, r) in rows.indexed)
              if ((r.note ?? '').contains('上と同じメモから')) i,
          ];
      expect(same, isNotEmpty);
      for (final i in same) {
        // 繰り返さない行の上には、メモの文を出した行がある。
        expect(rows[i].memo, isNull);
        expect(
          rows.take(i).toList().reversed.any((r) => r.memo != null),
          isTrue,
        );
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('1つもなければ、そう伝える', (tester) async {
      await startNext(tester, const [Seed('自分で足したこと')]);
      expect(find.byKey(const Key('next-pane-empty')), findsOne);
      expect(find.byKey(const Key('next-candidates-all')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('1行で足す欄', () {
    const seeds = [Seed('自分で足したこと')];
    final field = find.byKey(const Key('next-quick-add'));

    testWidgets('Enterで足し、欄を空けて続けて書ける。足した行は反映待ちとして並ぶ', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      await press(tester, field);
      await tester.enterText(field, '  電池を買う  ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      final sent = access.sent.single;
      expect(sent.meta['kind'], 'action');
      expect(sent.meta.containsKey('project'), isFalse);
      expect(sent.body.trim(), '電池を買う');
      final id = access.requests.keys.single;
      await showInNext(tester, find.byKey(Key('pending-action-$id')));
      expect(find.byKey(Key('pending-action-$id')), findsOne);
      expect(_count(tester), 2);
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);

      // 足したばかりの行も、右の欄から取り消せる。
      await openRow(tester, find.byKey(Key('pending-action-$id')));
      expect(find.byKey(const Key('pane-pending')), findsOne);
      await press(tester, find.byKey(Key('pane-withdraw-$id')));
      // 書いた文ごと消えるので、確かめてから消す。
      expect(access.requests, hasLength(1));
      await press(tester, find.byKey(const Key('confirm-action')));
      expect(access.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('「＋」は、空なら書き始め、書いてあれば足す', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      final plus = find.byKey(const Key('next-quick-submit'));
      await press(tester, plus);
      expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
      expect(access.requests, isEmpty);
      await tester.enterText(field, '電池を買う');
      await tester.pumpAndSettle();
      await tester.tap(plus);
      // 保存が終わる前にもう一度押しても、1件だけ足す。
      await tester.tap(plus, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(access.sent.single.body.trim(), '電池を買う');
      expect(tester.takeException(), isNull);
    });

    testWidgets('長すぎる文は送らず、保存できなかった文は欄に残す', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      String written() => tester.widget<TextField>(field).controller!.text;
      Future<void> submit(String text) async {
        await tester.enterText(field, text);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await press(tester, field);
      final long = 'あ' * 201;
      await submit(long);
      expect(find.textContaining('次の一手は200文字以内で書いてください。'), findsOne);
      expect(written(), long);

      // 保存の前にVaultを読めなかった。
      access.broken = true;
      await submit('電池を買う');
      expect(access.requests, isEmpty);
      expect(find.textContaining('書いた文は、足す欄に残してあります。'), findsOne);
      expect(written(), '電池を買う');
      expect(tester.takeException(), isNull);
    });

    testWidgets('保存できたか確かめられないときは、確かめるまで次を足さず、確かめる画面へ案内する', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      await press(tester, field);
      access.unsure = true;
      await tester.enterText(field, '電池を買う');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(c.pending, hasLength(1));
      // 書き込めていて、まだ確かめられていないだけかもしれないので、同じ文を欄に残して2回足させない。
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      await tester.enterText(field, '次に足したいこと');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.textContaining('保存できたか確かめていない操作があります。'), findsOne);
      expect(tester.widget<TextField>(field).controller!.text, '次に足したいこと');
      expect(access.requests, hasLength(1));
      await press(tester, find.byKey(const Key('notice-intake')));
      expect(topTitle(tester), '送ったものの一覧');
      expect(tester.takeException(), isNull);
    });

    testWidgets('「くわしく足す」は、書いた文を持って画面を開き、やめると欄に残す', (tester) async {
      final (_, access) = await startNext(tester, seeds);
      await press(tester, field);
      await tester.enterText(field, '電池を買う');
      await tester.pumpAndSettle();
      await press(tester, find.byKey(const Key('next-add-action')));
      final text = find.descendant(
        of: find.byKey(const Key('action-text')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(text).controller.text, '電池を買う');
      await press(tester, find.byTooltip('閉じる').last);
      expect(find.byKey(const Key('action-dialog')), findsNothing);
      expect(tester.widget<TextField>(field).controller!.text, '電池を買う');

      await press(tester, find.byKey(const Key('next-add-action')));
      await press(tester, find.byKey(const Key('action-submit')));
      expect(access.sent.single.body.trim(), '電池を買う');
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('日と札で絞る', () {
    final seeds = [
      Seed('今日のもの', marks: dueMark(_day(0))),
      Seed('過ぎたもの', marks: dueMark(_day(-3), firmness: 'firm')),
      Seed('あさってのもの', marks: dueMark(_day(2))),
      Seed('先のもの', marks: dueMark(_day(20))),
      const Seed('15分のもの', marks: {'effort': 'quick'}),
      const Seed(
        '電話のもの',
        marks: {
          'contexts': ['電話'],
        },
      ),
      const Seed('何も付けていないもの'),
    ];

    testWidgets('帯の日を押すとその日だけになり、もう一度押すと戻る', (tester) async {
      await startNext(tester, seeds);
      expect(find.byKey(const Key('next-days')), findsOne);
      expect(find.byKey(const Key('next-later')), findsOne);
      final day = find.byKey(Key('next-day-${_day(2)}'));
      await press(tester, day);
      expect(find.text('あさってのもの'), findsOne);
      expect(find.text('今日のもの'), findsNothing);
      expect(find.text('何も付けていないもの'), findsNothing);
      await press(tester, day);
      expect(find.text('今日のもの'), findsOne);

      // 今日には、過ぎたものもまとめる。
      await press(tester, find.byKey(Key('next-day-${_day(0)}')));
      expect(find.text('今日のもの'), findsOne);
      expect(find.text('過ぎたもの'), findsOne);
      expect(find.text('あさってのもの'), findsNothing);
      await press(tester, find.byKey(const Key('next-day-clear')));
      expect(find.text('あさってのもの'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('手間と札で絞り、付けていないものは「…」の中から選べる', (tester) async {
      await startNext(tester, seeds);
      await press(tester, find.byKey(const Key('effort-filter-quick')));
      expect(find.text('15分のもの'), findsOne);
      expect(find.text('今日のもの'), findsNothing);
      await press(tester, find.byKey(const Key('effort-filter-all')));
      await press(tester, find.byKey(const Key('context-filter-tag-電話')));
      expect(find.text('電話のもの'), findsOne);
      expect(find.text('15分のもの'), findsNothing);
      await press(tester, find.byKey(const Key('effort-filter-all')));
      expect(find.byKey(const Key('effort-filter-none')), findsNothing);
      await press(tester, find.byKey(const Key('next-filters-more')));
      await press(tester, find.byKey(const Key('effort-filter-none')));
      expect(find.text('15分のもの'), findsNothing);
      expect(find.text('何も付けていないもの'), findsOne);
      await press(tester, find.byKey(const Key('effort-filter-all')));
      await press(tester, find.byKey(const Key('context-filter-none')));
      expect(find.text('電話のもの'), findsNothing);
      expect(find.text('何も付けていないもの'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('期日が重なる日を押すと、その日の行と、一覧には並ばないものを分けて出す', (tester) async {
      final busy = _day(2),
          many = [
            Seed('会場に電話する', marks: {...dueMark(busy), 'effort': 'hour'}),
            Seed('掲示の文面を決める', marks: dueMark(busy)),
            Seed('席の並べ方を決める', kind: SeedKind.question, marks: dueMark(busy)),
            Seed('次の会の議題', marks: dueMark(_day(3))),
          ];
      await startNext(
        tester,
        many,
        change: (files) => withDueLoad(files, maxItems: 2),
      );
      final link = find.byKey(Key('next-due-load-$busy'));
      expect(
        tester.widget<HubLink>(link).label,
        '${nextDate(busy, hubToday(), weekday: true)} 3件・手間 約1時間（目安なし2件）',
      );
      expect(find.byKey(Key('next-due-load-${_day(3)}')), findsNothing);
      expect(find.byKey(const Key('next-due-load-rule')), findsNothing);
      await press(tester, link);
      expect(find.text('会場に電話する'), findsOne);
      expect(find.text('掲示の文面を決める'), findsOne);
      expect(find.text('次の会の議題'), findsNothing);
      expect(find.byKey(const Key('next-due-load-rule')), findsOne);
      // 件数に入っている未解決の問いは、まとめて下に出す（3件のうち2件しか見えない、とならないように）。
      expect(find.byKey(const Key('next-due-rest')), findsOne);
      final rest = find.byKey(Key('next-due-rest-${seedTag(many, 2)}'));
      expect(
        find.descendant(of: rest, matching: find.text('席の並べ方を決める')),
        findsOne,
      );
      expect(
        find.descendant(of: rest, matching: find.textContaining('まだ決めていないこと')),
        findsOne,
      );
      await press(tester, find.byKey(const Key('next-day-clear')));
      expect(find.byKey(const Key('next-due-rest')), findsNothing);
      expect(find.text('次の会の議題'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('重なる日が未解決だけでも、押すとその日の中身を出し、「ありません」とは言わない', (tester) async {
      final busy = _day(2),
          asked = [
            const Seed('期日のない行'),
            for (var i = 0; i < 3; i++)
              Seed('決めること$i', kind: SeedKind.question, marks: dueMark(busy)),
          ];
      await startNext(
        tester,
        asked,
        size: _phone,
        change: (files) => withDueLoad(files, maxItems: 2),
      );
      await press(tester, find.byKey(Key('next-due-load-$busy')));
      expect(find.byKey(const Key('next-due-rest')), findsOne);
      expect(find.byKey(const Key('effort-filter-empty')), findsNothing);
      for (var i = 0; i < 3; i++) {
        expect(find.text('決めること$i'), findsOne);
      }
      expect(find.text('期日のない行'), findsNothing);
      await press(tester, find.byKey(const Key('next-day-clear')));
      expect(find.text('期日のない行'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('重なる日を手間でも絞ると、ほかに数えているものも手間の合うものだけにする', (tester) async {
      final busy = _day(2),
          mixed = [
            Seed('電話する', marks: {...dueMark(busy), 'effort': 'quick'}),
            Seed('半日かかる', marks: {...dueMark(busy), 'effort': 'half-day'}),
            Seed(
              'すぐ決めること',
              kind: SeedKind.question,
              marks: {...dueMark(busy), 'effort': 'quick'},
            ),
            Seed(
              'じっくり決めること',
              kind: SeedKind.question,
              marks: {...dueMark(busy), 'effort': 'half-day'},
            ),
          ];
      await startNext(
        tester,
        mixed,
        change: (files) => withDueLoad(files, maxItems: 2),
      );
      await press(tester, find.byKey(Key('next-due-load-$busy')));
      expect(find.text('じっくり決めること'), findsOne);
      await press(tester, find.byKey(const Key('effort-filter-quick')));
      expect(find.text('電話する'), findsOne);
      expect(find.text('半日かかる'), findsNothing);
      expect(find.text('すぐ決めること'), findsOne);
      expect(find.text('じっくり決めること'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('絞っている間に開いて見せている折り畳みも、押せば畳める', (tester) async {
      final day = _day(2),
          rows = [
            Seed(
              '毎週の片付け',
              marks: dueMark(day, repeat: {'unit': 'week', 'every': 1}),
            ),
            Seed('その日の用事', marks: dueMark(day)),
          ];
      await startNext(tester, rows, size: _phone);
      final fold = find.byKey(const Key('next-routines')),
          routine = find.text('毎週の片付け');
      await press(tester, find.byKey(Key('next-day-$day')));
      expect(routine, findsOne);
      await press(tester, fold);
      expect(routine, findsNothing);
      await press(tester, fold);
      expect(routine, findsOne);
      expect(tester.takeException(), isNull);
    });
  });

  group('並べ方', () {
    final moved = '${_day(-30)}T09:00:00+09:00',
        projects = {
          'garden': (title: '庭の手入れ', moved: moved),
          'trip': (title: '旅の計画', moved: moved),
          'quiet': (title: 'まだ何もないもの', moved: '${_day(-1)}T09:00:00+09:00'),
        };
    final seeds = [
      const Seed('会場に電話する'),
      const Seed('柵を直す', project: 'garden'),
      const Seed('苗を選ぶ', project: 'garden'),
      const Seed('宿を探す', project: 'trip'),
      const Seed('駐車場は足りるか', kind: SeedKind.unverified),
    ];
    Map<String, String> fresh(Map<String, String> files) => {
      ...files,
      '10_projects/context-hub/NOW.md': files['10_projects/context-hub/NOW.md']!
          .replaceFirst(
            RegExp(r'last_evidence_at: .*'),
            'last_evidence_at: ${_day(-1)}T09:00:00+09:00',
          ),
    };

    testWidgets('止まっているプロジェクトは1つを1行に畳み、開くと行が並ぶ', (tester) async {
      await startNext(tester, seeds, projects: projects, change: fresh);
      expect(find.byKey(const Key('next-stale')), findsOne);
      expect(find.text('会場に電話する'), findsOne);
      final garden = find.byKey(const Key('next-stale-garden'));
      expect(garden, findsOne);
      expect(find.byKey(const Key('next-stale-trip')), findsOne);
      expect(find.byKey(const Key('next-stale-context-hub')), findsNothing);
      expect(find.text('30日前・2件'), findsOne);
      expect(find.text('柵を直す'), findsNothing);
      await press(tester, garden);
      expect(find.text('柵を直す'), findsOne);
      expect(find.text('苗を選ぶ'), findsOne);
      expect(find.text('宿を探す'), findsNothing);
      await press(tester, garden);
      expect(find.text('柵を直す'), findsNothing);
      // 次の一手が1つもないプロジェクトは、名前だけを終わりに添える。
      expect(
        tester.widget<Text>(find.byKey(const Key('next-empty-projects'))).data,
        '次の一手がないプロジェクト: まだ何もないもの',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('候補を分けたことの知らせは、閉じたら次からは出さない', (tester) async {
      final (c, access) = await startNext(tester, seeds, projects: projects);
      final intro = find.byKey(const Key('next-intro'));
      expect(intro, findsOne);
      await press(tester, find.byKey(const Key('next-intro-close')));
      expect(intro, findsNothing);
      // 端末に覚えるので、開き直しても出ない。
      final again = HubController(
        access,
        sampleLoader: () async => access.files,
      );
      addTearDown(again.dispose);
      await tester.pumpWidget(
        ContextHubApp(key: UniqueKey(), controller: again),
      );
      await tester.pumpAndSettle();
      await again.useSample();
      again.openPage('next');
      await tester.pumpAndSettle();
      expect(find.text('会場に電話する'), findsOne);
      expect(intro, findsNothing);
      expect(c.readNotes, contains(HubController.nextIntro));
      expect(tester.takeException(), isNull);
    });
  });

  group('行', () {
    const seeds = [Seed('掲示の文面を決める'), Seed('庭の柵を直す', kind: SeedKind.summary)];

    testWidgets('重ねたときだけ「今日やる」を出し、続けて押しても、選んだばかりの行は外さない', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      final quick = find.byKey(Key('today-hover-${seedTag(seeds, 0)}')),
          row = find.byKey(Key('next-row-${seedTag(seeds, 0)}'));
      expect(quick, findsNothing);
      await hover(tester, row);
      expect(quick, findsOne);
      final at = tester.getCenter(quick);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      expect(c.today.picked(seedKey(seeds, 0)), isTrue);
      expect(access.requests, isEmpty);
      // 選んだ行には出さず、選んだことを行に示す。
      expect(quick, findsNothing);
      expect(find.descendant(of: row, matching: find.text('今日')), findsOne);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('埋まっているときに「今日やる」を押すと、理由と空ける場所を示す', (tester) async {
      const four = [Seed('一つ目'), Seed('二つ目'), Seed('三つ目'), Seed('四つ目')];
      final (c, _) = await startNext(tester, four);
      for (var i = 0; i < 3; i++) {
        await c.setToday('context-hub', seedKey(four, i), true);
      }
      await settleRows(tester);
      await hover(tester, find.byKey(Key('next-row-${seedTag(four, 3)}')));
      await tester.tap(find.byKey(Key('today-hover-${seedTag(four, 3)}')));
      await tester.pumpAndSettle();
      expect(c.today.picks, hasLength(3));
      expect(noticeText(tester), startsWith('今日選べるのは3つまでです。'));
      // 押しても、行の中身は開かない。
      expect(find.byKey(const Key('pane-close')), findsNothing);
      await tester.tap(find.text('選び直す'));
      await tester.pumpAndSettle();
      expect(topTitle(tester), '今日');
      expect(find.byKey(const Key('pick-count')), findsOne);
      expect(tester.takeException(), isNull);
    }, variant: mac);

    testWidgets('指で押す端末では、マウスをつないでも、行の文を隠す「今日やる」は出さない', (tester) async {
      await startNext(tester, seeds);
      await hover(tester, find.byKey(Key('next-row-${seedTag(seeds, 0)}')));
      expect(find.byKey(Key('today-hover-${seedTag(seeds, 0)}')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('相手や先待ちを右に出す行でも、期日は文の下に添え、過ぎていれば朱で示す', (tester) async {
      Map<String, Object?> mark(String name, String key, String who) => {
        name: {'id': '$key-${'1' * 26}', 'since': _day(-3), who: '相手の人'},
      };
      const before = [Seed('先のもの'), Seed('先を待つもの')];
      final rows = [
        before[0],
        Seed(
          before[1].text,
          marks: {
            ...dueMark(_day(-2), firmness: 'firm'),
            'after': {
              'id': 'BLK-${'1' * 26}',
              'items': [
                {
                  'project_id': 'context-hub',
                  'item_key': seedKey(before, 0),
                  'section': 'next',
                  'text': '先のもの',
                  'input_id': seedInput(0),
                },
              ],
            },
          },
        ),
        Seed(
          '返事を待つもの',
          marks: {
            ...mark('waiting', 'WAIT', 'who'),
            ...dueMark(_day(-2), firmness: 'firm'),
          },
        ),
        Seed(
          '任せたもの',
          marks: {...mark('delegation', 'DELEG', 'to'), ...dueMark(_day(9))},
        ),
      ];
      final (c, _) = await startNext(tester, rows, size: _wide);
      expect(c.repository!.warnings, isEmpty);
      final look = HubLook.of(tester.element(find.byType(HubRow).first));
      for (final (index, right, due, late) in [
        (1, '順番待ち', '期日 2日過ぎ（必ず）', true),
        (2, '相手の人・3日前から', '期日 2日過ぎ（必ず）', true),
        (3, '相手の人・3日前から', '期日 ${nextDate(_day(9), hubToday())}', false),
      ]) {
        final row = find.byKey(Key('next-row-${seedTag(rows, index)}'));
        expect(
          find.descendant(of: row, matching: find.text(right)),
          findsOne,
          reason: rows[index].text,
        );
        final shown = tester.widget<Text>(
          find.descendant(of: row, matching: find.text(due)),
        );
        expect(shown.style?.color == look.shu, late, reason: rows[index].text);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('読み上げは、文に続けて状態・プロジェクト・日付を並べる', (tester) async {
      final semantics = tester.ensureSemantics();
      final dated = [
        Seed('申請書を出す', marks: dueMark(_day(-2), firmness: 'firm')),
        const Seed('庭の柵を直す', kind: SeedKind.summary),
      ];
      await startNext(tester, dated);
      expect(
        find.semantics.byLabel('申請書を出す、AI Context Hub、期日 2日過ぎ、必ず'),
        findsOne,
      );
      expect(find.semantics.byLabel('完了にする: 申請書を出す'), findsOne);
      expect(find.semantics.byLabel('やることにする: 庭の柵を直す'), findsOne);
      semantics.dispose();
    });
  });

  group('今日の3つ', () {
    const seeds = [
      Seed('掲示の文面を決める'),
      Seed('会場に電話する'),
      Seed('庭の柵を直す', kind: SeedKind.summary),
    ];

    testWidgets('選ぶと、行に「今日」と添え、「今日」の画面に並ぶ。外すと、どちらからも消える', (tester) async {
      await startNext(tester, seeds);
      final tag = seedTag(seeds, 0),
          mark = find.descendant(
            of: find.byKey(Key('next-row-$tag')),
            matching: find.text('今日'),
          ),
          picked = find.byKey(Key('today-row-$tag'));
      expect(mark, findsNothing);
      await openNextRow(tester, tag);
      await press(tester, find.byKey(Key('today-$tag')));
      expect(mark, findsOne);
      await openPage(tester, 'home');
      expect(picked, findsOne);
      await openPage(tester, 'next');
      await openNextRow(tester, tag);
      await press(tester, find.byKey(Key('today-$tag')));
      expect(mark, findsNothing);
      await openPage(tester, 'home');
      expect(picked, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('日付が変わっても、選んでいたAIの行は候補へ戻さず、「今日」に続けるかを出す', (tester) async {
      final (c, access) = await startNext(tester, seeds);
      expect(_count(tester), 2);
      await c.setToday('context-hub', seedKey(seeds, 2), true);
      await tester.pumpAndSettle();
      expect(_count(tester), 3);
      // 前の日に選んだことにして、アプリを開き直す。
      final saved = jsonDecode(access.states['settings.json']!) as Map;
      ((saved['today'] as Map).values.single as Map)['date'] = '2000-01-01';
      access.states['settings.json'] = jsonEncode(saved);
      final next = HubController(
        access,
        sampleLoader: () async => access.files,
      );
      addTearDown(next.dispose);
      await tester.pumpWidget(
        ContextHubApp(key: UniqueKey(), controller: next),
      );
      await tester.pumpAndSettle();
      await next.useSample();
      await tester.pumpAndSettle();
      final tag = seedTag(seeds, 2);
      expect(find.byKey(const Key('today-carry')), findsOne);
      expect(find.byKey(Key('today-keep-$tag')), findsOne);
      expect(find.byKey(Key('today-row-$tag')), findsNothing);
      await openPage(tester, 'next');
      expect(_count(tester), 3);
      expect(find.byKey(const Key('next-pane-candidates')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('狭い画面', () {
    const seeds = [
      Seed('掲示の文面を決める'),
      Seed('会場に電話する'),
      Seed('庭の柵を直す', kind: SeedKind.summary),
    ];

    testWidgets('行を押すと下から面が出て、面の中で結果を伝え、取り消せる', (tester) async {
      final (c, access) = await startNext(tester, seeds, size: _phone);
      expect(find.byKey(const Key('next-pane')), findsNothing);
      await openNextRow(tester, seedTag(seeds, 0));
      expect(_sheet, findsOne);
      expect(_inSheet(find.text('掲示の文面を決める')), findsOne);
      // 画面下の案内は面に隠れるので、同じ文と「取り消す」を面の中にも出す。
      await press(tester, _inSheet(find.byKey(const Key('pane-due'))));
      await press(tester, _inSheet(find.byKey(Key('pane-due-${_day(1)}'))));
      expect(access.requests, hasLength(1));
      expect(find.byKey(const Key('next-sheet-result')), findsOne);
      await press(tester, find.byKey(const Key('next-sheet-undo')));
      expect(access.requests, isEmpty);
      expect(_sheet, findsOne);
      await press(
        tester,
        _inSheet(find.byKey(Key('today-${seedTag(seeds, 0)}'))),
      );
      expect(c.today.picked(seedKey(seeds, 0)), isTrue);
      // 一覧から外れる操作は、面を閉じてから行う。
      await press(tester, _inSheet(find.byKey(const Key('pane-done'))));
      expect(_sheet, findsNothing);
      expect(access.sent.single.meta['action'], 'resolve');
      expect(tester.takeException(), isNull);
    });

    testWidgets('押せるものは48以上の大きさで、どれにも名前がある', (tester) async {
      final semantics = tester.ensureSemantics();
      final many = [
        ...seeds,
        Seed('今日のもの', marks: dueMark(_day(0))),
        const Seed('15分のもの', marks: {'effort': 'quick'}),
        Seed('休ませているもの', marks: dueMark(_day(9), review: _day(4))),
      ];
      await startNext(tester, many, size: _phone);
      Future<void> check() async {
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }

      await check();
      await openNextRow(tester, seedTag(many, 3));
      await check();
      await press(tester, find.byKey(const Key('pane-due')));
      await check();
      await press(tester, find.byKey(Key('item-more-${seedTag(many, 3)}')));
      await check();
      await press(tester, find.byKey(const Key('pane-close')));
      await openCandidates(tester);
      await check();
      semantics.dispose();
    });

    testWidgets('上の帯に読み直す印がない「次の一手」では、下へ引いて読み直す', (tester) async {
      final (_, access) = await startNext(tester, seeds, size: _phone);
      expect(find.byTooltip('読み直す'), findsNothing);
      access.files = nextVault(const [Seed('掲示の文面を決める'), Seed('椅子を借りる')]);
      await tester.fling(find.text('掲示の文面を決める'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(find.text('椅子を借りる'), findsOne);
      expect(find.text('会場に電話する'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('候補の一覧は、戻る操作で「次の一手」へ戻る', (tester) async {
      await startNext(tester, seeds, size: _phone);
      expect(find.text('庭の柵を直す'), findsNothing);
      await openCandidates(tester);
      expect(find.text('庭の柵を直す'), findsWidgets);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('next-candidates-note')), findsNothing);
      expect(find.text('掲示の文面を決める'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('面を開いたまま画面が広がったら、同じ行を右の欄に出す', (tester) async {
      await startNext(tester, seeds, size: _phone);
      await openNextRow(tester, seedTag(seeds, 1));
      tester.view.physicalSize = _wide;
      await tester.pumpAndSettle();
      expect(_sheet, findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('next-pane')),
          matching: find.text('会場に電話する'),
        ),
        findsOne,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('面を開いている間にその行がなくなったら、そう伝える', (tester) async {
      final (c, access) = await startNext(tester, seeds, size: _phone);
      await openNextRow(tester, seedTag(seeds, 1));
      access.files = nextVault(const [Seed('掲示の文面を決める')]);
      await c.reload();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('next-sheet-gone')), findsOne);
      await press(tester, _inSheet(find.byKey(const Key('pane-close'))));
      expect(_sheet, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
