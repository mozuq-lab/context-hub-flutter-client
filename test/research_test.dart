import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'capture_test.dart' show TempAccess, location;
import 'nav_helpers.dart';
import 'next_access.dart' show SeedAccess, press;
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
      'report': '## 要点\n- 世代管理が要る [W1]\n\n## 本人の記録から\n\n- 外付けへ毎晩 [S1]',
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
      'records_error': null,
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
  bool fromMemos = false,
}) {
  final features =
      jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
  features['research'] = {
    'enabled': enabled,
    'max_question_chars': 500,
    'tools': tools,
    'from_memos': fromMemos,
    'app_memos': fromMemos,
  };
  return {...files, intakeFeaturesPath: jsonEncode(features)};
}

/// 外部で開いたURLを覚える。
class _OpeningAccess extends MemoryUIAccess {
  final opened = <String>[];
  @override
  Future<void> openExternal(String url) async => opened.add(url);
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

  test('メモから頼めるか（本体の設定と機能一覧）と、取り消しに対応しているかを読む', () {
    final on = HubRepository(
      fixture(withResearch(fixtureFiles(), fromMemos: true)),
    );
    expect(on.intakeFeatures.memoResearch, isTrue);
    expect(on.intakeFeatures.researchCancel, isTrue);
    // アプリで書いたメモを印で依頼にすると示していない本体（app_memosがない）では、from_memosがあっても頼めない。
    final older = withResearch(fixtureFiles(), fromMemos: true),
        olderFeatures =
            jsonDecode(older[intakeFeaturesPath]!) as Map<String, dynamic>;
    (olderFeatures['research'] as Map).remove('app_memos');
    expect(
      HubRepository(
        fixture({...older, intakeFeaturesPath: jsonEncode(olderFeatures)}),
      ).intakeFeatures.memoResearch,
      isFalse,
    );
    // メモからは頼まない設定・調べてまとめるが無効・capture_fieldsにresearchがない本体では、頼めない。
    expect(
      HubRepository(
        fixture(withResearch(fixtureFiles())),
      ).intakeFeatures.memoResearch,
      isFalse,
    );
    expect(
      HubRepository(
        fixture(withResearch(fixtureFiles(), enabled: false, fromMemos: true)),
      ).intakeFeatures.memoResearch,
      isFalse,
    );
    final files = withResearch(fixtureFiles(), fromMemos: true),
        features =
            jsonDecode(files[intakeFeaturesPath]!) as Map<String, dynamic>;
    features['capture_fields'] = [
      for (final f in features['capture_fields'] as List)
        if (f != 'research') f,
    ];
    expect(
      HubRepository(
        fixture({...files, intakeFeaturesPath: jsonEncode(features)}),
      ).intakeFeatures.memoResearch,
      isFalse,
    );
  });

  test('調べ待ちの取り消しの依頼を本体が受理し、調べずに閉じた結果を読む', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location);
      const op = 'a2222222-2222-4333-8444-555555555555';
      await expectLater(
        service.saveResearchCancel(op, 'RSR-x'),
        throwsFormatException,
      );
      final saved = await service.saveResearchCancel(op, researchId);
      final raw = (await access.readRequest(location, saved.requestId))!;
      final request = parseMarkdown(raw);
      expect(request.meta['operation'], 'research-cancel');
      expect(request.meta['research_id'], researchId);
      expect(request.meta['confirmed'], true);
      expect(request.body, '');
      final files = withResearch(fixtureFiles());
      final waiting = HubRepository(
        fixture({
          ...files,
          researchPath: jsonEncode(
            researchRecord({'status': 'pending', 'source': 'memo'}),
          ),
          'Input/${saved.requestId}.md': raw,
        }),
      );
      expect(waiting.researchCancels[researchId]?.state, 'waiting');
      expect(waiting.researches.single.result?.fromMemo, isTrue);
      final synced = HubRepository(
        fixture(
          await protocol(
            access,
            saved.requestId,
            'assets/sample.json',
            'research-cancel',
          ),
        ),
      );
      expect(synced.warnings, isEmpty);
      expect(synced.researchCancels[researchId]?.state, 'accepted');
      final result = synced.researches.single.result!;
      expect(result.error, 'cancelled');
      expect(researchStatus(result), researchFailureLabels['cancelled']);
    } finally {
      await access.directory.delete(recursive: true);
    }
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
        'web_sources': [
          {'ref': 'W1', 'url': 'https://user@example.com/', 'title': 'x'},
        ],
      },
      {
        'web_sources': [
          {'ref': 'S1', 'url': 'https://example.com/', 'title': 'x'},
        ],
      },
      {
        'record_sources': [
          {'ref': 'S1', 'input_id': 'IN-x', 'cited': true},
        ],
      },
      {
        'record_sources': [
          {'ref': 'W1', 'input_id': inputId, 'root_id': inputId, 'occurred_at': '2026-09-14T00:00:00Z', 'kind': 'memo', 'cited': true},
        ],
      },
      {
        'record_sources': [
          {'ref': 'S1', 'input_id': inputId, 'cited': true},
        ],
      },
      {'title': 'あ' * (researchTitleChars + 1)},
      {'question': 'あ' * (researchQuestionChars + 1)},
      {'records_error': 'oops'},
      {'error': 'oops'},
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
    // 記録との突き合わせができなかった理由を読む。
    final merge = HubRepository(
      fixture({
        ...fixtureFiles(),
        researchPath: jsonEncode(researchRecord({'records_error': 'timeout'})),
      }),
    );
    expect(merge.researches.single.result!.recordsError, 'timeout');
    // 調べる前に取り消した依頼の記録も読み、注意を残さない（注意があると、期日の通知を止めるため）。
    final cancelled = HubRepository(
      fixture({
        ...fixtureFiles(),
        researchPath: jsonEncode(
          researchRecord({
            'status': 'failed',
            'error': 'cancelled',
            'title': '',
            'report': '',
            'web_sources': <Object>[],
            'record_sources': <Object>[],
          }),
        ),
      }),
    );
    expect(cancelled.warnings, isEmpty);
    expect(
      researchStatus(cancelled.researches.single.result!),
      '調べる前に取り消しました',
    );
    expect(isWebUrl('https://example.com/a b'), isFalse);
    expect(isWebUrl('https://a@example.com/'), isFalse);
    expect(isWebUrl('https://example.com/a'), isTrue);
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
    expect(researchMemo(r).clipped, isFalse);
    expect(text, contains('## 出典\n- [W1] 一般論 <https://example.com/backup>'));
    expect(text, contains('## 使った記録\n- [S1] $inputId'));
    expect(text, contains('依頼: バックアップの方式を調べて'));
    expect(researchMemoMeta(r), {
      'capture_mode': 'research',
      'research_id': researchId,
    });
    // 上限を超えるときは、出典・使った記録・依頼を残して下書きの後ろを切る。
    final long = HubRepository(
      fixture({
        ...fixtureFiles(),
        researchPath: jsonEncode(researchRecord({'report': '😀' * 7000})),
      }),
    ).researches.single.result!;
    final memo = researchMemo(long);
    expect(memo.clipped, isTrue);
    expect(memo.text.length, lessThanOrEqualTo(researchMemoMaxChars));
    expect(memo.text, contains('ここから後ろを切りました'));
    expect(memo.text, contains('## 出典\n- [W1] 一般論 <https://example.com/backup>'));
    expect(memo.text, contains('## 使った記録\n- [S1] $inputId'));
    expect(memo.text, endsWith('依頼: バックアップの方式を調べて）'));
    expect(
      RegExp(r'[\uD800-\uDBFF](?![\uDC00-\uDFFF])').hasMatch(memo.text),
      isFalse,
    );
  });

  test('調べ始めた回数が分からないときは、未着手として取り消せる扱いにしない', () {
    for (final count in [null, '0', -1]) {
      final record = researchRecord({'status': 'pending', 'attempts': count});
      if (count == null) record.remove('attempts');
      final repo = HubRepository(
        fixture({...fixtureFiles(), researchPath: jsonEncode(record)}),
      );
      expect(repo.researches.single.result!.cancellable, isFalse);
    }
  });

  testWidgets('調べてまとめるで依頼を送り、届いた下書きを直して資料として保存できる', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = _OpeningAccess();
    await access.init();
    final files = withResearch({
      ...fixtureFiles(),
      researchPath: jsonEncode(
        researchRecord({
          'report':
              '## 要点\n- 世代管理が要る [W1]\n- [公式](https://example.com/hidden)\n\n## 本人の記録から\n\n- 外付けへ毎晩 [S1]',
        }),
      ),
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
    await openPage(tester, 'research');
    // 届いた下書きは、「AIに聞いたこと」の行を押して読む。
    await openAsked(tester, 'バックアップの方式を調べて');
    expect(find.byKey(const Key('research-title')), findsOneWidget);
    expect(find.textContaining('世代管理が要る'), findsOneWidget);
    expect(find.byKey(const Key('research-source-W1')), findsOneWidget);
    expect(find.byKey(const Key('research-record-S1')), findsOneWidget);
    // 本文のリンクは開かない。出典は一覧から押したときだけ開く。
    expect(access.opened, isEmpty);
    await tapShown(tester, find.text('公式'));
    expect(access.opened, isEmpty);
    await tapShown(tester, find.byKey(const Key('research-source-W1')));
    expect(access.opened, ['https://example.com/backup']);

    // 記録を渡さない依頼を送る。
    await tester.enterText(
      find.byKey(const Key('research-question')),
      '通知の方式を調べて',
    );
    await tapShown(tester, find.byKey(const Key('research-use-records')));
    await tapShown(tester, find.byKey(const Key('research-send')));
    final request = parseMarkdown(access.requests.values.single);
    expect(request.meta['operation'], 'research');
    expect(request.meta['records'], false);
    expect(request.meta.containsKey('project'), isFalse);
    expect(request.body, '通知の方式を調べて');

    // 下書きを資料として保存する。本文・資料の名前は下書きから入り、直してから保存できる。
    final save = find.byKey(const Key('research-save'));
    expect(save, findsOneWidget);
    // 送ったときの知らせがボタンに重ならないよう閉じる。
    tester
        .firstState<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .clearSnackBars();
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('research-seed')), findsOneWidget);
    // 資料として保存することは、書く欄の下の札で示す。名前は「ほか」で直せる。
    expect(find.text('資料: バックアップの方式'), findsOneWidget);
    await openWriteMore(tester);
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
    // Mac miniに届くまでは、保存済み（反映待ち）と示す。
    final memoId = access.requests.entries
        .firstWhere((e) => parseMarkdown(e.value).meta['operation'] == 'capture')
        .key;
    access.current = fixture({
      ...files,
      'Input/$memoId.md': access.requests[memoId]!,
    });
    await c.reload();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('research-save-pending')), findsOneWidget);
    expect(find.text('もう一度保存する'), findsOneWidget);

    // 本体で無効にすると、依頼の欄を出さず、これまでの下書きは残す。
    access.current = fixture(withResearch(files, enabled: false));
    await c.reload();
    await tester.pumpAndSettle();
    await openPage(tester, 'research');
    expect(find.byKey(const Key('research-unavailable')), findsOneWidget);
    expect(find.byKey(const Key('research-question')), findsNothing);
    await openAsked(tester, 'バックアップの方式を調べて');
    expect(find.byKey(const Key('research-title')), findsOneWidget);
  });

  testWidgets('書きかけを残さない設定で、保存できずに開き直してから破棄しても、資料として保存する', (t) async {
    t.view.physicalSize = const Size(1280, 2000);
    t.view.devicePixelRatio = 1;
    final access = SeedAccess(
          withResearch({
            ...fixtureFiles(),
            researchPath: jsonEncode(researchRecord()),
          }),
        ),
        c = HubController(access, sampleLoader: () async => access.files);
    addTearDown(() {
      c.dispose();
      t.view.reset();
    });
    await t.pumpWidget(ContextHubApp(controller: c));
    await t.pumpAndSettle();
    await c.activate(const VaultLocation('vault', 'テスト'));
    await c.drafts.setEnabled(false);
    await t.pumpAndSettle();
    await openPage(t, 'research');
    await openAsked(t, 'バックアップの方式を調べて');
    await press(t, find.byKey(const Key('research-save')));
    access.full = true;
    await press(t, find.byKey(const Key('save-memo')));
    await closeWrite(t);
    access.full = false;
    await press(t, find.byKey(const Key('research-save')));
    await press(t, find.byKey(const Key('confirm-same')));
    await press(t, find.byKey(const Key('discard-unsaved')));
    await press(t, find.byKey(const Key('save-memo')));
    final memo = parseMarkdown(access.requests.values.single);
    expect(memo.body, contains('依頼: バックアップの方式を調べて'));
    expect(memo.meta['reference'], isTrue);
    expect(memo.meta['reference_title'], 'バックアップの方式');
  });

  testWidgets('資料に対応しない本体では、普通のメモとして保存すると示す', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    final access = MemoryUIAccess();
    await access.init();
    final base = withResearch({
      ...fixtureFiles(),
      researchPath: jsonEncode(researchRecord()),
    });
    final features =
        jsonDecode(base[intakeFeaturesPath]!) as Map<String, dynamic>;
    features['capture_fields'] = [
      for (final f in features['capture_fields'] as List)
        if (f != 'reference' && f != 'reference_title') f,
    ];
    final files = {...base, intakeFeaturesPath: jsonEncode(features)};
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
    await openPage(tester, 'research');
    await openAsked(tester, 'バックアップの方式を調べて');
    await tapShown(tester, find.byKey(const Key('research-save')));
    expect(find.textContaining('普通のメモとして保存します'), findsOneWidget);
    expect(find.textContaining('「資料」に並べます'), findsNothing);
    expect(find.byKey(const Key('capture-reference-title')), findsNothing);
  });
}
