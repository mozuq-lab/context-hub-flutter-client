import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/look/pick.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';

/// 端末で動かす検査（`integration_test/`）の、画面の手順。
///
/// 端末が要る検査はふだん動かせず、画面を変えたときに手順だけが古くなる。同じ手順を、ふつうのテスト（`app_steps_test.dart`）
/// からも、Macと電話の画面で通す。端末で動かすときは、読み書きの相手だけが、OSの本物になる。

Finder _at(String key) => find.byKey(Key(key));

/// いまのVaultのファイル（道のりと中身）。
typedef VaultFiles = Future<Map<String, String>> Function();

/// 見本を読む。プロジェクトを開いて「AIに渡す文章」をコピーし、やることの行からもとのメモを開き、「記録」で語を探す。
Future<void> readSample(WidgetTester t, HubController c) async {
  await openPage(t, 'projects');
  await showInNext(t, _at('all-project-context-hub'));
  await tapShown(t, _at('all-project-context-hub'));
  await settleRows(t);
  expect(_at('project-title'), findsOneWidget);
  expect(find.text('現在地'), findsWidgets);
  await tapShown(t, _at('copy-context'));
  expect((await Clipboard.getData('text/plain'))?.text, contains('IN-'));

  // 行を押すと、右の欄（狭い画面では下から出る面）に中身が出る。そこから、もとのメモを1画面に開く。
  final item = c.repository!.projects['context-hub']!.nowItems.firstWhere(
    (i) => i.section == 'next',
  );
  await openNextRow(t, item.key.substring(0, 12));
  await tapShown(t, _at('source-record').first);
  expect(recordPage, findsOneWidget);
  await goBack(t);
  await t.pumpAndSettle();

  await openPage(t, 'recent');
  await t.enterText(_at('search-query'), '同期');
  await t.pumpAndSettle();
  expect(foundCount(t), greaterThan(0));
  await tapShown(t, find.byType(HubPick).first);
  expect(_at('record-body'), findsOneWidget);
  await tapShown(t, _at('pane-close'));
}

/// 「書く」でメモ[text]を保存する。保存できると面が閉じ、下の案内で知らせる。
Future<void> writeMemo(WidgetTester t, String text) async {
  await openWrite(t);
  await t.enterText(_at('memo-text'), text);
  await t.pump();
  await tapShown(t, _at('save-memo'));
  expect(_at('memo-text'), findsNothing);
  expect(find.textContaining('保存しました。'), findsOneWidget);
}

/// 下の案内の「取り消す」を押す。
Future<void> undoLast(WidgetTester t) async {
  await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
  await settleRows(t);
}

/// 「確認」で、方針の候補[item]を、もとのメモを確かめてから「すべてのメモ」の方針にする。1度目は、下の案内から取り消す。
/// 決めた依頼を返す。
Future<MarkdownDocument> adoptPolicy(
  WidgetTester t,
  ReviewCandidate item,
  VaultFiles files,
) async {
  final before = await files();
  await _openPolicies(t);
  // もとのメモは、「くわしく」の中から開ける。
  await showInNext(t, _at('policy-more-${item.id}'));
  await tapShown(t, _at('policy-more-${item.id}'));
  await _tapInDetail(t, _at('review-source'));
  expect(recordPage, findsOneWidget);
  await goBack(t);
  await t.pumpAndSettle();
  await goBack(t);
  await settleRows(t);

  await tapShown(t, _at('policy-tick-${item.id}'));
  await tapShown(t, _at('policy-place-${item.id}'));
  await t.tap(find.text('すべてのメモ').last);
  await t.pumpAndSettle();
  await tapShown(t, _at('policy-adopt'));
  await settleRows(t);
  expect(added(before, await files()), hasLength(1));
  await undoLast(t);
  // 取り消すと、依頼はなくなり、選んだものと使う場所は残る。
  expect(added(before, await files()), isEmpty);
  await tapShown(t, _at('policy-adopt'));
  await settleRows(t);
  final sent = added(before, await files()).single;
  expect(sent.key, startsWith('Input/REQ-'));
  return parseMarkdown(sent.value);
}

/// 「確認」の方針の候補[item]を、「くわしく」から、提案された使う場所のまま方針にする。[place]は、確かめに出る使う場所の名前。
Future<void> adoptInDetail(
  WidgetTester t,
  ReviewCandidate item, {
  required String place,
}) async {
  await _openPolicies(t);
  await showInNext(t, _at('policy-more-${item.id}'));
  await tapShown(t, _at('policy-more-${item.id}'));
  await _tapInDetail(t, _at('review-approve'));
  expect(find.textContaining(place), findsWidgets);
  await tapShown(t, _at('confirm-review'));
  await goBack(t);
  await settleRows(t);
}

/// いま有効な方針[item]の「使うのをやめる」を頼む。候補が残っていないときも開ける、「確認」のいちばん下の入口から進む。
Future<void> stopPolicy(WidgetTester t, ReviewCandidate item) async {
  await openPage(t, 'review');
  await showInNext(t, _at('confirm-history'));
  await tapShown(t, _at('confirm-history'));
  // 有効な方針のIDは、もとの候補のIDの頭だけが違う。
  final row = _at('policy-KNW-${item.id.substring(4)}');
  await showInNext(t, row);
  await tapShown(t, row);
  await _tapInDetail(t, _at('review-retire'));
  await tapShown(t, _at('confirm-review'));
  await goBack(t);
  await settleRows(t);
}

/// [before]の後に増えたファイル。
Iterable<MapEntry<String, String>> added(
  Map<String, String> before,
  Map<String, String> after,
) => after.entries.where((e) => !before.containsKey(e.key));

/// 候補や方針の中身の画面で、[target]が見えるところまで送って押す（画面は、見える分だけを組み立てる）。
Future<void> _tapInDetail(WidgetTester t, Finder target) async {
  if (target.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      target,
      240,
      scrollable: find
          .descendant(
            of: find.byType(ReviewDetail),
            matching: find.byType(Scrollable),
          )
          .first,
    );
  }
  await tapShown(t, target.first);
}

/// 「確認」の、方針の候補をまとめて決める画面を開く。
Future<void> _openPolicies(WidgetTester t) async {
  await openPage(t, 'review');
  await showInNext(t, _at('confirm-group-policy'));
  await tapShown(t, _at('confirm-group-policy'));
  await settleRows(t);
}
