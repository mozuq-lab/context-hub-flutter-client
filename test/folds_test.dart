import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/models.dart' show FoldedRow, digest;
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/core/review_candidates.dart';
import 'package:context_hub_client/core/today.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'milestones_revisits_test.dart' show withoutOperations;
import 'review_test.dart' show review, reviewFiles;
import 'unassigned_proposals_test.dart' show sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

const nowItemsPath = '90_system/now-items/$projectId.json';
const nextKey =
    '51e28c36b6a67de852103a7bc6c5a359c0f911784ce7692f495c5131f4b38167';
final sameKey = 'a1' * 32, aiKey = 'b2' * 32;
const inputId = 'IN-01M2DSFVRRA5MFS95MKFPP2CCM';

/// 本体が書く形の`folds`（同じ文面の1件と、AIが言い換えと判定した1件）を、プロジェクトの項目一覧に足す。
Map<String, String> withFolds(Map<String, String> files, {List? folds}) {
  final items = jsonDecode(files[nowItemsPath]!) as Map<String, dynamic>;
  items['folds'] =
      folds ??
      [
        {
          'key': sameKey,
          'section': 'next',
          'text': 'サンプルの検索を確認する',
          'input_id': 'IN-01M2DSFVSNCJSF7XKRPW29TM7M',
          'into': {
            'key': nextKey,
            'section': 'next',
            'text': 'サンプルの検索を確認する。',
            'input_id': inputId,
          },
          'source': 'same-text',
        },
        {
          'key': aiKey,
          'section': 'open',
          'text': 'サンプルで検索できるか試す',
          'input_id': 'IN-01M2DSFVQMH65989604KSVE1PV',
          'into': {
            'key': nextKey,
            'section': 'next',
            'text': 'サンプルの検索を確認する。',
            'input_id': inputId,
          },
          'source': 'ai',
        },
      ];
  return {...files, nowItemsPath: jsonEncode(items)};
}

const requestId = 'REQ-0123456789abcdef0123456789abcdef';

/// アプリが保存する形の、AIがまとめた行を分ける依頼。
final raw =
    '---\n${jsonEncode({'schema_version': 1, 'request_id': requestId, 'operation': 'item-unfold', 'source': 'context-hub-client', 'occurred_at': '2026-12-19T00:00:00.000Z', 'project_id': projectId, 'item_key': aiKey, 'confirmed': true})}\n---\n';

/// 確認待ちの方針の候補（知識と好み）のID。fixtureを作り直すとIDが変わるので、一覧から探す。
(String, String) pendingPolicies(Map<String, String> files) {
  final items = (jsonDecode(files['90_system/review/index.json']!) as Map)['items'] as List;
  String find(String kind) => (items.firstWhere(
    (i) => i['kind'] == kind && i['status'] == 'pending',
  ) as Map)['id'] as String;
  return (find('knowledge'), find('preference'));
}

void main() {
  test('まとめた行の記録を読み、形の合わない記録だけを飛ばす', () {
    final good = {
      'key': sameKey,
      'section': 'proposal',
      'text': '提案の行',
      'into': {'key': nextKey, 'section': 'next', 'text': '代表'},
      'source': 'ai',
    };
    final row = FoldedRow.parse(good)!;
    expect((row.section, row.inputId, row.intoKey, row.ai), (
      'proposal',
      null,
      nextKey,
      true,
    ));
    // 方針の置き場（policy）・未知の出どころ・短いキー・入力IDの形の違いは読まない。
    for (final bad in [
      {...good, 'section': 'policy'},
      {...good, 'source': 'person'},
      {...good, 'key': 'abc'},
      {...good, 'input_id': 'IN-x'},
      {...good, 'into': 'x'},
      'x',
    ]) {
      expect(FoldedRow.parse(bad), isNull, reason: '$bad');
    }
    expect(FoldedRow.parseAll([good, 'x', good]), hasLength(2));
    expect(FoldedRow.parseAll(null), isEmpty);
  });

  test('プロジェクトの項目一覧のまとめた行を、代表の行ごとに引ける。対応前の本体では空', () {
    final repo = HubRepository(fixture(withFolds(fixtureFiles())));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.unfold, isTrue);
    expect(repo.foldsIn(projectId), hasLength(2));
    expect(repo.foldsInto(projectId, nextKey).map((f) => f.key), [
      sameKey,
      aiKey,
    ]);
    expect(repo.foldsInto(projectId, aiKey), isEmpty);
    expect(repo.foldsIn('_unassigned'), isEmpty);
    // 一覧の形が崩れていれば、まとめも項目も使わない（問題として示す）。
    final broken = HubRepository(
      fixture(withFolds(fixtureFiles(), folds: [])..[nowItemsPath] = '{}'),
    );
    expect(broken.foldsIn(projectId), isEmpty);
    expect(broken.warnings, isNotEmpty);
    expect(HubRepository(fixture()).foldsIn(projectId), isEmpty);
    // 形の合わない1件だけを飛ばし、ほかのまとめと項目は読む。飛ばしたことは読取の注意に残す。
    final items = jsonDecode(withFolds(fixtureFiles())[nowItemsPath]!) as Map;
    final partial = HubRepository(
      fixture(
        withFolds(
          fixtureFiles(),
          folds: [...items['folds'] as List, {'key': 'x'}],
        ),
      ),
    );
    expect(partial.foldsIn(projectId), hasLength(2));
    expect(partial.projects[projectId]!.nowItems, hasLength(3));
    expect(partial.warnings.single, contains('1件を読めませんでした'));
  });

  test('今日やることに選んだ行が後からまとめられたら、代表の行に結び付ける', () {
    final repo = HubRepository(fixture(withFolds(fixtureFiles())));
    final entry = todayEntry(repo, TodayPick(projectId, aiKey, 'サンプルで検索できるか試す'));
    expect(entry.item?.key, nextKey);
    expect(entry.text, 'サンプルの検索を確認する。');
    // まとめられていない見つからない行は、今までどおり見つからない。
    expect(todayEntry(repo, TodayPick(projectId, 'c3' * 32, '消えた行')).item, isNull);
  });

  test('分ける依頼は、行がまとめから外れるまで反映待ちとして示す', () {
    final files = {...withFolds(fixtureFiles()), 'Input/$requestId.md': raw};
    final waiting = HubRepository(fixture(files));
    expect(waiting.warnings, isEmpty);
    expect(waiting.unfoldRequestIdFor(projectId, aiKey), requestId);
    expect(waiting.unfoldRequestIdFor(projectId, sameKey), isNull);
    expect(
      waiting.intake.firstWhere((i) => i.id == requestId).title,
      contains('サンプルで検索できるか試す'),
    );
    Map<String, String> accepted(Map<String, String> base) => {
      ...base,
      'Input/$requestId.md': raw,
      '90_system/intake/$requestId.json': jsonEncode({
        'schema_version': 1,
        'request_id': requestId,
        'request_hash': digest(raw),
        'path': 'Input/$requestId.md',
        'operation': 'item-unfold',
        'status': 'accepted',
        'received_at': '2026-12-19T00:00:00.000Z',
        'result': {
          'scope': projectId,
          'key': aiKey,
          'unfoldId': 'UNF-01M2DSFVQMH65989604KSVE1PV',
          'deduped': false,
        },
      }),
    };
    // 受け付けた後も、まとめに残っている間は反映待ち。
    final received = HubRepository(fixture(accepted(files)));
    expect(received.warnings, isEmpty);
    expect(received.unfoldRequestIdFor(projectId, aiKey), requestId);
    // まとめから外れたら反映済み。
    final reflected = HubRepository(
      fixture(
        accepted(
          withFolds(
            fixtureFiles(),
            folds: [
              (jsonDecode(withFolds(fixtureFiles())[nowItemsPath]!)
                      as Map)['folds']
                  .first,
            ],
          ),
        ),
      ),
    );
    expect(reflected.unfoldRequestIdFor(projectId, aiKey), isNull);
    expect(
      reflected.intake.firstWhere((i) => i.id == requestId).detail,
      '分けた行をMac miniが元の欄へ戻しました。',
    );
  });

  testWidgets('代表の行に「似た行N件をまとめています」を添え、分けるで依頼を保存する', (t) async {
    final a = MemoryUIAccess();
    await a.init();
    await sample(t, a, withFolds(fixtureFiles()));
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    await openNextRow(t, nextKey.substring(0, 12));
    final line = find.byKey(Key('folds-${nextKey.substring(0, 12)}'));
    expect(line, findsOneWidget);
    expect(find.text('似た行2件をまとめています'), findsOneWidget);
    await tapShown(t, line);
    expect(find.text('まとめた似た行'), findsOneWidget);
    expect(find.text('サンプルで検索できるか試す'), findsOneWidget);
    expect(find.text('AIが同じことと判定・まだ決めていないこと'), findsOneWidget);
    expect(find.text('同じ文面'), findsOneWidget);
    await t.tap(find.byKey(Key('unfold-${aiKey.substring(0, 12)}')));
    await t.pumpAndSettle();
    final sent = parseMarkdown(a.requests.values.single).meta;
    expect(
      (
        sent['operation'],
        sent['project_id'],
        sent['item_key'],
        sent['confirmed'],
      ),
      ('item-unfold', projectId, aiKey, true),
    );
    // 分けるを押すとダイアログを閉じ、保存したことを知らせる。
    expect(find.text('まとめた似た行'), findsNothing);
    expect(find.textContaining('を分ける依頼を保存しました'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('分ける依頼の反映を待っている行は、反映待ちと示して二重に送らない', (t) async {
    final a = MemoryUIAccess();
    await a.init();
    await sample(t, a, {
      ...withFolds(fixtureFiles()),
      'Input/$requestId.md': raw,
    });
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    await openNextRow(t, nextKey.substring(0, 12));
    await tapShown(t, find.byKey(Key('folds-${nextKey.substring(0, 12)}')));
    expect(find.text('分ける依頼をしました（反映待ち）'), findsOneWidget);
    expect(find.byKey(Key('unfold-${aiKey.substring(0, 12)}')), findsNothing);
    expect(
      find.byKey(Key('unfold-${sameKey.substring(0, 12)}')),
      findsOneWidget,
    );
  });

  testWidgets('分けるに対応していない本体では、まとめを示すだけにする', (t) async {
    final a = MemoryUIAccess();
    await a.init();
    await sample(
      t,
      a,
      withoutOperations(withFolds(fixtureFiles()), const ['item-unfold']),
    );
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    await openNextRow(t, nextKey.substring(0, 12));
    await tapShown(t, find.byKey(Key('folds-${nextKey.substring(0, 12)}')));
    expect(find.text('サンプルで検索できるか試す'), findsOneWidget);
    expect(find.byKey(Key('unfold-${aiKey.substring(0, 12)}')), findsNothing);
  });

  test('確認待ちの方針の候補は、代表の候補にまとめた候補を一覧に並べない', () {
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
    final before = review(files).pendingRows.length;
    final r = review({...files, indexPath: jsonEncode(index)});
    expect(r.warnings, isEmpty);
    expect(r.pendingRows.map((i) => i.id), isNot(contains(member)));
    expect(r.pendingRows, hasLength(before - 1));
    expect(r.policyMembers(r.byId(lead)!).map((i) => i.id), [member]);
    expect(r.policyLead(r.byId(member)!)?.id, lead);
    // まとめて決める一覧にも、まとめた候補は並べない（代表と一緒に決める）。
    expect(r.undecidedPolicies.map((i) => i.id), isNot(contains(member)));
    expect(r.undecidedPolicies.map((i) => i.id), contains(lead));
    // 代表とまとめた候補が両方を名乗る形の崩れた一覧は読まない。
    for (final item in index['items'] as List) {
      if (item['id'] == member) {
        item['folded'] = [
          {'id': lead, 'source': 'ai'},
        ];
      }
    }
    final broken = review({...files, indexPath: jsonEncode(index)});
    expect(broken.byId(member)?.status, isNot('pending'));
  });

  test('分ける依頼を固定参照の本体が受け付け、記録を残す', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      // 置き場とキーの形が合わない依頼は保存しない。
      for (final (scope, key) in [
        ('_policies', aiKey),
        (projectId, 'CAN-01MA620D6DX59WE0F9JSCZVGCT'),
        ('Bad Scope', aiKey),
      ]) {
        await expectLater(
          service.saveUnfold('81111111-2222-4333-8444-555555555556', scope, key),
          throwsFormatException,
        );
      }
      final saved = await service.saveUnfold(
        '81111111-2222-4333-8444-555555555555',
        projectId,
        aiKey,
      );
      final out = await protocol(
        access,
        saved.requestId,
        'assets/sample.json',
        'unfold',
      );
      final repo = HubRepository(fixture(out));
      final item = repo.intake.firstWhere((i) => i.id == saved.requestId);
      expect(item.state, 'accepted');
      expect(item.detail, '分けた行をMac miniが元の欄へ戻しました。');
      final record = out.entries.singleWhere(
        (e) => e.key.startsWith('90_system/unfolds/UNF-'),
      );
      expect(jsonDecode(record.value), containsPair('key', aiKey));

      // 方針の候補（候補ID）とプロジェクト未定の行も、固定参照の本体が受け付ける。
      for (final (n, scope, key, fixturePath) in [
        (6, '_policies', pendingPolicies(reviewFiles()).$1, 'assets/review.json'),
        (7, '_unassigned', sameKey, 'assets/sample.json'),
      ]) {
        final other = await service.saveUnfold(
          '81111111-2222-4333-8444-55555555555$n',
          scope,
          key,
        );
        final result = await protocol(access, other.requestId, fixturePath, 'unfold-$n');
        final ack = jsonDecode(result['90_system/intake/${other.requestId}.json']!) as Map;
        expect((ack['status'], (ack['result'] as Map)['scope']), ('accepted', scope));
      }
    } finally {
      await access.directory.delete(recursive: true);
    }
  });
}
