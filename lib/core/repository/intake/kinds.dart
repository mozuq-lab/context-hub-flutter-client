part of '../../repository.dart';

/// 受付の依頼1種類の定義。登録表（[_intakeKinds]）に並べると、受付の読み取り（`_readIntake`）が
/// 操作名で振り分け、形の確認・見出し・受領結果の確認・反映待ちの記録をこの定義で行う。
///
/// 定義は本体の登録表（`packages/core/src/intake/operations/`）と同じまとまりのファイルに置く:
/// memos（メモ・訂正・資料・やり直し）、decisions（候補と方針の判断）、projects（プロジェクト）、
/// items（項目の印と報告）、reviews（見直し・締め・アイデア・気づき）、others（そのほか）。
/// 新しい依頼を足すときは、定義を1つ足して登録表に並べる（操作名の一覧も登録表から作る）。
class _IntakeKind {
  const _IntakeKind(
    this.operations, {
    required this.title,
    this.check,
    this.prepare,
    this.accept,
    this.resultInput = true,
    this.comparison = false,
    this.refused,
    this.apply,
    this.record,
    this.reverse,
    this.words,
  });

  /// 操作名（frontmatterの`operation`）。同じ定義で扱う種類（採用と却下、統合と取り消し）はまとめて持つ。
  final List<String> operations;

  /// 依頼の形の確認。合わなければ[FormatException]を投げ、読めない依頼として扱わせる。
  final void Function(
    HubRepository repo,
    Map<String, dynamic> m,
    MarkdownDocument doc,
  )?
  check;

  /// 形の確認の後、見出しを作る前に、依頼から読み取っておくもの（現状を戻す依頼の対象など）。
  final void Function(HubRepository repo, _IntakeRead read)? prepare;

  /// 受付の一覧に出す見出し。
  final String Function(HubRepository repo, _IntakeRead read) title;

  /// Mac miniが受け付けた依頼の受領結果（`result`）を確かめ、読んだIDなどを[_IntakeRead]に残す。
  /// 合わなければ[FormatException]を投げる。[input]は受領結果の`inputId`が指す入力（[resultInput]がfalseならnull）。
  final void Function(
    HubRepository repo,
    _IntakeRead read,
    Map result,
    Map ack,
    HubRecord? input,
  )?
  accept;

  /// 受領結果の`inputId`が、この依頼で作った入力か。整理のやり直し・資料の印の`inputId`は対象のメモ
  /// （依頼で作った入力ではない）なので、依頼の状態（整理済み・整理失敗）には使わない。
  final bool resultInput;

  /// 比較用の画面で、端末に残した本人の入力と受領結果を照合する依頼。
  final bool comparison;

  /// Mac miniが理由付きで断ったときに、見出しの説明を依頼の種類に合わせて書き換える。
  final void Function(_IntakeRead read, Map error)? refused;

  /// 状態が決まった後に、反映待ちなどを記録する。複数の依頼をまとめて判断するものは[_IntakeScan]に集める。
  final void Function(HubRepository repo, _IntakeRead read, _IntakeScan scan)?
  apply;

  /// 受領結果から、答えの記録のIDを読む（[_IntakeRead.recordId]に残す）。合わなければ[FormatException]を投げる。[reverse]の
  /// ある種類では必ず指定する。依頼のファイルがもう残っていないとき（取り消しが間に合わなかったなど）も、ここから読む。
  final String? Function(String operation, Map result)? record;

  /// 送った答えを、受け取られた後に元へ戻す方法（[HubRepositoryReversals.reversalOf]）。すべての記録を読み終えてから、
  /// 受け取られる前（反映を待っている）と、受け取られた後に呼ぶ。戻す操作のない答えではnullを返し、戻す操作のない種類では、指定しない。
  final AnswerReversal? Function(HubRepository repo, _IntakeRead read)? reverse;

  /// 依頼に入っている、本人の書いた文。あれば、取り消す前に確かめ（[IntakeStatus.written]）、断られたときにも全部を読めるように
  /// 出す（[HubRepositoryRefused.sentWords]）。
  /// 指定しなければ、本文を書いた文とし、いつも確かめる（新しい種類の文を、黙って消さないため）。
  final _Words? words;
}

typedef _Words = List<String> Function(
  Map<String, dynamic> m,
  MarkdownDocument doc,
);

/// 文を持たない依頼（日付・印・選ぶだけのもの）の[_IntakeKind.words]。
List<String> _noWords(Map<String, dynamic> m, MarkdownDocument doc) => const [];

/// 文を本文に書く依頼（ひとこと・現在地など）の[_IntakeKind.words]。書かずに送ったときは、確かめない。
List<String> _bodyWords(Map<String, dynamic> m, MarkdownDocument doc) => [
  if (doc.body.trim() case final text when text.isNotEmpty) text,
];

/// 依頼の欄[value]の[keys]に書いてある文（文の並びの欄は、1つずつ）。
List<String> _wordsIn(Object? value, List<String> keys) => [
  if (value is Map)
    for (final key in keys)
      for (final text in value[key] is List ? value[key] as List : [value[key]])
        if (text is String && text.isNotEmpty) text,
];

/// 並びをまとめて送る依頼の[list]の、1件ずつの[keys]に書いてある文。
List<String> _wordsInEach(Object? list, List<String> keys) => [
  if (list is List)
    for (final entry in list) ..._wordsIn(entry, keys),
];

/// 受付ファイル1件を読む間に、定義の段階の間で受け渡すもの。
class _IntakeRead {
  _IntakeRead(this.m, this.doc);

  /// 依頼のfrontmatterと本文。
  final Map<String, dynamic> m;
  final MarkdownDocument doc;

  /// 受付の一覧に載せる状態。見出しを作った後に作る。
  late final IntakeStatus item;

  /// 受領結果から読んだ記録のID（項目の印・プロジェクトの変更など、依頼の種類ごとに1つ）。
  String? recordId;

  /// 依頼が指す項目の置き場とキー。答えを取り消す依頼では、受領結果から読む。
  late ({String scope, String key})? place = switch (m) {
    {'project_id': final String scope, 'item_key': final String key} => (
      scope: scope,
      key: key,
    ),
    _ => null,
  };

  /// 答えを取り消す依頼が断られた記録（説明は、元の依頼を読んでから書く）。
  Map? refusal;

  /// 依頼のファイルがもう残っていない答え（受領記録だけから読んだもの）。反映待ちの記録がないので、反映されたかは一覧の時刻で
  /// 確かめる。
  bool taken = false;

  /// 候補を断る・戻す依頼のうち、本体が飛ばした候補と、その理由（`missing`・`in-use`など）。
  Map<CandidateTarget, String> skipped = const {};

  /// 受領記録の受け付けた時刻（定例の回・記録に聞くで使う。好みの依頼は[preferenceAck]に持つ）。
  DateTime? received;

  /// 定例の回を片付けた後の次の期日。回を取り消す依頼では、戻した期日。
  String? nextDue;

  /// 好みの依頼の受領結果: 記録した好みのまとまりと、受け付けた時刻。
  ({List applied, DateTime? received})? preferenceAck;

  /// 行動・資料として保存したメモの依頼で、本体が作った入力のID。プロジェクトの作成に添えた最初の次の一手の入力ID。
  String? capturedInputId, creationActionId;

  /// 本体が受け取ったが、作られた原文がこの端末にまだ届いていないメモ・訂正の、受け取った時刻。
  DateTime? awaitingInputSince;

  /// 訂正の原文が同期されたか。現状を戻す依頼で、手で変えた行をメモとして残したか。
  bool correctionSynced = false, acceptedMemo = false;

  /// 現状を戻す依頼の対象のプロジェクト（NOW.mdでなければnull）。
  String? conflictProject;

  /// プロジェクトの作成に添えた最初の次の一手が引き継ぐ元の行。
  ActionSource? creationFrom;
}

/// 受付の一覧を読む間に、複数の依頼をまとめて判断するために集めるもの。
class _IntakeScan {
  /// アイデアを束ねる・別の話とする依頼（同じ組への判断は最後の依頼だけが有効）。
  final ideaLinks = <(IntakeStatus, Map, String?)>[];

  /// 札・領域の語彙を変える依頼（好みのcontexts・areas）。2番目は依頼の変えた日時と値。
  final vocabularies = {
    for (final g in vaultPreferenceGroups)
      g: <(IntakeStatus, ({DateTime at, Map<String, dynamic> value}))>[],
  };

  /// AIの候補を断る・戻す依頼（同じ候補への依頼は最後のものだけが有効）。
  final candidateDeclines = <_IntakeRead>[];

  /// 反映された答えを取り消す依頼（何についての答えかは、元の依頼を読んでから引く）。
  final answerUndos = <_IntakeRead>[];

  /// 今週の気づきへの反応。
  final reactions = <(IntakeStatus, Map, String?)>[];
}

/// 登録表。並びは本体の登録表（`intake-features.json`の`operations`）と同じ。
final List<_IntakeKind> _intakeKinds = [
  _captureKind,
  _correctKind,
  _decisionKind,
  _knowledgeRetireKind,
  _projectStatusKind,
  _projectDefinitionKind,
  _itemResolutionKind,
  _itemHintDismissKind,
  _itemScheduleKind,
  _itemOccurrenceKind,
  _itemEffortKind,
  _itemContextsKind,
  _itemWaitKind,
  _itemSomedayKind,
  _somedayReviewKind,
  _weeklyReviewKind,
  _gitDraftDismissKind,
  _projectCreateKind,
  _conflictResolveKind,
  _ideaLinkKind,
  _projectMergeKind,
  _insightReactionKind,
  _askKind,
  _clientPreferencesKind,
  _policyKeepKind,
  _personDefinitionKind,
  _organizeRetryKind,
  _projectAreaKind,
  _itemStepsKind,
  _referenceMarkKind,
  _itemBlocksKind,
  _dayCloseKind,
  _itemProgressKind,
  _itemAgendaKind,
  _itemRoundKeepKind,
  _itemReferencesKind,
  _projectMilestonesKind,
  _itemMilestoneKind,
  _recordRevisitKind,
  _itemPromiseKind,
  _itemDelegationKind,
  _recordExcerptKind,
  _projectMetricsKind,
  _metricValueKind,
  _projectConcernsKind,
  _researchKind,
  _itemOptionsKind,
  _goalsKind,
  _keywordHintDismissKind,
  _itemUnfoldKind,
  _itemWaitReplyKind,
  _itemDecisionCheckKind,
  _itemQuestionKind,
  _itemAnswerKind,
  _itemDecisionMarkKind,
  _periodNoteKind,
  _memoSplitKind,
  _projectCurrentKind,
  _candidateDeclineKind,
  _answerUndoKind,
  _researchCancelKind,
  _organizeSkipKind,
  _workChangeKind,
];

/// 操作名 → 定義。
final Map<String, _IntakeKind> _intakeKindByOperation = {
  for (final kind in _intakeKinds)
    for (final operation in kind.operations) operation: kind,
};

/// このアプリが読める依頼の操作名（登録表の順）。
final List<String> intakeOperationNames = [
  for (final kind in _intakeKinds) ...kind.operations,
];

// 定義から使う、依頼と受領結果の共通の確かめ。

final _sha256Pattern = RegExp(r'^[a-f0-9]{64}$');

/// 64文字の16進（hash・項目キー）か。
bool _isSha256(Object? v) => v is String && _sha256Pattern.hasMatch(v);

/// 本人の確認だけの依頼（本文が空で`confirmed: true`）か。
bool _confirmedEmpty(Map<String, dynamic> m, MarkdownDocument doc) =>
    doc.body.trim().isEmpty && m['confirmed'] == true;

/// プロジェクトの依頼の対象（`project_id`）と、確認した定義のhash（`project_hash`）。
bool _projectTarget(Map<String, dynamic> m) =>
    m['project_id'] is String &&
    projectIdPattern.hasMatch(m['project_id']) &&
    _isSha256(m['project_hash']);

/// 項目の依頼の対象（`project_id`と`item_key`）。[unassigned]ならプロジェクト未定の置き場も指せる。
bool _itemTarget(Map<String, dynamic> m, {bool unassigned = true}) =>
    m['project_id'] is String &&
    ((unassigned && m['project_id'] == unassignedScope) ||
        projectIdPattern.hasMatch(m['project_id'])) &&
    _isSha256(m['item_key']);

/// 別名・キーワードの並び（文字列を200件まで）。
bool _intakeTerms(Object? v) =>
    v is List && v.length <= 200 && v.every((t) => t is String);

/// 受領結果の記録のID（`<prefix>-<ULID>`）と`deduped`を確かめて、IDを返す。
String _ackRecordId(Map r, String field, String prefix) {
  final id = r[field];
  if (id is! String ||
      !RegExp('^$prefix-[0-9A-HJKMNP-TV-Z]{26}\$').hasMatch(id) ||
      r['deduped'] is! bool) {
    throw const FormatException();
  }
  return id;
}

/// 受領結果が依頼と同じ項目（`projectId`・`itemKey`）を指すか確かめる。
void _ackSameItem(Map r, Map<String, dynamic> m) {
  if (r['projectId'] != m['project_id'] || r['itemKey'] != m['item_key']) {
    throw const FormatException();
  }
}

/// 確かめに合わなければ[FormatException]を投げる。
void _require(bool ok) {
  if (!ok) throw const FormatException();
}
