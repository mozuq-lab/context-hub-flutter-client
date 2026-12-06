import 'models.dart';

/// Vaultの読込にかかった時間（端末で確かめるための表示用）。
/// アプリを開いている間だけ持ち、端末にもVaultにも保存しない。
class LoadTiming {
  const LoadTiming({
    required this.at,
    required this.readMs,
    required this.read,
    required this.reused,
    this.parseMs,
    this.totalMs,
    this.device,
  });

  /// 読み終えた時刻。
  final DateTime at;

  /// 端末にVaultの読み取りを頼んでから、結果が返るまで。
  final int readMs;

  /// 本文を読んだファイルの数と、前回の本文を引き継いだファイルの数。
  final int read, reused;

  /// 読んだ記録の解析。保存前の確認の読み直しでは測らない（null）。
  final int? parseMs;

  /// 読み込みを始めてから、画面を使えるようになるまで（保存の確認などを含む）。測っていなければnull。
  final int? totalMs;

  /// 端末が測った内訳。測らない端末・版ではnull。
  final SnapshotTimings? device;

  /// 読み取りと解析のほかにかかった時間（端末の設定・保存の確認など）。合計を測っていなければnull。
  int? get otherMs {
    final total = totalMs;
    if (total == null) return null;
    final rest = total - readMs - (parseMs ?? 0);
    return rest < 0 ? 0 : rest;
  }

  /// 画面を使えるようになるまでの合計。起動して最初の読込では、画面を作り始めてから読み始めるまでも足す。
  int? get wholeMs {
    final total = totalMs;
    return total == null ? null : total + (device?.launchMs ?? 0);
  }

  LoadTiming finished(int totalMs) => LoadTiming(
    at: at,
    readMs: readMs,
    read: read,
    reused: reused,
    parseMs: parseMs,
    totalMs: totalMs,
    device: device,
  );

  static LoadTiming of(VaultSnapshot snapshot, int readMs, {int? parseMs}) =>
      LoadTiming(
        at: snapshot.loadedAt,
        readMs: readMs,
        read: snapshot.files.length - snapshot.reused,
        reused: snapshot.reused,
        parseMs: parseMs,
        device: snapshot.timings,
      );
}

/// かかった時間の表示。0.1秒に満たないものは「0.1秒未満」。
String secondsLabel(int ms) =>
    ms < 100 ? '0.1秒未満' : '${(ms / 1000).toStringAsFixed(1)}秒';

/// 読込の内訳を、上から順に読める行にする。
List<String> loadTimingLines(LoadTiming t) {
  final device = t.device, launch = device?.launchMs;
  final other = t.otherMs, parse = t.parseMs;
  return [
    if (launch != null) 'アプリの起動から読み始めるまで: ${secondsLabel(launch)}',
    'Vaultの読み取り: ${secondsLabel(t.readMs)}',
    if (device != null)
      '　フォルダーの一覧: ${secondsLabel(device.listMs)}（${device.folders}個）',
    if (device != null)
      '　本文の読み取り: ${secondsLabel(device.readMs)}（${t.read}件）'
    else
      '　本文を読んだファイル: ${t.read}件',
    '　前回の本文を引き継いだファイル: ${t.reused}件',
    if (parse != null) '読んだ記録の解析: ${secondsLabel(parse)}',
    if (other != null) 'そのほか（端末の設定・保存の確認など）: ${secondsLabel(other)}',
  ];
}
