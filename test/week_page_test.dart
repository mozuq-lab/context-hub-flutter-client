import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/memo_splits.dart' show mixedMemosPath;
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'due_load_worked_test.dart' show withDueLoad;
import 'fixtures.dart';
import 'memo_splits_test.dart' as splits show body, mixedRow;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_list_test.dart' show waitMark;
import 'next_vault.dart';
import 'record_vault.dart';
import 'records_page_test.dart' show ago, at, done, on, pane;
import 'today_page_test.dart' show undo;
import 'work_records_test.dart' show projectId;

/// 「この7日間」の画面。7日の表・片付けたことと、「見直す」（週次レビュー）の段の中身と操作を確かめる。
///
/// 数え方は`week_view_test.dart`と`week_checks_test.dart`、見終えた段を端末に残すことと「見直した」の依頼は`weekly_review_test.dart`が確かめる。

const _wide = Size(1280, 1000), _phone = Size(390, 844);

/// [files]を開いたアプリを、[size]の画面で「この7日間」から始める。
Future<(HubController, SeedAccess)> _open(
  WidgetTester t,
  Map<String, String> files, {
  Size size = _wide,
  String page = 'digest',
}) async {
  t.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final access = SeedAccess(files),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(c.dispose);
  await t.pumpWidget(ContextHubApp(controller: c));
  await t.pumpAndSettle();
  await c.useSample();
  await t.pumpAndSettle();
  await openPage(t, page);
  await settleRows(t);
  return (c, access);
}

String _said(WidgetTester t, String key) => t.widget<Text>(at(key)).data!;

/// 7日の表で、[project]の[days]日前のますに出ている数。なければnull。
String? _cell(WidgetTester t, String project, int days) {
  final cell = at('week-cell-$project-${ago(days)}');
  return cell.evaluate().isEmpty
      ? null
      : t
            .widget<Text>(
              find.descendant(of: cell, matching: find.byType(Text)),
            )
            .data;
}

/// 見本の行[seeds]を開いたアプリで、「見直す」を開く。はじめのプロジェクトは、きのう動いている。
Future<(HubController, SeedAccess)> _review(
  WidgetTester t,
  List<Seed> seeds, {
  Size size = const Size(1280, 1600),
  Map<String, ({String title, String moved})> projects = const {},
  Map<String, String> Function(Map<String, String> files)? change,
}) async {
  final opened = await startNext(
    t,
    seeds,
    size: size,
    projects: {'context-hub': (title: '案内の冊子', moved: on(1)), ...projects},
    change: change,
  );
  await openPage(t, 'weekly');
  await settleRows(t);
  return opened;
}

HubFold _fold(WidgetTester t, String step) => t.widget<HubFold>(
  find.byWidgetPredicate(
    (w) => w is HubFold && w.tapKey == Key('weekly-step-$step'),
  ),
);

/// この7日間に、書いたものと片付けたものがあるVault。
Map<String, String> _busy() => {
  ...withMemoList(withoutMemos(), [
    Memo(1, '6日前のメモ', at: on(6), project: projectId),
    Memo(2, 'きのうのメモ', at: on(1), project: projectId),
    Memo(3, 'きのうの2件め', at: on(1, 11), project: projectId),
    Memo(4, '置き場を決めていないメモ', at: on(2)),
    Memo(5, '別のところの作業', at: on(3), work: true, project: 'hub-tool'),
    Memo(6, '7日前のメモ', at: on(7), project: projectId),
  ]),
  ...Map.fromEntries([
    done(1, on(1, 12), '机の幅を測る'),
    done(2, on(2, 12), '配り方をどうするか', decided: '直接渡す', reason: '早く試せる'),
  ]),
};

/// 上に並ぶものが多く、「見直す」が画面の外にあるVault。
Map<String, String> _long() => withMemoList(
  nextVault(
    const [Seed('長く残っている行動')],
    projects: {
      'context-hub': (title: '案内の冊子', moved: on(1)),
      for (var i = 0; i < 8; i++) 'side-$i': (title: '脇の仕事$i', moved: on(1)),
    },
  )..addEntries([
    for (var i = 0; i < 9; i++) done(20 + i, on(2, 6 + i), '片付けた$i'),
  ]),
  [
    for (var i = 0; i < 8; i++)
      Memo(100 + i, '脇の仕事$iのメモ', at: on(i % 5), project: 'side-$i'),
  ],
);

void main() {
  group('7日の表と片付けたこと', () {
    testWidgets('日とプロジェクトごとの件数を並べ、ますを押すとその日、名前を押すとプロジェクトを開く', (t) async {
      await _open(t, _busy());
      String day(int days) {
        final date = ago(days);
        return '${int.parse(date.substring(5, 7))}/${int.parse(date.substring(8))}';
      }

      expect(_said(t, 'week-days'), '${day(6)} 〜 ${day(0)}');
      expect(_said(t, 'week-lead'), 'メモを4件書いて、2件片付けました。次の一手は、残っていません。');
      expect(
        [for (var i = 6; i >= 0; i--) _cell(t, projectId, i)],
        ['1', null, null, null, '1', '3', null],
      );
      expect(_cell(t, 'hub-tool', 3), '1');
      expect(_cell(t, 'none', 2), '1');

      // その日の記録を「記録」で見て、「戻る」で戻る。
      await press(t, at('week-cell-$projectId-${ago(1)}'));
      expect(topTitle(t), '記録');
      expect(at('day-title'), findsOneWidget);
      expect(find.textContaining('きのうのメモ'), findsWidgets);
      expect(find.textContaining('6日前のメモ'), findsNothing);
      await press(t, at('page-back'));
      expect(topTitle(t), 'この7日間');

      await press(t, at('week-project-$projectId'));
      expect(at('project-title'), findsOneWidget);
      await press(t, at('page-back'));
      expect(topTitle(t), 'この7日間');
      expect(t.takeException(), isNull);
    });

    testWidgets('片付けたことを新しい順に並べ、押すと右の欄に中身を出し、Escで閉じる', (t) async {
      await _open(t, _busy());
      final rows = [
        for (final w in t.widgetList<HubRow>(find.byType(HubRow)))
          if (w.key case ValueKey<String>(:final value)
              when value.startsWith('week-closed-'))
            w,
      ];
      expect([for (final r in rows) r.text], ['机の幅を測る', '直接渡す']);
      expect(rows.last.note, '配り方をどうするか');
      await press(t, find.byKey(rows.last.key!));
      expect(pane(t), containsAll(['直接渡す', '早く試せる']));
      expect(t.widget<HubRow>(find.byKey(rows.last.key!)).selected, isTrue);
      // Escで中身を閉じ、もう一度押すと「記録」へ戻る。
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(pane(t), isNot(contains('早く試せる')));
      expect(topTitle(t), 'この7日間');
    });

    testWidgets('片付けたことが多いときは5件だけ並べ、「ほかN件」で続きを出す', (t) async {
      await _open(t, {
        ..._busy(),
        ...Map.fromEntries([
          for (var i = 3; i < 9; i++) done(i, on(3, i + 6), '片付けた$i'),
        ]),
      });
      int shown() => find
          .byWidgetPredicate(
            (w) => switch (w.key) {
              ValueKey<String>(:final value) => value.startsWith(
                'week-closed-done:',
              ),
              _ => false,
            },
          )
          .evaluate()
          .length;
      expect(shown(), 5);
      await press(t, at('week-closed-more'));
      expect(shown(), 8);
      expect(at('week-closed-more'), findsNothing);
    });

    testWidgets('狭い画面では、名前をますの上に置き、片付けたことは下から出る面で見る', (t) async {
      await _open(t, _busy(), size: _phone);
      final name = t.getRect(at('week-project-$projectId')),
          cell = t.getRect(at('week-cell-$projectId-${ago(1)}'));
      expect(name.bottom, lessThanOrEqualTo(cell.top + .1));
      // 指で押せる大きさ。
      expect(name.height, greaterThanOrEqualTo(48));
      expect(cell.height, greaterThanOrEqualTo(44));
      expect(cell.width, greaterThanOrEqualTo(40));
      await press(
        t,
        find.byWidgetPredicate((w) => w is HubRow && w.text == '机の幅を測る'),
      );
      expect(
        find.descendant(of: at('next-sheet'), matching: find.text('机の幅を測る')),
        findsOneWidget,
      );
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      expect(at('next-sheet'), findsNothing);
      expect(topTitle(t), 'この7日間');
      expect(t.takeException(), isNull);
    });

    testWidgets('動いたプロジェクトが多いときは、多い順に8つ並べ、「ほかN件」をキーボードで押すと続きへ移る', (t) async {
      final files = nextVault(
        const [],
        projects: {
          for (var i = 0; i < 10; i++)
            'side-$i': (title: '脇の仕事$i', moved: on(1)),
        },
      );
      await _open(
        t,
        withMemoList(files, [
          for (var i = 0; i < 10; i++)
            for (var n = 0; n < 12 - i; n++)
              Memo(
                100 + i * 20 + n,
                '脇の仕事$iのメモ$n',
                at: on(n % 5),
                project: 'side-$i',
              ),
        ]),
      );
      Finder name(int i) => at('week-project-side-$i');
      expect(name(7), findsOneWidget);
      expect(name(8), findsNothing);
      final more = at('week-table-more');
      expect(
        find.descendant(of: more, matching: find.text('ほか2件')),
        findsOneWidget,
      );
      await focusOn(t, 'week-table-more');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(name(9), findsOneWidget);
      expect(more, findsNothing);
      expect(focusedIn('week-project-side-8'), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('動きのない週は、表も片付けたことも出さず、書いたものがないことだけを伝える', (t) async {
      await _open(t, nextVault(const [Seed('残っている行動')]));
      expect(_said(t, 'week-lead'), 'この7日間の記録は、まだありません。次の一手は、あと1件です。');
      expect(at('week-moves'), findsNothing);
      expect(at('week-closed'), findsNothing);
      expect(at('weekly-review'), findsOneWidget);
    });

    testWidgets('本体がまとめた文章は、畳んでおく', (t) async {
      await _open(t, fixtureFiles());
      expect(at('digest-body'), findsNothing);
      await press(t, at('week-digest'));
      expect(at('digest-body'), findsOneWidget);
      await press(t, at('week-digest'));
      expect(at('digest-body'), findsNothing);
    });
  });

  group('見直す', () {
    testWidgets('下のほうにあっても、「週次レビュー」から開いたときは、見えるところまで送る', (t) async {
      for (final size in [_wide, _phone]) {
        await _open(t, _long(), size: size, page: 'weekly');
        expect(topTitle(t), 'この7日間');
        expect(at('weekly-step-projects').hitTestable(), findsOneWidget);
        expect(_fold(t, 'projects').open, isTrue);
        await t.pumpWidget(const SizedBox());
      }
    });

    testWidgets('段の行を選ぶと操作が出る。片付けると、反映されるまで並べたまま、次に決めることも出す', (t) async {
      const seeds = [Seed('長く残っている行動')];
      final (_, access) = await _review(t, seeds);
      // プロジェクトの数ではないので、何の数かを添える。
      expect(_fold(t, 'projects').note, '気になるところ1件');
      expect(at('weekly-lingering'), findsOneWidget);
      final row = at('next-row-${seedTag(seeds, 0)}');
      expect(t.widget<HubRow>(row).note, contains('もとのメモから'));
      await press(t, row);
      expect(at('pane-done'), findsOneWidget);
      await press(t, at('pane-done'));
      await settleRows(t);
      expect(access.sent.single.meta['operation'], 'item-resolution');
      expect(t.widget<HubRow>(row).sent, isTrue);
      // 最後の1つを片付けたので、このプロジェクトの次の一手がない（件数は、送った行の代わりに、こちらを数える）。
      expect(at('confirm-entry-context-hub'), findsOneWidget);
      // プロジェクトの数ではないので、何の数かを添える。
      expect(_fold(t, 'projects').note, '気になるところ1件');
      expect(t.takeException(), isNull);
    });

    testWidgets('開いた段のものがなくなっても、段は閉じず、なくなったことを伝える', (t) async {
      final seeds = [
        Seed('返事を待つ', marks: waitMark(ago(3))),
        const Seed('最近の行動', day: 30),
      ];
      final (c, access) = await _review(t, seeds);
      await press(t, at('weekly-step-waiting'));
      expect(_fold(t, 'waiting').note, '1件');
      await press(t, at('next-row-${seedTag(seeds, 0)}'));
      await press(t, at('pane-done'));
      await settleRows(t);
      expect(_fold(t, 'waiting').note, isNull);
      expect(at('weekly-waiting-empty'), findsNothing);
      // Mac miniが受け取って、一覧から外れた。
      access
        ..files = {
          ...access.files,
          ...nextVault(
            seeds.sublist(1),
            projects: {'context-hub': (title: '案内の冊子', moved: on(1))},
          ),
        }
        ..requests.clear();
      await c.reload();
      await t.pumpAndSettle();
      await settleRows(t);
      expect(at('weekly-waiting-empty'), findsOneWidget);
      expect(_fold(t, 'waiting').open, isTrue);
      await press(t, at('weekly-seen-waiting'));
      expect(_fold(t, 'waiting').seen, isTrue);
      expect(_fold(t, 'waiting').note, '見終えた');
    });

    testWidgets('見終えた直後に続けて押しても、次に開いた段まで見終えたことにしない', (t) async {
      final (c, _) = await _review(t, [
        const Seed('長く残っている行動'),
        Seed('返事を待つ', marks: waitMark(ago(3))),
      ]);
      expect(_fold(t, 'projects').open, isTrue);
      await t.tap(at('weekly-seen-projects'));
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(at('weekly-seen-waiting'));
      await settleRows(t);
      expect(c.weeklyProgress?.seen, {'projects'});
      expect(_fold(t, 'waiting').open, isTrue);
      await press(t, at('weekly-seen-waiting'));
      expect(c.weeklyProgress?.seen, {'projects', 'waiting'});
    });

    testWidgets('「見直した」を送った後は、案内から取り消せて、もう一度押せる', (t) async {
      final (c, access) = await _review(t, const [Seed('最近の行動')]);
      await press(t, at('weekly-done'));
      expect(access.sent.single.meta['operation'], 'weekly-review');
      expect(noticeText(t), contains('見直したことを残しました。'));
      expect(at('weekly-sent'), findsOneWidget);
      expect(at('weekly-done'), findsNothing);
      await undo(t);
      expect(access.requests, isEmpty);
      expect(c.repository!.weeklyReviewRequestId, isNull);
      await press(t, at('weekly-done'));
      expect(access.requests, hasLength(1));
      expect(at('weekly-sent'), findsOneWidget);
    });

    testWidgets('「見直した」をキーで押すと、すぐ上の段の見出しに止まる', (t) async {
      final (_, access) = await _review(t, const [Seed('最近の行動')]);
      await focusOn(t, 'weekly-done');
      await settleRows(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleRows(t);
      expect(access.requests, hasLength(1));
      expect(at('weekly-done'), findsNothing);
      final last = t
          .widgetList<HubFold>(find.byType(HubFold))
          .lastWhere((f) => '${f.tapKey}'.contains('weekly-step-'));
      expect(FocusManager.instance.primaryFocus, same(last.focusNode));
    });

    testWidgets('話が混ざっていそうなメモは、題を押すと中身を開き、その場で「分ける」「このままでいい」を選べる', (t) async {
      const seeds = [Seed('買い物と返事の話', kind: SeedKind.proposal, day: 28)];
      final input = seedInput(0), path = '00_inbox/2026-11-28_$input.md';
      final (_, access) = await _review(
        t,
        seeds,
        change: (files) => {
          ...files,
          mixedMemosPath: jsonEncode({
            'schema_version': 1,
            'total': 1,
            'memos': [
              {
                ...splits.mixedRow,
                'input_id': input,
                'text_input_id': input,
                'path': path,
              },
            ],
          }),
          path: files[path]!.replaceFirst('もとのメモ0。買い物と返事の話', splits.body),
        },
      );
      final entry = at('confirm-entry-$input');
      expect(entry, findsOneWidget);
      await press(t, find.text(splits.mixedRow['text']! as String));
      expect(at('record-body'), findsOneWidget);
      await press(t, at('weekly-mixed-split-$input'));
      expect(at('memo-split-dialog'), findsOneWidget);
      await press(t, find.text('やめる'));
      await press(t, at('weekly-mixed-keep-$input'));
      expect(access.sent.single.meta['operation'], 'memo-split');
      expect(access.sent.single.meta['action'], 'keep');
    });

    testWidgets('次の一手のないプロジェクトは、その場で足すか、休むかを選べる。開いて戻ると、段は開いたまま', (t) async {
      final (_, access) = await _review(
        t,
        const [Seed('最近の行動', day: 30)],
        projects: {'booklet': (title: '冊子', moved: on(1))},
      );
      expect(at('confirm-entry-booklet'), findsOneWidget);
      await press(t, find.text('冊子').last);
      expect(at('project-title'), findsOneWidget);
      await press(t, at('page-back'));
      expect(topTitle(t), 'この7日間');
      expect(_fold(t, 'projects').open, isTrue);

      await press(t, at('weekly-status-booklet'));
      expect(at('project-status-paused'), findsOneWidget);
      await press(t, find.text('やめる'));
      await press(t, at('weekly-add-booklet'));
      await t.enterText(at('action-text'), '表紙の案を2つ描く');
      await press(t, at('action-submit'));
      await settleRows(t);
      expect(access.sent.single.meta['project'], 'booklet');
      expect(at('confirm-entry-booklet'), findsNothing);
    });

    testWidgets('進行中のもののない領域や、期日の重なる日だけでも段を出し、日を押すと「次の一手」でその日を見る', (t) async {
      final day = addScheduleDays(hubToday(), 3);
      await _review(t, [
        for (var i = 0; i < 6; i++) Seed('重なる$i', marks: dueMark(day), day: 30),
      ], change: (files) => withDueLoad(files, maxItems: 5));
      await press(t, at('weekly-due-load-$day'));
      expect(topTitle(t), '次の一手');
      expect(at('next-day-clear'), findsOneWidget);
      // 「戻る」でも、Escでも、見直していたところへ戻る。
      await press(t, at('page-back'));
      expect(topTitle(t), 'この7日間');
      expect(_fold(t, 'dates').open, isTrue);
      await press(t, at('weekly-due-load-$day'));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(topTitle(t), 'この7日間');
    });

    testWidgets('右の欄の「AIに聞く」は、「記録」の欄を開いて止まり、戻ると見直していたところへ戻る', (t) async {
      await _review(t, const [Seed('長く残っている行動')]);
      await press(t, at('records-ask'));
      expect(topTitle(t), '記録');
      expect(at('ask-question'), findsOneWidget);
      expect(focusedIn('ask-question'), isTrue);
      await press(t, at('page-back'));
      expect(topTitle(t), 'この7日間');
      expect(_fold(t, 'projects').open, isTrue);
    });
  });
}
