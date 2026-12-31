import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/tags.dart';
import 'package:context_hub_client/ui/app.dart';

import 'fixtures.dart';
import 'nav_helpers.dart';

import 'package:context_hub_client/ui/look/pick.dart';

import 'widget_test.dart' show MemoryUIAccess;

const tagsPath = '90_system/tags.json';
const taggedId = 'IN-01M2DSFVZZZZZZZZZZZZZZZZZA';
const otherId = 'IN-01M2DSFVZZZZZZZZZZZZZZZZZB';
const fixId = 'IN-01M2DSFVZZZZZZZZZZZZZZZZZC';

String memo(String id, String day, String text) =>
    '''---
schema_version: 1
id: $id
kind: memo
source: cli
source_event_id: tag-$id
occurred_at: ${day}T09:00:00+09:00
received_at: ${day}T00:00:00.000Z
origin: user-note
---
$text
''';

/// タグを書いたメモ2件と、本体が書く形のタグの一覧を足す。
Map<String, String> withTags(Map<String, String> files, {bool index = true}) =>
    {
      ...files,
      '00_inbox/2026-10-01_$taggedId.md': memo(
        taggedId,
        '2026-10-01',
        '週次の打ち合わせ #仕事/会議 と #読書',
      ),
      '00_inbox/2026-10-02_$otherId.md': memo(
        otherId,
        '2026-10-02',
        '机を片付けた #仕事 `#コード` https://example.com/#x',
      ),
      if (index)
        tagsPath: jsonEncode({
          'schema_version': 1,
          'generated_at': '2026-10-03T00:00:00.000Z',
          'records': 12,
          'omitted': 0,
          'tags': [
            {
              'tag': '仕事',
              'key': '仕事',
              'count': 9,
              'last_at': '2026-10-02T00:00:00.000Z',
            },
            {
              'tag': '旅行',
              'key': '旅行',
              'count': 3,
              'last_at': '2026-09-01T00:00:00.000Z',
            },
          ],
        }),
    };

void main() {
  test('本体の試験データと同じようにタグを拾う', () {
    final fixture = jsonDecode(
      File('vendor/context-hub/packages/core/test/fixtures/tag-cases.json')
          .readAsStringSync(),
    ) as Map<String, dynamic>;
    final cases = (fixture['cases'] as List).cast<Map<String, dynamic>>();
    expect(cases.length, greaterThan(10));
    for (final c in cases) {
      final tags = extractTags(c['text'] as String);
      expect(
        tags,
        List<String>.from(c['tags'] as List),
        reason: c['name'] as String,
      );
      expect(
        tags.map(tagKey).toList(),
        List<String>.from(c['keys'] as List),
        reason: c['name'] as String,
      );
    }
  });

  test('引くタグと書きかけのタグを本体と同じ形にそろえる', () {
    expect(parseTagQuery('#仕事'), '仕事');
    expect(parseTagQuery(' ＃ＡＩ '), 'ai');
    expect(parseTagQuery('仕事 会議'), isNull);
    expect(parseTagQuery('#2026'), isNull);
    expect(tagMatches('仕事/会議', '仕事'), isTrue);
    expect(tagMatches('仕事場', '仕事'), isFalse);
    expect(partialTagAt('メモ #読', 5), (start: 3, prefix: '読'));
    expect(partialTagAt('#', 1), (start: 0, prefix: ''));
    expect(partialTagAt('見出し#読', 5), isNull);
    expect(partialTagAt('メモ 読', 4), isNull);
    // 拡張平面の文字（サロゲートペア）も書きかけのタグにする。
    expect(partialTagAt('#a𠮷b', 5), (start: 0, prefix: 'a𠮷b'));
    expect(partialTagAt('x #𠮷', 5), (start: 2, prefix: '𠮷'));
    // 本体（JavaScript）と同じ形で比べる。
    expect(tagKey('ΟΔΟΣ'), tagKey('οδος'));
    expect(tagKey('İstanbul'), 'istanbul');
  });

  test('訂正があれば最新の訂正の本文でタグを拾い、元のメモ1件として引く', () {
    final files = withTags(fixtureFiles());
    files['00_inbox/2026-10-03_$fixId.md'] =
        memo(fixId, '2026-10-03', '#仕事/会議 だけ残した').replaceFirst(
          'kind: memo',
          'kind: correction\ncorrects_input_id: $taggedId',
        );
    final repo = HubRepository(fixture(files));
    final root = repo.records.values.firstWhere((r) => r.sourceId == taggedId),
        fix = repo.records.values.firstWhere((r) => r.sourceId == fixId);
    expect(repo.tagsOf(root), ['仕事/会議']);
    expect(repo.tagsOf(fix), ['仕事/会議']);
    List<String> ids(String tag) => [
      for (final r in repo.search('', SearchFilter(tag: tag))) r.sourceId,
    ];
    expect(ids('読書'), isEmpty);
    expect(ids('仕事/会議'), [taggedId]);
    expect([for (final t in repo.tagChoices) t.tag], isNot(contains('読書')));
  });

  test('タグの一覧を読み、本体の一覧にないタグは読み込んだ記録から足す', () {
    final repo = HubRepository(fixture(withTags(fixtureFiles())));
    expect(repo.warnings, isEmpty);
    expect(repo.tagIndex!.records, 12);
    expect(
      [for (final t in repo.tagChoices) '${t.tag}:${t.count}'],
      ['仕事:9', '旅行:3', '仕事/会議:1', '読書:1'],
    );
    expect(
      repo.tagsOf(
        repo.records.values.firstWhere((r) => r.sourceId == taggedId),
      ),
      ['仕事/会議', '読書'],
    );

    // 検索のタグの絞り込みは入れ子を含み、コードとURLの中は拾わない（本体の --tag と同じ）。
    List<String> ids(String query, String tag) => [
      for (final r in repo.search(query, SearchFilter(tag: tag))) r.sourceId,
    ];
    expect(ids('', '仕事'), [otherId, taggedId]);
    expect(ids('', '仕事/会議'), [taggedId]);
    expect(ids('机', '仕事'), [otherId]);
    expect(ids('', 'コード'), isEmpty);
    expect(ids('', 'x'), isEmpty);

    // 比べる形は端末で作り直す（本体のkeyと違っても、本文から拾ったタグと同じ形で比べる）。
    final odd =
        jsonDecode(withTags(fixtureFiles())[tagsPath]!) as Map<String, dynamic>;
    ((odd['tags'] as List).first as Map)['key'] = '別';
    final relaxed = HubRepository(
      fixture({...withTags(fixtureFiles()), tagsPath: jsonEncode(odd)}),
    );
    expect(relaxed.warnings, isEmpty);
    expect(relaxed.tagIndex!.tags.first.key, '仕事');

    // 形の合わない一覧は使わずに注意を出し、端末で拾ったタグだけを使う。
    final broken =
        jsonDecode(withTags(fixtureFiles())[tagsPath]!) as Map<String, dynamic>;
    ((broken['tags'] as List).first as Map)['count'] = 0;
    final bad = HubRepository(
      fixture({...withTags(fixtureFiles()), tagsPath: jsonEncode(broken)}),
    );
    expect(bad.tagIndex, isNull);
    expect(bad.warnings.join(), contains(tagsPath));
    expect([for (final t in bad.tagChoices) t.tag], ['仕事', '仕事/会議', '読書']);
    final newer = HubRepository(
      fixture({
        ...withTags(fixtureFiles()),
        tagsPath: jsonEncode({...broken, 'schema_version': 2}),
      }),
    );
    expect(newer.tagIndex, isNull);
    // 一覧のない古い本体でも、ほかは読める。
    final old = HubRepository(fixture(withTags(fixtureFiles(), index: false)));
    expect(old.tagIndex, isNull);
    expect(old.warnings, isEmpty);
  });

  Future<HubController> openSample(
    WidgetTester tester, {
    Map<String, String> more = const {},
  }) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final access = MemoryUIAccess()
      ..current = fixture({...withTags(fixtureFiles()), ...more});
    final c = HubController(
      access,
      sampleLoader: () async => access.current.files,
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    return c;
  }

  /// 「記録」で絞っているタグの札。
  final chosen = find.byKey(const Key('search-tag'));
  Finder chip(String tag) =>
      find.descendant(of: chosen, matching: find.text('#$tag'));

  testWidgets('検索欄のタグと記録のタグから、タグで「記録」を絞り込む', (tester) async {
    await openSample(tester);
    await openPage(tester, 'search');
    expect(find.byKey(const Key('search-tags')), findsOneWidget);
    await tester.tap(find.byKey(const Key('search-tag-仕事/会議')));
    await tester.pumpAndSettle();
    expect(chip('仕事/会議'), findsOneWidget);
    expect(foundCount(tester), 1);
    for (final widen in [false, true]) {
      await tapShown(tester, find.byType(HubPick).first);
      if (widen) await tapShown(tester, find.byKey(const Key('record-widen')));
      expect(find.byKey(const Key('record-tags')), findsOneWidget);
      expect(recordPage, widen ? findsOneWidget : findsNothing);

      // 記録の「#読書」を押すと、中身を閉じ、ほかの条件を外して読書で絞り込む。
      await tester.tap(find.byKey(const Key('record-tag-読書')));
      await tester.pumpAndSettle();
      expect(recordPage, findsNothing);
      expect(find.byKey(const Key('record-tags')), findsNothing);
      expect(chip('読書'), findsOneWidget);
      expect(foundCount(tester), 1);
    }

    // 札を押すと、絞り込みを外す。「絞り込み」からも、タグを選べる。
    await tester.tap(chosen);
    await tester.pumpAndSettle();
    expect(chosen, findsNothing);
    await tapShown(tester, find.byKey(const Key('search-more')));
    await tester.tap(find.byKey(const Key('search-tag-choose')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('tag-chooser-filter')), '#旅');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tag-choice-仕事')), findsNothing);
    await tester.tap(find.byKey(const Key('tag-choice-旅行')));
    await tester.pumpAndSettle();
    expect(chip('旅行'), findsOneWidget);
    expect(find.byKey(const Key('search-none')), findsOneWidget);
  });

  testWidgets('検索欄で「#」を書くと、当てはまるタグを出し、選ぶと、残りの語とタグで絞り込む', (tester) async {
    await openSample(tester);
    await openPage(tester, 'search');
    final field = find.byKey(const Key('search-query')),
        hints = find.byKey(const Key('search-tag-hints'));
    await tester.enterText(field, '机 #仕');
    await tester.pumpAndSettle();
    expect(hints, findsOneWidget);
    Finder hint(String tag) => find.descendant(
      of: hints,
      matching: find.byKey(Key('search-tag-$tag')),
    );
    expect(hint('仕事'), findsOneWidget);
    expect(hint('仕事/会議'), findsOneWidget);
    expect(hint('読書'), findsNothing);
    await tester.tap(hint('仕事'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, '机');
    expect(chip('仕事'), findsOneWidget);
    expect(foundCount(tester), 1);
    expect(hints, findsNothing);
    // 語の途中の「#」では出さない。
    await tester.enterText(field, 'C#');
    await tester.pumpAndSettle();
    expect(hints, findsNothing);
  });

  testWidgets('低い画面でキーボードを出していても、タグを探せて、終わりまで見られる', (tester) async {
    await openSample(
      tester,
      more: {
        tagsPath: jsonEncode({
          'schema_version': 1,
          'generated_at': '2026-10-03T00:00:00.000Z',
          'records': 40,
          'omitted': 0,
          'tags': [
            for (var i = 10; i < 40; i++)
              {
                'tag': '札$i',
                'key': '札$i',
                'count': 50 - i,
                'last_at': '2026-10-02T00:00:00.000Z',
              },
          ],
        }),
      },
    );
    await openPage(tester, 'search');
    await tapShown(tester, find.byKey(const Key('search-more')));
    // 高い画面で開いてから、[size]の画面にして、キーボードを出す（低い画面では、開くボタンが下にあって、まだ描かれない）。
    Future<void> open(Size size, double keyboard) async {
      tester.view.viewInsets = FakeViewPadding.zero;
      tester.view.physicalSize = Size(size.width, 1200);
      await tester.pumpAndSettle();
      await tapShown(tester, find.byKey(const Key('search-tag-choose')));
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
    }

    // 縦の電話。書いたすぐ下に、当てはまるタグが出る。
    await open(const Size(360, 640), 270);
    await tester.enterText(find.byKey(const Key('tag-chooser-filter')), '札37');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('tag-choice-札37')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('dialog-close')));
    await tester.pumpAndSettle();

    // 横向きの電話。面のまん中を何度も上へ送ると、最後のタグまで届く。
    await open(const Size(844, 390), 200);
    final last = find.byKey(const Key('tag-choice-札39'));
    for (var i = 0; i < 40 && last.hitTestable().evaluate().isEmpty; i++) {
      await tester.dragFrom(const Offset(422, 70), const Offset(0, -60));
      await tester.pumpAndSettle();
    }
    expect(last.hitTestable(), findsOneWidget);
  });

  testWidgets('メモの入力で # を書くと、使ったタグを候補に出して置き換える', (tester) async {
    await openSample(tester);
    await tester.tap(find.byKey(const Key('new-memo')).first);
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('memo-text'));
    await tester.enterText(field, '本を買う #仕');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-tag-suggestions')), findsOneWidget);
    // 書きかけと同じタグは候補にしない。入れ子のタグは候補に出す。
    expect(find.byKey(const Key('memo-tag-仕事')), findsOneWidget);
    expect(find.byKey(const Key('memo-tag-仕事/会議')), findsOneWidget);
    expect(find.byKey(const Key('memo-tag-読書')), findsNothing);
    await tester.tap(find.byKey(const Key('memo-tag-仕事/会議')));
    await tester.pumpAndSettle();
    final text = tester.widget<TextField>(field).controller!;
    expect(text.text, '本を買う #仕事/会議 ');
    expect(text.selection.baseOffset, text.text.length);
    expect(find.byKey(const Key('memo-tag-suggestions')), findsNothing);
    // 見出しのように前に空白がない # では出さない。
    await tester.enterText(field, '見出し#読');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-tag-suggestions')), findsNothing);
    // 変換中でも、未確定の部分が書きかけのタグの中だけなら出し、選ぶと未確定の範囲を外す。
    final ctl = tester.widget<TextField>(field).controller!;
    ctl.value = const TextEditingValue(
      text: 'メモ #読',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 4, end: 5),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-tag-読書')), findsOneWidget);
    await tester.tap(find.byKey(const Key('memo-tag-読書')));
    await tester.pumpAndSettle();
    expect(ctl.text, 'メモ #読書 ');
    expect(ctl.value.composing, TextRange.empty);
    // 未確定の範囲が # まで及ぶときは出さない。
    ctl.value = const TextEditingValue(
      text: 'メモ #読',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 3, end: 5),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-tag-suggestions')), findsNothing);
  });

  testWidgets('保存の途中で記録のタグを押しても、タグを残さない', (tester) async {
    final c = await openSample(tester);
    await openPage(tester, 'search');
    await tester.tap(find.byKey(const Key('search-tag-仕事/会議')));
    await tester.pumpAndSettle();
    await tapShown(tester, find.byType(HubPick).first);
    await tapShown(tester, find.byKey(const Key('record-widen')));
    // 1画面に広げたまま保存の途中なら、画面は移らず（案内を出す）、押したタグは捨てる。
    c.saving = true;
    await tester.tap(find.byKey(const Key('record-tag-読書')));
    await tester.pump();
    await tester.pump();
    expect(c.tagSearch, isNull);
    expect(find.byKey(const Key('record-tags')), findsOneWidget);
    c.saving = false;
    await tester.pumpAndSettle();
  });
}
