import 'dart:convert';

import 'happened.dart' show defaultMaxBackdateDays;
import 'models.dart' as models show itemEfforts, outOfScopeReason;
import 'models.dart'
    show
        ProjectResumeLimits,
        askQuestionChars,
        dayStartMax,
        researchQuestionChars,
        somedayReviewDaysDefault;
import 'decision_checks.dart' show DecisionCheckLimits, decisionCheckOutcomes;
import 'decisions.dart' show decisionMarkActions, decisionsPath;
import 'memo_splits.dart' show mixedMemosPath;
import 'periods.dart' show PeriodReviewLimits, readPeriodReviewLimits;
import 'due_load.dart' show DueLoadSettings;

/// 本体の「プロジェクト未定」の行を指す、項目の置き場（記録と依頼の`project_id`に入る）。
const unassignedScope = '_unassigned';

/// 本体が書く、受け付ける依頼の種類とメモの任意の欄の一覧。
const intakeFeaturesPath = '90_system/intake-features.json';

/// 本体が受け付ける依頼の種類（operation）と、メモ（capture）の任意の欄。
/// 一覧がない・読めない本体は対応前として扱い、新しい依頼や欄を送らない（送ると受付で拒否されるため）。
class IntakeFeatures {
  const IntakeFeatures._(
    this.operations,
    this.captureFields, {
    this.maxBackdateDays = defaultMaxBackdateDays,
    this.calendarTitles = 'item',
    this.itemScheduleFields = const {},
    this.askEnabled = false,
    this.askMaxChars = askQuestionChars,
    this.researchEnabled = false,
    this.researchMaxChars = researchQuestionChars,
    this.researchTools = const [],
    this.researchFromMemos = false,
    this.researchAppMemos = false,
    this.captureKinds = const {},
    this.itemScopes = const {},
    this.actionScopes = const {},
    this.reviewRejects = const {},
    this.itemEfforts = const {},
    this.itemRecordScopes = const {},
    this.somedayReviewDays = somedayReviewDaysDefault,
    this.ideaCloseSupport = false,
    this.actionMoveSupport = false,
    this.projectCreateFields = const {},
    this.actionFromSections = const {},
    this.actionSections = const {},
    this.projectOutcome,
    this.notDoingLimits,
    this.waitRepliesMax,
    this.statusNoteLimits,
    this.projectCurrentLimits,
    this.resumeLimits,
    this.actionFields = const {},
    this.contextLimits,
    this.dayStart,
    this.areaLimits,
    this.stepLimits,
    this.blocksMax,
    this.dayCloseLimits,
    this.progressLimits,
    this.referenceTitleMax,
    this.referenceBodyMax,
    this.itemReferenceLimits,
    this.attachmentLimits,
    this.archiveAfterDays,
    this.dueLoad,
    this.milestoneLimits,
    this.revisitLimits,
    this.promiseLimits,
    this.delegationLimits,
    this.questionLimits,
    this.optionsLimits,
    this.decidedLimits,
    this.candidateDeclinesMax,
    this.answerUndoKinds = const {},
    this.todayPickLimits,
    this.decisionCheckLimits,
    this.decisionsListed,
    this.periodReview,
    this.memoSplitPartsMax,
    this.excerptLimits,
    this.metricLimits,
    this.concernLimits,
    this.goalLimits,
    this.lookingBack,
    this.organizeAutoRetryHours,
  });
  static const none = IntakeFeatures._({}, {});
  final Set<String> operations, captureFields;

  /// 整理に1回失敗したメモを、本体が自動で1回だけやり直すまでの時間（`organize_auto_retry`）。やり直さない本体ではnull。
  final int? organizeAutoRetryHours;

  /// 期日が重なる日の数え方（本体の`due_load`: 今日から数える日数・1日の件数と手間の合計（時間）の目安・手間の目安を時間に直した値）。
  /// 書かれていない本体ではnull（期日が重なる日を示さない）。
  final DueLoadSettings? dueLoad;

  /// 出来事の日付をさかのぼれる日数（本体の`capture.maxBackdateDays`）。書かれていなければ本体の既定と同じ365日。
  final int maxBackdateDays;

  /// 期日のカレンダーの件名の設定（本体の`calendar.titles`）。`project`なら予定に項目の本文を入れない。
  final String calendarTitles;

  /// 期日の依頼（item-schedule）に添えられる欄。`repeat`は定例の繰り返し。
  final Set<String> itemScheduleFields;

  /// 本人が本体の設定で「記録に聞く」を有効にしているか（`ask.enabled`）と、問いの上限の文字数。
  final bool askEnabled;
  final int askMaxChars;

  /// 本人が本体の設定で「調べてまとめる」を有効にしているか（`research.enabled`）、依頼の上限の文字数、エージェントに許す道具。
  final bool researchEnabled;
  final int researchMaxChars;
  final List<String> researchTools;

  /// 本体が、最初に「調べて:」などの印を付けたメモも調べてまとめるの依頼にするか（`research.from_memos`）。
  final bool researchFromMemos;

  /// 本体が、アプリで書いたメモ（作業ツールの名前`context-hub-client`）も印で依頼にするか（`research.app_memos`）。
  /// これがない本体は`from_memos`を出していても、アプリのメモをAIのメモとして見分けないため、頼めない。
  final bool researchAppMemos;

  /// 送れる入力の種類（`capture_kinds`）。書かれていなければメモと作業要約だけ。
  final Set<String> captureKinds;

  /// 完了・却下を受け付ける、プロジェクト以外の項目の置き場（`item_scopes`）。
  final Set<String> itemScopes;

  /// プロジェクトを指定せずに行動（`kind: action`）を足せる置き場（`action_scopes`）。
  final Set<String> actionScopes;

  /// 確認待ち以外で却下を受け付ける候補の状態（`review_rejects`）。`stale`は古くなった候補。
  final Set<String> reviewRejects;

  /// 手間の目安の依頼（item-effort）で選べる値（`item_efforts`）。
  final Set<String> itemEfforts;

  /// 期日・定例の回・手間の目安・連絡待ちの依頼を受け付ける、プロジェクト以外の置き場（`item_record_scopes`）。
  final Set<String> itemRecordScopes;

  /// 本人が追加した行動を別の置き場へ移す依頼を、本体が元の行動を一覧から外して扱う（`action_moves`）。
  final bool actionMoveSupport;

  /// プロジェクトの作成（project-create）に添えられる欄（`project_create_fields`。`first_action`は最初の次の一手）。
  final Set<String> projectCreateFields;

  /// AIの行を「やることにする」で行動にするとき、項目キーで指せる元の行の欄（`action_from_sections`）。
  /// `open`があれば未解決の項目も行動にできる。対応前の本体は未解決の元の行を欄から外さず二重に並ぶため、出さない。
  final Set<String> actionFromSections;

  /// 本人が直接足せる欄（`action_sections`。`open`があれば、決めたい問いを未解決に足せる）。書かれていない本体は次の一手だけ。
  final Set<String> actionSections;

  /// 本人が決めたい問いを、プロジェクトの未解決に足せる。対応前の本体は区分を知らず、次の一手として載せるか断るため、出さない。
  bool get actionQuestions => actions && actionSections.contains('open');

  /// 未解決の項目を「やることにする」で行動にできる（本体が同じメモの同じ文面の提案と未解決を未解決の1行にまとめる版）。
  bool get openActions => actions && actionFromSections.contains('open');

  /// プロジェクトの作成と一緒に、最初の次の一手（本人の行動）を足せる。元の行（プロジェクト未定の行など）を引き継ぐこともできる。
  /// 対応前の本体へ送ると作成の依頼ごと断られるので、欄と「新しいプロジェクトにする」を出さない。
  bool get projectFirstAction =>
      operations.contains('project-create') &&
      actions &&
      projectCreateFields.contains('first_action');

  /// プロジェクトの望む結果（`outcome`）を、定義の変更・作成・案の採用の依頼で送れるときの上限（`project_outcome`）。
  /// 対応前の本体はnull。対応前の本体へ送ると依頼ごと断られるので、望む結果の欄を出さない。
  final ({int maxChars, int maxLines})? projectOutcome;

  /// プロジェクトのやらないこと（`not_doing`）を、定義の変更・作成の依頼で送れるときの上限と、
  /// 項目を「やらないと決めたこと」として外す理由の値（`project_not_doing`）。対応前の本体はnull（欄も外す理由も出さない）。
  final ({int maxItems, int maxChars, String exclusionReason})? notDoingLimits;

  /// やらないことを書ける。
  bool get notDoing => notDoingLimits != null;

  /// 項目を「やらないと決めたこと」として外せる（item-resolutionの理由と、当たる行`not_doing_line`）。
  bool get outOfScopeExclusion =>
      operations.contains('item-resolution') &&
      notDoingLimits?.exclusionReason == models.outOfScopeReason;

  /// 連絡待ちの「返事が来たかも」の一覧の上限（`wait_replies`）。対応前の本体はnull（一覧を読まず、「違う」を出さない）。
  final int? waitRepliesMax;

  /// 「返事が来たかも」の一覧を読み、「違う」（item-wait-reply）を送れる。
  bool get waitReplies =>
      waitRepliesMax != null && operations.contains('item-wait-reply');

  /// 休止・完了にするときに、状態の変更の依頼（project-status）の本文へ締めのひとことを書けるときの上限（`project_status_note`）。
  /// 対応前の本体はnull。対応前の本体は本文のある状態の変更を断るので、ひとことの欄を出さない。
  final ({int maxChars, int maxLines})? statusNoteLimits;

  /// 休止・完了にするときに締めのひとことを添えられる。
  bool get statusNote =>
      operations.contains('project-status') && statusNoteLimits != null;

  /// 本人が書く現在地（project-current）の上限と、書き直しを促す日数（`project_current`）。対応前の本体はnull（書く入口を出さない）。
  final ({int maxLines, int lineMaxChars, int staleDays})? projectCurrentLimits;

  /// プロジェクトの現在地を、自分の言葉で書ける。
  bool get projectCurrent =>
      operations.contains('project-current') && projectCurrentLimits != null;

  /// 休止にするときと休止中の見直しに添える、再開を考える日の上限と候補（`project_resume`）。対応前の本体はnull。
  /// 対応前の本体は日付のある依頼を断るので、日付の欄を出さない。
  final ProjectResumeLimits? resumeLimits;

  /// 休止にするとき（project-status）と休止中の見直し（someday-reviewのkeep）に、再開を考える日を付けられる。
  bool get projectResume =>
      operations.contains('project-status') &&
      operations.contains('someday-review') &&
      resumeLimits != null;

  /// 行動の追加（kind: action）に添えて、行動の記録として一緒に付けられる欄（`action_fields`）。
  /// `effort`は手間の目安、`contexts`は場所・道具の札。
  final Set<String> actionFields;

  /// 場所・道具の札の上限（`item_contexts`）。1項目の札の数・札の文字数・語彙の数。対応前の本体はnull。
  final ({int maxTags, int maxChars, int vocabularyMax})? contextLimits;

  /// 本体がHOMEを最後に作ったときの1日の区切りの時刻（`day_start.hour`）。区切りを変えられない（0時だけの）前の本体はnull。
  final int? dayStart;

  /// プロジェクトの領域の上限（`project_areas`）。領域の文字数と、好みに置く語彙の数。対応前の本体はnull。
  final ({int maxChars, int vocabularyMax})? areaLimits;

  /// 次の一手の手順の数の下限・上限と、1つの文字数（`item_steps`）。対応前の本体はnull。
  final ({int min, int max, int maxChars})? stepLimits;

  /// 先に済ませることにできる項目の数の上限（`item_blocks.max`）。対応前の本体はnull。
  final int? blocksMax;

  /// 明日へのひとことの文字数・行数の上限と、さかのぼって締められる日数（`day_close`）。対応前の本体はnull。
  final ({int maxChars, int maxLines, int backDays})? dayCloseLimits;

  /// 取りかかり中のひとことの文字数の上限・HOMEで「多い」と添える件数・「止まった」とする更新のない日数（`item_progress`）。
  /// 対応前の本体はnull。
  final ({int noteMaxChars, int limit, int staleDays})? progressLimits;

  /// 次の一手に「取りかかり中」の印と、どこまで進んだかのひとことを付け外しできる（item-progress）。
  /// プロジェクト未定の行動に付けられるかは[unassignedRecords]で決まる。
  bool get progress =>
      operations.contains('item-progress') && progressLimits != null;

  /// 次の一手・未解決に「先に済ませること」（別の項目1〜[blocksMax]件）を付け外しできる（item-blocks）。
  /// 付けられるのはプロジェクトの項目だけで、先の項目にはプロジェクト未定の本人の行動も選べる。
  bool get blocks => operations.contains('item-blocks') && blocksMax != null;

  /// ほぼ同じ行として本体がまとめた行（方針の候補を含む）を分けて戻せるか（item-unfold）。
  bool get unfold => operations.contains('item-unfold');

  /// 1日を締め、明日へのひとことを残し・消せる（day-close）。
  bool get dayClose =>
      operations.contains('day-close') && dayCloseLimits != null;

  /// 資料の名前の文字数の上限（`references.title_max_chars`）。対応前の本体はnull。
  final int? referenceTitleMax;

  /// AIに読ませない資料専用保存。以前の「資料として保存」と区別する。
  final int? referenceBodyMax;
  bool get referenceOnly =>
      operations.contains('capture') &&
      captureKinds.contains('memo') &&
      captureFields.containsAll({
        'reference',
        'reference_title',
        'reference_only',
      }) &&
      referenceTitleMax != null &&
      referenceBodyMax != null;

  /// 次の一手・未解決に添える資料の上限（`item_references`: 1項目の件数・名前の文字数・URLの文字数）。対応前の本体はnull。
  final ({int max, int titleMaxChars, int urlMaxChars})? itemReferenceLimits;

  /// 次の一手・未解決に、取りかかるときに見る資料（記録・URL）を添える・外せる（item-references）。
  bool get itemReferences =>
      operations.contains('item-references') && itemReferenceLimits != null;

  /// プロジェクトの節目の上限（`project_milestones`: 1プロジェクトの節目の数・名前の文字数・越えたときのひとことの文字数）。対応前の本体はnull。
  final ({int max, int titleMaxChars, int noteMaxChars})? milestoneLimits;

  /// プロジェクトに節目を置き・越え・並べ替えられる（project-milestones）。
  bool get milestones =>
      operations.contains('project-milestones') && milestoneLimits != null;

  /// 次の一手・未解決をプロジェクトの節目に振り分けられる（item-milestone）。
  bool get itemMilestones =>
      milestones && operations.contains('item-milestone');

  /// 記録の「また読む日」の上限（`record_revisits`: ひとことの文字数・並べる件数・読み返し待ちとする日数）。対応前の本体はnull。
  final ({int noteMaxChars, int homeLimit, int overdueDays})? revisitLimits;

  /// メモ・作業要約に「また読む日」を付け外しできる（record-revisit）。
  bool get revisits =>
      operations.contains('record-revisit') && revisitLimits != null;

  /// 本体が受け付けてからこの日数を過ぎた依頼を自動でまとめる（`intake_archive.after_days`）。まとめた依頼は「反映待ち」から消える。
  /// 本人が設定していない・対応前の本体はnull（`ctx intake archive`で手でまとめることはある）。
  final int? archiveAfterDays;

  /// メモに添えられるファイルの大きさの上限（バイト）とファイル名の上限（UTF-8のバイト数）（`attachments`）。対応前の本体はnull。
  final ({int maxBytes, int nameMaxBytes})? attachmentLimits;

  /// PDF・画像などのファイルをメモに添えて、資料として保存できる（captureの`attachment`。ファイルはInput/filesに置く）。
  bool get attachments =>
      references &&
      captureFields.contains('attachment') &&
      attachmentLimits != null;

  /// メモを資料として保存し（captureの`reference`・`reference_title`）、保存済みのメモを資料に加える・外す・名前を変えられる（reference-mark）。
  bool get references =>
      operations.contains('reference-mark') &&
      captureFields.contains('reference') &&
      captureFields.contains('reference_title') &&
      referenceTitleMax != null;

  /// プロジェクトに領域を付け外しでき（project-area）、作成と一緒に付けられ、領域の語彙を好みとしてVaultに置ける。
  bool get areas =>
      operations.contains('project-area') &&
      areaLimits != null &&
      operations.contains('client-preferences');

  /// 次の一手を手順に分け、終えた手順を進める・戻すことを依頼できる（item-steps）。
  /// プロジェクト未定の行動に付けられるかは[unassignedRecords]で決まる。
  bool get steps => operations.contains('item-steps') && stepLimits != null;

  /// 整理（AIの読み取り）に失敗したメモ1件のやり直しを頼める（organize-retry）。
  bool get organizeRetry => operations.contains('organize-retry');

  /// 整理に失敗したか、まだ整理していないメモ1件を、自動読み取りから外す・それをやめることを依頼できる（organize-skip）。
  bool get organizeSkip => operations.contains('organize-skip');

  /// 次の一手・未解決に場所・道具の札を付け外しでき、札の語彙を好みとしてVaultに置ける（item-contexts）。
  bool get contexts =>
      operations.contains('item-contexts') &&
      contextLimits != null &&
      operations.contains('client-preferences');

  /// 行動を追加するときに、手間の目安を一緒に付けられる。
  bool get actionEffort => actions && effort && actionFields.contains('effort');

  /// 行動を追加するときに、場所・道具の札を一緒に付けられる。
  bool get actionContexts =>
      actions && contexts && actionFields.contains('contexts');

  /// AIの候補の「提案」の行を、引き取ると同時に完了にできる（もう済んでいたもの）。
  bool get actionDone => actions && actionFields.contains('done');

  /// 行動を追加するときに、期日を一緒に付けられる（追加の反映を待ってから付け直さなくてよい）。
  bool get actionDue =>
      actions &&
      operations.contains('item-schedule') &&
      actionFields.contains('due');

  /// 行動を追加するときに、期日と一緒に定例の繰り返しを付けられる。
  bool get actionRepeat =>
      actionDue && repeat && actionFields.contains('repeat');

  /// 本人が追加した行動を、別のプロジェクト・プロジェクト未定へ移せる（移す先へ元の行動を指す行動を足す）。
  /// 対応前の本体は元の行動を一覧から外さず二重に並ぶため、移す操作を出さない。
  bool get actionMoves => actions && actionMoveSupport;

  /// 次の一手・未解決に手間の目安を付けられる。
  bool get effort =>
      operations.contains('item-effort') &&
      itemEfforts.containsAll(models.itemEfforts);

  /// 「いつかやる」で見直していないとみなす日数（`someday_review_days`）。書かれていなければ30日。
  final int somedayReviewDays;

  /// 次の一手・未解決を「いつかやる」へ移し・戻し、アイデアを置き、一覧で見直せる（item-someday・someday-review）。
  /// プロジェクト未定の行動を移せるかは[unassignedRecords]で決まる。
  bool get someday =>
      operations.contains('item-someday') &&
      operations.contains('someday-review');

  /// 本体が、アイデアを「いつかやる」に置かずにしまう・しまったアイデアを戻す依頼を受け付けるか（`idea_close`）。
  final bool ideaCloseSupport;

  /// アイデアをしまい、しまったアイデアを戻せる（someday-reviewのstart・drop・reopen）。
  bool get ideaClose => someday && ideaCloseSupport;

  /// 週次レビューを終えたと報告できる（weekly-review）。点検の一覧（weekly-review.json）も書く本体。
  bool get weeklyReview => operations.contains('weekly-review');

  /// 次の一手・未解決に連絡待ちの印（相手・頼んだ日）を付け外しできる（item-wait）。
  /// プロジェクト未定の行動に付けられるかは[unassignedRecords]で決まる。
  bool get wait => operations.contains('item-wait');

  /// 「頼まれたこと」の相手の名前の文字数・期日のないまま週次レビューに出す日数・返したことを人の画面に残す日数（`item_promises`）。
  /// 対応前の本体はnull。
  final ({int whoMaxChars, int undatedDays, int returnedDays})? promiseLimits;

  /// 次の一手・未解決に「頼まれたこと」の印（相手と頼まれた日）を付け外しできる（item-promise）。
  bool get promise =>
      operations.contains('item-promise') && promiseLimits != null;

  /// 「AIに任せる」の相手とひとことの文字数・動きなしとみなす日数（`item_delegations`）。対応前の本体はnull。
  final ({int toMaxChars, int noteMaxChars, int staleDays})? delegationLimits;

  /// 次の一手・未解決に「AIに任せる」の印（任せた日・相手のAI・ひとこと）を付け外しできる（item-delegation）。
  bool get delegation =>
      operations.contains('item-delegation') && delegationLimits != null;

  /// AIからの質問への答えの文字数と行数の上限（`item_questions`）。対応前の本体はnull。
  final ({int answerMaxChars, int answerMaxLines})? questionLimits;

  /// 任されたAIからの質問に答える・取り下げることができる（item-answer）。
  bool get questionAnswers =>
      operations.contains('item-answer') && questionLimits != null;

  /// 未解決に並べる選択肢の上限（`item_options`: 数の下限・上限と、名前・良い点と気になる点・決めた理由の文字数、決めかねているとみなす日数）。対応前の本体はnull。
  final ({
    int min,
    int max,
    int labelMaxChars,
    int noteMaxChars,
    int reasonMaxChars,
    int undecidedDays,
  })?
  optionsLimits;

  /// 未解決に選択肢を並べ（item-options）、選んだ選択肢と理由を添えて解決にできる（item-resolutionのchosen）。
  bool get options =>
      operations.contains('item-options') && optionsLimits != null;

  /// 選択肢を使わずに書く、決めたことと理由の文字数の上限（`item_decided`）。対応前の本体はnull。
  final ({int maxChars, int reasonMaxChars})? decidedLimits;

  /// プロジェクトの未解決を、決めたことと理由を書いて解決にできる（item-resolutionの`decided`）。
  bool get decided =>
      operations.contains('item-resolution') && decidedLimits != null;

  /// AIの候補（「提案」の行・プロジェクト未定のメモの行・未確認の読み取り）を「やらない」と断る・断った候補を戻す依頼
  /// （candidate-decline）で、1回に指せる候補の数の上限（`candidate_declines`）。対応前の本体はnull。
  final int? candidateDeclinesMax;
  bool get candidateDeclines =>
      operations.contains('candidate-decline') && candidateDeclinesMax != null;

  /// 反映されたあとの答えを取り消す依頼（answer-undo）で、取り消せる答えの種類（`answer_undo`）。対応前の本体では空。
  final Set<String> answerUndoKinds;

  /// 種類[kind]の答えを、反映されたあとでも取り消せるか。
  bool undoes(String kind) =>
      operations.contains('answer-undo') && answerUndoKinds.contains(kind);

  /// 「今日やること」を端末の間でそろえる好み（client-preferencesの`today`）の、選べる件数・持ち越しの件数・文の文字数の上限
  /// （`today_picks`）。対応前の本体はnull（この端末だけに残す）。
  /// 件数の上限がない本体では、件数の代わりに依頼全体の容量を見る。
  final ({int? max, int? carryMax, int textMaxChars, int? maxBytes})?
  todayPickLimits;
  bool get todayPicks => preferences && todayPickLimits != null;

  /// 決めたことの答え合わせの上限（`item_decision_checks`: ひとことの文字数・既定の候補の月数・付けられる日数・並べる件数・詳細に添える件数）。対応前の本体はnull。
  final DecisionCheckLimits? decisionCheckLimits;

  /// 本体が決めたことの一覧（`90_system/decisions.json`）を書き、一覧へ入れる・外す・似た未解決への返事（item-decision-mark）を受け付けるか。
  /// 値はプロジェクトごとに載せる件数の上限（`item_decisions`）。
  final int? decisionsListed;
  bool get decisions =>
      operations.contains('item-decision-mark') && decisionsListed != null;

  /// 1つのメモを話ごとに分けられるか（memo-split）。値は1つのメモから分けられる数の上限（`memo_split`）。
  final int? memoSplitPartsMax;
  bool get memoSplits =>
      operations.contains('memo-split') && memoSplitPartsMax != null;

  /// 本体が月ごとのまとめ（`90_system/periods/`）を書き、月・年のひとこと（period-note）を受け付けるか。値は上限と入口を出す時期（`period_review`）。
  final PeriodReviewLimits? periodReview;
  bool get periods =>
      operations.contains('period-note') && periodReview != null;

  /// 未解決を解決にするときに答え合わせの日を付け（item-resolutionの`check_on`）、その日に答えられる（item-decision-check）。
  bool get decisionChecks =>
      operations.contains('item-resolution') &&
      operations.contains('item-decision-check') &&
      decisionCheckLimits != null;

  /// 記録の抜き書きの上限（`record_excerpts`: 抜き書き・ひとことの文字数と、抜き書きに要る字・数字の数）。対応前の本体はnull。
  final ({int quoteMaxChars, int noteMaxChars, int minLetters})? excerptLimits;

  /// メモ・作業要約の本文から数文を抜き書きにして残せる（record-excerpt）。
  bool get excerpts =>
      operations.contains('record-excerpt') && excerptLimits != null;

  /// プロジェクトの数字の上限と数え方（`project_metrics`）。対応前の本体はnull。
  final ({
    int max,
    int nameMaxChars,
    int unitMaxChars,
    int noteMaxChars,
    num valueMax,
    int changeDays,
    int trendDays,
    int staleDays,
  })?
  metricLimits;

  /// プロジェクトに数字を置き・値を記録できる（project-metrics・metric-value）。
  bool get metrics =>
      operations.contains('project-metrics') &&
      operations.contains('metric-value') &&
      metricLimits != null;

  /// プロジェクトの懸念の上限（`project_concerns`: 数・起きたら困ること・兆し・備えの文字数と、重さ「大」を週次レビューに出す日数）。対応前の本体はnull。
  final ({
    int max,
    int textMaxChars,
    int signMaxChars,
    int prepMaxChars,
    int quietDays,
  })?
  concernLimits;

  /// プロジェクトに懸念を置き・見直せる（project-concerns）。
  bool get concerns =>
      operations.contains('project-concerns') && concernLimits != null;

  /// 期間のある目標の上限（`goals`: 数・名前・達成の目安・ひとことの文字数、1つの目標に結べるプロジェクトの数、期間の上限の日数、
  /// 結んだプロジェクトがどれも動いていない目標を週次レビューに出す日数）。対応前の本体はnull。
  final ({
    int max,
    int titleMaxChars,
    int doneWhenMaxChars,
    int noteMaxChars,
    int projectsMax,
    int spanDaysMax,
    int quietDays,
  })?
  goalLimits;

  /// 期間のある目標を置き・結び・閉じられる（goals）。
  bool get goals => operations.contains('goals') && goalLimits != null;

  /// キーワードの候補を「候補にしない」にできる（keyword-hint-dismiss）。候補の一覧は対応した本体だけが書く。
  bool get keywordHints => operations.contains('keyword-hint-dismiss');

  /// 期日に「必ず」「目安」を付けられる（item-scheduleの`firmness`）。
  bool get firmness =>
      operations.contains('item-schedule') &&
      itemScheduleFields.contains('firmness');

  /// 行動を追加するときに、期日と一緒に「必ず」「目安」を付けられる。
  bool get actionFirmness =>
      actionDue && firmness && actionFields.contains('firmness');

  /// 前の今ごろの何か月前の日と1日の件数（`looking_back`）。対応前の本体はnull（アプリの既定で出す）。
  final ({List<int> months, int perDay})? lookingBack;

  /// 次の一手・未解決に「次に話すこと」の印（登録した人）を付け外しできる（item-agenda）。
  bool get agenda => operations.contains('item-agenda');

  /// メモ・作業要約を、前のメモの続きとして送れる（`continues`）。
  bool get continues => captureFields.contains('continues');

  /// 次の一手・未解決を1つ選んで、その項目についてのメモを送れる（`about_item`）。
  bool get aboutItem => captureFields.contains('about_item');

  /// 古くなった候補を却下できる。
  bool get staleReject => reviewRejects.contains('stale');

  bool get happenedOn => captureFields.contains('happened_on');

  /// 「プロジェクト未定」の行を完了・却下にでき、「今日やること」に選べる（行に項目キーがある）。
  bool get unassignedItems => itemScopes.contains(unassignedScope);

  /// 本人が次の一手に直接足す行動（`kind: action`）を送れる。
  bool get actions => captureKinds.contains('action');

  /// プロジェクトを決めずに行動を足せる（プロジェクト未定の次の一手に載り、完了・却下・今日やるが使える）。
  bool get unassignedActions =>
      actions && unassignedItems && actionScopes.contains(unassignedScope);

  /// プロジェクトを決めずに追加した行動に、期日・見直す日・定例の繰り返し・手間の目安を付けられる（AIの行には付けない）。
  bool get unassignedRecords =>
      unassignedActions && itemRecordScopes.contains(unassignedScope);
  bool get policyKeep => operations.contains('policy-keep');

  /// 人の登録・名前と呼び名の変更・外す依頼（人ごとの見返し）。
  bool get people => operations.contains('person-definition');

  /// 期日に繰り返しを付けられ、定例の今の回を完了・見送りにできる。
  bool get repeat => itemScheduleFields.contains('repeat') && occurrence;

  /// 繰り返しに曜日（平日・月水金など）を指定できる。行動の追加に添える繰り返しでも同じ。
  bool get repeatWeekdays => repeat && itemScheduleFields.contains('weekdays');
  bool get occurrence => operations.contains('item-occurrence');

  /// 続いていない定例を「そのまま」にできる（item-round-keep）。
  bool get roundKeep => operations.contains('item-round-keep');

  /// 「記録に聞く」の問いを送れる（本体が受け付け、設定で有効）。
  bool get ask => operations.contains('ask') && askEnabled;

  /// 「記録に聞く」に対応した本体で、本人が設定で無効にしているか。受け付け済みの問いは有効に戻すまで答え待ちのまま残る。
  bool get askOff => operations.contains('ask') && !askEnabled;

  /// 「調べてまとめる」の依頼を送れる（本体が受け付け、設定で有効）。
  bool get research => operations.contains('research') && researchEnabled;

  /// 「調べてまとめる」に対応した本体で、本人が設定で無効にしているか（既定は無効）。受け付け済みの依頼は有効に戻すまで調べ待ちのまま残る。
  bool get researchOff => operations.contains('research') && !researchEnabled;

  /// 印を付けたメモを、本体が調べてまとめるの依頼にもする。メモごとに「調べない」を選べる（captureの`research`）。
  bool get memoResearch =>
      research &&
      researchFromMemos &&
      researchAppMemos &&
      captureFields.contains('research');

  /// 調べ待ちの依頼を取り消せる（`research-cancel`）。
  bool get researchCancel => operations.contains('research-cancel');

  /// アプリの好みを端末間でそろえられる。
  bool get preferences => operations.contains('client-preferences');

  static IntakeFeatures parse(String? raw) {
    if (raw == null) return none;
    try {
      final m = jsonDecode(raw);
      if (m is! Map ||
          m['schema_version'] != 1 ||
          m['operations'] is! List ||
          m['capture_fields'] is! List) {
        return none;
      }
      final days = m['max_backdate_days'], titles = m['calendar_titles'];
      final schedule = m['item_schedule_fields'], ask = m['ask'];
      final kinds = m['capture_kinds'],
          scopes = m['item_scopes'],
          actionScopes = m['action_scopes'],
          rejects = m['review_rejects'],
          efforts = m['item_efforts'],
          recordScopes = m['item_record_scopes'];
      final askMax = ask is Map ? ask['max_question_chars'] : null;
      final research = m['research'];
      final researchMax = research is Map
          ? research['max_question_chars']
          : null;
      final researchTools = research is Map ? research['tools'] : null;
      final reviewDays = m['someday_review_days'];
      return IntakeFeatures._(
        itemScheduleFields: {
          if (schedule is List)
            for (final v in schedule)
              if (v is String) v,
        },
        captureKinds: {
          if (kinds is List)
            for (final v in kinds)
              if (v is String) v,
        },
        itemScopes: {
          if (scopes is List)
            for (final v in scopes)
              if (v is String) v,
        },
        actionScopes: {
          if (actionScopes is List)
            for (final v in actionScopes)
              if (v is String) v,
        },
        reviewRejects: {
          if (rejects is List)
            for (final v in rejects)
              if (v is String) v,
        },
        itemEfforts: {
          if (efforts is List)
            for (final v in efforts)
              if (v is String) v,
        },
        itemRecordScopes: {
          if (recordScopes is List)
            for (final v in recordScopes)
              if (v is String) v,
        },
        somedayReviewDays:
            reviewDays is int && reviewDays >= 1 && reviewDays <= 3650
            ? reviewDays
            : somedayReviewDaysDefault,
        ideaCloseSupport: m['idea_close'] == true,
        askEnabled: ask is Map && ask['enabled'] == true,
        askMaxChars: askMax is int && askMax > 0 && askMax <= askQuestionChars
            ? askMax
            : askQuestionChars,
        researchEnabled: research is Map && research['enabled'] == true,
        researchMaxChars:
            researchMax is int &&
                researchMax > 0 &&
                researchMax <= researchQuestionChars
            ? researchMax
            : researchQuestionChars,
        researchTools: [
          if (researchTools is List)
            for (final v in researchTools)
              if (v is String) v,
        ],
        researchFromMemos: research is Map && research['from_memos'] == true,
        researchAppMemos: research is Map && research['app_memos'] == true,
        maxBackdateDays: days is int && days >= 1 && days <= 3650
            ? days
            : defaultMaxBackdateDays,
        // 知らない値は、本文を出さない側に倒す。
        calendarTitles: titles == null || titles == 'item' ? 'item' : 'project',
        actionMoveSupport: m['action_moves'] == true,
        projectCreateFields: {
          if (m['project_create_fields'] case final List fields)
            for (final f in fields)
              if (f is String) f,
        },
        actionFromSections: {
          if (m['action_from_sections'] case final List sections)
            for (final v in sections)
              if (v is String) v,
        },
        actionSections: {
          if (m['action_sections'] case final List sections)
            for (final v in sections)
              if (v is String) v,
        },
        projectOutcome: switch (m['project_outcome']) {
          {'max_chars': final int chars, 'max_lines': final int lines}
              when chars >= 1 && lines >= 1 =>
            (maxChars: chars, maxLines: lines),
          _ => null,
        },
        notDoingLimits: switch (m['project_not_doing']) {
          {
            'max_items': final int items,
            'max_chars': final int chars,
            'exclusion_reason': final String reason,
          }
              when items >= 1 && chars >= 1 =>
            (maxItems: items, maxChars: chars, exclusionReason: reason),
          _ => null,
        },
        waitRepliesMax: switch (m['wait_replies']) {
          {'max': final int max, 'path': '90_system/wait-replies.json'}
              when max >= 1 =>
            max,
          _ => null,
        },
        statusNoteLimits: switch (m['project_status_note']) {
          {'max_chars': final int chars, 'max_lines': final int lines}
              when chars >= 1 && lines >= 1 =>
            (maxChars: chars, maxLines: lines),
          _ => null,
        },
        organizeAutoRetryHours: switch (m['organize_auto_retry']) {
          {'enabled': true, 'after_hours': final int hours} when hours >= 0 =>
            hours,
          _ => null,
        },
        projectCurrentLimits: switch (m['project_current']) {
          {
            'max_lines': final int lines,
            'line_max_chars': final int chars,
            'stale_days': final int days,
          }
              when lines >= 1 && chars >= 1 && days >= 1 =>
            (maxLines: lines, lineMaxChars: chars, staleDays: days),
          _ => null,
        },
        resumeLimits: switch (m['project_resume']) {
          {'max_days': final int maxDays, 'months': final List months}
              when maxDays >= 1 && months.every((v) => v is int && v >= 1) =>
            (maxDays: maxDays, months: [for (final v in months) v as int]),
          _ => null,
        },
        actionFields: {
          if (m['action_fields'] case final List fields)
            for (final v in fields)
              if (v is String) v,
        },
        contextLimits: switch (m['item_contexts']) {
          {
            'max_tags': final int tags,
            'max_chars': final int chars,
            'vocabulary_max': final int vocabulary,
          }
              when tags >= 1 && chars >= 1 && vocabulary >= 1 =>
            (maxTags: tags, maxChars: chars, vocabularyMax: vocabulary),
          _ => null,
        },
        dayStart: switch (m['day_start']) {
          {'hour': final int hour} when hour >= 0 && hour <= dayStartMax =>
            hour,
          _ => null,
        },
        areaLimits: switch (m['project_areas']) {
          {'max_chars': final int chars, 'vocabulary_max': final int vocabulary}
              when chars >= 1 && vocabulary >= 1 =>
            (maxChars: chars, vocabularyMax: vocabulary),
          _ => null,
        },
        attachmentLimits: switch (m['attachments']) {
          {'max_bytes': final int bytes, 'name_max_bytes': final int name}
              when bytes >= 1 && name >= 1 =>
            (maxBytes: bytes, nameMaxBytes: name),
          _ => null,
        },
        milestoneLimits: switch (m['project_milestones']) {
          {
            'max': final int max,
            'title_max_chars': final int title,
            'note_max_chars': final int note,
          }
              when max >= 1 && title >= 1 && note >= 1 =>
            (max: max, titleMaxChars: title, noteMaxChars: note),
          _ => null,
        },
        promiseLimits: switch (m['item_promises']) {
          {
            'who_max_chars': final int who,
            'undated_days': final int undated,
            'returned_days': final int returned,
          }
              when who >= 1 && undated >= 1 && returned >= 1 =>
            (whoMaxChars: who, undatedDays: undated, returnedDays: returned),
          _ => null,
        },
        delegationLimits: switch (m['item_delegations']) {
          {
            'to_max_chars': final int to,
            'note_max_chars': final int note,
            'stale_days': final int stale,
          }
              when to >= 1 && note >= 1 && stale >= 1 =>
            (toMaxChars: to, noteMaxChars: note, staleDays: stale),
          _ => null,
        },
        questionLimits: switch (m['item_questions']) {
          {
            'answer_max_chars': final int chars,
            'answer_max_lines': final int lines,
          }
              when chars >= 1 && lines >= 1 =>
            (answerMaxChars: chars, answerMaxLines: lines),
          _ => null,
        },
        optionsLimits: switch (m['item_options']) {
          {
            'min': final int min,
            'max': final int max,
            'label_max_chars': final int label,
            'note_max_chars': final int note,
            'reason_max_chars': final int reason,
            'undecided_days': final int undecided,
          }
              when min >= 1 &&
                  max >= min &&
                  label >= 1 &&
                  note >= 1 &&
                  reason >= 1 &&
                  undecided >= 1 =>
            (
              min: min,
              max: max,
              labelMaxChars: label,
              noteMaxChars: note,
              reasonMaxChars: reason,
              undecidedDays: undecided,
            ),
          _ => null,
        },
        decidedLimits: switch (m['item_decided']) {
          {'max_chars': final int max, 'reason_max_chars': final int reason}
              when max >= 1 && reason >= 1 =>
            (maxChars: max, reasonMaxChars: reason),
          _ => null,
        },
        candidateDeclinesMax: switch (m['candidate_declines']) {
          {'max': final int max} when max >= 1 => max,
          _ => null,
        },
        answerUndoKinds: switch (m['answer_undo']) {
          {'kinds': final List kinds} => {
            for (final kind in kinds)
              if (kind is String) kind,
          },
          _ => const {},
        },
        todayPickLimits: switch (m['today_picks']) {
          {
            'group': 'today_all',
            'max_bytes': final int bytes,
            'text_max_chars': final int chars,
          }
              when bytes >= 1 && chars >= 1 =>
            (max: null, carryMax: null, textMaxChars: chars, maxBytes: bytes),
          {
            'max': final int max,
            'carry_max': final int carry,
            'text_max_chars': final int chars,
          }
              when max >= 1 && carry >= 1 && chars >= 1 =>
            (max: max, carryMax: carry, textMaxChars: chars, maxBytes: null),
          _ => null,
        },
        decisionCheckLimits: switch (m['item_decision_checks']) {
          {
            'outcomes': final List outcomes,
            'note_max_chars': final int note,
            'preset_months': final List months,
            'max_days': final int maxDays,
            'home_limit': final int home,
            'recent': final int recent,
          }
              when decisionCheckOutcomes.every(outcomes.contains) &&
                  note >= 1 &&
                  months.every((v) => v is int && v >= 1) &&
                  maxDays >= 1 &&
                  home >= 1 &&
                  recent >= 1 =>
            (
              noteMaxChars: note,
              presetMonths: [for (final v in months) v as int],
              maxDays: maxDays,
              homeLimit: home,
              recent: recent,
            ),
          _ => null,
        },
        decisionsListed: switch (m['item_decisions']) {
          {
            'path': decisionsPath,
            'actions': final List actions,
            'listed_max': final int listed,
          }
              when listed >= 1 && decisionMarkActions.every(actions.contains) =>
            listed,
          _ => null,
        },
        periodReview: readPeriodReviewLimits(m['period_review']),
        memoSplitPartsMax: switch (m['memo_split']) {
          {'mixed_path': mixedMemosPath, 'parts_max': final int max}
              when max >= 2 =>
            max,
          _ => null,
        },
        excerptLimits: switch (m['record_excerpts']) {
          {
            'quote_max_chars': final int quote,
            'note_max_chars': final int note,
            'min_letters': final int letters,
          }
              when quote >= 1 && note >= 1 && letters >= 0 =>
            (quoteMaxChars: quote, noteMaxChars: note, minLetters: letters),
          _ => null,
        },
        metricLimits: switch (m['project_metrics']) {
          {
            'max': final int max,
            'name_max_chars': final int name,
            'unit_max_chars': final int unit,
            'note_max_chars': final int note,
            'value_max': final num valueMax,
            'change_days': final int change,
            'trend_days': final int trend,
            'stale_days': final int stale,
          }
              when max >= 1 &&
                  name >= 1 &&
                  unit >= 1 &&
                  note >= 1 &&
                  valueMax > 0 &&
                  change >= 1 &&
                  trend >= 1 &&
                  stale >= 1 =>
            (
              max: max,
              nameMaxChars: name,
              unitMaxChars: unit,
              noteMaxChars: note,
              valueMax: valueMax,
              changeDays: change,
              trendDays: trend,
              staleDays: stale,
            ),
          _ => null,
        },
        goalLimits: switch (m['goals']) {
          {
            'max': final int max,
            'title_max_chars': final int title,
            'done_when_max_chars': final int doneWhen,
            'note_max_chars': final int note,
            'projects_max': final int projects,
            'span_days_max': final int span,
            'quiet_days': final int quiet,
          }
              when max >= 1 &&
                  title >= 1 &&
                  doneWhen >= 1 &&
                  note >= 1 &&
                  projects >= 1 &&
                  span >= 1 &&
                  quiet >= 1 =>
            (
              max: max,
              titleMaxChars: title,
              doneWhenMaxChars: doneWhen,
              noteMaxChars: note,
              projectsMax: projects,
              spanDaysMax: span,
              quietDays: quiet,
            ),
          _ => null,
        },
        concernLimits: switch (m['project_concerns']) {
          {
            'max': final int max,
            'text_max_chars': final int text,
            'sign_max_chars': final int sign,
            'prep_max_chars': final int prep,
            'quiet_days': final int quiet,
          }
              when max >= 1 &&
                  text >= 1 &&
                  sign >= 1 &&
                  prep >= 1 &&
                  quiet >= 1 =>
            (
              max: max,
              textMaxChars: text,
              signMaxChars: sign,
              prepMaxChars: prep,
              quietDays: quiet,
            ),
          _ => null,
        },
        lookingBack: switch (m['looking_back']) {
          {'months': final List months, 'per_day': final int perDay}
              when perDay >= 1 &&
                  months.isNotEmpty &&
                  months.length <= 12 &&
                  months.every((x) => x is int && x >= 1 && x <= 120) =>
            (months: months.cast<int>(), perDay: perDay),
          _ => null,
        },
        revisitLimits: switch (m['record_revisits']) {
          {
            'note_max_chars': final int note,
            'home_limit': final int limit,
            'overdue_days': final int overdue,
          }
              when note >= 1 && limit >= 1 && overdue >= 1 =>
            (noteMaxChars: note, homeLimit: limit, overdueDays: overdue),
          _ => null,
        },
        itemReferenceLimits: switch (m['item_references']) {
          {
            'max': final int max,
            'title_max_chars': final int title,
            'url_max_chars': final int url,
          }
              when max >= 1 && title >= 1 && url >= 1 =>
            (max: max, titleMaxChars: title, urlMaxChars: url),
          _ => null,
        },
        referenceTitleMax: switch (m['references']) {
          {'title_max_chars': final int chars} when chars >= 1 => chars,
          _ => null,
        },
        referenceBodyMax: switch (m['references']) {
          {'memo_only': true, 'text_max_chars': final int chars}
              when chars >= 1 && chars <= 100000 =>
            chars,
          _ => null,
        },
        archiveAfterDays: switch (m['intake_archive']) {
          {'after_days': final int days} when days >= 1 => days,
          _ => null,
        },
        blocksMax: switch (m['item_blocks']) {
          {'max': final int max} when max >= 1 => max,
          _ => null,
        },
        progressLimits: switch (m['item_progress']) {
          {
            'note_max_chars': final int chars,
            'limit': final int limit,
            'stale_days': final int days,
          }
              when chars >= 1 && limit >= 1 && days >= 1 =>
            (noteMaxChars: chars, limit: limit, staleDays: days),
          _ => null,
        },
        dayCloseLimits: switch (m['day_close']) {
          {
            'max_chars': final int chars,
            'max_lines': final int lines,
            'back_days': final int days,
          }
              when chars >= 1 && lines >= 1 && days >= 0 =>
            (maxChars: chars, maxLines: lines, backDays: days),
          _ => null,
        },
        dueLoad: DueLoadSettings.tryParse(m['due_load']),
        stepLimits: switch (m['item_steps']) {
          {
            'min': final int min,
            'max': final int max,
            'max_chars': final int chars,
          }
              when min >= 1 && max >= min && chars >= 1 =>
            (min: min, max: max, maxChars: chars),
          _ => null,
        },
        {
          for (final v in m['operations'] as List)
            if (v is String) v,
        },
        {
          for (final v in m['capture_fields'] as List)
            if (v is String) v,
        },
      );
    } catch (_) {
      return none;
    }
  }
}
