import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/guided.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'capture_test.dart' show TempAccess, location, draft;

Future<void> check(CaptureDraft draft, {List<String>? researchQuestions}) async {
  final access = TempAccess();
  await access.init();
  try {
    final saved = await CaptureService(access, location).save(draft);
    final expected = File('${access.directory.path}/expected.json');
    await expected.writeAsString(
      jsonEncode({
        'text': draft.text,
        'operationId': draft.operationId,
        'project': draft.project,
        'meta': ?draft.meta,
        'happenedOn': ?draft.happenedOn,
        'research': ?draft.research,
        'researchQuestions': ?researchQuestions,
      }),
    );
    final result = await Process.run('node', [
      'scripts/check_protocol.mjs',
      access.request(location, saved.requestId).path,
      expected.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    await access.directory.delete(recursive: true);
  }
}

void main() {
  test('Dartの実保存REQを上流parseIntake/ingestが原文のまま重複なく受領', () async {
    await check(draft);
  });
  test('質問に答えてまとめるのメモを、metaを保ったまま上流が受領する', () async {
    final s = GuidedSession(
      id: '33333333-2222-4333-8444-555555555555',
      vault: 'vault',
      purpose: GuidedPurpose.sparring,
      project: draft.project,
      seed: '順番に迷う',
      contextLabel: 'project',
      startedAt: DateTime.utc(2026, 11, 7),
      steps: [
        GuidedStep(
          const GuidedQuestion(
            text: 'どちらを先に？',
            options: [GuidedOption('読取'), GuidedOption('画面')],
          ),
          const GuidedAnswer.free('読取から'),
        ),
      ],
    )..models.add('test-model');
    await check(
      CaptureDraft(
        operationId: '44444444-2222-4333-8444-555555555555',
        text: guidedBody('## 問い\n読取と画面のどちらを先にするか。', s),
        kind: 'memo',
        project: s.project,
        meta: guidedMeta(s),
      ),
    );
  });
  test('最初に「調べて:」の印を付けたメモは、調べ待ちの依頼にもなる。「調べない」を選ぶと、メモだけを受領する', () async {
    await check(
      CaptureDraft(
        operationId: '66666666-2222-4333-8444-555555555555',
        text: '調べて: 小さなUPSの選び方',
        project: draft.project,
      ),
      researchQuestions: ['小さなUPSの選び方'],
    );
    await check(
      CaptureDraft(
        operationId: '77777777-2222-4333-8444-555555555555',
        text: '調べて: 小さなUPSの選び方',
        project: draft.project,
        research: false,
      ),
      researchQuestions: [],
    );
  });
  test('出来事の日付を付けたメモを、本体が出来事の日付と記録日時を分けて受領する', () async {
    await check(
      CaptureDraft(
        operationId: '55555555-2222-4333-8444-555555555555',
        text: '昨日の打ち合わせで方針を決めた',
        project: draft.project,
        happenedOn: addScheduleDays(hubToday(), -1),
      ),
    );
  });
}
