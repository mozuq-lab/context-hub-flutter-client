import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart' show encodePacket;
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/hub/next_row.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/marks.dart';
import 'package:context_hub_client/ui/look/pick.dart';
import 'package:context_hub_client/ui/undo.dart' show undoneNotice;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'agenda_test.dart' show withPerson;
import 'blocks_day_close_withdraw_test.dart' show withDayClose;
import 'confirm_page_test.dart' show text;
import 'day_view_test.dart' show withDays;
import 'fixtures.dart';
import 'item_detail_test.dart' show itemRecord;
import 'memo_splits_test.dart' show splitRecord, withMemo;
import 'milestones_revisits_test.dart' show ulidId;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'next_vault.dart' show Seed, nextVault, ownRows;
import 'pending_memos_test.dart' show req;
import 'record_vault.dart';
import 'research_test.dart' show researchId, researchRecord, withResearch;
import 'work_records_test.dart' show projectId;

/// 「記録」の画面。一覧・札と絞り込み・日ごと・検索・右の欄の中身・AIに頼む欄を確かめる。
///
/// 一覧に何をどの順に並べるかは`record_list_test.dart`、記録1件の中身と操作は`record_view_test.dart`、タグは`tags_test.dart`、最近開いた
/// ものは`recent_test.dart`、反映待ちのメモの編集は`pending_memos_test.dart`が確かめる。

const _wide = Size(1280, 2400), _phone = Size(390, 844);

Finder at(String key) => find.byKey(Key(key));

/// [days]日前の日付（YYYY-MM-DD）。
String ago(int days) => addScheduleDays(hubToday(), -days);

/// [days]日前の、日本時間の[hour]時（9時から）。
String on(int days, [int hour = 10]) =>
    '${ago(days)}T${'${hour - 9}'.padLeft(2, '0')}:00:00Z';

/// 片付けた報告（[text]）か、「まだ決めていないこと」を決めた報告（[decided]）。
MapEntry<String, String> done(
  int n,
  String at,
  String text, {
  String? decided,
  String? reason,
}) => itemRecord(
  'item-resolutions',
  ulidId('RES', n),
  '$n'.padLeft(64, 'a'),
  at,
  {
    'action': 'resolve',
    'text': text,
    if (decided != null) 'decided': {'text': decided, 'reason': ?reason},
  },
  section: decided == null ? 'next' : 'open',
);

/// いろいろな種類の記録が、日を分けて1件ずつあるVault。
Map<String, String> mixed() => withPerson({
  ...withDayClose(
    withResearch(
      withMemoList(withoutMemos(), [
        Memo(1, '駅から歩ける宿が3つ見つかった。\n朝食つきは1つだけ。', at: on(1)),
        Memo(2, '- 本の登録まで動いた', at: on(2), work: true, project: projectId),
        Memo(3, '電池を買う', at: on(3), action: true),
        Memo(4, '色をどうするか', at: on(3, 11), question: true),
        Memo(5, 'ベランダでトマトを育ててみたい', at: on(4), idea: '家庭菜園を始める案'),
        Memo(6, '機種の比べ方の一覧', at: on(5), reference: true),
        Memo(7, '集まりは5人', at: on(6)),
        Memo(8, '集まりは6人になった', at: on(6, 12), edits: 7),
        Memo(9, '読めなかった文', at: on(7), failed: true),
        Memo(10, '古いメモ', at: on(400)),
      ]),
    ),
    'DAY-01KAXQZ0000000000000000001',
    ago(3),
    '見積もりの返事を確かめる',
  ),
  ...Map.fromEntries([
    done(1, on(2, 12), '机の幅を測る'),
    done(2, on(3, 12), '配り方をどうするか', decided: '直接渡す', reason: '早く試せる'),
  ]),
  '90_system/research/$researchId.json': jsonEncode(researchRecord()),
});

/// [files]を開いたアプリを、[size]の画面で「記録」から始める。
Future<(HubController, SeedAccess)> _open(
  WidgetTester tester,
  Map<String, String> files, {
  Size size = _wide,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  final access = SeedAccess(files),
      c = HubController(access, sampleLoader: () async => access.files);
  addTearDown(() {
    c.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(ContextHubApp(controller: c));
  await tester.pumpAndSettle();
  await c.useSample();
  await tester.pumpAndSettle();
  await openPage(tester, 'recent');
  return (c, access);
}

/// 並んでいる行の、読み上げの名前（上からの順）。
List<String> rows(WidgetTester t) => [
  for (final w in t.widgetList<HubPick>(find.byType(HubPick))) w.label,
];

/// 名前が[text]で始まる行。
Finder row(String text) =>
    find.byWidgetPredicate((w) => w is HubPick && w.label.startsWith(text));

/// 右の欄に出ている文（上からの順）。
List<String> pane(WidgetTester t) => [
  for (final w in t.widgetList(
    find.descendant(
      of: at('next-pane'),
      matching: find.byWidgetPredicate((w) => w is Text),
    ),
  ))
    if (w case Text(:final data, :final textSpan))
      data ?? textSpan!.toPlainText(),
];

/// 検索欄に書く。
Future<void> write(WidgetTester t, String text) async {
  await t.enterText(at('search-query'), text);
  await t.pumpAndSettle();
}

/// まん中の列。
final _middle = find
    .descendant(
      of: find.byWidgetPredicate(
        (w) =>
            w is ScrollView &&
            w.key is PageStorageKey<String> &&
            (w.key! as PageStorageKey<String>).value.endsWith(':recent'),
      ),
      matching: find.byType(Scrollable),
    )
    .first;

/// 月の見出し。
String monthName(String day) =>
    '${day.substring(0, 4) == hubToday().substring(0, 4) ? '' : '${day.substring(0, 4)}年'}${int.parse(day.substring(5, 7))}月';

void main() {
  group('全部の一覧', () {
    testWidgets('新しい月から20件ほどまで開いておき、それより古い月は畳む。押すと開け閉めできる', (t) async {
      await _open(
        t,
        withMemoList(withoutMemos(), [
          for (var i = 1; i <= 21; i++) Memo(i, '新しいメモ$i', at: on(1)),
          Memo(31, 'ひと月あまり前のメモ', at: on(40)),
          Memo(32, 'もっと前のメモ', at: on(80)),
        ]),
      );
      HubFold month(int days) => t.widget<HubFold>(
        find.byWidgetPredicate((w) {
          return w is HubFold &&
              w.tapKey == Key('month-${ago(days).substring(0, 7)}');
        }),
      );
      expect(
        [
          for (final d in [1, 40, 80])
            (month(d).title, month(d).note, month(d).open),
        ],
        [
          (monthName(ago(1)), '21件', true),
          (monthName(ago(40)), '1件', false),
          (monthName(ago(80)), '1件', false),
        ],
      );
      expect(rows(t), hasLength(21));
      await press(t, at('month-${ago(40).substring(0, 7)}'));
      expect(row('ひと月あまり前のメモ'), findsOneWidget);
      await press(t, at('month-${ago(1).substring(0, 7)}'));
      expect(rows(t), hasLength(1));
      // 検索して戻っても、開け閉めは変わらない。
      await write(t, 'もっと');
      expect(rows(t), hasLength(1));
      await write(t, '');
      expect((month(1).open, month(40).open), (false, true));
    });

    testWidgets('1か月に50件を超えたら、続きを50件ずつ出す。キーボードで押すと、出てきた先頭の1件へ移る', (t) async {
      await _open(
        t,
        withMemoList(withoutMemos(), [
          for (var i = 1; i <= 120; i++) Memo(i, 'メモ$i', at: on(1)),
        ]),
      );
      final more = at('month-${ago(1).substring(0, 7)}-more');
      String label() => t.widget<HubLink>(more).label;
      await t.scrollUntilVisible(more, 800, scrollable: _middle);
      await t.pumpAndSettle();
      expect(label(), 'さらに50件（残り70件）');
      final shown = rows(t).last;
      t.widget<HubLink>(more).focusNode!.requestFocus();
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      // 出ていた最後の1件の、次の1件に止まる。
      final focused = t.widget<HubPick>(
        find.ancestor(
          of: find.byElementPredicate(
            (e) => e == FocusManager.instance.primaryFocus!.context,
          ),
          matching: find.byType(HubPick),
        ),
      );
      final all = rows(t);
      expect(all.indexOf(focused.label), all.indexOf(shown) + 1);
      await t.scrollUntilVisible(more, 800, scrollable: _middle);
      await t.pumpAndSettle();
      expect(label(), '残りの20件');
      await press(t, more);
      expect(more, findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('行には、文と、種類・プロジェクト・時刻などの短い語を添える', (t) async {
      await _open(t, mixed());
      expect(rows(t), [
        'バックアップの方式を調べて、調べもの・${nextWritten('2026-11-20', hubToday())}',
        '駅から歩ける宿が3つ見つかった。 朝食つきは1つだけ。、10:00',
        '机の幅を測る、片付けたこと、AI Context Hub、12:00',
        '本の登録まで動いた、AIの作業、AI Context Hub、10:00',
        '直接渡す、配り方をどうするか、決めたこと、AI Context Hub、12:00',
        'ベランダでトマトを育ててみたい、10:00',
        '機種の比べ方の一覧、資料、10:00',
        '集まりは6人になった、10:00、編集済み',
        '読めなかった文、10:00、AIが読めていません',
        '古いメモ、10:00',
      ]);
      // 片付けたことは丸、決めたことはひし形。メモには印を付けない。
      Finder mark(String text, Type type) =>
          find.descendant(of: row(text), matching: find.byType(type));
      expect(mark('机の幅を測る', RingMark), findsOneWidget);
      expect(mark('直接渡す', DiamondMark), findsOneWidget);
      expect(mark('駅から歩ける宿が', RingMark), findsNothing);
      // 日付は、その日の先頭にだけ出す。昨日・違う年は、そう書く。
      expect(find.text('昨日'), findsOneWidget);
      expect(find.text('${ago(400).substring(0, 4)}年'), findsOneWidget);
      final day = ago(2),
          date =
              '${int.parse(day.substring(5, 7))}/${int.parse(day.substring(8))}';
      expect(find.text(date), findsOneWidget);
    });

    testWidgets('まだ何もなければ、そう伝える', (t) async {
      await _open(t, withoutMemos());
      expect(at('records-empty'), findsOneWidget);
      expect(rows(t), isEmpty);
    });
  });

  group('札と絞り込み', () {
    testWidgets('種類の札で絞り、もう一度押すと「すべて」に戻る。選んだ種類の名前は、行ではくり返さない', (t) async {
      await _open(t, mixed());
      ChoiceChip chip(String name) =>
          t.widget<ChoiceChip>(at('search-kind-$name'));
      expect(chip('all').selected, isTrue);
      await press(t, at('search-kind-decided'));
      expect((chip('all').selected, chip('decided').selected), (false, true));
      expect(foundCount(t), 1);
      expect(rows(t), ['直接渡す、配り方をどうするか、AI Context Hub、12:00']);
      await press(t, at('search-kind-done'));
      expect(rows(t), ['机の幅を測る、AI Context Hub、12:00']);
      await press(t, at('search-kind-work'));
      expect(rows(t), ['本の登録まで動いた、AI Context Hub、10:00']);
      await press(t, at('search-kind-reference'));
      expect(rows(t), ['機種の比べ方の一覧、10:00']);
      await press(t, at('search-kind-idea'));
      expect(rows(t), ['ベランダでトマトを育ててみたい、10:00']);
      await press(t, at('search-kind-memo'));
      expect(foundCount(t), 6);
      await press(t, at('search-kind-memo'));
      expect(chip('all').selected, isTrue);
      // 絞っていなければ、月ごとの一覧に戻る。
      expect(foundCount(t), isNull);
      expect(rows(t), hasLength(10));
    });

    testWidgets('プロジェクト・期間・ふだん出さない種類で絞り、付けた条件は、閉じていても見えて、1つずつ外せる', (t) async {
      await _open(t, mixed());
      await press(t, at('search-more'));
      Future<void> choose(String field, String option) async {
        await press(t, at(field));
        await t.tap(find.text(option).last);
        await t.pumpAndSettle();
      }

      await choose('search-project', 'AI Context Hub');
      // 絞っているプロジェクトの名前は、行ではくり返さない。
      expect(rows(t), [
        '机の幅を測る、片付けたこと、12:00',
        '本の登録まで動いた、AIの作業、10:00',
        '直接渡す、配り方をどうするか、決めたこと、12:00',
      ]);
      await choose('search-period', 'この7日間');
      await press(t, at('search-kind-action'));
      expect(at('search-none'), findsOneWidget);
      expect(find.text('この条件に当てはまるものは、まだありません。'), findsOneWidget);
      // 閉じても、付けた条件は残って見える。
      await press(t, at('search-more'));
      expect(at('search-narrowing'), findsNothing);
      for (final key in ['tab', 'project', 'days']) {
        expect(at('search-on-$key'), findsOneWidget, reason: key);
      }
      await press(t, at('search-on-project'));
      expect(at('search-on-project'), findsNothing);
      expect(rows(t), ['色をどうするか、足した問い、11:00', '電池を買う、10:00']);
      await press(t, at('search-on-tab'));
      expect(rows(t).first, startsWith('駅から歩ける宿が'));
      // 期間だけが残っている間は、まとめて外す文字は出さない。
      expect(at('search-clear'), findsNothing);
      await press(t, at('search-kind-done'));
      expect(rows(t), ['机の幅を測る、AI Context Hub、12:00']);
      await press(t, at('search-on-days'));
      expect(rows(t), hasLength(1));
      await press(t, at('search-more'));
      await choose('search-project', 'AI Context Hub');
      await choose('search-period', 'この30日');
      await press(t, at('search-clear'));
      expect(at('search-on-project'), findsNothing);
      expect(rows(t), hasLength(10));
      // 欄の値も、外した条件に合わせて戻る。
      expect(
        find.descendant(of: at('search-project'), matching: find.text('すべて')),
        findsWidgets,
      );
    });

    testWidgets('日を選んだまま絞り込みを選ぶと、日の選択を外して、全部から絞る', (t) async {
      final day = ago(1);
      await _open(
        t,
        withMemoList(withoutMemos(), [
          Memo(1, 'プロジェクトのメモ', at: on(1), project: projectId),
          Memo(2, '#旅行 の宿', at: on(1, 11)),
          Memo(3, '前のメモ', at: on(40), project: projectId),
        ]),
      );
      Future<void> pickDay() async {
        while (at('day-cell-$day').evaluate().isEmpty) {
          await press(t, at('day-month-previous'));
        }
        await press(t, at('day-cell-$day'));
        expect(at('day-title'), findsOneWidget);
        expect(rows(t), hasLength(2));
      }

      Future<void> choose(String field, String option) async {
        await press(t, at(field));
        await t.tap(find.text(option).last);
        await t.pumpAndSettle();
        expect(at('day-title'), findsNothing, reason: field);
      }

      await pickDay();
      await press(t, at('search-more'));
      await choose('search-project', 'AI Context Hub');
      // 月をまたいでも出る。古い月は畳まない（選んだ条件に当てはまるものが少ないので）。
      expect(rows(t), ['プロジェクトのメモ、10:00', '前のメモ、10:00']);
      // 日を選ぶと、ほかの条件は外れる。
      await pickDay();
      await choose('search-period', 'この7日間');
      expect(rows(t), ['#旅行 の宿、11:00', 'プロジェクトのメモ、AI Context Hub、10:00']);
    });
  });

  group('日を選ぶ', () {
    testWidgets('足したやることや締めも並べ、前後の日へ移れる。「すべて見る」で、見ていた所に戻る', (t) async {
      await _open(
        t,
        withMemoList(mixed(), [
          for (var i = 0; i < 30; i++) Memo(50 + i, 'ひと月前のメモ$i', at: on(8)),
        ]),
        size: const Size(1280, 800),
      );
      final list = t.state<ScrollableState>(_middle).position;
      list.jumpTo(700);
      await t.pumpAndSettle();
      // カレンダーは、右の欄にある。別の月なら、その月へ移ってから選ぶ。
      final day = ago(3);
      while (at('day-cell-$day').evaluate().isEmpty) {
        await press(t, at('day-month-previous'));
      }
      await press(t, at('day-cell-$day'));
      String title() => t.widget<HubSection>(at('day-title')).title;
      final date =
          '${int.parse(day.substring(5, 7))}月${int.parse(day.substring(8))}日';
      expect(title(), contains(date));
      expect(list.pixels, 0);
      expect(rows(t), [
        '見積もりの返事を確かめる、明日の自分へ、21:00',
        '直接渡す、配り方をどうするか、決めたこと、AI Context Hub、12:00',
        '色をどうするか、足した問い、11:00',
        '電池を買う、足したやること、10:00',
      ]);
      await press(t, at('day-previous'));
      expect(rows(t), ['ベランダでトマトを育ててみたい、10:00']);
      await press(t, at('day-next'));
      expect(title(), contains(date));
      // 札は、選んだ日の中でも使える。
      await press(t, at('search-kind-decided'));
      expect(rows(t), ['直接渡す、配り方をどうするか、AI Context Hub、12:00']);
      await press(t, at('search-kind-idea'));
      expect(find.text('この日に、この種類の記録はありません。'), findsOneWidget);
      await press(t, at('day-clear'));
      expect(at('day-title'), findsNothing);
      expect(list.pixels, 700);
    });

    testWidgets('日を選んでいるときに語を書くと、選んだ日から離れて、全部から探す', (t) async {
      final (_, _) = await _open(t, mixed());
      final day = ago(3);
      while (at('day-cell-$day').evaluate().isEmpty) {
        await press(t, at('day-month-previous'));
      }
      await press(t, at('day-cell-$day'));
      await write(t, '宿');
      expect(at('day-title'), findsNothing);
      expect(rows(t), ['駅から歩ける宿が3つ見つかった。 朝食つきは1つだけ。、10:00']);
      // 語を消すと、全部の一覧に戻り、欄に止まったまま続けて書ける。
      await press(t, at('search-erase'));
      expect(rows(t), hasLength(10));
      expect(
        t.widget<TextField>(at('search-query')).focusNode!.hasFocus,
        isTrue,
      );
    });
  });

  // 年が明けると、先月の名前にも年が付いて長くなる。
  for (final (size, scale) in const [
    (_wide, 1.3),
    (Size(900, 2400), 2.0),
    (Size(360, 800), 2.0),
  ]) {
    testWidgets('前の年の月を開いても、カレンダーの頭がはみ出さない（幅${size.width.toInt()}・文字$scale倍）', (
      t,
    ) async {
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await _open(
        t,
        withMemoList(mixed(), [Memo(9, '去年のメモ', at: on(400))]),
        size: size,
      );
      await openRecordNav(t);
      final year = '${int.parse(hubToday().substring(0, 4)) - 1}年';
      Finder named() =>
          find.descendant(of: at('day-month'), matching: find.byType(Text));
      while (!t.widget<Text>(named()).data!.startsWith(year)) {
        await press(t, at('day-month-previous'));
      }
      expect(t.takeException(), isNull);
      // 名前も「今月へ」も、欄の中に全部入っている。
      final box = t.getRect(at('part-calendar'));
      for (final part in [named(), at('day-month-next'), at('day-today')]) {
        expect(t.getRect(part).left, greaterThanOrEqualTo(box.left));
        expect(t.getRect(part).right, lessThanOrEqualTo(box.right));
      }
      await press(t, at('day-today'));
      expect(t.widget<Text>(named()).data, isNot(startsWith(year)));
    });
  }

  group('語で探す', () {
    testWidgets('いまの次の一手・現在地・プロジェクト・人も「いまの状態」に出し、押すと中身を開く', (t) async {
      await _open(
        t,
        withMemoList(ownRows(withPerson(fixtureFiles())), [
          Memo(1, 'サンプルを田中さんに見せた', at: on(1)),
        ]),
      );
      await write(t, 'サンプル');
      expect(at('record-now'), findsOneWidget);
      final next = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('next-row-'),
      );
      expect(next, findsWidgets);
      await press(t, next.first);
      expect(at('next-pane'), findsOneWidget);
      expect(
        find.descendant(of: at('next-pane'), matching: at('pane-close')),
        findsOneWidget,
      );
      await press(t, at('pane-close'));
      await write(t, '田中');
      await press(t, at('now-person-tanaka'));
      expect(at('person-edit'), findsOneWidget);
      await openPage(t, 'recent');
      await write(t, 'Context');
      await press(t, at('now-project-$projectId'));
      expect(at('project-title'), findsOneWidget);
    });

    testWidgets('一致の多い順に並べ替えられ、見つからないときは条件を外して探し直せる', (t) async {
      await _open(
        t,
        withMemoList(withoutMemos(), [
          Memo(1, '宿を1つ見た', at: on(1)),
          Memo(2, '宿、宿、宿。駅の近くの宿を比べた', at: on(5)),
          Memo(3, '宿と電車', at: on(9), work: true),
        ]),
      );
      await write(t, '宿 駅');
      final both = foundCount(t);
      expect(both, isNotNull);
      await write(t, '宿');
      expect(foundCount(t), 3);
      expect(rows(t).first, startsWith('宿を1つ見た'));
      await press(t, at('search-sort'));
      expect(rows(t).first, startsWith('宿、宿、宿。'));
      await press(t, at('search-kind-done'));
      expect(find.text('「宿」は、この条件では見つかりませんでした。'), findsOneWidget);
      await press(t, at('search-wider'));
      expect(foundCount(t), 3);
      // 並べ方は、条件を外しても変わらない。
      expect(rows(t).first, startsWith('宿、宿、宿。'));
      await write(t, 'どこにもない語');
      expect(find.text('「どこにもない語」は、見つかりませんでした。'), findsOneWidget);
      expect(at('search-wider'), findsNothing);
    });

    testWidgets('行に出している文に語がなければ、当たった所を添える', (t) async {
      await _open(
        t,
        withPerson(
          withMemoList(ownRows(fixtureFiles()), [
            Memo(
              1,
              '## 現在地\n- 本の登録まで動いた\n## 決定\n- 保存は圧縮しない',
              at: on(1),
              work: true,
              project: projectId,
            ),
          ]),
        ),
      );
      await write(t, '登録');
      expect(rows(t), ['本の登録まで動いた、AIの作業、AI Context Hub、10:00']);
      await write(t, '圧縮');
      expect(rows(t).single, contains('決定 保存は圧縮しない'));
      // プロジェクトと人は、名前に当たっていなければ、どこに当たったかを添える。
      await write(t, '手動領域');
      expect(
        t.widget<HubLine>(at('now-project-$projectId')).below,
        startsWith('（手動領域: '),
      );
      await write(t, 'context');
      expect(t.widget<HubLine>(at('now-project-$projectId')).below, isNull);
      await write(t, '田中');
      final person = t.widget<HubLine>(at('now-person-tanaka'));
      expect((person.title, person.below), ('田中さん', null));
    });

    testWidgets('「アイデア」では、メモの文と違うAIの要約だけを添える。編集する前のメモから作ったものは添えない', (t) async {
      const root = Memo(
            801,
            '窓を開けて寝ると、よく眠れた。',
            at: '2026-11-01T00:00:00Z',
            idea: '夜は窓を開けておく',
          ),
          edit = Memo(
            802,
            '窓を閉めて寝ると、よく眠れた。',
            at: '2026-11-02T00:00:00Z',
            edits: 801,
          ),
          same = Memo(
            803,
            '旅行の前に、荷物の一覧を作る。',
            at: '2026-11-03T00:00:00Z',
            // 本体は、短いメモでは、メモの文をそのまま要約にする。
            idea: '旅行の前に、荷物の一覧を作る。',
          );
      await _open(
        t,
        withMemoList(fixtureFiles(), [
          root,
          edit,
          same,
          Memo(
            804,
            'ベランダでトマトを育ててみたい。${'土と鉢の大きさ、日当たりも見ておく。' * 6}',
            at: '2026-11-04T00:00:00Z',
            idea: '家庭菜園を始める案',
          ),
        ]),
      );
      await press(t, at('search-kind-idea'));
      String label(String start) => t.widget<HubPick>(row(start)).label;
      expect(label('ベランダで'), contains('AIの要約: 家庭菜園を始める案'));
      expect(label('旅行の前に'), isNot(contains('AIの要約')));
      expect(label('窓を閉めて'), isNot(contains('AIの要約')));
      // 開けば、前のメモから作ったものだと断ったうえで読める。
      await press(t, row('窓を閉めて'));
      expect(at('idea-before-edit'), findsOneWidget);
      expect(pane(t), contains('夜は窓を開けておく'));
      await press(t, row('ベランダで'));
      expect(at('idea-before-edit'), findsNothing);
    });

    testWidgets('種類か期間で絞ると、「いまの状態」は出さず、足したときの記録を並べる', (t) async {
      await _open(t, {
        ...nextVault(const [Seed('牛乳を買う')]),
        ...withMemoList(const {}, [Memo(1, '牛乳は2本', at: on(1))]),
      });
      await write(t, '牛乳');
      expect(at('record-now'), findsOneWidget);
      expect(rows(t), hasLength(1));
      await press(t, at('search-kind-memo'));
      expect(at('record-now'), findsNothing);
      expect(rows(t), hasLength(1));
      await press(t, at('search-more'));
      await press(t, at('search-kind-action'));
      expect(at('record-now'), findsNothing);
      expect(rows(t).single, startsWith('牛乳を買う'));
    });

    testWidgets('話ごとに分けたメモの、分けなかった部分の文でも見つかり、開ける', (t) async {
      await _open(t, withMemo(records: [splitRecord], parts: true));
      await write(t, '暑かった');
      expect(rows(t).single, contains('今日は暑かった'));
      await press(t, find.byType(HubPick));
      expect(
        find.descendant(
          of: at('next-pane'),
          matching: find.textContaining('今日は暑かった', findRichText: true),
        ),
        findsOneWidget,
      );
    });
  });

  group('右の欄', () {
    testWidgets('片付けたことを押すと、もとのメモと「元に戻す」を出す。繰り返しの回と締めも、中身を出す', (t) async {
      final (_, access) = await _open(t, withDays(fixtureFiles()));
      Future<void> pick(String day, String text) async {
        while (at('day-cell-$day').evaluate().isEmpty) {
          await press(t, at('day-month-previous'));
        }
        await press(t, at('day-cell-$day'));
        await press(t, row(text));
        // 選んだ行には、印の地が付く。
        expect(t.widget<HubPick>(row(text)).selected, isTrue);
      }

      Future<void> leave() async {
        await press(t, at('pane-close'));
        await press(t, at('day-clear'));
      }

      await pick('2026-11-24', 'サンプルの検索を確認する。');
      expect(pane(t).take(2), [
        'サンプルの検索を確認する。',
        '${nextOn('2026-11-24', hubToday())}片付けた',
      ]);
      expect(at('source-record'), findsOneWidget);
      expect(at('pane-project'), findsOneWidget);
      await press(t, at('record-reopen'));
      expect(access.sent.single.meta['operation'], 'item-resolution');
      expect(access.sent.single.meta['action'], 'reopen');
      expect(pane(t).join(), contains('元に戻しています'));
      expect(at('record-reopen'), findsNothing);
      await leave();
      // いまの一覧にないものは、戻せないと伝える。
      await pick('2026-11-24', '今は一覧にない項目');
      expect(pane(t).last, 'いまの一覧にはないので、ここからは元に戻せません。');
      expect(at('record-reopen'), findsNothing);
      await leave();
      await pick('2026-11-24', '見積もりの返事を確かめる');
      expect(pane(t), [
        '見積もりの返事を確かめる',
        '${nextWritten('2026-11-24', hubToday())}を締めたときの、「明日の自分へ」',
      ]);
      await leave();
      await pick('2026-11-20', 'サンプルの検索を確認する。、繰り返しの回');
      expect(pane(t).join(), contains('この回を完了にしたか、見送った'));
      expect(pane(t).join(), contains('次の回'));
      // この回を付けた項目の、いまの中身に替わる（見本の回は、まだ決めていないことに付けてある）。
      await press(t, at('record-item'));
      expect(at('record-item'), findsNothing);
      expect(pane(t).first, 'Discord実機接続は承認後に確認する。');
      // 週次レビューをした印は、中身がないので押せない。
      await press(t, at('pane-close'));
      await press(t, at('day-next'));
      final review = row('週次レビュー');
      expect(review, findsOneWidget);
      expect(t.widget<HubPick>(review).onTap, isNull);
    });

    testWidgets('決めたことを押すと、問いと理由を出す', (t) async {
      await _open(t, mixed());
      await press(t, row('直接渡す'));
      expect(pane(t), [
        '直接渡す',
        '${int.parse(ago(3).substring(5, 7))}/${int.parse(ago(3).substring(8))}に決めた',
        'AI Context Hub',
        '問い',
        '配り方をどうするか',
        '理由',
        '早く試せる',
        'いまの一覧にはないので、ここからは元に戻せません。',
      ]);
      await press(t, at('pane-project'));
      expect(at('project-title'), findsOneWidget);
    });

    testWidgets('反映待ちのメモを開いて「ほか」を開いたまま、受け取られても、閉じずに続きを使える', (t) async {
      final (c, access) = await _open(t, withoutMemos());
      await c.save(
        const CaptureDraft(
          operationId: '11111111-1111-4111-8111-111111111111',
          text: '受け取りを待つメモ',
        ),
      );
      await t.pumpAndSettle();
      await press(t, row('受け取りを待つメモ'));
      expect(row('受け取りを待つメモ、'), findsOneWidget);
      expect(at('record-pending'), findsOneWidget);
      final id = access.requests.keys.single;
      access.files = withMemoList(access.files, [
        Memo(
          1,
          '受け取りを待つメモ',
          at: '${access.sent.single.meta['occurred_at']}',
          meta: {'source_event_id': id},
        ),
      ]);
      access.accept(id, input: ulidId('IN', 1));
      await c.reload();
      await t.pumpAndSettle();
      expect(at('record-pending'), findsNothing);
      expect(at('record-body'), findsOneWidget);
      expect(t.widget<HubPick>(row('受け取りを待つメモ')).selected, isTrue);
      await openRecordMore(t);
      await c.reload();
      await t.pumpAndSettle();
      expect(at('record-more-choices'), findsOneWidget);
      // 閉じると、その行に戻る。
      await press(t, at('pane-close'));
      expect(at('record-body'), findsNothing);
      expect(t.widget<HubPick>(row('受け取りを待つメモ')).selected, isFalse);
    });
  });

  group('タグと、編集の反映待ち', () {
    final files = withMemoList(withoutMemos(), [
      Memo(1, '#旅行 の持ち物', at: on(1), project: projectId),
      Memo(2, 'ほかのメモ', at: on(2)),
      Memo(3, '#旅行 の宿', at: on(3)),
    ]);
    for (final (size, searching) in const [
      (_wide, false),
      (_wide, true),
      (_phone, false),
    ]) {
      testWidgets('読んでいるメモのタグを押して絞った後、「戻る」で読んでいた所へ戻る（幅${size.width.toInt()}'
          '${searching ? '・探しているとき' : ''}）', (t) async {
        await _open(t, files, size: size);
        if (searching) await write(t, '持ち物');
        final before = rows(t);
        await press(t, row('#旅行 の持ち物'));
        await press(t, at('record-tag-旅行'));
        await settleRows(t);
        expect(at('search-tag'), findsOneWidget);
        expect(rows(t), hasLength(2));
        if (size == _phone) {
          expect(await t.binding.handlePopRoute(), isTrue);
        } else {
          await press(t, at('page-back'));
        }
        await settleRows(t);
        expect(at('search-tag'), findsNothing);
        expect(rows(t), before);
        // 探していた語も残っている。
        if (searching) {
          expect(
            t.widget<TextField>(at('search-query')).controller!.text,
            '持ち物',
          );
        }
      });
    }

    testWidgets('編集の反映を待っている間も、絞り込みに残り、文脈かごに入れて外せる', (t) async {
      final (c, access) = await _open(t, files);
      await press(t, row('#旅行 の持ち物'));
      await press(t, at('record-more'));
      await press(t, at('record-basket'));
      final id = c.basket.ids.single;
      const op = '11111111-1111-4111-8111-111111111111';
      access.files = {
        ...files,
        'Input/${req(op)}.md': encodePacket({
          'schema_version': 1,
          'request_id': req(op),
          'source': 'context-hub-client/$op',
          'occurred_at': on(0, 9),
          'operation': 'correct',
          'target_id': ulidId('IN', 1),
        }, '#旅行 の持ち物と傘'),
      };
      await c.reload();
      await settleRows(t);
      expect(rows(t).first, startsWith('#旅行 の持ち物と傘'));
      // 開いている中身も、かごに入っていることも、そのまま。
      expect(pane(t), contains('文脈かごから外す'));
      await press(t, at('record-basket'));
      expect(c.basket.ids, isEmpty);
      await press(t, at('record-basket'));
      expect(c.basket.ids, [id]);
      await press(t, at('record-tag-旅行'));
      await settleRows(t);
      expect(rows(t), hasLength(2));
      expect(rows(t).first, startsWith('#旅行 の持ち物と傘'));
    });
  });

  group('AIに頼む', () {
    /// 本体が書く形の、聞いた問いの答え。
    Map<String, Object?> answer([Map<String, Object?> extra = const {}]) => {
      'schema_version': 1,
      'id': 'ASK-01M7AAAAAAAAAAAAAAAAAAAA00',
      'status': 'answered',
      'question': 'バックアップは？',
      'project': projectId,
      'source': 'cli',
      'asked_at': on(1),
      'attempts': 1,
      'last_attempt_at': on(1),
      'answered_at': on(1, 11),
      'sentences': [
        {
          'text': '週1回まとめて取ります。',
          'evidence': [
            {'input_id': inputId, 'quote': '週1回'},
            {'input_id': ulidId('IN', 99), 'quote': '届いていないメモ'},
          ],
        },
      ],
      'candidates': [
        {
          'input_id': inputId,
          'root_id': inputId,
          'occurred_at': '2026-09-14T00:00:00Z',
          'kind': 'work-summary',
        },
      ],
      'dropped': 1,
      'model': 'mock',
      'error': null,
      ...extra,
    };
    Map<String, String> asked([Map<String, Object?> extra = const {}]) => {
      ...withResearch(fixtureFiles()),
      '90_system/answers/ASK-01M7AAAAAAAAAAAAAAAAAAAA00.json': jsonEncode(
        answer(extra),
      ),
    };
    String question(WidgetTester t, [String name = 'ask']) =>
        t.widget<TextField>(at('$name-question')).controller!.text;

    testWidgets('探した語のまま聞ける。書きかけは、閉じても、ほかの画面へ移っても残り、「やめる」で消える', (t) async {
      final (c, access) = await _open(t, mixed());
      await write(t, '宿はいくつ見つけた？');
      await press(t, at('find-ask'));
      expect(question(t), '宿はいくつ見つけた？');
      // 頼む欄を開いている間は、入口をもう一度は出さない。
      expect(at('find-ask'), findsNothing);
      await t.enterText(at('ask-question'), '宿はいくつ見つけた？駅から歩ける？');
      await t.pumpAndSettle();
      await press(t, at('ask-close'));
      expect(at('ask-question'), findsNothing);
      await openPage(t, 'home');
      await openPage(t, 'recent');
      await press(t, at('records-ask'));
      // 書きかけがあれば、探した語では上書きしない。
      expect(question(t), '宿はいくつ見つけた？駅から歩ける？');
      await press(t, at('ask-cancel'));
      expect(at('ask-question'), findsNothing);
      await press(t, at('records-ask'));
      expect(question(t), isEmpty);
      expect(t.widget<FilledButton>(at('ask-send')).onPressed, isNull);
      // 2つの頼み方は、別々に書きかけを持つ。
      await t.enterText(at('ask-question'), '問い');
      await press(t, at('records-research'));
      expect(question(t, 'research'), isEmpty);
      await press(t, at('records-ask'));
      expect(question(t), '問い');
      await press(t, at('ask-send'));
      expect(access.sent.single.meta['operation'], 'ask');
      expect(at('ask-question'), findsNothing);
      // 送った問いは、すぐ一覧に並ぶ。取り消すと、書いた文が戻る。
      expect(row('問い、答え待ち'), findsOneWidget);
      await press(t, find.text('取り消す'));
      expect(row('問い、答え待ち'), findsNothing);
      await press(t, at('records-ask'));
      expect(question(t), '問い');
      expect(c.error, isNull);
    });

    testWidgets('送った問いを取り消すと、書き始めていた次の問いを消さずに、その前に足す', (t) async {
      final (_, access) = await _open(t, asked());
      for (final (name, title) in [
        ('ask', 'AIに聞く'),
        ('research', '調べてまとめる'),
      ]) {
        Future<void> ask(String words) async {
          await press(t, at('records-$name'));
          await t.enterText(at('$name-question'), words);
          await t.pumpAndSettle();
        }

        await ask('宿はいくつ見つけた？');
        await press(t, at('$name-send'));
        await ask('駅から歩ける？');
        await press(t, find.widgetWithText(SnackBarAction, '取り消す'));
        expect(access.requests, isEmpty, reason: name);
        expect(question(t, name), '宿はいくつ見つけた？\n\n駅から歩ける？');
        expect(
          noticeText(t),
          undoneNotice('書いたことは、「$title」の書きかけの前に足しました。'),
        );
        await press(t, at('ask-cancel'));
      }
    });

    testWidgets('続けて2回押しても1回だけ送り、送っている間に書き足した文は残す', (t) async {
      final (_, access) = await _open(t, asked());
      await press(t, at('records-ask'));
      await t.enterText(at('ask-question'), '宿はいくつ見つけた？');
      await t.pumpAndSettle();
      access.delay = const Duration(milliseconds: 400);
      await t.tap(at('ask-send'));
      await t.tap(at('ask-send'));
      await passTime(t, const Duration(milliseconds: 100));
      await t.enterText(at('ask-question'), '宿はいくつ見つけた？駅から歩ける？');
      await passTime(t, const Duration(seconds: 3));
      access.delay = Duration.zero;
      await settleRows(t);
      expect(access.sent.single.body.trim(), '宿はいくつ見つけた？');
      await press(t, at('records-ask'));
      expect(question(t), '宿はいくつ見つけた？駅から歩ける？');
    });

    testWidgets('答えを1画面に広げて読み、言い方を変えて、もう一度聞ける', (t) async {
      await _open(t, asked());
      await press(t, row('バックアップは？、届きました'));
      expect(pane(t).join(), contains('根拠を確かめられなかった文を1件、除きました。'));
      // 届いていない根拠は、押せない。
      expect(
        find.descendant(
          of: at('ask-evidence-${ulidId('IN', 99)}'),
          matching: find.byType(InkWell),
        ),
        findsNothing,
      );
      expect(pane(t).join(), contains('この端末に、まだ届いていません'));
      await press(t, at('answer-widen'));
      expect(find.text('AIの答え'), findsOneWidget);
      expect(find.text('週1回まとめて取ります。'), findsOneWidget);
      await press(t, at('answer-again'));
      expect(find.text('AIの答え'), findsNothing);
      expect(question(t), 'バックアップは？');
      expect(
        find.descendant(
          of: at('ask-project'),
          matching: find.text('AI Context Hub'),
        ),
        findsWidgets,
      );
    });

    testWidgets('別の問いの書きかけがあれば、替えるかを聞いてから、聞き直す問いを入れる', (t) async {
      await _open(t, asked());
      await press(t, at('records-ask'));
      await t.enterText(at('ask-question'), '書きかけの問い');
      await t.pumpAndSettle();
      await press(t, at('ask-close'));
      Future<void> again() async {
        await press(t, row('バックアップは？、届きました'));
        await press(t, at('answer-widen'));
        await press(t, at('answer-again'));
        expect(
          find.text('「書きかけの問い」と書いてあります。これを消して、「バックアップは？」に替えますか？'),
          findsOneWidget,
        );
      }

      // 「続きを書く」なら、書きかけのまま開く。
      await again();
      await press(t, find.text('続きを書く'));
      expect(question(t), '書きかけの問い');
      await press(t, at('ask-close'));
      await again();
      await press(t, at('confirm-action'));
      expect(question(t), 'バックアップは？');
      // 同じ問いなら、聞かない。
      await press(t, at('ask-close'));
      await press(t, row('バックアップは？、届きました'));
      await press(t, at('answer-widen'));
      await press(t, at('answer-again'));
      expect(at('confirm-action'), findsNothing);
      expect(question(t), 'バックアップは？');
    });

    testWidgets('答えが見つからなかったときは、問いに近かったメモを並べ、押すと開ける', (t) async {
      await _open(
        t,
        asked({'status': 'not-found', 'sentences': <Object?>[], 'dropped': 0}),
      );
      await press(t, row('バックアップは？'));
      expect(find.text('メモには見当たりませんでした。'), findsOneWidget);
      expect(at('answer-near'), findsOneWidget);
      await press(
        t,
        find.descendant(
          of: at('answer-near'),
          matching: find.textContaining('サンプルで原文保存を確認した。'),
        ),
      );
      expect(recordPage, findsOneWidget);
    });

    testWidgets('答えられなかったときは、理由を朱で出し、聞き直せる', (t) async {
      await _open(
        t,
        asked({
          'status': 'failed',
          'sentences': <Object?>[],
          'dropped': 0,
          'error': 'project-missing',
        }),
      );
      await press(t, row('バックアップは？、答えられませんでした'));
      expect(t.widget<HubNote>(at('answer-failed')).late, isTrue);
      expect(pane(t).join(), contains('選んだプロジェクトが見つからなくなりました'));
      await press(t, at('answer-again'));
      expect(question(t), 'バックアップは？');
    });

    testWidgets('調べる前に取り消したものは、失敗とは言わず、もう一度頼める', (t) async {
      await _open(t, {
        ...mixed(),
        '90_system/research/$researchId.json': jsonEncode(
          researchRecord({
            'status': 'failed',
            'error': 'cancelled',
            'title': '',
            'report': '',
            'web_sources': <Object>[],
            'record_sources': <Object>[],
          }),
        ),
      });
      await press(t, row('バックアップの方式を調べて、調べもの・取り消しました'));
      expect(text(t, 'answer-stopped'), '調べる前に取り消しました。');
      expect(at('answer-failed'), findsNothing);
      expect(at('answer-widen'), findsNothing);
      await press(t, at('answer-again'));
      expect(question(t, 'research'), 'バックアップの方式を調べて');
    });
  });

  testWidgets('電話で文字を大きくしても、見出しは折り返さず、「絞り込み」は右の端に残る', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(t, mixed(), size: _phone);
    final title = t.renderObject<RenderParagraph>(
      find.descendant(of: at('screen-title'), matching: find.byType(RichText)),
    );
    expect(title.size.height, lessThan(title.text.style!.fontSize! * 1.3 * 2));
    final narrow = t.getRect(at('search-more'));
    expect(narrow.left, greaterThan(0));
    expect(narrow.right, lessThanOrEqualTo(_phone.width));
    // 札を横に流しても、動かない。
    await t.drag(at('search-kinds'), const Offset(-300, 0));
    await t.pumpAndSettle();
    expect(t.getRect(at('search-more')), narrow);
    await press(t, at('search-more'));
    expect(at('search-project'), findsOneWidget);
  });

  testWidgets('狭い画面で文字を大きくしても、カレンダーの日の数字が、隣とつながらない', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await _open(t, mixed(), size: const Size(320, 640));
    await openRecordNav(t);
    final month = hubToday().substring(0, 7);
    for (final day in ['10', '11', '12', '28']) {
      final cell = at('day-cell-$month-$day'),
          number = t.renderObject<RenderParagraph>(
            find.descendant(of: cell, matching: find.byType(RichText)),
          );
      expect(
        number.getMaxIntrinsicWidth(double.infinity),
        lessThanOrEqualTo(t.getSize(cell).width - 5),
        reason: day,
      );
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('狭い画面では、押した1件を下から出る面に出し、日付・ふりかえり・人は上の印から開く', (t) async {
    await _open(t, mixed(), size: _phone);
    expect(at('next-pane'), findsNothing);
    await press(t, row('駅から歩ける宿が'));
    expect(at('next-sheet'), findsOneWidget);
    expect(at('record-body'), findsOneWidget);
    await press(t, at('pane-close'));
    expect(at('next-sheet'), findsNothing);
    await openRecordNav(t);
    expect(at('next-sheet'), findsOneWidget);
    final day = ago(1);
    while (at('day-cell-$day').evaluate().isEmpty) {
      await press(t, at('day-month-previous'));
    }
    await press(t, at('day-cell-$day'));
    // 日を選ぶと、面を閉じて、その日を並べる。
    expect(at('next-sheet'), findsNothing);
    expect(at('day-title'), findsOneWidget);
    expect(rows(t), ['駅から歩ける宿が3つ見つかった。 朝食つきは1つだけ。、10:00']);
    // 端末の「戻る」で、開いた面を閉じる。
    await press(t, row('駅から歩ける宿が'));
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pumpAndSettle();
    expect(at('next-sheet'), findsNothing);
    expect(at('day-title'), findsOneWidget);
  });
}
