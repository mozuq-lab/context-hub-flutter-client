import 'package:context_hub_client/core/intake_features.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/core/parser.dart';
import 'nav_helpers.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'review_test.dart' show reviewFiles;

void main() {
  testWidgets('判断履歴の別名と検索語は現在の候補変更と混ぜない', (t) async {
    final files = reviewFiles(), a = MemoryUIAccess();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    await c.useSample();
    addTearDown(c.dispose);
    final original = c.review!.pending.firstWhere((i) => i.kind == 'project');
    final item = ReviewCandidate({
      ...original.data,
      'status': 'approved',
      'aliases': ['承認時の別名'],
      'keywords': ['承認時の検索語'],
    });
    final doc = parseMarkdown(files[item.path]!);
    files[item.path] = encodePacket({
      ...doc.meta,
      'proposal': {
        ...(doc.meta['proposal'] as Map),
        'aliases': ['承認後の変更'],
        'keywords': ['変更後の検索語'],
      },
    }, doc.body);
    a.current = VaultSnapshot(files);
    await c.reload();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: ReviewContent(controller: c, item: item),
          ),
        ),
      ),
    );
    expect(find.textContaining('承認時の別名'), findsOneWidget);
    expect(find.textContaining('承認時の検索語'), findsOneWidget);
    expect(find.textContaining('承認後の変更'), findsNothing);
  });
  testWidgets('候補の一覧から、もとのメモを確かめ、やめても送らず、方針にするまで操作できる', (t) async {
    t.view.physicalSize = const Size(1280, 1000);
    t.view.devicePixelRatio = 1;
    final a = MemoryUIAccess();
    a.current = VaultSnapshot(reviewFiles());
    final c = HubController(a, sampleLoader: () async => reviewFiles());
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    await openDirect(t, 'candidates');
    expect(find.text('まだ決めていないもの（4件）'), findsOneWidget);
    expect(find.text('確かめが要るもの（2件）'), findsOneWidget);
    final item = c.review!.pending.firstWhere((i) => i.kind == 'decision');
    await t.tap(find.byKey(Key('review-${item.id}')));
    await t.pumpAndSettle();
    expect(find.text(item.claim), findsWidgets);
    expect(find.text('AIがメモから拾った候補'), findsOneWidget);
    final source = find.byKey(const Key('review-source')).first;
    await t.ensureVisible(source);
    await t.tap(source);
    await t.pumpAndSettle();
    expect(find.text('出典・日時'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    // 方針にすると起きることを、操作の前に示す。
    expect(find.byKey(const Key('review-meaning')), findsOneWidget);
    expect(find.text('今は決めない'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('review-target')));
    await t.tap(
      find
          .descendant(
            of: find.byKey(const Key('review-target')),
            matching: find.byType(TextField),
          )
          .first,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('すべての作業（共通）').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('review-approve')));
    await t.tap(find.byKey(const Key('review-approve')));
    await t.pumpAndSettle();
    expect(c.composing, isTrue);
    await t.tap(find.text('やめる'));
    await t.pumpAndSettle();
    expect(a.writes, 0);
    expect(c.composing, isFalse);
    await t.tap(find.byKey(const Key('review-approve')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-review')));
    await t.pumpAndSettle();
    expect(a.writes, 1);
    expect(find.textContaining('方針にしました（反映待ち）。'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('提案された使う場所が今は選べないときは、選び直すまで方針にできない', (t) async {
    t.view.physicalSize = const Size(1280, 1000);
    t.view.devicePixelRatio = 1;
    final files = reviewFiles(),
        root = jsonDecode(files['90_system/review/index.json']!) as Map,
        project = (root['projects'] as List).single as Map;
    Map target(String hash) => {
      'scope': 'project',
      'projectId': project['id'],
      'projectHash': hash,
    };
    // 方針の候補には定義が変わる前のプロジェクトを、知識の候補には今のプロジェクトを、使う場所として提案する。
    files['90_system/review/index.json'] = jsonEncode({
      ...root,
      'items': [
        for (final i in root['items'] as List)
          if (i['status'] == 'pending' && i['kind'] == 'decision')
            {...i as Map, 'suggestedTarget': target('f' * 64)}
          else if (i['status'] == 'pending' && i['kind'] == 'knowledge')
            {...i as Map, 'suggestedTarget': target(project['hash'] as String)}
          else
            i,
      ],
    });
    final a = MemoryUIAccess();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    await openDirect(t, 'candidates');
    bool canApprove() =>
        t
            .widget<FilledButton>(find.byKey(const Key('review-approve')))
            .onPressed !=
        null;
    final stale = c.review!.pending.firstWhere((i) => i.kind == 'decision');
    await t.tap(find.byKey(Key('review-${stale.id}')));
    await t.pumpAndSettle();
    // 欄が空のまま「方針にする」を押せるようにしない。選び直せば押せる。
    expect(find.textContaining('使う場所を選ぶと、決められます。'), findsOneWidget);
    expect(canApprove(), isFalse);
    await t.ensureVisible(find.byKey(const Key('review-target')));
    await t.tap(
      find
          .descendant(
            of: find.byKey(const Key('review-target')),
            matching: find.byType(TextField),
          )
          .first,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('すべての作業（共通）').last);
    await t.pumpAndSettle();
    expect(canApprove(), isTrue);
    await t.pageBack();
    await t.pumpAndSettle();
    // 今も選べる提案は、選んだ状態で開く。
    final fresh = c.review!.pending.firstWhere((i) => i.kind == 'knowledge');
    await t.ensureVisible(find.byKey(Key('review-${fresh.id}')));
    await t.tap(find.byKey(Key('review-${fresh.id}')));
    await t.pumpAndSettle();
    expect(find.textContaining('使う場所を選ぶと、決められます。'), findsNothing);
    expect(canApprove(), isTrue);
    // 開いている間にプロジェクトの定義が変わったら、選んでいた使う場所を外し、欄にも前の名前を残さない。
    final path = project['path'] as String;
    a.current = VaultSnapshot({...files, path: '${files[path]}\n追記'});
    await c.reload();
    await t.pumpAndSettle();
    expect(canApprove(), isFalse);
    expect(find.textContaining('使う場所を選ぶと、決められます。'), findsOneWidget);
    expect(
      t
          .widget<TextField>(
            find
                .descendant(
                  of: find.byKey(const Key('review-target')),
                  matching: find.byType(TextField),
                )
                .first,
          )
          .controller!
          .text,
      isEmpty,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('モバイル幅の一覧と履歴がoverflowしない', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    final a = MemoryUIAccess();
    a.current = VaultSnapshot(reviewFiles());
    final c = HubController(a, sampleLoader: () async => reviewFiles());
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.useSample();
    await t.pumpAndSettle();
    // 候補の一覧は、「確認」のいちばん下の「前に決めた候補と、いま有効な方針」から開く。
    await openPage(t, 'review');
    await showInNext(t, find.byKey(const Key('confirm-history')));
    await tapShown(t, find.byKey(const Key('confirm-history')));
    expect(topTitle(t), '候補の一覧');
    await t.scrollUntilVisible(find.text('前に決めたもの（2件）'), 400);
    expect(t.takeException(), isNull);
  });

  for (final supported in [true, false]) {
    testWidgets(supported ? '古くなった候補を、確かめたうえで外せる' : '古い本体では、古くなった候補に「外す」を出さない', (
      t,
    ) async {
      t.view.physicalSize = const Size(1280, 1000);
      t.view.devicePixelRatio = 1;
      final files = reviewFiles();
      if (!supported) {
        final features =
            jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
        features.remove('review_rejects');
        files[intakeFeaturesPath] = jsonEncode(features);
      }
      final a = MemoryUIAccess();
      a.current = VaultSnapshot(files);
      final c = HubController(a, sampleLoader: () async => files);
      addTearDown(() {
        c.dispose();
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      await t.pumpWidget(ContextHubApp(controller: c));
      await t.pumpAndSettle();
      await c.useSample();
      await t.pumpAndSettle();
      final stale = c.review!.attention.firstWhere((i) => i.status == 'stale');
      expect(stale.rejectable, supported);
      await openDirect(t, 'candidates');
      await t.ensureVisible(find.byKey(Key('review-${stale.id}')));
      await t.tap(find.byKey(Key('review-${stale.id}')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('review-stale')), findsOneWidget);
      if (!supported) {
        expect(find.byKey(const Key('review-reject-stale')), findsNothing);
        expect(find.byKey(const Key('review-approve')), findsNothing);
        return;
      }
      await t.ensureVisible(find.byKey(const Key('review-reject-stale')));
      await t.tap(find.byKey(const Key('review-reject-stale')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-review')));
      await t.pumpAndSettle();
      expect(a.requests, hasLength(1));
      final meta = parseMarkdown(a.requests.values.single).meta;
      expect(meta['candidate_id'], stale.id);
      expect(meta['operation'], endsWith('-reject'));
      expect(t.takeException(), isNull);
    });
  }
}
