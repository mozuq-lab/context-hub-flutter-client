import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/core/repository.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/ui/app.dart';

import 'capture_test.dart' show TempAccess, location;
import 'correction_search_test.dart'
    show ideaInput, input, op1, op2, protocol, questionInput;
import 'fixtures.dart';
import 'widget_test.dart' show MemoryUIAccess;

const op3 = '33333333-3333-4333-8333-333333333333';
const newInput = 'IN-01M4AAAAAAAAAAAAAAAAAAAAAA';
final loaded = DateTime.utc(2026, 10, 30);

String req(String op) => 'REQ-${op.replaceAll('-', '')}';

/// 保存した依頼を、同期された後のVaultと同じように`Input/`から読めるようにする。[remote]は本体が書いた記録。
class LiveAccess extends MemoryUIAccess {
  final remote = <String, String>{};

  /// 依頼を消すときの本体の状態（nullなら消せる）。
  String? taken;

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async =>
      VaultSnapshot({
        ...fixtureFiles(),
        ...remote,
        for (final e in requests.entries) 'Input/${e.key}.md': e.value,
      }, loadedAt: DateTime.now());

  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async => taken ?? await super.withdrawRequest(l, id, expectedSha256);

  /// 本体が依頼を受け取る。[synced]がfalseなら、作られた原文はまだ届いていない。
  void accept(String requestId, {bool synced = true, String id = newInput}) {
    final raw = requests[requestId]!, doc = parseMarkdown(raw);
    final now = DateTime.now().toUtc().toIso8601String();
    remote['90_system/intake/$requestId.json'] = jsonEncode({
      'schema_version': 1,
      'request_id': requestId,
      'path': 'Input/$requestId.md',
      'operation': doc.meta['operation'],
      'request_hash': digest(raw),
      'status': 'accepted',
      'received_at': now,
      'result': {'inputId': id, 'deduped': false},
    });
    if (!synced) return;
    remote['00_inbox/2026-12-28_$id.md'] = encodePacket({
      'schema_version': 1,
      'id': id,
      'kind': doc.meta['kind'] ?? 'correction',
      'source': doc.meta['source'],
      'source_event_id': requestId,
      'occurred_at': doc.meta['occurred_at'],
      'received_at': now,
      'origin': 'user-note',
      'project': ?doc.meta['project'],
      'corrects_input_id': ?doc.meta['target_id'],
    }, doc.body);
  }
}

String capture(
  String op,
  String text, {
  String at = '2026-10-29T00:00:00.000Z',
  Map<String, Object?> extra = const {},
}) => encodePacket({
  'schema_version': 1,
  'request_id': req(op),
  'source': 'context-hub-client/$op',
  'occurred_at': at,
  'operation': 'capture',
  'kind': 'memo',
  ...extra,
}, text);

String ack(String op, String raw, DateTime at) => jsonEncode({
  'schema_version': 1,
  'request_id': req(op),
  'path': 'Input/${req(op)}.md',
  'operation': 'capture',
  'request_hash': digest(raw),
  'status': 'accepted',
  'received_at': at.toIso8601String(),
  'result': {'inputId': newInput, 'deduped': false},
});

void main() {
  group('最近のメモの一覧', () {
    HubRepository read(Map<String, String> added) =>
        HubRepository(fixture({...fixtureFiles(), ...added}));

    test('受け取り待ちのメモを日時の順に混ぜ、受け取られた記録や検索には加えない', () {
      final before = read({});
      final repo = read({
        'Input/${req(op1)}.md': capture(op1, '新しいメモ'),
        'Input/${req(op2)}.md': capture(
          op2,
          '古いメモ',
          at: '2026-01-01T00:00:00.000Z',
        ),
      });
      final list = repo.recentMemos;
      expect(list.first.shown.body, '新しいメモ');
      expect(list.first.shown.pending, isTrue);
      expect(list.last.shown.body, '古いメモ');
      expect(list.length, before.recentMemos.length + 2);
      expect(repo.recent.length, before.recent.length);
      expect(repo.search('新しいメモ'), isEmpty);
      expect(repo.records.keys, before.records.keys);
    });

    test('受け取られても原文が届くまでは残し、届いたら原文だけにする。1日を過ぎたら出さない', () {
      final raw = capture(op1, 'まだ届かないメモ'), path = 'Input/${req(op1)}.md';
      final ackPath = '90_system/intake/${req(op1)}.json';
      final waiting = read({
        path: raw,
        ackPath: ack(op1, raw, loaded.subtract(const Duration(minutes: 1))),
      });
      expect(waiting.recentMemos.first.shown.status, 'accepted');
      expect(
        read({
          path: raw,
          ackPath: ack(op1, raw, loaded.subtract(const Duration(days: 2))),
        }).pendingMemos,
        isEmpty,
      );
      final arrived = read({
        path: raw,
        ackPath: ack(op1, raw, loaded),
        '00_inbox/2026-10-29_$newInput.md': encodePacket({
          'schema_version': 1,
          'id': newInput,
          'kind': 'memo',
          'source': 'context-hub-client/$op1',
          'source_event_id': req(op1),
          'occurred_at': '2026-10-29T00:00:00.000Z',
          'received_at': loaded.toIso8601String(),
          'origin': 'user-note',
        }, 'まだ届かないメモ'),
      });
      expect(arrived.pendingMemos, isEmpty);
      expect(
        arrived.recentMemos.where((m) => m.shown.body == 'まだ届かないメモ'),
        hasLength(1),
      );
      expect(arrived.inputOfRequest(req(op1))!.sourceId, newInput);
    });

    test('受け付けられなかったメモは、反映待ちとして出さない', () {
      final raw = capture(op1, '断られたメモ'), path = 'Input/${req(op1)}.md';
      final repo = read({
        path: raw,
        '90_system/intake-errors/${digest(path)}.json': jsonEncode({
          'schema_version': 1,
          'path': path,
          'file_hash': digest(raw),
          'status': 'error',
          'code': 'invalid',
        }),
      });
      expect(repo.intake.single.state, 'rejected');
      expect(repo.pendingMemos, isEmpty);
    });

    test('編集したメモは1行にまとめ、最新の文を元のメモの位置に出す', () {
      final before = read({});
      final at = before.recentMemos.indexWhere(
        (m) => m.root.sourceId == questionInput,
      );
      final corrected = {
        '00_inbox/2026-10-29_$newInput.md': encodePacket({
          'schema_version': 1,
          'id': newInput,
          'kind': 'correction',
          'source': 'context-hub-client/$op1',
          'source_event_id': req(op1),
          'occurred_at': '2026-10-29T00:00:00.000Z',
          'received_at': loaded.toIso8601String(),
          'origin': 'user-note',
          'corrects_input_id': questionInput,
        }, '直した文'),
      };
      final repo = read(corrected);
      expect(repo.recentMemos.length, before.recentMemos.length);
      expect(repo.recentMemos[at].root.sourceId, questionInput);
      expect(repo.recentMemos[at].shown.body, '直した文');
      expect(repo.recentMemos[at].edited, isTrue);
      // 反映待ちの編集があれば、その文を出す。
      final again = read({
        ...corrected,
        'Input/${req(op2)}.md': encodePacket({
          'schema_version': 1,
          'request_id': req(op2),
          'source': 'context-hub-client/$op2',
          'occurred_at': '2026-10-29T01:00:00.000Z',
          'operation': 'correct',
          'target_id': newInput,
        }, 'さらに直した文'),
      });
      expect(again.recentMemos.length, before.recentMemos.length);
      expect(again.recentMemos[at].shown.body, 'さらに直した文');
      expect(again.recentMemos[at].shown.pending, isTrue);
      expect(
        again.pendingEditOf(input(again, questionInput).id)!.sourceId,
        req(op2),
      );
    });
  });

  group('受け取り前の編集', () {
    late LiveAccess access;
    late HubController c;
    setUp(() async {
      access = LiveAccess();
      c = HubController(access, sampleLoader: () async => fixtureFiles());
      await c.useSample();
    });
    tearDown(() => c.dispose());

    Future<HubRecord> memo(String text, {String? happenedOn}) async {
      final saved = await c.save(
        CaptureDraft(operationId: op1, text: text, happenedOn: happenedOn),
      );
      expect(saved.saved, isTrue);
      return c.repository!.pendingMemos.single;
    }

    test('新しい依頼に書き直して前の依頼を消し、ほかの欄は引き継ぐ', () async {
      final day = addScheduleDays(hubToday(), -1);
      final old = await memo('書き間違えたメモ', happenedOn: day);
      expect(c.canEditPending(old), isTrue);
      final result = await c.rewritePending(
        op2,
        old.sourceId,
        '正しいメモ',
        changeProject: true,
        project: 'context-hub',
      );
      expect(result.saved, isTrue);
      expect(access.requests.keys, [req(op2)]);
      final doc = parseMarkdown(access.requests.values.single);
      expect(doc.body, '正しいメモ');
      expect(doc.meta['project'], 'context-hub');
      expect(doc.meta['happened_on'], day);
      expect(doc.meta['request_id'], req(op2));
      expect(doc.meta['source'], 'context-hub-client/$op2');
      expect(c.repository!.pendingMemos.single.body, '正しいメモ');
      expect(c.withdrawnRequests.single.title, '編集する前の文: 書き間違えたメモ');
      // 書き直したメモも、もう一度編集できる。プロジェクトの指定を外すこともできる。
      await c.rewritePending(op3, req(op2), '正しいメモ', changeProject: true);
      expect(
        parseMarkdown(access.requests.values.single).meta.containsKey('project'),
        isFalse,
      );
    });

    test('同じ内容は保存せず、前の依頼を残す', () async {
      final old = await memo('そのままのメモ');
      await expectLater(
        c.rewritePending(op2, old.sourceId, 'そのままのメモ'),
        throwsStateError,
      );
      expect(access.requests.keys, [req(op1)]);
    });

    test('先に受け取られていたら、書き直した依頼を残さない', () async {
      final old = await memo('受け取られるメモ');
      access.accept(old.sourceId);
      await expectLater(
        c.rewritePending(op2, old.sourceId, '書き直し'),
        throwsA(isA<RequestTakenError>()),
      );
      expect(access.requests.keys, [req(op1)]);
      expect(c.repository!.inputOfRequest(old.sourceId)!.sourceId, newInput);
    });

    test('保存した後に受付が始まっていたと分かったら、書き直した依頼の方を消す', () async {
      final old = await memo('受付中のメモ');
      final started = _StartedOnce(access);
      final c2 = HubController(
        started,
        sampleLoader: () async => fixtureFiles(),
      );
      addTearDown(c2.dispose);
      await c2.useSample();
      await expectLater(
        c2.rewritePending(op2, old.sourceId, '書き直し'),
        throwsA(isA<RequestTakenError>()),
      );
      expect(access.requests.keys, [req(op1)]);
    });

    test('前の依頼も書き直した依頼も消せなければ、二重に残ったことを知らせる', () async {
      final old = await memo('消せないメモ');
      access.taken = 'started';
      await expectLater(
        c.rewritePending(op2, old.sourceId, '書き直し'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('要らない方を取り下げてください'),
          ),
        ),
      );
      expect(access.requests.keys, [req(op1), req(op2)]);
    });

    test('ほかの端末のメモとファイルを添えたメモは編集できない', () async {
      access.requests[req(op2)] = capture(op2, 'ほかの端末のメモ');
      access.requests[req(op3)] = capture(
        op3,
        'ファイル',
        extra: {
          'reference': true,
          'attachment': {'name': 'a.pdf', 'bytes': 1, 'sha256': 'a' * 64},
        },
      );
      await c.reload();
      final pending = c.repository!.pendingMemos;
      expect(pending, hasLength(2));
      expect(pending.any(c.canEditPending), isFalse);
      await expectLater(
        c.rewritePending(op1, req(op2), '書き直し'),
        throwsStateError,
      );
    });
  });

  test('書き直した依頼を固定上流が受け取る', () async {
    final access = TempAccess();
    await access.init();
    addTearDown(() => access.directory.delete(recursive: true));
    final fixturePath = '${access.directory.path}/fixture.json';
    await File(fixturePath).writeAsString(jsonEncode(fixtureFiles()));
    final service = CaptureService(access, location);
    final old = await service.save(
      const CaptureDraft(
        operationId: op1,
        text: '前の文',
        continues: ideaInput,
        meta: {'capture_mode': 'test'},
      ),
    );
    final saved = await service.saveRewrite(op2, old.requestId, '直した文');
    expect(saved.saved, isTrue);
    expect(await service.withdraw(op1, '前の文'), 'withdrawn');
    final repo = HubRepository(
      VaultSnapshot(
        await protocol(access, saved.requestId, fixturePath, 'rewritten'),
      ),
    );
    final record = repo.inputOfRequest(saved.requestId)!;
    expect(record.body, '直した文');
    expect(record.metadata['continues_input_id'], ideaInput);
    expect(repo.pendingMemos, isEmpty);
  });

  Future<(LiveAccess, HubController)> open(
    WidgetTester tester, {
    double width = 1280,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    final access = LiveAccess();
    final c = HubController(access, sampleLoader: () async => fixtureFiles());
    addTearDown(() {
      c.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(ContextHubApp(controller: c));
    await tester.pumpAndSettle();
    await tester.tap(find.text('サンプルで試す'));
    await tester.pumpAndSettle();
    await c.save(const CaptureDraft(operationId: op1, text: '画面から書いたメモ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('nav-recent')).last);
    await tester.pumpAndSettle();
    return (access, c);
  }

  const waitingLabel = '反映待ち · Mac miniが受け取る前です';

  for (final width in [1280.0, 360.0]) {
    testWidgets('最近のメモから、受け取り前のメモを開いて編集・取り下げができる（幅${width.toInt()}）', (
      tester,
    ) async {
      final (access, c) = await open(tester, width: width);
      expect(find.text('画面から書いたメモ'), findsOneWidget);
      expect(find.text(waitingLabel), findsOneWidget);
      expect(find.textContaining('うち反映待ち1件'), findsOneWidget);

      await tester.tap(find.text('画面から書いたメモ'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pending-memo-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pending-memo-edit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('correction-project')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('correction-text')),
        '画面で直したメモ',
      );
      await tester.tap(find.byKey(const Key('save-correction')));
      await tester.pumpAndSettle();
      expect(find.text('この端末に編集を保存しました'), findsOneWidget);
      await tester.tap(find.text('閉じる'));
      await tester.pumpAndSettle();
      expect(find.text('画面から書いたメモ'), findsNothing);
      expect(find.text('画面で直したメモ'), findsOneWidget);
      expect(access.requests, hasLength(1));

      await tester.tap(find.text('画面で直したメモ'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('pending-memo-withdraw')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-action')));
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(find.text(waitingLabel), findsNothing);
      expect(c.repository!.pendingMemos, isEmpty);
    });
  }

  testWidgets('編集している間に受け取られたら、受け取り後の編集として送る', (tester) async {
    final (access, c) = await open(tester);
    await tester.tap(find.text('画面から書いたメモ'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pending-memo-edit')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('correction-text')),
      '後から直した文',
    );
    // 受け取られたが、原文はまだ届いていない。
    access.accept(req(op1), synced: false);
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(find.textContaining('原文の同期を待っています'), findsWidgets);
    access.accept(req(op1));
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mac miniが先に受け取っていました'), findsOneWidget);
    expect(access.requests, hasLength(1));
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(find.text('この端末に編集を保存しました'), findsOneWidget);
    final meta = parseMarkdown(access.requests.values.last).meta;
    expect(meta['operation'], 'correct');
    expect(meta['target_id'], newInput);
    await tester.tap(find.text('閉じる'));
    await tester.pumpAndSettle();
    // 1つのメモを1行のまま、直した文と編集の反映待ちを示す。
    expect(find.text('画面から書いたメモ'), findsNothing);
    expect(find.text('後から直した文'), findsOneWidget);
    expect(find.text('編集の反映待ち · Mac miniが受け取る前です'), findsOneWidget);
    // 受け取り前の編集は、もう一度書き直せる。
    await tester.tap(find.text('後から直した文'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pending-memo-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('correction-project')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('correction-text')),
      'もう一度直した文',
    );
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(access.requests, hasLength(2));
    expect(c.repository!.pendingMemos.single.body, 'もう一度直した文');
    expect(
      parseMarkdown(access.requests.values.last).meta['target_id'],
      newInput,
    );
  });

  testWidgets('ホームにも、保存したばかりのメモを反映待ちとして出す', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('nav-home')).last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text(waitingLabel),
      400,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('画面から書いたメモ'), findsOneWidget);
  });
}

/// 最初の取り下げだけ、本体が受付を始めていたことにする。
class _StartedOnce extends LiveAccess {
  _StartedOnce(this.base);
  final LiveAccess base;
  var _first = true;
  @override
  Map<String, String> get states => base.states;
  @override
  Map<String, String> get requests => base.requests;
  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async {
    if (_first) {
      _first = false;
      return 'started';
    }
    return super.withdrawRequest(l, id, expectedSha256);
  }
}
