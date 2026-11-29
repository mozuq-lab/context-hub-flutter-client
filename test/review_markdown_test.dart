import 'dart:convert';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/ui/markdown_view.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'package:context_hub_client/ui/views.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'review_test.dart' show reviewFiles;
import 'policy_test.dart' show scopedFiles;

const memoPath = '00_inbox/2026-11-01_IN-01M89DNYM8R2E7BRJP4RCP9V7Y.md';
const otherPath = '00_inbox/2026-11-01_IN-01M89DNYXZGMVJJK01S8SDMRQ0.md';

/// 外部のリンクを開いた記録を残す。
class LinkAccess extends MemoryUIAccess {
  final external = <String>[];
  @override
  Future<void> openExternal(String url) async => external.add(url);
}

/// 元のメモの本文の後ろに足す、書式のある続き。
const markdownTail = '''


## 背景

- **正本**はMarkdown
- [古い方針のメモ](2026-11-01_IN-01M89DNYXZGMVJJK01S8SDMRQ0.md)

1行目
2行目
''';

/// マークダウンの中のリンクを押す。見つからなければfalse。
bool tapLink(WidgetTester t, String label) {
  for (final w in t.widgetList<SelectableText>(find.byType(SelectableText))) {
    var tapped = false;
    w.textSpan?.visitChildren((span) {
      if (span is TextSpan &&
          span.text == label &&
          span.recognizer is TapGestureRecognizer) {
        (span.recognizer! as TapGestureRecognizer).onTap!();
        tapped = true;
        return false;
      }
      return true;
    });
    if (tapped) return true;
  }
  return false;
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
      files[memoPath] = '${files[memoPath]!.trimRight()}$markdownTail';
      final c = await load(t, files);
      final item = ReviewCandidate(
        row(files, (i) => i['kind'] == 'decision' && i['status'] == 'pending'),
      );
      await show(t, ReviewContent(controller: c, item: item));
      expect(
        find.byKey(const Key('review-source-body-IN-01M89DNYM8R2E7BRJP4RCP9V7Y')),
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
      files[memoPath] = '${files[memoPath]!.trimRight()}$markdownTail';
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
        otherPath,
      );
    });

    testWidgets('確認のダイアログ（links: false）では、元のメモの中のリンクを開かない', (t) async {
      final files = reviewFiles();
      files[memoPath] =
          '${files[memoPath]!.trimRight()}$markdownTail\n[外のページ](https://example.com/x)\n';
      final c = await load(t, files);
      final item = ReviewCandidate(
        row(files, (i) => i['kind'] == 'decision' && i['status'] == 'pending'),
      );
      await show(t, ReviewContent(controller: c, item: item, links: false));
      expect(find.byKey(const Key('review-source')), findsNothing);
      expect(tapLink(t, '古い方針のメモ'), isTrue);
      expect(tapLink(t, '外のページ'), isTrue);
      await t.pumpAndSettle();
      expect(find.byType(RecordView), findsNothing);
      expect((c.access as LinkAccess).external, isEmpty);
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
        'inputIds': ['IN-01M89DNYM8R2E7BRJP4RCP9V7Z'],
      });
      await show(t, ReviewContent(controller: c, item: item));
      expect(find.text('元のメモが未同期です。'), findsOneWidget);
      expect(find.byType(SafeMarkdown), findsNothing);
    });

    testWidgets('置き換え元の知識も、書式を付けて表示する', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
      final item = ReviewCandidate({
        ...row(files, (i) => i['status'] == 'pending'),
        'supersedes': 'KNW-01M89DP0GTQWS5BF7KWSC4EDFS',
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
          matching: find.textContaining('\n承認: APR-01M89DP0GTQWS5BF7KWSC4EDFS\n'),
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });
  });

  group('使う場所のプロジェクト名', () {
    testWidgets('採用済みの候補は、使う場所をプロジェクトの名前で示す（IDは小さく添える）', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
      final item = c.review!.history.firstWhere(
        (i) => i.kind == 'preference' && i.adoptedTarget?.scope == 'project',
      );
      await show(t, ReviewContent(controller: c, item: item));
      expect(find.text('使う場所: プロジェクト: 対象の例'), findsOneWidget);
      expect(find.textContaining('プロジェクト: example'), findsNothing);
      expect(find.textContaining('\n使う場所のID: example'), findsOneWidget);
    });

    testWidgets('共通の方針には、プロジェクトのIDの行を出さない', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
      final item = c.review!.history.firstWhere(
        (i) => i.adoptedTarget?.scope == 'global',
      );
      await show(t, ReviewContent(controller: c, item: item));
      expect(find.text('使う場所: すべての作業（共通）'), findsOneWidget);
      expect(find.textContaining('使う場所のID'), findsNothing);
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
      expect(find.text('使う場所: プロジェクト: gone'), findsOneWidget);
    });

    testWidgets('採用の確認でも、使う場所をプロジェクトの名前で示す', (t) async {
      final files = scopedFiles();
      final c = await load(t, files);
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
      await t.ensureVisible(find.byKey(const Key('review-approve')));
      await t.tap(find.byKey(const Key('review-approve')));
      await t.pumpAndSettle();
      expect(find.text('使う場所: プロジェクト: 対象の例'), findsOneWidget);
      expect(find.textContaining('プロジェクト: example'), findsNothing);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect((c.access as MemoryUIAccess).writes, 0);
    });
  });

  group('SafeMarkdown', () {
    testWidgets('段落の中の改行を、空白につなげずに改行のまま出す', (t) async {
      final c = await load(t, reviewFiles());
      await show(
        t,
        SafeMarkdown(
          text: '買うもの\n牛乳\n卵\n\n- 項目\n  続きの行',
          sourcePath: memoPath,
          controller: c,
          onRecord: (_) {},
        ),
      );
      expect(find.text('買うもの\n牛乳\n卵'), findsOneWidget);
      expect(find.text('項目\n続きの行'), findsOneWidget);
    });

    testWidgets('links: falseでは、内部のリンクも外部のリンクも開かない', (t) async {
      final c = await load(t, reviewFiles());
      final opened = <String>[];
      await show(
        t,
        SafeMarkdown(
          text:
              '[中](2026-11-01_IN-01M89DNYXZGMVJJK01S8SDMRQ0.md) と [外](https://example.com/x)',
          sourcePath: memoPath,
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

    testWidgets('通常は、内部のリンクは記録を開き、外部のリンクは外で開く', (t) async {
      final c = await load(t, reviewFiles());
      final opened = <String>[];
      await show(
        t,
        SafeMarkdown(
          text:
              '[中](2026-11-01_IN-01M89DNYXZGMVJJK01S8SDMRQ0.md) と [外](https://example.com/x)',
          sourcePath: memoPath,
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
