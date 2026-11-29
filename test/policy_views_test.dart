import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/policy_views.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'fixtures.dart' show fixtureFiles;
import 'widget_test.dart' show MemoryUIAccess;
import 'policy_test.dart' show scopedFiles;
import 'review_test.dart' show reviewFiles;

/// 候補のファイルを書き換えて、確認の後に内容が変わった状態を作る。
Map<String, String> changed(Map<String, String> files, String path) => {
  ...files,
  path: '${files[path]}\n追記',
};

void main() {
  Future<HubController> open(
    WidgetTester t,
    MemoryUIAccess a,
    Map<String, String> files,
  ) async {
    t.view.physicalSize = const Size(1280, 1000);
    t.view.devicePixelRatio = 1;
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
    return c;
  }

  test('いま有効な方針は、採用して止めていない方針と好みだけを、使う場所ごとに読む', () {
    final repo = HubRepository(VaultSnapshot(scopedFiles())),
        policies = repo.activePolicies!;
    expect(policies.global.map((p) => (p.claim, p.label)), [('共通の採用方針', '方針')]);
    expect(policies.of('example').map((p) => (p.claim, p.label)), [
      ('対象固有の採用方針', '好み'),
    ]);
    // 適用停止した方針と、参考の知識は含めない。
    expect(policies.count, 2);
    for (final p in [...policies.global, ...policies.of('example')]) {
      expect(repo.review.byId(p.candidateId)!.retirable, isTrue);
    }
    expect(policies.of('unknown'), isEmpty);
  });

  test('方針の一覧が未同期・不整合なら、空の方針として扱わない', () {
    final missing = scopedFiles()..remove('90_system/policies/index.json');
    expect(HubRepository(VaultSnapshot(missing)).activePolicies, isNull);
    final files = scopedFiles(),
        path = files.keys.firstWhere((p) => p.startsWith('30_knowledge/'));
    expect(
      HubRepository(VaultSnapshot(changed(files, path))).activePolicies,
      isNull,
    );
  });

  testWidgets('確認待ちの画面に、いま有効な方針が使う場所つきで並び、詳細から止められる', (t) async {
    final c = await open(t, MemoryUIAccess(), scopedFiles());
    await t.tap(find.byKey(const Key('nav-review')));
    await t.pumpAndSettle();
    expect(find.text('いま有効な方針（2件）'), findsOneWidget);
    final policies = c.repository!.activePolicies!,
        shared = policies.global.single,
        own = policies.of('example').single,
        title = c.repository!.projects['example']!.title;
    final sharedRow = find.byKey(Key('policy-${shared.id}')),
        ownRow = find.byKey(Key('policy-${own.id}'));
    expect(
      find.descendant(
        of: sharedRow,
        matching: find.textContaining('すべての作業（共通） · 方針'),
      ),
      findsOneWidget,
    );
    // プロジェクトの方針は、IDではなくプロジェクトの名前で使う場所を示す。
    expect(
      find.descendant(of: ownRow, matching: find.textContaining('$title · 好み')),
      findsOneWidget,
    );
    await t.ensureVisible(ownRow);
    await t.tap(ownRow);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('review-active-policy')), findsOneWidget);
    expect(find.byKey(const Key('review-retire')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('方針の一覧を読めないときは、方針がないとは示さない', (t) async {
    final files = scopedFiles()..remove('90_system/policies/index.json');
    await open(t, MemoryUIAccess(), files);
    await t.tap(find.byKey(const Key('nav-review')));
    await t.pumpAndSettle();
    expect(find.text('いま有効な方針'), findsOneWidget);
    expect(find.byKey(const Key('active-policies-unread')), findsOneWidget);
    expect(find.byKey(const Key('active-policies-empty')), findsNothing);
  });

  testWidgets('プロジェクトの画面に、そのプロジェクトで採用した方針を出す', (t) async {
    final c = await open(t, MemoryUIAccess(), scopedFiles());
    await t.tap(find.byKey(const Key('project-example')).first);
    await t.pumpAndSettle();
    final own = c.repository!.activePolicies!.of('example').single;
    final heading = find.byKey(
          const Key('project-policies'),
          skipOffstage: false,
        ),
        row = find.byKey(Key('policy-${own.id}'));
    // 画面の下のほうにあるので、見える位置まで送る。
    await t.ensureVisible(
      find.byKey(Key('policy-${own.id}'), skipOffstage: false),
    );
    await t.pumpAndSettle();
    expect(t.widget<Text>(heading).data, '方針（1件）');
    expect(
      find.textContaining('すべての作業に共通の方針（1件）', skipOffstage: false),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.text(own.claim)),
      findsOneWidget,
    );
    await t.ensureVisible(row);
    await t.tap(row);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('review-retire')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('採用した方針のないプロジェクトの画面には、方針の欄を出さない', (t) async {
    // サンプルのVaultには、採用した方針がない（方針の一覧は読める）。
    final c = await open(t, MemoryUIAccess(), fixtureFiles());
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    expect(c.repository!.activePolicies!.count, 0);
    expect(
      find.byKey(const Key('project-policies'), skipOffstage: false),
      findsNothing,
    );
    // 確認待ちの画面では、まだ方針がないことを示す。
    await t.tap(find.byKey(const Key('nav-review')));
    await t.pumpAndSettle();
    expect(find.text('いま有効な方針（0件）'), findsOneWidget);
    expect(find.byKey(const Key('active-policies-empty')), findsOneWidget);
  });

  testWidgets('確認待ちの方針の候補を、残したいものを外してまとめて却下できる', (t) async {
    final a = MemoryUIAccess();
    final c = await open(t, a, reviewFiles());
    await t.tap(find.byKey(const Key('nav-review')));
    await t.pumpAndSettle();
    final items = c.review!.bulkRejectable;
    // プロジェクト案は、まとめて却下の対象にしない。
    expect(items.map((i) => i.kind).toSet(), {
      'decision',
      'preference',
      'knowledge',
    });
    final keep = items.firstWhere((i) => i.kind == 'decision');
    await t.tap(find.byKey(const Key('review-bulk-reject')));
    await t.pumpAndSettle();
    expect(c.composing, isTrue);
    final confirm = find.byKey(const Key('bulk-reject-confirm'));
    expect(find.text('${items.length}件の却下を依頼'), findsOneWidget);
    // すべて外すと依頼できない。選び直して、残したい1件だけ外す。
    await t.tap(find.byKey(const Key('bulk-reject-toggle')));
    await t.pumpAndSettle();
    expect(t.widget<FilledButton>(confirm).onPressed, isNull);
    await t.tap(find.byKey(const Key('bulk-reject-toggle')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('bulk-reject-${keep.id}')));
    await t.pumpAndSettle();
    expect(find.text('${items.length - 1}件の却下を依頼'), findsOneWidget);
    await t.tap(confirm);
    await t.pumpAndSettle();
    expect(c.composing, isFalse);
    final requests = [
      for (final raw in a.requests.values) parseMarkdown(raw).meta,
    ];
    expect(requests, hasLength(items.length - 1));
    expect(requests.map((m) => m['operation']).toSet(), {'knowledge-reject'});
    expect(requests.map((m) => m['candidate_id']).toSet(), {
      for (final i in items)
        if (i.id != keep.id) i.id,
    });
    for (final m in requests) {
      final item = items.firstWhere((i) => i.id == m['candidate_id']);
      expect(m['candidate_hash'], item.candidateHash);
      expect(m['confirmed'], isTrue);
    }
    expect(find.textContaining('${items.length - 1}件の却下を依頼しました'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('まとめて却下は、取り消すと何も保存しない', (t) async {
    final a = MemoryUIAccess();
    final c = await open(t, a, reviewFiles());
    await t.tap(find.byKey(const Key('nav-review')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('review-bulk-reject')));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(a.requests, isEmpty);
    expect(c.composing, isFalse);
  });

  testWidgets('方針の候補が1件だけなら、まとめて却下のボタンを出さない', (t) async {
    final c = await open(t, MemoryUIAccess(), scopedFiles());
    await t.tap(find.byKey(const Key('nav-review')));
    await t.pumpAndSettle();
    expect(c.review!.bulkRejectable, hasLength(1));
    expect(find.byKey(const Key('review-bulk-reject')), findsNothing);
  });

  test('まとめて却下は、確認の後に内容が変わった候補と依頼済みの候補を飛ばす', () async {
    final a = MemoryUIAccess(), files = reviewFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final shown = c.review!.bulkRejectable, moved = shown.first;
    expect(shown.length, greaterThanOrEqualTo(3));
    // 確認の後に、1件の候補のファイルが変わった。
    a.current = VaultSnapshot(changed(files, moved.path));
    final first = await c.rejectReviewCandidates([...shown, shown.last]);
    expect(first.saved, shown.length - 1);
    expect(first.skipped, 1);
    expect(first.unknown, isFalse);
    expect(a.requests, hasLength(shown.length - 1));
    expect(
      a.requests.values.map((raw) => parseMarkdown(raw).meta['candidate_id']),
      isNot(contains(moved.id)),
    );
    // 保存した依頼が同期された後は、同じ候補をもう一度依頼しない。
    a.current = VaultSnapshot({
      ...files,
      for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    expect(c.review!.bulkRejectable.map((i) => i.id), [moved.id]);
    final second = await c.rejectReviewCandidates(shown);
    expect(second.saved, 1);
    expect(second.skipped, shown.length - 1);
    expect(a.requests, hasLength(shown.length));
  });

  test('まとめて却下の案内は、保存した件数と依頼しなかった件数を伝える', () {
    expect(
      bulkRejectMessage(
        const BulkRejectResult(saved: 3, skipped: 0, unknown: false),
      ),
      '3件の却下を依頼しました。同期・Mac miniの判断待ちです。',
    );
    expect(
      bulkRejectMessage(
        const BulkRejectResult(saved: 2, skipped: 1, unknown: false),
      ),
      contains('確認の後に変わった1件は依頼していません'),
    );
    expect(
      bulkRejectMessage(
        const BulkRejectResult(saved: 0, skipped: 2, unknown: false),
      ),
      contains('依頼しませんでした'),
    );
    expect(
      bulkRejectMessage(
        const BulkRejectResult(saved: 1, skipped: 0, unknown: true),
      ),
      allOf(contains('1件の却下を保存しました'), contains('保存結果が不明')),
    );
  });

  test('方針の候補の採用の説明は、どこに並びどこで使われるかを伝える', () {
    for (final kind in ['decision', 'preference']) {
      expect(
        adoptMeaning(kind),
        allOf(contains('いま有効な方針'), contains('適用停止'), contains('却下して構いません')),
      );
    }
    expect(adoptMeaning('project'), '採用すると、このプロジェクトを作ります。');
  });
}
