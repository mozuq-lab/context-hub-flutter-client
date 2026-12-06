import 'dart:convert';
import 'dart:typed_data';
import 'models.dart';

// 端末に残す前回の内容（Android）。
//
// Androidは、保存先の仕組みを通してファイルを1件開くたびに待ちが生じる。アプリを開くたびに全部のファイルを
// 開き直さずに済むよう、前回読んだ内容を端末（アプリのキャッシュ領域）に残し、次に開いたときは
// 更新時刻と大きさ（stamp）が同じファイルの本文をここから引き継ぐ。開いている間の再読込と同じ引き継ぎで、
// 確認を伴う操作（コピー・採用・依頼）がVault全体を読み直すことは変わらない。
//
// 残すのはstampが分かっているファイルの本文とstampだけ（stampのないファイルは、次も必ず読み直すので残さない）。
// Vaultの記録の写しなので、消えても困らない。形が合わない・別のVaultのもの・古すぎるものは使わず、全体を読み直す。

/// 残す形の版。形を変えたら上げる（前の形は使わずに読み直す）。
const snapshotCacheVersion = 1;

/// 残す本文の合計の上限（文字列の長さ）。超えるVaultでは残さない（残す・読み出すたびの処理が、画面を止めるほど重くなるため）。
const snapshotCacheMaxLength = 8 * 1024 * 1024;

/// 残した内容を使える期間。最後にVault全体を読み直してからこれを過ぎたら使わず、全体を読み直す
/// （更新時刻と大きさが同じまま中身だけが変わったファイルがあっても、古い内容を出し続けないようにする）。
const snapshotCacheMaxAge = Duration(days: 7);

/// 端末から読み出した前回の内容。
class SnapshotCache {
  const SnapshotCache(this.snapshot, this.fullReadAt);

  /// 引き継ぎの元にする内容（stampのあるファイルだけ）。
  final VaultSnapshot snapshot;

  /// この内容の元になった、最後にVault全体を読んだ時刻。
  final DateTime fullReadAt;
}

/// 残す対象のファイルのstamp（本文があり、stampが分かっているものだけ）。
Map<String, String> snapshotCacheStamps(VaultSnapshot snapshot) => {
  for (final e in snapshot.stamps.entries)
    if (snapshot.files.containsKey(e.key)) e.key: e.value,
};

/// 端末に残す形にする。上限を超えるときはnull（残さない）。
Uint8List? encodeSnapshotCache({
  required String identity,
  required VaultSnapshot snapshot,
  required DateTime fullReadAt,
}) {
  final files = <String, List<String>>{};
  var length = 0;
  for (final e in snapshotCacheStamps(snapshot).entries) {
    final raw = snapshot.files[e.key]!;
    length += e.key.length + e.value.length + raw.length;
    if (length > snapshotCacheMaxLength) return null;
    files[e.key] = [e.value, raw];
  }
  final bytes = JsonUtf8Encoder().convert({
    'version': snapshotCacheVersion,
    'identity': identity,
    'fullReadAt': fullReadAt.toUtc().toIso8601String(),
    'files': files,
  });
  return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
}

/// 端末から読み出した内容を確かめて返す。使えないとき（形が合わない・別のVault・版が違う・古すぎる）はnull。
SnapshotCache? decodeSnapshotCache(
  Uint8List bytes, {
  required String identity,
  DateTime? now,
}) {
  try {
    final value = const Utf8Decoder().fuse(const JsonDecoder()).convert(bytes);
    if (value is! Map ||
        value['version'] != snapshotCacheVersion ||
        value['identity'] != identity) {
      return null;
    }
    final at = value['fullReadAt'], entries = value['files'];
    if (at is! String || entries is! Map) return null;
    final fullReadAt = DateTime.tryParse(at)?.toUtc();
    if (fullReadAt == null) return null;
    // 端末の時計が戻ったとき（残した時刻が先の日時）も、期間を確かめられないので使わない。
    final age = (now ?? DateTime.now()).toUtc().difference(fullReadAt);
    if (age.isNegative || age > snapshotCacheMaxAge) return null;
    final files = <String, String>{}, stamps = <String, String>{};
    var length = 0;
    for (final e in entries.entries) {
      final path = e.key, pair = e.value;
      if (path is! String || pair is! List || pair.length != 2) return null;
      final stamp = pair[0], raw = pair[1];
      if (stamp is! String || raw is! String) return null;
      length += path.length + stamp.length + raw.length;
      if (length > snapshotCacheMaxLength) return null;
      files[path] = raw;
      stamps[path] = stamp;
    }
    return SnapshotCache(
      VaultSnapshot(files, stamps: stamps, loadedAt: fullReadAt),
      fullReadAt,
    );
  } catch (_) {
    return null;
  }
}
