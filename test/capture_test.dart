import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/core/parser.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:context_hub_client/storage/capture_service.dart';

class TempAccess extends VaultAccess {
  late Directory directory;
  int writes = 0;
  bool loseResponse = false;

  /// Inputへ書けない（保存先に書き込めないなど。何も書かずに失敗する）。
  bool refuseWrite = false;

  /// 依頼のファイルを読めない（あるかどうかを確かめられない）。
  bool unreadableRequests = false;
  Future<void> init() async {
    directory = await Directory.systemTemp.createTemp(
      'context-hub-client-test-',
    );
    await Directory('${directory.path}/state').create();
  }

  File request(VaultLocation l, String id) =>
      File('${directory.path}/${l.handle}/Input/$id.md');
  File state(String name) => File('${directory.path}/state/$name');
  @override
  Future<String?> readRequest(VaultLocation l, String id) async {
    if (unreadableRequests) throw StateError('読取不可');
    final f = request(l, id);
    return await f.exists() ? f.readAsString() : null;
  }

  @override
  Future<void> writeRequest(VaultLocation l, String id, String raw) async {
    if (refuseWrite) throw StateError('書込不可');
    final f = request(l, id);
    await f.parent.create(recursive: true);
    if (await f.exists()) {
      throw StateError('既存');
    }
    await f.writeAsString(raw, flush: true);
    writes++;
    if (loseResponse) {
      throw StateError('応答消失');
    }
  }

  @override
  bool get withdrawSupported => true;

  /// 端末と同じく、内容のSHA-256が保存したときのままのときだけ、依頼と添えたファイルを消す。
  @override
  Future<String> withdrawRequest(
    VaultLocation l,
    String id,
    String expectedSha256,
  ) async {
    final f = request(l, id);
    if (withdrawFailure == 'before') throw StateError('取り下げ前の失敗');
    if (!await f.exists()) return 'missing';
    if (digest(await f.readAsString()) != expectedSha256) return 'changed';
    if (await File(
      '${f.parent.parent.path}/90_system/intake/pending/$id.json',
    ).exists()) {
      return 'started';
    }
    await f.delete();
    if (withdrawFailure == 'after') throw StateError('応答消失');
    final attachment = File('${f.parent.path}/files/$id');
    if (await attachment.exists()) await attachment.delete();
    return 'withdrawn';
  }

  /// 取り下げで失敗させる時点（before: 消す前 / after: 消した後に応答が届かない）。
  String? withdrawFailure;

  @override
  Future<String?> readState(String name) async =>
      await state(name).exists() ? state(name).readAsString() : null;
  @override
  Future<void> writeState(
    String name,
    String raw, {
    bool exclusive = false,
  }) async {
    if (exclusive && await state(name).exists()) {
      throw StateError('既存');
    }
    await state(name).writeAsString(raw, flush: true);
  }

  @override
  Future<List<String>> listJournals() async =>
      (await Directory('${directory.path}/state').list().toList())
          .whereType<File>()
          .map((f) => f.uri.pathSegments.last)
          .where((n) => n != 'settings.json')
          .toList();
  @override
  Future<VaultSnapshot> readSnapshot(VaultLocation location) async =>
      VaultSnapshot({});
  @override
  Future<VaultLocation?> pickVault() async => null;
  @override
  Future<VaultLocation> sampleVault(Map<String, String> files) async =>
      const VaultLocation('sample', 'サンプル');
  @override
  Future<void> openExternal(String url) async {}
}

const location = VaultLocation('one', 'テスト');
const op = '11111111-2222-4333-8444-555555555555';
const draft = CaptureDraft(
  operationId: op,
  text: ' 思いつき\n\n- そのまま\n',
  project: 'context-hub',
);

class BookmarkAccess extends TempAccess {
  @override
  File request(VaultLocation l, String id) =>
      super.request(const VaultLocation('same-directory', '同じ実フォルダー'), id);
}

void main() {
  late TempAccess access;
  late CaptureService service;
  setUp(() async {
    access = TempAccess();
    await access.init();
    service = CaptureService(access, location);
  });
  tearDown(() async {
    await access.directory.delete(recursive: true);
  });
  test('同じ操作の二重実行・再起動でInputは1件、本文と出典は不変', () async {
    final results = await Future.wait([
      service.save(draft),
      service.save(draft),
    ]);
    expect(results.every((r) => r.saved), isTrue);
    final result = await CaptureService(access, location).save(draft);
    expect(access.writes, 1);
    final packet = parseMarkdown(
      (await access.readRequest(location, result.requestId))!,
    );
    expect(packet.body, draft.text);
    expect(packet.meta['source'], 'context-hub-client/$op');
    expect(packet.meta['operation'], 'capture');
    expect(
      (await access.state('$op.json').readAsString()).contains(draft.text),
      isFalse,
    );
  });
  test('「調べてまとめる」に頼まないこと（research）は、ふつうのメモにだけ付けて送る', () async {
    final saved = await service.save(
      const CaptureDraft(operationId: op, text: '調べて: UPS', research: false),
    );
    final packet = parseMarkdown(
      (await access.readRequest(location, saved.requestId))!,
    );
    expect(packet.meta['research'], false);
    // 省くと、欄を付けない（本体が印で見分ける）。
    const other = 'a1111111-2222-4333-8444-555555555555';
    final plain = await service.save(
      const CaptureDraft(operationId: other, text: '調べて: UPS'),
    );
    expect(
      parseMarkdown(
        (await access.readRequest(location, plain.requestId))!,
      ).meta.containsKey('research'),
      isFalse,
    );
    for (final wrong in const [
      CaptureDraft(
        operationId: 'a2222222-2222-4333-8444-555555555555',
        text: '調べて: UPS',
        kind: 'work-summary',
        research: false,
      ),
      CaptureDraft(
        operationId: 'a3333333-2222-4333-8444-555555555555',
        text: '調べて: UPS',
        kind: 'action',
        research: false,
      ),
      CaptureDraft(
        operationId: 'a4444444-2222-4333-8444-555555555555',
        text: '調べて: UPS',
        reference: true,
        research: true,
      ),
    ]) {
      await expectLater(service.save(wrong), throwsA(anything));
    }
    expect(access.writes, 2);
  });
  test('同じ操作の内容を変えると拒否し保存を増やさない', () async {
    await service.save(draft);
    await expectLater(
      service.save(const CaptureDraft(operationId: op, text: '変更')),
      throwsA(anything),
    );
    expect(access.writes, 1);
  });
  test('応答消失は同じREQのreadbackで保存を確認する', () async {
    access.loseResponse = true;
    expect((await service.save(draft)).saved, isTrue);
    expect((await service.confirm(op)).saved, isTrue);
    expect(access.writes, 1);
  });
  test('保存後に欠損・改変があっても再送せず確認待ち', () async {
    final result = await service.save(draft);
    await access.request(location, result.requestId).writeAsString('改変');
    expect((await service.confirm(op)).state, 'uncertain');
    await access.request(location, result.requestId).delete();
    expect((await service.save(draft)).state, 'uncertain');
    expect(access.writes, 1);
    expect((await service.pending()).single.operationId, op);
  });
  test('別Vaultの操作IDを利用できない', () async {
    await service.save(draft);
    await expectLater(
      CaptureService(access, const VaultLocation('two', '別')).save(draft),
      throwsA(anything),
    );
    expect(access.writes, 1);
  });
  test('同一Vaultを移動・再選択してhandleが変わっても確認操作を維持する', () async {
    final linked = BookmarkAccess();
    await linked.init();
    try {
      const old = VaultLocation(
        'old-bookmark',
        '旧名',
        identity: 'same-physical-vault',
      );
      const moved = VaultLocation(
        'new-bookmark',
        '新名',
        identity: 'same-physical-vault',
      );
      final result = await CaptureService(linked, old).save(draft);
      await linked.request(old, result.requestId).delete();
      expect(
        (await CaptureService(linked, old).confirm(op)).state,
        'uncertain',
      );
      final restarted = CaptureService(linked, moved);
      expect((await restarted.pending()).single.operationId, op);
      expect((await restarted.save(draft)).state, 'uncertain');
      expect(linked.writes, 1);
    } finally {
      await linked.directory.delete(recursive: true);
    }
  });
  test('壊れたjournalは新規保存を止め、本文をログへ出さない', () async {
    await access.writeState('aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee.json', '{');
    await expectLater(service.save(draft), throwsA(anything));
    expect(access.writes, 0);
  });
  test('書き終える前に止まった空のjournalは、新規保存を止めず同じ操作で保存し直せる', () async {
    // 以前のAndroidは最終名へ直接書いており、作成とfsyncの間で止まると空やNULだけのjournalが残った。
    // Inputへの書込はjournalのfsyncの後なので、この操作は何も送っていない。
    const other = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
    await access.writeState('$other.json', '');
    await access.writeState('$op.json', '\u0000' * 300);
    expect(await service.journalState(op), isNull);
    expect(await service.pending(), isEmpty);
    final result = await service.save(draft);
    expect(result.saved, isTrue);
    expect(access.writes, 1);
    expect(await service.journalState(op), 'saved');
    expect(
      (await service.save(
        const CaptureDraft(operationId: other, text: '別のメモ'),
      )).saved,
      isTrue,
    );
    expect(access.writes, 2);
  });
  test('保存を確かめたjournalは、再読込のたびに読み直さない', () async {
    const ops = [
      '11111111-1111-4111-8111-111111111111',
      '22222222-2222-4222-8222-222222222222',
      '33333333-3333-4333-8333-333333333333',
    ];
    for (final id in ops) {
      expect(
        (await service.save(
          CaptureDraft(operationId: id, text: 'メモ$id'),
        )).saved,
        isTrue,
      );
    }
    final counting = CountingAccess(access);
    final restarted = CaptureService(counting, location);
    expect(await restarted.pending(), isEmpty);
    expect(counting.reads, ops.length);
    counting.reads = 0;
    expect(await restarted.pending(), isEmpty);
    expect(await CaptureService(counting, location).pending(), isEmpty);
    expect(counting.reads, 0);
    // 書き直したjournal（受付が消えて不明に戻った）は、また読む。
    final journal = jsonDecode((await access.readState('${ops[0]}.json'))!);
    await access.request(location, journal['requestId']).delete();
    expect((await restarted.confirm(ops[0])).state, 'uncertain');
    expect((await restarted.pending()).single.operationId, ops[0]);
  });
  test('journalを先に書き、Input欠損でも新規書込をしない', () async {
    await service.save(draft);
    final journal = jsonDecode((await access.readState('$op.json'))!);
    await access.request(location, journal['requestId']).delete();
    final restarted = CaptureService(access, location);
    expect((await restarted.confirm(op)).state, 'uncertain');
    expect((await restarted.save(draft)).state, 'uncertain');
    expect(access.writes, 1);
  });
  test('Inputへ書けなかった操作は、依頼のファイルがないと確かめて破棄でき、新しい操作で送り直せる', () async {
    access.refuseWrite = true;
    final failed = await service.save(draft);
    expect((failed.state, failed.missing), ('uncertain', true));
    // 確認を繰り返しても、ファイルがないので保存済みにはならない（再送もしない）。
    final again = await service.confirm(op);
    expect((again.state, again.missing), ('uncertain', true));
    final waiting = (await service.pending()).single;
    expect((waiting.operationId, waiting.missing), (op, true));

    await service.discard(op);
    expect(await service.pending(), isEmpty);
    // 破棄した操作は、journalのない操作と同じく、新しい操作IDで送り直す。
    expect(await service.journalState(op), isNull);
    access.refuseWrite = false;
    final message = isA<StateError>().having(
      (e) => e.message,
      'message',
      contains('破棄済み'),
    );
    await expectLater(service.save(draft), throwsA(message));
    await expectLater(service.confirm(op), throwsA(message));
    expect(access.writes, 0);
    // 破棄は繰り返しても同じ。アプリを起動し直しても保存確認待ちに戻らない。
    await service.discard(op);
    final restarted = CaptureService(access, location);
    expect(await restarted.pending(), isEmpty);
    expect(await restarted.journalRequests(), isEmpty);
    const next = '99999999-2222-4333-8444-555555555555';
    final resent = await restarted.save(
      CaptureDraft(operationId: next, text: draft.text, project: draft.project),
    );
    expect(resent.saved, isTrue);
    expect(access.writes, 1);
    expect(await access.readRequest(location, failed.requestId), isNull);
  });
  test('依頼のファイルがある・あるかを確かめられない操作は破棄できない', () async {
    // 書けたが応答が届かず、読み返しもできなかった（結果不明）。
    access
      ..loseResponse = true
      ..unreadableRequests = true;
    final lost = await service.save(draft);
    expect((lost.state, lost.missing), ('uncertain', false));
    expect((await service.pending()).single.missing, isFalse);
    await expectLater(
      service.discard(op),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('確かめられない'),
        ),
      ),
    );
    // 読めるようになると、届いていた依頼は破棄できず、確認で保存済みになる。
    access.unreadableRequests = false;
    expect((await service.pending()).single.missing, isFalse);
    await expectLater(
      service.discard(op),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('保存されています'),
        ),
      ),
    );
    expect((await service.confirm(op)).saved, isTrue);
    await expectLater(service.discard(op), throwsStateError);
    expect(await service.journalState(op), 'saved');
    // 別のVaultの操作は破棄できない。
    await expectLater(
      CaptureService(access, const VaultLocation('two', '別')).discard(op),
      throwsStateError,
    );
  });
  test('出来事の日付は、本体が示すさかのぼれる日数で確かめる', () async {
    final old = addScheduleDays(hubToday(), -400);
    await expectLater(
      service.save(CaptureDraft(operationId: op, text: '本文', happenedOn: old)),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('365日前まで'),
        ),
      ),
    );
    expect(access.writes, 0);
    await service.save(
      CaptureDraft(
        operationId: op,
        text: '本文',
        happenedOn: old,
        maxBackdateDays: 730,
      ),
    );
    expect(access.writes, 1);
  });

  test('空・超過・不正project/UUIDを保存しない', () async {
    for (final bad in [
      const CaptureDraft(operationId: op, text: '  '),
      CaptureDraft(operationId: op, text: 'あ' * 8001),
      const CaptureDraft(operationId: '../', text: '本文'),
      const CaptureDraft(operationId: op, text: '本文', project: '../outside'),
    ]) {
      await expectLater(service.save(bad), throwsA(anything));
    }
    expect(access.writes, 0);
  });
}

/// 状態ファイルの読み出し回数を数える（ネイティブ呼び出しの回数の代わり）。
class CountingAccess extends TempAccess {
  CountingAccess(TempAccess base) {
    directory = base.directory;
  }
  int reads = 0;
  @override
  Future<String?> readState(String name) {
    reads++;
    return super.readState(name);
  }
}
