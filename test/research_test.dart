import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/ui/app.dart';
import 'capture_test.dart' show TempAccess, location;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show protocol, projectId;
import 'fixtures.dart';

const researchId = 'RSR-01M7AAAAAAAAAAAAAAAAAAAA00';
const researchPath = '90_system/research/$researchId.json';

/// 本体が書く形の、調べてまとめるの結果。
Map<String, Object?> researchRecord([Map<String, Object?> extra = const {}]) =>
    {
      'schema_version': 1,
      'id': researchId,
      'status': 'done',
      'question': 'バックアップの方式を調べて',
      'project': null,
      'use_records': true,
      'source': 'cli',
      'asked_at': '2026-11-20T00:00:00.000Z',
      'attempts': 1,
      'last_attempt_at': '2026-11-20T00:00:01.000Z',
      'finished_at': '2026-11-20T00:05:00.000Z',
      'title': 'バックアップの方式',
      'report': '## 要点\n- 外付けへ毎晩 [S1]\n- 世代管理が要る [W1]',
      'web_sources': [
        {'ref': 'W1', 'url': 'https://example.com/backup', 'title': '一般論'},
      ],
      'record_sources': [
        {
          'ref': 'S1',
          'input_id': inputId,
          'root_id': inputId,
          'occurred_at': '2026-09-14T00:00:00Z',
          'kind': 'work-summary',
          'cited': true,
        },
      ],
      'tools': ['web_search', 'web_fetch'],
      'tool_calls': 3,
      'model': 'anthropic/claude-opus-5-5',
      'cost_usd': 0.4,
      'error': null,
      'error_detail': null,
      ...extra,
    };

/// 本体の対応表で、調べてまとめるを有効・無効にする。
Map<String, String> withResearch(
  Map<String, String> files, {
  bool enabled = true,
  List<String> tools = const ['web_search', 'web_fetch'],
}) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['research'] = {
    'enabled': enabled,
    'max_question_chars': 500,
    'tools': tools,
  };
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

void main() {
  test('本体の対応表から、調べてまとめるの有効・上限・道具を読む', () {
    final on = HubRepository(fixture(withResearch(fixtureFiles())));
    expect(on.intakeFeatures.research, isTrue);
    expect(on.intakeFeatures.researchOff, isFalse);
    expect(on.intakeFeatures.researchTools, ['web_search', 'web_fetch']);
    final off = HubRepository(
      fixture(withResearch(fixtureFiles(), enabled: false)),
    );
    expect(off.intakeFeatures.research, isFalse);
    expect(off.intakeFeatures.researchOff, isTrue);
    // 既定の本体（設定で有効にしていない）は無効として読む。
    final plain = HubRepository(fixture());
    expect(plain.intakeFeatures.research, isFalse);
    expect(plain.intakeFeatures.researchOff, isTrue);
  });

  test('Dartの依頼を本体が受理して調べ、結果を依頼に結び付けて読む', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      const op = 'a1111111-2222-4333-8444-555555555555';
      await expectLater(
        service.saveResearch(op, '  ', null, true),
        throwsFormatException,
      );
      await expectLater(
        service.saveResearch(
          op,
          'あ' * (researchQuestionChars + 1),
          null,
          true,
        ),
        throwsFormatException,
      );
      final saved = await service.saveResearch(
        op,
        'Discordの通知の方式を調べて',
        projectId,
        false,
      );
      final raw = (await access.readRequest(location, saved.requestId))!;
      final request = parseMarkdown(raw);
      expect(request.meta['operation'], 'research');
      expect(request.meta['records'], false);
      final files = withResearch(fixtureFiles());
      final waiting = HubRepository(
        fixture({...files, 'Input/${saved.requestId}.md': raw}),
      );
      expect(waiting.researches.single.question, 'Discordの通知の方式を調べて');
      expect(waiting.researches.single.useRecords, isFalse);
      expect(waiting.researches.single.request?.state, 'waiting');
      expect(waiting.intake.single.title, '調べてまとめる: Discordの通知の方式を調べて');
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            'assets/sample.json',
            'research',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      final thread = synced.researches.single;
      expect(thread.request?.state, 'accepted');
      expect(thread.result?.status, 'done');
      expect(thread.result?.project, projectId);
      expect(thread.result?.useRecords, isFalse);
      expect(thread.result?.recordSources, isEmpty);
      expect(thread.request!.detail, researchStatusLabels['done']);
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  test('結果の記録の形式が合わなければ使わず、問題として示す。ほかから頼んだ結果も並べる', () {
    final ok = HubRepository(
      fixture({...fixtureFiles(), researchPath: jsonEncode(researchRecord())}),
    );
    expect(ok.warnings, isEmpty);
    final result = ok.researches.single.result!;
    expect(ok.researches.single.request, isNull);
    expect(result.webSources.single.url, 'https://example.com/backup');
    expect(result.recordSources.single.inputId, inputId);
    expect(result.webUsed, isTrue);
    for (final bad in <Map<String, Object?>>[
      {'status': 'answered'},
      {'use_records': 'yes'},
      {
        'web_sources': [
          {'ref': 'W1', 'url': 'javascript:alert(1)', 'title': 'x'},
        ],
      },
      {
        'record_sources': [
          {'ref': 'S1', 'input_id': 'IN-x', 'cited': true},
        ],
      },
      {'id': 'RSR-01M7AAAAAAAAAAAAAAAAAAAA01'},
    ]) {
      final broken = HubRepository(
        fixture({...fixtureFiles(), researchPath: jsonEncode(researchRecord(bad))}),
      );
      expect(broken.researches, isEmpty, reason: '$bad');
      expect(broken.problemPaths, contains(researchPath));
    }
    // 道具の記録がない結果は、Webを使ったか分からない。道具を使わなかった結果は、Webを調べていない。
    final unknown = HubRepository(
      fixture({
        ...fixtureFiles(),
        researchPath: jsonEncode(researchRecord({'tools': null})),
      }),
    );
    expect(unknown.researches.single.result!.webUsed, isNull);
    final none = HubRepository(
      fixture({
        ...fixtureFiles(),
        researchPath: jsonEncode(researchRecord({'tools': <String>[]})),
      }),
    );
    expect(none.researches.single.result!.webUsed, isFalse);
  });

  test('状態の表示は、調べられなかった理由と、本体で無効にしている間の調べ待ちを示す', () {
    final failed = ResearchResult(
      id: researchId,
      status: 'failed',
      question: 'q',
      askedAt: DateTime.utc(2026, 11, 20),
      error: 'tool-policy',
    );
    expect(researchStatus(failed), contains('許していない道具'));
    final pending = ResearchResult(
      id: researchId,
      status: 'pending',
      question: 'q',
      askedAt: DateTime.utc(2026, 11, 20),
    );
    expect(researchStatus(pending), '調べ待ち');
    expect(researchStatus(pending, researchOff: true), researchDisabledWaiting);
  });

  test('資料として保存する本文に、出典と参照した記録と依頼を添える', () {
    final repo = HubRepository(
      fixture({...fixtureFiles(), researchPath: jsonEncode(researchRecord())}),
    );
    final r = repo.researches.single.result!;
    final text = researchMemoText(r);
    expect(text, startsWith('## 要点'));
    expect(text, contains('## 出典\n- [W1] 一般論 <https://example.com/backup>'));
    expect(text, contains('## 使った記録\n- [S1] $inputId'));
    expect(text, contains('依頼: バックアップの方式を調べて'));
    expect(researchMemoMeta(r), {
      'capture_mode': 'research',
      'research_id': researchId,
    });
  });

  testWidgets('調べてまとめるで依頼を送り、届いた下書きを直して資料として保存できる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final files = withResearch({
      ...fixtureFiles(),
      researchPath: jsonEncode(researchRecord()),
    });
    access.current = fixture(files);
    final c = HubController(access, sampleLoader: () async => files);
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-research')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('research-title-0')), findsOneWidget);
    expect(find.textContaining('世代管理が要る'), findsOneWidget);
    expect(find.byKey(const Key('research-source-0-W1')), findsOneWidget);
    expect(find.byKey(const Key('research-record-0-S1')), findsOneWidget);

    // 記録を渡さない依頼を送る。
    await tester.enterText(
      find.byKey(const Key('research-question')),
      '通知の方式を調べて',
    );
    await tester.tap(find.byKey(const Key('research-use-records')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('research-send')));
    await tester.pumpAndSettle();
    final request = parseMarkdown(access.requests.values.single);
    expect(request.meta['operation'], 'research');
    expect(request.meta['records'], false);
    expect(request.meta.containsKey('project'), isFalse);
    expect(request.body, '通知の方式を調べて');

    // 下書きを資料として保存する。本文・資料の名前は下書きから入り、直してから保存できる。
    final save = find.byWidgetPredicate(
      (w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('research-save-'),
    );
    expect(save, findsOneWidget);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('research-seed')), findsOneWidget);
    final body = tester.widget<TextField>(find.byKey(const Key('memo-text')));
    expect(body.controller!.text, contains('## 出典'));
    final title = tester.widget<TextField>(
      find.byKey(const Key('capture-reference-title')),
    );
    expect(title.controller!.text, 'バックアップの方式');
    await tester.enterText(
      find.byKey(const Key('memo-text')),
      '${body.controller!.text}\n本人の追記',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('save-memo')));
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    final memo = access.requests.values
        .map(parseMarkdown)
        .firstWhere((r) => r.meta['operation'] == 'capture');
    expect(memo.meta['reference'], true);
    expect(memo.meta['reference_title'], 'バックアップの方式');
    expect(memo.meta['meta'], {
      'capture_mode': 'research',
      'research_id': researchId,
    });
    expect(memo.body, contains('本人の追記'));

    // 本体で無効にすると、依頼の欄を出さず、これまでの下書きは残す。
    access.current = fixture(withResearch(files, enabled: false));
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('research-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('research-question')), findsNothing);
  });
}
