part of '../models.dart';

// 見直しとふりかえり（1日の締め・まとめ・今週の気づき・いつかやる・しまったアイデア・週次レビュー）。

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
    validShortNote(value, dayNoteChars, dayNoteLines);

/// 整えた短いひとこと（明日へのひとこと・締めのひとこと）が、本体の検査（[maxChars]文字・[maxLines]行まで、
/// 改行以外の制御文字なし）を通るか。文字数は本体（JavaScriptの文字列の長さ）と同じく、UTF-16の長さで数える。
bool validShortNote(Object? value, int maxChars, int maxLines) =>
    value is String &&
    value.isNotEmpty &&
    value.length <= maxChars &&
    value.split('\n').length <= maxLines &&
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

class HubDigest {
  HubDigest({required this.body, this.generatedAt, this.periodDays});
  final String body;
  final DateTime? generatedAt;
  final int? periodDays;
  final List<String> warnings = ['集計は本体の記録から作られ、要約はAI生成・未検証です。'];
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
    'insight_question': clipUnits(question, 2000),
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
  'actions': 'やることの候補',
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
    this.resumeOn,
  });

  /// item・project・idea。
  final String kind;

  /// 項目は項目キー、プロジェクトはプロジェクトID、アイデアはアイデアID。
  final String id;

  /// 項目は本文（[label]を除く）、プロジェクトは名前、アイデアは要約。
  final String title;
  final String? since, reviewed;

  /// 画面に出す文。項目では、区分の語（「本人が追加: 」など）を付けず、強調やリンクの印と改行を除く（[NowItemRef.shown]と同じ）。
  String get shown => kind == 'item'
      ? plainInline(title.replaceAll(RegExp(r'[\r\n]+'), ' '))
      : title;

  /// 項目の置き場（プロジェクトIDか、プロジェクト未定の`_unassigned`）と欄（next・open）、行頭の区分。
  final String? scope, section;
  final String label;

  /// アイデアのファイル（20_ideas/IDEA-….md）。
  final String? path;

  /// 項目の置き場の名前（プロジェクト名か「プロジェクト未定」）。
  final String? place;

  /// 休止中のプロジェクトの、本人が決めた再開を考える日（YYYY-MM-DD）。決めていない・対応前の本体ではnull。
  final String? resumeOn;

  /// 再開を考える日が来たか（本体の`projectResumeDue`と同じ）。
  bool resumeDue(String today) =>
      resumeOn != null && resumeOn!.compareTo(today) <= 0;

  /// 一覧の中で行を区別するキー（種類と対象）。
  String get ref => '$kind:${scope == null ? '' : '$scope:'}$id';

  /// 最後に見直してから[today]までの日数。見直した記録がなければnull。
  int? days(String today) =>
      reviewed == null ? null : waitingDays(reviewed!, today);

  /// 見直していないとみなす行か（最後に見直してから[reviewDays]日以上、または見直した記録がない）。
  /// 再開を考える日を決めたプロジェクトは、その日まで見直しを求めず、日が来たら「再開を考えるプロジェクト」に出すので数えない（本体と同じ）。
  bool stale(String today, int reviewDays) =>
      resumeOn == null &&
      (reviewed == null || waitingDays(reviewed!, today) >= reviewDays);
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

/// 本体が書く週次レビューの点検の一覧。
const weeklyReviewPath = '90_system/weekly-review.json';

/// [weeklyReviewPath]のうち、アプリが使うもの（見直しに出す日数の目安と、最後に見直した日）。
/// 見直すものそのものは、アプリが今の記録から数える（`lib/core/week_checks.dart`）。
class WeeklyReview {
  const WeeklyReview({
    required this.generatedAt,
    required this.intervalDays,
    required this.nextStaleDays,
    required this.openStaleDays,
    required this.softLateDays,
    required this.concernQuietDays,
    required this.lastReviewId,
    required this.lastReviewOn,
  });

  /// 一覧を作った日時（「見直した」が反映されたかを見る）。
  final DateTime generatedAt;

  /// 週次レビューの間隔と、次の一手・まだ決めていないことが長く残っている・「目安」の期日を過ぎたまま・重さ「大」の懸念を
  /// 長く見直していない、とみなす日数。
  final int intervalDays,
      nextStaleDays,
      openStaleDays,
      softLateDays,
      concernQuietDays;

  /// 最後に本人が見直しを報告した記録のIDと日付（YYYY-MM-DD）。記録がなければnull。
  final String? lastReviewId, lastReviewOn;

  /// 最後に見直してから[today]までの日数。記録がなければnull。
  int? daysSinceReview(String today) =>
      lastReviewOn == null ? null : waitingDays(lastReviewOn!, today);

  /// 週次レビューを促すか（記録がないか、最後の見直しから間隔の日数以上）。
  bool due(String today) {
    final days = daysSinceReview(today);
    return days == null || days >= intervalDays;
  }
}

/// 「見直す」（週次レビュー）の段の名前（並べる順）。端末に残す進み具合に使う。
const weekStepNames = [
  'inbox',
  'unassigned',
  'projects',
  'stale',
  'waiting',
  'dates',
  'someday',
];

/// 週次レビューの途中の進み具合（端末だけに保存する。Vaultには書かない）。
/// [seen]は見終えた段（[weekStepNames]のどれか）。[base]は始めた時点の最後の見直しの記録ID（なければ空）。別の端末やCLIで
/// 見直しを報告すると、続きは捨てる。
class WeeklyProgress {
  const WeeklyProgress({
    required this.seen,
    required this.started,
    required this.base,
  });
  final Set<String> seen;
  final String started, base;

  /// 前の版のアプリの段の並び。前の版は、見終えた段ではなく、いまいる段だけを残していた。
  static const _steps = ['insights', ...weekStepNames, 'finish'];

  static WeeklyProgress? fromJson(Object? value) {
    if (value is! Map) return null;
    final step = value['step'],
        seen = value['seen'],
        started = value['started'],
        base = value['base'];
    if (!validScheduleDate(started) || base is! String) return null;
    // 前の版が残したものは、いまいる段より前を、見終えたものとして読む。
    final Iterable<Object?>? done = seen is List
        ? seen
        : _steps.contains(step)
        ? _steps.take(_steps.indexOf(step as String))
        : null;
    if (done == null) return null;
    return WeeklyProgress(
      seen: {
        for (final name in weekStepNames)
          if (done.contains(name)) name,
      },
      started: started as String,
      base: base,
    );
  }

  Map<String, Object> toJson() => {
    // 前の版のアプリに戻しても、続きから始められるようにする。
    'step':
        weekStepNames.where((s) => !seen.contains(s)).firstOrNull ?? 'finish',
    'seen': [...seen],
    'started': started,
    'base': base,
  };
}

/// 増えた・片付けたの1週分（本体のitem-flow.json）。[week]はその週の月曜日。[open]はその週の残り、[added]は増えた数
/// （本体が残りを積む前の週はnull）。片付けた数は、完了・解決・誤りとして外した・定例の回の完了・「いつかやる」へ移した。
class FlowWeek {
  const FlowWeek({
    required this.week,
    required this.open,
    required this.added,
    required this.resolved,
    required this.excluded,
    required this.rounds,
    required this.someday,
  });
  final String week;
  final int? open, added;
  final int resolved, excluded, rounds, someday;

  int get closed => resolved + excluded + rounds + someday;
}

/// 置き場ごとの推移。[scope]はプロジェクトIDか、プロジェクト未定の`_unassigned`。[growing]は残りが続けて増えていること。
class FlowScope {
  const FlowScope({
    required this.scope,
    required this.title,
    required this.growing,
    required this.weeks,
  });
  final String scope, title;
  final bool growing;
  final List<FlowWeek> weeks;
}

/// 本体が書く増えた・片付けたの週ごとの推移（90_system/item-flow.json）。[weeks]は全体（古い週から）、[scopes]は置き場ごと。
/// [growingWeeks]は「続けて増えている」とみなす週の数。
class ItemFlow {
  const ItemFlow({
    required this.generatedAt,
    required this.growingWeeks,
    required this.weeks,
    required this.scopes,
  });
  final DateTime generatedAt;
  final int growingWeeks;
  final List<FlowWeek> weeks;
  final List<FlowScope> scopes;

  FlowScope? scopeOf(String scope) =>
      scopes.where((s) => s.scope == scope).firstOrNull;
}
