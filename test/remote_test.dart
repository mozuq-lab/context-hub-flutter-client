import 'dart:convert';
import 'dart:io';

import 'package:context_hub_client/app/controller.dart';
import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/remote/hub_api.dart';
import 'package:context_hub_client/remote/remote_vault_access.dart';
import 'package:context_hub_client/storage/capture_service.dart';
import 'package:context_hub_client/storage/draft_store.dart';
import 'package:context_hub_client/storage/vault_access.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';
import 'next_vault.dart';
import 'remote_hub.dart';

final id1 = 'REQ-${'1' * 32}', id2 = 'REQ-${'2' * 32}';
const op = '11111111-2222-4333-8444-555555555555';
const _seeds = [Seed('会場の見積もりを頼む'), Seed('案内の文を直す', day: 3)];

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
  Future<void> settle() => access.idle();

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
      expect(access.status.value.elsewhere, 1);
    });

    test('Mac miniがVaultを読めない間は、写しを空にしない', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub.unreadable = true;
      final kept = await access.refreshSnapshot(at, first);
      expect(kept.files, first.files);
      expect(access.status.value.problem, contains('読めません'));
      access = open();
      expect((await access.readSnapshot(at)).files, first.files);
    });
  });

  group('送る', () {
    test('前のVaultあての依頼を、同じ先に作り直された別のVaultへ送らない', () async {
      final at = await connect();
      final first = await access.readSnapshot(at);
      hub.offline = true;
      await access.writeRequest(at, id1, '前のVaultあて');
      await settle();
      hub
        ..offline = false
        ..vaultId = 'VLT-${'b' * 32}';
      await access.refreshSnapshot(at, first);
      expect(hub.files, isNot(contains('Input/$id1.md')));
      expect(access.status.value.unsent, 1);
    });

    test('1件が窓口で失敗し続けても、記録は受け取る', () async {
      final at = await connect(), first = await access.readSnapshot(at);
      hub.failWrites = true;
      await access.writeRequest(at, id1, '依頼');
      await settle();
      hub.files['POLICY.md'] = '新しい方針';
      final next = await access.refreshSnapshot(at, first);
      expect(next.files['POLICY.md'], '新しい方針');
      expect(next.files['Input/$id1.md'], '依頼');
      expect(access.status.value.problem, '処理できません');
      hub.failWrites = false;
      await access.refreshSnapshot(at, next);
      expect(access.status.value.unsent, 0);
      expect(access.status.value.problem, isNull);
    });

    test('自動の読み込みを切っていても、つながったら送れる', () async {
      final at = await connect();
      await access.readSnapshot(at);
      hub.offline = true;
      await access.writeRequest(at, id1, '依頼');
      await settle();
      hub.offline = false;
      await access.sendWaiting();
      expect(hub.files, contains('Input/$id1.md'));
      hub.calls.clear();
      await access.sendWaiting();
      expect(hub.calls, isEmpty);
    });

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
      expect(access.status.value.broken, 1);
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

  test('取り下げの返事が届かなければ、確かめられないと答え、起動し直しても送り直さずに続きを行う', () async {
    final at = await connect();
    await access.readSnapshot(at);
    await access.writeRequest(at, id1, '依頼');
    await settle();
    hub.loseReply = true;
    await expectLater(
      access.withdrawRequest(at, id1, digest('依頼')),
      throwsStateError,
    );
    expect(hub.files, isNot(contains('Input/$id1.md')));
    await expectLater(access.readRequest(at, id1), throwsStateError);
    hub.loseReply = false;
    access = open();
    final kept = await access.readSnapshot(at);
    hub.calls.clear();
    await access.refreshSnapshot(at, kept);
    expect(hub.calls, ['withdraw $id1', 'snapshot']);
    expect(hub.files, isNot(contains('Input/$id1.md')));
    expect(await access.readRequest(at, id1), isNull);
    expect(outbox(id1).existsSync(), isFalse);
  });

  test('取り下げの結果が分からない間は、残っているかもしれない依頼として一覧に出す', () async {
    final at = await connect();
    await access.readSnapshot(at);
    // 届いたが、まだ受け取った記録には載っていない依頼。
    hub.loseReply = true;
    await access.writeRequest(at, id1, '依頼');
    await settle();
    hub
      ..loseReply = false
      ..loseRequest = true;
    await expectLater(
      access.withdrawRequest(at, id1, digest('依頼')),
      throwsStateError,
    );
    expect(hub.files['Input/$id1.md'], '依頼');
    final kept = await access.readSnapshot(at);
    expect(kept.files['Input/$id1.md'], '依頼');
    // つながって取り下げが済めば、一覧からも消える。
    hub.loseRequest = false;
    final next = await access.refreshSnapshot(at, kept);
    expect(hub.files, isNot(contains('Input/$id1.md')));
    expect(next.files, isNot(contains('Input/$id1.md')));
  });

  test('取り下げの返事が切れた後、つながらないまま取り下げ直しても、送り直さない', () async {
    final at = await connect();
    await access.readSnapshot(at);
    await access.writeRequest(at, id1, '依頼');
    await settle();
    hub.loseReply = true;
    await expectLater(
      access.withdrawRequest(at, id1, digest('依頼')),
      throwsStateError,
    );
    hub
      ..loseReply = false
      ..offline = true;
    // もう一度頼んだ取り下げが届かないと分かっても、前の取り下げは行われたかもしれない。
    await expectLater(
      access.withdrawRequest(at, id1, digest('依頼')),
      throwsStateError,
    );
    await expectLater(access.readRequest(at, id1), throwsStateError);
    hub.offline = false;
    access = open();
    hub.calls.clear();
    await access.refreshSnapshot(at, await access.readSnapshot(at));
    expect(hub.calls, ['withdraw $id1', 'snapshot']);
    expect(hub.files, isNot(contains('Input/$id1.md')));
    expect(await access.readRequest(at, id1), isNull);
    expect(outbox(id1).existsSync(), isFalse);
  });

  test('窓口が消した後に端末へ書けなくても、取り下げた依頼を送り直さない', () async {
    final at = await connect();
    await access.readSnapshot(at);
    await access.writeRequest(at, id1, '依頼');
    await settle();
    await access.refreshSnapshot(at, await access.readSnapshot(at));
    // 写しの置き場をふさいで、窓口が消した後の書き込みだけを失敗させる。
    final mirror = File('${outbox(id1).parent.parent.path}/mirror.json');
    final kept = mirror.readAsStringSync();
    mirror.deleteSync();
    Directory('${mirror.path}/x').createSync(recursive: true);
    await expectLater(
      access.withdrawRequest(at, id1, digest('依頼')),
      throwsA(anything),
    );
    Directory(mirror.path).deleteSync(recursive: true);
    mirror.writeAsStringSync(kept);
    access = open();
    await access.refreshSnapshot(at, await access.readSnapshot(at));
    expect(hub.files, isNot(contains('Input/$id1.md')));
    expect(await access.readRequest(at, id1), isNull);
  });

  test('反映待ちのメモの編集で、前の依頼の取り下げの返事が届かなくても、書き直した方は残る', () async {
    hub = FakeHub(fixtureFiles());
    access = open();
    final c = HubController(access, sampleLoader: () async => fixtureFiles());
    addTearDown(c.dispose);
    await c.connectRemote(hubUrl, hubToken);
    final old = await c.save(
      const CaptureDraft(operationId: op, text: '前の文'),
    );
    await settle();
    await c.reload();
    final service = CaptureService(access, c.location!);
    const again = '21111111-2222-4333-8444-555555555555';
    final next = await service.saveRewrite(again, old.requestId, '書き直した文');
    await settle();
    hub.loseReply = true;
    await service.retireOriginal(again, old.requestId);
    hub.loseReply = false;
    await c.reload();
    expect(hub.files, isNot(contains('Input/${old.requestId}.md')));
    expect(hub.files['Input/${next.requestId}.md'], contains('書き直した文'));
  });

  // 頼んだことが届いて返事だけが切れたときと、届く前に切れたとき。端末からは見分けられない。
  for (final reached in [true, false]) {
    test(
      '書き直した方を取り消した結果が分からなくても、前の依頼を消さない（${reached ? '届いていた' : '届いていない'}とき）',
      () async {
        hub = FakeHub(fixtureFiles());
        access = open();
        final c = HubController(
          access,
          sampleLoader: () async => fixtureFiles(),
        );
        addTearDown(c.dispose);
        await c.connectRemote(hubUrl, hubToken);
        final old = await c.save(
          const CaptureDraft(operationId: op, text: '前の文'),
        );
        await settle();
        final before = 'Input/${old.requestId}.md';
        late String after;
        // 書き直した方を送り、前の依頼を取り下げる前に、本人が書き直した方を取り消す。
        await c.holdRewrites(() async {
          final next = await CaptureService(access, c.location!).saveRewrite(
            '21111111-2222-4333-8444-555555555555',
            old.requestId,
            '書き直した文',
          );
          after = 'Input/${next.requestId}.md';
          await settle();
          await c.reload();
          expect(hub.files.keys, containsAll([before, after]));
          hub
            ..loseReply = reached
            ..loseRequest = !reached;
          await expectLater(
            c.withdrawRequest(next.requestId),
            throwsA(isA<WithdrawUnsureError>()),
          );
        });
        await c.reload();
        expect(hub.files.keys, contains(before));
        // つながったら、取り消しの続きだけを行う。開き直しても同じ。
        hub
          ..loseReply = false
          ..loseRequest = false;
        access = open();
        final again = HubController(
          access,
          sampleLoader: () async => fixtureFiles(),
        );
        addTearDown(again.dispose);
        await again.activate(c.location!);
        await again.reload();
        expect(hub.files.keys, isNot(contains(after)));
        expect(hub.files[before], contains('前の文'));
        // 前の依頼は、まだ取り消していないメモとして、編集し直せる。
        final edited = await again.rewritePending(
          '31111111-2222-4333-8444-555555555555',
          old.requestId,
          'もう一度書き直した文',
        );
        await settle();
        await again.reload();
        expect(hub.files.keys, isNot(contains(before)));
        expect(
          hub.files['Input/${edited.requestId}.md'],
          contains('もう一度書き直した文'),
        );
      },
    );
  }

  group('書き直しの後始末', () {
    late HubController c;
    const first = '21111111-2222-4333-8444-555555555555',
        second = '31111111-2222-4333-8444-555555555555';
    final sent = CaptureServiceCapture.requestOf(first);

    /// 窓口につなぎ、メモを1件送ったところまで。
    Future<String> memo(String text) async {
      hub = FakeHub(fixtureFiles());
      access = open();
      c = HubController(access, sampleLoader: () async => fixtureFiles());
      addTearDown(c.dispose);
      await c.connectRemote(hubUrl, hubToken);
      final saved = await c.save(CaptureDraft(operationId: op, text: text));
      await settle();
      await c.reload();
      return saved.requestId;
    }

    /// 本体が、依頼[id]を受け取ったか、理由を付けて断った。
    void answer(String id, {required bool taken}) {
      final path = 'Input/$id.md', hash = digest(hub.files[path]!);
      hub.files[taken
          ? '90_system/intake/$id.json'
          : '90_system/intake-errors/${digest(path)}.json'] = jsonEncode({
        'schema_version': 1,
        'path': path,
        if (taken) ...{
          'request_id': id,
          'operation': 'capture',
          'request_hash': hash,
          'status': 'accepted',
          'accepted_at': '2026-12-30T00:00:00Z',
          'result': {
            'inputId': 'IN-01M2DSFVQM00000000000000AA',
            'deduped': false,
          },
        } else ...{
          'file_hash': hash,
          'status': 'error',
          'code': '項目が見つかりません。',
          'reason': {'code': 'item-missing'},
          'updated_at': '2026-12-30T00:00:00Z',
        },
      });
    }

    Iterable<String> left() =>
        hub.files.keys.where((k) => k.startsWith('Input/'));
    String path(String id) => 'Input/$id.md';
    Matcher says(Type type, String text) => throwsA(
      isA<StateError>()
          .having((e) => e.runtimeType, 'type', type)
          .having((e) => e.message, 'message', contains(text)),
    );

    test('編集をやめるときに、編集した方を消せたか分からなければ、残ったとは言わず、消えてから保存し直せる', () async {
      final before = await memo('前の文');
      // 前の依頼は、処理中で取り下げられない。編集した方は、消えた後に返事が切れる。
      hub.withdrawFailures.addAll({
        before: HubFailure.notDone,
        sent: HubFailure.lost,
      });
      await expectLater(
        c.rewritePending(first, before, '編集した文'),
        says(RewriteDropped, '取り消せたか、まだ確かめられません。'),
      );
      expect(left(), [path(before)]);
      // 分からない間は、もう1件送らせない（受け取られていれば、2件になる）。
      await expectLater(
        c.rewritePending(second, before, '編集した文'),
        says(StateError, '前の編集の取り消しが、まだ終わっていません。'),
      );
      expect(left(), [path(before)]);
      hub.withdrawFailures.clear();
      final edited = await c.rewritePending(second, before, '編集した文');
      await settle();
      await c.reload();
      expect(left(), [path(edited.requestId)]);
      expect(hub.files[path(edited.requestId)], contains('編集した文'));
    });

    test('編集する前のメモが受け取られていて、編集した方を消せたか分からなくても、受け取り後の編集に進める', () async {
      final before = await memo('前の文');
      hub
        ..started.add(before)
        ..withdrawFailures[sent] = HubFailure.lost;
      await expectLater(
        c.rewritePending(first, before, '編集した文'),
        says(RewriteDropped, '取り消せたか、まだ確かめられません。'),
      );
      expect(left(), [path(before)]);
      hub.withdrawFailures.clear();
      await expectLater(
        c.rewritePending(second, before, '編集した文'),
        throwsA(isA<RequestTakenError>()),
      );
      await settle();
      expect(left(), [path(before)]);
    });

    test('書き直した方を取り消せたか分からないうちに受け取られていたら、送ったものとして、前の依頼だけを片付ける', () async {
      final before = await memo('前の文');
      answer(before, taken: false);
      await c.reload();
      await c.holdRewrites(() async {
        await c.save(
          CaptureDraft(operationId: first, text: '書き直した文', replaces: before),
        );
        await settle();
        await c.reload();
        hub.loseRequest = true;
        await expectLater(
          c.withdrawRequest(sent),
          throwsA(isA<WithdrawUnsureError>()),
        );
      });
      hub
        ..loseRequest = false
        ..started.add(sent);
      answer(sent, taken: true);
      await c.reload();
      await settle();
      expect(left(), [path(sent)]);
    });

    test('「片付ける」の返事が届かなくても、書き直しかけた文を端末に残さない', () async {
      final before = await memo('前の文');
      answer(before, taken: false);
      await c.reload();
      final key = c.draftKey(refused: before)!;
      await c.drafts.write(
        key,
        WritingDraft(text: '書きかけた文', updatedAt: DateTime.now()),
      );
      hub.withdrawFailures[before] = HubFailure.lost;
      await expectLater(
        c.withdrawRequest(before),
        throwsA(isA<WithdrawUnsureError>()),
      );
      expect(await c.drafts.read(key), isNull);
      hub.withdrawFailures.clear();
      await c.reload();
      expect(left(), isEmpty);
    });

    test('つながらずに片付けられなかった前の依頼は、つながったら、開き直さなくても片付ける', () async {
      final before = await memo('前の文');
      answer(before, taken: false);
      await c.reload();
      hub.offline = true;
      await c.save(
        CaptureDraft(operationId: first, text: '書き直した文', replaces: before),
      );
      await settle();
      await c.reload();
      await c.reload();
      expect(left(), [path(before)]);
      hub.offline = false;
      await c.reload();
      await c.reload();
      expect(left(), [path(sent)]);
      expect(hub.files[path(sent)], contains('書き直した文'));
    });
  });

  test('つながらない間は、写しを確かめ済みとしてコピーさせない', () async {
    hub = FakeHub(fixtureFiles());
    access = open();
    final c = HubController(access, sampleLoader: () async => fixtureFiles());
    addTearDown(c.dispose);
    await c.connectRemote(hubUrl, hubToken);
    expect(await c.context('context-hub'), isNotEmpty);
    hub.offline = true;
    await expectLater(c.context('context-hub'), throwsStateError);
  });

  group('つなぐ', () {
    test('前の合鍵を、別の宛先へは送らない', () async {
      await connect();
      hub.calls.clear();
      await expectLater(
        access.connect('https://other.example.ts.net', ''),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', '合鍵を入れてください。'),
        ),
      );
      expect(hub.calls, isEmpty);
    });

    test('つなぐ先を替えたら、残っていたやり取りでも、新しい合鍵を前の宛先へ渡さない', () async {
      const other = 'other-token-0123456789abcdefghi';
      final next = FakeHub({'POLICY.md': '別の方針'})
            ..vaultId = 'VLT-${'b' * 32}'
            ..token = other,
          used = <(String, String)>{};
      access = RemoteVaultAccess(
        directory: () async => directory,
        token: MemorySecret(),
        api: (url, token) {
          used.add((url.host, token));
          return (url.host.startsWith('next') ? next : hub).api(url, token);
        },
      );
      final at = await connect();
      await access.readSnapshot(at);
      await access.connect('https://next.example.ts.net', other);
      // 替える前に始めていた読み込みと保存。
      await expectLater(access.readSnapshot(at), throwsStateError);
      await access.writeRequest(at, id1, '依頼');
      await settle();
      expect(used, {
        ('mac-mini.example.ts.net', hubToken),
        ('next.example.ts.net', other),
      });
      expect(hub.files.keys, isNot(contains('Input/$id1.md')));
      // 前の先へつなぎ直せば、送る。
      final back = await connect();
      await access.readSnapshot(back);
      await settle();
      expect(hub.files['Input/$id1.md'], '依頼');
      expect(next.files.keys, ['POLICY.md']);
    });

    test('別のVaultへつなぐ前に、変えたばかりの好みを、前の先へ送る', () async {
      const other = 'other-token-0123456789abcdefghi';
      hub = FakeHub(nextVault(_seeds));
      final next = FakeHub(nextVault(_seeds))
            ..vaultId = 'VLT-${'b' * 32}'
            ..token = other,
          used = <(String, String)>{};
      access = RemoteVaultAccess(
        directory: () async => directory,
        token: MemorySecret(),
        api: (url, token) {
          used.add((url.host, token));
          return (url.host.startsWith('next') ? next : hub).api(url, token);
        },
      );
      final c = HubController(access, sampleLoader: () async => fixtureFiles());
      addTearDown(c.dispose);
      await c.connectRemote(hubUrl, hubToken);
      await c.enablePreferenceSync(useVault: false);
      await settle();
      Iterable<String> requests(FakeHub hub) =>
          hub.files.keys.where((path) => path.startsWith('Input/REQ-'));
      expect(requests(hub), isEmpty);
      await c.setToday('context-hub', seedKey(_seeds, 0), true);
      await c.connectRemote('https://next.example.ts.net', other);
      await settle();
      expect(requests(hub), hasLength(1));
      expect(requests(next), isEmpty);
      expect(used, {
        ('mac-mini.example.ts.net', hubToken),
        ('next.example.ts.net', other),
      });
      expect(c.location!.identity, next.vaultId);
    });

    test('保存している間と、その後の読み直しが終わるまでは、つなぎ先を替えない', () async {
      hub = FakeHub(nextVault(_seeds));
      final used = <String>{};
      access = RemoteVaultAccess(
        directory: () async => directory,
        token: MemorySecret(),
        api: (url, token) {
          used.add(url.host);
          return hub.api(url, token);
        },
      );
      final c = HubController(access, sampleLoader: () async => fixtureFiles());
      addTearDown(c.dispose);
      await c.connectRemote(hubUrl, hubToken);
      final refused = <String>{};
      Future<void> move() async {
        try {
          await c.connectRemote('https://next.example.ts.net', hubToken);
        } catch (e) {
          refused.add(HubController.message(e));
        }
      }

      var saved = false;
      final sending = c
          .save(const CaptureDraft(operationId: op, text: '前の文'))
          .whenComplete(() => saved = true);
      while (!saved) {
        await move();
        await Future<void>.delayed(Duration.zero);
      }
      expect((await sending).saved, isTrue);
      expect(refused, {
        '入力フォームを閉じてからVaultを切り替えてください。',
        '保存したものを読み直しています。終わってから、もう一度Vaultを切り替えてください。',
      });
      expect(used, {'mac-mini.example.ts.net'});
      await move();
      expect(used, contains('next.example.ts.net'));
      expect(refused, hasLength(2));
    });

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
    // 受け取り直しは画面を出した後に始まるので、始まるまで待つ。
    for (var i = 0; i < 200 && !hub.calls.contains('snapshot'); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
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

    Matcher fails(String text, HubFailure failure) =>
        throwsA(
          isA<HubApiException>()
              .having((e) => e.message, 'message', contains(text))
              .having((e) => e.failure, 'failure', failure),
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
      await expectLater(api.info(), fails('応答 302', HubFailure.failed));
      expect(seen, ['GET /v1/info Bearer $hubToken']);
    });

    test('失敗を、送り直せるものと送り直せないものに分ける', () async {
      for (final (status, code, text, failure) in [
        (401, 'unauthorized', '合鍵が違います', HubFailure.notDone),
        (409, 'other_vault', '別のVault', HubFailure.notDone),
        (503, 'not_ready', '合鍵がまだありません', HubFailure.notDone),
        (503, 'vault_changed', 'Vaultの場所', HubFailure.notDone),
        (503, 'vault_unreadable', '読めません', HubFailure.notDone),
        (503, 'busy', '処理中', HubFailure.notDone),
        (409, 'conflict', '別の依頼', HubFailure.refused),
        (400, 'invalid', '依頼の形', HubFailure.refused),
        (413, 'too_large', '大きすぎ', HubFailure.refused),
        (500, 'failed', '処理できません', HubFailure.failed),
        (400, 'proxy', '応答 400', HubFailure.failed),
        (502, 'failed', '応答 502', HubFailure.failed),
      ]) {
        reply = (r) => json(r, status, {'error': code, 'message': '本文'});
        await expectLater(
          api.send(hub.vaultId, id1, '依頼'),
          fails(text, failure),
          reason: code,
        );
      }
      reply = (r) => json(r, 200, {'api': 2, 'result': 'same'});
      await expectLater(api.send(hub.vaultId, id1, '依頼'), fails('版', HubFailure.failed));
      reply = (r) => json(r, 200, {'api': 1, 'result': '?'});
      await expectLater(api.send(hub.vaultId, id1, '依頼'), fails('返事を読めません', HubFailure.failed));
    });

    test('返事がなければ途中で切れたとし、つなぐ前の失敗とは分ける', () async {
      reply = (_) {};
      await expectLater(api.info(), fails('途中で切れました', HubFailure.lost));
      await server.close(force: true);
      await expectLater(api.info(), fails('つながりません', HubFailure.notDone));
    });
  });
}
