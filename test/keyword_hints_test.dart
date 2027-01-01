import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart' show digest;
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'milestones_revisits_test.dart' show ulidId, withoutOperations;
import 'unassigned_proposals_test.dart' show sample;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

const hintsPath = '90_system/project-keyword-hints.json';

/// 本体が書く形のキーワードの候補の一覧と、「候補にしない」に対応した本体の機能一覧を足す。
Map<String, String> withHints(
  Map<String, String> files,
  List<(String, int, int)> hints, {
  bool dismiss = true,
}) {
  final features = jsonDecode(files[intakeFeaturesPath]!) as Map;
  final operations = [...features['operations'] as List];
  if (dismiss && !operations.contains('keyword-hint-dismiss')) {
    operations.add('keyword-hint-dismiss');
  }
  features['operations'] = operations;
  return {
    ...(dismiss
        ? files
        : withoutOperations(files, const ['keyword-hint-dismiss'])),
    if (dismiss) intakeFeaturesPath: jsonEncode(features),
    hintsPath: jsonEncode({
      'schema_version': 1,
      'generated_at': '2026-12-18T00:00:00.000Z',
      'window_days': 90,
      'min_memos': 3,
      'projects': [
        {
          'project_id': projectId,
          'title': 'AI Context Hub',
          'hintless': 5,
          'hints': [
            for (final (i, (term, memos, others)) in hints.indexed)
              {
                'term': term,
                'memos': memos,
                'others': others,
                'input_ids': [
                  for (var n = 0; n < memos; n++) ulidId('IN', i * 10 + n + 1),
                ],
              },
          ],
        },
      ],
    }),
  };
}

void main() {
  test('候補の一覧を読み、定義に既にある語と「候補にしない」を依頼済みの語は出さない。形の崩れた一覧は問題として示す', () {
    final files = withHints(fixtureFiles(), [
      ('Syncthing', 4, 0),
      ('ｈｕｂ', 3, 0), // 別名「Hub」と同じ語（全角・小文字の違い）。
      ('受付', 3, 1),
      ('a' * 101, 3, 0), // 送れない長さの語は出さない。
    ]);
    final repo = HubRepository(fixture(files));
    expect(repo.warnings, isEmpty);
    expect(repo.intakeFeatures.keywordHints, isTrue);
    final project = repo.projects[projectId]!;
    expect(repo.keywordHintsFor(project).map((h) => h.term), [
      'Syncthing',
      '受付',
    ]);
    expect(repo.keywordHints!.projects[projectId]!.hintless, 5);

    // 「候補にしない」の依頼が届いていれば、その語は出さない（反映待ち）。
    const requestId = 'REQ-0123456789abcdef0123456789abcdef';
    final raw =
        '---\n${jsonEncode({'schema_version': 1, 'request_id': requestId, 'operation': 'keyword-hint-dismiss', 'source': 'context-hub-client', 'occurred_at': '2026-12-18T00:00:00.000Z', 'project_id': projectId, 'term': 'syncthing', 'confirmed': true})}\n---\n';
    final waiting = HubRepository(
      fixture({...files, 'Input/$requestId.md': raw}),
    );
    expect(waiting.warnings, isEmpty);
    expect(
      waiting.keywordHintDismissRequestIdFor(projectId, 'Syncthing'),
      requestId,
    );
    expect(
      waiting.keywordHintsFor(waiting.projects[projectId]!).map((h) => h.term),
      ['受付'],
    );
    expect(
      waiting.intake.firstWhere((i) => i.id == requestId).title,
      'キーワードの候補にしない: syncthing（AI Context Hub）',
    );
    // 受け付けた後も、候補の一覧からその語が消えるまでは反映待ち。消えたら反映済み。
    Map<String, String> accepted(Map<String, String> base) => {
      ...base,
      'Input/$requestId.md': raw,
      '90_system/intake/$requestId.json': jsonEncode({
        'schema_version': 1,
        'request_id': requestId,
        'request_hash': digest(raw),
        'path': 'Input/$requestId.md',
        'operation': 'keyword-hint-dismiss',
        'status': 'accepted',
        'received_at': '2026-12-18T00:00:00.000Z',
        'result': {
          'projectId': projectId,
          'term': 'syncthing',
          'dismissalId': ulidId('KHD', 1),
          'deduped': false,
        },
      }),
    };
    final received = HubRepository(fixture(accepted(files)));
    expect(received.warnings, isEmpty);
    expect(
      received.keywordHintDismissRequestIdFor(projectId, 'Syncthing'),
      requestId,
    );
    final reflected = HubRepository(
      fixture(accepted(withHints(fixtureFiles(), [('受付', 3, 1)]))),
    );
    expect(
      reflected.keywordHintDismissRequestIdFor(projectId, 'Syncthing'),
      isNull,
    );
    expect(
      reflected.intake.firstWhere((i) => i.id == requestId).detail,
      '「候補にしない」をMac miniが反映しました。',
    );

    // 形の崩れた一覧は使わず、問題として示す。
    final broken = HubRepository(
      fixture({...files, hintsPath: '{"schema_version":1,"projects":[{}]}'}),
    );
    expect(broken.keywordHints, isNull);
    expect(broken.warnings, isNotEmpty);
    // 一覧のない（対応前の）本体では何も出さない。
    expect(
      HubRepository(fixture())
          .keywordHintsFor(HubRepository(fixture()).projects[projectId]!),
      isEmpty,
    );
  });

  testWidgets('プロジェクトの画面の候補から「呼び名とキーワード」を開き、加えるは欄に足し、候補にしないは依頼を保存する', (
    t,
  ) async {
    final files = withHints(fixtureFiles(), [
      ('Syncthing', 4, 0),
      ('受付', 3, 1),
    ]);
    final a = MemoryUIAccess();
    await a.init();
    await sample(t, a, files);
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    await openProjectMore(t);
    expect(find.text('キーワードの候補が2件あります'), findsOneWidget);
    expect(find.text('Syncthing・受付'), findsOneWidget);
    await tapShown(t, find.byKey(const Key('project-keyword-hints')));
    expect(find.text('キーワードの候補'), findsOneWidget);
    expect(find.text('Syncthing（メモ4件）'), findsOneWidget);
    expect(find.text('受付（メモ3件・ほかのプロジェクト1件）'), findsOneWidget);

    // 加えるはキーワードの欄に足すだけ（送るのは「変更を依頼」のとき）。足した語は候補から消える。
    await t.tap(find.byKey(const Key('keyword-hint-add-syncthing')));
    await t.pumpAndSettle();
    expect(
      t
          .widget<TextField>(find.byKey(const Key('definition-keywords')))
          .controller!
          .text,
      '再開\nコンテキスト\nSyncthing',
    );
    expect(find.byKey(const Key('keyword-hint-syncthing')), findsNothing);
    expect(a.requests, isEmpty);

    // 候補にしないは、その場で依頼を保存する。
    await t.tap(find.byKey(const Key('keyword-hint-dismiss-受付')));
    await t.pumpAndSettle();
    final sent = parseMarkdown(a.requests.values.single).meta;
    expect(
      (sent['operation'], sent['project_id'], sent['term'], sent['confirmed']),
      ('keyword-hint-dismiss', projectId, '受付', true),
    );
    expect(find.byKey(const Key('keyword-hint-受付')), findsNothing);
    expect(find.text('キーワードの候補'), findsNothing);

    // 定義の変更として加えた語を送る。
    await t.tap(find.byKey(const Key('definition-submit')));
    await t.pumpAndSettle();
    final definition = a.requests.values
        .map((r) => parseMarkdown(r).meta)
        .firstWhere((m) => m['operation'] == 'project-definition');
    expect(definition['keywords'], ['再開', 'コンテキスト', 'Syncthing']);
    expect(t.takeException(), isNull);
  });

  testWidgets('定義の画面は、押した文の欄まで送った所から開く', (t) async {
    final files = withHints(fixtureFiles(), [('Syncthing', 4, 0)]);
    final a = MemoryUIAccess();
    await a.init();
    await sample(t, a, files, size: const Size(390, 700));
    await openDirect(t, 'project:$projectId');
    await tapShown(t, find.byKey(const Key('project-outcome-empty')));
    // 書く欄に止まっているので、そのまま書ける。
    final outcome = find.byKey(const Key('definition-outcome'));
    expect(outcome.hitTestable(), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus!.context!
          .findAncestorWidgetOfExactType<TextField>()!
          .key,
      const Key('definition-outcome'),
    );
    await t.tap(find.byKey(const Key('dialog-close')));
    await t.pumpAndSettle();
    await openProjectMore(t);
    await tapShown(t, find.byKey(const Key('project-keyword-hints')));
    expect(find.text('キーワードの候補').hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('keyword-hint-add-syncthing')).hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('「候補にしない」に対応していない本体では、加えるだけを出す', (t) async {
    final files = withHints(fixtureFiles(), [
      ('Syncthing', 4, 0),
    ], dismiss: false);
    final a = MemoryUIAccess();
    await a.init();
    await sample(t, a, files);
    await t.tap(find.byKey(const Key('project-context-hub')).first);
    await t.pumpAndSettle();
    await openProjectMore(t);
    await tapShown(t, find.byKey(const Key('project-keyword-hints')));
    expect(find.byKey(const Key('keyword-hint-add-syncthing')), findsOneWidget);
    expect(
      find.byKey(const Key('keyword-hint-dismiss-syncthing')),
      findsNothing,
    );
  });

  test('「候補にしない」の依頼を固定参照の本体が受け付け、記録を残す', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      // 前後に空白のある語・空の語は保存しない（本体が断る形）。
      for (final term in [' Syncthing', '']) {
        await expectLater(
          service.saveKeywordHintDismiss(
            '81111111-2222-4333-8444-555555555556',
            projectId,
            term,
          ),
          throwsFormatException,
        );
      }
      final saved = await service.saveKeywordHintDismiss(
        '81111111-2222-4333-8444-555555555555',
        projectId,
        'Syncthing',
      );
      final out = await protocol(
        access,
        saved.requestId,
        'assets/sample.json',
        'keyword-hint',
      );
      final repo = HubRepository(fixture(out));
      final item = repo.intake.firstWhere((i) => i.id == saved.requestId);
      expect(item.state, 'accepted');
      expect(item.detail, '「候補にしない」をMac miniが反映しました。');
      expect(
        repo.keywordHintDismissRequestIdFor(projectId, 'Syncthing'),
        isNull,
      );
      final record = out.entries.singleWhere(
        (e) => e.key.startsWith('90_system/keyword-hint-dismissals/KHD-'),
      );
      expect(jsonDecode(record.value), containsPair('term', 'Syncthing'));
      // 本体は候補の一覧も書く（候補がなくても空の一覧）。
      expect(repo.keywordHints?.projects, isEmpty);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });
}
