part of '../controller.dart';

/// 前回読んだ内容を端末に残し、次に開いたときに変わったファイルだけを読む（Androidだけ。`lib/core/snapshot_cache.dart`）。
/// 残すのはVaultの記録の写しで、アプリのキャッシュ領域に置く。Vaultには書かない。残せなくても読み込みと閲覧は続ける。
extension HubControllerSnapshotCache on HubController {
  /// 前回読んだ内容を端末に残せる端末か（設定に出すかどうか）。
  bool get snapshotCacheSupported => access.snapshotCacheSupported;

  /// このVaultの内容を端末に残すか。架空サンプルはアプリ専用の領域にあり、開くのが速いので残さない。
  bool _keepsSnapshot(VaultLocation target) =>
      access.snapshotCacheSupported &&
      keepSnapshot &&
      target.handle != 'sample';

  /// 端末に残した前回の内容を読む。使えなければnull（Vault全体を読む）。
  Future<VaultSnapshot?> _keptSnapshot(VaultLocation target) async {
    try {
      final bytes = await access.readSnapshotCache();
      if (bytes == null) return null;
      final cache = decodeSnapshotCache(bytes, identity: target.identity);
      if (cache == null || location?.identity != target.identity) return null;
      _keptStamps = cache.snapshot.stamps;
      _fullReadAt = cache.fullReadAt;
      return cache.snapshot;
    } catch (_) {
      return null;
    }
  }

  /// 読み直して入れ替わった内容を、少し後で端末に残す。
  void _keepSnapshotLater(VaultSnapshot snapshot) {
    // 1件も引き継がなかった読取は、Vault全体を読んだもの。残した内容を使える期間は、ここから数える。
    if (snapshot.reused == 0 || _fullReadAt == null) {
      _fullReadAt = snapshot.loadedAt;
    }
    final target = location;
    if (target == null || !_keepsSnapshot(target)) return;
    // 残す対象（stampのあるファイル）をどれも読み直さず、残してある内容とstampも同じなら、書き直さない
    // （起動するたびに書かない。stampのないファイルは残さないので、読み直していても関係がない）。
    // 先に予約した書き込みがあれば、それはそのまま進める。
    final stamps = snapshotCacheStamps(snapshot);
    if (snapshot.reused == stamps.length && mapEquals(stamps, _keptStamps)) {
      return;
    }
    _snapshotCacheTimer?.cancel();
    _snapshotCacheTimer = Timer(snapshotCacheDelay, _writeKeptSnapshot);
  }

  /// いま表示している内容を端末に残す。上限を超えるVaultでは、残してある内容を消す。
  Future<void> _writeKeptSnapshot() => _snapshotCacheWork = _snapshotCacheWork
      .then((_) async {
        final target = location, snapshot = repository?.snapshot;
        if (_disposed ||
            target == null ||
            snapshot == null ||
            !_keepsSnapshot(target)) {
          return;
        }
        final bytes = encodeSnapshotCache(
          identity: target.identity,
          snapshot: snapshot,
          fullReadAt: _fullReadAt ?? snapshot.loadedAt,
        );
        // 書いている間と失敗した後は、残してある内容を当てにしない（次に内容が入れ替わったときに書き直す）。
        _keptStamps = null;
        await access.writeSnapshotCache(bytes);
        if (bytes != null) _keptStamps = snapshotCacheStamps(snapshot);
      })
      .catchError((Object _) {});

  /// 端末に残した内容を消す（Vaultを選び直したとき・残さない設定にしたとき）。
  Future<void> _forgetKeptSnapshot() {
    _snapshotCacheTimer?.cancel();
    _snapshotCacheTimer = null;
    _keptStamps = null;
    if (!access.snapshotCacheSupported) return Future.value();
    final done = _snapshotCacheWork.then(
      (_) => access.writeSnapshotCache(null),
    );
    // 後の書き込みは、消せなかったときも続ける。
    _snapshotCacheWork = done.catchError((Object _) {});
    return done;
  }

  /// 前回読んだ内容を端末に残すかを変える。残さないときは、残してある内容をすぐに消す。設定は端末に保存する。
  Future<void> setKeepSnapshot(bool enabled) async {
    if (location == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    final before = keepSnapshot;
    if (!enabled) {
      // 消せなかったときは設定を変えない（残っているのに、残さない設定に見せない）。
      try {
        await _forgetKeptSnapshot();
      } catch (_) {
        throw StateError('端末に残した内容を消せませんでした。もう一度お試しください。');
      }
    }
    keepSnapshot = enabled;
    try {
      await _writeSettings();
    } catch (_) {
      keepSnapshot = before;
      _changed();
      throw StateError('設定を保存できませんでした。もう一度お試しください。');
    }
    // 残す設定にしたときは、いま表示している内容から残し始める。
    final snapshot = repository?.snapshot;
    if (enabled && snapshot != null) _keepSnapshotLater(snapshot);
    _changed();
  }
}
