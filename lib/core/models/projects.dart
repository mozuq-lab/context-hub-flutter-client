part of '../models.dart';

// プロジェクト（定義・状態・統合・領域・作成の依頼・望む結果）。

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

/// 本体のproject-mergesと同じ操作。
const projectMergeActions = ['merge', 'unmerge'];

/// 本体のproject-statusと同じ状態。旧版の自由記述は進行中として扱う。
const projectLifecycles = ['active', 'paused', 'done'];
const projectLifecycleLabels = {'active': '進行中', 'paused': '休み', 'done': '終わり'};

/// 本体と同じ、休止・完了にするときに添える締めのひとことの上限（STATUS_NOTE_CHARS・STATUS_NOTE_LINES）。
/// 本体が対応しているか・上限は`intake-features.json`の`project_status_note`で確かめる（[IntakeFeatures.statusNoteLimits]）。
const statusNoteChars = 300, statusNoteLines = 3;

/// 締めのひとことの見出し。休止では再開するときの手がかり、完了ではどうなったか・次に活かすことを書く。
const statusNoteLabels = {'paused': 'また始めるときの手がかり', 'done': '締めのひとこと'};

/// 本体と同じ、休止したプロジェクトの再開を考える日を選べる範囲（PROJECT_RESUME_MAX_DAYS。決めた日の翌日から2年）。
/// 本体が対応しているか・上限・候補の月数は`intake-features.json`の`project_resume`で確かめる（[IntakeFeatures.resumeLimits]）。
const projectResumeMaxDays = 731;

/// 再開を考える日の候補（決めた日からの月数）と、選べる日数の上限。
typedef ProjectResumeLimits = ({int maxDays, List<int> months});

/// 再開を考える日として受け付けるか。[decidedOn]は本人が決めた日。本体の`projectResumeDateAllowed`と同じ。
bool projectResumeDateAllowed(
  String date,
  String decidedOn, [
  int maxDays = projectResumeMaxDays,
]) =>
    validScheduleDate(date) &&
    date.compareTo(decidedOn) > 0 &&
    date.compareTo(addScheduleDays(decidedOn, maxDays)) <= 0;

/// 整えた締めのひとこと（[normalizeDayNote]と同じ規則で整えたもの）が、本体の検査を通るか。
bool validStatusNote(Object? value) =>
    validShortNote(value, statusNoteChars, statusNoteLines);

/// 今の状態（休止・完了）にした切り替えに本人が添えた締めのひとこと。
typedef StatusNote = ({String status, String note, String changedAt});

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

  /// 項目を片付けた・現在地を書いた日時（NOWのfrontmatterのlast_moved_at）。上の2つより新しいときだけ本体が書く。
  DateTime? lastMovedAt;

  /// 最後に動いた日時。最終根拠と、定例の回を最後に完了した日時と、項目を片付けた・現在地を書いた日時の、いちばん新しいもの
  /// （本体のHOMEと同じ）。停滞と「最近動いた順」はこれで判断する（メモを書かずに、定例や片付けだけをこなしている
  /// プロジェクトを止まっているとしない）。
  DateTime? get lastActivityAt =>
      [?lastEvidenceAt, ?lastOccurrenceAt, ?lastMovedAt].fold<DateTime?>(
        null,
        (a, b) => a == null || b.isAfter(a) ? b : a,
      );

  String notes = '';
  final Map<String, List<NowEntry>> sections = {
    'current': [],
    'next': [],
    'open': [],
    'proposals': [],
  };
  /// 本体の要約にいつも付く注意。画面では欄の見出しの下に小さく添える。
  static const summaryWarning = 'AIの読み取りと、AIの作業の記録をまとめたものです（未検証）。';

  /// 自動で作られる部分が、書かれたときのままでないときの注意。止まった理由（[nowConflict]）が分かっていれば、そちらで伝える。
  static const changedWarning = '現状の整合性を確認できません。手動変更や同期競合の可能性があります。';

  /// まとめ（NOW）がまだないときの知らせ。作ったばかりのプロジェクトなど、うまくいっていないわけではない。
  static const notMade = 'まとめは、まだ届いていません。次の反映で、Mac miniがメモから作ります。';
  final List<String> warnings = [summaryWarning], references = [];

  /// このプロジェクトに関わるメモ（とやること）を編集しているときの様子。編集していなければ空。
  final Set<MemoEditState> edits = {};

  /// 編集した後の文が、まとめ（NOW）にまだ届いていないか。届くまで、AIに渡す文章は作らない。
  bool get beforeEdit => edits.any((e) => e != MemoEditState.reached);

  /// まとめが、本体が書いたときのままか（手で変えた・同期の途中なら偽）。
  bool get intact => !warnings.any((w) => w.contains('整合性'));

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

  /// 本体がほぼ同じ行として代表の行へまとめた行（項目一覧の`folds`）。まとめのない一覧・古い本体では空。
  final List<FoldedRow> folds = [];

  /// 「提案」の行の項目キー（項目一覧の`proposals`）と、「やらない」と断った候補（`declined`）。対応前の本体では空。
  final List<ListedProposal> proposals = [];
  final List<DeclinedCandidate> declined = [];

  /// 断った候補の全部の件数。[declined]に載りきらないときだけ、本体が書く。
  int? declinedTotal;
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

  /// 本人が未解決への追加を依頼し、まだNOWの項目一覧に載っていない問い。
  final List<PendingAction> pendingQuestions = [];

  /// 本人が自分の言葉で書いた現在地。書いていない・対応前の本体ではnull。
  ProjectCurrent? ownCurrent;

  /// AIがメモからまとめた、現在地の下書き。ないとき・対応前の本体ではnull。
  CurrentDraft? currentDraft;

  /// 行に結び付いた項目（項目一覧にない行・古い本体ではnull）。
  NowItemRef? itemOf(NowEntry entry) => entry.itemKey == null
      ? null
      : nowItems.where((i) => i.key == entry.itemKey).firstOrNull;

  /// 項目が載っている次の一手・未解決の行（欄から外れた項目ではnull）。
  NowEntry? entryOf(NowItemRef item) => [
    ...sections['next']!,
    ...sections['open']!,
  ].where((e) => e.itemKey == item.key).firstOrNull;

  /// 本人が連絡待ちの印を付けた行か。
  bool waitingEntry(NowEntry entry) => itemOf(entry)?.waiting ?? false;

  /// 本人が「いつかやる」へ移した行か。
  bool somedayEntry(NowEntry entry) => itemOf(entry)?.someday ?? false;

  /// 出典の付いた行のうち、連絡待ちでも「いつかやる」でもないもの（次の一手・未解決の一覧と件数に使う）。
  List<NowEntry> activeEntries(String section) => [
    for (final e in entriesWithSource(section))
      if (!waitingEntry(e) && !somedayEntry(e)) e,
  ];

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
    this.notDoing = const [],
    this.area,
  });

  /// 本人が書いたやらないこと（project.mdの`not_doing`。[projectNotDoingLines]で読んだ行）。書いていなければ空。
  final List<String> notDoing;

  /// 本人が付けた領域（project.mdの`area`）。付けていない・規則に合わない値ならnull（本体と同じ）。
  final String? area;

  /// 本人が書いた望む結果（project.mdの`outcome`）。書いていなければnull。
  final String? outcome;

  /// 表示に使う望む結果の行（空の行と行頭の箇条書きの印を除く）。
  List<String> get outcomeLines => projectOutcomeLines(outcome);
  String get lifecycle =>
      status == 'paused' || status == 'done' ? status : 'active';
  String get lifecycleLabel => projectLifecycleLabels[lifecycle]!;

  /// [lifecycleLabel]に、定義へ手で書かれた知らない状態の名前を添えたもの（知らない状態は、進行中として扱う）。
  String get writtenStatusLabel =>
      lifecycle == status ? lifecycleLabel : '$lifecycleLabel（$status）';

  /// 進行中として扱うか。統合済みのプロジェクトは、状態が進行中のままでも統合先に含めて扱うので数えない（本体と同じ）。
  bool get active => lifecycle == 'active' && mergeTarget == null;

  /// 最終根拠からの経過日数（[daysAgo]）。NOWが未生成なら不明。
  int? daysSinceEvidence(DateTime now) =>
      lastEvidenceAt == null ? null : daysAgo(lastEvidenceAt!, now);

  /// 最後に動いてから[projectStaleDays]日を超えた進行中のプロジェクト。定例の回を完了していれば、新しいメモがなくても停滞としない。
  bool stale(DateTime now) =>
      active &&
      lastActivityAt != null &&
      now.difference(lastActivityAt!) > const Duration(days: projectStaleDays);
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

  /// やらないこと（整えた行。空なら送らない）と、本体が示した上限（対応していない本体ではnull）。
  final List<String> notDoing;
  final ({int maxItems, int maxChars, String exclusionReason})? notDoingLimits;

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
    this.notDoing = const [],
    this.notDoingLimits,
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
      return '呼び名は50件まで、それぞれ100文字までで入力してください。';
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
        return '「どうなったら終わりか」に使えない文字が含まれています。';
      }
      if (outcome.length > limits.maxChars ||
          outcome.split('\n').length > limits.maxLines) {
        return '「どうなったら終わりか」は${limits.maxChars}文字・${limits.maxLines}行までにしてください。';
      }
    }
    if (notDoing.isNotEmpty) {
      final max = notDoingLimits?.maxItems ?? projectNotDoingMax,
          chars = notDoingLimits?.maxChars ?? projectNotDoingChars;
      if (normalizeNotDoing(notDoing, max: max, maxChars: chars) == null) {
        return 'やらないことは$max件まで・1件$chars文字までにしてください。';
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
      return '名前・呼び名・キーワードと最初のメモを合わせた量が多すぎます。減らしてください。';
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
    if (notDoing.isNotEmpty) 'not_doing': notDoing,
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
        return '「$hit」は既存のプロジェクト「${p.title}」の名前・呼び名と重なります。既存のプロジェクトを使うか、名前を変えてください。';
      }
    }
    for (final p in pending) {
      if (p.projectId == projectId) return 'このプロジェクトは作成を依頼済みです。「反映待ち」で確かめてください。';
      if (wanted.contains(normalizeProjectName(p.title))) {
        return '「${p.title}」は作成を依頼済みです。「反映待ち」で確かめてください。';
      }
    }
    return null;
  }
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

/// やらないこと（本人が決めた範囲の外）の上限（本体の`PROJECT_NOT_DOING_MAX`・`PROJECT_NOT_DOING_CHARS`。
/// 対応した本体は`intake-features.json`の`project_not_doing`で示す）。文字数はコードポイント（runes）で数える。
const projectNotDoingMax = 5, projectNotDoingChars = 100;

/// やらないことの1行の整え方（本体の`cleanNotDoingLine`と同じ）。制御文字・行区切りを空白にし、前後の空白と行頭の箇条書きの印を除く。
String cleanNotDoingLine(String value) => value
    .replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f\u2028\u2029]+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'^(?:[-*+](?:\s+|$)|・\s*)+'), '')
    .trim();

/// project.mdの`not_doing`の行（本体の`notDoingLines`と同じ）。文字列は改行で分け、文字列の一覧はそのまま読む（ほかの値は空）。
/// 空の行と、NFKC・小文字で同じになる行を除く。上限は確かめない（表示はそのまま、送るときに[normalizeNotDoing]で確かめる）。
List<String> projectNotDoingLines(Object? value) {
  final raw = value is String
      ? value.split(RegExp(r'\r\n?|\n'))
      : value is List
      ? [for (final v in value) if (v is String) v]
      : const <String>[];
  final seen = <String>{}, out = <String>[];
  for (final line in raw.map(cleanNotDoingLine)) {
    if (line.isEmpty || !seen.add(unicode.nfkc(line).toLowerCase())) continue;
    out.add(line);
  }
  return out;
}

/// 送るやらないことの正規化（本体の`normalizeNotDoing`と同じ）。整えた行が上限を超えればnull（本体は断る）。空の一覧は「外す」。
List<String>? normalizeNotDoing(
  List<String> values, {
  int max = projectNotDoingMax,
  int maxChars = projectNotDoingChars,
}) {
  final lines = projectNotDoingLines(values);
  if (lines.length > max || lines.any((l) => l.runes.length > maxChars)) {
    return null;
  }
  return lines;
}

/// 「やらないと決めたこと」として外すときに添える行として送れるか（本体の`notDoingLineSchema`と同じ。1〜100文字・制御文字なし・前後の空白なし）。
bool validNotDoingLine(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= projectNotDoingChars &&
    !RegExp(r'\p{Cc}', unicode: true).hasMatch(value) &&
    value.trim() == value;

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
