import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:context_hub_client/ui/hub/item_more.dart';
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/look/tap.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/pick.dart';
import 'package:context_hub_client/ui/look/row.dart';
import 'package:context_hub_client/ui/look/select.dart';
import 'package:context_hub_client/ui/record_view.dart';
import 'package:context_hub_client/ui/shortcuts.dart' show usesCommandKey;
import 'package:context_hub_client/ui/waiting_line.dart';

/// いま開いている画面の題名（詳細を開いているときは、詳細の題名）。
/// 主な画面には上の帯がないので、開いている画面の名前から引く。
String topTitle(WidgetTester tester) {
  final bars = tester.widgetList<AppBar>(find.byType(AppBar));
  if (bars.isNotEmpty) return (bars.last.title as Text).data!;
  return hubPageTitle(tester.widget<HubView>(find.byType(HubView)).page)!;
}

/// 見えるところまで送って押し、落ち着くまで待つ。
Future<void> tapShown(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// いま止まっているところが、[key]の付いた部品か、その中か。
bool focusedIn(String key) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return false;
  var found = context.widget.key == Key(key);
  context.visitAncestorElements((e) {
    found = found || e.widget.key == Key(key);
    return !found;
  });
  return found;
}

/// [key]の付いた部品の中の、最初の止まれるところへ移る。
Future<void> focusOn(WidgetTester tester, String key) async {
  await showInNext(tester, find.byKey(Key(key)));
  FocusManager.instance.rootScope.descendants.firstWhere((n) {
    final context = n.context;
    if (n is FocusScopeNode ||
        context == null ||
        !n.canRequestFocus ||
        n.skipTraversal) {
      return false;
    }
    var inside = context.widget.key == Key(key);
    context.visitAncestorElements((e) {
      inside = inside || e.widget.key == Key(key);
      return !inside;
    });
    return inside;
  }).requestFocus();
  await tester.pumpAndSettle();
}

/// 記録などの画面の、左上の「戻る」を押す（`pageBack`は、英語の「Back」を探す）。動きが終わるのは待たない。
Future<void> goBack(WidgetTester t) => t.tap(find.byType(BackButton));

/// 画面を、本人が開くときと同じ入口から開く。
///
/// 主な画面は左の並び（狭い画面では下のタブ。「次の一手」は「今日」の切り替え）、「この7日間」などは「記録」の右の欄
/// （狭い画面では、右上の印から下に出る面）に並ぶ入口、アイデアは「記録」の札、「いつかやる」は「次の一手」のいちばん下、設定は見た目の面から開く。
/// 入口が今は出ていない画面（中身のない「調べてまとめる」など）は直接開く。
///
/// 画面が替わった直後は、続けて押した1回が別のものに当たらないよう、丸などを受けない。その間を過ぎるまで待つ。
Future<void> openPage(WidgetTester tester, String page) async {
  await _openPage(tester, page);
  await tester.pump(HubViewState.shiftHold);
}

Future<void> _openPage(WidgetTester tester, String page) async {
  Finder key(String name) => find.byKey(Key(name));
  if (hubMainPages.contains(page)) {
    if (key('nav-$page').evaluate().isEmpty) {
      await tapShown(tester, key('nav-home'));
      // 切り替えの2つ目（1つ目は「今日」）。
      return tapShown(tester, key('day-switch-1'));
    }
    return tapShown(tester, key('nav-$page'));
  }
  if (page == 'settings') {
    if (key('nav-look').evaluate().isEmpty) await openPage(tester, 'home');
    await tapShown(tester, key('nav-look'));
    return tapShown(tester, key('nav-settings'));
  }
  if (page == 'intake') return openIntake(tester);
  final (from, entry) = switch (page) {
    'someday' => ('next', 'next-someday'),
    'ideas' => ('recent', 'search-kind-idea'),
    _ => ('recent', 'records-$page'),
  };
  await openPage(tester, from);
  if (from == 'recent' && page != 'ideas') await openRecordNav(tester);
  if (key(entry).evaluate().isEmpty) return openDirect(tester, page);
  await tapShown(tester, key(entry));
}

/// 「記録」の、日付・ふりかえり・人の入口を出す。広い画面では、何も選んでいない間は右の欄に出ている。
Future<void> openRecordNav(WidgetTester tester) async {
  final open = find.byKey(const Key('records-nav')),
      close = find.byKey(const Key('pane-close'));
  // 直前に押したボタン（欄を閉じる「×」など）と同じ所に出るので、続けて押した分とみなされないように、間をあける。
  await settleRows(tester);
  if (find.byKey(const Key('next-pane')).evaluate().isEmpty) {
    await showInNext(tester, open, up: true);
    await tapShown(tester, open);
  } else if (close.evaluate().isNotEmpty) {
    await tapShown(tester, close);
  }
}

/// 画面を、入口を通らずに開く（画面の中の動きだけを確かめるとき）。
Future<void> openDirect(WidgetTester tester, String page) async {
  tester.widget<HubView>(find.byType(HubView)).onNavigate(page);
  await settleRows(tester);
}

/// 「書く」を開き、[way]番目の書き方（0＝メモ、1＝やること、2＝AIと考える）にする。
Future<void> openWrite(WidgetTester tester, [int way = 0]) async {
  await tapShown(tester, find.byKey(const Key('new-memo')));
  if (way > 0) await turnWrite(tester, way);
}

/// 開いている「書く」の、書き方を替える。
Future<void> turnWrite(WidgetTester tester, int way) =>
    tapShown(tester, find.byKey(Key('write-way-$way')));

/// 開いている書く面を、下の帯の「閉じる」（足すだけの面では「やめる」）で閉じる。
Future<void> closeWrite(WidgetTester tester) =>
    tapShown(tester, find.byKey(const Key('dialog-close')));

/// 開いている「メモを編集」（か「文を直す」）で、文を[text]にして保存する。
Future<void> saveEdit(WidgetTester tester, String text) async {
  await tester.enterText(find.byKey(const Key('correction-text')), text);
  // 直したところがあるかを見て、押せるようになる。
  await tester.pump();
  await tapShown(tester, find.byKey(const Key('save-correction')));
}

/// 書く面の「ほか」を開く（もう開いていれば、そのまま）。
Future<void> openWriteMore(WidgetTester tester) async {
  if (find.byKey(const Key('write-more-parts')).evaluate().isEmpty) {
    await tapShown(tester, find.byKey(const Key('write-more')));
  }
}

/// 選んだものの札[tag]を、右の印で外す。
Future<void> dropTag(WidgetTester tester, String tag) => tapShown(
  tester,
  find.descendant(of: find.byKey(Key(tag)), matching: find.byType(HubTap)),
);

/// 選ぶ欄[field]を開いて、一覧の[option]を選ぶ。
Future<void> choose(WidgetTester tester, String field, String option) async {
  await tapShown(tester, find.byKey(Key(field)));
  // 一覧の行は、欄の大きさを決めるためにも組み立てられるので、開いた一覧の方（後ろ）を押す。
  await tester.tap(find.byKey(Key(option)).last);
  await tester.pumpAndSettle();
}

/// 足す面の期日を、日付を選ぶ画面で[day]（YYYY-MM-DD）にする。
Future<void> pickDue(WidgetTester tester, String day) async {
  await choose(tester, 'action-due', 'action-due-pick');
  final dialog = find.byType(DatePickerDialog);
  // 一覧から選ぶ画面を、日付を打つ画面に替える。
  await tester.tap(
    find.descendant(of: dialog, matching: find.byIcon(Icons.edit_outlined)),
  );
  await tester.pumpAndSettle();
  await tester.enterText(
    find.descendant(of: dialog, matching: find.byType(TextField)),
    MaterialLocalizations.of(tester.element(dialog))
        .formatCompactDate(DateTime.parse(day)),
  );
  await tester.tap(
    find.descendant(of: dialog, matching: find.byType(TextButton)).last,
  );
  await tester.pumpAndSettle();
  expect(dialog, findsNothing);
}

/// 足す面の期日の欄に、いま出ている言い方。
String dueShown(WidgetTester tester) => tester
    .widget<HubSelect<String>>(find.byKey(const Key('action-due')))
    .shown!;

/// 「AIと考える」を、「書く」の切り替えから開く（書く欄の鍵は、メモと同じ`memo-text`）。
Future<void> openGuided(WidgetTester tester) async {
  await openWrite(tester);
  // やることを足せない本体では、書き方が2つになる。
  final three = find.byKey(const Key('write-way-2')).evaluate().isNotEmpty;
  await turnWrite(tester, three ? 2 : 1);
}

/// 次の一手（か、「まだ決めていないこと」）を足すだけの面を、キーボードから開く。
Future<void> openAdd(WidgetTester tester) async {
  final modifier = usesCommandKey
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

/// 「反映待ち」の画面を、反映の様子の表示から開く。表示は、広い画面では左の並びの下にいつも、狭い画面では示すことがあるときだけ右上に出る。
/// 狭い画面で示すことがないときは、直接開く。
Future<void> openIntake(WidgetTester tester) async {
  final side = find.byKey(const Key('nav-sync')),
      mark = side.evaluate().isEmpty ? find.byKey(const Key('bar-sync')) : side;
  if (mark.evaluate().isEmpty) return openDirect(tester, 'intake');
  await tapShown(tester, mark);
  await tapShown(tester, find.byKey(const Key('sync-intake')));
}

/// 「送ったものの一覧」で、送ったもの[id]（受付ID）の行を押して、中身と操作を出す。[withdrawn]なら、「取り消した依頼」の行を押す。
Future<void> openSent(
  WidgetTester tester,
  String id, {
  bool withdrawn = false,
}) async {
  await openRow(
    tester,
    find.byKey(Key(withdrawn ? 'withdrawn-$id' : 'intake-row-$id')),
  );
  expect(find.byKey(const Key('intake-request')), findsOneWidget);
}

/// 開いている「送ったもの」の、いまの様子の説明。
String sentState(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(const Key('intake-state')),
        matching: find.byWidgetPredicate((w) => w is Text),
        matchRoot: true,
      ),
    )
    .map((w) => w.data ?? '')
    .join('\n');

/// 「この7日間」の「見直す」を開き、段[step]（`WeekStep`の名前）の中身を出す。
Future<void> openWeekStep(WidgetTester tester, String step) async {
  await openPage(tester, 'weekly');
  await settleRows(tester);
  final fold = find.byWidgetPredicate(
    (w) => w is HubFold && w.tapKey == Key('weekly-step-$step'),
  );
  expect(fold, findsOneWidget, reason: '「見直す」に、段「$step」がありません');
  if (tester.widget<HubFold>(fold).open) return;
  await tapShown(tester, find.byKey(Key('weekly-step-$step')));
}

/// 1画面に開いた記録（記録の詳細）。
final recordPage = find.byType(RecordView);

/// 「記録」で当てはまった件数（見出しの隣の数）。見出しが出ていなければnull。
int? foundCount(WidgetTester tester) {
  final head = find.byKey(const Key('search-count'));
  return head.evaluate().isEmpty ? null : tester.widget<HubSection>(head).count;
}

/// 「AIに聞いたこと」のうち、問いに[text]を含む行を押し、答えの中身を出す。
Future<void> openAsked(WidgetTester tester, String text) => tapShown(
  tester,
  find
      .byWidgetPredicate(
        (w) =>
            w is HubPick &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('record-ask-') &&
            w.label.contains(text),
      )
      .first,
);

/// 開いている記録の「ほか」を開く（もう開いていれば、そのまま）。
Future<void> openRecordMore(WidgetTester tester) async {
  if (find.byKey(const Key('record-more-choices')).evaluate().isEmpty) {
    await tapShown(tester, find.byKey(const Key('record-more')));
  }
}

/// 開いている記録の「ほか」の中の操作（鍵[key]）を押す。
Future<void> pressRecordMore(WidgetTester tester, String key) async {
  await openRecordMore(tester);
  await tapShown(tester, find.byKey(Key(key)));
}

/// 「記録」の一覧の1件（文に[text]を含む、先頭のもの）を押して、右の欄（狭い画面では下から出る面）に中身を出す。
/// [widen]なら、そこから1画面に広げる。
Future<void> openRecordRow(
  WidgetTester tester,
  String text, {
  bool widen = false,
}) async {
  final row = find.byWidgetPredicate(
    (w) => w is HubPick && w.label.contains(text),
  );
  await showInNext(tester, row);
  await tester.tap(row.first);
  await tester.pumpAndSettle();
  if (widen) await tapShown(tester, find.byKey(const Key('record-widen')));
}

/// まん中の一覧で、[target]が見えるところまで送る（一覧は、見える分だけを組み立てる）。
/// [up]なら、上へ戻る向きに送る。
Future<void> showInNext(
  WidgetTester tester,
  Finder target, {
  bool up = false,
}) async {
  final list = find
      .descendant(
        of: find.byType(HubView),
        matching: find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        ),
      )
      .first;
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, up ? -240 : 240, scrollable: list);
  }
  await tester.ensureVisible(target.first);
  await tester.pumpAndSettle();
}

/// 項目（[tag]は項目キーの頭）を押して、右の欄（狭い画面では下から出る面）に中身を出す。
/// 1行に並ぶ行でも、答えのボタンが付いた「まだ決めていないこと」の1件でもよい。
Future<void> openNextRow(WidgetTester tester, String tag) async {
  final row = Key('next-row-$tag'),
      entry = Key('confirm-entry-$tag'),
      line = find.byWidgetPredicate((w) => w.key == row || w.key == entry);
  // 右の欄に並ぶ行（やることの候補）は、ほかのものを出している間は見えない。その行を出しているなら、そのまま使う。
  if (line.evaluate().isEmpty) {
    final open = tester.state<HubViewState>(find.byType(HubView)).nextPicked;
    if (open != null && open.split(':').last.startsWith(tag)) return;
    final close = find.byKey(const Key('pane-close'));
    if (close.evaluate().isNotEmpty) await tapShown(tester, close);
  }
  await showInNext(tester, line);
  if (find.byKey(row).evaluate().isEmpty) return openEntry(tester, tag);
  await openRow(tester, find.byKey(row));
}

/// 項目[item]（置き場は[scope]）の中身を、ほかの画面のリンクから開いたときと同じ形で出す。
Future<void> openItemPane(
  WidgetTester tester,
  String scope,
  NowItemRef item,
) async {
  tester.state<HubViewState>(find.byType(HubView)).openItem(scope, item);
  await settleRows(tester);
}

/// 開いている項目の「これまでの動き」を開く。
Future<void> openHistory(WidgetTester tester) =>
    tapShown(tester, find.byKey(const Key('item-history')));

/// 開いている項目の「ほか」を開く（もう開いていれば、そのまま）。[tag]は項目キーの頭。
Future<void> openItemMore(WidgetTester tester, String tag) async {
  if (find.byKey(const Key('pane-more-choices')).evaluate().isNotEmpty) return;
  final own = find.byKey(Key('item-more-$tag'));
  await tapShown(
    tester,
    own.evaluate().isEmpty ? find.byKey(Key('unassigned-more-$tag')) : own,
  );
}

/// 行の文を押す（行の下に続く部品を押さないよう、1行目を押す）。
Future<void> openRow(WidgetTester tester, Finder row) async {
  await showInNext(tester, row);
  await tester.tapAt(tester.getTopLeft(row) + const Offset(80, 16));
  await tester.pumpAndSettle();
}

/// 「確認」の種類ごとの画面で、1件（[name]は項目キーの頭など）の文を押して、右の欄に中身を出す。
Future<void> openEntry(WidgetTester tester, String name) async {
  final text = find
      .descendant(
        of: find.byKey(Key('confirm-entry-$name')),
        matching: find.byType(HubTap),
      )
      .first;
  await showInNext(tester, text);
  await tester.tapAt(tester.getTopLeft(text) + const Offset(20, 10));
  await tester.pumpAndSettle();
}

/// プロジェクトの画面の「…」（このプロジェクトについて）を開く。右の欄に出したままなら、そのまま使う。
Future<void> openProjectMore(WidgetTester tester) async {
  if (find.byKey(const Key('project-terms')).evaluate().isNotEmpty) return;
  final more = find.byKey(const Key('project-more'));
  await showInNext(tester, more, up: true);
  await tester.tap(more);
  await tester.pumpAndSettle();
}

/// 「このプロジェクトについて」の1行（[key]）が押せるか。開いて確かめ、閉じる。
Future<bool> projectMenuEnabled(WidgetTester tester, String key) async {
  await openProjectMore(tester);
  final line = tester.widget<HubLine>(find.byKey(Key(key)));
  await tapShown(tester, find.byKey(const Key('pane-close')));
  return line.onPressed != null;
}

/// 「やることの候補」（AIが拾っただけの行）の全件を並べる。
Future<void> openCandidates(WidgetTester tester) async {
  final all = find.byKey(const Key('next-candidates-all')),
      entry = all.evaluate().isEmpty
          ? find.byKey(const Key('next-candidates'))
          : all;
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await settleRows(tester);
}

/// 「確認」に出ているカードの題。
String cardTitle(WidgetTester tester) =>
    tester.widget<PhraseText>(find.byKey(const Key('confirm-title'))).data!;

/// 「次の一手」の見出しの隣に出る件数（広い画面）。
String nextCount(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('next-count'))).data!;

/// 「確認」を開き、[kind]（「また読む日」など）のカードが出るまで「あとで」で送る。
Future<void> openCard(WidgetTester tester, String kind) async {
  await openPage(tester, 'review');
  await settleRows(tester);
  final seen = <String>[];
  for (var i = 0; i < 40; i++) {
    final now = find.byKey(const Key('confirm-kind'));
    if (now.evaluate().isEmpty) break;
    seen.add(tester.widget<Text>(now).data!);
    if (seen.last == kind) return;
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    await tapShown(tester, find.byKey(const Key('confirm-later')));
    await settleRows(tester);
  }
  fail('「$kind」のカードが見つかりません（出たもの: $seen）。');
}

/// 行の並びが変わった直後は、続けて押した1回が別の行に当たらないよう、丸などを受けない。その間を過ぎるまで待つ。
Future<void> settleRows(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(HubViewState.shiftHold);
}

/// 「候補の一覧」の、候補[id]の行の下に添えた短い語。
String candidateNote(WidgetTester tester, String id) =>
    tester.widget<HubRow>(find.byKey(Key('review-$id'))).note!;

/// 見出し[key]に添えた件数。
int? sectionCount(WidgetTester tester, String key) =>
    tester.widget<HubSection>(find.byKey(Key(key))).count;

/// 反映を待っている依頼の1行[key]の文。
String waitingText(WidgetTester tester, [String key = 'review-requested']) =>
    tester.widget<WaitingLine>(find.byKey(Key(key))).text;
