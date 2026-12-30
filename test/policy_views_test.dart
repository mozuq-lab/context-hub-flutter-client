import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/policies.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/storage/review_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/look/buttons.dart';
import 'package:context_hub_client/ui/look/phrase_text.dart';
import 'package:context_hub_client/ui/review_view.dart';
import 'fixtures.dart' show fixtureFiles;
import 'folds_test.dart' show pendingPolicies;
import 'nav_helpers.dart';
import 'next_access.dart';
import 'widget_test.dart' show MemoryUIAccess;
import 'policy_test.dart' show scopedFiles;
import 'review_test.dart' show reviewFiles;

/// ファイルを書き換えて、表示の後に内容が変わった状態を作る（一覧のhashと合わなくなる）。
Map<String, String> changed(Map<String, String> files, String path) => {
  ...files,
  path: '${files[path]}\n追記',
};

/// 本体が候補を作り直した状態を作る。候補は確認待ちのままで、内容のhashだけが変わる。
Map<String, String> regenerated(Map<String, String> files, ReviewCandidate c) {
  final next = changed(files, c.path),
      index = jsonDecode(files['90_system/review/index.json']!) as Map,
      row = (index['items'] as List).firstWhere((i) => i['id'] == c.id) as Map;
  row['candidateHash'] = digest(next[c.path]!);
  (row['dependencies'] as Map)[c.path] = row['candidateHash'];
  return {...next, '90_system/review/index.json': jsonEncode(index)};
}

/// 決めた回の保存だけを失敗させる。[lost]はInputへの書き込みを失わせ（保存を確かめられない）、
/// [broken]は操作の記録を書けなくする（保存していないと分かる）。
class FlakyAccess extends MemoryUIAccess {
  int? lost, broken;
  int _requests = 0, _journals = 0;
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (++_requests == lost) throw StateError('応答なし');
    await super.writeRequest(l, id, raw);
  }

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    // 操作の記録を新しく作る書き込み（排他）だけを数える。保存を確かめた後の書き直しは数えない。
    if (exclusive && name != 'settings.json' && ++_journals == broken) {
      throw StateError('端末に書き込めません');
    }
    await super.writeState(name, raw, exclusive: exclusive);
  }
}

/// ほぼ同じ内容の好み（[member]）を、知識の候補（[lead]）にまとめた見本。
(Map<String, String>, String, String) folded() {
  const indexPath = '90_system/review/index.json';
  final files = reviewFiles();
  final (lead, member) = pendingPolicies(files);
  final index = jsonDecode(files[indexPath]!) as Map<String, dynamic>;
  for (final item in index['items'] as List) {
    if (item['id'] == lead) {
      item['folded'] = [
        {'id': member, 'source': 'ai'},
      ];
    }
    if (item['id'] == member) item['foldedInto'] = lead;
  }
  return ({...files, indexPath: jsonEncode(index)}, lead, member);
}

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

  test('方針の一覧が未同期・不整合なら、空の方針として扱わず、読めない理由を示す', () {
    final ok = HubRepository(VaultSnapshot(scopedFiles()));
    expect(ok.activePoliciesProblem, isNull);
    final missing = HubRepository(
      VaultSnapshot(scopedFiles()..remove('90_system/policies/index.json')),
    );
    expect(missing.activePolicies, isNull);
    expect(missing.activePoliciesProblem, ActivePolicies.unreadPoliciesMessage);
    final files = scopedFiles(),
        path = files.keys.firstWhere((p) => p.startsWith('30_knowledge/'));
    expect(
      HubRepository(VaultSnapshot(changed(files, path))).activePolicies,
      isNull,
    );
    // 新しい形式の一覧は、同期を待つのではなくアプリの更新を案内する。
    final index = jsonDecode(files['90_system/policies/index.json']!) as Map
      ..['schema_version'] = 2;
    final newer = HubRepository(
      VaultSnapshot({...files, '90_system/policies/index.json': jsonEncode(index)}),
    );
    expect(newer.activePolicies, isNull);
    expect(newer.activePoliciesProblem, contains('アプリを更新'));
  });

  test('方針の行に添える依頼の状況は、Inputを行ごとに読み直さずに調べる', () async {
    final files = scopedFiles(), repo = HubRepository(VaultSnapshot(files));
    final policy = repo.activePolicies!.global.single,
        item = repo.review.byId(policy.candidateId)!;
    expect(repo.review.retirementRequestIdFor(item.id), isNull);
    expect(repo.review.policyKeepRequestIdFor(item.id), isNull);
    // 適用停止と「まだ有効」の依頼を保存して同期した後は、その方針の依頼として見つかる。
    final a = MemoryUIAccess();
    const location = VaultLocation('sample', 'サンプル');
    final service = ReviewService(a, location);
    final retire = await service.retire(
          'a1111111-2222-4333-8444-555555555555',
          item,
        ),
        keep = await service.keep('a2111111-2222-4333-8444-555555555555', item);
    final synced = HubRepository(
      VaultSnapshot({
        ...files,
        for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
        // 関係のない依頼と、壊れた依頼のファイルは読み飛ばす。
        'Input/REQ-broken.md': '壊れた依頼',
      }),
    ).review;
    expect(synced.retirementRequestIdFor(item.id), retire.requestId);
    expect(synced.policyKeepRequestIdFor(item.id), keep.requestId);
    final other = repo.activePolicies!.of('example').single.candidateId;
    expect(synced.retirementRequestIdFor(other), isNull);
    expect(synced.policyKeepRequestIdFor(other), isNull);
    // 本体が受け付けられなかった適用停止の依頼は、依頼済みとして扱わない（もう一度依頼できる）。
    // 受け付けた記録が届いた後は、失敗の記録が残っていても依頼済みのまま。
    final path = 'Input/${retire.requestId}.md',
        refusedFiles = {
          ...files,
          for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
          '90_system/intake-errors/${digest(path)}.json': jsonEncode({
            'schema_version': 1,
            'path': path,
            'file_hash': digest(a.requests[retire.requestId]!),
            'status': 'error',
            'code': '対象が変更されています',
            'failed_at': '2026-11-20T00:00:00.000Z',
          }),
        };
    final refused = HubRepository(VaultSnapshot(refusedFiles)).review;
    expect(refused.retirementRequestIdFor(item.id), isNull);
    expect(refused.policyKeepRequestIdFor(item.id), keep.requestId);
    final accepted = HubRepository(
      VaultSnapshot({
        ...refusedFiles,
        '90_system/intake/${retire.requestId}.json': '{}',
      }),
    ).review;
    expect(accepted.retirementRequestIdFor(item.id), retire.requestId);
  });

  testWidgets('「確認」の右の欄に、いま有効な方針が使う場所つきで並び、詳細から止められる', (t) async {
    final c = await open(t, MemoryUIAccess(), scopedFiles());
    await openPage(t, 'review');
    await tapShown(t, find.byKey(const Key('confirm-group-policy')));
    await settleRows(t);
    final heading = find.byKey(const Key('confirm-policies'));
    expect(t.widget<HubSection>(heading).title, 'いま有効な方針');
    expect(t.widget<HubSection>(heading).count, 2);
    final policies = c.repository!.activePolicies!,
        shared = policies.global.single,
        own = policies.of('example').single,
        title = c.repository!.projects['example']!.title;
    final sharedRow = find.byKey(Key('active-policy-${shared.id}')),
        ownRow = find.byKey(Key('active-policy-${own.id}'));
    expect(
      find.descendant(of: sharedRow, matching: find.text('すべてのメモ')),
      findsOneWidget,
    );
    // プロジェクトの方針は、IDではなくプロジェクトの名前で使う場所を示す。
    expect(
      find.descendant(of: ownRow, matching: find.text(title)),
      findsOneWidget,
    );
    await t.ensureVisible(ownRow);
    await t.tap(ownRow);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('review-active-policy')), findsOneWidget);
    expect(find.byKey(const Key('review-retire')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('決める候補がなくても、「確認」の下の入口から、いま有効な方針を見直せる', (t) async {
    final c = await open(t, MemoryUIAccess(), scopedFiles());
    await openPage(t, 'review');
    await tapShown(t, find.byKey(const Key('confirm-history')));
    expect(topTitle(t), '候補の一覧');
    expect(find.text('いま有効な方針（2件）'), findsOneWidget);
    final policies = c.repository!.activePolicies!,
        shared = find.byKey(Key('policy-${policies.global.single.id}')),
        own = policies.of('example').single,
        row = find.byKey(Key('policy-${own.id}')),
        title = c.repository!.projects['example']!.title;
    expect(
      find.descendant(
        of: shared,
        matching: find.textContaining('すべてのメモ · 方針'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: row, matching: find.textContaining('$title · 好み')),
      findsOneWidget,
    );
    await tapShown(t, row);
    expect(find.byKey(const Key('review-retire')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('方針の一覧を読めないときは、方針がないとは示さない', (t) async {
    final files = scopedFiles()..remove('90_system/policies/index.json');
    await open(t, MemoryUIAccess(), files);
    void unread() {
      expect(find.byKey(const Key('active-policies-unread')), findsOneWidget);
      expect(find.byKey(const Key('active-policies-empty')), findsNothing);
    }

    await openPage(t, 'review');
    await tapShown(t, find.byKey(const Key('confirm-group-policy')));
    unread();
    await openDirect(t, 'candidates');
    expect(find.text('いま有効な方針'), findsOneWidget);
    unread();
    // プロジェクトの画面でも、方針の欄を黙って消さずに、読めないことを示す。
    await t.tap(find.byKey(const Key('project-example')).first);
    await t.pumpAndSettle();
    final heading = find.byKey(
      const Key('project-policies'),
      skipOffstage: false,
    );
    expect(t.widget<HubSection>(heading).title, 'いま有効な方針');
    expect(t.widget<HubSection>(heading).count, isNull);
    expect(
      find.text(ActivePolicies.unreadPoliciesMessage, skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('採用した方針の詳細は、AIへ渡している一覧にあるときだけ「いま有効」と示す', (t) async {
    Future<void> detail(Map<String, String> files, bool active) async {
      final a = MemoryUIAccess()..current = VaultSnapshot(files);
      final c = HubController(a, sampleLoader: () async => files);
      addTearDown(c.dispose);
      await c.useSample();
      final item = c.review!.history.firstWhere(
        (i) => i.kind == 'preference' && i.retirable,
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
      expect(
        find.byKey(const Key('review-active-policy'), skipOffstage: false),
        active ? findsOneWidget : findsNothing,
      );
      // 適用停止は、一覧を確かめられないときも今までどおりできる。
      expect(
        find.byKey(const Key('review-retire'), skipOffstage: false),
        findsOneWidget,
      );
    }

    await detail(scopedFiles(), true);
    // 方針の一覧を確かめられないとき（未同期や、置き換えられて一覧から外れたとき）は示さない。
    await detail(
      scopedFiles()..remove('90_system/policies/index.json'),
      false,
    );
  });

  testWidgets('狭い画面と大きな文字でも、候補の一覧の見出しが押しつぶされない', (t) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    final a = MemoryUIAccess(), files = reviewFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
      t.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await c.useSample();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: ReviewView(controller: c)),
      ),
    );
    await t.pumpAndSettle();
    expect(
      t.getSize(find.textContaining('まだ決めていないもの（')).width,
      greaterThan(200),
    );
    expect(t.takeException(), isNull);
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
        row = find.byKey(Key('active-policy-${own.id}'));
    // 画面の下のほうにあるので、見える位置まで送る。
    await t.ensureVisible(
      find.byKey(Key('active-policy-${own.id}'), skipOffstage: false),
    );
    await t.pumpAndSettle();
    expect(t.widget<HubSection>(heading).title, 'いま有効な方針');
    expect(t.widget<HubSection>(heading).count, 1);
    expect(
      find.textContaining('すべてのメモに使う方針（1件）', skipOffstage: false),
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
    // 候補の一覧では、まだ方針がないことを示す。
    await openDirect(t, 'candidates');
    expect(find.text('いま有効な方針（0件）'), findsOneWidget);
    expect(find.byKey(const Key('active-policies-empty')), findsOneWidget);
  });

  group('「確認」の方針の候補', () {
    /// 方針の候補の画面を開く。
    Future<HubController> policies(
      WidgetTester t,
      MemoryUIAccess a,
      Map<String, String> files,
    ) async {
      final c = await open(t, a, files);
      await openPage(t, 'review');
      await tapShown(t, find.byKey(const Key('confirm-group-policy')));
      await settleRows(t);
      return c;
    }

    Finder key(String name) => find.byKey(Key(name));

    testWidgets('四角で残すものを選び、残りをまとめて外せる。外す前に、戻せないことを示す', (t) async {
      final files = reviewFiles(),
          a = SeedAccess(files),
          c = await policies(t, a, files);
      final items = c.review!.undecidedPolicies;
      // プロジェクト案は、方針の候補に並べない。
      expect(items.map((i) => i.kind).toSet(), {
        'decision',
        'preference',
        'knowledge',
      });
      for (final item in items) {
        expect(key('confirm-entry-${item.id}'), findsOneWidget);
      }
      final keep = items.firstWhere((i) => i.kind == 'decision'),
          drop = key('policy-drop-rest');
      expect(t.widget<HubLink>(drop).label, '${items.length}件をぜんぶ外す');
      await tapShown(t, key('policy-tick-${keep.id}'));
      expect(t.widget<HubLink>(drop).label, '残り${items.length - 1}件を外す');
      // 「残りを外す」だけでは送らない。やめれば、何も変わらない。
      await tapShown(t, drop);
      expect(key('policy-drop-note'), findsOneWidget);
      expect(a.requests, isEmpty);
      await settleRows(t);
      await tapShown(t, key('policy-drop-cancel'));
      expect(key('policy-drop-note'), findsNothing);
      expect(a.requests, isEmpty);

      await settleRows(t);
      await tapShown(t, drop);
      await settleRows(t);
      await tapShown(t, key('policy-drop-sure'));
      final requests = [
        for (final raw in a.requests.values) parseMarkdown(raw).meta,
      ];
      expect(requests.map((m) => m['operation']), everyElement('knowledge-reject'));
      expect(requests.map((m) => m['candidate_id']).toSet(), {
        for (final i in items)
          if (i.id != keep.id) i.id,
      });
      expect(requests, hasLength(items.length - 1));
      for (final m in requests) {
        final item = items.firstWhere((i) => i.id == m['candidate_id']);
        expect(m['candidate_hash'], item.candidateHash);
        expect(m['confirmed'], isTrue);
      }
      expect(
        find.text('${items.length - 1}件を、候補から外しました。メモは残っています。'),
        findsOneWidget,
      );
      // 1回の「取り消す」で、送った分をまとめて取り消す。
      await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
      await t.pumpAndSettle();
      expect(a.requests, isEmpty);
      expect(t.takeException(), isNull);
    });

    testWidgets('方針にするものは、使う場所を選ぶまで送らない', (t) async {
      final files = reviewFiles(),
          a = SeedAccess(files),
          c = await policies(t, a, files);
      final item = c.review!.undecidedPolicies.firstWhere(
        (i) => i.kind == 'decision',
      );
      final adopt = key('policy-adopt');
      expect(t.widget<FilledButton>(adopt).onPressed, isNull);
      await tapShown(t, key('policy-tick-${item.id}'));
      expect(
        find.descendant(of: adopt, matching: find.text('1件を方針にする')),
        findsOneWidget,
      );
      // 見本の候補のもとのメモには、使う場所が書かれていない。
      final place = key('policy-place-${item.id}');
      expect(
        t.widget<DropdownButtonFormField<String>>(place).initialValue,
        isNull,
      );
      await tapShown(t, adopt);
      expect(a.requests, isEmpty);
      expect(find.text('使う場所を選んでいないものが、1件あります。'), findsOneWidget);
      await tapShown(t, place);
      await t.tap(find.text('すべてのメモ').last);
      await t.pumpAndSettle();
      await tapShown(t, adopt);
      final sent = parseMarkdown(a.requests.values.single).meta;
      expect(
        (sent['operation'], sent['candidate_id'], sent['scope']),
        ('knowledge-approve', item.id, 'global'),
      );
      expect(find.text('1件を、方針にしました。'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('参考にする知識は、方針ではなく「知識にする」と言う', (t) async {
      final files = reviewFiles(),
          a = SeedAccess(files),
          c = await policies(t, a, files);
      final items = c.review!.undecidedPolicies,
          knowledge = items.firstWhere((i) => i.kind == 'knowledge'),
          policy = items.firstWhere((i) => i.kind == 'decision'),
          adopt = key('policy-adopt');
      Future<void> tick(String id) async {
        await tapShown(t, key('policy-tick-$id'));
        await tapShown(t, key('policy-place-$id'));
        await t.tap(find.text('すべてのメモ').last);
        await t.pumpAndSettle();
      }

      await tick(policy.id);
      await tick(knowledge.id);
      expect(
        find.descendant(of: adopt, matching: find.text('2件を方針・知識にする')),
        findsOneWidget,
      );
      await tapShown(t, key('policy-tick-${policy.id}'));
      expect(
        find.descendant(of: adopt, matching: find.text('1件を知識にする')),
        findsOneWidget,
      );
      await tapShown(t, adopt);
      expect(
        parseMarkdown(a.requests.values.single).meta['candidate_id'],
        knowledge.id,
      );
      expect(find.text('1件を、知識にしました。'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is PhraseText && w.data == '知識にした'),
        findsOneWidget,
      );
    });

    testWidgets('方針にしたのを取り消すと、選んでいた印と使う場所まで戻る。ほかのものを選び始めていたら、混ぜない', (t) async {
      final files = reviewFiles(),
          a = SeedAccess(files),
          c = await policies(t, a, files);
      final [first, second, third] = c.review!.undecidedPolicies;
      final adopt = key('policy-adopt'),
          undo = find.widgetWithText(SnackBarAction, '取り消す');
      Finder says(String label) =>
          find.descendant(of: adopt, matching: find.text(label));
      Future<void> choose(ReviewCandidate item) async {
        await tapShown(t, key('policy-tick-${item.id}'));
        await tapShown(t, key('policy-place-${item.id}'));
        await t.tap(find.text('すべてのメモ').last);
        await t.pumpAndSettle();
      }

      String? place(ReviewCandidate item) => t
          .widget<DropdownButtonFormField<String>>(
            key('policy-place-${item.id}'),
          )
          .initialValue;
      await choose(first);
      await choose(second);
      final label = '2件を${{for (final i in [first, second]) i.kind == 'knowledge' ? '知識' : '方針'}.join('・')}にする';
      expect(says(label), findsOneWidget);
      await tapShown(t, adopt);
      await settleRows(t);
      expect(a.requests, hasLength(2));
      expect(says('方針にするものを選ぶ'), findsOneWidget);
      await t.tap(undo);
      await settleRows(t);
      expect(a.requests, isEmpty);
      expect(says(label), findsOneWidget);
      expect([place(first), place(second)], everyElement(isNotNull));

      await tapShown(t, key('policy-tick-${second.id}'));
      await tapShown(t, adopt);
      await settleRows(t);
      await choose(third);
      await t.tap(undo);
      await settleRows(t);
      expect(a.requests, isEmpty);
      expect(
        says('1件を${third.kind == 'knowledge' ? '知識' : '方針'}にする'),
        findsOneWidget,
      );
      expect(place(first), isNotNull);
    });

    testWidgets('まとめて方針にしたうち、一部だけを取り消せたら、取り消せた候補だけ、選んでいた印に戻す', (t) async {
      final files = reviewFiles(),
          a = SeedAccess(files),
          c = await policies(t, a, files);
      final [first, second, _] = c.review!.undecidedPolicies;
      Finder says(String label) =>
          find.descendant(of: key('policy-adopt'), matching: find.text(label));
      Future<void> choose(ReviewCandidate item) async {
        await tapShown(t, key('policy-tick-${item.id}'));
        await tapShown(t, key('policy-place-${item.id}'));
        await t.tap(find.text('すべてのメモ').last);
        await t.pumpAndSettle();
      }

      await choose(first);
      await choose(second);
      await tapShown(t, key('policy-adopt'));
      await settleRows(t);
      expect(says('方針にするものを選ぶ'), findsOneWidget);
      // 1件目は、Mac miniがもう受け取っていた（まだこの端末に届いていない）。
      final taken = a.requests.entries
          .firstWhere(
            (e) => parseMarkdown(e.value).meta['candidate_id'] == first.id,
          )
          .key;
      a.accept(
        taken,
        result: {'candidateId': first.id, 'action': 'approve', 'eventId': 'x'},
      );
      await t.tap(find.widgetWithText(SnackBarAction, '取り消す'));
      await settleRows(t);
      expect(a.requests.keys, [taken]);
      expect(noticeText(t), startsWith('一緒に送った依頼の一部だけを取り消しました。残りの依頼: '));
      expect(
        says('1件を${second.kind == 'knowledge' ? '知識' : '方針'}にする'),
        findsOneWidget,
      );
    });

    testWidgets('見ている間に変わった候補と、保存できなかった候補は、件数と理由を伝える', (t) async {
      final a = FlakyAccess()..broken = 2, files = reviewFiles();
      final c = await policies(t, a, files);
      final items = c.review!.undecidedPolicies;
      expect(items, hasLength(3));
      await tapShown(t, key('policy-drop-rest'));
      await settleRows(t);
      await tapShown(t, key('policy-drop-sure'));
      expect(a.requests, hasLength(2));
      expect(
        find.textContaining('2件を送りました。1件は送れませんでした（'),
        findsOneWidget,
      );
      expect(find.textContaining('端末に書き込めません'), findsOneWidget);
      // 案内は、続けて押す下の帯を隠さない。
      expect(
        t.getRect(find.byWidgetPredicate((w) => w is PhraseText && w.data!.startsWith('2件を送りました。'))).bottom,
        lessThan(t.getRect(key('policy-bar')).top),
      );
      // 送れなかった候補は、選び直せるように残す。「今回の答え」には、送れた分だけを数える。
      expect(key('confirm-entry-${items[1].id}'), findsOneWidget);
      a.current = VaultSnapshot({
        ...files,
        for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
      });
      await c.reload();
      await settleRows(t);
      expect(key('confirm-entry-${items[1].id}'), findsOneWidget);
      expect(key('confirm-entry-${items[0].id}'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is PhraseText && w.data == '方針の候補2件を外した',
        ),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);

      // 読み直した後は、残った候補だけを、もう一度外せる。
      await tapShown(t, key('policy-drop-rest'));
      await settleRows(t);
      await tapShown(t, key('policy-drop-sure'));
      expect(a.requests, hasLength(3));
      expect(
        parseMarkdown(a.requests.values.last).meta['candidate_id'],
        items[1].id,
      );
    });

    for (final (name, press) in [
      ('方針にする', ['policy-adopt']),
      ('残りを外す', ['policy-drop-rest', 'policy-drop-sure']),
    ]) {
      testWidgets('「$name」を押したときに読み直しの途中でも、見せていない候補は一緒に外さない', (t) async {
        final (files, lead, late) = folded();
        // ほぼ同じ内容の候補が、まだ届いていない一覧。
        final before = {
          ...files,
          for (final MapEntry(:key, :value) in files.entries)
            if (key == '90_system/review/index.json')
              key: jsonEncode({
                ...jsonDecode(value) as Map,
                'items': [
                  for (final item in (jsonDecode(value) as Map)['items'] as List)
                    if (item['id'] == lead)
                      {...item as Map}..remove('folded')
                    else if (item['id'] != late)
                      item,
                ],
              }),
        };
        final a = SeedAccess(before), c = await policies(t, a, before);
        expect(c.review!.byId(late), isNull);
        if (press.length == 1) {
          await tapShown(t, key('policy-tick-$lead'));
          await tapShown(t, key('policy-place-$lead'));
          await t.tap(find.text('すべてのメモ').last);
          await settleRows(t);
        }
        for (final name in press.take(press.length - 1)) {
          await tapShown(t, key(name));
          await settleRows(t);
        }
        a
          ..files = files
          ..delay = const Duration(milliseconds: 300);
        final reading = c.reload();
        await t.pump(const Duration(milliseconds: 50));
        await t.tap(key(press.last));
        await passTime(t, const Duration(seconds: 6));
        await reading;
        a.delay = Duration.zero;
        await settleRows(t);
        expect(
          [for (final d in a.sent) d.meta['candidate_id']],
          allOf(contains(lead), isNot(contains(late))),
        );
        expect(c.review!.byId(late)!.status, 'pending');
      });
    }

    testWidgets('「くわしく」は、根拠と理由を読む画面を開く', (t) async {
      final files = reviewFiles(),
          a = SeedAccess(files),
          c = await policies(t, a, files);
      final item = c.review!.undecidedPolicies.first;
      await tapShown(t, key('policy-more-${item.id}'));
      await settleRows(t);
      expect(key('review-reject'), findsOneWidget);
      expect(find.textContaining(item.rationale), findsWidgets);
      expect(a.requests, isEmpty);
    });
  });

  group('まとめて方針にするとき', () {
    Future<HubController> sample(
      MemoryUIAccess a,
      Map<String, String> files,
    ) async {
      a.current = VaultSnapshot(files);
      final c = HubController(a, sampleLoader: () async => files);
      addTearDown(c.dispose);
      await c.useSample();
      return c;
    }

    List<(Object?, Object?)> sent(MemoryUIAccess a) => [
      for (final raw in a.requests.values)
        if (parseMarkdown(raw).meta case final m)
          (m['operation'], m['candidate_id']),
    ];

    test('選んだ使う場所の方針にし、ほぼ同じ内容としてまとめていた候補は、一緒に外す', () async {
      final (files, lead, member) = folded();
      final a = MemoryUIAccess();
      final c = await sample(a, files), review = c.review!;
      final other = review.undecidedPolicies.firstWhere((i) => i.id != lead);
      final result = await c.approveReviewCandidates([
        (review.byId(lead)!, AdoptionTarget.global()),
        (other, AdoptionTarget.global()),
      ]);
      // 件数は、選んだ候補の数。取り消すときは、一緒に外した分も取り消す。
      expect((result.saved, result.skipped, result.failed), (2, 0, 0));
      expect(result.requests, hasLength(3));
      expect(sent(a), [
        ('knowledge-approve', lead),
        ('knowledge-reject', member),
        ('knowledge-approve', other.id),
      ]);
      for (final raw in a.requests.values) {
        final m = parseMarkdown(raw).meta;
        expect(m['confirmed'], isTrue);
        expect(m['scope'], m['operation'] == 'knowledge-approve' ? 'global' : null);
      }
    });

    test('方針にできなかった候補では、まとめていた候補も外さない', () async {
      final (files, lead, member) = folded();
      final a = FlakyAccess()..broken = 1;
      final c = await sample(a, files);
      final result = await c.approveReviewCandidates([
        (c.review!.byId(lead)!, AdoptionTarget.global()),
      ]);
      expect(result.saved, 0);
      expect(result.failures, {'端末に書き込めません': 1});
      expect(a.requests, isEmpty);
      expect(c.review!.requestIdFor(member), isNull);
    });

    test('保存を確かめられない依頼が出たら、続きを送らない', () async {
      final (files, lead, member) = folded();
      final a = FlakyAccess()..lost = 1;
      final c = await sample(a, files), review = c.review!;
      final other = review.undecidedPolicies.firstWhere((i) => i.id != lead);
      final result = await c.approveReviewCandidates([
        (review.byId(lead)!, AdoptionTarget.global()),
        (other, AdoptionTarget.global()),
      ]);
      expect((result.saved, result.unsure, result.left), (0, 1, 1));
      expect(a.requests, isEmpty);
      expect(c.review!.requestIdFor(member), isNull);
    });

    test('一緒に外すものの途中で止まったら、まだ外していない分も、送っていない件数に入れる', () async {
      final (files, lead, member) = folded();
      final a = FlakyAccess()..lost = 2;
      const indexPath = '90_system/review/index.json';
      final index = jsonDecode(files[indexPath]!) as Map<String, dynamic>;
      // 2件をまとめた候補にする（見本では1件）。
      final another = (await sample(MemoryUIAccess(), files))
          .review!
          .undecidedPolicies
          .firstWhere((i) => i.id != lead && i.id != member)
          .id;
      for (final item in (index['items'] as List).cast<Map>()) {
        if (item['id'] == lead) {
          (item['folded'] as List).add({'id': another, 'source': 'ai'});
        }
        if (item['id'] == another) item['foldedInto'] = lead;
      }
      final c = await sample(a, {...files, indexPath: jsonEncode(index)});
      expect(
        [for (final f in c.review!.byId(lead)!.folded) f.id],
        [member, another],
      );
      final result = await c.approveReviewCandidates([
        (c.review!.byId(lead)!, AdoptionTarget.global()),
      ]);
      expect((result.saved, result.unsure, result.left), (1, 1, 1));
      expect(sent(a), [('knowledge-approve', lead)]);
    });

    test('使う場所のプロジェクトが変わっていたら、その候補だけを送らずに理由を返す', () async {
      final a = MemoryUIAccess(), files = reviewFiles();
      final c = await sample(a, files), review = c.review!;
      final [first, second, ...] = review.undecidedPolicies;
      final result = await c.approveReviewCandidates([
        (first, AdoptionTarget.project('context-hub', 'f' * 64)),
        (second, AdoptionTarget.global()),
      ]);
      expect(result.saved, 1);
      expect(result.failures, {'使う場所のプロジェクトが変わったか、まだ同期されていません。': 1});
      expect(sent(a), [('knowledge-approve', second.id)]);
    });
  });

  test('まとめて外すときは、確認の後に内容が変わった候補と依頼済みの候補を飛ばす', () async {
    final a = MemoryUIAccess(), files = reviewFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final shown = c.review!.undecidedPolicies, moved = shown.first;
    expect(shown.length, greaterThanOrEqualTo(3));
    // 確認の後に、本体が1件の候補を作り直した（確認待ちのままで、内容が変わった）。
    final next = regenerated(files, moved);
    a.current = VaultSnapshot(next);
    final first = await c.rejectReviewCandidates([...shown, shown.last]);
    expect(c.review!.byId(moved.id)!.actionable, isTrue);
    expect(c.review!.byId(moved.id)!.candidateHash, isNot(moved.candidateHash));
    expect(first.saved, shown.length - 1);
    expect(first.skipped, 1);
    expect((first.unsure, first.failed), (0, 0));
    expect(a.requests, hasLength(shown.length - 1));
    expect(
      a.requests.values.map((raw) => parseMarkdown(raw).meta['candidate_id']),
      isNot(contains(moved.id)),
    );
    // 保存した依頼が同期された後は、同じ候補をもう一度依頼しない。作り直された候補は、見直した内容でなら依頼できる。
    a.current = VaultSnapshot({
      ...next,
      for (final e in a.requests.entries) 'Input/${e.key}.md': e.value,
    });
    await c.reload();
    expect(c.review!.undecidedPolicies.map((i) => i.id), [moved.id]);
    final second = await c.rejectReviewCandidates(shown);
    expect((second.saved, second.skipped), (0, shown.length));
    final third = await c.rejectReviewCandidates(c.review!.undecidedPolicies);
    expect((third.saved, third.skipped), (1, 0));
    expect(a.requests, hasLength(shown.length));
  });

  test('まとめて外すときは、読めなくなった候補とプロジェクト案を飛ばす', () async {
    final a = MemoryUIAccess(), files = reviewFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final shown = c.review!.undecidedPolicies,
        project = c.review!.pending.firstWhere((i) => i.kind == 'project');
    // 候補のファイルが一覧と合わなくなった（同期の途中）候補は、判断できない。
    a.current = VaultSnapshot(changed(files, shown.first.path));
    final result = await c.rejectReviewCandidates([project, ...shown]);
    expect(c.review!.byId(shown.first.id)!.actionable, isFalse);
    expect((result.saved, result.skipped), (shown.length - 1, 2));
    expect(
      a.requests.values.map((raw) => parseMarkdown(raw).meta['operation']),
      everyElement('knowledge-reject'),
    );
  });

  test('まとめて外すときは、保存を確かめられない依頼が出たらそこで止め、保存済みの件数を返す', () async {
    final a = FlakyAccess()..lost = 2, files = reviewFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final shown = c.review!.undecidedPolicies;
    expect(shown, hasLength(3));
    final result = await c.rejectReviewCandidates(shown);
    // 3件目は依頼していない。
    expect((result.saved, result.unsure, result.left), (1, 1, 1));
    expect(result.failed, 0);
    expect(a.requests, hasLength(1));
    expect(c.saving, isFalse);
    // 保存を確かめられていない操作が残っている間は、まとめて却下を重ねない。
    expect(c.pending, isNotEmpty);
    await expectLater(c.rejectReviewCandidates(shown), throwsStateError);
    expect(a.requests, hasLength(1));
  });

  test('まとめて外すときは、1件を保存できなくても残りを続け、保存した件数と理由を返す', () async {
    final a = FlakyAccess()..broken = 2, files = reviewFiles();
    a.current = VaultSnapshot(files);
    final c = HubController(a, sampleLoader: () async => files);
    addTearDown(c.dispose);
    await c.useSample();
    final shown = c.review!.undecidedPolicies;
    final result = await c.rejectReviewCandidates(shown);
    expect((result.saved, result.unsure, result.left), (2, 0, 0));
    expect(result.failures, {'端末に書き込めません': 1});
    expect(a.requests, hasLength(2));
    expect(
      a.requests.values.map((raw) => parseMarkdown(raw).meta['candidate_id']),
      [shown[0].id, shown[2].id],
    );
    expect(c.saving, isFalse);
  });

  test('方針にする説明は、どこに並びどこで使われるかを伝える', () {
    for (final kind in ['decision', 'preference']) {
      expect(
        adoptMeaning(kind),
        allOf(
          contains('いま有効な方針'),
          contains('いつでも使うのをやめられます'),
          contains('外して構いません'),
        ),
      );
    }
    expect(adoptMeaning('project'), 'プロジェクトにすると、この名前で新しく作ります。');
  });
}
