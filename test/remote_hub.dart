import 'dart:io';

import 'package:context_hub_client/core/models.dart';
import 'package:context_hub_client/remote/hub_api.dart';
import 'package:context_hub_client/remote/remote_vault_access.dart';
import 'package:context_hub_client/storage/secret_store.dart';

const hubUrl = 'https://mac-mini.example.ts.net';
const hubToken = 'test-token-0123456789abcdefghij';

class MemorySecret implements SecretStore {
  MemorySecret([this.value]);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
  @override
  Future<void> delete() async => value = null;
}

/// 本体の窓口の偽物。差分・送信・取り下げの決まりは本体の`app-server.ts`と同じ。
class FakeHub {
  FakeHub(this.files);
  final Map<String, String> files;
  String vaultId = 'VLT-${'a' * 32}', token = hubToken;

  /// 受け付けを始めた依頼。
  final Set<String> started = {};
  List<String> warnings = [];

  /// つながらない・要求は届いたが返事が途切れる・依頼を断る・指紋が合わない（回数）。
  bool offline = false, loseReply = false, refuse = false;

  /// 置く・取り下げるが窓口で失敗し続ける・Vaultを読めない。
  bool failWrites = false, unreadable = false;
  int wrongDigests = 0;
  final List<String> calls = [];

  /// 頼んだことが、窓口に届く前に切れる（行われないが、端末には行われたかが分からない）。
  bool loseRequest = false;

  /// 依頼ごとの、取り下げの失敗。`notDone`は窓口が何もせずに断り、`lost`は消した後に返事が途切れる。
  final Map<String, HubFailure> withdrawFailures = {};

  /// 受け取り1回ごとの、送った本文の数。
  final List<int> sizes = [];

  HubApi api(Uri url, String token) => _FakeApi(this, token);
}

class _FakeApi implements HubApi {
  _FakeApi(this.hub, this.token);
  final FakeHub hub;
  final String token;

  Future<T> _call<T>(String name, T Function() action, [String? vaultId]) async {
    await Future<void>.delayed(Duration.zero);
    if (hub.offline) throw HubApiException('つながりません', HubFailure.notDone);
    hub.calls.add(name);
    if (token != hub.token) throw HubApiException('合鍵が違います', HubFailure.notDone);
    if (vaultId != null && vaultId != hub.vaultId) {
      throw HubApiException('別のVaultです', HubFailure.notDone);
    }
    if (hub.loseRequest) throw HubApiException('途中で切れました', HubFailure.lost);
    final value = action();
    if (hub.loseReply) throw HubApiException('途中で切れました', HubFailure.lost);
    return value;
  }

  @override
  Future<HubInfo> info() => _call('info', () => HubInfo(hub.vaultId, 'vault'));

  @override
  Future<HubDelta> snapshot(
    String vaultId,
    Map<String, String> known,
    List<String> skip,
  ) => _call('snapshot', () {
        final files = hub.unreadable ? const <String, String>{} : hub.files;
        final hashes = {
          for (final e in files.entries) e.key: digest(e.value),
        };
        final changed = {
          for (final e in files.entries)
            if (known[e.key] != hashes[e.key]) e.key: e.value,
        };
        hub.sizes.add(changed.length);
        return HubDelta(
          vaultId: hub.vaultId,
          files: changed,
          removed: [
            for (final path in known.keys)
              if (!files.containsKey(path)) path,
          ],
          digest: hub.wrongDigests-- > 0 ? 'x' : snapshotDigest(hashes),
          warnings: hub.warnings,
          recognized: !hub.unreadable,
        );
      }, vaultId);

  @override
  Future<void> send(String vaultId, String id, String raw) => _call('send $id', () {
    if (hub.failWrites) throw HubApiException('処理できません');
    final path = 'Input/$id.md', old = hub.files[path];
    if (hub.refuse || (old != null && old != raw)) {
      throw HubApiException('受け付けません', HubFailure.refused);
    }
    hub.files[path] = raw;
  }, vaultId);

  @override
  Future<String> withdraw(String vaultId, String id, String sha256) =>
      _call('withdraw $id', () {
        final path = 'Input/$id.md',
            raw = hub.files[path],
            failure = hub.withdrawFailures[id];
        if (failure == HubFailure.notDone) {
          throw HubApiException('処理中です。', HubFailure.notDone);
        }
        if (hub.started.contains(id)) return 'started';
        if (raw != null && digest(raw) != sha256) return 'changed';
        hub.files.remove(path);
        if (failure == HubFailure.lost) {
          throw HubApiException('途中で切れました。', HubFailure.lost);
        }
        return raw == null ? 'missing' : 'withdrawn';
      }, vaultId);
}

Directory tempDirectory() =>
    Directory.systemTemp.createTempSync('context-hub-remote-test-');

RemoteVaultAccess remoteAccess(
  FakeHub hub,
  Directory directory, {
  SecretStore? secret,
  DateTime Function()? clock,
}) => RemoteVaultAccess(
  directory: () async => directory,
  token: secret ?? MemorySecret(hub.token),
  api: hub.api,
  clock: clock,
);
