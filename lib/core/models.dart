import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'attachments.dart';
import 'parser.dart' show clip, plainInline;
import 'project_current.dart';

export 'attachments.dart';
export 'project_current.dart';

part 'models/items.dart';
part 'models/candidates.dart';
part 'models/reversals.dart';
part 'models/questions.dart';
part 'models/schedules.dart';
part 'models/projects.dart';
part 'models/reviews.dart';
part 'models/records.dart';
part 'models/research.dart';
part 'models/system.dart';

String digest(String value) => sha256.convert(utf8.encode(value)).toString();

/// UTF-16の[max]単位までで切る。サロゲートペア（絵文字など）の途中にかかるときは、そのペアの前で切る（壊れた文字を残さない）。
String clipUnits(String text, int max) {
  if (text.length <= max) return text;
  final end = max > 0 && (text.codeUnitAt(max - 1) & 0xFC00) == 0xD800
      ? max - 1
      : max;
  return text.substring(0, end);
}

/// ULID（26文字）に入っている、記録を作った時刻。
DateTime ulidTime(String ulid) {
  const digits = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  var ms = 0;
  for (final c in ulid.substring(0, 10).split('')) {
    ms = ms * 32 + digits.indexOf(c);
  }
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}
String recordId(String path) => 'record-${digest(path).substring(0, 24)}';

/// アプリが使わない本体の記録。読取の件数と時間を抑えるため、ネイティブ側で数えず読まない。
/// 本体の受付・整理の回復用や、表示完了の記録で、アプリのどの画面も参照しない。
/// 確認待ち一覧の依存hashを検証する確認情報・反映記録は読み込む。
const snapshotSkippedPaths = [
  // 本人の一覧・受領と切り替え宣言・履歴だけを読む。正本・移行の対応表・再整理の作業記録は本体専用。
  '90_system/work/commits',
  '90_system/work/migration',
  '90_system/work/reread',
  '90_system/receipts/pending',
  '90_system/receipts/events',
  '90_system/intake/pending',
  '90_system/association-views',
  // 週次の統合の実行の記録。アプリは、本体がまとめた一覧（90_system/insights.json）だけを読む。
  '90_system/synthesis',
  // 定例の回を片付けた記録。アプリは、NOWの項目一覧の次の期日と、本体の経緯（HISTORY.md）だけを読む。
  '90_system/item-occurrences',
  // 受け付けた古い依頼のまとめ（本体の`ctx intake archive`）。画面では使わない（.jsonlなので数えもしないが、走査も省く）。
  '90_system/intake-archive',
  // キーワードの候補を「候補にしない」記録。アプリは、本体がまとめた候補の一覧（90_system/project-keyword-hints.json）だけを読む。
  '90_system/keyword-hint-dismissals',
  // 似た行のまとめの記録（AIの判定とAIに見せた行）と分けた記録。アプリは、本体が項目一覧の`folds`と確認待ち一覧にまとめた結果だけを読む。
  '90_system/folds',
  '90_system/unfolds',
  // 連絡待ちの「返事が来たかも」を「違う」とした記録。アプリは、本体がまとめた一覧（90_system/wait-replies.json）だけを読む。
  '90_system/wait-reply-dismissals',
  // 決めたことの一覧へ入れる・外すと、似た未解決への返事の記録。アプリは、本体がまとめた一覧（90_system/decisions.json）だけを読む。
  '90_system/decision-marks',
  // 本人が書いた現在地の記録。アプリは、本体が項目一覧の`current`に載せた今の現在地だけを読む（前の現在地は経緯にある）。
  '90_system/project-currents',
  // AIの候補を断った・戻した記録。アプリは、本体が項目一覧の`declined`にまとめた、いま断っている候補だけを読む。
  '90_system/candidate-declines',
];

/// 本体が知らない上位の版（schema_version 2以降）で書いた記録があるときの注意。ファイルごとには出さず1件だけ出す。
const newerFormatWarning = '本体が新しい形式で書いた記録があります。読めない記録があるため、アプリを更新してください。';

/// 本体の記録が、このアプリの知らない上位の版で書かれているか。
bool newerSchema(Object? value) {
  if (value is! Map) return false;
  final version = value['schema_version'];
  return version is int && version > 1;
}

/// ネイティブの読取上限に達したときの注意の書き出し。
const snapshotLimitWarningPrefix = '読取の上限';

/// 端末がVaultを読むのにかかった時間の内訳（ミリ秒）。端末で確かめるための表示にだけ使う。
class SnapshotTimings {
  const SnapshotTimings({
    required this.listMs,
    required this.readMs,
    required this.totalMs,
    required this.folders,
    this.launchMs,
  });

  /// フォルダーの一覧を取るのにかかった時間と、本文を読むのにかかった時間、読取の全体。
  final int listMs, readMs, totalMs;

  /// 一覧を取ったフォルダーの数。
  final int folders;

  /// アプリの画面を作り始めてから、この読取を始めるまで。起動して最初の読取にだけ付く（Android）。
  final int? launchMs;

  /// 端末の読取結果の`timings`から読む。測らない端末・版と、形が違うものはnull。
  static SnapshotTimings? parse(Object? value) {
    if (value is! Map) return null;
    if (value case {
      'listMs': final int listMs,
      'readMs': final int readMs,
      'totalMs': final int totalMs,
      'folders': final int folders,
    } when listMs >= 0 && readMs >= 0 && totalMs >= 0 && folders >= 0) {
      final launch = value['launchMs'];
      return SnapshotTimings(
        listMs: listMs,
        readMs: readMs,
        totalMs: totalMs,
        folders: folders,
        launchMs: launch is int && launch >= 0 ? launch : null,
      );
    }
    return null;
  }
}

class VaultSnapshot {
  final Map<String, String> files;
  final List<String> warnings;
  final bool recognized;
  final DateTime loadedAt;

  /// ファイルごとの更新時刻と大きさ。次の読取で変わっていないファイルを読み直さないために使う。
  final Map<String, String> stamps;

  /// 前回の読取から本文を引き継いだファイルの数。
  final int reused;

  /// 端末が測った読取の時間の内訳。測らない端末・版ではnull。
  final SnapshotTimings? timings;
  VaultSnapshot(
    this.files, {
    this.warnings = const [],
    this.recognized = true,
    DateTime? loadedAt,
    this.stamps = const {},
    this.reused = 0,
    this.timings,
  }) : loadedAt = loadedAt ?? DateTime.now();

  /// 読取の上限に達し、一部の記録を読めていない。
  bool get limitReached =>
      warnings.any((w) => w.startsWith(snapshotLimitWarningPrefix));
  String get fingerprint {
    final paths = files.keys.toList()..sort();
    return digest(paths.map((p) => '$p:${digest(files[p]!)}').join('\n'));
  }
}

class HubRecord {
  final String id, sourceId, path, title, body, kind, origin, source;
  final DateTime? at, receivedAt, generatedAt;
  String status;
  final List<String> warnings, references;
  final Map<String, Object?> metadata;

  /// もとにしたメモを編集しているときの様子（アイデア・知識だけ）。編集していなければ空。
  final Set<MemoEditState> edits = {};

  /// もとにしたメモを編集した後の文が、この記録にまだ届いていないか。
  bool get beforeEdit => edits.any((e) => e != MemoEditState.reached);

  /// 本体がまだ受け取っていない（または受け取った原文が同期されていない）、保存済みの依頼から作った記録か。
  /// `HubRepository.pendingMemos`だけに入り、`records`にはない（開く・検索・かごの対象にしない）。
  bool get pending => path.startsWith('Input/');

  /// 本人が未解決に足した問い（`kind: action`で`action_section: open`）。
  bool get isQuestion =>
      kind == 'action' &&
      switch (metadata['meta']) {
        {'action_section': 'open'} => true,
        _ => false,
      };

  /// メモに添えたファイル（原文のfrontmatterの`attachment`）。メモ以外と、形が違うものはnull。
  HubFile? get attachment =>
      kind == 'memo' ? HubFile.fromJson(metadata['attachment']) : null;
  HubRecord({
    required this.sourceId,
    required this.path,
    required this.title,
    required this.body,
    required this.kind,
    required this.origin,
    required this.source,
    this.at,
    this.receivedAt,
    this.generatedAt,
    this.status = 'waiting',
    List<String>? warnings,
    List<String>? references,
    this.metadata = const {},
  }) : id = recordId(path),
       warnings = warnings ?? [],
       references = references ?? [];
}

class NowEntry {
  String text;
  final List<String> references = [], warnings = [];

  /// 本体のNOW項目一覧（90_system/now-items）と照合できた項目のキー。完了・解決の報告に使う。
  String? itemKey;

  /// 出典を外す前の行（先頭の「- 」だけを除く）。項目一覧との照合に使う。
  final String raw;
  NowEntry(this.text, {this.raw = '', this.own = false});

  /// 本人が書いた現在地の行（AIの読み取りではない）。
  final bool own;
}
