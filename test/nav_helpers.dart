import 'package:context_hub_client/ui/hub/hub_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// いま開いている画面の題名（詳細を開いているときは、詳細の題名）。
/// 広い画面の「次の一手」は、上の帯を付けず、題名を自分の見出しに出す。
String topTitle(WidgetTester tester) {
  final bars = tester.widgetList<AppBar>(find.byType(AppBar));
  if (bars.isNotEmpty) return (bars.last.title as Text).data!;
  expect(find.byKey(const Key('next-section')), findsOneWidget);
  return '次の一手';
}

/// 「保存と反映」の画面を、左の並びの下にある反映の表示から開く。[menu]なら、先に「その他」のメニューを開く。
Future<void> openIntake(WidgetTester tester, {bool menu = false}) async {
  if (menu) {
    await tester.tap(find.byKey(const Key('nav-more')));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const Key('nav-sync')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const Key('sync-intake')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('sync-intake')));
  await tester.pumpAndSettle();
}

/// 「次の一手」のまん中の一覧で、[target]が見えるところまで送る（一覧は、見える分だけを組み立てる）。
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

/// 「次の一手」の行（[tag]は項目キーの頭）を押して、右の欄（狭い画面では下から出る面）に中身を出す。
Future<void> openNextRow(WidgetTester tester, String tag) =>
    openRow(tester, find.byKey(Key('next-row-$tag')));

/// 行の文を押す（行の下に続く部品を押さないよう、1行目を押す）。
Future<void> openRow(WidgetTester tester, Finder row) async {
  await showInNext(tester, row);
  await tester.tapAt(tester.getTopLeft(row) + const Offset(80, 16));
  await tester.pumpAndSettle();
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

/// 行の並びが変わった直後は、続けて押した1回が別の行に当たらないよう、丸などを受けない。その間を過ぎるまで待つ。
Future<void> settleRows(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.pump(HubViewState.shiftHold);
}
