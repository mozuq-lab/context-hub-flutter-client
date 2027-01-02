import 'organize_skips.dart';
import 'people.dart';
import 'policies.dart';

import 'dart:convert';
import 'dart:math' as math;

import 'review_candidates.dart';

import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'answer_undos.dart';
import 'models.dart';
import 'run_status.dart';
import 'secrets.dart';
import 'intake_features.dart';
import 'json_record.dart';
import 'parser.dart';
import 'preferences.dart';
import 'tags.dart';
import 'milestones.dart';
import 'revisits.dart';
import 'excerpts.dart';
import 'metrics.dart';
import 'concerns.dart';
import 'goals.dart';
import 'looking_back.dart';
import 'keyword_hints.dart';
import 'wait_replies.dart';
import 'decision_checks.dart';
import 'decisions.dart';
import 'memo_splits.dart';
import 'periods.dart';
import 'record_links.dart';
import 'work_activation.dart';
import 'work_screen.dart';

export 'milestones.dart';
export 'revisits.dart';
export 'excerpts.dart';
export 'metrics.dart';
export 'concerns.dart';
export 'goals.dart';
export 'looking_back.dart';
export 'keyword_hints.dart';
export 'wait_replies.dart';

part 'repository/intake.dart';
part 'repository/intake/kinds.dart';
part 'repository/intake/memos.dart';
part 'repository/intake/decisions.dart';
part 'repository/intake/projects.dart';
part 'repository/intake/items.dart';
part 'repository/intake/reviews.dart';
part 'repository/intake/others.dart';
part 'repository/intake/refusals.dart';
part 'repository/now_items.dart';
part 'repository/item_mark_records.dart';
part 'repository/item_marks.dart';
part 'repository/item_detail.dart';
part 'repository/projects.dart';
part 'repository/unassigned.dart';
part 'repository/references.dart';
part 'repository/reviews.dart';
part 'repository/ideas.dart';
part 'repository/search.dart';
part 'repository/work_context.dart';
part 'repository/research.dart';
part 'repository/day_start.dart';
part 'repository/day_view.dart';
part 'repository/tags.dart';
part 'repository/milestones_revisits.dart';
part 'repository/excerpts_metrics.dart';
part 'repository/concerns_looking_back.dart';
part 'repository/goals.dart';
part 'repository/folds.dart';
part 'repository/candidate_declines.dart';
part 'repository/reversals.dart';
part 'repository/wait_replies.dart';
part 'repository/decision_checks.dart';
part 'repository/decisions.dart';
part 'repository/memo_splits.dart';
part 'repository/periods.dart';
part 'repository/record_links.dart';

/// 元の入力と訂正のチェーン、有効な処理記録、関連するプロジェクト。
typedef _Unit = ({
  HubRecord root,
  List<HubRecord> chain,
  Map<String, dynamic>? receipt,
  Set<String> related,

  /// 本人が指定したプロジェクト。統合済みのプロジェクトは統合先に読み替える。指定がなければnull。
  String? owner,
  // 有効な要約。本体が読み直しを重ねていれば、読み直した要約。
  String? summary,
});

class HubRepository {
  late final review = ReviewRepository(snapshot);

  /// 方針の正本をすべて確かめ直すので、方針を出す画面が初めて使うときに読む（読み込んだVaultごとに1回）。
  late final _policies = ActivePolicies.load(snapshot);
  final VaultSnapshot snapshot;
  final Map<String, HubRecord> records = {};
  final Map<String, HubProject> projects = {};
  final List<String> warnings = [];
  final List<IntakeStatus> intake = [];
  final Map<String, HubRecord> _inputs = {};
  final Map<String, Map<String, dynamic>> _receipts = {};
  final Map<String, Map<String, dynamic>> _statusChanges = {};
  final Map<String, String> _outstandingStatus = {};
  final Map<String, Map<String, dynamic>> _definitionChanges = {};

  /// 本体が記録した領域の変更（PAREA-）と、反映を待っている領域の依頼（プロジェクトごと）。
  final Map<String, Map<String, dynamic>> _areaChanges = {};
  final Map<String, String> _outstandingArea = {};

  /// 本人が頼んだ整理のやり直しの記録（ORT-）と、反映を待っている依頼（入力IDごと）。
  final List<OrganizeRetry> _organizeRetries = [];
  final Map<String, String> _outstandingRetries = {};

  /// 「自動読み取りから外す」とした・やめた記録（OSK-）と、反映を待っている依頼（入力IDごとに、最後のもの）。
  final List<OrganizeSkip> _organizeSkips = [];
  final Map<String, ({String requestId, bool skip, String at})>
  _outstandingSkips = {};
  late final OrganizeSkipState _skipState = organizeSkipState(
    _organizeSkips,
    _organizeRetries,
    (id) => switch (_receipts[id]) {
      null => null,
      final r => (status: r['status'], attempts: r['attempts']),
    },
  );

  late final Set<String>? _droppedRelations =
      HubRepositoryNowItems._readDroppedRelations(
        snapshot.files['90_system/item-relations.json'],
      );

  /// 本体の動作状況。書かない版の本体と、読めないときはnull。
  late final RunStatus? runStatus = _readRunStatus();
  final Map<String, String> _outstandingDefinition = {};
  final Map<String, Map<String, dynamic>> _mergeChanges = {};
  final Map<String, String> _outstandingMerge = {}, _outstandingMergeInto = {};
  final Map<String, DateTime> _resolutionTimes = {};
  final Map<String, String> _latestResolutions = {};

  /// 未解決に戻した記録のID（先の項目が一覧に見当たらないときの状態に使う）。
  final Set<String> _reopenIds = {};

  /// 「提案」の行を引き取ると同時に完了にした記録（本体が`action-done:<行動の入力ID>`の受付IDを付ける）の、行動の入力ID → 記録のID。
  final Map<String, String> _doneInputs = {};

  /// 今も有効な「誤りとして外す」記録（項目ごとの最後の記録が外す操作のもの）。項目キー → 記録。
  final Map<
    String,
    ({String id, String projectId, String inputId, String reason, DateTime at})
  >
  _exclusions = {};

  /// バックアップから復元できるかの確認結果（本体の`ctx backup verify`の記録）。
  BackupStatus backup = const BackupStatus();
  final Map<String, String> _outstandingItems = {};

  /// [_outstandingItems]の依頼の種類（項目キーごと。resolve・reopen・exclude・decline）。
  final Map<String, String> _outstandingItemActions = {};

  /// 項目の印の記録（期日・手間・札など。種類は[_itemMarkRecordKinds]）の作成時刻（種類ごとに記録IDごと）と、
  /// 項目ごとの最新の記録ID（[_ItemMarkRecords.latest]の種類だけ。ほかは空のまま）。
  final Map<_ItemMarkRecords, Map<String, DateTime>> _markTimes = {
    for (final kind in _itemMarkRecordKinds) kind: {},
  };
  final Map<_ItemMarkRecords, Map<String, String>> _latestMarks = {
    for (final kind in _itemMarkRecordKinds) kind: {},
  };

  /// 反映を待っている期日・見直す日の依頼（項目キーごと）。
  final Map<String, String> _outstandingSchedules = {};

  /// 反映を待っている、定例の回を片付ける依頼のある項目（項目キー）。[_outstandingSchedules]にも入れる。
  final Set<String> _outstandingRounds = {};

  /// 反映を待っている手間の目安の依頼（項目キーごと）。
  final Map<String, String> _outstandingEfforts = {};

  /// 反映を待っている場所・道具の札の依頼（項目キーごと）。
  final Map<String, String> _outstandingContexts = {};

  /// 反映を待っている次の一手に添えた資料の依頼（項目キーごと）。
  final Map<String, String> _outstandingItemReferences = {};

  /// 反映を待っている手順の依頼（項目キーごと）。
  final Map<String, String> _outstandingSteps = {};

  /// 反映を待っている先に済ませることの依頼（項目キーごと）。
  final Map<String, String> _outstandingBlocks = {};

  /// 1日の締めの記録（日ごとに最後の締め。日付の古い順）と、消したひとことの締めのID。対応前の本体では空。
  final List<DayClose> dayCloses = [];
  final Set<String> _dismissedDayCloses = {};
  final Set<String> _dayCloseIds = {};

  /// 反映を待っている1日の締め・ひとことを消す依頼（受付ID）。なければnull。
  String? dayCloseRequestId;

  /// 反映を待っている締めの依頼の中身（[dayCloseRequestId]の依頼が、ひとことを消す依頼のときはnull）。
  DayClose? pendingDayClose;

  /// 反映を待っている語彙の変更（好みのまとまりごと: 札のcontexts・領域のareas）。
  final Map<String, ({List<String> items, DateTime at})> _pendingVocabularies =
      {};

  /// 反映を待っている1日の区切りの変更。
  ({int hour, DateTime at})? _pendingDayStart;

  /// このVaultを読む前に使っていた1日の区切り。
  final int _previousDayStart = hubDayStart;

  /// 反映を待っている連絡待ちの依頼（項目キーごと）。
  final Map<String, String> _outstandingWaits = {};

  /// 反映を待っている「次に話すこと」の依頼（項目キーごと）。
  final Map<String, String> _outstandingAgendas = {};
  final Map<String, String> _outstandingPromises = {};
  final Map<String, String> _outstandingDelegations = {};

  /// 反映を待っている、AIからの質問への答え・取り下げ（項目キーごと）。
  final Map<String, String> _outstandingAnswers = {};

  /// 反映を待っている、未解決に並べる選択肢の依頼（項目キーごと）。
  final Map<String, String> _outstandingOptions = {};

  /// 本人が置いたプロジェクトの節目（プロジェクトごとに最後の記録）と、記録のID（反映の確認に使う）。対応前の本体では空。
  final Map<String, ProjectMilestones> _milestones = {};
  final Set<String> _milestoneRecordIds = {};

  /// 反映を待っている節目の並びの依頼（プロジェクトごと）と、節目への振り分けの依頼（項目キーごと）。
  final Map<String, String> _outstandingMilestones = {};
  final Map<String, String> _outstandingItemMilestones = {};

  /// 記録の「また読む日」の記録（本体のrecord-revisits）と、反映を待っている依頼（元の入力IDごと）。対応前の本体では空。
  final List<RecordRevisit> _revisits = [];
  final Map<String, String> _outstandingRevisits = {};

  /// 記録ごとに、本人が最後に判断した予約の記録（読み込んだ後に初めて求める）。
  late final Map<String, RecordRevisit> _latestRevisits = latestRevisits(
    _revisits,
  );

  /// 記録の抜き書きの記録（本体のrecord-excerpts。IDの順）。対応前の本体では空。
  final List<RecordExcerpt> _excerpts = [];

  /// 外していない抜き書き（読み込んだ後に初めて求める）。
  late final Map<String, RecordExcerpt> _activeExcerpts = activeExcerpts(
    _excerpts,
  );

  /// 反映を待っている抜き書きの依頼。足す依頼は元の入力IDごと（依頼IDの並び）、外す依頼は抜き書きのIDごと。
  final Map<String, List<String>> _outstandingExcerptAdds = {};
  final Map<String, String> _outstandingExcerptRemovals = {};
  final Map<String, Set<String>> _pendingExcerptQuotes = {};

  /// プロジェクトの数字（プロジェクトごとに最後の定義の記録）と、定義の記録のID（反映の確認に使う）。
  final Map<String, ProjectMetrics> _metrics = {};
  final Set<String> _metricRecordIds = {};

  /// 数字ごとに、初めて並びに入った定義の記録の日時（まだ値のない数字の古さに使う）。
  final Map<String, DateTime> _metricDefinedAt = {};
  final Map<String, String> _metricFirstRecord = {};

  /// 数字の値の記録（IDの順）。
  final List<MetricValue> _metricValues = [];

  /// 反映を待っている数字の並びの依頼（プロジェクトごと）と、値の依頼（数字のIDごと）。
  final Map<String, String> _outstandingMetrics = {};
  final Map<String, String> _outstandingMetricValues = {};

  /// プロジェクトの懸念（プロジェクトごとに最後の記録）と、記録のID（反映の確認に使う）。
  final Map<String, ProjectConcerns> _concerns = {};
  final Set<String> _concernRecordIds = {};

  /// 反映を待っている懸念の依頼（プロジェクトごと）。
  final Map<String, String> _outstandingConcerns = {};

  /// 反映を待っている懸念の依頼に、見直さないまま入っている懸念（プロジェクトごとの、懸念のIDと見直す日）。
  final Map<String, Map<String, String?>> _keptConcerns = {};

  /// 期間のある目標（最後の記録）と、記録のID（反映の確認に使う）。記録がない・対応前の本体ではnull。
  HubGoals? _goals;
  final Set<String> _goalRecordIds = {};

  /// 反映を待っている目標の依頼。
  String? _outstandingGoals;

  /// 反映を待っている、続いていない定例を「そのまま」にする依頼（項目キーごと）。
  final Map<String, String> _outstandingRoundKeeps = {};

  /// 本体が書く増えた・片付けたの週ごとの推移（90_system/item-flow.json）。対応前の本体や読めないときはnull。
  ItemFlow? itemFlow;

  /// 本体が書く、メモに書いた #タグ の一覧（90_system/tags.json）。対応前の本体・タグのない記録・読めないときはnull。
  TagIndex? tagIndex;

  /// 本体が書くプロジェクトのキーワードの候補（90_system/project-keyword-hints.json）。対応前の本体・読めないときはnull。
  KeywordHints? keywordHints;

  /// 反映を待っている「候補にしない」の依頼（`プロジェクトID/語の比べる形`ごと）。
  final Map<String, String> _outstandingKeywordHintDismissals = {};

  /// 本体が書く連絡待ちの「返事が来たかも」（90_system/wait-replies.json）。対応前の本体・読めないときは空。
  List<WaitReply> waitReplies = const [];

  /// 反映を待っている「違う」の依頼（`置き場/項目キー/入力ID`ごと）。
  final Map<String, String> _outstandingWaitReplyDismissals = {};

  /// 決めたことの答え合わせの記録（90_system/decision-checks/。記録IDの順）。
  List<DecisionCheck> decisionChecks = const [];

  /// 答えを待つ答え合わせと答えた答え合わせ（初めて使うときに集める）。
  late final ({
    List<DecisionCheckView> pending,
    List<DecisionCheckView> answered,
  })
  _decisionChecks = _collectDecisionChecks();

  /// 反映を待っている答え合わせの答えの依頼（解決の記録IDごと）。
  final Map<String, String> _outstandingDecisionChecks = {};

  /// 決めたことの一覧（90_system/decisions.json）。対応前の本体・一覧がまだないときはnull。
  Decisions? decisions;

  /// 反映待ちの、似た未解決への返事（項目キーごと）と、一覧へ入れる・外す依頼（解決の記録IDごと）。
  final Map<String, ({String id, String action})> _outstandingDecisionReplies =
      {};
  final Map<String, String> _outstandingDecisionLists = {};

  /// メモを話ごとに分けた、今の分け方。
  MemoSplitState memoSplits = MemoSplitState();

  /// 本体が選んだ「混ざっているかも」の一覧（今出すものは`mixedMemos`）。
  ({int total, List<MixedMemo> memos}) _mixed = (total: 0, memos: const []);

  /// 件数・一覧で数えない原文の入力ID（分けている元のメモ・分けるのをやめたメモと、その訂正）と、その訂正チェーン。
  final Set<String> _splitHidden = {};
  final List<_Unit> _hiddenUnits = [];

  /// 反映を待っている、分ける・やめる・「このままでいい」の依頼（元のメモの入力IDごと）。
  final Map<String, ({String id, String action})> _outstandingMemoSplits = {};

  /// 月（YYYY-MM）ごとのまとめ（90_system/periods/）と、求めた年のまとめ（年と今日ごと）。対応前の本体では空。
  final Map<String, PeriodSummary> _periodMonths = {}, _periodYears = {};

  /// 月（YYYY-MM）・年（YYYY）ごとの、本人の今のひとこと。
  final Map<String, String> periodNotes = {};

  /// 期間ごとの、最後のひとことの記録ID（消した記録も含む）と、読んだひとことの記録ID。
  final Map<String, String> lastPeriodNoteIds = {};
  final Set<String> _periodNoteIds = {};

  /// 反映を待っている、月・年のひとことの依頼と、書いた文（期間ごと。消す依頼では、文はnull）。
  final Map<String, ({String requestId, String? note})> pendingPeriodNotes = {};

  /// 本体が書く、メモの [[ ]] リンクの一覧（90_system/record-links.json）。対応前の本体・読めないときはnull。
  RecordLinks? recordLinks;

  /// 読み込んだ記録の本文から拾ったタグ（記録IDごと。求めたものだけを覚える）。
  final Map<String, List<String>> _tagsOf = {};
  List<({String tag, String key, int count})>? _tagChoices;

  /// 反映を待っている取りかかり中の依頼（項目キーごと）。
  final Map<String, String> _outstandingProgress = {};

  /// 反映を待っている「いつかやる」へ移す依頼（項目キーごと）。
  final Map<String, String> _outstandingSomedays = {};
  final Map<String, _SomedayMove> _outstandingSomedayMoves = {};

  /// 本人が付けた印・報告の記録（作った順。「これまでの動き」を出すときに初めて読む）。
  late final List<_ItemRecord> _itemRecords = _readItemRecords();

  /// [_itemRecords]の本文（記録IDごと）と、記録に残っている項目キー → 項目の入力ID。
  late final Map<Object?, Map<String, dynamic>> _itemRecordById = {
    for (final r in _itemRecords) r.j['id']: r.j,
  };
  late final Map<Object?, Object?> _itemInputs = {
    for (final r in _itemRecords) r.j['item_key']: r.j['input_id'],
  };

  /// 選択肢から決めた解決の記録（解決の記録IDごと。初めて使うときに集める）。
  late final Map<String, ResolvedDecision> _resolutionDecisions =
      _readResolutionDecisions();

  /// 片付けた項目（今も完了・解決のまま。初めて使うときに集める）。「記録」と月・年のふりかえりで使う。
  late final List<DoneItem> doneItems = _collectDoneItems();

  /// 日ごとの記録（初めて使うときに集める）。
  late final Map<String, _DayBucket> _days = _collectDays();

  /// 記録のある日（古い順）。
  late final List<String> _dayDates = _days.keys.toList()..sort();

  /// 週次レビューを見直した日（本人の「見直した」の記録の日付）。
  final Set<String> _weeklyReviewDays = {};

  /// アイデア・休止中のプロジェクトの見直しの記録の作成時刻（記録IDごと）と、反映を待っている依頼（[SomedayEntry.ref]の対象ごと）。
  final Map<String, DateTime> _somedayReviewTimes = {};
  final Map<String, String> _outstandingSomedayReviews = {};

  /// 本体が書く「いつかやる」の一覧（最後に見直した日の古い順）。一覧がない・読めない本体では空。
  final List<SomedayEntry> somedayEntries = [];

  /// 本人がしまったアイデア（アイデアID → しまった判断と日付）。本体の一覧（90_system/someday.json）の`closed_ideas`。
  final Map<String, ClosedIdea> closedIdeas = {};

  /// 「いつかやる」の一覧を本体が書いた日時。見直しの依頼の反映を確かめるのに使う。
  DateTime? somedayGeneratedAt;

  /// 本体が書く週次レビューの点検の一覧。一覧がない・読めない本体ではnull。
  WeeklyReview? weeklyReview;

  /// 本体が書く資料の一覧（いまの資料と、本人が外した資料）。一覧がない・読めない本体ではnull。
  ReferenceIndex? referenceIndex;

  /// 資料を加える・外す記録の作成時刻（記録IDごと）と、反映を待っている資料の依頼（メモの入力IDごと）。
  final Map<String, DateTime> _referenceMarkTimes = {};
  final Map<String, String> _outstandingReferences = {};

  /// 週次レビューの「見直した」記録の作成時刻（記録IDごと）と、反映を待っている「見直した」の依頼。
  final Map<String, DateTime> _weeklyReviewTimes = {};
  String? _outstandingWeeklyReview;
  final Map<String, String> _outstandingHintDismissals = {};

  /// 置き場/キー → 反映待ちの「分ける」依頼のREQ ID（folds.dart）。
  final Map<String, String> _outstandingUnfolds = {};

  /// 反映待ちの、候補を断る・戻す依頼（candidate_declines.dart）。
  final Map<CandidateTarget, ({String requestId, bool restore})>
  _candidateRequests = {};

  /// 受け取られた後に戻せる種類の答え（受付ID → いまの戻し方を求める関数。reversals.dart）。
  final Map<String, AnswerReversal? Function()> _reversals = {};

  /// 反映された答えを取り消した記録（答えの記録のIDごと）。
  final Map<String, AnswerUndo> answerUndos = {};

  /// 取り消せる種類の答えの、受け取られた依頼（答えの記録のIDごと）と、反映を待っている取り消しの依頼。
  final Map<String, _IntakeRead> _answerReads = {};
  final Map<String, String> _outstandingUndos = {};

  /// もう戻せないとして、取り消しを断られた答え（答えの記録のID）。
  final Set<String> _refusedUndos = {};

  /// 「記録に聞く」の問いと答え（新しい順）。この端末から送った問いと、CLIなどほかから聞いた問いの答え。
  final List<AskThread> asks = [];
  final Map<String, AskAnswer> _answers = {};

  /// 「調べてまとめる」の依頼と下書き（新しい順）。この端末から送った依頼と、CLIなどほかから頼んだ結果。
  final List<ResearchThread> researches = [];
  final Map<String, ResearchResult> _researchResults = {};

  /// 調べた結果から資料として保存し、まだ本体に届いていないメモの依頼（調べた結果のID → 受付ID）。
  final Map<String, String> _pendingResearchSaves = {};

  /// 調べ待ちの依頼を取り消す依頼（調べた結果のID → 受付の状況）。同じ依頼に何度か送ったときは、新しいもの。
  final Map<String, IntakeStatus> researchCancels = {};

  /// 端末間でそろえる好み（`90_system/client-preferences.json`）。まとまり名 → 記録。ないか読めなければ空。
  final Map<String, SharedPreference> sharedPreferences = {};
  final Map<String, String> _outstandingDrafts = {};

  /// 保存したがまだ項目一覧に載っていない、項目についてのメモの依頼（項目キー→受付IDの一覧）。
  final Map<String, List<String>> _pendingItemNotes = {};

  /// 保存したがまだ原文が届いていないメモ・作業要約・行動・訂正。「最近のメモ」に「反映待ち」として並べる。
  final List<HubRecord> pendingMemos = [];

  /// プロジェクトID → 反映待ちの「NOWを生成版に戻す」依頼のREQ ID。
  final Map<String, String> _outstandingConflicts = {};

  /// 依頼済みで、まだ定義が届いていない新しいプロジェクト。
  final List<PendingProjectCreation> pendingProjectCreations = [];

  /// 本人が登録した人（`40_people/<id>/person.md`）と、本体が作った人ごとの一覧。
  /// 読めない定義の注意が、人の画面を開く前からそろうよう、読み込み時に読む。
  late final Map<String, HubPerson> people;

  /// まだ反映されていない、登録済みの人への変更・外す依頼（人のID→REQ ID）。
  final Map<String, String> _outstandingPeople = {};

  /// Miniでの受付・定義の同期を待っている人の登録依頼。
  final List<PendingPersonAdd> pendingPersonAdds = [];

  /// 本体が記録した人の定義の変更（`90_system/people/`）。
  final Map<String, Map<String, dynamic>> _personChanges = {};

  /// 訂正対象の入力ID → 反映待ちの訂正依頼のREQ ID。
  final Map<String, String> _outstandingCorrections = {};
  final Map<String, GitDraft> gitDrafts = {};

  /// 似ているアイデアの未確認の組と、束ねたアイデア。索引がなければ空。
  final List<IdeaCandidate> ideaCandidates = [];
  final List<IdeaGroup> ideaGroups = [];

  /// 似ているアイデアの索引を本体が作った日時。読めなければnull。
  DateTime? _ideaIndexAt;

  /// どのプロジェクトにも結び付いていないメモのタスク候補とAIの提案（新しい順）。
  /// 本体が一覧を書いていない・読めないときは空。
  final List<UnassignedMemo> unassignedMemos = [];

  /// 対象のメモの総数。[unassignedMemos]は新しい順に本体の上限までで、原文が届いたものだけ。
  int unassignedTotal = 0;

  /// 「プロジェクト未定」の行の項目（本体の`now-items/_unassigned.json`）。完了・却下した行を含む。対応前の本体では空。
  final List<NowItemRef> unassignedItems = [];

  /// 「プロジェクト未定」の行のうち、本体がほぼ同じ行として代表の行へまとめた行（項目一覧の`folds`）。
  final List<FoldedRow> unassignedFolds = [];

  /// 「プロジェクト未定」の行のうち、「やらない」と断った候補（項目一覧の`declined`）。
  final List<DeclinedCandidate> unassignedDeclined = [];
  int? _unassignedDeclinedTotal;

  /// 「プロジェクト未定」の項目一覧を本体が書いた日時。完了・却下の反映を確かめるのに使う。
  DateTime? unassignedItemsGeneratedAt;

  /// プロジェクトを決めずに追加を依頼し、まだ項目一覧に載っていない行動（端末に保存した依頼・Miniが受け付けた依頼）。
  final List<PendingAction> unassignedPendingActions = [];

  /// 「もう済んでいる」を選んだ「提案」の行の、反映待ちの依頼。
  final List<PendingAction> _pendingDone = [];

  /// 今週の気づき（週次の統合の結果）。本体で無効・一覧を書いていない・読めないときはnull。
  Insights? insights;

  /// アイデアの組（ideaPairKey）→ 反映待ちの判断の依頼のREQ ID。
  final Map<String, String> _outstandingIdeaLinks = {};

  /// 本体が生成する直近の期間のふりかえり（REVIEW.md）。未生成ならnull。
  HubDigest? digestDocument;

  /// 本体が受け付ける依頼の種類とメモの任意の欄。一覧がなければ対応前の本体として扱う。
  late final IntakeFeatures intakeFeatures = IntakeFeatures.parse(
    snapshot.files[intakeFeaturesPath],
  );

  /// 伏せ字の規則（組み込み規則と、本体の設定で追加した規則）。
  late final SecretPolicy secretPolicy = SecretPolicy.fromSnapshot(
    snapshot.files,
    snapshot.warnings,
  );

  HubRepository(this.snapshot) {
    if (!snapshot.recognized) {
      throw const FormatException('ContextHubのVaultフォルダーを選んでください。');
    }
    // 記録をどの日に数えるかは1日の区切りで決まるので、ほかの記録より先に読む。
    _readSharedPreferences();
    hubDayStart = dayStartHour;
    warnings.addAll(snapshot.warnings);
    for (final w in snapshot.warnings) {
      final path = snapshotWarningPath(w);
      if (path == null) {
        _unscopedProblem = true;
      } else {
        problemPaths.add(path);
      }
    }
    conflictCopies.addAll(
      snapshot.files.keys.where(isConflictCopy).toList()..sort(),
    );
    if (conflictCopies.isNotEmpty) {
      warnings.add(
        '同期の競合コピーを${conflictCopies.length}件、通常の記録から除外しました（${conflictCopies.first}${conflictCopies.length > 1 ? 'ほか' : ''}）。同期ソフトで競合を解消してください。',
      );
    }
    for (final entry in _files.entries) {
      final path = entry.key, raw = entry.value;
      if (!validPath(path)) {
        _problem(path);
        continue;
      }
      try {
        if (path.startsWith('00_inbox/') && path.endsWith('.md')) {
          final doc = parseMarkdown(raw), m = doc.meta, id = m['id'];
          if (m['schema_version'] != 1 ||
              id is! String ||
              !inputIdPattern.hasMatch(id) ||
              !path.endsWith('_$id.md') ||
              ![
                'memo',
                'work-summary',
                'action',
                'correction',
              ].contains(m['kind']) ||
              m['source'] is! String ||
              (m['source'] as String).isEmpty ||
              m['source_event_id'] is! String ||
              timestamp(m['occurred_at']) == null ||
              timestamp(m['received_at']) == null ||
              doc.body.isEmpty) {
            throw const FormatException();
          }
          if ((m['kind'] == 'correction') !=
                  (m['corrects_input_id'] is String) ||
              (m['corrects_input_id'] != null &&
                  !inputIdPattern.hasMatch(m['corrects_input_id']))) {
            throw const FormatException();
          }
          if (m['project'] != null &&
              (m['project'] is! String ||
                  !projectIdPattern.hasMatch(m['project']))) {
            throw const FormatException();
          }
          final origin =
              m['origin'] ??
              (m['kind'] == 'work-summary' ? 'ai-self-report' : 'user-note');
          if (!['user-note', 'ai-self-report'].contains(origin)) {
            throw const FormatException();
          }
          final record = HubRecord(
            sourceId: id,
            path: path,
            title: readableTitle(doc.body),
            body: doc.body,
            kind: m['kind'],
            origin: origin,
            source: m['source'],
            at: timestamp(m['occurred_at']),
            receivedAt: timestamp(m['received_at']),
            metadata: m,
          );
          if (_inputs.containsKey(id)) _problem(path);
          _inputs[id] = record;
          records[record.id] = record;
        } else if (RegExp(
          r'^90_system/receipts/IN-[0-9A-HJKMNP-TV-Z]{26}\.json$',
        ).hasMatch(path)) {
          final m = jsonDecode(raw) as Map<String, dynamic>;
          if (m['schema_version'] != 1 ||
              path != '90_system/receipts/${m['input_id']}.json' ||
              !['organized', 'failed'].contains(m['status']) ||
              timestamp(m['organized_at']) == null ||
              (m['status'] == 'organized'
                  ? m['result'] is! Map || m['error'] != null
                  : m['result'] != null || m['error'] is! String)) {
            throw const FormatException();
          }
          if (m['status'] == 'organized') {
            final result = m['result'] as Map;
            if (result['summary'] is! String ||
                ![
                  'idea',
                  'task',
                  'reference',
                  'question',
                  'project-update',
                  'decision-candidate',
                  'unclassified',
                ].contains(result['category']) ||
                result['project_candidates'] is! List ||
                result['extracted'] is! Map ||
                result['next_action_suggestions'] is! List) {
              throw const FormatException();
            }
            for (final key in ['current', 'next', 'open']) {
              final items = (result['extracted'] as Map)[key];
              if (items is! List ||
                  items.any(
                    (item) =>
                        item is! Map ||
                        item['text'] is! String ||
                        ![
                          'confirmed',
                          'proposal',
                          'unverified',
                        ].contains(item['status']),
                  )) {
                throw const FormatException();
              }
            }
            if ((result['project_candidates'] as List).any(
              (c) =>
                  c is! Map ||
                  c['id'] is! String ||
                  !projectIdPattern.hasMatch(c['id']) ||
                  c['confidence'] is! num ||
                  c['confidence'] < 0 ||
                  c['confidence'] > 1,
            )) {
              throw const FormatException();
            }
          }
          _receipts[m['input_id']] = m;
        }
      } catch (_) {
        _problem(path);
      }
    }
    for (final input in _inputs.values) {
      final receipt = _receipts[input.sourceId];
      if (receipt == null) continue;
      if (receipt['input_hash'] != null &&
          receipt['input_hash'] != digest(snapshot.files[input.path]!)) {
        input.warnings.add('原文と処理記録の整合性を確認できません。');
        _problem(input.path);
        _receipts.remove(input.sourceId);
        input.status = 'unknown';
      } else {
        input.status = receipt['status'];
      }
    }
    // 訂正が届いているメモ。短いメモでも、訂正を重ねた解釈（AIの要約）を題にする。
    final corrected = {
      for (final input in _inputs.values)
        if (input.metadata['corrects_input_id'] case final String target)
          target,
    };
    for (final entry in _files.entries) {
      final path = entry.key;
      if (!validPath(path)) continue;
      try {
        if (RegExp(r'^10_projects/[^/]+/project\.md$').hasMatch(path)) {
          final m = parseMarkdown(entry.value).meta, id = m['id'];
          if (id is! String ||
              !projectIdPattern.hasMatch(id) ||
              path != '10_projects/$id/project.md' ||
              m['title'] is! String ||
              (m['title'] as String).isEmpty ||
              m['aliases'] is! List ||
              m['keywords'] is! List ||
              m['status'] is! String ||
              (m.containsKey('merged_into') &&
                  (m['merged_into'] is! String ||
                      !projectIdPattern.hasMatch(m['merged_into']))) ||
              // 望む結果は任意。空・nullは書いていないものとして読み、文字列でない値は本体と同じく不正な定義とする。
              (m['outcome'] != null && m['outcome'] is! String)) {
            throw const FormatException();
          }
          final outcome = m['outcome'] as String?;
          final project = HubProject(
            id: id,
            title: m['title'],
            status: m['status'],
            aliases: List<String>.from(m['aliases']),
            keywords: List<String>.from(m['keywords']),
            definitionHash: digest(entry.value),
            mergedInto: m['merged_into'] as String?,
            outcome: projectOutcomeLines(outcome).isEmpty ? null : outcome,
            // やらないことは任意。手で書いた値も本体と同じく、文字列か文字列の一覧だけを読む（ほかの値は書いていないものとする）。
            notDoing: projectNotDoingLines(m['not_doing']),
            // 領域は任意。規則に合わない手書きの値は、本体と同じく付いていないものとして読む（定義全体は捨てない）。
            area: validArea(m['area']) ? m['area'] as String : null,
          );
          projects[id] = project;
          _readNow(project);
        } else if (RegExp(
          r'^(?:(20_ideas|30_knowledge)/.+|10_projects/[^/]+/knowledge/KNW-[^/]+)\.md$',
        ).hasMatch(path)) {
          final doc = parseMarkdown(entry.value), m = doc.meta;
          if (m['schema_version'] != 1) throw const FormatException();
          final refs = m['input_ids'] is List
              ? List<String>.from(m['input_ids'])
              : <String>[];
          final record = HubRecord(
            sourceId: m['id'] is String ? m['id'] : path,
            path: path,
            title: path.startsWith('20_ideas/')
                ? _ownIdeaTitle(doc.body, refs, corrected)
                : readableTitle(doc.body),
            body: doc.body,
            kind: path.startsWith('20_ideas/') ? 'idea' : 'knowledge',
            origin: 'ai-generated',
            source: m['source'] is String ? m['source'] : 'ContextHub',
            at: timestamp(m['occurred_at']),
            receivedAt: timestamp(m['received_at']),
            generatedAt: timestamp(m['generated_at']),
            status: 'organized',
            metadata: m,
            warnings: [aiRecordWarning],
          );
          if (!generatedIntact(entry.value, m)) {
            record.warnings.add('生成物の整合性を確認できません。');
          }
          for (final id in refs) {
            final input = _inputs[id];
            if (input != null) {
              record.references.add(input.id);
            } else {
              record.warnings.add('参照先の原文が一部届いていません。');
            }
          }
          records[record.id] = record;
        }
      } catch (_) {
        _problem(path);
      }
    }
    _resolveMerges();
    _readResolutions();
    _readMemoSplits();
    _corrections();
    _checkSplitInputs();
    _readStatusChanges();
    _readAreaChanges();
    _readOrganizeRetries();
    _readOrganizeSkips();
    _readDefinitionChanges();
    people = readPeople(snapshot.files, _problem);
    _readPersonChanges();
    _readMergeChanges();
    _readItemMarkRecords();
    _readNowItems();
    _readDayCloses();
    _readHistories();
    _readGitDrafts();
    _readIdeaIndex();
    _readUnassignedActions();
    _readUnassignedItems();
    _readInsights();
    _readAnswers();
    _readResearch();
    _readSomeday();
    _readWeeklyReview();
    _readItemFlow();
    _readTagIndex();
    _readKeywordHints();
    _readWaitReplies();
    _readAnswerUndos();
    _readDecisionChecks();
    _readDecisions();
    _readMixedMemos();
    _readPeriods();
    _readRecordLinks();
    _readReferences();
    _readMilestones();
    _readRevisits();
    _readExcerpts();
    _readMetrics();
    _readConcerns();
    _readGoals();
    _readIntake();
    _hideTakenOver();
    _readDigest();
    _readBackupChecks();
  }

  /// 本体が書く「プロジェクト未定の次の一手」の一覧。
  static const unassignedActionsPath = '90_system/unassigned-actions.json';

  /// 本体が書く「今週の気づき」の一覧。
  static const insightsPath = '90_system/insights.json';
  static final _insightRunId = RegExp(r'^SYN-[0-9A-HJKMNP-TV-Z]{26}$');
  static final _insightKey = RegExp(r'^[a-f0-9]{64}$');

  final _pendingInsightReactions =
      <String, ({String requestId, String? reaction})>{};

  /// [path]を読めない記録として注意に出す。[error]が共通の読み手（`JsonRecord`）の例外なら、形の違った欄を添える。
  void _problem(String path, [Object? error]) {
    // 同じファイルの注意は1件だけにする（NOWの出典リンクごと・訂正ごとに同じ注意を重ねない）。
    if (!problemPaths.add(path)) return;
    if (_newerFile(snapshot.files[path])) {
      _noteNewer(path);
      return;
    }
    final field = error is RecordFormatException && error.field.isNotEmpty
        ? '（欄: ${error.field}）'
        : '';
    warnings.add('$path: 形式・参照・整合性を確認できません$field。同期の後に読み直してください。');
  }

  /// 同期の競合コピー（本体と同じく通常の記録から外し、注意を1件だけ出す）。
  final List<String> conflictCopies = [];
  late final Map<String, String> _files = {
    for (final e in snapshot.files.entries)
      if (!isConflictCopy(e.key)) e.key: e.value,
  };

  /// 注意の元になったファイル（形式・整合性を確かめられない・端末で読めない）。
  final Set<String> problemPaths = {};

  /// ファイルに結び付けられない読取の注意（上限・深さ・フォルダーの中断など）があるか。
  bool _unscopedProblem = false;

  /// 別AIへ渡す資料を止める注意があるか。[scope]は資料に入るプロジェクト（nullなら全体）。
  /// 本人のInput（取り込み前の依頼）とアイデアの問題、[scope]に入らないプロジェクトのフォルダーの
  /// 問題、同期の競合コピー、表示だけに使うプロジェクト未定の一覧・項目一覧と今週の気づきの一覧の問題は、資料の内容に関係しないので
  /// 止めない。メモ・処理記録・知識など、どのプロジェクトに関係するか分からないものの問題は、
  /// これまでどおり止める。
  bool copyBlocked([Set<String>? scope]) {
    if (_unscopedProblem) return true;
    for (final path in problemPaths) {
      if (path.startsWith('Input/') ||
          path.startsWith('20_ideas/') ||
          // 人の定義と一覧は、別のAIへ渡す文脈に含めない。
          path.startsWith('40_people/') ||
          path == unassignedActionsPath ||
          path == '90_system/now-items/$unassignedScope.json' ||
          path == insightsPath ||
          // 資料の一覧と資料の記録は、資料の表示と依頼の確認にだけ使う（別AIへ渡す資料はメモ・処理記録から作る）。
          path == '90_system/references.json' ||
          path.startsWith('90_system/reference-marks/') ||
          // 週次レビューの点検の一覧と記録は、「見直す」にだけ使う。
          path == weeklyReviewPath ||
          path.startsWith('90_system/weekly-reviews/') ||
          // キーワードの候補の一覧はプロジェクトの画面の表示にだけ使う。
          path == keywordHintsPath) {
        continue;
      }
      final folder = RegExp(r'^10_projects/([^/]+)/').firstMatch(path)?[1];
      if (folder != null &&
          scope != null &&
          !scope.contains(folder) &&
          !scope.contains(resolveProject(folder))) {
        continue;
      }
      return true;
    }
    return false;
  }

  /// 本体が新しい形式で書いたため読めなかった記録のパス。
  final Set<String> newerPaths = {};
  bool get newerFormat => newerPaths.isNotEmpty;

  /// 新しい形式の記録は、ファイルごとの注意ではなく「アプリを更新」を1件だけ出す。
  void _noteNewer(String path) {
    if (newerPaths.isEmpty) warnings.add(newerFormatWarning);
    newerPaths.add(path);
    problemPaths.add(path);
  }

  static bool _newerFile(String? raw) {
    if (raw == null) return false;
    try {
      return newerSchema(
        raw.startsWith('---') ? parseMarkdown(raw).meta : jsonDecode(raw),
      );
    } catch (_) {
      return false;
    }
  }

  final List<_Unit> _units = [];

  /// 別の置き場へ移して一覧から外した行動が、引き取っていた元の行（根拠の入力IDと本文の組）。
  final Set<String> _movedRefs = {};

  /// 行動の追加の依頼が指す元の行の入力ID（送った・受け付けた依頼。断られた依頼は含めない）。
  final Set<String> _actionFromInputs = {};

  /// 未解決に問いを足した依頼（リクエストID）と、Mac miniが受け付けた入力ID。
  final Map<String, String> questionInputs = {};

  /// 反映を待っている現在地の依頼（プロジェクトごとに最後の1件）。
  final Map<String, PendingProjectCurrent> _pendingCurrents = {};

  /// 反映待ちとして示した行動の追加の依頼（依頼ID→依頼の状況）。
  final Map<String, IntakeStatus> _pendingActionStatus = {};

  /// 作成を依頼した新しいプロジェクトが最初の次の一手として引き継ぐ行（根拠の入力IDと本文の組→プロジェクトの名前）。
  final Map<String, String> _creationActionRefs = {};

  /// 同じく、引き継ぐ行が本人の行動のときに使う、元の行動の入力ID→プロジェクトの名前（行動は入力1件が1項目）。
  final Map<String, String> _creationActionInputs = {};

  /// 根拠の入力ID（訂正の整理ならチェーンの先頭）ごとの処理記録。「提案」の行の元の本文を探すときに使う。
  late final Map<String, List<Map<String, dynamic>>> _receiptsByRoot = () {
    final map = <String, List<Map<String, dynamic>>>{};
    for (final r in _receipts.values) {
      for (final id in {
        r['input_id'],
        r['root_input_id'],
      }.whereType<String>()) {
        map.putIfAbsent(id, () => []).add(r);
      }
    }
    return map;
  }();

  static final _proposalRow = RegExp(
    r'^(?:分類候補task・要確認: |AI提案: |提案: )(.+?) \[(IN-[0-9A-HJKMNP-TV-Z]{26})\]\(',
  );

  /// 「提案」の行の本文（先頭の区分の語と、後ろの出典を除く）。形が合わなければ行の表示のまま。
  static String proposalText(NowEntry entry) =>
      _proposalRow.firstMatch(entry.raw)?[1] ?? entry.text;

  /// この端末でピン留めしたプロジェクトのID（本人が決めた順）。Vaultには書かず、コントローラーが端末の設定から渡す。
  /// Vaultにないプロジェクトは並びに使わない。
  List<String> pinned = const [];

  /// 検索語を本体と同じ規則（NFKC・小文字化・空白区切りのすべてを含む）で語に分ける。
  static List<String> searchTokens(String query) => unicode
      .nfkc(query)
      .toLowerCase()
      .trim()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();

  /// 検索語と比べる形にした、記録の題と本文。読み込んだ記録ごとに、1回だけそろえる（書くたびに探すため）。
  static String searchTextOf(HubRecord r) =>
      _searchTexts[r] ??= unicode.nfkc('${r.title}\n${r.body}').toLowerCase();
  static final _searchTexts = Expando<String>();

  /// 検索で見る順（新しい順）に並べた記録。
  late final List<HubRecord> _bySearchTime = records.values.toList()
    ..sort(
      (a, b) => (searchTimeOf(b) ?? DateTime(0)).compareTo(
        searchTimeOf(a) ?? DateTime(0),
      ),
    );

  /// 原文の記録（メモ・作業要約）ごとの、最新の本文と、本人が指定したプロジェクト・AIが推定した関連先。
  /// メモを書いている途中に関係ありそうな記録を探すときに使う。新しい順。
  late final List<
    ({HubRecord root, HubRecord latest, String? owner, Set<String> related})
  >
  relatedCandidates =
      [
        for (final unit in _units)
          if (const ['memo', 'work-summary'].contains(unit.root.kind))
            (
              root: unit.root,
              latest: unit.chain.last,
              owner: unit.owner,
              related: {for (final id in unit.related) resolveProject(id)},
            ),
      ]..sort(
        (a, b) =>
            (b.root.at ?? DateTime(0)).compareTo(a.root.at ?? DateTime(0)),
      );

  /// 受付ID（原文の`source_event_id`）→ その依頼から作られた原文。
  late final Map<String, HubRecord> _inputByEvent = {
    for (final r in _inputs.values)
      if (r.metadata['source_event_id'] case final String id) id: r,
  };

  /// 足したやることの、仮の項目キー → 足した依頼のID（[addedRequest]）。反映待ちのものも含む。
  late final Map<String, String> _addedRequests = {
    for (final r in _inputs.values)
      if (r.kind == 'action')
        if (r.metadata['source_event_id'] case final String id) digest(id): id,
    for (final p in pendingMemos)
      if (p.kind == 'action') digest(p.sourceId): p.sourceId,
  };

  /// 原文の入力ID → その入力を含む訂正チェーン。検索の帰属判定と訂正で引く。
  late final Map<String, _Unit> _unitBySource = {
    for (final unit in [..._units, ..._hiddenUnits])
      for (final r in unit.chain) r.sourceId: unit,
  };

  /// 資料になっているメモ（元の入力ID）。
  late final Set<String> _shelfIds = {
    for (final e in referenceIndex?.entries ?? const <ReferenceEntry>[])
      e.inputId,
  };

  /// 検索の種類の区分。NOWはプロジェクトの記録（kind: project）。
  static String searchKindOf(HubRecord r) =>
      r.kind == 'project' ? 'now' : r.kind;

  /// 本文を、中で使われている最長のバッククォートより長い囲みに入れる（本体の`fenced`と同じ）。
  /// 本文の見出しが別の記録や方針に見えないようにする。
  static String fenced(String text) {
    final longest = RegExp(r'`+')
        .allMatches(text)
        .fold<int>(0, (n, m) => m[0]!.length > n ? m[0]!.length : n);
    final fence = '`' * (longest + 1 > 3 ? longest + 1 : 3);
    return '${fence}text\n${text.trim()}\n$fence';
  }

  /// 文脈かごに入れられる記録の種類（原文・アイデア・知識・NOW）。
  static const bundleKinds = {
    'memo',
    'work-summary',
    'action',
    'correction',
    'idea',
    'knowledge',
    'project',
  };
  static const bundleMaxRecords = 50;
  static const _bundleKindLabels = {
    'memo': 'メモ',
    'work-summary': '作業要約',
    'action': '本人が追加した行動',
    'correction': '訂正',
    'idea': 'アイデア',
    'knowledge': '知識',
    'project': 'NOW',
  };
}

/// 本人が足した行動・問いの呼び方。AIへ渡す文章に書くので、画面の呼び名ではなく本体のactionNameと同じにする。
String _actionName(HubRecord root) =>
    root.isQuestion ? '本人が追加した問い' : '本人が追加した行動';

String displayTime(DateTime? date) {
  if (date == null) return '不明';
  final t = date.toUtc().add(const Duration(hours: 9));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)} JST';
}

/// 本体の登録簿hash（`projectRegistryHash`）と同じ値。関連の見直しが今の定義に対するものかを照合するのに使う。
/// 本体と同じく、休止・完了は進行中として扱い、望む結果は書いてあるときだけ含める（AIへ渡すため）。
/// 望む結果に対応する前の本体は望む結果を読まずに計算するため、`withOutcome`をfalseにして合わせる。
String projectRegistryHash(
  Iterable<HubProject> projects, {
  bool withOutcome = true,
}) {
  final defs = projects.toList()..sort((a, b) => a.id.compareTo(b.id));
  return digest(
    jsonEncode(
      defs
          .map(
            (p) => {
              'id': p.id,
              'title': p.title,
              'aliases': [...p.aliases]..sort(),
              'keywords': [...p.keywords]..sort(),
              'status': p.lifecycle == 'active' ? p.status : 'active',
              if (withOutcome) 'outcome': ?projectOutcomeForPrompt(p.outcome),
            },
          )
          .toList(),
    ),
  );
}
