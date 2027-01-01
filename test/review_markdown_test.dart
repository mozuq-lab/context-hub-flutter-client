import 'dart:convert';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/look/facts.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/markdown_view.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'package:context_hub_client/ui/theme.dart';
import 'package:context_hub_client/ui/views.dart';

import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'review_test.dart' show reviewFiles;
import 'policy_test.dart' show scopedFiles;

// 見本のVault（fixture）は本体で作り直すたびにIDが変わるので、IDは決め打ちにせず見本から求める。

/// 確認待ちの判断候補の、元のメモの入力ID。
String memoId(Map<String, String> files) =>
    (row(
              files,
              (i) => i['kind'] == 'decision' && i['status'] == 'pending',
            )['inputIds']
            as List)
        .single
        as String;

/// 確認待ちの判断候補の、元のメモ。
String memoPath(Map<String, String> files) => files.keys.firstWhere(
  (k) => k.startsWith('00_inbox/') && k.endsWith('_${memoId(files)}.md'),
);

/// 元のメモと同じフォルダーにある、別の取得済みのメモ（リンクの宛先に使う）。
String otherPath(Map<String, String> files) => (files.keys.toList()..sort())
    .firstWhere(
      (k) =>
          k.startsWith('00_inbox/') &&
          k != memoPath(files) &&
          files.containsKey(
            '90_system/receipts/${k.split('_').last.replaceAll('.md', '')}.json',
          ),
    );

/// [otherPath]への、元のメモからの相対リンク。
String otherLink(Map<String, String> files) => otherPath(files).split('/').last;

/// 見本にない入力と知識のID。
const missingInput = 'IN-01M00000000000000000000000';
const missingKnowledge = 'KNW-01M00000000000000000000000';

/// 外部のリンクを開いた記録を残す。
class LinkAccess extends MemoryUIAccess {
  final external = <String>[];
  @override
  Future<void> openExternal(String url) async => external.add(url);
}

/// 元のメモの本文の後ろに足す、書式のある続き。
String markdownTail(Map<String, String> files) =>
    '''


## 背景

- **正本**はMarkdown
- [古い方針のメモ](${otherLink(files)})

1行目
2行目
''';

/// 元のメモの後ろに、書式のある続き（と[extra]）を足す。
void appendMarkdown(Map<String, String> files, [String extra = '']) {
  final path = memoPath(files);
  files[path] = '${files[path]!.trimRight()}${markdownTail(files)}$extra';
}

/// マークダウンの中のリンクの文字。見つからなければnull。
TextSpan? linkSpan(WidgetTester t, String label) {
  TextSpan? found;
  for (final w in t.widgetList<SelectableText>(find.byType(SelectableText))) {
    w.textSpan?.visitChildren((span) {
      if (span is TextSpan &&
          span.text == label &&
          span.recognizer is TapGestureRecognizer) {
        found = span;
        return false;
      }
      return true;
    });
    if (found != null) break;
  }
  return found;
}

/// マークダウンの中のリンクを押す。見つからなければfalse。
bool tapLink(WidgetTester t, String label) {
  final span = linkSpan(t, label);
  if (span == null) return false;
  (span.recognizer! as TapGestureRecognizer).onTap!();
  return true;
}

Map<String, dynamic> row(
  Map<String, String> files,
  bool Function(Map<String, dynamic>) test,
) => [
  for (final i
      in (jsonDecode(files['90_system/review/index.json']!) as Map)['items']
          as List)
    Map<String, dynamic>.from(i as Map),
].firstWhere(test);

void main() {
  Future<HubController> load(WidgetTester t, Map<String, String> files) async {
    t.view.physicalSize = const Size(1280, 1000);
    t.view.devicePixelRatio = 1;
    final a = LinkAccess();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await c.useSample();
    return c;
  }

  Future<void> show(WidgetTester t, Widget child) => t.pumpWidget(
    MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );

  group('候補の詳細のマークダウン表示', () {
    testWidgets('元のメモは書式を付けて表示し、改行はそのまま改行にする', (t) async {
      final files = reviewFiles();
      appendMarkdown(files);
      final c = await load(t, files);
      final item = ReviewCandidate(
        row(files, (i) => i['kind'] == 'decision' && i['status'] == 'pending'),
      );
      await show(t, ReviewContent(controller: c, item: item));
      expect(
        find.byKey(Key('review-source-body-${memoId(files)}')),
        findsOneWidget,
      );
      // 見出し・箇条書き・強調・リンクの記号は出さない。
      expect(find.text('背景'), findsOneWidget);
      expect(find.textContaining('## 背景'), findsNothing);
      expect(find.textContaining('**正本**'), findsNothing);
      expect(find.textContaining('正本はMarkdown'), findsWidgets);
      expect(find.textContaining(']('), findsNothing);
      // メモの中の改行は、つなげずに改行のまま出す。
      expect(find.text('1行目\n2行目'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('元のメモの中のリンクから、取得済みの記録を開ける', (t) async {
      final files = reviewFiles();
      appendMarkdown(files);
      final c = await load(t, files);
      final item = ReviewCandidate(
        row(files, (i) => i['kind'] == 'decision' && i['status'] == 'pending'),
      );
      await show(t, ReviewContent(controller: c, item: item));
      expect(tapLink(t, '古い方針のメモ'), isTrue);
      await t.pumpAndSettle();
      expect(find.text('記録の詳細'), findsOneWidget);
      expect(
        t.widget<RecordView>(find.byType(RecordView)).record.path,
        otherPath(files),
      );
    });

    testWidgets('「原文のまま見る」で、書式にすると見えなくなる行も文字のまま確かめられる', (t) async {
      final files = reviewFiles();
      const hidden = '<details>\n隠れる行\n</details>';
      final path = memoPath(files);
      final body = '${parseMarkdown(files[path]!).body.trimRight()}\n\n$hidden\n';
      files[path] = '${files[path]!.trimRight()}\n\n$hidden\n';
      final c = await load(t, files);
      final item = ReviewCandidate(
        row(files, (i) => i['kind'] == 'decision' && i['status'] == 'pending'),
      );
      await show(t, ReviewContent(controller: c, item: item));
      final source = find.byKey(Key('review-source-body-${memoId(files)}'));
      Finder inSource(Finder f) => find.descendant(of: source, matching: f);
      // 書式を付けた表示では、HTMLだけの行は出ない。
      expect(inSource(find.byType(SafeMarkdown)), findsOneWidget);
      expect(find.textContaining('隠れる行'), findsNothing);
      expect(inSource(find.text('原文のまま見る')), findsOneWidget);
      await t.tap(inSource(find.byKey(const Key('review-body-toggle'))));
      await t.pump();
      expect(inSource(find.byType(SafeMarkdown)), findsNothing);
      expect(
        t.widget<SelectableText>(find.byKey(const Key('review-body-raw'))).data,
        body,
      );
      expect(find.textContaining('隠れる行'), findsOneWidget);
      await t.tap(inSource(find.text('書式を付けて見る')));
      await t.pump();
      expect(inSource(find.byType(SafeMarkdown)), findsOneWidget);
      expect(find.byKey(const Key('review-body-raw')), findsNothing);
    });

    testWidgets('採用する文（主張と理由）は、記号を含めて原文のまま表示する', (t) async {
      final files = reviewFiles();
      final c = await load(t, files);
      const claim = '**正本**は[Markdown](https://example.com/x)とする\n\n<div>隠れる行</div>',
          rationale = '- 理由A\n- 理由B\n\n[参照]: https://example.com/hidden';
      final item = ReviewCandidate({
        ...row(
          files,
          (i) => i['kind'] == 'decision' && i['status'] == 'pending',
        ),
        'claim': claim,
        'rationale': rationale,
      });
      await show(t, ReviewContent(controller: c, item: item));
      expect(find.text(claim), findsOneWidget);
      expect(find.text(rationale), findsOneWidget);
      // マークダウンにするのは元のメモだけ。
      expect(find.byType(SafeMarkdown), findsOneWidget);
    });

    testWidgets('元のメモが未同期なら、その旨を示す', (t) async {
      final files = reviewFiles();
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...row(
          files,
          (i) => i['kind'] == 'decision' && i['status'] == 'pending',
        ),
        'inputIds': [missingInput],
      });
      await show(t, ReviewContent(controller: c, item: item));
      final missing = find.byKey(const Key('review-memo-missing'));
      expect(t.widget<PhraseText>(missing).data, 'もとのメモは、まだこの端末に届いていません。');
      expect(find.byType(SafeMarkdown), findsNothing);
      // 一部だけが届いていないときは、届いたものを出して、残りの件数を添える。
      await show(
        t,
        ReviewContent(
          controller: c,
          item: ReviewCandidate({
            ...item.data,
            'inputIds': [memoId(files), missingInput],
          }),
        ),
      );
      expect(t.widget<PhraseText>(missing).data, 'もとのメモのうち1件は、まだこの端末に届いていません。');
      expect(find.byType(SafeMarkdown), findsOneWidget);
    });

    testWidgets('編集したメモは、いちばん新しい文を出し、前の文は開いて見る', (t) async {
      final files = reviewFiles(), root = memoId(files);
      const edited = 'IN-01M00000000000000000000001';
      files['00_inbox/2026-12-28_$edited.md'] = encodePacket({
        'schema_version': 1,
        'id': edited,
        'kind': 'correction',
        'source': 'cli-correction',
        'source_event_id': 'edited',
        'corrects_input_id': root,
        'occurred_at': '2026-12-28T00:00:00Z',
        'received_at': '2026-12-28T00:00:00Z',
        'origin': 'user-note',
      }, '直した後の文');
      final before = parseMarkdown(files[memoPath(files)]!).body.trim();
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...row(
          files,
          (i) => i['kind'] == 'decision' && i['status'] == 'pending',
        ),
        // 本体は、もとのメモと、編集した後のメモを、古い順に並べる。
        'inputIds': [root, edited],
      });
      await show(t, ReviewContent(controller: c, item: item));
      final shown = find.byType(SafeMarkdown);
      expect(t.widget<SafeMarkdown>(shown).text.trim(), '直した後の文');
      await t.tap(find.text('編集する前の文（1件）'));
      await t.pumpAndSettle();
      expect(
        t
            .widget<SafeMarkdown>(
              find.descendant(
                of: find.byKey(Key('review-older-$root')),
                matching: shown,
              ),
            )
            .text
            .trim(),
        before,
      );
      // 開くメモは、もとのメモの1件だけ。
      await t.tap(find.byKey(const Key('review-source')));
      await t.pumpAndSettle();
      expect(
        t.widget<RecordView>(find.byType(RecordView)).record.sourceId,
        root,
      );
    });

    testWidgets('置き換え元の知識も、書式を付けて表示する', (t) async {
      final files = scopedFiles();
      // 見本の中の、人が採用した好み（本体が書いた知識のファイル）。
      final knowledge = files.keys
          .firstWhere(
            (k) => k.contains('/KNW-') && files[k]!.contains('# 人が承認した好み'),
          )
          .split('/')
          .last
          .replaceAll('.md', '');
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...row(files, (i) => i['status'] == 'pending'),
        'supersedes': knowledge,
      });
      await show(t, ReviewContent(controller: c, item: item));
      final previous = find.byKey(const Key('review-previous-body'));
      expect(previous, findsOneWidget);
      expect(
        find.descendant(of: previous, matching: find.text('人が承認した好み')),
        findsOneWidget,
      );
      expect(find.textContaining('# 人が承認した好み'), findsNothing);
      expect(find.textContaining('](../'), findsNothing);
      // 1行ずつ書かれた出典・承認の行を、つなげずに出す。
      expect(
        find.descendant(
          of: previous,
          matching: find.textContaining(
            '\n承認: ${knowledge.replaceFirst('KNW-', 'APR-')}\n',
          ),
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });
  });

  group('置き換え元が読めないとき', () {
    testWidgets('置き換え元が未同期なら、その旨を示す', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...row(files, (i) => i['status'] == 'pending'),
        'supersedes': missingKnowledge,
      });
      await show(t, ReviewContent(controller: c, item: item));
      expect(
        t
            .widget<PhraseText>(
              find.byKey(const Key('review-previous-missing')),
            )
            .data,
        'まだこの端末に届いていません。',
      );
      expect(find.byKey(const Key('review-previous-body')), findsNothing);
    });

    testWidgets('置き換え元の形式を読めないなら、その旨を示す', (t) async {
      final files = scopedFiles();
      files['30_knowledge/$missingKnowledge.md'] = '本文だけ';
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...row(files, (i) => i['status'] == 'pending'),
        'supersedes': missingKnowledge,
      });
      await show(t, ReviewContent(controller: c, item: item));
      expect(
        t
            .widget<PhraseText>(
              find.byKey(const Key('review-previous-missing')),
            )
            .data,
        '形式を確かめられません。',
      );
      expect(find.byKey(const Key('review-previous-body')), findsNothing);
    });
  });

  group('使う場所のプロジェクト名', () {
    /// 付いている値の一覧の「使う場所」。
    String? place(WidgetTester t) => t
        .widget<HubFacts>(find.byType(HubFacts))
        .facts
        .where((f) => f.label == '使う場所')
        .firstOrNull
        ?.value;

    testWidgets('決めた候補の使う場所を名前で示し、IDは「くわしい情報」に出す', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
      for (final (scope, name, id) in [
        ('project', '対象の例', '使う場所のID: example'),
        ('global', 'すべてのメモ', null),
      ]) {
        final item = c.review!.history.firstWhere(
          (i) => i.retirable && i.adoptedTarget?.scope == scope,
        );
        await t.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: ReviewDetail(
              controller: c,
              id: item.id,
              identity: c.location!.identity,
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(place(t), name);
        expect(find.textContaining('example'), findsNothing);
        await tapShown(t, find.byKey(const Key('review-info')));
        final ids = t
            .widget<SelectableText>(find.byKey(const Key('review-ids')))
            .data!
            .split('\n');
        expect(ids.first, '候補のID: ${item.id}');
        expect(ids.where((line) => line.startsWith('使う場所のID')), [?id]);
      }
    });

    testWidgets('名前が分からないプロジェクトは、IDで示す', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...c.review!.history
            .firstWhere((i) => i.adoptedTarget?.scope == 'project')
            .data,
        'adoptedTarget': {
          'scope': 'project',
          'projectId': 'gone',
          'projectHash': 'a' * 64,
        },
      });
      await show(t, ReviewContent(controller: c, item: item));
      expect(place(t), 'gone');
    });

    testWidgets('先に確かめる設定のときの確かめでも、使う場所を名前で示す', (t) async {
      final files = scopedFiles();
      final c = await load(t, files)
        ..confirmComplete = true;
      final item = c.review!.pending.single;
      await t.pumpWidget(
        MaterialApp(
          home: ReviewDetail(
            controller: c,
            id: item.id,
            identity: c.location!.identity,
          ),
        ),
      );
      await t.pumpAndSettle();
      await tapShown(t, find.byKey(const Key('review-approve')));
      expect(
        find.text('「${item.claim}」を、「対象の例」で使います。合わなくなったら、いつでも使うのをやめられます。'),
        findsOneWidget,
      );
      await t.tap(find.text('やめる'));
      await t.pumpAndSettle();
      expect((c.access as MemoryUIAccess).writes, 0);
    });
  });

  group('SafeMarkdown', () {
    testWidgets('段落の中の改行を、空白につなげずに改行のまま出す', (t) async {
      final files = reviewFiles();
      final c = await load(t, files);
      await show(
        t,
        SafeMarkdown(
          text: '買うもの\n牛乳\n卵\n\n- 項目\n  続きの行',
          sourcePath: memoPath(files),
          controller: c,
          onRecord: (_) {},
        ),
      );
      expect(find.text('買うもの\n牛乳\n卵'), findsOneWidget);
      expect(find.text('項目\n続きの行'), findsOneWidget);
    });

    testWidgets('links: falseでは、内部のリンクも外部のリンクも開かない', (t) async {
      final files = reviewFiles();
      final c = await load(t, files);
      final opened = <String>[];
      await show(
        t,
        SafeMarkdown(
          text: '[中](${otherLink(files)}) と [外](https://example.com/x)',
          sourcePath: memoPath(files),
          controller: c,
          onRecord: opened.add,
          links: false,
        ),
      );
      expect(tapLink(t, '中'), isTrue);
      expect(tapLink(t, '外'), isTrue);
      await t.pumpAndSettle();
      expect(opened, isEmpty);
      expect((c.access as LinkAccess).external, isEmpty);
    });

    testWidgets('links: falseのリンクは、まわりの文字と同じ色で出す', (t) async {
      final files = reviewFiles();
      final c = await load(t, files);
      for (final links in [true, false]) {
        await t.pumpWidget(
          MaterialApp(
            theme: hubTheme(Brightness.light),
            home: Scaffold(
              body: SafeMarkdown(
                key: ValueKey(links),
                text: '前 [外](https://example.com/x) 後',
                sourcePath: memoPath(files),
                controller: c,
                onRecord: (_) {},
                links: links,
              ),
            ),
          ),
        );
        final scheme = hubTheme(Brightness.light).colorScheme;
        final color = linkSpan(t, '外')!.style!.color;
        expect(color, links ? scheme.primary : scheme.onSurface, reason: '$links');
        // 前後の文字の色。
        final around = t
            .widget<SelectableText>(find.byType(SelectableText))
            .textSpan!
            .children!
            .whereType<TextSpan>()
            .firstWhere((s) => s.text == '前 ')
            .style!
            .color;
        expect(color == around, !links, reason: '$links');
      }
    });

    testWidgets('通常は、内部のリンクは記録を開き、外部のリンクは外で開く', (t) async {
      final files = reviewFiles();
      final c = await load(t, files);
      final opened = <String>[];
      await show(
        t,
        SafeMarkdown(
          text: '[中](${otherLink(files)}) と [外](https://example.com/x)',
          sourcePath: memoPath(files),
          controller: c,
          onRecord: opened.add,
        ),
      );
      expect(tapLink(t, '中'), isTrue);
      expect(tapLink(t, '外'), isTrue);
      await t.pumpAndSettle();
      expect(opened, hasLength(1));
      expect((c.access as LinkAccess).external, ['https://example.com/x']);
    });
  });
}
