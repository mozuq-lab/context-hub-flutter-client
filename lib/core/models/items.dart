part of '../models.dart';

// NOWの項目（次の一手・未解決）と、本人が付ける印（外す理由・手間の目安・取りかかり中・先に済ませること・手順・場所と道具の札・連絡待ち）、本人が追加する行動、プロジェクト未定のメモ。

/// 本体のitem-resolutionsと同じ、項目を「誤り」として外す理由。
/// 「やらないと決めたこと」（[outOfScopeReason]）は、プロジェクトのやらないことの行に当たる項目を外す理由で、当たった行を添える
/// （本体が`project_not_doing`で示すときだけ選べる。記録はどの本体のものでも読む）。
const exclusionReasons = ['misread', 'wrong-project', 'outdated', outOfScopeReason];
const exclusionReasonLabels = {
  'misread': '読み違い',
  'wrong-project': '別のプロジェクトの話',
  'outdated': 'もう古い',
  outOfScopeReason: 'やらないと決めたこと',
};

/// 外す理由「やらないと決めたこと」の値（本体の`project_not_doing.exclusion_reason`）。
const outOfScopeReason = 'out-of-scope';

/// 外した理由の表示（本体の`exclusionReasonText`と同じ）。やらないことに当たるときは、当たった行を添える。
String exclusionReasonText(String? reason, [String? line]) =>
    '${exclusionReasonLabels[reason] ?? ''}${reason == outOfScopeReason && line != null ? '「$line」' : ''}';

/// 外す記録の理由と当たった行の組み合わせが本体の規則に合うか（行は「やらないと決めたこと」のときだけ、必ず添える）。
bool validExclusionLine(String? reason, Object? line) =>
    reason == outOfScopeReason ? validNotDoingLine(line) : line == null;

/// 誤りとして外すときの一言の上限（本体のEXCLUSION_NOTE_CHARSと同じ）。
const exclusionNoteChars = 200;

/// 一言が本体の検査（1〜200文字・1行・制御文字なし・前後の空白なし）を通るか。
bool validExclusionNote(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= exclusionNoteChars &&
    value.trim() == value &&
    !RegExp(r'\p{Cc}', unicode: true).hasMatch(value);

/// 定例の続き具合（本体が項目一覧に書く`rounds`）。[recent]は直近の回（古い順、done・skip）、[skipStreak]は最後から続けて
/// 見送った回の数、[delayDays]は完了した回の期日からの遅れの日数（中央値。完了した回がなければnull）、[lagging]は続いていないか、
/// [keptOn]は本人が最後に「そのまま」を選んだ日。
class ItemRounds {
  const ItemRounds({
    required this.recent,
    required this.skipStreak,
    required this.delayDays,
    required this.lagging,
    this.keptOn,
  });
  final List<String> recent;
  final int skipStreak;
  final int? delayDays;
  final bool lagging;
  final String? keptOn;

  int get done => recent.where((a) => a == 'done').length;

  /// 本体の形に合わなければnull（項目一覧の全体は捨てず、続き具合だけを出さない）。
  static ItemRounds? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final recent = raw['recent'],
        streak = raw['skip_streak'],
        delay = raw['delay_days'];
    if (recent is! List ||
        recent.length > 8 ||
        recent.any((a) => a != 'done' && a != 'skip') ||
        streak is! int ||
        streak < 0 ||
        streak > recent.length ||
        (delay != null && (delay is! int || delay < 0)) ||
        raw['lagging'] is! bool ||
        (raw['kept_on'] != null && !validScheduleDate(raw['kept_on']))) {
      return null;
    }
    return ItemRounds(
      recent: List<String>.from(recent),
      skipStreak: streak,
      delayDays: delay as int?,
      lagging: raw['lagging'] as bool,
      keptOn: raw['kept_on'] as String?,
    );
  }

  /// 「直近8回で完了5回・見送り3回続く・遅れ2日ほど」のような短い表示（本体のroundsLabelと同じ）。
  String get label =>
      '直近${recent.length}回で完了$done回${skipStreak > 0 ? '・見送り$skipStreak回続く' : ''}${(delayDays ?? 0) > 0 ? '・遅れ$delayDays日ほど' : ''}';
}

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
    this.exclusionLine,
    this.scheduleId,
    this.due,
    this.reviewAfter,
    this.repeat,
    this.firmness,
    this.hints = const [],
    this.action = false,
    this.fromInputId,
    this.fromText,
    this.fromKey,
    this.effort,
    this.contexts = const [],
    this.references = const [],
    this.steps,
    this.waitingId,
    this.waitingSince,
    this.waitingWho,
    this.agendaId,
    this.agendaWith,
    this.promiseId,
    this.promiseSince,
    this.promisePerson,
    this.promiseWho,
    this.delegationId,
    this.delegationSince,
    this.delegationTo,
    this.delegationNote,
    this.question,
    this.optionsId,
    this.optionsSince,
    this.options = const [],
    this.milestoneMarkId,
    this.milestoneId,
    this.progressId,
    this.progressSince,
    this.progressUpdated,
    this.progressNote,
    this.somedayId,
    this.somedaySince,
    this.somedayReviewed,
    this.after,
    this.rounds,
    this.worked,
    this.notes,
  });
  final String key, section, label, text, inputId;

  /// 作業したAIが作業要約でこの項目を進めたと名指しした、いちばん新しい記録（本体の項目一覧の`worked`）。
  /// 名指しのない項目・名指しを知らない本体・形の合わない記録ではnull。
  final ItemWorked? worked;

  /// 本人がこの項目について書いたメモ（本体の項目一覧の`notes`）。書いていない項目・知らない本体・形の合わないときはnull。
  final ItemNotes? notes;

  /// 定例の続き具合（本体のitem-rounds）。回の記録のない定例・繰り返しのない項目・続き具合を知らない本体ではnull。
  final ItemRounds? rounds;

  /// 続いていない定例（見送りが続く・完了が半分に満たない）。片付いた項目・繰り返しを外した項目では偽。
  bool get lagging => repeating && (rounds?.lagging ?? false);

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

  /// 本人が付けた「次に話すこと」の印（本体のitem-agendas）。効いている記録のIDと、話す相手の人のID。
  /// 印のない項目や、次に話すことを知らない本体ではnull。相手はホーム画面のウィジェットと通知には出さない。
  final String? agendaId, agendaWith;

  /// 「次に話すこと」の相手（片付いた項目には付かない）。印がなければnull。
  String? get agendaPerson => resolved ? null : agendaWith;

  /// 本人が付けた「頼まれたこと」の印（本体のitem-promises）。効いている記録のID・頼まれた日（YYYY-MM-DD）と、
  /// 頼んだ相手（登録した人のID[promisePerson]か、登録していない人の名前[promiseWho]のどちらか）。
  /// 印のない項目や、頼まれたことを知らない本体ではnull。相手はホーム画面のウィジェットと通知には出さない。
  final String? promiseId, promiseSince, promisePerson, promiseWho;

  /// 「頼まれたこと」の印が付いている（片付いた項目には付かない）。「いつかやる」の項目は頼まれたこととして扱わない。
  bool get promised => promiseSince != null && !resolved && !someday;

  /// 本人が付けた「AIに任せる」の印（本体のitem-delegations）。効いている記録のID・任せた日（YYYY-MM-DD）・
  /// 任せる相手のAI（任意）・頼むときのひとこと（任意）。印のない項目や、AIに任せるを知らない本体ではnull。
  final String? delegationId, delegationSince, delegationTo, delegationNote;

  /// 「AIに任せる」の印が付いている（片付いた項目には付かない）。「いつかやる」の項目には付かない。
  bool get delegated => delegationSince != null && !resolved && !someday;

  /// 任されたAIからの最後の質問と、本人の答え（本体のitem-questions）。質問のない項目・質問を知らない本体ではnull。
  final ItemQuestion? question;

  /// 本人が未解決に並べた選択肢（本体のitem-options）。効いている記録のID・最初に並べた日（YYYY-MM-DD）と、選択肢の並び。
  /// 選択肢のない項目や、選択肢を知らない本体ではnullと空。
  final String? optionsId, optionsSince;
  final List<ItemOption> options;

  /// 選択肢が並んでいる、片付いていない未解決か。
  bool get choosing => options.isNotEmpty && !resolved;

  /// 本人が振り分けたプロジェクトの節目（本体のitem-milestones）。効いている記録のIDと、節目のID（今の並びにある節目だけ）。
  /// 振り分けのない項目・プロジェクト未定の行・節目を知らない本体ではnull。片付けた項目にも、片付けたときの節目が残る（節目の残りを数えるため）。
  final String? milestoneMarkId, milestoneId;

  /// 本人が付けた「取りかかり中」の印（本体のitem-progress）。効いている記録のID・始めた日・最後に印を更新した日（YYYY-MM-DD）と、
  /// どこまで進んだかのひとこと（任意）。印のない項目や、取りかかり中を知らない本体ではnull。ひとことはNOWの本文には載らない。
  final String? progressId, progressSince, progressUpdated, progressNote;

  /// 取りかかり中の印が付いている（片付いた項目には付かない）。
  bool get progressing => progressSince != null && !resolved;

  /// 本人が付けた手間の目安（[itemEfforts]）。目安のない項目や、目安を知らない本体ではnull。
  final String? effort;

  /// 本人が付けた場所・道具の札（本体のitem-contexts、付けた順）。札のない項目や、札を知らない本体では空。
  final List<String> contexts;

  /// 本人が添えた資料（本体のitem-references、添えた順）。資料のない項目や、資料を知らない本体では空。
  final List<ItemReference> references;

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

  /// 「やらないと決めたこと」として外したときの、当たったやらないことの行。ほかの理由ではnull。
  final String? exclusionLine;

  /// 本人が付けた期日・次に見直す日（YYYY-MM-DD）。古い本体や日付のない項目ではnull。
  final String? scheduleId, due, reviewAfter;

  /// 期日の繰り返し（定例）。繰り返さない項目や、繰り返しを知らない本体ではnull。期日があるときだけ付く。
  final RepeatRule? repeat;

  /// 本人が期日に付けた重み（[dueFirmnesses]。firmは必ず、softは目安）。付けていない期日・重みを知らない本体ではnull。
  final String? firmness;

  /// 期日が「必ず」か。
  bool get firm => firmness == 'firm' && due != null;

  /// 定例の今の回（期日）を片付けられる。
  bool get repeating => repeat != null && due != null && !resolved;

  /// 本人がプロジェクトを指定したメモから、本体の整理でAIが「片付いたかも」と示したもの。未確認で、完了・解決ではない。
  final List<NowItemHint> hints;

  /// 欄から外れている（完了・解決した、または誤りとして外した）。
  bool get resolved => resolutionId != null;

  /// 完了・解決ではなく、誤りとして外した。
  bool get excluded => resolutionId != null && exclusionReason != null;
  bool get scheduled => due != null || reviewAfter != null;

  /// 本体のNOWの行と同じ表示文（views.tsのplainと同じ置換）。NOWの本文と照らし合わせるときと、ウィジェットに渡すときに使う。
  String get display =>
      '$label${text.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll('<!--', '&lt;!--')}';

  /// 画面に出す文。区分の語（「本人が追加: 」など）を付けず、強調やリンクの印と改行を除いた1行。
  String get shown =>
      plainInline(text.replaceAll(RegExp(r'[\r\n]+'), ' '));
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
  if (item.due != null) '期日 ${item.due}${dueNotes(item.repeat, item.firmness)}',
  if (item.reviewAfter != null) '見直す日 ${item.reviewAfter}',
  if (itemEffortLabels[item.effort] case final effort?) '手間 $effort',
  if (item.contexts.isNotEmpty) contextsLabel(item.contexts),
  if (item.references.isNotEmpty) itemReferencesLabel(item.references),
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

/// 作業したAIが作業要約で項目を名指しした記録（本体のnowItemSchemaの`worked`）。[on]は作業要約を書いた日（YYYY-MM-DD）、
/// [state]は進めた（progressed）か終えたかも（maybe-done）、[tool]は作業したツール（あれば）。
class ItemWorked {
  const ItemWorked({
    required this.on,
    required this.inputId,
    required this.state,
    this.tool,
  });
  final String on, inputId, state;
  final String? tool;

  /// 本体のworkedStateLabelsと同じ表示。
  static const stateLabels = {'progressed': '進めた', 'maybe-done': '終えたかも'};
  String get stateLabel => stateLabels[state] ?? state;

  /// 項目一覧の`worked`。形が合わなければnull（項目一覧の全体は捨てない）。
  static ItemWorked? tryParse(Object? raw) {
    if (raw is! Map ||
        !validScheduleDate(raw['on']) ||
        raw['input_id'] is! String ||
        !_inputIdPattern.hasMatch(raw['input_id'] as String) ||
        !stateLabels.containsKey(raw['state']) ||
        (raw['tool'] != null &&
            (raw['tool'] is! String || (raw['tool'] as String).isEmpty))) {
      return null;
    }
    return ItemWorked(
      on: raw['on'] as String,
      inputId: raw['input_id'] as String,
      state: raw['state'] as String,
      tool: raw['tool'] as String?,
    );
  }
}

/// 本人が項目について書いたメモのまとめ（本体のnowItemSchemaの`notes`）。[count]は全部の件数、[on]は最後のメモの日（YYYY-MM-DD）、
/// [inputIds]はメモの入力ID（新しい順に20件まで）。
class ItemNotes {
  const ItemNotes({
    required this.count,
    required this.on,
    required this.inputIds,
  });
  final int count;
  final String on;
  final List<String> inputIds;

  /// 項目一覧の`notes`。形が合わなければnull（項目一覧の全体は捨てない）。
  static ItemNotes? tryParse(Object? raw) {
    if (raw is! Map ||
        raw['count'] is! int ||
        !validScheduleDate(raw['on']) ||
        raw['input_ids'] is! List) {
      return null;
    }
    final count = raw['count'] as int, ids = raw['input_ids'] as List;
    if (ids.isEmpty ||
        ids.length > count ||
        ids.any((id) => id is! String || !_inputIdPattern.hasMatch(id))) {
      return null;
    }
    return ItemNotes(
      count: count,
      on: raw['on'] as String,
      inputIds: List<String>.from(ids),
    );
  }

  /// 行に添える短い表示。
  String get label => 'メモ$count件（最後は$on）';
}

/// 作業したAIの名前の見せ方。道具が名乗る名前（`claude-code`など）は、ふだんの書き方に直す。
String agentLabel(String name) => switch (name.trim().toLowerCase()) {
  'claude-code' || 'claude code' => 'Claude Code',
  'codex' => 'Codex',
  _ => name,
};

/// 作業したAIの名指しの表示（「作業したAI（Claude Code）が2026-12-10に「進めた」と添えた」）。名指しがなければnull。
String? workedLabel(NowItemRef item) {
  final w = item.worked;
  if (w == null || item.resolved) return null;
  return '作業したAI${w.tool == null ? '' : '（${agentLabel(w.tool!)}）'}が${w.on}に「${w.stateLabel}」と添えた';
}

/// 取りかかり中の項目が最後に動いた日（本体のprogressMoved・progressTouchedと同じ）:
/// 印・ひとことの更新と、作業したAIの名指しと、本人が書いた項目についてのメモのいちばん新しい日。
String progressMoved(NowItemRef item) => [
  item.progressUpdated!,
  ?item.worked?.on,
  ?item.notes?.on,
].reduce((a, b) => b.compareTo(a) > 0 ? b : a);

/// 印もひとことも、作業要約での名指しも、項目についてのメモも[staleDays]日以上ない取りかかり中か。
bool progressStale(NowItemRef item, String today, int staleDays) =>
    item.progressing && waitingDays(progressMoved(item), today) >= staleDays;

/// 取りかかり中の詳しい表示（本体のprogressDetailと同じ: 始めてからの日数、止まっていれば更新のない日数、ひとこと）。
String progressDetail(NowItemRef item, String today, int staleDays) {
  final quiet = waitingDays(progressMoved(item), today);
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

/// 本体と同じ、「AIに任せる」の相手とひとことの文字数の上限（DELEGATION_TO_CHARS・DELEGATION_NOTE_CHARS）。
/// 本体の一覧（`item_delegations`）が優先する。
const delegationToChars = 40, delegationNoteChars = 200;

/// 本体と同じ、任せて（作業したAIが最後に名指しして）から動きのない項目を「動きなし」とみなす日数（DELEGATION_STALE_DAYS）。
const delegationStaleDaysDefault = 14;

/// 本体と同じ、頼まれてから期日のないまま週次レビューに出す日数（PROMISE_UNDATED_DAYS）と、
/// 完了・解決にしてから人の画面の「返したこと」に残す日数（PROMISE_RETURNED_DAYS）。
const promiseUndatedDaysDefault = 14, promiseReturnedDaysDefault = 30;

/// 本体と同じ、「AIに任せる」の相手・ひとこと: 1行・前後に空白なし・1〜[max]文字。
bool validDelegationText(Object? value, int max) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= max &&
    value.trim() == value &&
    !RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(value);

/// 本体のNOWの行末と同じ、頼まれたことの表示（相手は含めない）。
String promiseLabel(NowItemRef item) => '頼まれたこと ${item.promiseSince}から';

/// 未解決に並べる選択肢1つ（本体のitem-options）。[label]は名前、[pros]は良い点、[cons]は気になる点（どちらも任意）。
class ItemOption {
  const ItemOption(this.label, {this.pros, this.cons});
  final String label;
  final String? pros, cons;

  Map<String, String> toJson() => {
    'label': label,
    'pros': ?pros,
    'cons': ?cons,
  };

  @override
  bool operator ==(Object other) =>
      other is ItemOption &&
      other.label == label &&
      other.pros == pros &&
      other.cons == cons;

  @override
  int get hashCode => Object.hash(label, pros, cons);
}

/// 本体と同じ、選択肢の数の下限・上限と、名前・良い点と気になる点・決めた理由の文字数の上限（ITEM_OPTIONS_MIN・MAX、
/// OPTION_LABEL_CHARS・OPTION_NOTE_CHARS・DECISION_REASON_CHARS）。本体の一覧（`item_options`）が優先する。
const itemOptionsMin = 2,
    itemOptionsMax = 4,
    optionLabelChars = 40,
    optionNoteChars = 80,
    decisionReasonChars = 200;

/// 本体と同じ、選択肢を並べてから決めていない未解決を「決めかねている問い」とみなす日数（OPTIONS_UNDECIDED_DAYS）。
const optionsUndecidedDaysDefault = 14;

/// 本体と同じ、選択肢の名前・良い点・気になる点・決めた理由: 1行・前後に空白なし・1〜[max]文字。
bool validOptionText(Object? value, int max) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= max &&
    value.trim() == value &&
    !RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(value);

/// 本体と同じ、選択肢を使わずに本人が書く決めたことの文字数の上限（DECIDED_CHARS）。本体の一覧（`item_decided`）が優先する。
const decidedChars = 100;

/// 本体と同じ、本人が書く決めたこと: 1行・前後に空白なし・1〜[max]文字。文字数はコードポイントで数える（絵文字1つは1文字）。
bool validDecidedText(Object? value, [int max = decidedChars]) =>
    value is String &&
    value.runes.length <= max &&
    validOptionText(value, value.length);

/// 本体と同じ、送れる選択肢の並びか（数・各欄・名前の重なり）。
bool validOptionList(
  List<ItemOption> list, {
  int min = itemOptionsMin,
  int max = itemOptionsMax,
  int labelMax = optionLabelChars,
  int noteMax = optionNoteChars,
}) =>
    list.length >= min &&
    list.length <= max &&
    list.map((o) => o.label).toSet().length == list.length &&
    list.every(
      (o) =>
          validOptionText(o.label, labelMax) &&
          (o.pros == null || validOptionText(o.pros, noteMax)) &&
          (o.cons == null || validOptionText(o.cons, noteMax)),
    );

/// 本体のNOWの行末と同じ、選択肢の表示（中身は含めない）。
String optionsLabel(NowItemRef item) => '選択肢${item.options.length}個';

/// 本体の経緯と同じ、決めたことの文（「「直接渡す」にした（理由: …）。見送った案: …」）。選択肢から決めたときも、自分で書いたときも同じ。
String decisionLabel(String chosen, String? reason, List<String> others) =>
    '「$chosen」にした${reason != null ? '（理由: $reason）' : ''}${others.isNotEmpty ? '。見送った案: ${others.join('・')}' : ''}';

/// 本体のNOWの行末と同じ、AIに任せたことの表示（相手とひとことは含めない）。
String delegationLabel(NowItemRef item) => 'AIに任せた ${item.delegationSince}から';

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

/// [at]が何日前か。画面に出す日数は、本体と同じ1日の区切りで数える（きのうの夜のことは、けさでも1日前）。先の日時なら0。
int daysAgo(DateTime at, DateTime now) =>
    waitingDays(hubToday(at), hubToday(now));

/// 連絡待ちの行の下に示す表示（相手と、頼んでからの日数）。相手の名前を含むので、アプリの画面の中だけで使う
/// （ホーム画面のウィジェットと通知には出さない）。印のない項目では空文字。
String waitingLabel(NowItemRef item, String today) => !item.waiting
    ? ''
    : [
        '返事待ち',
        if (item.waitingWho case final who?) '相手: $who',
        '頼んでから${waitingDays(item.waitingSince!, today)}日',
      ].join('・');

/// 見直す日が来た連絡待ち（「次の一手」の先頭に、連絡待ちの確認として出す）。
bool waitingCheckDue(NowItemRef item, String today) =>
    item.waiting &&
    item.reviewAfter != null &&
    item.reviewAfter!.compareTo(today) <= 0;

/// 「次の一手」画面の手間の目安での絞り込み。1時間でできるものには15分でできるものも含める。
const effortFilters = {
  'quick': '15分でできる',
  'hour': '1時間でできる',
  effortFilterNone: '目安なし',
};

/// 手間の目安が付いていないものだけを並べる絞り込み。
const effortFilterNone = 'none';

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

/// AIが拾った行の文[source]を、直してもらわずに行動の文にする（1行にし、長ければ縮める。元の文は、元の行の参照に残る）。
String actionTextOf(String source) {
  final text = source
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(
        RegExp(
          r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
          unicode: true,
        ),
        '',
      )
      .trim();
  return text.length <= actionTextChars
      ? text
      : '${clip(text, actionTextChars - 1).trimRight()}…';
}

/// 本体のNOWで、本人が追加した行動に付くラベル。
const actionLabel = '本人が追加: ';

/// 本体のNOWで、本人が追加した未解決（決めたい問い）に付くラベル。
const questionLabel = '本人が追加した問い: ';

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

  /// 期日の「必ず」「目安」（期日があるときだけ。なければnull）。
  String? firmness,

  /// 次の一手でなく、未解決（決めたい問い）として足す。
  bool question,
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
    this.firmness,
    this.question = false,
  });
  final String requestId, projectId, text, state;

  /// 未解決（決めたい問い）として足した。falseなら次の一手。
  final bool question;

  /// 本体が載せた後の行と同じ表示。
  String get display => '${question ? questionLabel : actionLabel}$text';
  final ActionSource? from;

  /// 追加と一緒に頼んだ期日（YYYY-MM-DD）と定例の繰り返し。添えていなければnull。
  final String? due;
  final RepeatRule? repeat;

  /// 追加と一緒に頼んだ期日の「必ず」「目安」。添えていなければnull。
  final String? firmness;

  /// 反映待ちの行に添える、頼んだ期日と繰り返し・重みの表示（本体が載せた後の行と同じ書き方）。添えていなければ空文字。
  String get scheduleLabel =>
      due == null ? '' : '期日 $due${dueNotes(repeat, firmness)}';

  /// Mac miniが受け付けた行動の入力ID（受け付け前はnull）。
  final String? inputId;
}

/// ほぼ同じ行として、本体が代表の行へまとめた行（項目一覧の`folds`）。まとめた行は項目一覧の`items`と欄に載らない。
/// [section]は next・open・proposal（提案。項目キーのない行）。[into]は代表の行（キー・欄・本文・根拠の入力ID）。
/// [ai]はAIが言い換えを同じことと判定したまとめ（falseなら同じ文面）。
class FoldedRow {
  const FoldedRow({
    required this.key,
    required this.section,
    required this.text,
    this.inputId,
    required this.intoKey,
    required this.intoSection,
    required this.intoText,
    this.intoInputId,
    required this.ai,
  });
  final String key, section, text, intoKey, intoSection, intoText;
  final String? inputId, intoInputId;
  final bool ai;

  static final _key = RegExp(r'^[a-f0-9]{64}$'),
      _input = RegExp(r'^IN-[0-9A-HJKMNP-TV-Z]{26}$');
  static const _sections = {'next', 'open', 'proposal'};

  /// 項目一覧の`folds`の1件。形の合わない記録はnull（まとめを示さないだけで、一覧は読む）。
  static FoldedRow? parse(Object? raw) {
    if (raw is! Map || raw['into'] is! Map) return null;
    final into = raw['into'] as Map;
    bool text(Object? v) => v is String && v.length <= 4000;
    bool input(Object? v) => v == null || (v is String && _input.hasMatch(v));
    if (raw['key'] is! String ||
        !_key.hasMatch(raw['key']) ||
        !_sections.contains(raw['section']) ||
        !text(raw['text']) ||
        !input(raw['input_id']) ||
        into['key'] is! String ||
        !_key.hasMatch(into['key']) ||
        !_sections.contains(into['section']) ||
        !text(into['text']) ||
        !input(into['input_id']) ||
        !const ['same-text', 'ai'].contains(raw['source'])) {
      return null;
    }
    return FoldedRow(
      key: raw['key'] as String,
      section: raw['section'] as String,
      text: raw['text'] as String,
      inputId: raw['input_id'] as String?,
      intoKey: into['key'] as String,
      intoSection: into['section'] as String,
      intoText: into['text'] as String,
      intoInputId: into['input_id'] as String?,
      ai: raw['source'] == 'ai',
    );
  }

  /// 項目一覧の`folds`全体。形の合わない記録は飛ばす。
  static List<FoldedRow> parseAll(Object? raw) => [
    if (raw is List)
      for (final r in raw.take(2000)) ?parse(r),
  ];
}

/// 「片付いたかも」の根拠。メモのIDと、メモの原文からの引用。
class NowItemHint {
  const NowItemHint({required this.inputId, required this.quote, this.at});
  final String inputId, quote;
  final DateTime? at;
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

/// 本体と同じ、1つの項目に添えられる資料の数（ITEM_REFERENCES_MAX）。本体の一覧（`item_references`）が優先する。
const itemReferencesMax = 5;

/// 本体と同じ、資料にするURLの文字数の上限（ITEM_REFERENCE_URL_CHARS。資料棚のREFERENCE_URL_CHARSと同じ値）。本体の一覧（`item_references`）が優先する。
const itemReferenceUrlChars = 500;

/// 次の一手・未解決に本人が添えた資料1件（本体のitem-references）。[inputId]は記録（メモ・作業要約の元の入力）、
/// [url]はhttp・httpsのURLで、どちらか一方だけを持つ。[title]は本人が付けた名前（任意）。
class ItemReference {
  const ItemReference.input(String this.inputId, {this.title}) : url = null;
  const ItemReference.url(String this.url, {this.title}) : inputId = null;
  final String? inputId, url, title;

  /// 本体へ送る形（`{kind, input_id|url, title?}`）。
  Map<String, dynamic> toJson() => {
    'kind': inputId != null ? 'input' : 'url',
    if (inputId != null) 'input_id': inputId else 'url': url,
    if (title != null) 'title': title,
  };

  /// 同じ資料か（名前は比べない）。
  bool sameTarget(ItemReference other) =>
      inputId == other.inputId && url == other.url;

  @override
  bool operator ==(Object other) =>
      other is ItemReference &&
      other.inputId == inputId &&
      other.url == url &&
      other.title == title;

  @override
  int get hashCode => Object.hash(inputId, url, title);

  /// 項目一覧の1件を読む。形が違えばnull。
  static ItemReference? tryParse(Object? value) {
    if (value is! Map) return null;
    final title = value['title'];
    // 本体は名前のnullを書かないので、nullの名前も形が違うとみなす。
    if (value.containsKey('title') && !validReferenceTitle(title)) return null;
    final keys = value.keys.toSet()..remove('title');
    return switch (value['kind']) {
      'input'
          when keys.length == 2 &&
              value['input_id'] is String &&
              _inputIdPattern.hasMatch(value['input_id']) =>
        ItemReference.input(value['input_id'], title: title as String?),
      'url' when keys.length == 2 && validItemReferenceUrl(value['url']) =>
        ItemReference.url(value['url'], title: title as String?),
      _ => null,
    };
  }
}

final _inputIdPattern = RegExp(r'^IN-[0-9A-HJKMNP-TV-Z]{26}$');

/// 資料にするURLとして送れるか（本体の検証と同じ規則: http・httpsで始まり、空白・制御文字のない1行、上限以内）。
bool validItemReferenceUrl(Object? value, {int max = itemReferenceUrlChars}) =>
    value is String &&
    value.length <= max &&
    RegExp(r'^https?://[^\s/?#]+\S*$').hasMatch(value) &&
    !RegExp(r'[\p{Cc}\p{Cf}\p{Z}]', unicode: true).hasMatch(value);

/// 項目の資料の全体として送れるか（1〜[max]件、同じ記録・同じURLを重ねない、名前は1行）。
bool validItemReferences(
  List<ItemReference> list, {
  int max = itemReferencesMax,
  int titleMax = referenceTitleChars,
  int urlMax = itemReferenceUrlChars,
}) =>
    list.isNotEmpty &&
    list.length <= max &&
    list.indexed.every(
      (e) => !list.take(e.$1).any((x) => x.sameTarget(e.$2)),
    ) &&
    list.every(
      (r) =>
          (r.title == null || validReferenceTitle(r.title, max: titleMax)) &&
          (r.inputId != null
              ? _inputIdPattern.hasMatch(r.inputId!)
              : validItemReferenceUrl(r.url, max: urlMax)),
    );

/// 行の下や詳細に示す資料の件数（本体のNOWの行末と同じ「資料N件」。名前とURLは載せない）。
String itemReferencesLabel(List<ItemReference> list) => '資料${list.length}件';
