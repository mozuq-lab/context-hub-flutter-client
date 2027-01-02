part of '../controller.dart';

/// snapshotごとの、元になった最後のVault全体の読取の時刻（残した内容を使える期間の起点）。
/// 差分読取の結果は、元にした読取の時刻を継ぐ（どの読取を元にしたかで決まるので、snapshotに結び付けて持つ）。
final _snapshotFullReadAt = Expando<DateTime>();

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

  /// [data]が[previous]を元にした差分読取の結果なら、Vault全体を読んだ時刻を[previous]から継ぐ。
  /// 1件も引き継がなかった読取は、Vault全体を読んだもの。
  void _inheritFullRead(VaultSnapshot data, VaultSnapshot? previous) {
    final inherited = previous == null ? null : _snapshotFullReadAt[previous];
    _snapshotFullReadAt[data] = data.reused == 0 || inherited == null
        ? data.loadedAt
        : inherited;
  }

  /// 端末に残した前回の内容を読む。使えなければnull（Vault全体を読む）。
  /// 使えない内容（別のVault・形が合わない・古すぎる）は、その場で消す。
  Future<VaultSnapshot?> _keptSnapshot(VaultLocation target) async {
    try {
      final bytes = await access.readSnapshotCache();
      if (bytes == null) return null;
      final cache = decodeSnapshotCache(bytes, identity: target.identity);
      if (cache == null) {
        unawaited(_forgetKeptSnapshot());
        return null;
      }
      if (location?.identity != target.identity) return null;
      _keptStamps = cache.snapshot.stamps;
      _snapshotFullReadAt[cache.snapshot] = cache.fullReadAt;
      return cache.snapshot;
    } catch (_) {
      return null;
    }
  }

  /// 読み直して入れ替わった内容を、少し後で端末に残す。
  void _keepSnapshotLater(VaultSnapshot snapshot) {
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
          fullReadAt: _snapshotFullReadAt[snapshot] ?? snapshot.loadedAt,
        );
        // 書いている間と失敗した後は、残してある内容を当てにしない（次に内容が入れ替わったときに書き直す）。
        final epoch = _keptEpoch;
        _keptStamps = null;
        await access.writeSnapshotCache(bytes);
        // 書いている間に消すことになっていたら、書けた内容は残っていない。
        if (bytes != null && epoch == _keptEpoch) {
          _keptStamps = snapshotCacheStamps(snapshot);
        }
      })
      .catchError((Object _) {});

  /// 端末に残した内容を消す（Vaultを選び直したとき・Vaultを読めなかったとき・残さない設定にしたとき・使えない内容を見つけたとき）。
  /// 残せない端末では何もしない。先に始めた書き込みがあれば、その後で消す。
  Future<void> _forgetKeptSnapshot() {
    _snapshotCacheTimer?.cancel();
    _snapshotCacheTimer = null;
    _keptStamps = null;
    _keptEpoch++;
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
    // 先に設定を変える（消している間に予約済みの書き込みが動いても、残さない）。
    keepSnapshot = enabled;
    if (!enabled) {
      // 消せなかったときは設定を変えない（残っているのに、残さない設定に見せない）。
      try {
        await _forgetKeptSnapshot();
        if (await access.readState('work-cache.json') != null) {
          await access.writeState('work-cache.json', '{}');
        }
      } catch (_) {
        keepSnapshot = before;
        _changed();
        throw StateError('端末に残した内容を消せませんでした。もう一度お試しください。');
      }
    }
    final snapshot = repository?.snapshot;
    try {
      await _writeSettings();
    } catch (_) {
      keepSnapshot = before;
      // 消した後で設定を保存できなかったときは、残す設定のままなので残し直す。
      if (before && snapshot != null) _keepSnapshotLater(snapshot);
      _changed();
      throw StateError('設定を保存できませんでした。もう一度お試しください。');
    }
    // 残す設定にしたときは、いま表示している内容から残し始める。
    if (enabled && snapshot != null) _keepSnapshotLater(snapshot);
    _changed();
  }
}
