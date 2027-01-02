import 'dart:io';

import 'package:context_hub_client/core/guide.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/ui/dialogs/guide_dialog.dart' show loadGuide;
import 'package:context_hub_client/ui/hub/session.dart' show hubPlaceOf;
import 'package:context_hub_client/ui/look/buttons.dart' show HubFold;
import 'package:context_hub_client/ui/markdown_view.dart' show SafeMarkdown;
import 'package:context_hub_client/ui/page_titles.dart';
import 'package:context_hub_client/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'nav_helpers.dart';
import 'shell_navigation_test.dart' show openSample;
import 'shortcuts_test.dart' show press;

/// 「使い方を探す」（同梱した`docs/guide/`）の読み取り・絞り込みと、画面からの開き方。
List<GuideScene> readScenes() => [
  for (final id in guideScenes)
    parseGuideScene(id, File(guideAsset(id)).readAsStringSync()),
];

/// [title]の説明の行。
Finder entryRow(String title) => find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith('guide-') &&
      (w.key! as ValueKey<String>).value.endsWith('-$title') &&
      w.key != Key('guide-open-$title'),
);

void main() {
  // 大きな文書は別のisolateで読み込むため、仮想時間の中に入る前に同梱の説明を読み終えておく。
  setUpAll(() => loadGuide(rootBundle));

  test('どの説明も決まった形で、どれかの場面に入り、使う画面と本体の対応の名前が実在する', () {
    // 形・画面・対応の名前が違えば、読み取りが例外になる。
    final scenes = readScenes();
    // 場面の文書をフォルダーに足したら、アプリにも並ぶ（README のリンクも同じ数）。
    final files = [
      for (final f in Directory('docs/guide').listSync())
        f.uri.pathSegments.last.replaceFirst('.md', ''),
    ]..sort();
    expect(files, [...guideScenes]..sort());
    final readme = File('README.md').readAsStringSync();
    for (final s in scenes) {
      expect(s.lead, isNotEmpty, reason: s.id);
      expect(s.entries, isNotEmpty, reason: s.id);
      expect(readme, contains('### [${s.title}](docs/guide/${s.id}.md)'));
    }
    final titles = [
      for (final s in scenes)
        for (final e in s.entries) e.title,
    ];
    expect(titles.toSet().length, titles.length, reason: '同じ見出しが2つある');
    expect(titles.length, greaterThanOrEqualTo(102));
  });

  test('「?」のある画面には説明があり、対応の一覧に使われない名前がない', () {
    final scenes = readScenes(), all = searchGuide(scenes, '');
    for (final page in [
      ...guidePages.keys,
      // 見出しに「?」を出す画面。
      ...hubPageTitles.keys,
      for (final head in hubDetailPageTitles.keys) '${head}x',
    ]) {
      expect(guideFor(scenes, page), isNotEmpty, reason: page);
    }
    expect({for (final e in all) ?e.needs}, guideNeeds.keys.toSet());
    expect(guidePageOf('project:storage'), 'project');
    expect(guidePageOf('person:PRS-1'), 'people');
    // その画面が主な行き先の説明を先に並べる。
    final next = guideFor(scenes, 'next').map((e) => e.pages.first == 'next');
    expect(next.toList(), [...next]..sort((a, b) => a == b ? 0 : (a ? -1 : 1)));
  });

  test('主な画面の「?」には、その中にあるところの説明も並べる', () {
    final scenes = readScenes();
    for (final MapEntry(key: inside, value: page) in guideInside.entries) {
      // アプリが、その名前でどの画面を開くかと合わせる。
      expect(hubPlaceOf(inside).$1, page, reason: inside);
      final all = guideFor(scenes, page).toSet();
      expect(all, containsAll(guideFor(scenes, inside)), reason: inside);
    }
    // 「人」は、人の画面が別にある。「記録」には、登録と見返し方だけを出す。
    final record = guideFor(scenes, 'recent').map((e) => e.title);
    expect(record, contains('人ごとに見返す'));
    expect(record, isNot(contains('人に頼んだことを「返事待ち」にする')));
  });

  test('言葉で絞り込む。表記をそろえ、空白で区切った語をすべて含むものを、題に語があるものから並べる', () {
    final scenes = readScenes();
    final hits = searchGuide(scenes, '期日　通知');
    expect(hits.map((e) => e.title), contains('期日が来たら通知する（Android・任意）'));
    expect(
      hits.every((e) => e.title.contains('期日') || e.body.contains('期日')),
      isTrue,
    );
    expect(searchGuide(scenes, 'ＡＩ').length, searchGuide(scenes, 'ai').length);
    expect(searchGuide(scenes, 'ピン留め').first.title, contains('ピン留め'));
    expect(searchGuide(scenes, 'どこにもない言葉xyz'), isEmpty);
  });

  test('形の違う文書は読まず、相対リンクは公開している文書へ向ける', () {
    String doc(String meta, [String body = '本文']) =>
        '# 題\n\n説明\n\n## 項目\n\n$meta\n\n$body\n';
    final ok = parseGuideScene(
      'x',
      doc(
        '<!-- open: next, project; needs: effort -->',
        '[安全](../../SECURITY.md)と[候補](../candidate-review.md#使い方)、[外](https://example.com/a)',
      ),
    );
    final entry = ok.entries.single;
    expect((ok.title, ok.lead, entry.title), ('題', '説明', '項目'));
    expect(entry.pages, ['next', 'project']);
    expect(entry.needs, 'effort');
    const base =
        'https://github.com/mozuq-lab/context-hub-flutter-client/blob/main';
    expect(entry.body, contains('[安全]($base/SECURITY.md)'));
    expect(entry.body, contains('[候補]($base/docs/candidate-review.md#'));
    expect(entry.body, contains('[外](https://example.com/a)'));
    expect(entry.available(IntakeFeatures.none), isFalse);
    for (final bad in [
      doc('本文だけ'),
      doc('<!-- open: nowhere -->'),
      doc('<!-- open: next; needs: nothing -->'),
      doc('<!-- open: next -->', ''),
      '## 題のない文書\n',
    ]) {
      expect(() => parseGuideScene('x', bad), throwsFormatException);
    }
  });

  testWidgets('設定の「使い方を探す」で絞り込み、説明から画面を開く', (tester) async {
    final c = await openSample(tester, const Size(1200, 800));
    await openPage(tester, 'settings');
    await tester.scrollUntilVisible(
      find.byKey(const Key('guide')),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('settings')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.byKey(const Key('guide')));
    await tester.pumpAndSettle();
    // 場面ごとの見出しが並ぶ。
    expect(
      find.descendant(
        of: find.byKey(const Key('guide-dialog')),
        matching: find.text('書く'),
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const Key('guide-query')), '手順に分ける');
    await tester.pumpAndSettle();
    await tester.tap(entryRow('大きな次の一手を手順に分ける'));
    await tester.pumpAndSettle();
    // 必要な本体の対応と、今の本体で使えるかを添える。
    expect(
      find.text(
        c.repository!.intakeFeatures.steps
            ? '必要な本体の対応: 今の本体で使えます'
            : '必要な本体の対応: 今の本体にはありません（本体の更新か、本体の設定が必要です）',
      ),
      findsOneWidget,
    );
    final open = find.byKey(const Key('guide-open-大きな次の一手を手順に分ける'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-dialog')), findsNothing);
    expect(topTitle(tester), '次の一手');
  });

  testWidgets('画面の「?」はその画面の説明だけを出し、そこから全体を探せる', (tester) async {
    await openSample(tester, const Size(390, 800));
    await openPage(tester, 'review');
    await tester.tap(find.byKey(const Key('page-guide')));
    await tester.pumpAndSettle();
    const here = '「確認」で、1件ずつ答える', other = 'メモを書く';
    expect(entryRow(here), findsOneWidget);
    expect(entryRow(other), findsNothing);
    expect(find.byKey(const Key('guide-query')), findsNothing);
    // 開いている画面へ移るボタンは出さない。
    await tester.tap(entryRow(here));
    await tester.pumpAndSettle();
    expect(find.byType(SafeMarkdown), findsOneWidget);
    expect(find.byKey(const Key('guide-open-$here')), findsNothing);
    await tester.tap(find.byKey(const Key('guide-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('guide-query')), other);
    await tester.pumpAndSettle();
    await tester.tap(entryRow(other));
    await tester.pumpAndSettle();
    final open = find.byKey(const Key('guide-open-$other'));
    await tester.ensureVisible(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-text')), findsOneWidget);
  });

  testWidgets('その画面の説明を下まで読んでから全体を探しても、一覧の先頭から見せる', (tester) async {
    await openSample(tester, const Size(390, 640));
    await openPage(tester, 'review');
    await tester.tap(find.byKey(const Key('page-guide')));
    await tester.pumpAndSettle();
    await tester.drag(
      find.descendant(
        of: find.byKey(const Key('guide-dialog')),
        matching: find.byType(DialogScroll),
      ),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guide-all')));
    await tester.pumpAndSettle();
    expect(find.text(readScenes().first.title).hitTestable(), findsOneWidget);
  });

  testWidgets('その画面の説明が1つだけなら、開いて見せる', (tester) async {
    await openSample(tester, const Size(390, 844));
    await openDirect(tester, 'basket');
    await tester.tap(find.byKey(const Key('page-guide')));
    await tester.pumpAndSettle();
    expect(tester.widget<HubFold>(find.byType(HubFold)).open, isTrue);
    expect(find.byType(SafeMarkdown).hitTestable(), findsOneWidget);
    // 全体を探すときは、どれも閉じたところから始める。
    await tester.tap(find.byKey(const Key('guide-all')));
    await tester.pumpAndSettle();
    expect(find.byType(SafeMarkdown), findsNothing);
  });

  testWidgets('絞り込んでも説明を開いても、欄の場所は変わらない。言葉を替えたら、先頭から見せる', (tester) async {
    await openSample(tester, const Size(1200, 800));
    await press(tester, LogicalKeyboardKey.keyF, shift: true);
    await tester.pumpAndSettle();
    final query = find.byKey(const Key('guide-query')),
        at = tester.getRect(query);
    await tester.enterText(query, '確認');
    await tester.pumpAndSettle();
    expect(tester.getRect(query), at);
    Finder first(String words) =>
        entryRow(searchGuide(readScenes(), words).first.title).hitTestable();
    expect(first('確認'), findsOneWidget);
    await tester.drag(find.byType(DialogScroll), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(first('確認'), findsNothing);
    await tester.enterText(query, 'メモ');
    await tester.pumpAndSettle();
    expect(first('メモ'), findsOneWidget);
    await tester.enterText(query, 'どこにもない言葉xyz');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-empty')), findsOneWidget);
    expect(tester.getRect(query), at);
    // 書いたのは探す言葉だけなので、聞かずに閉じる。
    await tester.tap(find.byKey(const Key('dialog-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-dialog')), findsNothing);
  });

  testWidgets('Tabでは場面ごとに1回止まり、矢印で説明を選んで開く', (tester) async {
    await openSample(tester, const Size(1200, 800));
    await press(tester, LogicalKeyboardKey.keyF, shift: true);
    await tester.pumpAndSettle();
    final scenes = readScenes();
    // いま止まっている説明の題。
    String? stop() => FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<HubFold>()
        ?.title;
    Future<void> key(LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    await key(LogicalKeyboardKey.tab);
    expect(stop(), scenes[0].entries[0].title);
    await key(LogicalKeyboardKey.arrowDown);
    expect(stop(), scenes[0].entries[1].title);
    await key(LogicalKeyboardKey.enter);
    expect(find.byType(SafeMarkdown), findsOneWidget);
    // 下に隠れている場面も、見えるところまで送りながら順に回り、終わってから下のボタンへ移る。
    for (final scene in scenes.skip(1)) {
      await key(LogicalKeyboardKey.tab);
      expect(stop(), scene.entries.first.title);
      expect(entryRow(stop()!).hitTestable(), findsOneWidget);
    }
    await key(LogicalKeyboardKey.tab);
    expect(stop(), isNull);
    await key(LogicalKeyboardKey.enter);
    expect(find.byKey(const Key('guide-dialog')), findsNothing);
  });

  testWidgets('キーからも引ける', (tester) async {
    await openSample(tester, const Size(1200, 800));
    await press(tester, LogicalKeyboardKey.keyF, shift: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-dialog')), findsOneWidget);
  });
}
