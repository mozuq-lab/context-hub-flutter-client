import 'dart:io';

import 'package:context_hub_client/core/guide.dart';
import 'package:context_hub_client/core/intake_features.dart';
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

void main() {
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
    for (final page in guidePages.keys) {
      expect(guideFor(scenes, page), isNotEmpty, reason: page);
    }
    expect({for (final e in all) ?e.needs}, guideNeeds.keys.toSet());
    expect(guidePageOf('project:storage'), 'project');
    expect(guidePageOf('person:PRS-1'), 'people');
    // その画面が主な行き先の説明を先に並べる。
    final next = guideFor(scenes, 'next').map((e) => e.pages.first == 'next');
    expect(next.toList(), [...next]..sort((a, b) => a == b ? 0 : (a ? -1 : 1)));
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
    await tester.tap(find.text('大きな次の一手を手順に分ける'));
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
    expect(find.text(here), findsOneWidget);
    expect(find.text(other), findsNothing);
    expect(find.byKey(const Key('guide-query')), findsNothing);
    // 開いている画面へ移るボタンは出さない。
    await tester.tap(find.text(here));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-open-$here')), findsNothing);
    await tester.tap(find.byKey(const Key('guide-all')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('guide-query')), other);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, other));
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

  testWidgets('キーからも引ける', (tester) async {
    await openSample(tester, const Size(1200, 800));
    await press(tester, LogicalKeyboardKey.keyF, shift: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('guide-dialog')), findsOneWidget);
  });
}
