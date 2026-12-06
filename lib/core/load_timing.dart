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
    this.leadMs,
    this.launchMs,
    this.keptMs,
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

  /// 測り始めてから、端末にVaultの読み取りを頼むまで（端末に残した保存先の確認）。起動時の読込だけ。
  final int? leadMs;

  /// 画面を作り始めてから、端末がVaultを読み始めるまで（端末が測る）。起動時の読込だけ。
  /// [leadMs]の時間はこの中に含まれる。
  final int? launchMs;

  /// 端末に残した前回の内容の読み出し（[leadMs]に含まれる）。起動時の読込で、残す設定のときだけ。
  final int? keptMs;

  /// 端末が測った内訳。測らない端末・版ではnull。
  final SnapshotTimings? device;

  /// 読み始めるまで・読み取り・解析のほかにかかった時間（残した設定の読み出し・保存の確認など）。合計を測っていなければnull。
  int? get otherMs {
    final total = totalMs;
    if (total == null) return null;
    final rest = total - (leadMs ?? 0) - readMs - (parseMs ?? 0);
    return rest < 0 ? 0 : rest;
  }

  /// 画面を使えるようになるまでの合計。起動時の読込で端末が[launchMs]を測っていれば、画面を作り始めたところから数える
  /// （[leadMs]は[launchMs]に含まれるので、二重に数えない）。
  int? get wholeMs {
    final total = totalMs, launch = launchMs;
    if (total == null || launch == null) return total;
    final rest = total - (leadMs ?? 0);
    return launch + (rest < 0 ? 0 : rest);
  }

  LoadTiming finished(int totalMs) => LoadTiming(
    at: at,
    readMs: readMs,
    read: read,
    reused: reused,
    parseMs: parseMs,
    totalMs: totalMs,
    leadMs: leadMs,
    launchMs: launchMs,
    keptMs: keptMs,
    device: device,
  );

  /// [startup]は起動時の読込。端末が返す「起動から読み始めるまで」は、起動時の読込にだけ使う
  /// （端末はアプリを開いて最初の読取に付けるので、後からVaultを選んだときは選ぶまでの時間になる）。
  static LoadTiming of(
    VaultSnapshot snapshot,
    int readMs, {
    int? parseMs,
    int? leadMs,
    int? keptMs,
    bool startup = false,
  }) => LoadTiming(
    at: snapshot.loadedAt,
    readMs: readMs,
    read: snapshot.files.length - snapshot.reused,
    reused: snapshot.reused,
    parseMs: parseMs,
    leadMs: startup ? leadMs : null,
    launchMs: startup ? snapshot.timings?.launchMs : null,
    keptMs: startup ? keptMs : null,
    device: snapshot.timings,
  );
}

/// かかった時間の表示。0.1秒に満たないものは「0.1秒未満」。
String secondsLabel(int ms) =>
    ms < 100 ? '0.1秒未満' : '${(ms / 1000).toStringAsFixed(1)}秒';

/// 読込の内訳を、上から順に読める行にする。
List<String> loadTimingLines(LoadTiming t) {
  final device = t.device, launch = t.launchMs, lead = t.leadMs;
  final other = t.otherMs, parse = t.parseMs, kept = t.keptMs;
  return [
    if (launch != null)
      'アプリの起動から読み始めるまで: ${secondsLabel(launch)}'
    else if (lead != null)
      '読み始めるまで（端末に残した保存先の確認）: ${secondsLabel(lead)}',
    if (kept != null) '　端末に残した前回の内容の読み出し: ${secondsLabel(kept)}',
    'Vaultの読み取り: ${secondsLabel(t.readMs)}',
    if (device != null)
      '　フォルダーの一覧: ${secondsLabel(device.listMs)}（${device.folders}個）',
    if (device != null)
      '　本文の読み取り: ${secondsLabel(device.readMs)}（${t.read}件）'
    else
      '　本文を読んだファイル: ${t.read}件',
    '　前回の本文を引き継いだファイル: ${t.reused}件',
    if (parse != null) '読んだ記録の解析: ${secondsLabel(parse)}',
    if (other != null) 'そのほか（残した設定の読み出し・保存の確認など）: ${secondsLabel(other)}',
  ];
}
