import 'concerns.dart' as concerns show concernQuietDays;
import 'confirm_list.dart';
import 'due_load.dart' show dueLoadOf;
import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'next_list.dart';
import 'repository.dart';

// 「この7日間」の「見直す」（週次レビュー）に並べるものの計算。画面の部品は使わない。
//
// いまの項目から数えるので、答えたり、日付を付けたりすると、反映を待たずに減る。日数の目安は、本体の週次レビューと同じものを使う。
// AIが拾っただけの行は「確認」でまとめて決めるので、ここには並べない。1つの行は、1か所にだけ出す。

/// 「見直す」の段（並べる順）。
enum WeekStep {
  inbox('「確認」に出ているもの', 'まだ答えていないものです。種類を押すと、まとめて決められます。'),
  unassigned(
    'プロジェクト未定',
    'どのプロジェクトにも入れていない、自分のやることです。プロジェクトへ移すか、要らなければ「もうやらない」にします。',
  ),
  projects('進行中のプロジェクト', 'このまま進めてよいかを確かめます。'),
  stale('止まっているもの', '続けるなら次の一手を決め、いまはやらないなら休みにします。'),
  waiting('返事待ち', '人に頼んだことと、返事を待っていることです。来ていなければ催促して、見直す日を付け直します。'),
  dates('期日', '過ぎたものは日を付け直すか片付けて、次の7日の期日を確かめます。'),
  someday('いつかやる', 'しばらく見直していないものです。続けるか、やめるかを決めます。');

  const WeekStep(this.title, this.note);

  /// 段の名前と、開いたときに添える説明。
  final String title, note;
}

/// 日数を添えて並べる行。
typedef AgedRow = ({NextRow row, int days});

/// 本体と同じ、次の一手と「まだ決めていないこと」が長く残っているとみなす日数。
const _nextStaleDays = 14, _openStaleDays = 30;

/// 「見直す」に並べるもの。使うときに、段ごとに計算する。
class WeekChecks {
  WeekChecks(
    this.repo, {
    required this.now,
    required this.cards,
    Set<String> picked = const {},
  }) : groups = ConfirmGroups(repo, now: now, picked: picked);
  final HubRepository repo;
  final DateTime now;

  /// 「確認」で、1件ずつ答えるものの件数。
  final int cards;

  /// 「確認」で、種類ごとにまとめて決めるもの。
  final ConfirmGroups groups;
  String get today => groups.today;
  NextList get next => groups.next;

  // ---- 日数の目安（本体が書いていれば、それに合わせる） ----

  int get nextStaleDays => repo.weeklyReview?.nextStaleDays ?? _nextStaleDays;
  int get openStaleDays => repo.weeklyReview?.openStaleDays ?? _openStaleDays;
  int get softLateDays => repo.weeklyReview?.softLateDays ?? softLateReviewDays;
  int get concernQuietDays =>
      repo.weeklyReview?.concernQuietDays ?? concerns.concernQuietDays;
  int get undecidedDays =>
      repo.intakeFeatures.optionsLimits?.undecidedDays ??
      optionsUndecidedDaysDefault;
  int get progressStaleDays =>
      repo.intakeFeatures.progressLimits?.staleDays ?? progressStaleDaysDefault;
  int get delegationStaleDays =>
      repo.intakeFeatures.delegationLimits?.staleDays ??
      delegationStaleDaysDefault;
  int get promiseUndatedDays =>
      repo.intakeFeatures.promiseLimits?.undatedDays ??
      promiseUndatedDaysDefault;

  /// 何かを送って、反映を待っている行。並べたままにして、件数には入れない。
  bool answered(NextRow row) =>
      row.item == null || repo.pendingRequestsFor(row.item!).isNotEmpty;

  /// もとのメモからの日数（編集していれば、編集する前のメモから数える）。メモが分からなければnull。
  int? _age(NextRow row) {
    final record = row.item == null
            ? null
            : repo.inputRecord(row.item!.inputId),
        at = record == null
            ? null
            : (repo.correctionChainOf(record.id)?.first ?? record).at;
    return at == null ? null : daysAgo(at, now);
  }

  static List<AgedRow> _oldest(List<AgedRow> rows) {
    final order = {for (final (i, r) in rows.indexed) r.row.id: i};
    return rows..sort((a, b) {
      final by = b.days.compareTo(a.days);
      return by != 0 ? by : order[a.row.id]!.compareTo(order[b.row.id]!);
    });
  }

  // ---- 「確認」に出ているもの ----

  /// まとめて決めるものの種類。止まっているものと「いつかやる」は、別の段に並べる。
  late final List<ConfirmGroup> kinds = [
    for (final g in groups.present)
      if (g != ConfirmGroup.stall && g != ConfirmGroup.someday) g,
  ];

  /// 「まだ決めていないこと」のうち、長く残っているものと、選択肢を並べたまま長く決めていないものの件数。
  late final int openOld = groups.open
      .where(
        (r) => r.item == null
            ? false
            : r.item!.choosing && r.item!.optionsSince != null
            ? waitingDays(r.item!.optionsSince!, today) >= undecidedDays
            : (_age(r) ?? 0) >= openStaleDays,
      )
      .length;

  /// 複数の話が混ざっていそうなメモの件数。
  int get mixed => repo.mixedMemos.total;

  // ---- プロジェクト未定 ----

  /// プロジェクトも日付も決めていない、自分のやること。
  late final List<NextRow> unassigned = [
    for (final r in next.unassigned)
      if (r.item != null) r,
  ];

  // ---- 進行中のプロジェクト ----

  /// 期間が終わったか、結んだプロジェクトがどれも終わったか、どれも動いていない目標。
  late final List<GoalSummary> goals = [
    for (final s in repo.goalSummariesAt(now))
      if (s.ended || s.allDone || s.quiet) s,
  ];

  /// 次の一手も、待っているものもないプロジェクトと、AIが拾った候補の件数。止まっているプロジェクトは、別の段に並べる。
  late final List<({HubProject project, int candidates})> empty = () {
    final busy = {
          for (final r in [
            ...next.replies,
            ...next.checks,
            ...next.waiting,
            ...next.promised,
          ])
            r.scope,
        },
        found = <String, int>{};
    for (final r in next.candidates) {
      found[r.scope] = (found[r.scope] ?? 0) + 1;
    }
    return [
      for (final p in repo.actionableProjects)
        if (next.counts[p.id] == 0 &&
            !busy.contains(p.id) &&
            !p.stale(now) &&
            repo.projectStatusRequestIdFor(p.id) == null)
          (project: p, candidates: found[p.id] ?? 0),
    ];
  }();

  /// 日付も付けずに、長く残っている次の一手（もとのメモの古い順）。
  late final List<AgedRow> lingering = _oldest([
    for (final p in next.projects)
      if (!p.project.stale(now))
        for (final r in p.rows)
          if (_age(r) case final days? when days >= nextStaleDays)
            (row: r, days: days),
  ]);

  /// 取りかかり中のまま、しばらく動いていないもの。期日の段に並べるものは除く。
  late final List<AgedRow> stalled = _oldest([
    for (final r in next.progress)
      if (progressStale(r.item!, today, progressStaleDays) &&
          !_onDates.contains(r.id))
        (row: r, days: waitingDays(progressMoved(r.item!), today)),
  ]);

  /// AIに任せたまま、しばらく動いていないもの。期日の段に並べるものは除く。
  late final List<AgedRow> idle = _oldest([
    for (final r in next.waiting)
      if (r.item!.delegated &&
          delegationStale(r.item!, today, delegationStaleDays) &&
          !_onDates.contains(r.id))
        (row: r, days: waitingDays(delegationMoved(r.item!), today)),
  ]);

  /// 重さが「大」で、しばらく見直していない懸念（見直す日が来たものは「確認」に出る）。
  late final List<({HubProject project, Concern concern, int days})> worries = [
    for (final p in repo.actionableProjects)
      if (repo.concernsRequestIdFor(p.id) == null)
        for (final x in repo.concernsOf(p.id)?.concerns ?? const <Concern>[])
          if (x.quiet(today, concernQuietDays))
            (project: p, concern: x, days: waitingDays(x.lastLooked, today)),
  ]..sort((a, b) => b.days.compareTo(a.days));

  /// 残りが続けて増えているプロジェクトと、プロジェクト未定。
  late final List<FlowScope> growing = [
    for (final s in repo.itemFlow?.scopes ?? const <FlowScope>[])
      if (s.growing &&
          (s.scope == unassignedScope ||
              repo.actionableProjects.any((p) => p.id == s.scope)))
        s,
  ];

  // ---- 返事待ち ----

  late final List<NextRow> waiting = [
    ...next.replies,
    ...next.checks,
    for (final r in next.waiting)
      if (r.item!.waiting && !r.item!.promised && !r.item!.delegated) r,
  ];

  /// 返す日を決めないまま、しばらくたった頼まれたこと。
  late final List<AgedRow> undated = _oldest([
    for (final r in next.promised)
      if (r.item!.due == null)
        if (waitingDays(r.item!.promiseSince!, today) case final days
            when days >= promiseUndatedDays)
          (row: r, days: days),
  ]);

  // ---- 期日 ----

  /// 見送りが続いているか、あまり済ませていない繰り返し（見送りが長く続いている順）。
  late final List<NextRow> lagging = () {
    final rows = <String, NextRow>{
      for (final r in [...next.rows, ...groups.openList.rows])
        if (r.item case final i? when i.lagging && !i.waiting) r.id: r,
    };
    double ratio(ItemRounds? r) =>
        r == null || r.recent.isEmpty ? 0 : r.done / r.recent.length;
    return rows.values.toList()..sort((a, b) {
      final x = a.item!.rounds, y = b.item!.rounds;
      final streak = (y?.skipStreak ?? 0).compareTo(x?.skipStreak ?? 0);
      if (streak != 0) return streak;
      final done = ratio(x).compareTo(ratio(y));
      return done != 0 ? done : a.id.compareTo(b.id);
    });
  }();

  late final List<NextRow> _allDated = <String, NextRow>{
    for (final r in [...next.dated, ...groups.openList.dated])
      if (r.item case final i? when !i.lagging && !awaitingRound(i, today))
        r.id: r,
  }.values.toList()..sort((a, b) => a.due!.compareTo(b.due!));

  /// 目安の日を過ぎた行か。
  bool _soft(NextRow r) =>
      r.item!.firmness == 'soft' && r.due!.compareTo(today) < 0;

  /// 期日を過ぎたものと、今日から7日のうちのもの（期日の近い順）。目安の日を過ぎたものは[softLate]に入れる。
  late final List<NextRow> dated = [
    for (final r in _allDated)
      if (!_soft(r) &&
          scheduleBucket(r.due, null, today).bucket != ScheduleBucket.later)
        r,
  ];

  /// 目安の日を、だいぶ過ぎたもの（目安の古い順）。
  late final List<AgedRow> softLate = [
    for (final r in _allDated)
      if (_soft(r))
        if (waitingDays(r.due!, today) case final days
            when days >= softLateDays)
          (row: r, days: days),
  ];
  late final Set<String> _onDates = {
    for (final r in dated) r.id,
    for (final r in softLate) r.row.id,
  };

  // ---- 件数 ----

  int _left(Iterable<NextRow> rows) => rows.where((r) => !answered(r)).length;
  int _aged(List<AgedRow> rows) => _left(rows.map((r) => r.row));

  /// 段に残っている件数（答えて、反映を待っているものは数えない）。
  late final Map<WeekStep, int> counts = {
    WeekStep.inbox:
        cards + kinds.fold<int>(0, (sum, g) => sum + groups.count(g)) + mixed,
    WeekStep.unassigned: _left(unassigned),
    WeekStep.projects:
        goals.length +
        empty.length +
        _aged(lingering) +
        _aged(stalled) +
        _aged(idle) +
        worries.length +
        growing.length,
    WeekStep.stale: groups.stalled.length,
    WeekStep.waiting: _left(waiting) + _aged(undated),
    WeekStep.dates: _left(dated) + _aged(softLate) + _left(lagging),
    WeekStep.someday: groups.someday.length,
  };
  int count(WeekStep step) => counts[step]!;

  /// 件数には入れないが、見ておくとよいものがあるか（進行中のものがない領域や動いていない領域と、期日が重なる日）。
  bool _worth(WeekStep step) => switch (step) {
    WeekStep.projects =>
      repo.usesAreas &&
          repo.areaOverview(now).any((a) => a.noActive || a.quiet),
    WeekStep.dates => dueLoadOf(repo, today)?.crowded.isNotEmpty ?? false,
    _ => false,
  };

  /// 見直すもののある段（答えて、反映を待っているだけの段は除く）。
  late final List<WeekStep> present = [
    for (final s in WeekStep.values)
      if (count(s) > 0 || _worth(s)) s,
  ];
}
