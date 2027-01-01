import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/periods.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'periods_test.dart' hide main;
import 'record_vault.dart';
import 'records_page_test.dart' show at, pane;
import 'work_records_test.dart' show projectId;

/// 「月と年のふりかえり」の画面。期間の移り方・並べ方・行を押したとき・ひとことを確かめる。
///
/// 並べるものは`period_view_test.dart`、まとめの読み取りと依頼は`periods_test.dart`が確かめる。

const _wide = Size(1280, 2400), _phone = Size(390, 844);

/// 今月と、その前の月（YYYY-MM）。
final _now = hubToday().substring(0, 7), _last = shiftPeriod(_now, -1);
final _year = _now.substring(0, 4);

/// 「12/5」。
String _day(String date) =>
    '${int.parse(date.substring(5, 7))}/${int.parse(date.substring(8))}';

/// [files]を開いたアプリを、[size]の画面で「記録」から「月と年のふりかえり」を開いた所から始める。
Future<(HubController, SeedAccess)> _open(
  WidgetTester t,
  Map<String, String> files, {
  Size size = _wide,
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
  await openPage(t, 'recent');
  await openRecordNav(t);
  await tapShown(t, at('day-month'));
  await settleRows(t);
  return (c, access);
}

/// 前の月に、いろいろなまとめがあるVault。片付けた報告は、「水をやる」と「配り方をどうするか」の2件がある。
Map<String, String> _busy({List<(int, String, String?)> notes = const []}) => {
  ...withPeriods(withoutMemos(), [
    month(
      _last,
      inputs: 4,
      occurrences: 2,
      lists: {
        'finished': [
          {...inProject, 'on': '$_last-20', 'note': 'ひと区切り'},
        ],
        'milestones': [
          {
            ...inProject,
            'milestone_id': ulidId('MS', 1),
            'title': '下見を終える',
            'on': '$_last-04',
          },
        ],
        'goals': [
          {'title': '毎朝走る', 'outcome': 'dropped', 'on': '$_last-21'},
        ],
        'decisions': [
          {
            ...inProject,
            'resolution_id': ulidId('RES', 1),
            'question': '配り方をどうするか',
            'on': '$_last-05',
            'chosen': '直接渡す',
            'reason': '早く試せる',
          },
        ],
        'checks': [
          {
            ...inProject,
            'resolution_id': ulidId('RES', 9),
            'question': '苗を買うか',
            'chosen': '買う',
            'decided_on': '2026-08-05',
            'outcome': 'good',
            'on': '$_last-06',
            'note': '早く育った',
          },
        ],
        'metrics': [metric('2020-08-30', 52.5, '$_last-20', 72)],
        'resolved': [
          {
            ...done('配り方をどうするか', '$_last-05', reason: '早く試せる'),
            'section': 'open',
          },
          done('水をやる', '$_last-07', days: 9),
          done('記録に残っていない用事', '$_last-08'),
        ],
      },
    ),
    month(_now, inputs: 2, complete: false),
  ], notes: notes),
  ...Map.fromEntries([
    itemRecord(
      'item-resolutions',
      ulidId('RES', 1),
      '1'.padLeft(64, 'a'),
      '$_last-05T03:00:00Z',
      {
        'action': 'resolve',
        'text': '配り方をどうするか',
        'decided': {'text': '直接渡す', 'reason': '早く試せる'},
      },
      section: 'open',
    ),
    itemRecord(
      'item-resolutions',
      ulidId('RES', 2),
      '2'.padLeft(64, 'a'),
      '$_last-07T03:00:00Z',
      {'action': 'resolve', 'text': '水をやる'},
    ),
  ]),
};

String _said(WidgetTester t, String key) => t.widget<Text>(at(key)).data!;

/// 並んでいる行（上からの順）。
Finder _row(String text) =>
    find.byWidgetPredicate((w) => w is HubRow && w.text == text);
HubRow _rowOf(WidgetTester t, String text) => t.widget<HubRow>(_row(text));

/// 前・次へ移る操作を押せるか。
bool _able(WidgetTester t, String key) =>
    t.widget<IconButton>(at(key)).onPressed != null;

void main() {
  group('期間を移る', () {
    testWidgets('今月から始め、途中と示す。前の月のひとことから、その月へ移れる', (t) async {
      await _open(t, _busy(notes: [(1, _last, '水やりが続いた')]));
      expect(topTitle(t), '月と年のふりかえり');
      expect(_said(t, 'period-title'), periodLabel(_now));
      expect(_said(t, 'period-open'), '途中');
      expect(_said(t, 'period-counts'), '2件書きました。');
      expect(
        t.widget<SelectableText>(at('period-before-text')).data,
        '水やりが続いた',
      );
      expect(_able(t, 'period-next'), isFalse);

      await press(t, at('period-before-note'));
      expect(_said(t, 'period-title'), periodLabel(_last));
      expect(at('period-open'), findsNothing);
      // その月のひとことは、下の「ひとこと」に出る。
      expect(at('period-before-text'), findsNothing);
      expect(t.widget<SelectableText>(at('period-note-text')).data, '水やりが続いた');
      expect(_said(t, 'period-counts'), '4件書いて、3件片付けました。ほかに、繰り返しの回を2回分進めました。');
      await press(t, at('period-next'));
      expect(_said(t, 'period-title'), periodLabel(_now));
    });

    testWidgets('前へは、記録のあるいちばん古い月・年まで移れる', (t) async {
      final old = shiftPeriod(_now, -2);
      await _open(
        t,
        withPeriods(withoutMemos(), [
          month(old, inputs: 1),
          month(_last, inputs: 1),
        ]),
      );
      for (var i = 0; i < 2; i++) {
        expect(_able(t, 'period-previous'), isTrue);
        await press(t, at('period-previous'));
      }
      expect(_said(t, 'period-title'), periodLabel(old));
      expect(_able(t, 'period-previous'), isFalse);
      await press(t, at('day-span-1'));
      expect(_said(t, 'period-title'), periodLabel(old.substring(0, 4)));
      expect(_able(t, 'period-previous'), isFalse);
    });

    testWidgets('年の棒から月へ進むと、「戻る」でその年へ戻る。月を移っても同じ', (t) async {
      await _open(t, _busy());
      await press(t, at('day-span-1'));
      expect(_said(t, 'period-title'), '$_year年');
      expect(at('period-year-chart'), findsOneWidget);
      // 今月より先の棒は押せない。
      if (!_now.endsWith('-12')) {
        await t.tap(at('period-month-$_year-12'), warnIfMissed: false);
        await t.pumpAndSettle();
        expect(_said(t, 'period-title'), '$_year年');
      }
      await press(t, at('period-month-$_now'));
      expect(_said(t, 'period-title'), periodLabel(_now));
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(_said(t, 'period-title'), '$_year年');
      // 年から月への切り替えは、前に読んでいた月へ。
      await press(t, at('day-span-0'));
      expect(_said(t, 'period-title'), periodLabel(_now));
      // もう一度の「戻る」で、来た「記録」へ。
      await press(t, at('page-back'));
      expect(topTitle(t), '記録');
      expect(t.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('カレンダーは読んでいる月に合わせ、その月の名前は押せない文字にする', (t) async {
      await _open(t, _busy());
      expect(t.widget(at('day-month')), isA<Text>());
      await press(t, at('period-previous'));
      final name = _last.startsWith(_year)
          ? '${int.parse(_last.substring(5))}月'
          : periodLabel(_last);
      expect(_said(t, 'day-month'), name);
      // カレンダーだけを次の月へ送ると、その月を開ける。
      await press(t, at('day-month-next'));
      expect(_said(t, 'period-title'), periodLabel(_last));
      expect(t.widget(at('day-month')), isA<HubLink>());
      await press(t, at('day-month'));
      expect(_said(t, 'period-title'), periodLabel(_now));
    });

    testWidgets('記録のない月には、そう書く。ひとことは残せる', (t) async {
      await _open(
        t,
        withPeriods(withoutMemos(), [month(shiftPeriod(_now, -2), inputs: 1)]),
      );
      expect(_said(t, 'period-empty'), 'この月の記録は、まだありません。');
      expect(at('period-note-edit'), findsOneWidget);
      expect(at('period-projects'), findsNothing);
      await press(t, at('period-previous'));
      expect(_said(t, 'period-empty'), 'この月の記録はありません。');
    });

    testWidgets('対応前の本体では、使えるようにする方法だけを伝える', (t) async {
      final files = fixtureFiles();
      final features = jsonDecode(files[intakeFeaturesPath]!) as Map
        ..remove('period_review');
      t.view
        ..physicalSize = _wide
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final access = SeedAccess({
            ...files,
            intakeFeaturesPath: jsonEncode(features),
          }),
          c = HubController(access, sampleLoader: () async => access.files);
      addTearDown(c.dispose);
      await t.pumpWidget(ContextHubApp(controller: c));
      await c.useSample();
      await t.pumpAndSettle();
      await openPage(t, 'recent');
      // カレンダーの月の名前からは開けない。
      expect(t.widget(at('day-month')), isA<Text>());
      await openDirect(t, 'days');
      expect(_said(t, 'period-unsupported'), contains('本体を更新すると使えます。'));
      expect(at('day-span'), findsNothing);
      expect(at('period-note-edit'), findsNothing);
      expect(at('period-previous'), findsNothing);
    });
  });

  group('読み返す', () {
    testWidgets('終えたこと・決めたこと・答え合わせ・数字・片付けたこと・プロジェクトを並べる', (t) async {
      await _open(t, _busy());
      await press(t, at('period-previous'));
      final rows = [
        for (final w in t.widgetList<HubRow>(find.byType(HubRow)))
          (w.text, w.note, w.when),
      ];
      expect(rows, [
        ('下見を終える', '節目を越えた', _day('$_last-04')),
        // まとめを書いた後に名前が変わっていても、今の名前で示す。
        ('AI Context Hub', 'プロジェクトを終えた・ひと区切り', _day('$_last-20')),
        ('毎朝走る', '目標をやめた', _day('$_last-21')),
        ('直接渡す', '配り方をどうするか\n理由: 早く試せる', _day('$_last-05')),
        ('買う', '苗を買うか\nよかった・早く育った', _day('$_last-06')),
        ('水をやる', '取りかかり中9日', _day('$_last-07')),
        ('記録に残っていない用事', null, _day('$_last-08')),
      ]);
      final number = t.widget<HubLine>(at('period-metric-MET-1'));
      expect(number.title, '模試');
      expect(number.note, '52.5 → 72点');
      expect(number.below, 'AI Context Hub・2020/8/30 〜 ${_day('$_last-20')}');
      final project = t.widget<HubLine>(at('period-project-$projectId'));
      expect(project.note, '書いたもの4件・片付けたこと3件・繰り返しの回2件');
      // 決めたことは、片付けたことでくり返さないので、件数にも入れない。上の「3件片付けました」と数が違う訳が分かる見出しにする。
      final done = t.widget<HubSection>(at('period-done'));
      expect((done.title, done.count), ('ほかに片付けたこと', 2));
      expect(_said(t, 'period-counts-note'), contains('AIの作業の記録'));
      await press(t, at('period-project-$projectId'));
      expect(at('project-title'), findsOneWidget);
      await press(t, at('page-back'));
      expect(_said(t, 'period-title'), periodLabel(_last));
    });

    testWidgets('行を押すと右の欄に中身を出し、記録のない行はその日を開く。戻ると、同じ月を読んでいる', (t) async {
      await _open(t, _busy());
      await press(t, at('period-previous'));
      await press(t, _row('直接渡す'));
      expect(pane(t), containsAll(['直接渡す', '早く試せる']));
      expect(_rowOf(t, '直接渡す').selected, isTrue);
      await press(t, _row('水をやる'));
      expect(pane(t), contains('水をやる'));
      expect(pane(t), isNot(contains('早く試せる')));
      expect(_rowOf(t, '直接渡す').selected, isFalse);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(pane(t), isNot(contains('水をやる')));
      expect(_said(t, 'period-title'), periodLabel(_last));

      await press(t, _row('記録に残っていない用事'));
      expect(topTitle(t), '記録');
      expect(at('day-title'), findsOneWidget);
      await press(t, at('page-back'));
      expect(topTitle(t), '月と年のふりかえり');
      expect(_said(t, 'period-title'), periodLabel(_last));
      expect(t.takeException(), isNull);
    });

    testWidgets('片付けたことが多い月は、10件だけ先に出し、続きを開く。並べきれない分は件数を伝える', (t) async {
      await _open(
        t,
        withPeriods(withoutMemos(), [
          month(_last, inputs: 1),
          month(
            _now,
            inputs: 2,
            complete: false,
            extraResolved: 7,
            lists: {
              'resolved': [
                done('長い用事', '$_now-01', days: 9),
                for (var i = 0; i < 61; i++) done('短い用事$i', '$_now-01'),
              ],
            },
          ),
        ]),
      );
      Finder lines() => find.byWidgetPredicate(
        (w) => switch (w.key) {
          ValueKey<String>(:final value) => value.startsWith('period-line-'),
          _ => false,
        },
      );
      expect(lines(), findsNWidgets(10));
      expect(_said(t, 'period-done-note'), '長く取りかかっていたものと、理由を残したものから並べています。');
      expect(at('period-done-beyond'), findsNothing);
      final more = at('period-done-more');
      expect(
        find.descendant(of: more, matching: find.text('さらに50件（残り52件）')),
        findsOneWidget,
      );
      // キーボードで押すと、続きの先頭へ移る。
      await focusOn(t, 'period-done-more');
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(_row('短い用事9'), findsOneWidget);
      expect(focusedIn('period-line-period-done-10'), isTrue);
      await showInNext(t, more);
      await press(t, more);
      expect(more, findsNothing);
      await showInNext(t, at('period-done-beyond'));
      expect(_said(t, 'period-done-beyond'), 'ほかの7件は、カレンダーの日ごとの記録で読めます。');
      // 別の月へ移って戻ると、また10件から。
      await showInNext(t, at('period-previous'), up: true);
      await press(t, at('period-previous'));
      await press(t, at('period-next'));
      expect(lines(), findsNWidgets(10));
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('狭い画面では、行の中身を下から出る面で見て、入口は右上の印から開く', (t) async {
      await _open(t, _busy(), size: _phone);
      // 1行目の右端に、前と次の月。指で押せる大きさ。
      final back = t.getRect(at('period-previous')),
          next = t.getRect(at('period-next'));
      expect(back.width, greaterThanOrEqualTo(48));
      expect(back.height, greaterThanOrEqualTo(48));
      expect(next.left, greaterThanOrEqualTo(back.right - .1));
      expect(t.getRect(at('period-title')).top, greaterThan(back.center.dy));
      await press(t, at('period-previous'));
      await showInNext(t, _row('水をやる'));
      await press(t, _row('水をやる'));
      expect(
        find.descendant(of: at('next-sheet'), matching: find.text('水をやる')),
        findsOneWidget,
      );
      expect(await t.binding.handlePopRoute(), isTrue);
      await t.pumpAndSettle();
      expect(at('next-sheet'), findsNothing);
      expect(topTitle(t), '月と年のふりかえり');
      expect(t.takeException(), isNull);
    });
  });

  group('ひとこと', () {
    testWidgets('残すと、反映を待つ間も書いた文を出す。取り消すと、次に開いたときに文が戻る', (t) async {
      final (c, access) = await _open(t, _busy());
      expect(at('period-note-text'), findsNothing);
      await press(t, at('period-note-edit'));
      await t.enterText(at('period-note-input'), '年末は\n荷造り');
      await t.pumpAndSettle();
      await press(t, at('period-note-submit'));
      expect(access.sent.single.meta['operation'], 'period-note');
      expect(access.sent.single.meta['period'], _now);
      expect(noticeText(t), contains('${periodLabel(_now)}のひとことを残しました。'));
      expect(t.widget<SelectableText>(at('period-note-text')).data, '年末は\n荷造り');
      expect(at('period-note-edit'), findsNothing);
      // 次の月の先頭にも、反映を待たずに出る（翌月を開いたときと同じ読み方）。
      expect(c.repository!.shownPeriodNotes[_now], '年末は\n荷造り');

      await press(t, at('pane-withdraw-${access.requests.keys.single}'));
      expect(access.requests, isEmpty);
      expect(at('period-note-text'), findsNothing);
      await press(t, at('period-note-edit'));
      expect(
        t.widget<TextField>(at('period-note-input')).controller!.text,
        '年末は\n荷造り',
      );
    });

    testWidgets('案内の「取り消す」でも、書いた文が戻る。消す依頼では、今の文を残したまま送る', (t) async {
      final (_, access) = await _open(t, _busy(notes: [(1, _now, '今の文')]));
      await press(t, at('period-note-edit'));
      await t.enterText(at('period-note-input'), '書き直した文');
      await t.pumpAndSettle();
      await press(t, at('period-note-submit'));
      expect(t.widget<SelectableText>(at('period-note-text')).data, '書き直した文');
      await t.tap(find.text('取り消す').last);
      await t.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(t.widget<SelectableText>(at('period-note-text')).data, '今の文');
      await press(t, at('period-note-edit'));
      expect(
        t.widget<TextField>(at('period-note-input')).controller!.text,
        '書き直した文',
      );
      await press(t, at('period-note-clear'));
      expect(access.requests, hasLength(1));
      expect(at('period-note-text'), findsNothing);
      expect(
        find.descendant(
          of: at('period-note-waiting'),
          matching: find.text('ひとことを消す依頼は、まだ反映されていません。'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('秘密らしい文字列を確かめてから保存する', (t) async {
      final (_, access) = await _open(t, _busy());
      await press(t, at('period-note-edit'));
      final secret = 'ghp_${'a1B2' * 9}';
      await t.enterText(at('period-note-input'), '鍵は $secret');
      await t.pumpAndSettle();
      await press(t, at('period-note-submit'));
      expect(at('secret-warning'), findsOneWidget);
      expect(access.requests, isEmpty);
      await press(t, at('secret-redact'));
      expect(access.sent.single.meta['operation'], 'period-note');
      expect(access.requests.values.single, isNot(contains(secret)));
    });
  });
}
