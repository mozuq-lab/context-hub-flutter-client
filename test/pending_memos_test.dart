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
import 'package:context_hub_client/ui/look/pick.dart';
import 'package:context_hub_client/ui/markdown_view.dart';

import 'capture_test.dart' show TempAccess, location;
import 'correction_search_test.dart'
    show ideaInput, input, op1, op2, protocol, questionInput;
import 'fixtures.dart';
import 'nav_helpers.dart';
import 'package:context_hub_client/ui/look/tap.dart';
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

  /// この受付IDの依頼を消そうとすると失敗する（回数）。[removes]なら、消えた後に結果だけが届かない。
  final failing = <String, int>{};
  bool removes = false;

  /// どの依頼でも、続けてこの回数だけ、消すのに失敗する。
  int failNext = 0;

  /// この受付IDの依頼を読めない。
  final unreadable = <String>{};

  /// この受付IDの依頼が消えた後は、Vaultを読み直せない。
  String? unreadableWithout;

  /// 書き直しの後始末の印を外せない。
  bool keepMark = false;

  @override
  Future<VaultSnapshot> refreshSnapshot(
    VaultLocation location,
    VaultSnapshot previous,
  ) async =>
      unreadableWithout != null && !requests.containsKey(unreadableWithout)
      ? throw const FileSystemException('読めません')
      : await readSnapshot(location);

  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (keepMark &&
        (states[name]?.contains('replaces') ?? false) &&
        !raw.contains('replaces')) {
      throw const FileSystemException('書けません');
    }
    await super.writeState(name, raw, exclusive: exclusive);
  }

  @override
  Future<String?> readRequest(VaultLocation l, String id) async =>
      unreadable.contains(id)
      ? throw const FileSystemException('読めません')
      : await super.readRequest(l, id);

  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async =>
      VaultSnapshot({
        ...fixtureFiles(),
        ...remote,
        for (final e in requests.entries)
          if (!unreadable.contains(e.key)) 'Input/${e.key}.md': e.value,
      }, loadedAt: DateTime.now());

  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async {
    if (failNext > 0) {
      failNext--;
      throw const FileSystemException('消せません');
    }
    if ((failing[id] ?? 0) > 0) {
      failing[id] = failing[id]! - 1;
      if (removes) requests.remove(id);
      throw const FileSystemException('消せません');
    }
    return taken ?? await super.withdrawRequest(l, id, expectedSha256);
  }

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
      // 書いた日時は引き継ぐ。取り下げの記録に前の文は残さない。
      expect(doc.meta['occurred_at'], old.metadata['occurred_at']);
      expect(c.withdrawnRequests.single.title, '編集する前のメモ');
      expect(access.states.values.any((v) => v.contains('replaces')), isFalse);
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
            contains('要らない方を取り消してください'),
          ),
        ),
      );
      expect(access.requests.keys, [req(op1), req(op2)]);
    });

    /// 前の依頼の取り下げが済んでいない印が残っているか。
    bool marked(String op) => access.states['$op.json']!.contains('replaces');

    /// 書き直しの保存を確かめられないまま止まった状態にする。
    Future<HubRecord> uncertainRewrite() async {
      final old = await memo('前の文');
      access.unreadable.add(req(op2));
      final result = await c.rewritePending(op2, old.sourceId, '直した文');
      expect(result.saved, isFalse);
      expect(access.requests.keys, [req(op1), req(op2)]);
      return old;
    }

    test('結果不明の書き直しを後から確かめると、前の依頼も取り下げる', () async {
      await uncertainRewrite();
      // 別の書き直しは重ねられない。
      await expectLater(
        c.rewritePending(op3, req(op1), '別の文'),
        throwsStateError,
      );
      access.unreadable.clear();
      expect((await c.confirm(op2)).saved, isTrue);
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
      expect(c.repository!.pendingMemos.single.body, '直した文');
      expect(access.states.values.any((v) => v.contains('replaces')), isFalse);
    });

    for (final before in [false, true]) {
      test('保存の後に止まっても、次に開いたときに前の依頼を取り下げる'
          '${before ? '（前の版のアプリが残した印でも）' : ''}', () async {
        final old = await memo('前の文');
        final service = CaptureService(access, c.location!);
        expect(
          (await service.saveRewrite(op2, old.sourceId, '直した文')).saved,
          isTrue,
        );
        expect(access.requests, hasLength(2));
        if (before) {
          // 前の版は、前の依頼を1件だけ、文字で残した。
          final j = jsonDecode(access.states['$op2.json']!) as Map;
          expect(j['replaces'], [old.sourceId]);
          access.states['$op2.json'] = jsonEncode({
            ...j,
            'replaces': old.sourceId,
          });
        }
        final next = HubController(
          access,
          sampleLoader: () async => fixtureFiles(),
        );
        addTearDown(next.dispose);
        await next.useSample();
        expect(access.requests.keys, [req(op2)]);
        expect(next.repository!.pendingMemos.single.body, '直した文');
      });
    }

    test('続きを行う前に前の依頼が受け取られたら、書いた文を失わないよう両方を残す', () async {
      final old = await memo('前の文');
      final service = CaptureService(access, c.location!);
      await service.saveRewrite(op2, old.sourceId, '直した文');
      access.accept(old.sourceId);
      await c.reload();
      expect(access.requests.keys, [req(op1), req(op2)]);
      expect(access.states.values.any((v) => v.contains('replaces')), isFalse);
    });

    for (final keepMark in [false, true]) {
      test('前の依頼を一時的に消せなければ書き直しを消し、新しい操作IDで保存し直せる'
          '${keepMark ? '（印を外せなかったとき）' : ''}', () async {
        final old = await memo('前の文');
        access
          ..failing[req(op1)] = 1
          ..keepMark = keepMark;
        await expectLater(
          c.rewritePending(op2, old.sourceId, '直した文'),
          throwsA(isA<RewriteDropped>()),
        );
        access.keepMark = false;
        expect(access.requests.keys, [req(op1)]);
        expect(
          (await c.rewritePending(op3, old.sourceId, '直した文')).saved,
          isTrue,
        );
        expect(access.requests.keys, [req(op3)]);
      });
    }

    test('前の依頼を消せたか分からないときは、書き直した依頼を残す', () async {
      final old = await memo('前の文');
      access
        ..failing[req(op1)] = 1
        ..removes = true;
      final service = CaptureService(access, c.location!);
      await service.saveRewrite(op2, old.sourceId, '直した文');
      access.unreadable.add(req(op1));
      await service.retireOriginal(op2, old.sourceId);
      expect(access.requests.keys, [req(op2)]);
      await c.reload();
      expect(marked(op2), isTrue);
      access.unreadable.clear();
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
      expect(marked(op2), isFalse);
    });

    test('前の依頼を一時的に読めなくても続きをやめず、読めるようになったら取り下げる', () async {
      final old = await memo('前の文');
      await CaptureService(
        access,
        c.location!,
      ).saveRewrite(op2, old.sourceId, '直した文');
      access.unreadable.add(req(op1));
      await c.reload();
      expect(access.requests, hasLength(2));
      expect(marked(op2), isTrue);
      access.unreadable.clear();
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
      expect(c.repository!.pendingMemos.single.body, '直した文');
    });

    /// 書き直しを保存したが、前の依頼をまだ消せていない（両方が一覧に出ている）状態にする。
    Future<void> unfinished() async {
      final old = await memo('前の文');
      await CaptureService(
        access,
        c.location!,
      ).saveRewrite(op2, old.sourceId, '直した文');
      access.failing[req(op1)] = 1;
      await c.reload();
      expect(access.requests, hasLength(2));
      expect(c.repository!.pendingMemos, hasLength(2));
      expect(c.saving, isFalse);
    }

    test('書き直した方を取り下げる間は続きを行わず、前の文を残す', () async {
      await unfinished();
      await c.holdRewrites(() async {
        // 尋ねている間に読み込みが走っても、前の依頼を消さない。
        await c.reload();
        expect(access.requests, hasLength(2));
        await c.withdrawRequest(req(op2));
      });
      await c.reload();
      expect(access.requests.keys, [req(op1)]);
      expect(c.repository!.pendingMemos.single.body, '前の文');
    });

    test('書き直した方の取り下げに1度失敗しても、前の依頼を消さず、取り下げ直したら前の文を残す', () async {
      await unfinished();
      access.failing[req(op2)] = 1;
      await expectLater(
        c.holdRewrites(() => c.withdrawRequest(req(op2))),
        throwsA(isA<FileSystemException>()),
      );
      await c.reload();
      expect(access.requests.keys, [req(op1), req(op2)]);
      await c.withdrawRequest(req(op2));
      expect(access.requests.keys, [req(op1)]);
      expect(c.repository!.pendingMemos.single.body, '前の文');
    });

    for (final listed in [true, false]) {
      test('取り下げに失敗した書き直しが残っている間は、前のメモを重ねて書き直させない（一覧に出る: $listed）', () async {
        await unfinished();
        access.failing[req(op2)] = 1;
        await expectLater(
          c.withdrawRequest(req(op2)),
          throwsA(isA<FileSystemException>()),
        );
        if (!listed) access.unreadable.add(req(op2));
        await c.reload();
        await expectLater(
          c.rewritePending(op3, req(op1), 'もう一度直した文'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              '前の編集の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。',
            ),
          ),
        );
        expect(access.requests.keys, [req(op1), req(op2)]);
        access.unreadable.clear();
        await c.reload();
        await c.withdrawRequest(req(op2));
        final last = await c.rewritePending(op3, req(op1), 'もう一度直した文');
        expect(last.saved, isTrue);
        expect(access.requests.keys, [req(op3)]);
      });
    }

    for (final synced in [true, false]) {
      test('取り下げに失敗した書き直しが受け取られたら、前の依頼を消す（原文が届いた: $synced）', () async {
        await unfinished();
        access.failing[req(op2)] = 1;
        await expectLater(
          c.withdrawRequest(req(op2)),
          throwsA(isA<FileSystemException>()),
        );
        access.accept(req(op2), synced: synced);
        await c.reload();
        expect(access.requests.keys, [req(op2)]);
        expect(c.pending, isEmpty);
      });
    }

    test('書き直しでないメモの取り下げに失敗したら、取り下げていないことに戻す', () async {
      final old = await memo('前の文');
      access.failing[old.sourceId] = 1;
      await expectLater(
        c.withdrawRequest(old.sourceId),
        throwsA(isA<FileSystemException>()),
      );
      expect(access.requests.keys, [old.sourceId]);
      expect(c.withdrawnRequests, isEmpty);
    });

    test('書き直した方の受付が始まっていて取り下げられなければ、前の依頼を消す', () async {
      await unfinished();
      access.taken = 'started';
      await expectLater(
        c.holdRewrites(() => c.withdrawRequest(req(op2))),
        throwsA(isA<RequestTakenError>()),
      );
      access.taken = null;
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
      expect(c.withdrawnRequests.map((w) => w.title), ['編集する前のメモ']);
    });

    test('続きを行っている間は、取り下げを始めさせない', () async {
      await unfinished();
      Object? refused;
      void onSaving() {
        if (!c.saving || c.loading || refused != null) return;
        c.withdrawRequest(req(op2)).catchError((Object e) => refused = e);
      }

      c.addListener(onSaving);
      // 自動の読み込みは「読み込み中」にならない。内容が変わったときに続きを行う。
      access.requests[req(op3)] = capture(op3, 'ほかの端末のメモ');
      expect(await c.refreshQuietly(), isTrue);
      c.removeListener(onSaving);
      expect(refused, isA<StateError>());
      expect(access.requests.keys, [req(op2), req(op3)]);
    });

    test('書き直しの後始末が済むまで、前の依頼をもう一度書き直させない', () async {
      await unfinished();
      access.failing[req(op1)] = 1;
      await expectLater(
        c.rewritePending(op3, req(op1), '別の直し'),
        throwsStateError,
      );
      expect(access.requests.keys, isNot(contains(req(op3))));
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
    });

    test('先の書き直しを1度読めなかったときも、同じメモをもう一度書き直させない', () async {
      final old = await memo('前の文');
      await CaptureService(
        access,
        c.location!,
      ).saveRewrite(op2, old.sourceId, '直した文');
      access.unreadable.add(req(op2));
      await c.reload();
      access.unreadable.clear();
      expect(c.pending, isEmpty);
      await expectLater(
        c.rewritePending(op3, old.sourceId, '別に直した文'),
        throwsStateError,
      );
      expect(access.requests.keys, [req(op2)]);
    });

    test('先の書き直しのファイルがなくなったら、破棄するまで、もう一度書き直させない', () async {
      final old = await memo('前の文');
      await CaptureService(
        access,
        c.location!,
      ).saveRewrite(op2, old.sourceId, '直した文');
      access.requests.remove(req(op2));
      await c.reload();
      for (var i = 0; i < 2; i++) {
        await expectLater(
          c.rewritePending(op3, old.sourceId, '別に直した文'),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('保存できたか確かめていない操作があります'),
            ),
          ),
        );
      }
      expect(access.requests.keys, [req(op1)]);
      expect(c.pending.single.missing, isTrue);
      await c.discardPending(op2);
      expect(
        (await c.rewritePending(op3, old.sourceId, '別に直した文')).saved,
        isTrue,
      );
      expect(access.requests.keys, [req(op3)]);
    });

    test('先に保存していた書き直しと違う文は、保存したことにしない', () async {
      await unfinished();
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
      await expectLater(
        c.rewritePending(op2, req(op1), '直した文と書き足した文'),
        throwsA(
          isA<RewriteAlreadySaved>().having(
            (e) => e.requestId,
            'requestId',
            req(op2),
          ),
        ),
      );
      expect((await c.rewritePending(op2, req(op1), '直した文')).saved, isTrue);
    });

    test('続きの後の読み直しに失敗しても、この端末の依頼の一覧を失わない', () async {
      await unfinished();
      access.unreadableWithout = req(op1);
      await c.reload();
      expect(access.requests.keys, [req(op2)]);
      expect(c.ownRequests, contains(req(op2)));
      expect(c.saving, isFalse);
      expect(c.error, isNull);
    });

    test('結果不明の間に前の依頼が受け取られたら、書き直しを片付けて受け取り後の編集に移す', () async {
      final old = await uncertainRewrite();
      access
        ..accept(old.sourceId)
        ..unreadable.clear();
      await expectLater(
        c.rewritePending(op2, old.sourceId, '直した文'),
        throwsA(isA<RequestTakenError>()),
      );
      expect(access.requests.keys, [req(op1)]);
      expect(c.pending, isEmpty);
    });

    test('受け取りの記録より先に原文が届いたら、1行にまとめて書き直さない', () async {
      final old = await memo('先に届くメモ');
      access.accept(old.sourceId);
      access.remote.remove('90_system/intake/${old.sourceId}.json');
      await c.reload();
      expect(c.repository!.pendingMemos, isEmpty);
      expect(
        c.repository!.recentMemos.where((m) => m.shown.body == '先に届くメモ'),
        hasLength(1),
      );
      await expectLater(
        c.rewritePending(op2, old.sourceId, '直した文'),
        throwsA(isA<RequestTakenError>()),
      );
      expect(access.requests.keys, [req(op1)]);
    });

    test('反映待ちの編集を、編集する前の文には戻せない', () async {
      final target = input(c.repository!, questionInput);
      await c.requestCorrection(op1, target.id, questionInput, '直した文');
      await expectLater(
        c.rewritePending(op2, req(op1), target.body.trim()),
        throwsStateError,
      );
      expect(access.requests.keys, [req(op1)]);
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
    await openPage(tester, 'recent');
    return (access, c);
  }

  /// 「記録」の一覧の行のうち、文に[text]を含むもの。
  Finder row(String text) => find.byWidgetPredicate(
    (w) => w is HubPick && w.label.startsWith(text),
    skipOffstage: false,
  );

  /// 開いているメモの本文。
  String shownBody(WidgetTester tester) => tester
      .widget<SafeMarkdown>(find.byKey(const Key('record-body')))
      .text
      .trim();

  /// 一覧のメモを開いて、「編集」を押す。
  Future<void> edit(WidgetTester tester, String text) async {
    await openRecordRow(tester, text);
    await tapShown(tester, find.byKey(const Key('write-correction')));
  }

  for (final width in [1280.0, 360.0]) {
    testWidgets('「記録」から、受け取り前のメモを開いて編集・取り消しができる（幅${width.toInt()}）', (
      tester,
    ) async {
      final (access, c) = await open(tester, width: width);
      expect(tester.widget<HubPick>(row('画面から書いたメモ')).label, contains('反映待ち'));

      await openRecordRow(tester, '画面から書いたメモ');
      expect(find.byKey(const Key('record-pending')), findsOneWidget);
      expect(shownBody(tester), '画面から書いたメモ');
      await tapShown(tester, find.byKey(const Key('write-correction')));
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
      expect(access.requests, hasLength(1));
      // 依頼が替わっても、同じメモを開いたままにし、一覧の行の印も付けたままにする。
      expect(shownBody(tester), '画面で直したメモ');
      expect(row('画面から書いたメモ'), findsNothing);
      expect(tester.widget<HubPick>(row('画面で直したメモ')).selected, isTrue);

      await tapShown(
        tester,
        find.byKey(Key('pane-withdraw-${access.requests.keys.single}')),
      );
      await tester.tap(find.byKey(const Key('confirm-action')));
      await tester.pumpAndSettle();
      expect(access.requests, isEmpty);
      expect(row('画面で直したメモ'), findsNothing);
      expect(c.repository!.pendingMemos, isEmpty);
    });
  }

  testWidgets('編集している間に受け取られたら、受け取り後の編集として送る', (tester) async {
    final (access, c) = await open(tester);
    await edit(tester, '画面から書いたメモ');
    await tester.enterText(
      find.byKey(const Key('correction-text')),
      '後から直した文',
    );
    // 受け取られたが、原文はまだ届いていない。
    access.accept(req(op1), synced: false);
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(find.textContaining('原文の同期を待っています'), findsWidgets);
    // 待っている間は、押し直しても依頼を書かない。
    final written = access.writes;
    await tester.tap(find.byKey(const Key('save-correction')));
    await tester.pumpAndSettle();
    expect(access.writes, written);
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
    // 1つのメモを1行のまま、直した文と編集の反映待ちを示す。届いたメモを、開いたままにする。
    expect(row('画面から書いたメモ'), findsNothing);
    final edited = tester.widget<HubPick>(row('後から直した文'));
    expect(edited.selected, isTrue);
    expect(edited.label, endsWith('編集の反映待ち'));
    expect(shownBody(tester), '後から直した文');
    expect(find.byKey(const Key('correction-requested')), findsOneWidget);
    // 受け取り前の編集は、もう一度書き直せる。
    await tapShown(tester, find.byKey(const Key('write-correction')));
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

  testWidgets('先に保存されていた書き直しがあれば、書き足した文でその依頼を書き直す', (tester) async {
    final (access, c) = await open(tester);
    await edit(tester, '画面から書いたメモ');
    final field = find.byKey(const Key('correction-text')),
        save = find.byKey(const Key('save-correction'));
    await tester.enterText(field, '直した文');
    // 前の依頼も書き直した方も消せず、書き直しの印も外せないまま、直後の読み込みで続きが済む。
    access
      ..failNext = 2
      ..keepMark = true;
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(access.requests, hasLength(1));
    expect(access.requests.keys, isNot(contains(req(op1))));
    access.keepMark = false;
    await tester.enterText(field, '直した文と書き足した文');
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('この端末に編集を保存しました'), findsNothing);
    expect(find.textContaining('先に保存されていました'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('この端末に編集を保存しました'), findsOneWidget);
    expect(access.requests, hasLength(1));
    expect(c.repository!.pendingMemos.single.body, '直した文と書き足した文');
  });

  testWidgets('「今日」の最近のメモにも、保存したばかりのメモを反映待ちとして出し、押すと右の欄で編集できる', (
    tester,
  ) async {
    final (_, c) = await open(tester);
    await openPage(tester, 'home');
    final line = find.byKey(
      ValueKey('memo-line-${c.repository!.pendingMemos.single.id}'),
    );
    expect(find.byKey(const Key('today-memos')), findsOneWidget);
    expect(
      tester.widget<HubTap>(line).label,
      allOf(startsWith('画面から書いたメモ、'), endsWith('・反映待ち')),
    );
    await tapShown(tester, line);
    // 右の欄に、「記録」と同じ中身と操作が出る。画面は「今日」のまま。
    final pane = find.byKey(const Key('next-pane'));
    Finder inPane(Finder f) => find.descendant(of: pane, matching: f);
    expect(topTitle(tester), '今日');
    expect(inPane(find.byKey(const Key('record-body'))), findsOneWidget);
    expect(inPane(find.byKey(const Key('write-correction'))), findsOneWidget);
    // 閉じると、最近のメモに戻る。
    await tester.tap(inPane(find.byKey(const Key('pane-close'))));
    await tester.pumpAndSettle();
    expect(line, findsOneWidget);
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
