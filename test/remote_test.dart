import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/remote/hub_api.dart';
import 'package:context_hub_client/remote/remote_vault_access.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'remote_hub.dart';

final id1 = 'REQ-${'1' * 32}', id2 = 'REQ-${'2' * 32}';
const op = '11111111-2222-4333-8444-555555555555';

void main() {
  late Directory directory;
  late FakeHub hub;
  late DateTime now;
  late RemoteVaultAccess access;
  RemoteVaultAccess open() => remoteAccess(hub, directory, clock: () => now);
  Future<VaultLocation> connect() => access.connect(hubUrl, hubToken);
  File outbox(String id) =>
      File('${directory.path}/vaults/${hub.vaultId}/outbox/$id.json');

  setUp(() {
    directory = tempDirectory();
    hub = FakeHub({'10_projects/a/NOW.md': 'いま', 'POLICY.md': '方針'});
    now = DateTime.utc(2026, 12, 30, 3);
    access = open();
  });
  tearDown(() => directory.deleteSync(recursive: true));

  /// 裏で送っている分が終わるまで待つ。
  Future<void> settle() => pumpEventQueue(times: 60);

  group('読む', () {
    test('変わった記録だけを受け取り、変わらなければ同じ印のまま', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      expect(at.identity, hub.vaultId);
      expect(first.files, hub.files);
      hub.files['10_projects/a/NOW.md'] = 'つぎ';
      hub.files.remove('POLICY.md');
      final second = await access.refreshSnapshot(at, first);
      expect(second.files, {'10_projects/a/NOW.md': 'つぎ'});
      expect(second.stamps, isNot(first.stamps));
      final third = await access.refreshSnapshot(at, second);
      expect(third.stamps, second.stamps);
      expect(hub.sizes, [2, 1, 0]);
    });

    test('差分を当てた指紋が合わなければ全部を受け取り直し、それでも合わなければ前の写しのまま知らせる', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub.wrongDigests = 1;
      await access.refreshSnapshot(at, first);
      expect(hub.sizes, [2, 0, 2]);
      expect(access.status.value.problem, isNull);
      hub
        ..wrongDigests = 2
        ..files['POLICY.md'] = '別の方針';
      final kept = await access.refreshSnapshot(at, first);
      expect(kept.files['POLICY.md'], '方針');
      expect(access.status.value.problem, contains('一致しません'));
    });

    test('つながらなければ前の写しを、受け取った時刻を付けて出す', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      final received = now;
      hub.offline = true;
      now = now.add(const Duration(hours: 2));
      final kept = await access.refreshSnapshot(at, first);
      expect(kept.files, first.files);
      expect(kept.warnings, isEmpty);
      expect(kept.loadedAt, received);
      expect(access.status.value.problem, 'つながりません');
      expect(access.status.value.contactAt, received);
    });

    test('写しがなく、つながらないときは、理由を出して失敗する', () async {
      final at = await connect();
      hub.offline = true;
      await expectLater(
        access.readSnapshot(at),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'つながりません'),
        ),
      );
    });

    test('起動し直した最初の1回は、つながるのを待たずに写しを出す', () async {
      final at = await connect();
      await access.readSnapshot(at);
      hub.calls.clear();
      access = open();
      expect((await access.readSnapshot(at)).files, hub.files);
      expect(hub.calls, isEmpty);
      expect(access.takeOpenedFromCopy(), isTrue);
      expect(access.takeOpenedFromCopy(), isFalse);
      await access.readSnapshot(at);
      expect(hub.calls, ['snapshot']);
    });

    test('つながらなかった直後の確認の読み直しは待たせず、しばらくたてば試す', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub.offline = true;
      await access.refreshSnapshot(at, first);
      hub
        ..offline = false
        ..calls.clear();
      await access.readSnapshot(at);
      expect(hub.calls, isEmpty);
      now = now.add(RemoteVaultAccess.retryAfter);
      await access.readSnapshot(at);
      expect(hub.calls, ['snapshot']);
      expect(access.status.value.problem, isNull);
    });

    test('つなぐ先が別のVaultに変わったら、記録を混ぜない', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub
        ..vaultId = 'VLT-${'b' * 32}'
        ..files['POLICY.md'] = '別のVault';
      final kept = await access.refreshSnapshot(at, first);
      expect(kept.files['POLICY.md'], '方針');
      expect(access.status.value.problem, contains('別のVault'));
    });

    test('別のVaultにつなぎ直したら前の写しは消し、未送信の依頼は残す', () async {
      final before = hub.vaultId, at = await connect();
      await access.readSnapshot(at);
      hub.offline = true;
      await access.writeRequest(at, id1, '未送信');
      await settle();
      hub
        ..offline = false
        ..vaultId = 'VLT-${'b' * 32}';
      final next = await connect();
      await access.readSnapshot(next);
      final old = '${directory.path}/vaults/$before';
      expect(File('$old/mirror.json').existsSync(), isFalse);
      expect(File('$old/outbox/$id1.json').existsSync(), isTrue);
      expect(hub.files, isNot(contains('Input/$id1.md')));
      expect(access.status.value.unsent, 0);
    });
  });

  group('送る', () {
    test('端末に残してから送り、次に受け取った記録に取り込まれたら控えを消す', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      await access.writeRequest(at, id1, '依頼');
      expect(outbox(id1).existsSync(), isTrue);
      expect(await access.readRequest(at, id1), '依頼');
      await settle();
      expect(hub.files['Input/$id1.md'], '依頼');
      expect(access.status.value.unsent, 0);
      final next = await access.refreshSnapshot(at, first);
      expect(next.files['Input/$id1.md'], '依頼');
      expect(outbox(id1).existsSync(), isFalse);
      expect(await access.readRequest(at, id1), '依頼');
      expect(hub.calls.where((c) => c == 'send $id1'), hasLength(1));
    });

    test('つながらない間に書いたものは、起動し直した後も残り、書いた順に送る', () async {
      final at = await connect();
      await access.readSnapshot(at);
      hub.offline = true;
      await access.writeRequest(at, id2, '先');
      now = now.add(const Duration(minutes: 1));
      await access.writeRequest(at, id1, '後');
      await settle();
      expect(access.status.value.unsent, 2);
      access = open();
      final kept = await access.readSnapshot(at);
      expect(kept.files['Input/$id2.md'], '先');
      expect(access.status.value.unsent, 2);
      hub
        ..offline = false
        ..calls.clear();
      await access.refreshSnapshot(at, kept);
      expect(hub.calls, ['send $id2', 'send $id1', 'snapshot']);
      expect(access.status.value.unsent, 0);
    });

    test('返事が途切れたら同じ内容を送り直し、二重にしない', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub.loseReply = true;
      await access.writeRequest(at, id1, '依頼');
      await settle();
      expect(hub.files['Input/$id1.md'], '依頼');
      expect(access.status.value.unsent, 1);
      hub.loseReply = false;
      final next = await access.refreshSnapshot(at, first);
      expect(next.files.keys.where((p) => p.startsWith('Input/')), [
        'Input/$id1.md',
      ]);
      expect(access.status.value.unsent, 0);
    });

    test('断られた依頼は送り直さず、残して知らせ、端末の中で取り下げられる', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub.refuse = true;
      await access.writeRequest(at, id1, '依頼');
      await settle();
      hub
        ..refuse = false
        ..calls.clear();
      final next = await access.refreshSnapshot(at, first);
      expect(hub.calls, ['snapshot']);
      expect(next.files['Input/$id1.md'], '依頼');
      expect(access.status.value.refused, 1);
      expect(access.status.value.refusal, '受け付けません');
      expect(access.status.value.problem, isNull);
      expect(await access.withdrawRequest(at, id1, digest('依頼')), 'withdrawn');
      expect(access.status.value.unsent, 0);
    });

    test('同じ受付IDでは書き直さない', () async {
      final at = await connect();
      await access.readSnapshot(at);
      await access.writeRequest(at, id1, '依頼');
      await expectLater(
        access.writeRequest(at, id1, '別の依頼'),
        throwsStateError,
      );
      expect(await access.readRequest(at, id1), '依頼');
    });

    test('読めない控えは、送らず・消さずに知らせる', () async {
      final at = await connect();
      await access.readSnapshot(at);
      outbox(id1)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('{こわれた');
      access = open();
      final kept = await access.readSnapshot(at);
      await access.refreshSnapshot(at, kept);
      expect(access.status.value.refused, 1);
      expect(outbox(id1).existsSync(), isTrue);
      await expectLater(access.readRequest(at, id1), throwsStateError);
      await expectLater(
        access.withdrawRequest(at, id1, digest('依頼')),
        throwsStateError,
      );
    });
  });

  group('取り下げる', () {
    test('届いていないと分かっている依頼は、つながらなくても取り下げられる', () async {
      final at = await connect();
      await access.readSnapshot(at);
      hub.offline = true;
      await access.writeRequest(at, id1, '依頼');
      await settle();
      expect(await access.withdrawRequest(at, id1, digest('別')), 'changed');
      expect(await access.withdrawRequest(at, id1, digest('依頼')), 'withdrawn');
      expect(await access.readRequest(at, id1), isNull);
      expect(outbox(id1).existsSync(), isFalse);
      hub.offline = false;
      now = now.add(const Duration(minutes: 1));
      await access.readSnapshot(at);
      expect(hub.files, isNot(contains('Input/$id1.md')));
    });

    test('届いたかもしれない依頼は、窓口に聞けなければ取り下げたことにしない', () async {
      final at = await connect();
      await access.readSnapshot(at);
      hub.loseReply = true;
      await access.writeRequest(at, id1, '依頼');
      await settle();
      hub
        ..loseReply = false
        ..offline = true;
      await expectLater(
        access.withdrawRequest(at, id1, digest('依頼')),
        throwsStateError,
      );
      expect(await access.readRequest(at, id1), '依頼');
      hub.offline = false;
      expect(await access.withdrawRequest(at, id1, digest('依頼')), 'withdrawn');
      expect(hub.files, isNot(contains('Input/$id1.md')));
    });

    test('受け付けが始まっていれば、そのまま残す', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      await access.writeRequest(at, id1, '依頼');
      await settle();
      await access.refreshSnapshot(at, first);
      hub.started.add(id1);
      expect(await access.withdrawRequest(at, id1, digest('依頼')), 'started');
      expect(await access.readRequest(at, id1), '依頼');
      hub.started.clear();
      expect(await access.withdrawRequest(at, id1, digest('依頼')), 'withdrawn');
      expect(await access.readRequest(at, id1), isNull);
    });
  });

  group('つなぐ', () {
    test('合鍵が違えば、前の合鍵を残したまま失敗する', () async {
      await connect();
      await expectLater(
        access.connect(hubUrl, 'wrong-token-0123456789abcdef'),
        throwsStateError,
      );
      expect(await access.token.read(), hubToken);
      // 空のままなら、前に入れた合鍵を使う。
      expect((await access.connect(hubUrl, '')).identity, hub.vaultId);
    });

    test('合鍵と記録を平文で流すURLは受け付けない', () {
      expect(parseHubUrl(' mac.example.ts.net/ ').toString(), 'https://mac.example.ts.net');
      expect(parseHubUrl('https://a.example/hub/').toString(), 'https://a.example/hub');
      expect(parseHubUrl('http://127.0.0.1:8787').port, 8787);
      for (final bad in [
        '',
        'http://mac.example.ts.net',
        'ftp://a.example',
        'https://u:p@a.example',
        'https://a.example/?q=1',
      ]) {
        expect(() => parseHubUrl(bad), throwsFormatException, reason: bad);
      }
    });
  });

  test('端末の状態ファイルは、決まった名前だけを読み書きする', () async {
    await access.writeState('settings.json', '{}');
    await access.writeState('$op.json', '{"a":1}', exclusive: true);
    await expectLater(
      access.writeState('$op.json', '{"a":2}', exclusive: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(await access.readState('$op.json'), '{"a":1}');
    expect(await access.listJournals(), ['$op.json']);
    expect(await access.readState('drafts.json'), isNull);
    for (final bad in ['../a.json', 'other.json', '']) {
      await expectLater(access.readState(bad), throwsFormatException);
    }
  });

  test('画面の操作: つなぐ・つながらないまま保存・つながったら届く・取り下げる', () async {
    hub = FakeHub(fixtureFiles());
    access = open();
    final c = HubController(access, sampleLoader: () async => fixtureFiles());
    addTearDown(c.dispose);
    await c.connectRemote(hubUrl, hubToken);
    expect(c.error, isNull);
    expect(c.repository!.projects, isNotEmpty);
    hub.offline = true;
    final saved = await c.save(
      const CaptureDraft(operationId: op, text: '圏外で書いたメモ'),
    );
    expect(saved.saved, isTrue);
    await settle();
    expect(c.remote!.status.value.unsent, 1);
    expect(c.pending, isEmpty);
    await c.reload();
    expect(c.error, isNull);
    expect(c.repository!.snapshot.files, contains('Input/${saved.requestId}.md'));
    hub.offline = false;
    await c.reload();
    expect(hub.files, contains('Input/${saved.requestId}.md'));
    expect(c.remote!.status.value.unsent, 0);
    await c.withdrawRequest(saved.requestId);
    expect(hub.files, isNot(contains('Input/${saved.requestId}.md')));

    // 起動し直すと、写しで先に開いてから受け取り直す。
    access = open();
    final again = HubController(
      access,
      sampleLoader: () async => fixtureFiles(),
    );
    addTearDown(again.dispose);
    hub.calls.clear();
    await again.restore();
    expect(again.repository!.projects, isNotEmpty);
    await settle();
    expect(hub.calls, contains('snapshot'));
  });

  test('サンプルは端末の中だけで読み書きする', () async {
    final at = await access.sampleVault({'POLICY.md': '架空'});
    await access.writeRequest(at, id1, '依頼');
    expect((await access.readSnapshot(at)).files, {
      'POLICY.md': '架空',
      'Input/$id1.md': '依頼',
    });
    expect(await access.withdrawRequest(at, id1, digest('依頼')), 'withdrawn');
    expect(await access.readRequest(at, id1), isNull);
    expect(hub.calls, isEmpty);
  });

  group('HTTP', () {
    late HttpServer server;
    late void Function(HttpRequest request) reply;
    late HttpHubApi api;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) => reply(r));
      api = HttpHubApi(
        Uri.parse('http://127.0.0.1:${server.port}'),
        hubToken,
        replyTimeout: const Duration(milliseconds: 300),
      );
    });
    tearDown(() => server.close(force: true));
    void json(HttpRequest r, int status, Object body) {
      r.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body))
        ..close();
    }

    Matcher fails(String text, {bool refused = false, bool sent = true}) =>
        throwsA(
          isA<HubApiException>()
              .having((e) => e.message, 'message', contains(text))
              .having((e) => e.refused, 'refused', refused)
              .having((e) => e.sent, 'sent', sent),
        );

    test('合鍵を付けて送り、転送には従わない', () async {
      final seen = <String>[];
      reply = (r) {
        seen.add('${r.method} ${r.uri} ${r.headers.value('authorization')}');
        r.response
          ..statusCode = 302
          ..headers.set('location', 'http://127.0.0.1:${server.port}/other')
          ..close();
      };
      await expectLater(api.info(), fails('応答 302'));
      expect(seen, ['GET /v1/info Bearer $hubToken']);
    });

    test('失敗を、送り直せるものと送り直せないものに分ける', () async {
      for (final (status, code, text, refused) in [
        (401, 'unauthorized', '合鍵が違います', false),
        (503, 'not_ready', '合鍵がまだありません', false),
        (503, 'busy', '処理中', false),
        (409, 'conflict', '別の依頼', true),
        (400, 'invalid', '依頼の形', true),
        (413, 'too_large', '大きすぎ', true),
        (500, 'failed', '処理できません', false),
        (400, 'proxy', '応答 400', false),
      ]) {
        reply = (r) => json(r, status, {'error': code, 'message': '本文'});
        await expectLater(
          api.send(id1, '依頼'),
          fails(text, refused: refused),
          reason: code,
        );
      }
      reply = (r) => json(r, 200, {'api': 2, 'result': 'same'});
      await expectLater(api.send(id1, '依頼'), fails('版'));
      reply = (r) => json(r, 200, {'api': 1, 'result': '?'});
      await expectLater(api.send(id1, '依頼'), fails('返事を読めません'));
    });

    test('返事がなければ途中で切れたとし、つなぐ前の失敗とは分ける', () async {
      reply = (_) {};
      await expectLater(api.info(), fails('途中で切れました'));
      await server.close(force: true);
      await expectLater(api.info(), fails('つながりません', sent: false));
    });
  });
}
