import 'dart:async';
import 'dart:convert';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/intake_features.dart';
import 'package:context_hub_client/core/memo_splits.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/draft_store.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';
import 'package:context_hub_client/ui/markdown_view.dart';
import 'package:context_hub_client/ui/record_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'capture_test.dart' show TempAccess, location;
import 'decisions_test.dart' show request, syncRequests, write;
import 'fixtures.dart';
import 'item_options_test.dart' show open, refused;
import 'nav_helpers.dart';
import 'next_access.dart' show noticeText;
import 'widget_test.dart' show MemoryUIAccess;
import 'work_records_test.dart' show projectId, protocol;

/// 1つのメモに混ざった話を、話ごとに分ける。
const memoId = 'IN-01M7SP00000000000000000001',
    other = 'IN-01M7SP00000000000000000002',
    partA = 'IN-01M7SP00000000000000000003',
    partB = 'IN-01M7SP00000000000000000004';
String mspId(int n) => 'MSP-01M7${'$n'.padLeft(22, '0')}';
const body = '植え替えの土を買う\n\n見積もりの返事を書く\n- 金額\n- 納期\n\n今日は暑かった';

String memo(String id, String text, {Map<String, Object?> extra = const {}}) =>
    '---\n${['schema_version: 1', 'id: $id', 'kind: memo', 'source: test', 'source_event_id: $id', "occurred_at: '2026-11-01T00:00:00Z'", "received_at: '2026-11-01T00:00:01Z'", 'origin: user-note', for (final e in extra.entries) '${e.key}: ${jsonEncode(e.value)}'].join('\n')}\n---\n$text\n';

Map<String, String> withMemo({
  String text = body,
  List<Map<String, Object?>> records = const [],
  List<Map<String, Object?>> mixed = const [],
  bool parts = false,
}) => {
  ...fixtureFiles(),
  '00_inbox/2026-11-01_$memoId.md': memo(memoId, text),
  if (parts) ...{
    '00_inbox/2026-11-01_$partA.md': memo(
      partA,
      '植え替えの土を買う',
      extra: {
        'project': projectId,
        'split_from': {
          'input_id': memoId,
          'text_input_id': memoId,
          'start': 0,
          'end': 9,
        },
      },
    ),
    '00_inbox/2026-11-01_$partB.md': memo(
      partB,
      '見積もりの返事を書く\n- 金額\n- 納期',
      extra: {
        'split_from': {
          'input_id': memoId,
          'text_input_id': memoId,
          'start': 11,
          'end': 31,
        },
      },
    ),
  },
  for (final (i, r) in records.indexed)
    '90_system/memo-splits/${mspId(i + 1)}.json': jsonEncode({
      'schema_version': 1,
      'id': mspId(i + 1),
      'input_id': memoId,
      'source': 'test',
      'created_at': '2026-11-02T00:00:00Z',
      ...r,
    }),
  mixedMemosPath: jsonEncode({
    'schema_version': 1,
    'total': mixed.length,
    'memos': mixed,
  }),
};

final splitRecord = {
  'action': 'split',
  'text_input_id': memoId,
  'text_hash': digest(body),
  'parts': [
    {'input_id': partA, 'project_id': projectId, 'start': 0, 'end': 9},
    {'input_id': partB, 'start': 11, 'end': 31},
  ],
};
final undoRecord = {'action': 'undo', 'split_id': mspId(1)};
final mixedRow = {
  'input_id': memoId,
  'text_input_id': memoId,
  'occurred_at': '2026-11-01T00:00:00Z',
  'path': '00_inbox/2026-11-01_$memoId.md',
  'text': '植え替えの土を買う 見積もりの返事を書く',
  'projects': [projectId, 'garden'],
};

/// [broken]番目の依頼だけ、書けたかを確かめられない（`unknown`）か、書けない（`missing`）。
class FlakyAccess extends MemoryUIAccess {
  FlakyAccess(this.broken, {required this.missing});
  final int broken;
  final bool missing;
  bool recovered = false;
  String? brokenId;
  int count = 0;
  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (++count == broken) {
      brokenId = id;
      if (missing) throw StateError('書込不可');
    }
    await super.writeRequest(l, id, raw);
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async {
    if (id == brokenId && !missing && !recovered) throw StateError('読取不可');
    return super.readRequest(l, id);
  }
}

/// 3つの話に分け、2つめだけプロジェクトを選んで送る。
Future<void> sendThree(WidgetTester tester) async {
  await openWrite(tester);
  await tester.enterText(find.byKey(const Key('memo-text')), 'あ\n\nい\n\nう');
  await openWriteMore(tester);
  await tapShown(tester, find.byKey(const Key('memo-split-send')));
  for (final (i, name) in [
    (0, 'プロジェクト未定（AIが関連を推定）'),
    (1, null),
    (2, 'プロジェクト未定（AIが関連を推定）'),
  ]) {
    if (name == null) continue;
    await tester.tap(find.byKey(Key('memo-split-target-$i')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byKey(const Key('memo-split-submit')));
  await tester.pumpAndSettle();
}

String memoText(WidgetTester tester) =>
    tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('memo-text')),
            matching: find.byType(EditableText),
          ),
        )
        .controller
        .text;

Future<(HubController, MemoryUIAccess)> pump(
  WidgetTester tester,
  Map<String, String> files, {
  String page = 'home',
  MemoryUIAccess? using,
}) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final access = (using ?? MemoryUIAccess())..current = fixture(files);
  await access.init();
  final c = HubController(access, sampleLoader: () async => files);
  addTearDown(c.dispose);
  await tester.pumpWidget(ContextHubApp(controller: c));
  await c.useSample();
  c.openPage(page);
  await tester.pumpAndSettle();
  return (c, access);
}

Future<void> openMemo(WidgetTester tester, HubController c, String id) async {
  final record = c.repository!.inputRecord(id)!;
  unawaited(
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(
      MaterialPageRoute<void>(
        builder: (_) => RecordView(controller: c, record: record),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('分けている間は元のメモを数えず、やめると戻して分けたメモを数えない', () {
    HubRepository repo(List<Map<String, Object?>> records) =>
        HubRepository(fixture(withMemo(records: records, parts: true)));
    Set<String> recent(HubRepository r) => {
      for (final x in r.recent)
        if ([memoId, partA, partB].contains(x.sourceId)) x.sourceId,
    };
    final split = repo([splitRecord]);
    expect(split.warnings, isEmpty);
    expect(recent(split), {partA, partB});
    expect(split.dayView('2026-11-01').inputs.map((i) => i.root.sourceId), [
      partA,
      partB,
    ]);
    // 元のメモは開けるまま。検索では、分けなかった部分だけに当たるときに出す。
    expect(split.correctionChainOf(split.inputRecord(memoId)!.id), isNotNull);
    expect([for (final r in split.search('見積もり')) r.sourceId], [partB]);
    expect([for (final r in split.search('今日は暑かった')) r.sourceId], [memoId]);
    final undone = repo([splitRecord, undoRecord]);
    expect(recent(undone), {memoId});
    expect(undone.memoSplits.kept, {memoId});
    expect([for (final r in undone.search('見積もり')) r.sourceId], [memoId]);
    // 記録だけが届いて分けたメモが届いていないときは、その話がどこにも出ないことを示す。
    expect(
      HubRepository(fixture(withMemo(records: [splitRecord]))).warnings.single,
      contains('2件の原文がまだ届いていません'),
    );
    // 分けたメモだけが届いて記録がまだ届いていない間も、二重に数えない。
    expect(recent(repo([])), {memoId});
  });

  test('分け方は、範囲・上限・秘密らしい文字列の途中を本体と同じように確かめる', () {
    final blocks = memoBlocks(body);
    expect(blocks.map((b) => b.joined), [false, false, true, true, false]);
    MemoSplitPart part(int from, int to) =>
        (start: blocks[from].start, end: blocks[to].end, project: null);
    expect(memoSplitProblem(body, [part(0, 0), part(1, 3)], max: 6), isNull);
    expect(memoSplitProblem(body, [part(0, 0)], max: 6), isNull);
    expect(memoSplitProblem(body, [], max: 6), contains('選んでください'));
    expect(memoSplitProblem(body, [part(0, 4)], max: 6), contains('全部が1つの話'));
    expect(
      memoSplitProblem(body, [part(0, 0)], max: 6, compose: true),
      contains('全部が1つの話'),
    );
    expect(
      memoSplitProblem(body, [for (var i = 0; i < 5; i++) part(i, i)], max: 4),
      contains('4つまで'),
    );
    const key =
        '-----BEGIN PRIVATE KEY-----\nabc\n\ndef\n-----END PRIVATE KEY-----';
    final cut = memoBlocks(key);
    expect(cut.length, 2);
    expect(
      memoSplitProblem(key, [
        for (final b in cut) (start: b.start, end: b.end, project: null),
      ], max: 6),
      memoSplitMessages['secret'],
    );
  });

  test('対応前の本体・分けたメモ・反映待ちには、依頼を送らない', () async {
    final files = withMemo(records: [splitRecord], parts: true);
    final features = jsonDecode(files[intakeFeaturesPath]!) as Map
      ..remove('memo_split');
    final (old, oldAccess) = await open({
      ...withMemo(),
      intakeFeaturesPath: jsonEncode(features),
    });
    expect(
      old.repository!.splittableMemo(old.repository!.inputRecord(memoId)!.id),
      isNull,
    );
    await refused(
      () => old.requestMemoKeep(memoId),
      oldAccess,
      'Mac miniの本体が「話ごとに分ける」に対応していません。本体を更新してください。',
    );
    final (c, access) = await open(files);
    for (final id in [memoId, partB]) {
      expect(
        c.repository!.splittableMemo(c.repository!.inputRecord(id)!.id),
        isNull,
      );
    }
    await refused(
      () => c.requestMemoSplit(memoId, memoId, body, [
        (start: 0, end: 9, project: null),
      ]),
      access,
      memoSplitMessages['changed']!,
    );
    await c.requestMemoSplitUndo(memoId);
    await syncRequests(c, access, files);
    expect(c.repository!.memoSplitRequestFor(memoId)!.action, 'undo');
    await refused(
      () => c.requestMemoSplitUndo(memoId),
      access,
      'このメモへの依頼は反映待ちです。「反映待ち」で確かめてください。',
    );
  });

  test('分ける・やめる依頼を、固定参照の本体が受け付ける', () async {
    final access = TempAccess();
    await access.init();
    try {
      final service = CaptureService(access, location), files = withMemo();
      final before = HubRepository(fixture(files)),
          latest = before.splittableMemo(before.inputRecord(memoId)!.id)!,
          blocks = memoBlocks(latest.body);
      final saved = await service.saveMemoSplit(
        'e3333333-2222-4333-8444-555555555551',
        memoId,
        latest.sourceId,
        latest.body,
        [
          (start: blocks[0].start, end: blocks[0].end, project: projectId),
          (start: blocks[1].start, end: blocks[3].end, project: null),
        ],
      );
      final done = await protocol(
        access,
        saved.requestId,
        await write(access, 'split', files),
        'split',
      );
      final repo = HubRepository(fixture(done));
      expect(repo.warnings, isEmpty);
      final split = repo.memoSplits.splits[memoId]!;
      expect(split.parts.map((p) => p.project), [projectId, null]);
      expect(
        repo.inputRecord(split.parts.last.inputId)!.body.trim(),
        '見積もりの返事を書く\n- 金額\n- 納期',
      );
      expect(repo.hiddenBySplit(memoId), isTrue);
      final status = repo.intake.firstWhere((i) => i.id == saved.requestId);
      expect(status.state, 'accepted');
      expect(repo.memoSplitRequestFor(memoId), isNull);
      final undo = await service.saveMemoSplitUndo(
        'e3333333-2222-4333-8444-555555555552',
        memoId,
        split.id,
      );
      final undone = HubRepository(
        fixture(
          await protocol(
            access,
            undo.requestId,
            await write(access, 'undo', done),
            'undo',
          ),
        ),
      );
      expect(undone.warnings, isEmpty);
      expect(undone.hiddenBySplit(memoId), isFalse);
      expect(undone.hiddenBySplit(split.parts.first.inputId), isTrue);
      final keep = await service.saveMemoKeep(
        'e3333333-2222-4333-8444-555555555553',
        memoId,
      );
      final kept = HubRepository(
        fixture(
          await protocol(
            access,
            keep.requestId,
            await write(access, 'keep', files),
            'keep',
          ),
        ),
      );
      expect(kept.warnings, isEmpty);
      expect(kept.memoSplits.kept, {memoId});
    } finally {
      await access.directory.delete(recursive: true);
    }
  });

  testWidgets('低い画面で「確認へ」と「戻って選び直す」を押すと、題と先頭から見せる', (tester) async {
    final (c, _) = await pump(tester, withMemo());
    await openMemo(tester, c, memoId);
    await pressRecordMore(tester, 'record-split');
    // 横向きの電話のように低くする。題も、本文と一緒に送る。
    tester.view.physicalSize = const Size(844, 330) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('memo-split-submit'));
    for (final (title, next) in [
      ('この分け方で分ける？', const Key('memo-split-back')),
      ('話ごとに分ける', const Key('memo-split-submit')),
    ]) {
      await tester.drag(
        find.byType(AlertDialog),
        const Offset(0, -3000),
      );
      await tester.pumpAndSettle();
      expect(find.text('話ごとに分ける').hitTestable(), findsNothing);
      await tester.tap(
        title == '話ごとに分ける' ? find.byKey(const Key('memo-split-back')) : submit,
      );
      await tester.pumpAndSettle();
      expect(find.text(title).hitTestable(), findsOneWidget, reason: title);
      expect(find.byKey(next), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('記録の「ほか」から、話ごとの行き先を選んで分ける', (tester) async {
    final files = withMemo();
    final (c, access) = await pump(tester, files);
    await openMemo(tester, c, memoId);
    await pressRecordMore(tester, 'record-split');
    // 続いている箇条書きは、初めは同じ話にする。
    expect(find.byKey(const Key('memo-split-target-1')), findsOneWidget);
    expect(find.byKey(const Key('memo-split-target-2')), findsNothing);
    await tester.tap(find.byKey(const Key('memo-split-target-4')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('分けない（元のメモだけに残す）').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memo-split-submit')));
    await tester.pumpAndSettle();
    expect(find.text('2つのメモに分けます。'), findsOneWidget);
    expect(find.text('残りの1つの話は、元のメモだけに残ります。'), findsOneWidget);
    expect(access.requests, isEmpty);
    await tester.tap(find.byKey(const Key('memo-split-submit')));
    await tester.pumpAndSettle();
    final m = request(access, 0);
    expect(
      (m['operation'], m['action'], m['input_id']),
      ('memo-split', 'split', memoId),
    );
    expect(
      [for (final p in m['parts'] as List) (p['start'], p['end'])],
      [(0, 9), (11, 31)],
    );
    await syncRequests(c, access, files);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-split-waiting')), findsOneWidget);
    // 頼んだ後は、重ねて頼めない。
    await openRecordMore(tester);
    expect(find.byKey(const Key('record-split')), findsNothing);
  });

  testWidgets('元のメモと分けたメモを行き来し、分けるのをやめられる', (tester) async {
    final files = withMemo(records: [splitRecord], parts: true);
    final (c, access) = await pump(tester, files);
    await openMemo(tester, c, memoId);
    // 分けている間は、元のメモを直せない。
    for (final key in [
      'write-correction',
      'reference-panel',
      'organize-retry-panel',
    ]) {
      expect(find.byKey(Key(key)), findsNothing);
    }
    await tester.tap(find.byKey(const Key('memo-split-link-$partB')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-split-link-$memoId')), findsOneWidget);
    await tester.tap(find.byKey(const Key('memo-split-link-$memoId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memo-split-undo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memo-split-undo-confirm')));
    await tester.pumpAndSettle();
    expect(request(access, 0), containsPair('split_id', mspId(1)));
  });

  testWidgets('編集したメモを分けた後も、元のメモに最後の文を出し、前の文も確かめられる', (tester) async {
    const corrected = 'IN-01M7SP00000000000000000009', text = 'あ\n\nい';
    final files = withMemo(
      parts: true,
      records: [
        {
          ...splitRecord,
          'text_input_id': corrected,
          'text_hash': digest(text),
        },
      ],
    );
    files['00_inbox/2026-11-01_$corrected.md'] = memo(
      corrected,
      text,
      extra: {'corrects_input_id': memoId},
    ).replaceFirst('kind: memo', 'kind: correction');
    final (c, _) = await pump(tester, files);
    await openMemo(tester, c, memoId);
    expect(find.byKey(const Key('write-correction')), findsNothing);
    expect(
      tester
          .widget<SafeMarkdown>(find.byKey(const Key('record-body')))
          .text
          .trim(),
      text,
    );
    await tapShown(tester, find.byKey(const Key('record-history')));
    final older = find.byKey(const Key('record-older-$memoId'));
    expect(
      find.descendant(of: older, matching: find.text(body)),
      findsOneWidget,
    );
  });

  testWidgets('週次レビューに混ざっているかもしれないメモを出し、「このままでいい」で外す', (tester) async {
    final files = withMemo(mixed: [mixedRow]);
    final (c, access) = await pump(tester, files);
    await openWeekStep(tester, 'inbox');
    expect(find.byKey(const Key('weekly-mixed')), findsOneWidget);
    await tapShown(tester, find.byKey(const Key('weekly-mixed-keep-$memoId')));
    expect(request(access, 0), containsPair('action', 'keep'));
    await syncRequests(c, access, files);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('weekly-mixed')), findsNothing);
  });

  testWidgets('書いている途中のメモを、話ごとの独立したメモとして保存する', (tester) async {
    final (_, access) = await pump(tester, withMemo());
    await openWrite(tester);
    await tester.enterText(find.byKey(const Key('memo-text')), '1つの話だけ');
    await openWriteMore(tester);
    expect(find.byKey(const Key('memo-split-send')), findsNothing);
    await tester.enterText(find.byKey(const Key('memo-text')), body);
    await tester.pumpAndSettle();
    await tapShown(tester, find.byKey(const Key('memo-split-send')));
    // 保存する前のメモには元のメモがないので、「分けない」は選べない。
    await tester.tap(find.byKey(const Key('memo-split-target-0')));
    await tester.pumpAndSettle();
    expect(find.text('分けない（元のメモだけに残す）'), findsNothing);
    await tester.tap(find.text('プロジェクト未定（AIが関連を推定）').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('memo-split-submit')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('3件のメモに分けて保存しました。'));
    expect(
      [for (final r in access.requests.values) parseMarkdown(r).body.trim()],
      ['植え替えの土を買う', '見積もりの返事を書く\n- 金額\n- 納期', '今日は暑かった'],
    );
    expect(access.requests.length, 3);
  });

  testWidgets('途中で確かめられなくなっても、残りの話を捨てずに入力欄へ戻す', (tester) async {
    final access = FlakyAccess(2, missing: false);
    await pump(tester, withMemo(), using: access);
    await sendThree(tester);
    expect(memoText(tester), 'い');
    expect(find.textContaining('残りの話は、確認した後に、書く欄へ戻します'), findsOneWidget);
    // 閉じて開き直し、確かめてもまだ不明なとき、書きかけから離れる操作は出さない。
    await closeWrite(tester);
    await openWrite(tester);
    await tester.tap(find.byKey(const Key('confirm-same')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft-discard')), findsNothing);
    expect(find.byKey(const Key('draft-leave')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('memo-split-resume')));
    await tester.tap(find.byKey(const Key('memo-split-resume')));
    await tester.pumpAndSettle();
    expect(memoText(tester), 'う');
    expect(find.textContaining('「反映待ち」で確かめられます'), findsOneWidget);
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('memo-split-info')), findsNothing);
    expect(
      [for (final r in access.requests.values) parseMarkdown(r).body.trim()],
      ['あ', 'い', 'う'],
    );
  });

  testWidgets('確かめ直して保存できていたら、残りの話だけを戻す', (tester) async {
    final access = FlakyAccess(2, missing: false);
    await pump(tester, withMemo(), using: access);
    await sendThree(tester);
    access.recovered = true;
    await tester.tap(find.byKey(const Key('confirm-same')));
    await tester.pumpAndSettle();
    expect(memoText(tester), 'う');
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(noticeText(tester), startsWith('3件のメモに分けて保存しました。'));
    expect(access.requests.length, 3);
  });

  testWidgets('書けなかった話を破棄すると、残りと一緒に戻し、行き先は選び直してもらう', (tester) async {
    final access = FlakyAccess(1, missing: true);
    final (c, _) = await pump(
      tester,
      withMemo(),
      using: access,
      page: 'project:$projectId',
    );
    await sendThree(tester);
    expect(memoText(tester), 'あ');
    // 残りだけを戻すと、書けなかった話がなくなるので、その操作は出さない。
    expect(find.byKey(const Key('memo-split-resume')), findsNothing);
    await tapShown(tester, find.byKey(const Key('discard-unsaved')));
    expect(memoText(tester), 'あ\n\nい\n\nう');
    expect(find.textContaining('プロジェクトは選び直してください'), findsOneWidget);
    final stored = await c.drafts.read(c.draftKey()!);
    expect((stored!.operationId, stored.rest, stored.project), (
      null,
      null,
      null,
    ));
  });

  testWidgets('確かめずに先へ進んだ話も、保存できていないと分かって破棄すると、「書く」に戻る', (tester) async {
    final access = FlakyAccess(2, missing: false);
    final (c, _) = await pump(tester, withMemo(), using: access);
    await sendThree(tester);
    await tester.tap(find.byKey(const Key('confirm-same')));
    await tester.pumpAndSettle();
    await tapShown(tester, find.byKey(const Key('memo-split-resume')));
    expect(memoText(tester), 'う');
    await closeWrite(tester);
    // 依頼のファイルは、どこにもなかった。
    final id = access.brokenId!;
    access
      ..recovered = true
      ..requests.remove(id);
    await c.reload();
    await openPage(tester, 'intake');
    await tapShown(tester, find.byKey(Key('pending-confirm-$id')));
    await settleRows(tester);
    await tapShown(tester, find.byKey(Key('pending-discard-$id')));
    expect(find.textContaining('書いた文は、「書く」に戻します。'), findsOneWidget);
    await tester.tap(find.text('破棄する'));
    await settleRows(tester);
    expect(noticeText(tester), '操作を破棄しました。書いたことは、「書く」の書きかけの前に足しました。');
    await openWrite(tester);
    expect(memoText(tester), 'い\n\nう');
  });

  testWidgets('分けて保存する途中で止まった書きかけは、保存できた話を除いた残りを戻す', (tester) async {
    final (c, access) = await pump(tester, withMemo());
    final key = c.draftKey()!;
    Future<void> store(String operation) => c.drafts.write(
      key,
      WritingDraft(
        text: '1つめの話',
        operationId: operation,
        project: projectId,
        rest: '2つめの話\n\n3つめの話',
        updatedAt: DateTime.now(),
      ),
    );
    // 残りの話が長くても、操作IDごと失わない。
    expect(
      WritingDraft.fromJson({
        't': '1つめ',
        'k': 'memo',
        'o': 'e4444444-2222-4333-8444-555555555550',
        'w': 'あ' * DraftStore.maxChars,
        'at': '2026-11-01T00:00:00Z',
      })?.rest?.length,
      DraftStore.maxChars,
    );
    // 保存の記録を作る前に止まったときは、その話も戻す。
    await store('e4444444-2222-4333-8444-555555555551');
    await openWrite(tester);
    expect(find.text('1つめの話\n\n2つめの話\n\n3つめの話'), findsOneWidget);
    await closeWrite(tester);
    // 保存できた話は戻さない。
    const operation = 'e4444444-2222-4333-8444-555555555552';
    final saved = await c.save(
      const CaptureDraft(operationId: operation, text: '1つめの話'),
    );
    expect(saved.saved, isTrue);
    await store(operation);
    await openWrite(tester);
    expect(find.text('2つめの話\n\n3つめの話'), findsOneWidget);
    expect(find.textContaining('プロジェクトは選び直してください'), findsOneWidget);
    expect(access.requests.length, 1);
    await tester.tap(find.byKey(const Key('save-memo')));
    await tester.pumpAndSettle();
    expect(request(access, 1).containsKey('project'), isFalse);
  });
}
