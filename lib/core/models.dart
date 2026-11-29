import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'attachments.dart';

export 'attachments.dart';

String digest(String value) => sha256.convert(utf8.encode(value)).toString();
String recordId(String path) => 'record-${digest(path).substring(0, 24)}';

/// アプリが使わない本体の記録。読取の件数と時間を抑えるため、ネイティブ側で数えず読まない。
/// 本体の受付・整理の回復用や、表示完了の記録で、アプリのどの画面も参照しない。
/// 確認待ち一覧の依存hashを検証する確認情報・反映記録は読み込む。
const snapshotSkippedPaths = [
  '90_system/receipts/pending',
  '90_system/receipts/events',
  '90_system/intake/pending',
  '90_system/association-views',
  // 週次の統合の実行の記録。アプリは、本体がまとめた一覧（90_system/insights.json）だけを読む。
  '90_system/synthesis',
  // 定例の回を片付けた記録。アプリは、NOWの項目一覧の次の期日と、本体の経緯（HISTORY.md）だけを読む。
  '90_system/item-occurrences',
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

class VaultSnapshot {
  final Map<String, String> files;
  final List<String> warnings;
  final bool recognized;
  final DateTime loadedAt;

  /// ファイルごとの更新時刻と大きさ。次の読取で変わっていないファイルを読み直さないために使う。
  final Map<String, String> stamps;

  /// 前回の読取から本文を引き継いだファイルの数。
  final int reused;
  VaultSnapshot(
    this.files, {
    this.warnings = const [],
    this.recognized = true,
    DateTime? loadedAt,
    this.stamps = const {},
    this.reused = 0,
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
  NowEntry(this.text, {this.raw = ''});
}

/// 本体のitem-resolutionsと同じ、項目を「誤り」として外す理由。
const exclusionReasons = ['misread', 'wrong-project', 'outdated'];
const exclusionReasonLabels = {
  'misread': '読み違い',
  'wrong-project': '別のプロジェクトの話',
  'outdated': 'もう古い',
};

/// 誤りとして外すときの一言の上限（本体のEXCLUSION_NOTE_CHARSと同じ）。
const exclusionNoteChars = 200;

/// 一言が本体の検査（1〜200文字・1行・制御文字なし・前後の空白なし）を通るか。
bool validExclusionNote(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= exclusionNoteChars &&
    value.trim() == value &&
    !RegExp(r'\p{Cc}', unicode: true).hasMatch(value);

/// 本体がNOWと同時に書く項目一覧の1件。完了・解決、または誤りとして外した項目はresolutionIdを持つ。
class NowItemRef {
  NowItemRef({
    required this.key,
    required this.section,
    required this.label,
    required this.text,
    required this.inputId,
    this.resolutionId,
    this.resolvedAt,
    this.exclusionReason,
    this.exclusionNote,
    this.scheduleId,
    this.due,
    this.reviewAfter,
    this.repeat,
    this.hints = const [],
    this.action = false,
    this.fromInputId,
    this.fromText,
    this.fromKey,
    this.effort,
    this.contexts = const [],
    this.steps,
    this.waitingId,
    this.waitingSince,
    this.waitingWho,
    this.progressId,
    this.progressSince,
    this.progressUpdated,
    this.progressNote,
    this.somedayId,
    this.somedaySince,
    this.somedayReviewed,
    this.after,
  });
  final String key, section, label, text, inputId;

  /// 本人が付けた「先に済ませること」（本体のitem-blocks）。先の項目の置き場・キーと、付けた時の欄・本文。
  /// 付けていない項目や、先に済ませることを知らない本体ではnull。先の項目の今の状態は[HubRepositoryNowItems.prerequisiteState]で決める。
  final ItemAfter? after;

  /// 本人が「いつかやる」へ移した記録（本体のitem-somedays）。効いている記録のID・移した日・最後に見直した日（YYYY-MM-DD）。
  /// 移していない項目や、「いつかやる」を知らない本体ではnull。
  final String? somedayId, somedaySince, somedayReviewed;

  /// 「いつかやる」へ移してある（片付いた項目には付かない）。次の一手の一覧・件数・ウィジェットから外す。
  bool get someday => somedaySince != null && !resolved;

  /// 本人が付けた連絡待ちの印（本体のitem-waits）。効いている記録のID・頼んだ日（YYYY-MM-DD）・相手（任意）。
  /// 印のない項目や、連絡待ちを知らない本体ではnull。相手はホーム画面のウィジェットと通知には出さない。
  final String? waitingId, waitingSince, waitingWho;

  /// 連絡待ちの印が付いている（片付いた項目には付かない）。「いつかやる」の項目は連絡待ちとして扱わない。
  bool get waiting => waitingSince != null && !resolved && !someday;

  /// 本人が付けた「取りかかり中」の印（本体のitem-progress）。効いている記録のID・始めた日・最後に印を更新した日（YYYY-MM-DD）と、
  /// どこまで進んだかのひとこと（任意）。印のない項目や、取りかかり中を知らない本体ではnull。ひとことはNOWの本文には載らない。
  final String? progressId, progressSince, progressUpdated, progressNote;

  /// 取りかかり中の印が付いている（片付いた項目には付かない）。
  bool get progressing => progressSince != null && !resolved;

  /// 本人が付けた手間の目安（[itemEfforts]）。目安のない項目や、目安を知らない本体ではnull。
  final String? effort;

  /// 本人が付けた場所・道具の札（本体のitem-contexts、付けた順）。札のない項目や、札を知らない本体では空。
  final List<String> contexts;

  /// 本人が付けた手順と、終えた手順の数（本体のitem-steps）。手順のない項目や、手順を知らない本体ではnull。
  final ItemSteps? steps;

  /// 本人が直接追加した行動（本体の入力の種類action）。AIの読み取りではない。
  final bool action;

  /// AIが読み取った行を行動にしたときの、元の行の根拠の入力ID・直す前の本文・項目キー（キー付きの項目だったときだけ）。
  final String? fromInputId, fromText, fromKey;
  final String? resolutionId;
  final DateTime? resolvedAt;

  /// 本人が「誤り」として外した理由（[exclusionReasons]）と一言。完了・解決した項目ではnull。
  final String? exclusionReason, exclusionNote;

  /// 本人が付けた期日・次に見直す日（YYYY-MM-DD）。古い本体や日付のない項目ではnull。
  final String? scheduleId, due, reviewAfter;

  /// 期日の繰り返し（定例）。繰り返さない項目や、繰り返しを知らない本体ではnull。期日があるときだけ付く。
  final RepeatRule? repeat;

  /// 定例の今の回（期日）を片付けられる。
  bool get repeating => repeat != null && due != null && !resolved;

  /// 本人がプロジェクトを指定したメモから、本体の整理でAIが「片付いたかも」と示したもの。未確認で、完了・解決ではない。
  final List<NowItemHint> hints;

  /// 欄から外れている（完了・解決した、または誤りとして外した）。
  bool get resolved => resolutionId != null;

  /// 完了・解決ではなく、誤りとして外した。
  bool get excluded => resolutionId != null && exclusionReason != null;
  bool get scheduled => due != null || reviewAfter != null;

  /// 本体のNOWの行と同じ表示文（views.tsのplainと同じ置換）。
  String get display =>
      '$label${text.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll('<!--', '&lt;!--')}';
}

/// 本体のitem-effortsと同じ、本人が付ける手間の目安。quick: 15分ほど / hour: 1時間ほど / half-day: 半日以上。
const itemEfforts = ['quick', 'hour', 'half-day'];
const itemEffortLabels = {
  'quick': '15分ほど',
  'hour': '1時間ほど',
  'half-day': '半日以上',
};

/// 本人が付けた日付・手間の目安の表示（本体のNOW・HOMEの行末と同じ並び）。どれもなければ空文字。
/// 連絡待ちは相手と日数を添えたwaitingLabelで、取りかかり中は日数とひとことを添えたprogressDetailで別の行に示すので、ここには含めない。
/// 本体がNOWの本文に書かない置き場（プロジェクト未定の行動）で、行の下に示す。相手の名前は含めない。
String itemRecordLabel(NowItemRef item) => [
  if (item.due != null)
    '期日 ${item.due}${item.repeat == null ? '' : '（${item.repeat!.label}）'}',
  if (item.reviewAfter != null) '見直す日 ${item.reviewAfter}',
  if (itemEffortLabels[item.effort] case final effort?) '手間 $effort',
  if (item.contexts.isNotEmpty) contextsLabel(item.contexts),
  if (item.steps case final steps?) steps.label,
].join('・');

/// 本体と同じ、取りかかり中のひとことの文字数の上限（PROGRESS_NOTE_CHARS）。本体の一覧（`item_progress`）が優先する。
const progressNoteChars = 80;

/// 本体と同じ、印もひとことも更新していない取りかかり中を「止まった」とみなす日数（PROGRESS_STALE_DAYS）。
const progressStaleDaysDefault = 14;

/// 本体と同じ、取りかかり中のひとこと（progressNoteSchema）: 1行・前後に空白なし・1〜[max]文字。
bool validProgressNote(Object? note, [int max = progressNoteChars]) =>
    note is String &&
    note.isNotEmpty &&
    note.length <= max &&
    note.trim() == note &&
    !RegExp(r'[\p{Cc}\u2028\u2029]', unicode: true).hasMatch(note);

/// 本体のNOWの行末と同じ、取りかかり中の表示（ひとことは含めない）。
String progressLabel(NowItemRef item) => '取りかかり中 ${item.progressSince}から';

/// 印もひとことも[staleDays]日以上更新していない取りかかり中か。
bool progressStale(NowItemRef item, String today, int staleDays) =>
    item.progressing && waitingDays(item.progressUpdated!, today) >= staleDays;

/// 取りかかり中の詳しい表示（本体のprogressDetailと同じ: 始めてからの日数、止まっていれば更新のない日数、ひとこと）。
String progressDetail(NowItemRef item, String today, int staleDays) {
  final quiet = waitingDays(item.progressUpdated!, today);
  return [
    '取りかかり中 ${item.progressSince}から${waitingDays(item.progressSince!, today)}日',
    if (quiet >= staleDays) '$quiet日更新なし',
    if (item.progressNote case final note?) 'どこまで: $note',
  ].join('・');
}

/// 本体と同じ、先に済ませることにできる項目の数の上限（ITEM_BLOCKS_MAX）。
const itemBlocksMax = 3;

/// 先に済ませる項目の1件。置き場（プロジェクトIDかプロジェクト未定）と項目キー、付けた時の欄と本文。
class ItemAfterRef {
  const ItemAfterRef(
    this.projectId,
    this.itemKey,
    this.section,
    this.text, [
    this.inputId,
  ]);
  final String projectId, itemKey, section, text;

  /// 先の項目の根拠の入力（統合したプロジェクトの項目を、統合先の項目として探すのに使う）。旧版の一覧にはない。
  final String? inputId;

  /// 依頼で送る形（置き場とキーだけ）。
  Map<String, String> toRequest() => {
    'project_id': projectId,
    'item_key': itemKey,
  };
}

/// 項目に付けた「先に済ませること」（効いている記録のIDと、先の項目1〜3件。先に済ませる順）。
class ItemAfter {
  const ItemAfter(this.id, this.items);
  final String id;
  final List<ItemAfterRef> items;

  /// 本体のNOWの行末と同じ表示（先の項目の本文は載せない）。
  String get label => '先に済ませること ${items.length}件';
}

/// 先の項目の今の状態（本体のPrerequisiteStateと同じ）。open: まだ残っている / done: 完了・解決した /
/// dropped: 誤りとして外した / missing: 一覧に見当たらない（待たずに、付け直しを促す）。
enum PrerequisiteState { open, done, dropped, missing }

const prerequisiteStateLabels = {
  PrerequisiteState.open: '残っている',
  PrerequisiteState.done: '済み',
  PrerequisiteState.dropped: '外した',
  PrerequisiteState.missing: '見当たらない',
};

/// 先の項目がすべて片付いた（残っているものがない）か。見当たらないものは待たない。
bool blockSettled(Iterable<PrerequisiteState> states) =>
    states.every((s) => s != PrerequisiteState.open);

/// 本体と同じ、明日へのひとことの上限（DAY_NOTE_CHARS・DAY_NOTE_LINES）と、さかのぼって締められる日数。
const dayNoteChars = 300, dayNoteLines = 3, dayCloseBackDays = 7;

/// ひとことを本体と同じく整える（改行をそろえ、行末の空白と前後の空行を除く）。空ならnull。
String? normalizeDayNote(String text) {
  // 空白はJavaScriptのtrimと同じ範囲にする（DartのtrimはU+0085も消すため、本体と結果が変わる）。
  final space =
      '[\t\n\u000B\f\r \u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\uFEFF]';
  final tail = RegExp('$space+\$'), blank = RegExp('^$space*\$');
  final lines = text
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .split('\n')
      .map((l) => l.replaceFirst(tail, ''))
      .toList();
  while (lines.isNotEmpty && blank.hasMatch(lines.first)) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && blank.hasMatch(lines.last)) {
    lines.removeLast();
  }
  return lines.isEmpty ? null : lines.join('\n');
}

/// 整えたひとことが本体の検査（300文字・3行まで、改行以外の制御文字なし）を通るか。
/// 文字数は本体（JavaScriptの文字列の長さ）と同じく、UTF-16の長さで数える。
bool validDayNote(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= dayNoteChars &&
    value.split('\n').length <= dayNoteLines &&
    value
        .split('\n')
        .every(
          (l) => !RegExp(r'[\p{Cc}\u2028\u2029]', unicode: true).hasMatch(l),
        );

/// 1日の締めの記録（本体のday-closesのclose）。[note]は明日へのひとこと（なければnull）。
class DayClose {
  const DayClose(this.id, this.on, this.note, this.at);
  final String id, on;
  final String? note;
  final DateTime at;
}

/// 本体と同じ、手順の数の下限・上限（1つの手順の文面は行動と同じ[actionTextChars]文字まで）。
const itemStepsMin = 2, itemStepsMax = 10;

/// 次の一手に本人が付けた手順（2〜10個）と、終えた手順の数（0〜手順の数）。AIは手順を作らない。
class ItemSteps {
  const ItemSteps(this.items, this.done);
  final List<String> items;
  final int done;

  /// すべての手順を終えた（元の項目の完了は本人が別に報告する）。
  bool get finished => done >= items.length;

  /// 今の手順（すべて終えていればnull）。
  String? get current => finished ? null : items[done];

  /// 本体のNOW・HOMEと同じ表示（「手順 2/4: …」、すべて終えたら完了を促す）。
  String get label => finished
      ? '手順 ${items.length}/${items.length} 済み・項目の完了を確かめる'
      : '手順 ${done + 1}/${items.length}: ${items[done]}';

  /// 本体の受付・項目一覧と同じ形。
  Map<String, dynamic> toJson() => {'items': items, 'done': done};

  /// 本体と同じ規則（2〜10個、1つは1行・200文字以内で前後に空白なし、終えた数は0〜手順の数）。合わなければnull。
  static ItemSteps? tryParse(Object? value) {
    if (value is! Map ||
        value.length != 2 ||
        value['items'] is! List ||
        value['done'] is! int) {
      return null;
    }
    final items = value['items'] as List, done = value['done'] as int;
    if (!validStepItems(items) || done < 0 || done > items.length) return null;
    return ItemSteps(List<String>.from(items), done);
  }

  @override
  bool operator ==(Object other) =>
      other is ItemSteps &&
      other.done == done &&
      other.items.length == items.length &&
      other.items.indexed.every((e) => items[e.$1] == e.$2);

  @override
  int get hashCode => Object.hash(done, Object.hashAll(items));
}

/// 手順の一覧として送れるか（本体のitemStepsSchemaと同じ）。
bool validStepItems(List items) =>
    items.length >= itemStepsMin &&
    items.length <= itemStepsMax &&
    items.every(validActionText);

/// 本体と同じ、領域の文字数と、アプリの好みに置く領域の語彙の上限。
const areaChars = 20, areaVocabularyMax = 12;

/// 領域を付けていないプロジェクトをまとめる見出し（本体のNO_AREA_LABEL。領域の名前には使えない）。
const noAreaLabel = '領域なし';

/// 領域として送れる文字列か（本体のareaSchemaと同じ規則: 1〜20文字、1行で制御文字なし、前後に空白なし、「領域なし」でない）。
/// 文字は正規化（NFC）したものだけ。
bool validArea(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= areaChars &&
    !RegExp(r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]', unicode: true).hasMatch(value) &&
    value.trim() == value &&
    value != noAreaLabel &&
    unicode.nfc(value) == value;

/// 入力した領域を送る形に整える（前後の空白を除き、NFCにする）。
String normalizeArea(String value) => unicode.nfc(value.trim());

/// 領域の語彙として送れるか（12個まで、重ねない）。
bool validAreaVocabulary(List<String> items) =>
    items.length <= areaVocabularyMax &&
    items.toSet().length == items.length &&
    items.every(validArea);

/// 本体のorderAreasと同じ並び（語彙の順 → 語彙にない領域を名前順 → 領域なしを最後）。
List<String?> orderAreas(Iterable<String?> areas, List<String> vocabulary) {
  final present = areas.toSet();
  final rest =
      present.whereType<String>().where((a) => !vocabulary.contains(a)).toList()
        ..sort();
  return [
    for (final a in vocabulary)
      if (present.contains(a)) a,
    ...rest,
    if (present.contains(null)) null,
  ];
}

/// 週次レビューで見渡す、領域ごとのプロジェクトの数と最後の根拠。[area]がnullは領域なし。
class AreaOverview {
  const AreaOverview({
    required this.area,
    required this.active,
    required this.paused,
    required this.done,
    required this.lastEvidenceAt,
    required this.quiet,
  });
  final String? area;
  final int active, paused, done;
  final DateTime? lastEvidenceAt;

  /// 進行中のプロジェクトがあるのに、長く動いていない。
  final bool quiet;

  /// 進行中のプロジェクトがない（責任の範囲が手薄になっている）。領域なしは示さない（本体の週次レビューと同じ）。
  bool get noActive => area != null && active == 0;
}

/// 本体と同じ、場所・道具の札の上限（1つの札の文字数・1項目の札の数・語彙の数）。
const contextTagChars = 20, contextTagsMax = 8, contextVocabularyMax = 30;

/// 語彙がないときの既定の例（本体のdefaultContextVocabularyと同じ）。
const defaultContextVocabulary = ['家', '外出先', 'PC', '電話'];

/// 本体のNOWの行末と同じ、札の表示（「@家 @PC」）。
String contextsLabel(List<String> tags) => tags.map((t) => '@$t').join(' ');

/// 札として送れる文字列か（本体のcontextTagSchemaと同じ規則: 1〜20文字、NFC、空白・制御文字・書式文字・「@・、,<>`」・括弧を含まない）。
bool validContextTag(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= contextTagChars &&
    unicode.nfc(value) == value &&
    !_contextTagForbidden.hasMatch(value);

/// 入力した札を送る形に整える（前後の空白を除き、NFCにする）。
String normalizeContextTag(String value) => unicode.nfc(value.trim());

/// 札に使えない文字（本体の`contextTagSchema`と同じ。制御・書式・空白の各文字と、表示の区切りやMarkdownと紛れる文字）。
final _contextTagForbidden = RegExp(
  r'[\p{Cc}\p{Cf}\p{Z}\s@＠、,，・()（）\[\]［］<>`]',
  unicode: true,
);

/// 項目の札の全体として送れるか（1〜8個、同じ札を重ねない）。
bool validContextTags(List<String> tags) =>
    tags.isNotEmpty &&
    tags.length <= contextTagsMax &&
    tags.toSet().length == tags.length &&
    tags.every(validContextTag);

/// 「次の一手」画面の札での絞り込みで、札のない項目を選ぶ値（札そのものとは重ならない）。
const contextFilterNone = '';

/// 札が絞り込み（nullはすべて、[contextFilterNone]は札なし、ほかは札そのもの）に合うか。
bool contextFits(String? filter, List<String> contexts) => switch (filter) {
  null => true,
  contextFilterNone => contexts.isEmpty,
  final tag => contexts.contains(tag),
};

/// 本体と同じ、連絡待ちの相手の上限（UTF-16の単位で数える）。
const waitWhoChars = 40;

/// 連絡待ちの相手として送れる文字列か（本体のwaitWhoSchemaと同じ規則: 1行・40文字まで・前後に空白なし）。
bool validWaitWho(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= waitWhoChars &&
    value.trim() == value &&
    !RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(value);

/// 頼んだ日から今日（YYYY-MM-DD）までの日数。今日頼んだなら0。
int waitingDays(String since, String today) {
  DateTime at(String d) => DateTime.utc(
    int.parse(d.substring(0, 4)),
    int.parse(d.substring(5, 7)),
    int.parse(d.substring(8, 10)),
  );
  final days = at(today).difference(at(since)).inDays;
  return days < 0 ? 0 : days;
}

/// 連絡待ちの行の下に示す表示（相手と、頼んでからの日数）。相手の名前を含むので、アプリの画面の中だけで使う
/// （ホーム画面のウィジェットと通知には出さない）。印のない項目では空文字。
String waitingLabel(NowItemRef item, String today) => !item.waiting
    ? ''
    : [
        '連絡待ち',
        if (item.waitingWho case final who?) '相手: $who',
        '頼んでから${waitingDays(item.waitingSince!, today)}日',
      ].join('・');

/// 見直す日が来た連絡待ち（「次の一手」の先頭に、連絡待ちの確認として出す）。
bool waitingCheckDue(NowItemRef item, String today) =>
    item.waiting &&
    item.reviewAfter != null &&
    item.reviewAfter!.compareTo(today) <= 0;

/// 「次の一手」画面の手間の目安での絞り込み。1時間でできるものには15分でできるものも含める。
const effortFilters = {'quick': '15分でできる', 'hour': '1時間でできる', 'none': '目安なし'};

/// 目安が絞り込み（[effortFilters]のキー。nullはすべて）に合うか。
bool effortFits(String? filter, String? effort) => switch (filter) {
  'quick' => effort == 'quick',
  'hour' => effort == 'quick' || effort == 'hour',
  'none' => effort == null,
  _ => true,
};

/// 本体と同じ、本人が追加する行動の文面の上限（UTF-16の単位で数える）。
const actionTextChars = 200;

/// 行動の文面が本体の検査（1〜200文字・1行・制御文字と行区切り・段落区切り・文字の向きを変える制御なし・前後の空白なし）を通るか。
bool validActionText(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= actionTextChars &&
    value.trim() == value &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value);

/// 本体のNOWで、本人が追加した行動に付くラベル。
const actionLabel = '本人が追加: ';

/// AIが読み取った行（NOWの提案・作業要約の次の一手）を行動にするときの、元の行。
class ActionSource {
  const ActionSource({required this.inputId, required this.text, this.key});
  final String inputId, text;

  /// 元の行がNOWの項目（キー付き）だったときの項目キー。
  final String? key;
}

/// まとめて追加できる行動の件数（1行に1件で書いたものを、1件ずつ別の依頼として保存する）。
const actionBatchMax = 10;

/// 次の一手を追加する画面で決めた内容。[texts]は追加する行動（1行に1件。ふつうは1件）。
/// 手間の目安・札・期日・繰り返しは、どの行動にも同じものを付ける。
typedef ActionDraft = ({
  String projectId,
  List<String> texts,
  String? effort,
  List<String>? contexts,
  String? due,
  RepeatRule? repeat,
});

/// 本人が追加を依頼し、まだNOWの項目一覧に載っていない行動（端末に保存した依頼・Miniが受け付けた依頼）。
class PendingAction {
  const PendingAction({
    required this.requestId,
    required this.projectId,
    required this.text,
    required this.state,
    this.from,
    this.inputId,
    this.due,
    this.repeat,
  });
  final String requestId, projectId, text, state;
  final ActionSource? from;

  /// 追加と一緒に頼んだ期日（YYYY-MM-DD）と定例の繰り返し。添えていなければnull。
  final String? due;
  final RepeatRule? repeat;

  /// 反映待ちの行に添える、頼んだ期日と繰り返しの表示（本体が載せた後の行と同じ書き方）。添えていなければ空文字。
  String get scheduleLabel =>
      due == null ? '' : '期日 $due${repeat == null ? '' : '（${repeat!.label}）'}';

  /// Mac miniが受け付けた行動の入力ID（受け付け前はnull）。
  final String? inputId;
}

/// 「片付いたかも」の根拠。メモのIDと、メモの原文からの引用。
class NowItemHint {
  const NowItemHint({required this.inputId, required this.quote, this.at});
  final String inputId, quote;
  final DateTime? at;
}

/// 本体の`ctx backup verify`が残した、バックアップから復元できるかの確認結果の1件。
class BackupCheck {
  const BackupCheck({
    required this.id,
    required this.archive,
    required this.archiveCreatedAt,
    required this.checkedAt,
    required this.ok,
    required this.issueCount,
    required this.maxAgeDays,
    this.encrypted = false,
  });
  final String id, archive;

  /// ageで暗号化したバックアップ（.tar.gz.age）を復号して確かめた。
  final bool encrypted;
  final DateTime archiveCreatedAt, checkedAt;
  final bool ok;
  final int issueCount;

  /// 確認したときの本体の目安（backup.verifyMaxAgeDays）。
  final int maxAgeDays;
}

/// 「最後に確かめた復元点」。本体のbackupStatus・backupHomeLineと同じ決め方で表示する。
class BackupStatus {
  const BackupStatus({this.latest, this.restorePoint});

  /// 最後の確認と、確かめた復元点（復元できた確認のうち、いちばん新しいバックアップ）。確認がなければnull。
  final BackupCheck? latest, restorePoint;

  /// 本体のrestorePointOfと同じく、復元できたいちばん新しいバックアップ（同じなら後の確認）を復元点にする。
  /// 古いアーカイブを後から確かめても、復元点は古くならない。[checks]は確認した順。
  factory BackupStatus.of(List<BackupCheck> checks) {
    BackupCheck? point;
    for (final c in checks) {
      if (c.ok &&
          (point == null ||
              !c.archiveCreatedAt.isBefore(point.archiveCreatedAt))) {
        point = c;
      }
    }
    return BackupStatus(latest: checks.lastOrNull, restorePoint: point);
  }
  bool get isEmpty => latest == null;
  static int _days(DateTime from, DateTime now) {
    final d = now.toUtc().difference(from.toUtc()).inDays;
    return d < 0 ? 0 : d;
  }

  /// 復元点が何日前のバックアップか。
  int? ageDays(DateTime now) =>
      restorePoint == null ? null : _days(restorePoint!.archiveCreatedAt, now);

  /// ホームに出す1行。復元できた確認がなければnull。
  String? line(DateTime now) {
    final point = restorePoint;
    if (point == null) return null;
    final checked = _days(point.checkedAt, now);
    final t = point.archiveCreatedAt.toUtc().add(const Duration(hours: 9));
    String two(int n) => n.toString().padLeft(2, '0');
    return '最後に確かめた復元点: ${hubToday(point.archiveCreatedAt)} ${two(t.hour)}:${two(t.minute)}の${point.encrypted ? '暗号化した' : ''}バックアップ（${ageDays(now)}日前 / ${checked == 0 ? '今日' : '$checked日前に'}復元できることを確認）';
  }

  /// 本人に知らせる注意。最後の確認が失敗した、または復元点が目安より古い。
  List<String> warnings(DateTime now) {
    final last = latest, point = restorePoint;
    if (last == null) return const [];
    return [
      if (!last.ok)
        '最後の確認でバックアップ（${last.archive}）から復元できませんでした（${last.issueCount}件の問題）。Mac miniで`ctx backup status`の内容を確かめ、バックアップを取り直してください。',
      if (point != null && ageDays(now)! > last.maxAgeDays)
        '確かめた復元点が${ageDays(now)}日前のバックアップです（目安は${last.maxAgeDays}日以内）。バックアップが続いているかを確認し、Mac miniで`ctx backup verify`を実行してください。',
    ];
  }
}

/// 本人が設定したリポジトリのコミット履歴から本体が作った、作業記録の下書き。
class GitDraft {
  GitDraft({
    required this.id,
    required this.projectId,
    required this.repo,
    required this.text,
    required this.hash,
    required this.commitCount,
    this.createdAt,
  });
  final String id, projectId, repo, text, hash;
  final int commitCount;
  final DateTime? createdAt;
}

/// 本体のproject-mergesと同じ操作。
const projectMergeActions = ['merge', 'unmerge'];

/// 本体のproject-statusと同じ状態。旧版の自由記述は進行中として扱う。
const projectLifecycles = ['active', 'paused', 'done'];
const projectLifecycleLabels = {'active': '進行中', 'paused': '休止', 'done': '完了'};

/// 本体のretrieve.staleDaysの既定値。HOMEの停滞表示と同じ日数で判断する。
const projectStaleDays = 14;

class HubProject {
  final String id, title, status;
  final List<String> aliases, keywords;

  /// 本人が確認したproject.mdのhash。状態変更の依頼に結び付ける。
  final String? definitionHash;
  String? nowRecordId;
  DateTime? generatedAt, lastEvidenceAt;

  /// 定例の回を最後に完了した日時（NOWのfrontmatterのlast_occurrence_at）。完了した回のないプロジェクトと、
  /// この欄を知らない本体ではnull。
  DateTime? lastOccurrenceAt;

  /// 最後に動いた日時。最終根拠と、定例の回を最後に完了した日時の新しいほう（本体のHOMEと同じ）。
  /// 停滞と「最近動いた順」はこれで判断する（メモを書かずに定例をこなしているプロジェクトを止まっているとしない）。
  DateTime? get lastActivityAt {
    final evidence = lastEvidenceAt, occurrence = lastOccurrenceAt;
    return evidence == null || (occurrence != null && occurrence.isAfter(evidence))
        ? occurrence ?? evidence
        : evidence;
  }

  /// 定例の回の完了が、最終根拠より新しい（停滞の日数を、定例の完了から数えている）。
  bool get routineActive =>
      lastOccurrenceAt != null &&
      (lastEvidenceAt == null || lastOccurrenceAt!.isAfter(lastEvidenceAt!));
  String notes = '';
  final Map<String, List<NowEntry>> sections = {
    'current': [],
    'next': [],
    'open': [],
    'proposals': [],
  };
  /// 本体の要約にいつも付く注意。画面では欄の見出しの下に小さく添える。
  static const summaryWarning = 'AIの読み取り・自己報告を含む、未検証の要約です。';
  final List<String> warnings = [summaryWarning], references = [];

  /// 本体が生成するプロジェクトの経緯（HISTORY.md）。古い本体や未生成ならnull。
  HubDigest? history;

  /// 本体が生成するプロジェクトの資料（REFERENCES.md）。参考資料に分類されたメモとURLの一覧。
  /// 古い本体や、資料のないプロジェクトではnull。
  HubDigest? shelf;

  /// project.mdに書かれた統合先（`merged_into`）。統合されていなければnull。
  final String? mergedInto;

  /// 統合先をたどった最後のプロジェクトID。統合されていない、または統合先が見つからない・循環している場合はnull。
  /// 統合済みのプロジェクトの入力・完了報告・日付は、このプロジェクトのものとして読む（本体と同じ）。
  String? mergeTarget;
  bool get merged => mergeTarget != null;

  /// 本体のNOW項目一覧。古い本体では空。
  final List<NowItemRef> nowItems = [];
  DateTime? nowItemsGeneratedAt;
  Iterable<NowItemRef> get resolvedItems =>
      nowItems.where((i) => i.resolved && !i.excluded);

  /// 本人が「誤り」として外した項目。完了・解決には数えない。
  Iterable<NowItemRef> get excludedItems => nowItems.where((i) => i.excluded);

  /// 出典の付いた行だけ。本体が空の欄に書く定型文（「不明（…）」「残っている次の一手はありません（…）」）を除く。
  List<NowEntry> entriesWithSource(String section) =>
      sections[section]!.where((e) => e.references.isNotEmpty).toList();

  /// 本人が追加を依頼し、まだNOWの項目一覧に載っていない行動。
  final List<PendingAction> pendingActions = [];

  /// 行に結び付いた項目（項目一覧にない行・古い本体ではnull）。
  NowItemRef? itemOf(NowEntry entry) => entry.itemKey == null
      ? null
      : nowItems.where((i) => i.key == entry.itemKey).firstOrNull;

  /// 本人が連絡待ちの印を付けた行か。
  bool waitingEntry(NowEntry entry) => itemOf(entry)?.waiting ?? false;

  /// 本人が「いつかやる」へ移した行か。
  bool somedayEntry(NowEntry entry) => itemOf(entry)?.someday ?? false;

  /// 出典の付いた行のうち、連絡待ちでも「いつかやる」でもないもの（次の一手・未解決の一覧と件数に使う）。
  List<NowEntry> activeEntries(String section) => [
    for (final e in entriesWithSource(section))
      if (!waitingEntry(e) && !somedayEntry(e)) e,
  ];

  /// 出典の付いた行のうち、本人が連絡待ちの印を付けたもの。
  List<NowEntry> waitingEntries(String section) => [
    for (final e in entriesWithSource(section))
      if (waitingEntry(e)) e,
  ];

  /// 次の一手の件数（出典の付いた行と、反映待ちの行動）。連絡待ちと「いつかやる」の行は数えない。
  int get nextCount => activeEntries('next').length + pendingActions.length;

  /// 確認待ちの作業記録の下書き。
  final List<GitDraft> drafts = [];

  /// NOWの自動領域が手で書き換えられ、本体が新版を退避している（更新が止まっている）状態。なければnull。
  NowConflict? nowConflict;
  HubProject({
    required this.id,
    required this.title,
    this.status = 'active',
    this.aliases = const [],
    this.keywords = const [],
    this.definitionHash,
    this.mergedInto,
    this.outcome,
    this.area,
  });

  /// 本人が付けた領域（project.mdの`area`）。付けていない・規則に合わない値ならnull（本体と同じ）。
  final String? area;

  /// 本人が書いた望む結果（project.mdの`outcome`）。書いていなければnull。
  final String? outcome;

  /// 表示に使う望む結果の行（空の行と行頭の箇条書きの印を除く）。
  List<String> get outcomeLines => projectOutcomeLines(outcome);
  String get lifecycle =>
      status == 'paused' || status == 'done' ? status : 'active';
  String get lifecycleLabel => projectLifecycleLabels[lifecycle]!;

  /// 進行中として扱うか。統合済みのプロジェクトは、状態が進行中のままでも統合先に含めて扱うので数えない（本体と同じ）。
  bool get active => lifecycle == 'active' && mergeTarget == null;

  /// 最終根拠からの経過日数。NOWが未生成なら不明。
  int? daysSinceEvidence(DateTime now) {
    final at = lastEvidenceAt;
    if (at == null) return null;
    final days = now.difference(at).inDays;
    return days < 0 ? 0 : days;
  }

  /// 定例の回を最後に完了してからの経過日数。完了が最終根拠より新しいときだけ（そうでなければnull）。
  int? daysSinceRoutine(DateTime now) {
    if (!routineActive) return null;
    final days = now.difference(lastOccurrenceAt!).inDays;
    return days < 0 ? 0 : days;
  }

  /// 最後に動いてから[projectStaleDays]日を超えた進行中のプロジェクト。定例の回を完了していれば、新しいメモがなくても停滞としない。
  bool stale(DateTime now) =>
      active &&
      lastActivityAt != null &&
      now.difference(lastActivityAt!) > const Duration(days: projectStaleDays);
}

/// 期日・見直す日に使う暦日（YYYY-MM-DD）。本体と同じく2000〜2099年の実在する日だけ。
final scheduleDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
bool validScheduleDate(Object? value) {
  if (value is! String) return false;
  final m = scheduleDatePattern.firstMatch(value);
  if (m == null) return false;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  if (y < 2000 || y > 2099) return false;
  final date = DateTime.utc(y, mo, d);
  return date.year == y && date.month == mo && date.day == d;
}

/// 定例の繰り返し（本体の`repeat`）。期日をunitのevery個分ずつ進める。
class RepeatRule {
  const RepeatRule(this.unit, this.every, [this.weekdays]);
  final String unit;
  final int every;

  /// 曜日の指定（1=月 … 7=日。小さい順で重ならない）。毎週（week・1）にだけ付く。指定のない繰り返しではnull。
  /// 次の回は、期日より後の、指定した曜日の最初の日になる（平日は1〜5）。
  final List<int>? weekdays;
  static const units = ['day', 'week', 'month'];

  /// 繰り返しの間隔の上限（本体のREPEAT_EVERY_MAXと同じ）。
  static const maxEvery = 12;

  /// 日付の画面で選べる繰り返し。
  static const choices = [
    RepeatRule('day', 1),
    RepeatRule('week', 1),
    RepeatRule('week', 2),
    RepeatRule('month', 1),
    RepeatRule('month', 3),
  ];

  /// 平日（月〜金）。曜日の指定に対応した本体でだけ選べる。
  static const workdays = RepeatRule('week', 1, [1, 2, 3, 4, 5]);

  /// 曜日の名前（1=月 … 7=日の順）。
  static const weekdayNames = ['月', '火', '水', '木', '金', '土', '日'];

  /// 曜日を指定した繰り返し。[days]は順不同でよく、小さい順にそろえる。
  factory RepeatRule.onWeekdays(Iterable<int> days) =>
      RepeatRule('week', 1, List.unmodifiable(days.toSet().toList()..sort()));

  /// 本体のrepeatLabelと同じ表示（毎日・毎週・毎月・N日ごと・N週ごと・Nか月ごと。曜日の指定は平日・土日・毎週 月・水・金）。
  String get label {
    final days = weekdays;
    if (days != null && days.isNotEmpty) {
      final key = days.join();
      return key == '12345'
          ? '平日'
          : key == '67'
          ? '土日'
          : key == '1234567'
          ? '毎日'
          : '毎週 ${days.map((d) => weekdayNames[d - 1]).join('・')}';
    }
    return every == 1
        ? const {'day': '毎日', 'week': '毎週', 'month': '毎月'}[unit]!
        : '$every${const {'day': '日', 'week': '週', 'month': 'か月'}[unit]}ごと';
  }

  Map<String, Object> toJson() => {
    'unit': unit,
    'every': every,
    'weekdays': ?weekdays,
  };

  /// 間隔が7日以内の繰り返し（毎日・N日ごと（7日まで）・毎週・曜日の指定）。本体のshortRepeatと同じ。
  /// 次の回がいつも「7日以内」に入るので、待っている回を「定例」の欄にたたむ。
  bool get shortInterval =>
      unit == 'day' ? every <= 7 : unit == 'week' && every == 1;

  /// 本体が受け付ける形か（単位・間隔の範囲と、曜日は毎週にだけ小さい順で付くこと）。依頼を書く前に確かめる。
  bool get wellFormed =>
      units.contains(unit) &&
      every >= 1 &&
      every <= maxEvery &&
      (weekdays == null ||
          (validWeekdays(weekdays) && unit == 'week' && every == 1));

  /// 曜日の指定の形（1〜7の整数を小さい順に、重ならないように1〜7個）。
  static bool validWeekdays(Object? value) {
    if (value is! List || value.isEmpty || value.length > 7) return false;
    var last = 0;
    for (final d in value) {
      if (d is! int || d <= last || d > 7) return false;
      last = d;
    }
    return true;
  }

  /// 本体の記録のrepeat（{unit, every, day?, weekdays?}）。形式が合わなければFormatException。
  /// 項目一覧では、曜日はrepeatの外（scheduleのweekdays）にある。それを[listedWeekdays]で渡す。
  static RepeatRule parse(Object? value, {Object? listedWeekdays}) {
    if (value is! Map ||
        !units.contains(value['unit']) ||
        value['every'] is! int ||
        (value['every'] as int) < 1 ||
        (value['every'] as int) > maxEvery ||
        value.keys.any(
          (k) => !const ['unit', 'every', 'day', 'weekdays'].contains(k),
        ) ||
        (value['day'] != null &&
            (value['day'] is! int ||
                (value['day'] as int) < 1 ||
                (value['day'] as int) > 31))) {
      throw const FormatException();
    }
    final days = value['weekdays'] ?? listedWeekdays;
    if (days != null &&
        (!validWeekdays(days) ||
            value['unit'] != 'week' ||
            value['every'] != 1)) {
      throw const FormatException();
    }
    return RepeatRule(
      value['unit'] as String,
      value['every'] as int,
      days == null ? null : List.unmodifiable((days as List).cast<int>()),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RepeatRule &&
      other.unit == unit &&
      other.every == every &&
      (other.weekdays ?? const []).join() == (weekdays ?? const []).join();
  @override
  int get hashCode => Object.hash(unit, every, (weekdays ?? const []).join());
}

/// 日付（YYYY-MM-DD）の曜日（1=月 … 7=日）。
int scheduleWeekday(String date) => DateTime.parse(date).weekday;

/// 日付に曜日を添えた表示（例: 2026-11-23（月））。
String dateWithWeekday(String date) =>
    '$date（${RepeatRule.weekdayNames[scheduleWeekday(date) - 1]}）';

/// [date]以降で、[weekdays]のどれかに当たる最初の日（[date]が当たっていればそのまま）。曜日を選んだときに、期日をその曜日に合わせるために使う。
String alignToWeekdays(String date, List<int> weekdays) {
  var day = date;
  for (var i = 0; i < 6 && !weekdays.contains(scheduleWeekday(day)); i++) {
    day = addScheduleDays(day, 1);
  }
  return day;
}

/// 定例の今の回を片付ける操作。done: 今回を完了 / skip: 今回は見送る。
const occurrenceActions = ['done', 'skip'];
const occurrenceActionLabels = {'done': '今回を完了', 'skip': '今回は見送る'};

/// 「記録に聞く」の答えの状態（本体のaskStatuses）。
const askStatusLabels = {
  'pending': '答え待ち',
  'answered': '答えあり',
  'not-found': '記録に見当たりませんでした',
  'unsupported': '根拠を確かめられる答えがありませんでした',
  'no-sources': '問いに近い記録がありませんでした',
  'failed': '答えを作れませんでした',
};

/// 答えを作れなかった（failed）理由のうち、本人が対処できるもの（本体のASK_ERROR_KINDS）。
const askFailureLabels = {
  'project-missing': '選んだプロジェクトが見つからなくなりました。選び直して聞き直してください',
};

/// 答えの状態の表示。答えを作れなかったときは、本人が対処できる理由を添える。
/// [askOff]は本体の設定で「記録に聞く」が無効か。無効の間、答え待ちの問いは本体が有効に戻すまで答えない。
String askAnswerStatus(AskAnswer answer, {bool askOff = false}) {
  if (answer.status == 'pending' && askOff) return askDisabledWaiting;
  final label = askStatusLabels[answer.status] ?? answer.status,
      reason = answer.status == 'failed'
          ? askFailureLabels[answer.error]
          : null;
  return reason == null ? label : '$label（$reason）';
}

/// 本体の設定で「記録に聞く」が無効の間、受け付け済みの問いに示す状態。本体は有効に戻すと答える。
const askDisabledWaiting = '答え待ち（本体で「記録に聞く」が無効になっています。有効に戻すと答えます）';

/// 答えの文と、その根拠（記録のIDと、記録からそのまま写した引用）。
class AskSentence {
  const AskSentence(this.text, this.evidence);
  final String text;
  final List<({String inputId, String quote})> evidence;
}

/// 本体が`90_system/answers/ASK-*.json`に書く、問いと答え。答えはAI生成・未検証。
class AskAnswer {
  const AskAnswer({
    required this.id,
    required this.status,
    required this.question,
    required this.askedAt,
    this.project,
    this.requestId,
    this.answeredAt,
    this.sentences = const [],
    this.candidates = const [],
    this.dropped = 0,
    this.error,
  });
  final String id, status, question;
  final String? project, requestId, error;
  final DateTime askedAt;
  final DateTime? answeredAt;
  final List<AskSentence> sentences;

  /// 根拠の候補としてモデルへ渡した記録のID（問いに近い順）。
  final List<String> candidates;
  final int dropped;
  bool get pending => status == 'pending';
}

/// 日時の年月日をそのまま暦日（YYYY-MM-DD）にする。
String scheduleDate(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// 本体と同じ「今日」。本体の設定はタイムゾーンをAsia/Tokyo（UTC+9、夏時間なし）に固定しているため、
/// 端末のタイムゾーンに関わらず日本時間の暦日で決める。
String hubToday([DateTime? now]) =>
    scheduleDate((now ?? DateTime.now()).toUtc().add(const Duration(hours: 9)));
String addScheduleDays(String date, int days) {
  final m = scheduleDatePattern.firstMatch(date)!;
  return scheduleDate(
    DateTime.utc(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
    ).add(Duration(days: days)),
  );
}

/// 本体のHOMEと同じ区分。期日が今日〜6日後までなら「7日以内」。見直す日が先の項目は、期日が近くなければたたむ。
enum ScheduleBucket { overdue, today, week, later, none }

const scheduleBucketLabels = {
  ScheduleBucket.overdue: '期限切れ',
  ScheduleBucket.today: '今日',
  ScheduleBucket.week: '7日以内',
};
({ScheduleBucket bucket, bool hidden}) scheduleBucket(
  String? due,
  String? reviewAfter,
  String today,
) {
  final weekEnd = addScheduleDays(today, 6);
  final bucket = due == null
      ? ScheduleBucket.none
      : due.compareTo(today) < 0
      ? ScheduleBucket.overdue
      : due == today
      ? ScheduleBucket.today
      : due.compareTo(weekEnd) <= 0
      ? ScheduleBucket.week
      : ScheduleBucket.later;
  final hidden =
      reviewAfter != null &&
      reviewAfter.compareTo(today) > 0 &&
      (bucket == ScheduleBucket.none || bucket == ScheduleBucket.later);
  return (bucket: bucket, hidden: hidden);
}

/// 次の回を待っている定例か（間隔の短い繰り返しがあり、期日が今日より後）。本体のawaitingRoundと同じ。
/// 期日が来た回（今日・期限切れ）だけを期日の欄に出し、待っている回は「定例」の欄にたたむ
/// （毎日・毎週の定例が「7日以内」に出続けないように）。見直す日まで休ませている項目は呼ぶ側で先に除く。
/// 2週ごと・毎月などの間隔の長い定例は、ふつうの期日と同じく7日前から「7日以内」に出す。
bool awaitingRound(NowItemRef item, String today) =>
    item.repeat?.shortInterval == true &&
    item.due != null &&
    item.due!.compareTo(today) > 0;

class HubDigest {
  HubDigest({required this.body, this.generatedAt, this.periodDays});
  final String body;
  final DateTime? generatedAt;
  final int? periodDays;
  final List<String> warnings = ['集計は本体の記録から作られ、要約はAI生成・未検証です。'];
}

class IntakeStatus {
  final String id, path, title;
  final DateTime? at;
  String state, detail;
  IntakeStatus({
    required this.id,
    required this.path,
    required this.title,
    this.at,
    this.state = 'waiting',
    this.detail = '',
  });
}

/// 「記録に聞く」の問いの上限（本体のASK_QUESTION_CHARSと同じ）。
const askQuestionChars = 500;

/// 本体が答えた記録を残す日数（本体のASK_RETENTION_DAYSと同じ）。
const askRetentionDays = 30;

/// 「記録に聞く」の1件。この端末から送った問いは受付の状況（[request]）を持ち、答えが届けば[answer]を持つ。
class AskThread {
  const AskThread({
    required this.question,
    required this.at,
    this.project,
    this.request,
    this.answer,
  });
  final String question;
  final String? project;
  final DateTime at;
  final IntakeStatus? request;
  final AskAnswer? answer;
}

/// 検索の種類。本体の `ctx find --kind` と同じ名前。
/// referenceは記録の種類ではなく、整理でAIが参考資料に分類したメモ・作業要約（訂正を含む）に当たる。
const searchKinds = [
  'memo',
  'work-summary',
  'action',
  'correction',
  'idea',
  'knowledge',
  'now',
  'reference',
];
const searchKindLabels = {
  'memo': 'メモ',
  'work-summary': '作業要約',
  'action': '行動',
  'correction': '訂正',
  'idea': 'アイデア',
  'knowledge': '知識',
  'now': '現状',
  'reference': '資料',
};

/// 検索の絞り込み条件。本体の `ctx find` の --project・--kind・--since・--until・--sort に対応する。
class SearchFilter {
  const SearchFilter({
    this.project,
    this.kinds = const {},
    this.since,
    this.until,
    this.sort = 'relevance',
  });
  final String? project;
  final Set<String> kinds;
  final DateTime? since, until;

  /// relevance（一致数の多い順）またはnewest（新しい順）。検索語がなければ新しい順。
  final String sort;
  bool get active =>
      project != null || kinds.isNotEmpty || since != null || until != null;
}

/// 手で書き換えたため更新が止まったNOW。本体の`conflict-resolve`で生成版に戻せる。
class NowConflict {
  /// 本体が退避した最新の生成版（`90_system/conflicts/NOW.<id>.<ULID>.md`）。
  final String latestPath;

  /// 退避の件数。旧版の本体は再生成のたびに1件ずつ増やす。
  final int count;

  /// 確認時点のNOW.mdのhash。依頼に結び付ける。
  final String nowHash;

  /// 手で変えた（最後に書いた生成版にない）行。
  final List<String> manualLines;

  /// 手で変える前の生成版と比べたか。falseは基準がなく最新の退避と比べた結果。
  final bool comparedWithGenerated;
  const NowConflict({
    required this.latestPath,
    required this.count,
    required this.nowHash,
    required this.manualLines,
    required this.comparedWithGenerated,
  });
}

/// 本人が依頼し、まだプロジェクト定義が届いていない新しいプロジェクト。
class PendingProjectCreation {
  final String requestId, projectId, title;
  final String state;
  const PendingProjectCreation({
    required this.requestId,
    required this.projectId,
    required this.title,
    required this.state,
  });
}

/// 本体のproject-createと同じ形式のID（`project-` + 小文字のULID）。
final newProjectIdPattern = RegExp(r'^project-[0-9a-hjkmnp-tv-z]{26}$');

/// 本体のconflict-resolveで戻せるNOWの対象パス。
String nowTargetPath(String projectId) => '10_projects/$projectId/NOW.md';

/// 現在の内容のうち、基準の生成版にない行（前後の空白を除き、重複は1つにする）。本体のmanualLinesと同じ。
List<String> manualLinesOf(String current, String generated) {
  final known = generated.split(RegExp(r'\r?\n')).map((l) => l.trim()).toSet();
  final seen = <String>{};
  return [
    for (final line in current.split(RegExp(r'\r?\n')).map((l) => l.trim()))
      if (line.isNotEmpty && !known.contains(line) && seen.add(line)) line,
  ];
}

const _crockford = '0123456789abcdefghjkmnpqrstvwxyz';

/// 新しいプロジェクトのID。本体のプロジェクト案の採用と同じ`project-` + 小文字のULID。
String newProjectId([DateTime? now, Random? random]) {
  final rng = random ?? Random.secure();
  var time = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final chars = List.filled(26, '0');
  for (var i = 9; i >= 0; i--) {
    chars[i] = _crockford[time % 32];
    time ~/= 32;
  }
  for (var i = 10; i < 26; i++) {
    chars[i] = _crockford[rng.nextInt(32)];
  }
  return 'project-${chars.join()}';
}

/// 名前の重なりの判定に使う正規化（本体と同じNFKC・前後の空白除去・小文字化）。
String normalizeProjectName(String value) =>
    unicode.nfkc(value).trim().toLowerCase();

/// 本人が入力した新しいプロジェクトの内容。本体のproject-createに送る。
class NewProjectRequest {
  final String operationId, projectId, title, firstMemo;
  final List<String> aliases, keywords;

  /// 望む結果（正規化した文。空なら送らない）。
  final String outcome;

  /// 本体が示した望む結果の上限。望む結果に対応していない本体ではnull。
  final ({int maxChars, int maxLines})? outcomeLimits;

  /// 作成と一緒に付ける領域（付けなければnull。領域に対応した本体にだけ送る）。
  final String? area;

  /// 最初の次の一手（作ったプロジェクトに、本人が追加した行動として載せる。空なら送らない。対応した本体にだけ送る）。
  final String firstAction;

  /// 最初の次の一手が引き継ぐ元の行（プロジェクト未定の行など）。元の行に付けていた期日などは本体が写し、元の行は一覧から外れる。
  final ActionSource? actionFrom;
  NewProjectRequest({
    required this.operationId,
    required this.projectId,
    required this.title,
    this.aliases = const [],
    this.keywords = const [],
    this.firstMemo = '',
    String outcome = '',
    this.outcomeLimits,
    this.area,
    this.firstAction = '',
    this.actionFrom,
  }) : outcome = normalizeProjectOutcome(outcome),
       _rawOutcome = outcome;
  final String _rawOutcome;

  /// カンマ・読点・改行区切りの入力を、前後の空白を除いた重複のない一覧にする。
  static List<String> splitNames(String value) {
    final seen = <String>{};
    return [
      for (final name in value.split(RegExp(r'[,、，\r\n]')).map((s) => s.trim()))
        if (name.isNotEmpty && seen.add(name)) name,
    ];
  }

  /// 本体の受付形式に合わない内容の理由。問題なければnull。
  String? get formatError {
    bool bad(String s, int max) =>
        s.isEmpty ||
        s.length > max ||
        s.trim() != s ||
        s.contains(RegExp(r'[\r\n]'));
    if (!newProjectIdPattern.hasMatch(projectId)) return 'プロジェクトIDが不正です。';
    if (bad(title, 200)) return '名前は1〜200文字で入力してください。';
    if (aliases.length > 50 || aliases.any((a) => bad(a, 100))) {
      return '別名は50件まで、それぞれ100文字までで入力してください。';
    }
    if (keywords.length > 50 || keywords.any((k) => bad(k, 100))) {
      return 'キーワードは50件まで、それぞれ100文字までで入力してください。';
    }
    if (outcome.isNotEmpty) {
      final limits =
          outcomeLimits ??
          (maxChars: projectOutcomeChars, maxLines: projectOutcomeMaxLines);
      if (RegExp(r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]')
          .hasMatch(_rawOutcome)) {
        return '望む結果に使えない文字が含まれています。';
      }
      if (outcome.length > limits.maxChars ||
          outcome.split('\n').length > limits.maxLines) {
        return '望む結果は${limits.maxChars}文字・${limits.maxLines}行までにしてください。';
      }
    }
    if (area != null && !validArea(area)) {
      return '領域は1〜$areaChars文字の1行で、前後に空白を付けずに入力してください（「$noAreaLabel」は使えません）。';
    }
    if (firstAction.isNotEmpty && !validActionText(firstAction)) {
      return '最初の次の一手は1行・$actionTextChars文字以内で、前後に空白を付けずに入力してください。';
    }
    if (actionFrom != null && firstAction.isEmpty) {
      return '引き継ぐ行の、次の一手の文面を入力してください。';
    }
    if (firstMemo.length > 8000 || utf8.encode(firstMemo).length > 32000) {
      return '最初のメモは8000文字までで入力してください。';
    }
    // 本体が読む受付ファイルの上限（本文の上限×4+8192バイト）。受付ID・出典・日時の分を見込んで判定する。
    final header = {
      'schema_version': 1,
      'request_id': 'REQ-${'0' * 32}',
      'source': 'context-hub-client/${'0' * 36}',
      'occurred_at': '0000-00-00T00:00:00.000000Z',
      ...fields,
    };
    if (utf8.encode('---\n${jsonEncode(header)}\n---\n$firstMemo').length >
        40192) {
      return '名前・別名・キーワードと最初のメモを合わせた量が多すぎます。減らしてください。';
    }
    return null;
  }

  /// 受付ファイルの項目。本文は最初のメモ。
  Map<String, dynamic> get fields => {
    'operation': 'project-create',
    'project_id': projectId,
    'title': title,
    'aliases': aliases,
    'keywords': keywords,
    if (outcome.isNotEmpty) 'outcome': outcome,
    'area': ?area,
    if (firstAction.isNotEmpty) 'action_text': firstAction,
    if (firstAction.isNotEmpty) 'action_from_input': ?actionFrom?.inputId,
    if (firstAction.isNotEmpty) 'action_from_text': ?actionFrom?.text,
    if (firstAction.isNotEmpty) 'action_from_key': ?actionFrom?.key,
    'confirmed': true,
  };

  /// 名前・別名が、既存のプロジェクトや作成依頼中のプロジェクトと重なる場合の理由。
  /// 既存プロジェクトとの判定は本体（NFKC・小文字化）に合わせ、作成依頼中のものは名前だけを見る。
  String? overlapError(
    Iterable<HubProject> projects,
    Iterable<PendingProjectCreation> pending,
  ) {
    final wanted = {
      for (final n in [title, ...aliases]) normalizeProjectName(n),
    }..remove('');
    for (final p in projects) {
      final hit = [p.id, p.title, ...p.aliases].firstWhere(
        (n) => wanted.contains(normalizeProjectName(n)),
        orElse: () => '',
      );
      if (hit.isNotEmpty) {
        return '「$hit」は既存のプロジェクト「${p.title}」の名前・別名と重なります。既存のプロジェクトを使うか、名前を変えてください。';
      }
    }
    for (final p in pending) {
      if (p.projectId == projectId) return 'このプロジェクトは作成を依頼済みです。保存と反映を確認してください。';
      if (wanted.contains(normalizeProjectName(p.title))) {
        return '「${p.title}」は作成を依頼済みです。保存と反映を確認してください。';
      }
    }
    return null;
  }
}

/// 本体が書く、どのプロジェクトにも結び付いていないメモのタスク候補とAIの提案
/// （90_system/unassigned-actions.json）。表示だけで、完了の報告や期日の対象にはならない。
class UnassignedMemo {
  const UnassignedMemo({
    required this.inputId,
    required this.at,
    required this.text,
    required this.ownWords,
    required this.task,
    required this.suggestions,
  });

  /// 元のメモ。
  final String inputId;
  final DateTime at;

  /// 訂正のない短いメモは本人の言葉、それ以外はAIの一行要約（未検証）。
  final String text;

  /// [text]が本人の言葉か。falseならAIの一行要約（未検証）。
  final bool ownWords;

  /// AIが「タスク」と分類したメモか（未検証）。
  final bool task;

  /// AIが挙げた次の一手の提案（未検証）。
  final List<String> suggestions;
}

/// 本体が書く「今週の気づき」（90_system/insights.json）。週次の統合で、たまったメモをAIがまとめて
/// 読み直した結果のうち、最後に成功した回のもの。AI生成・未検証で、表示だけに使う。
class Insights {
  const Insights({
    required this.runId,
    required this.generatedAt,
    this.feedback = false,
    required this.intervalDays,
    required this.createdAt,
    required this.mode,
    required this.items,
    required this.waiting,
    required this.failure,
    required this.recordProblems,
  });

  /// 最後に成功した実行のID（SYN-…）。反応と答えを結び付けるときに使う。まだ成功していなければnull。
  final String? runId;

  /// 本体がこの一覧を書いた日時。反応の依頼が一覧に反映されたかの判定に使う。
  final DateTime generatedAt;

  /// 本体が反応と答えに対応しているか（対応した本体は、すべての項目に`reaction`と`answers`を書く）。
  /// 対応前の本体には反応の依頼が届かず、答えも項目に結び付かないので、反応と「答える」を出さない。
  final bool feedback;

  /// 本体が自動で実行する間隔（日）。これより古い結果には、何日前のものかを添える。
  final int intervalDays;

  /// 最後に成功した実行の日時。まだ成功していなければnull。
  final DateTime? createdAt;

  /// 最後に成功した実行の種類（first・weekly・quiet）。quietは、新しいメモが少なく以前のメモを見直した回。
  final String? mode;

  /// 根拠のメモがすべてこの端末に届いている項目（本体の並び順）。
  final List<InsightItem> items;

  /// 根拠のメモが届いていないため、まだ載せていない項目の数。
  final int waiting;

  /// 最後の実行が失敗しているときの理由（表示用）。失敗していなければnull。
  final String? failure;

  /// 本体が読めない実行の記録の件数。1件でもあると、本体は自動で実行しない。
  final int recordProblems;

  /// 最後に成功した実行からの日数（24時間単位）。
  int? ageDays(DateTime now) {
    final at = createdAt;
    if (at == null) return null;
    final days = now.difference(at).inDays;
    return days < 0 ? 0 : days;
  }

  /// 間隔を過ぎても新しい結果が届いていないか。
  bool stale(DateTime now) => (ageDays(now) ?? 0) > intervalDays;
}

/// 今週の気づきの1件。
class InsightItem {
  const InsightItem({
    required this.key,
    required this.section,
    required this.text,
    required this.firstStep,
    required this.sources,
    this.reaction,
    this.answers = const [],
  });

  /// 項目のキー（本体が決める）。
  final String key;

  /// 欄（[insightSectionLabels]のキー）。
  final String section;

  /// AIが書いた本文（未検証）。
  final String text;

  /// 止まっている意図の、最初の一歩（未検証）。なければnull。
  final String? firstStep;

  /// 根拠のメモ。
  final List<InsightSource> sources;

  /// 本体に記録された本人の反応（[insightReactionLabels]のキー）。反応がなければnull。
  final String? reaction;

  /// この項目への答えのメモ（古い順）。
  final List<InsightAnswer> answers;
}

/// 今週の気づきの項目への答えのメモ。
class InsightAnswer {
  const InsightAnswer({required this.inputId, required this.at});
  final String inputId;
  final DateTime at;
}

/// 今週の気づきへの反応（本体の受付操作 insight-reaction）。noneは前の反応を外す依頼。
const insightReactions = ['useful', 'off-target', 'none'];
const insightReactionLabels = {'useful': '役に立った', 'off-target': '的外れ'};

/// 「答える」を出す欄。問いと、止まっている意図（「まだ調べますか」のように問いの形で書かれる）。
const insightAnswerSections = {'questions', 'stalled'};

/// 今週の気づきの項目に答えるときの対象。答えはふつうのメモとして保存し、どの気づきへの答えかをmetaで添える。
class InsightAnswerTarget {
  const InsightAnswerTarget({
    required this.runId,
    required this.itemKey,
    required this.question,
  });
  final String runId, itemKey;

  /// 答える問い（AIが書いた本文）。メモだけを読んでも何への答えか分かるよう、metaに残す。
  final String question;

  /// 本体が答えとして結び付けるmeta（本体のinsight-feedback.tsと同じキー）。
  Map<String, String> get meta => {
    'capture_mode': 'insight-answer',
    'insight_run': runId,
    'insight_key': itemKey,
    'insight_question': question.length > 2000
        ? question.substring(0, 2000)
        : question,
  };
}

/// 気づきの根拠のメモ。
class InsightSource {
  const InsightSource({
    required this.inputId,
    required this.at,
    required this.corrected,
  });
  final String inputId;
  final DateTime at;

  /// 気づきを作った後に、このメモへ訂正が届いたか。
  final bool corrected;
}

/// 今週の気づきの欄と見出し（表示順）。
const insightSectionLabels = {
  'connections': 'つながり',
  'shifts': '考えの変化',
  'stalled': '止まっている意図',
  'actions': '次の一手の提案',
  'questions': '問い',
};

/// 週次の統合が失敗した理由の表示。
const insightFailureLabels = {
  'invalid-output': '応答の形式が不正',
  'timeout': '応答待ちの時間切れ',
  'prompt-too-large': '送る内容が大きすぎる',
  'llm-error': 'モデルの呼び出しに失敗',
  'interrupted': '実行が途中で止まった',
};

/// 本体が書く、似ているアイデアの未確認の組（90_system/idea-index.json）。
class IdeaCandidate {
  const IdeaCandidate(this.a, this.b, this.score, this.hashA, this.hashB);

  /// アイデアID（IDEA-…）。昇順。
  final String a, b;
  final double score;

  /// 本体が索引を作ったときのIDEAファイルのhash。束ねる依頼はこれに結び付ける。
  final String hashA, hashB;
  String other(String id) => id == a ? b : a;
  bool has(String id) => id == a || id == b;
}

/// 本人が束ねたアイデア。[ideas]の先頭が代表（元のメモが最も新しいもの）。
class IdeaGroup {
  const IdeaGroup(this.representative, this.ideas, this.links);
  final String representative;
  final List<String> ideas;

  /// 束をつないでいる、本人が束ねた組（ideaPairKey）。束から外すにはこの組を別の話にする。
  final Set<String> links;
  bool linksDirectly(String a, String b) => links.contains(ideaPairKey(a, b));
}

/// 似ているアイデアの判断（束ねる・別の話）の依頼の対象。
String ideaPairKey(String a, String b) =>
    a.compareTo(b) < 0 ? '$a/$b' : '$b/$a';
const ideaLinkActions = ['link', 'separate'];
final ideaIdPattern = RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$');

/// Miniでの受付・定義の同期を待っている、アプリからの人の登録依頼。
class PendingPersonAdd {
  PendingPersonAdd({
    required this.requestId,
    required this.personId,
    required this.name,
    required this.aliases,
    required this.state,
  });
  final String requestId, personId, name, state;
  final List<String> aliases;
}

/// 本体が書く「いつかやる」の一覧（90_system/someday.json）の1行。最後に見直した日の古い順に並ぶ。
/// kindは item（本人が移した次の一手・未解決）・project（休止中のプロジェクト）・idea（本人が置いたアイデア）。
/// reviewedは最後に見直した日（置いた日を含む）。休止した日も見直した記録もないプロジェクトではnull。
class SomedayEntry {
  const SomedayEntry({
    required this.kind,
    required this.id,
    required this.title,
    required this.since,
    required this.reviewed,
    this.scope,
    this.section,
    this.label = '',
    this.path,
    this.place,
  });

  /// item・project・idea。
  final String kind;

  /// 項目は項目キー、プロジェクトはプロジェクトID、アイデアはアイデアID。
  final String id;

  /// 項目は本文（[label]を除く）、プロジェクトは名前、アイデアは要約。
  final String title;
  final String? since, reviewed;

  /// 項目の置き場（プロジェクトIDか、プロジェクト未定の`_unassigned`）と欄（next・open）、行頭の区分。
  final String? scope, section;
  final String label;

  /// アイデアのファイル（20_ideas/IDEA-….md）。
  final String? path;

  /// 項目の置き場の名前（プロジェクト名か「プロジェクト未定」）。
  final String? place;

  /// 一覧の中で行を区別するキー（種類と対象）。
  String get ref => '$kind:${scope == null ? '' : '$scope:'}$id';

  /// 最後に見直してから[today]までの日数。見直した記録がなければnull。
  int? days(String today) =>
      reviewed == null ? null : waitingDays(reviewed!, today);

  /// 見直していないとみなす行か（最後に見直してから[reviewDays]日以上、または見直した記録がない）。
  bool stale(String today, int reviewDays) =>
      reviewed == null || waitingDays(reviewed!, today) >= reviewDays;
}

/// 「いつかやる」を見直していないとみなす日数の既定（本体の`someday_review_days`がないとき）。
const somedayReviewDaysDefault = 30;

/// 本体のsomeday-reviewsの判断。add: アイデアを置く / keep: そのまま / start: 始めた / drop: やめた（しまう） /
/// reopen: しまったアイデアをアイデアの一覧へ戻す。
const somedayReviewActions = ['add', 'keep', 'start', 'drop', 'reopen'];

/// 本人がしまったアイデア（本体の「いつかやる」の一覧の`closed_ideas`）。アイデアの一覧から外し、「しまったアイデア」に並べる。
/// [action]は start（始めた）か drop（やめた・しまった）、[on]はしまった日。
class ClosedIdea {
  const ClosedIdea({required this.id, required this.action, required this.on});
  final String id, action, on;
}

/// 本体が書く週次レビューの点検の一覧（90_system/weekly-review.json）の、項目を指す行。
/// [scope]はプロジェクトIDか、プロジェクト未定の`_unassigned`。[date]は段によって、根拠のメモの日付（長く残っている項目）・
/// 頼んだ日（連絡待ち）・期日（期日）。
class WeeklyItem {
  const WeeklyItem({
    required this.scope,
    required this.key,
    required this.section,
    required this.label,
    required this.text,
    required this.date,
    this.bucket,
    this.check = false,
  });
  final String scope, key, section, label, text, date;

  /// 期日の区分（overdue・today・week）。期日の段の行だけ。
  final String? bucket;

  /// 連絡待ちで、見直す日が来たもの。
  final bool check;
}

/// 週次レビューの点検の一覧の、進行中のプロジェクト1件。[next]は連絡待ち・「いつかやる」を除いた次の一手の数
/// （本体が項目一覧を読めなかったときはnull）。
class WeeklyProject {
  const WeeklyProject({
    required this.id,
    required this.title,
    required this.next,
    required this.open,
    required this.waiting,
    required this.hints,
    required this.stale,
  });
  final String id, title;
  final int? next, open;
  final int waiting, hints;
  final bool stale;

  /// 次の一手も連絡待ちもないプロジェクト（次の一手を足すか、休止・完了にする）。
  bool get empty => next == 0 && waiting == 0;
}

/// 本体が書く週次レビューの点検の一覧。行はモデルを使わずに作られ、アプリは今の項目一覧と照らして片付いた行を除く。
class WeeklyReview {
  const WeeklyReview({
    required this.generatedAt,
    required this.intervalDays,
    required this.nextStaleDays,
    required this.openStaleDays,
    required this.projectStaleDays,
    required this.lastReviewId,
    required this.lastReviewOn,
    required this.candidates,
    required this.drafts,
    required this.unassignedActions,
    required this.unassignedSuggestions,
    required this.projects,
    required this.lingering,
    required this.lingeringTotal,
    required this.waiting,
    this.progressStale = const [],
    this.progressStaleTotal = 0,
    required this.dated,
    required this.datedTotal,
    required this.somedayTotal,
    required this.somedayStale,
  });
  final DateTime generatedAt;
  final int intervalDays, nextStaleDays, openStaleDays, projectStaleDays;

  /// 最後に本人が見直しを報告した記録のIDと日付（YYYY-MM-DD）。記録がなければnull。
  final String? lastReviewId, lastReviewOn;
  final int candidates, drafts, unassignedActions, unassignedSuggestions;
  final List<WeeklyProject> projects;
  final List<WeeklyItem> lingering, waiting, dated;
  final int lingeringTotal, datedTotal, somedayTotal, somedayStale;

  /// 止まった取りかかり中（印もひとことも長く更新していない次の一手。更新の古い順）と、その総数。対応前の本体では空。
  /// 行の日付（[WeeklyItem.date]）は始めた日。
  final List<WeeklyItem> progressStale;
  final int progressStaleTotal;

  /// 最後に見直してから[today]までの日数。記録がなければnull。
  int? daysSinceReview(String today) =>
      lastReviewOn == null ? null : waitingDays(lastReviewOn!, today);

  /// 週次レビューを促すか（記録がないか、最後の見直しから間隔の日数以上）。
  bool due(String today) {
    final days = daysSinceReview(today);
    return days == null || days >= intervalDays;
  }
}

/// 週次レビューの段（点検の順）。insightsは今週の気づきがあるときだけ使う。
const weeklySteps = [
  'insights',
  'inbox',
  'unassigned',
  'projects',
  'stale',
  'waiting',
  'dates',
  'someday',
  'finish',
];

/// 週次レビューの段の名前。
const weeklyStepLabels = {
  'insights': '今週の気づき',
  'inbox': '確認待ち',
  'unassigned': 'プロジェクト未定',
  'projects': '進行中のプロジェクト',
  'stale': '停滞',
  'waiting': '連絡待ち',
  'dates': '期日',
  'someday': 'いつかやる',
  'finish': '見直した',
};

/// 週次レビューの途中の進み具合（端末だけに保存する。Vaultには書かない）。
/// [base]は始めた時点の最後の見直しの記録ID（なければ空）。別の端末やCLIで見直しを報告すると、続きは捨てる。
class WeeklyProgress {
  const WeeklyProgress({
    required this.step,
    required this.started,
    required this.base,
  });
  final String step, started, base;

  static WeeklyProgress? fromJson(Object? value) {
    if (value is! Map) return null;
    final step = value['step'],
        started = value['started'],
        base = value['base'];
    if (step is! String ||
        !weeklySteps.contains(step) ||
        !validScheduleDate(started) ||
        base is! String) {
      return null;
    }
    return WeeklyProgress(step: step, started: started as String, base: base);
  }

  Map<String, Object> toJson() => {
    'step': step,
    'started': started,
    'base': base,
  };
}

/// 望む結果の行（本体の`outcomeLines`と同じ規則）。制御文字を空白にし、各行の前後の空白・空の行・行頭の箇条書きの印を除く。
/// 登録簿hashを本体と同じに求めるのに使うので、規則を変えるときは本体とそろえる。
List<String> projectOutcomeLines(String? outcome) => (outcome ?? '')
    .replaceAll(RegExp(r'\r\n?'), '\n')
    .split('\n')
    .map(
      (l) => l
          .replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f]+'), ' ')
          .trim()
          .replaceFirst(RegExp(r'^(?:[-*+](?:\s+|$)|・\s*)+'), '')
          .trim(),
    )
    .where((l) => l.isNotEmpty)
    .toList();

/// 望む結果の上限（本体の既定。対応した本体は`intake-features.json`の`project_outcome`で示す）。
const projectOutcomeChars = 500, projectOutcomeMaxLines = 10;

/// AIへ渡し、登録簿hashに含める望む結果（本体の`outcomeForPrompt`と同じ）。書いていなければnull。
String? projectOutcomeForPrompt(String? outcome) {
  final text = String.fromCharCodes(
    projectOutcomeLines(outcome).join('\n').runes.take(projectOutcomeChars),
  );
  return text.isEmpty ? null : text;
}

/// 送る前の望む結果の正規化（本体の`normalizeOutcome`・`cleanOutcome`と同じ）。改行をLFにし、タブを空白にし、
/// 各行の前後の空白と空の行を除く。表示する行が残らない文（箇条書きの印だけなど）は空文字（外す）にする。
/// 上限の文字数はUTF-16の単位（`length`）で数える（本体と同じ）。
String normalizeProjectOutcome(String text) {
  final value = text
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .replaceAll('\t', ' ')
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .join('\n');
  return projectOutcomeLines(value).isEmpty ? '' : value;
}

/// 資料の名前の文字数の上限（本体の`REFERENCE_TITLE_CHARS`）。本体が`intake-features.json`で示す値を優先する。
const referenceTitleChars = 100;

/// 資料の名前に秘密情報らしい文字列があるときの案内。
const referenceTitleSecretMessage =
    '資料の名前に秘密情報らしい文字列があります。名前は資料棚とホームにそのまま載るので、別の名前にしてください。';

/// 資料の名前として送れるか（1行・前後に空白なし・上限以内）。本体の検証と同じ規則。
bool validReferenceTitle(Object? value, {int max = referenceTitleChars}) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= max &&
    value.trim() == value &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value);

/// 本体が書く資料の一覧（90_system/references.json）の、資料棚に載る1件。新しい順に並ぶ。
/// [label]は資料棚に示す文（本人が付けた名前、なければAIの要約、AIが読み取る前は本文の1行目）。
class ReferenceEntry {
  const ReferenceEntry({
    required this.inputId,
    required this.label,
    required this.title,
    required this.aiSummary,
    required this.addedByPerson,
    this.markId,
    required this.unorganized,
    this.failed = false,
    required this.urls,
    required this.skippedUrls,
    this.file,
    required this.projects,
    required this.project,
    required this.corrected,
    required this.pendingCorrection,
    required this.occurredAt,
  });

  /// メモに添えたファイル（PDF・画像など）。なければnull。
  final HubFile? file;

  /// 元のメモ（訂正を除いた最初の入力）のID。
  final String inputId;
  final String label;

  /// 本人が付けた資料の名前。付けていなければnull。
  final String? title;

  /// AIの一行要約（未検証）。AIがまだ読み取っていなければnull。
  final String? aiSummary;

  /// 本人が資料にした（true）か、AIが参考資料に分類した（false）か。
  final bool addedByPerson;

  /// いま効いている本人の記録のID。AIの分類だけで載った資料ではnull。
  final String? markId;

  /// AIがまだ読み取っていない・読み取りに失敗した（本人が資料にしたメモだけがこの状態で載る）。
  final bool unorganized, failed;

  /// 本文から取り出したURL（http・httpsだけ。取得・確認はしていない）と、載せなかったURLの数。
  final List<String> urls;
  final int skippedUrls;

  /// 資料が載るプロジェクト（AIの関連候補を含む）と、本人が指定したプロジェクト。
  final List<String> projects;
  final String? project;
  final bool corrected, pendingCorrection;
  final DateTime? occurredAt;
}

/// 本人が資料棚から外した資料（外した日時の新しい順）。[title]は外す前に付けていた名前で、戻すときに使う。
class RemovedReference {
  const RemovedReference({
    required this.inputId,
    required this.label,
    required this.title,
    this.markId,
    this.file,
    required this.projects,
    required this.project,
    required this.removedAt,
    required this.occurredAt,
  });
  final String inputId, label;

  /// メモに添えたファイル。資料棚から外してもファイルとメモは残る。
  final HubFile? file;
  final String? title, project;

  /// 外した記録のID。
  final String? markId;
  final List<String> projects;
  final DateTime? removedAt, occurredAt;
}

/// 資料の一覧。[generatedAt]は本体が一覧を作った時刻、[marksThrough]は一覧に反映した記録の最新の作成時刻
/// （依頼が一覧に反映されたかの判断に使う。古い本体ではnullで、[generatedAt]で判断する）。
class ReferenceIndex {
  const ReferenceIndex({
    required this.generatedAt,
    this.marksThrough,
    required this.entries,
    required this.removed,
  });
  final DateTime generatedAt;
  final DateTime? marksThrough;
  final List<ReferenceEntry> entries;
  final List<RemovedReference> removed;
}
