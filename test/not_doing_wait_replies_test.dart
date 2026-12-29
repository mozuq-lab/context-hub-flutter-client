import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/look/buttons.dart' show HubLink;

import 'capture_test.dart' show TempAccess, location;
import 'fixtures.dart';
import 'milestones_revisits_test.dart' show ulidId, withoutOperations;
import 'nav_helpers.dart';
import 'project_outcome_test.dart' show accept;
import 'recurring_ask_preferences_test.dart' show openMore, withRepeat;
import 'unassigned_proposals_test.dart' show sample;
import 'unassigned_records_test.dart' show writeFixture;
import 'waiting_test.dart' show withWaiting;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

const projectPath = '10_projects/$projectId/project.md';

/// project.mdにやらないことを書く（本体が書く形の一覧。[raw]なら手で書いた値をそのまま）。
Map<String, String> withNotDoing(Map<String, String> files, Object notDoing) {
  final yaml = notDoing is String
      ? 'not_doing: ${jsonEncode(notDoing)}\n'
      : 'not_doing:\n${[for (final l in notDoing as List) '  - ${jsonEncode(l)}'].join('\n')}\n';
  return {
    ...files,
    projectPath: files[projectPath]!.replaceFirst(
      'status: active\n',
      'status: active\n$yaml',
    ),
  };
}

/// 項目一覧の[index]番目を「やらないと決めたこと」として外した形にする。
Map<String, String> withOutOfScope(
  Map<String, String> files,
  int index,
  String? line,
) {
  final path = '90_system/now-items/$projectId.json',
      items = jsonDecode(files[path]!) as Map<String, dynamic>,
      item = (items['items'] as List)[index] as Map<String, dynamic>;
  item['resolution'] = {
    'id': ulidId('RES', 1),
    'at': '2026-10-29T00:00:00.000Z',
    'source': 'context-hub-client',
    'action': 'exclude',
    'reason': 'out-of-scope',
    'not_doing_line': ?line,
  };
  return {...files, path: jsonEncode(items)};
}

const replyInput = 'IN-01M2DSFVSNCJSF7XKRPW29TM7M';

/// 本体が書く形の「返事が来たかも」の一覧を足す（項目一覧の[index]番目の連絡待ちに、[input]のメモ）。
Map<String, String> withReply(
  Map<String, String> files,
  int index, {
  String input = replyInput,
}) {
  final item =
      (jsonDecode(files['90_system/now-items/$projectId.json']!)
              as Map)['items'][index]
          as Map;
  return {
    ...files,
    waitRepliesPath: jsonEncode({
      'schema_version': 1,
      'generated_at': '2026-10-30T00:00:00.000Z',
      'max': 10,
      'replies': [
        {
          'project_id': projectId,
          'item_key': item['key'],
          'section': item['section'],
          'text': '${item['label']}${item['text']}',
          'since': '2026-10-20',
          'who': '山田さん',
          'input_id': input,
          'on': '2026-10-28',
          'excerpt': '山田さんから検索の件で返事があった',
        },
      ],
    }),
  };
}

void main() {
  group('やらないこと', () {
    test('project.mdのやらないことを本体と同じ規則で読み、外す理由「やらないと決めたこと」と当たった行を読む', () {
      final files = withNotDoing(fixtureFiles(), [
        '- iOS版は作らない',
        'iOS版は作らない',
        '有料プランは扱わない',
      ]);
      final repo = HubRepository(fixture(files));
      expect(repo.warnings, isEmpty);
      expect(repo.projects[projectId]!.notDoing, ['iOS版は作らない', '有料プランは扱わない']);
      expect(repo.intakeFeatures.notDoing, isTrue);
      expect(repo.intakeFeatures.outOfScopeExclusion, isTrue);
      // 文字列で書いても行ごとに読む。
      expect(
        HubRepository(fixture(withNotDoing(fixtureFiles(), 'iOS版\n\n- 英語版')))
            .projects[projectId]!
            .notDoing,
        ['iOS版', '英語版'],
      );
      // 対応前の本体は欄も理由も出さない。
      final old = Map<String, String>.from(files);
      final features = jsonDecode(old[intakeFeaturesPath]!) as Map
        ..remove('project_not_doing');
      old[intakeFeaturesPath] = jsonEncode(features);
      expect(HubRepository(fixture(old)).intakeFeatures.notDoing, isFalse);

      final excluded = HubRepository(
        fixture(withOutOfScope(files, 1, 'iOS版は作らない')),
      );
      expect(excluded.warnings, isEmpty);
      final item = excluded.projects[projectId]!.nowItems[1];
      expect(
        (item.exclusionReason, item.exclusionLine),
        ('out-of-scope', 'iOS版は作らない'),
      );
      expect(
        exclusionReasonText(item.exclusionReason, item.exclusionLine),
        'やらないと決めたこと「iOS版は作らない」',
      );
      // 行のない「やらないと決めたこと」は本体の規則に合わない一覧として扱う。
      expect(
        HubRepository(fixture(withOutOfScope(files, 1, null))).warnings,
        isNotEmpty,
      );
    });

    testWidgets('プロジェクトの画面にやらないことを出し、定義の画面で直して送る', (t) async {
      final files = withNotDoing(fixtureFiles(), ['iOS版は作らない']);
      final a = MemoryUIAccess();
      await a.init();
      await sample(t, a, files);
      await t.tap(find.byKey(const Key('project-context-hub')).first);
      await t.pumpAndSettle();
      expect(find.text('やらないこと（1件）'), findsOneWidget);
      await t.tap(find.text('やらないこと（1件）'));
      await t.pumpAndSettle();
      expect(find.text('・iOS版は作らない'), findsOneWidget);
      await t.tap(find.byKey(const Key('project-not-doing-edit')));
      await t.pumpAndSettle();
      final field = find.byKey(const Key('definition-not-doing'));
      expect(t.widget<TextField>(field).controller!.text, 'iOS版は作らない');
      // 上限を超えると送れない。
      await t.enterText(field, List.generate(6, (i) => '行$i').join('\n'));
      await t.pumpAndSettle();
      expect(find.text('やらないことは5件まで・1件100文字までにしてください。'), findsOneWidget);
      await t.enterText(field, 'iOS版は作らない\n- 有料プランは扱わない');
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('definition-submit')));
      await t.pumpAndSettle();
      expect(
        find.text('呼び名とキーワード・やらないことの変更を依頼しました。Mac miniで処理されると反映されます。'),
        findsNothing,
      );
      expect(
        find.text('呼び名・キーワード・やらないことの変更を依頼しました。Mac miniで処理されると反映されます。'),
        findsOneWidget,
      );
      final meta = parseMarkdown(a.requests.values.single).meta;
      expect(meta['operation'], 'project-definition');
      expect(meta['not_doing'], ['iOS版は作らない', '有料プランは扱わない']);
      expect(meta.containsKey('outcome'), isFalse);
      expect(t.takeException(), isNull);
    });

    testWidgets('やらないことの行を選んで「やらないと決めたこと」として外す', (t) async {
      final files = withNotDoing(fixtureFiles(), ['iOS版は作らない', '有料プランは扱わない']);
      final a = MemoryUIAccess();
      await a.init();
      await sample(t, a, files);
      await t.tap(find.byKey(const Key('project-context-hub')).last);
      await t.pumpAndSettle();
      final item = HubRepository(fixture(files))
          .projects[projectId]!
          .nowItems[1];
      final short = item.key.substring(0, 12);
      await openMore(t, short);
      await t.tap(find.byKey(Key('exclude-$short')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('exclude-reason-out-of-scope')));
      await t.pumpAndSettle();
      // 行を選ぶまでは送れない。
      FilledButton submit() =>
          t.widget<FilledButton>(find.byKey(const Key('exclude-submit')));
      expect(submit().onPressed, isNull);
      await t.tap(find.byKey(const Key('exclude-not-doing-1')));
      await t.pumpAndSettle();
      expect(submit().onPressed, isNotNull);
      await t.tap(find.byKey(const Key('exclude-submit')));
      await t.pumpAndSettle();
      final meta = parseMarkdown(a.requests.values.single).meta;
      expect(
        (
          meta['operation'],
          meta['action'],
          meta['reason'],
          meta['not_doing_line'],
        ),
        ('item-resolution', 'exclude', 'out-of-scope', '有料プランは扱わない'),
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('やらないことのないプロジェクトでは、外す理由に出さない', (t) async {
      final a = MemoryUIAccess();
      await a.init();
      final files = fixtureFiles();
      await sample(t, a, files);
      await t.tap(find.byKey(const Key('project-context-hub')).last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('project-not-doing')), findsNothing);
      final item = HubRepository(fixture(files))
          .projects[projectId]!
          .nowItems[1];
      final short = item.key.substring(0, 12);
      await openMore(t, short);
      await t.tap(find.byKey(Key('exclude-$short')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('exclude-reason-misread')), findsOneWidget);
      expect(
        find.byKey(const Key('exclude-reason-out-of-scope')),
        findsNothing,
      );
    });

    testWidgets('定義の変更が反映待ちの間は、「やらないと決めたこと」を選ばせず、送らない', (t) async {
      const requestId = 'REQ-0123456789abcdef0123456789abcdef';
      final pending = withNotDoing(fixtureFiles(), ['iOS版は作らない']);
      final def = HubRepository(fixture(pending)).projects[projectId]!;
      final raw =
          '---\n${jsonEncode({'schema_version': 1, 'request_id': requestId, 'operation': 'project-definition', 'source': 'context-hub-client', 'occurred_at': '2026-10-30T00:00:00.000Z', 'project_id': projectId, 'project_hash': def.definitionHash, 'title': def.title, 'aliases': def.aliases, 'keywords': def.keywords, 'not_doing': <String>[], 'confirmed': true})}\n---\n';
      final files = {...pending, 'Input/$requestId.md': raw};
      final repo = HubRepository(fixture(files));
      expect(repo.projectDefinitionRequestIdFor(projectId), requestId);
      final a = MemoryUIAccess();
      await a.init();
      await sample(t, a, files);
      await t.tap(find.byKey(const Key('project-context-hub')).last);
      await t.pumpAndSettle();
      final item = repo.projects[projectId]!.nowItems[1];
      final short = item.key.substring(0, 12);
      await openMore(t, short);
      await t.tap(find.byKey(Key('exclude-$short')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('exclude-reason-misread')), findsOneWidget);
      expect(
        find.byKey(const Key('exclude-reason-out-of-scope')),
        findsNothing,
      );
      expect(t.takeException(), isNull);
    });

    test('Dartのやらないことの依頼と「やらないと決めたこと」の報告を、固定参照の本体が受け付ける', () async {
      final access = TempAccess();
      await access.init();
      try {
        final service = CaptureService(access, location);
        final project = HubRepository(fixture()).projects[projectId]!;
        // 上限を超える一覧は保存しない。
        await expectLater(
          service.saveProjectDefinition(
            'b1111111-2222-4333-8444-555555555550',
            project,
            ProjectDefinitionDraft(
              title: project.title,
              aliases: project.aliases,
              keywords: project.keywords,
              notDoing: List.generate(6, (i) => '行$i'),
            ),
          ),
          throwsFormatException,
        );
        final saved = await service.saveProjectDefinition(
          'b1111111-2222-4333-8444-555555555551',
          project,
          ProjectDefinitionDraft(
            title: project.title,
            aliases: project.aliases,
            keywords: project.keywords,
            notDoing: ['- iOS版は作らない', '有料プランは扱わない'],
          ),
        );
        final (repo, _) = await accept(access, saved.requestId, fixtureFiles());
        final out = repo.snapshot.files;
        expect(repo.warnings, isEmpty);
        expect(
          repo.intake.firstWhere((i) => i.id == saved.requestId).state,
          'accepted',
        );
        expect(repo.projects[projectId]!.notDoing, ['iOS版は作らない', '有料プランは扱わない']);

        // やらないことを書いたプロジェクトの項目を、当たる行を添えて外す。
        final item = repo.projects[projectId]!.nowItems[1];
        await expectLater(
          service.saveItemResolution(
            'b1111111-2222-4333-8444-555555555552',
            projectId,
            item,
            'exclude',
            reason: 'out-of-scope',
          ),
          throwsFormatException,
        );
        final excluded = await service.saveItemResolution(
          'b1111111-2222-4333-8444-555555555553',
          projectId,
          item,
          'exclude',
          reason: 'out-of-scope',
          notDoingLine: 'iOS版は作らない',
        );
        final after = HubRepository(
          fixture(
            await protocol(
              access,
              excluded.requestId,
              await writeFixture(access, out),
              'out-of-scope',
            ),
          ),
        );
        expect(after.warnings, isEmpty);
        final status = after.intake.firstWhere(
          (i) => i.id == excluded.requestId,
        );
        expect(status.state, 'accepted');
        expect(status.title, startsWith('誤りとして外す（やらないと決めたこと「iOS版は作らない」）報告'));
        final now = after.projects[projectId]!.nowItems.firstWhere(
          (i) => i.key == item.key,
        );
        expect(
          (now.exclusionReason, now.exclusionLine),
          ('out-of-scope', 'iOS版は作らない'),
        );
      } finally {
        await access.directory.delete(recursive: true);
      }
    });
  });

  group('返事が来たかも', () {
    test('本体の一覧を読み、連絡待ちの項目にだけ出す。「違う」を依頼済みの候補と形の崩れた一覧は出さない', () {
      final files = withReply(withWaiting(fixtureFiles(), 0, who: '山田さん'), 0);
      final repo = HubRepository(fixture(files));
      expect(repo.warnings, isEmpty);
      expect(repo.intakeFeatures.waitReplies, isTrue);
      final item = repo.projects[projectId]!.nowItems[0];
      final reply = repo.waitReplyFor(projectId, item)!;
      expect(
        (reply.inputId, reply.on, reply.who),
        (replyInput, '2026-10-28', '山田さん'),
      );
      // 一覧を書いた後で頼んだ日を付け直した項目には出さない。
      final remarked = HubRepository(
        fixture(
          withReply(
            withWaiting(fixtureFiles(), 0, who: '山田さん', since: '2026-10-25'),
            0,
          ),
        ),
      );
      expect(
        remarked.waitReplyFor(
          projectId,
          remarked.projects[projectId]!.nowItems[0],
        ),
        isNull,
      );
      // 一覧を書いた後で連絡待ちを外した項目には出さない。
      final plain = HubRepository(fixture(withReply(fixtureFiles(), 0)));
      expect(
        plain.waitReplyFor(projectId, plain.projects[projectId]!.nowItems[0]),
        isNull,
      );

      const requestId = 'REQ-0123456789abcdef0123456789abcdef';
      final raw =
          '---\n${jsonEncode({'schema_version': 1, 'request_id': requestId, 'operation': 'item-wait-reply', 'source': 'context-hub-client', 'occurred_at': '2026-10-30T00:00:00.000Z', 'action': 'dismiss', 'project_id': projectId, 'item_key': item.key, 'input_id': replyInput, 'confirmed': true})}\n---\n';
      final waiting = HubRepository(
        fixture({...files, 'Input/$requestId.md': raw}),
      );
      expect(waiting.warnings, isEmpty);
      expect(
        waiting.waitReplyDismissRequestIdFor(projectId, item.key, replyInput),
        requestId,
      );
      expect(
        waiting.waitReplyFor(
          projectId,
          waiting.projects[projectId]!.nowItems[0],
        ),
        isNull,
      );
      expect(
        waiting.intake.firstWhere((i) => i.id == requestId).title,
        startsWith('「返事が来たかも」を違うとする: '),
      );

      final broken = HubRepository(
        fixture({
          ...files,
          waitRepliesPath: '{"schema_version":1,"max":10,"replies":[{}]}',
        }),
      );
      expect(broken.waitReplies, isEmpty);
      expect(broken.warnings, isNotEmpty);
      // 対応前の本体では一覧を読まない。
      final old = HubRepository(
        fixture(
          withoutOperations(files, const ['item-wait-reply'])
            ..update(intakeFeaturesPath, (v) {
              final f = jsonDecode(v) as Map..remove('wait_replies');
              return jsonEncode(f);
            }),
        ),
      );
      expect(old.waitReplies, isEmpty);
      expect(old.warnings, isEmpty);
    });

    testWidgets('次の一手の画面の先頭に「返事が来たかも」を出し、「違う」の依頼を保存する', (t) async {
      final files = withReply(withWaiting(fixtureFiles(), 0, who: '山田さん'), 0);
      final a = MemoryUIAccess();
      await a.init();
      await sample(t, a, files);
      await t.tap(find.byKey(const Key('nav-next')).last);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('next-wait-replies')), findsOneWidget);
      expect(find.byKey(const Key('next-waiting')), findsNothing);
      final item = HubRepository(fixture(files))
          .projects[projectId]!
          .nowItems[0];
      final short = item.key.substring(0, 12);
      // 行を押すと、右の欄に、もとになったメモと答え方が出る。
      await openNextRow(t, short);
      expect(find.text('「山田さんから検索の件で返事があった」'), findsOneWidget);
      expect(
        t.widget<HubLink>(find.byKey(Key('wait-reply-memo-$short'))).label,
        '10/28のメモを開く',
      );
      expect(find.byKey(Key('wait-reply-unwait-$short')), findsOneWidget);
      expect(find.byKey(Key('wait-reply-resolve-$short')), findsOneWidget);
      await t.tap(find.byKey(Key('wait-reply-dismiss-$short')));
      await t.pumpAndSettle();
      await t.tap(find.text('違う').last);
      await t.pumpAndSettle();
      final meta = parseMarkdown(a.requests.values.single).meta;
      expect(
        (
          meta['operation'],
          meta['action'],
          meta['project_id'],
          meta['item_key'],
          meta['input_id'],
        ),
        ('item-wait-reply', 'dismiss', projectId, item.key, replyInput),
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('根拠がAIの作業の記録なら、メモとは呼ばず、手元にない記録には開くリンクを出さない', (t) async {
      const memo = '00_inbox/2026-09-14_$replyInput.md';
      final files = withReply(withWaiting(fixtureFiles(), 0, who: '山田さん'), 0);
      final a = MemoryUIAccess();
      await a.init();
      final c = await sample(t, a, {
        ...files,
        memo: files[memo]!.replaceFirst(
          'origin: user-note',
          'origin: ai-self-report',
        ),
      });
      await t.tap(find.byKey(const Key('nav-next')).last);
      await t.pumpAndSettle();
      final short = HubRepository(fixture(files))
          .projects[projectId]!
          .nowItems[0]
          .key
          .substring(0, 12);
      final link = find.byKey(Key('wait-reply-memo-$short'));
      await openNextRow(t, short);
      expect(t.widget<HubLink>(link).label, 'AIの作業の記録を開く');
      a.current = fixture({...files}..remove(memo));
      await c.reload();
      await t.pumpAndSettle();
      expect(find.text('「山田さんから検索の件で返事があった」'), findsOneWidget);
      expect(link, findsNothing);
      expect(find.text('10/28のメモ'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('定例の連絡待ちでは「片付いた」で今の回を完了にする（定例は終わらせない）', (t) async {
      final files = withReply(
        withRepeat(withWaiting(fixtureFiles(), 0, who: '山田さん'), 0),
        0,
      );
      final a = MemoryUIAccess();
      await a.init();
      await sample(t, a, files);
      await t.tap(find.byKey(const Key('nav-next')).last);
      await t.pumpAndSettle();
      final item = HubRepository(fixture(files))
          .projects[projectId]!
          .nowItems[0];
      expect(item.repeating, isTrue);
      final short = item.key.substring(0, 12);
      await openNextRow(t, short);
      expect(find.text('片付いた（今回を完了）'), findsOneWidget);
      await t.ensureVisible(find.byKey(Key('wait-reply-resolve-$short')));
      await t.tap(find.byKey(Key('wait-reply-resolve-$short')));
      await t.pumpAndSettle();
      final meta = parseMarkdown(a.requests.values.single).meta;
      expect(
        (meta['operation'], meta['item_key']),
        ('item-occurrence', item.key),
      );
      expect(t.takeException(), isNull);
    });

    test('Dartの「違う」の依頼を固定参照の本体が受け付け、記録を残す', () async {
      final access = TempAccess();
      await access.init();
      try {
        final files = withWaiting(fixtureFiles(), 0, who: '山田さん');
        final item = HubRepository(fixture(files))
            .projects[projectId]!
            .nowItems[0];
        final service = CaptureService(access, location);
        // 連絡待ちでない項目には送らない。
        await expectLater(
          service.saveWaitReplyDismiss(
            'c1111111-2222-4333-8444-555555555550',
            projectId,
            HubRepository(fixture()).projects[projectId]!.nowItems[0],
            replyInput,
          ),
          throwsFormatException,
        );
        final saved = await service.saveWaitReplyDismiss(
          'c1111111-2222-4333-8444-555555555551',
          projectId,
          item,
          replyInput,
        );
        final out = await protocol(
          access,
          saved.requestId,
          await writeFixture(access, files),
          'wait-reply',
        );
        final repo = HubRepository(fixture(out));
        final status = repo.intake.firstWhere((i) => i.id == saved.requestId);
        expect(status.state, 'accepted');
        expect(status.detail, '「違う」をMac miniが反映しました。');
        // 受け付けた後も、同期した一覧にまだ候補が残っていれば反映待ちとして示し、候補は出さない。
        final stale = HubRepository(
          fixture({
            ...out,
            waitRepliesPath: withReply(files, 0)[waitRepliesPath]!,
          }),
        );
        expect(
          stale.intake.firstWhere((i) => i.id == saved.requestId).detail,
          'Mac miniが受け取り済み。「返事が来たかも」の一覧の同期を待っています。',
        );
        expect(
          stale.waitReplyFor(projectId, stale.projects[projectId]!.nowItems[0]),
          isNull,
        );
        final record = out.entries.singleWhere(
          (e) => e.key.startsWith('90_system/wait-reply-dismissals/WREP-'),
        );
        expect(jsonDecode(record.value), containsPair('input_id', replyInput));
      } finally {
        await access.directory.delete(recursive: true);
      }
    });
  });
}
