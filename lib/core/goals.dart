import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'concerns.dart' show validConcernText;
import 'models.dart';
import 'parser.dart' show projectIdPattern;
import 'rebase.dart';

/// 期間のある目標（本体のgoals）。本人が「この3か月ほどで何を進めたいか」を3件まで置き、進行中のプロジェクトを結ぶ。
/// 記録はそのときの目標の並びの全体を1件に書き、最後の記録が効く（懸念・節目と同じく、確かめた並びに結び付けて置き換える）。
/// 「達成」「やめる」を選んだ目標は並びから外れ、その記録の`closed`に残る。AIは目標を作らない・閉じない。

/// 数・文字数・期間の上限と、動いていない目標を週次レビューに出す日数（本体と同じ。本体の`intake-features.json`の`goals`で上書きする）。
const goalsMax = 3;
const goalTitleChars = 40;
const goalDoneWhenChars = 80;
const goalNoteChars = 200;
const goalProjectsMax = 10;
const goalSpanDaysMax = 183;
const goalQuietDays = 14;

final goalIdPattern = RegExp(r'^GL-[0-9A-HJKMNP-TV-Z]{26}$');
final goalsRecordIdPattern = RegExp(r'^GLS-[0-9A-HJKMNP-TV-Z]{26}$');

/// 閉じたときの結果（本体のgoalOutcomeLabelsと同じ）。
const goalOutcomeLabels = {'achieved': '達成', 'dropped': 'やめる'};

/// 本体のlineTextと同じ1行の文字の規則（目標の名前・達成の目安・ひとこと）。
bool validGoalText(Object? value, int max) => validConcernText(value, max);

/// 入力した文を送る形に整える。
String normalizeGoalText(String value) => unicode.nfc(value.trim());

/// 名前の重なりの比べ方（本体のtitleKeyと同じ。NFKC・前後の空白・小文字）。
String goalTitleKey(String text) => unicode.nfkc(text).trim().toLowerCase();

/// 開始日から終了日までの日数（本体のgoalSpanDaysと同じ。同じ日は0、逆なら負）。
int goalSpanDays(String start, String end) {
  DateTime at(String d) => DateTime.utc(
    int.parse(d.substring(0, 4)),
    int.parse(d.substring(5, 7)),
    int.parse(d.substring(8, 10)),
  );
  return at(end).difference(at(start)).inDays;
}

/// 期間が正しいか（開始日≦終了日で、[maxDays]日以内）。
bool validGoalSpan(String start, String end, [int maxDays = goalSpanDaysMax]) =>
    validScheduleDate(start) &&
    validScheduleDate(end) &&
    start.compareTo(end) <= 0 &&
    goalSpanDays(start, end) <= maxDays;

/// 目標の期間の状態（本体のgoalPhaseと同じ）。始まる前・期間中・終了日を過ぎた。
enum GoalPhase { upcoming, active, ended }

GoalPhase goalPhase(String start, String end, String today) =>
    today.compareTo(start) < 0
    ? GoalPhase.upcoming
    : today.compareTo(end) > 0
    ? GoalPhase.ended
    : GoalPhase.active;

/// 終了日までの日数（本体のgoalDaysLeftと同じ。今日が終了日なら0、過ぎていれば負）。
int goalDaysLeft(String end, String today) => goalSpanDays(today, end);

/// 1つの目標。[since]は置いた日（本体が決める。新しく足す目標ではnull）。[projectIds]は記録のままのID。
class Goal {
  const Goal({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.projectIds,
    this.doneWhen,
    this.since,
  });

  /// 目標のID。新しく足す目標（まだ本体が記録していない）ではnull。
  final String? id;
  final String title, start, end;
  final String? doneWhen, since;
  final List<String> projectIds;

  /// 依頼で送る形（本体のgoalsの`goals`の1件）。
  Map<String, dynamic> toRequest() => {
    'id': ?id,
    'title': title,
    'done_when': doneWhen,
    'start': start,
    'end': end,
    'project_ids': projectIds,
  };

  /// 本人が変えられる欄が同じか（置いた日は本体が決めるので比べない）。
  bool sameDraft(Goal other) =>
      other.id == id &&
      other.title == title &&
      other.doneWhen == doneWhen &&
      other.start == start &&
      other.end == end &&
      other.projectIds.length == projectIds.length &&
      [for (final (i, p) in projectIds.indexed) other.projectIds[i] == p]
          .every((x) => x);

  Goal copyWith({
    String? title,
    String? doneWhen,
    bool clearDoneWhen = false,
    String? start,
    String? end,
    List<String>? projectIds,
  }) => Goal(
    id: id,
    title: title ?? this.title,
    doneWhen: clearDoneWhen ? null : doneWhen ?? this.doneWhen,
    start: start ?? this.start,
    end: end ?? this.end,
    projectIds: projectIds ?? this.projectIds,
    since: since,
  );

  static bool _projects(Object? raw) =>
      raw is List &&
      raw.isNotEmpty &&
      raw.length <= goalProjectsMax &&
      raw.every((p) => p is String && projectIdPattern.hasMatch(p)) &&
      raw.toSet().length == raw.length;

  /// 記録の1件。形が合わなければnull（本体のgoalSchemaと同じ。任意の欄は、ないときは欄ごと書かない）。
  static Goal? tryParse(Object? raw) {
    if (raw is! Map ||
        raw.keys.any(
          (k) => !const [
            'id',
            'title',
            'done_when',
            'start',
            'end',
            'project_ids',
            'since',
          ].contains(k),
        ) ||
        raw['id'] is! String ||
        !goalIdPattern.hasMatch(raw['id']) ||
        !validGoalText(raw['title'], goalTitleChars) ||
        (raw.containsKey('done_when') &&
            !validGoalText(raw['done_when'], goalDoneWhenChars)) ||
        raw['start'] is! String ||
        raw['end'] is! String ||
        !validGoalSpan(raw['start'], raw['end']) ||
        !_projects(raw['project_ids']) ||
        !validScheduleDate(raw['since'])) {
      return null;
    }
    return Goal(
      id: raw['id'] as String,
      title: raw['title'] as String,
      doneWhen: raw['done_when'] as String?,
      start: raw['start'] as String,
      end: raw['end'] as String,
      projectIds: List<String>.unmodifiable(raw['project_ids'] as List),
      since: raw['since'] as String,
    );
  }
}

/// 閉じた目標（その記録で「達成」「やめる」を選んだもの）。
typedef ClosedGoal = ({
  String id,
  String title,
  String? doneWhen,
  String start,
  String end,
  List<String> projectIds,
  String outcome,
  String? note,
  String on,
});

/// 閉じた目標の1件（本体のclosedGoalSchemaと同じ）。形が合わなければnull。
ClosedGoal? tryParseClosedGoal(Object? raw) {
  if (raw is! Map ||
      raw.keys.any(
        (k) => !const [
          'id',
          'title',
          'done_when',
          'start',
          'end',
          'project_ids',
          'outcome',
          'note',
          'on',
        ].contains(k),
      ) ||
      raw['id'] is! String ||
      !goalIdPattern.hasMatch(raw['id']) ||
      !validGoalText(raw['title'], goalTitleChars) ||
      (raw.containsKey('done_when') &&
          !validGoalText(raw['done_when'], goalDoneWhenChars)) ||
      !validScheduleDate(raw['start']) ||
      !validScheduleDate(raw['end']) ||
      !Goal._projects(raw['project_ids']) ||
      !goalOutcomeLabels.containsKey(raw['outcome']) ||
      (raw.containsKey('note') && !validGoalText(raw['note'], goalNoteChars)) ||
      !validScheduleDate(raw['on'])) {
    return null;
  }
  return (
    id: raw['id'] as String,
    title: raw['title'] as String,
    doneWhen: raw['done_when'] as String?,
    start: raw['start'] as String,
    end: raw['end'] as String,
    projectIds: List<String>.unmodifiable(raw['project_ids'] as List),
    outcome: raw['outcome'] as String,
    note: raw['note'] as String?,
    on: raw['on'] as String,
  );
}

/// 今効いている目標の並び（最後の記録）。
class HubGoals {
  const HubGoals({
    required this.recordId,
    required this.goals,
    required this.closed,
    required this.changedAt,
  });
  final String recordId;
  final List<Goal> goals;
  final List<ClosedGoal> closed;
  final DateTime changedAt;
}

/// 結んだプロジェクトを、統合先へ読み替えて並べる（本体のgoalProjectIdsと同じ。重なりは1つに、見つからないIDは除く）。
List<String> goalProjectIds(
  List<String> projectIds,
  Map<String, HubProject> projects,
) {
  final out = <String>[];
  for (final raw in projectIds) {
    final id = projects[raw]?.mergeTarget ?? raw;
    if (projects.containsKey(id) && !out.contains(id)) out.add(id);
  }
  return out;
}

/// 結んだプロジェクト1つの状態。[moved]は直近[goalQuietDays]日に動いたか（進行中のプロジェクトだけ。それ以外はnull）。
typedef GoalProjectState = ({HubProject project, bool? moved});

/// 目標ごとのまとめ（本体のGoalSummaryと同じ）。
class GoalSummary {
  const GoalSummary({
    required this.goal,
    required this.phase,
    required this.daysLeft,
    required this.projects,
    this.settled = true,
  });
  final Goal goal;
  final GoalPhase phase;
  final int daysLeft;
  final List<GoalProjectState> projects;

  /// 置いてから動いていないと数える日数がたった（置いたばかりの目標は動いていないと数えない）。
  final bool settled;

  /// 進行中の結んだプロジェクトの数。
  int get active =>
      projects.where((s) => s.project.lifecycle == 'active').length;

  /// そのうち動いたものの数。
  int get moved => projects.where((s) => s.moved == true).length;

  /// 結んだプロジェクトがすべて完了した。
  bool get allDone =>
      projects.isNotEmpty &&
      projects.every((s) => s.project.lifecycle == 'done');

  /// 期間中で、置いてから日数がたち、進行中の結んだプロジェクトがあり、どれも直近に動いていない。
  bool get quiet =>
      phase == GoalPhase.active && settled && active > 0 && moved == 0;

  /// 期間が終わった（週次レビューで達成・持ち越す・やめるを選ぶ）。
  bool get ended => phase == GoalPhase.ended;
}

/// 目標ごとのまとめ（本体のgoalSummariesと同じ。モデルは使わない）。休止・完了したプロジェクトは結んだまま、動きの数からは外す。
List<GoalSummary> goalSummaries(
  List<Goal> goals,
  Map<String, HubProject> projects,
  DateTime now, {
  int quietDays = goalQuietDays,
}) {
  final today = hubToday(now), since = now.subtract(Duration(days: quietDays));
  return [
    for (final goal in goals)
      GoalSummary(
        goal: goal,
        phase: goalPhase(goal.start, goal.end, today),
        daysLeft: goalDaysLeft(goal.end, today),
        settled:
            goal.since == null || goalSpanDays(goal.since!, today) >= quietDays,
        projects: [
          for (final id in goalProjectIds(goal.projectIds, projects))
            if (projects[id] case final p?)
              (
                project: p,
                moved: p.lifecycle != 'active'
                    ? null
                    : p.lastActivityAt != null &&
                          !p.lastActivityAt!.isBefore(since),
              ),
        ],
      ),
  ];
}

/// 目標の1行のまとめ（本体のgoalSummaryLabelと同じ。「残り41日・結んだ3プロジェクトのうち14日で動いたのは1つ」）。
String goalSummaryLabel(GoalSummary s, {int quietDays = goalQuietDays}) {
  final when = switch (s.phase) {
    GoalPhase.ended => '期間が終わりました（${s.goal.end}）',
    GoalPhase.upcoming => '${s.goal.start}から',
    GoalPhase.active when s.daysLeft == 0 => '今日まで',
    GoalPhase.active => '残り${s.daysLeft}日',
  };
  final motion = s.allDone
      ? '結んだプロジェクトはすべて完了'
      : s.active == 0
      ? '進行中の結んだプロジェクトなし'
      : s.moved == 0
      ? goalQuietText(s.active, quietDays)
      : s.active == 1
      ? '結んだプロジェクトは$quietDays日以内に動いた'
      : '結んだ${s.active}プロジェクトのうち$quietDays日で動いたのは${s.moved}つ';
  return '$when・$motion';
}

/// 画面で選んだプロジェクト（統合先へ読み替えたID）を、記録のIDへ戻す。
/// 前から結んでいたIDは、統合先が選ばれたままなら元のIDのまま残し（統合を取り消すと戻るように）、
/// 今は見つからないIDもそのまま残す（本体も残す）。新しく選んだものだけ画面のIDで足す。
List<String> restoreGoalProjectIds(
  List<String> raw,
  List<String> selected,
  Map<String, HubProject> projects,
) {
  final out = <String>[], kept = <String>{};
  for (final id in raw) {
    final target = projects[id]?.mergeTarget ?? id;
    if (projects[target] == null) {
      out.add(id);
    } else if (selected.contains(target) && kept.add(target)) {
      out.add(id);
    }
  }
  for (final id in selected) {
    if (!kept.contains(id) && !out.contains(id)) out.add(id);
  }
  return out;
}

/// [seen]の目標を見て書いた[next]を、その後に別の端末などで変わった、今の目標[now]に合わせる（書き直した欄だけを重ねる）。
/// 目標がなくなっていたら、書いたとおり（新しい目標として置き直す）。
Goal rebaseGoal(Goal? seen, Goal next, Goal? now) => rebaseFields(
  seen,
  next,
  now,
  (seen, next, now) => Goal(
    id: now.id,
    title: rebaseValue(seen.title, next.title, now.title),
    doneWhen: rebaseValue(seen.doneWhen, next.doneWhen, now.doneWhen),
    start: rebaseValue(seen.start, next.start, now.start),
    end: rebaseValue(seen.end, next.end, now.end),
    projectIds: rebaseLines(seen.projectIds, next.projectIds, now.projectIds),
    since: now.since,
  ),
);

/// 進行中の結んだプロジェクトがどれも動いていないことの言い方（本体のgoalQuietTextと同じ）。
String goalQuietText(int active, [int days = goalQuietDays]) =>
    active == 1 ? '結んだプロジェクトは$days日動いていない' : '結んだ$activeプロジェクトはどれも$days日動いていない';

/// どの目標にも結んでいない、進行中（統合されていない）のプロジェクト（本体のunlinkedProjectsと同じ）。
List<HubProject> unlinkedProjects(
  List<Goal> goals,
  Map<String, HubProject> projects,
) {
  final linked = {
    for (final g in goals) ...goalProjectIds(g.projectIds, projects),
  };
  return [
    for (final p in projects.values)
      if (!p.merged && p.lifecycle == 'active' && !linked.contains(p.id)) p,
  ];
}
