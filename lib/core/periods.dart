import 'decision_checks.dart' show decisionCheckOutcomeLabels;
import 'json_record.dart';
import 'metrics.dart' show metricNumber;
import 'models.dart' show validScheduleDate, validShortNote;

/// 月と年のふりかえり（本体の`packages/core/src/period-review.ts`）。月ごとのまとめは本体が`90_system/periods/YYYY-MM.json`に
/// 書く派生物で、アプリはそれを読むだけにする。年は、月のまとめをアプリで足し合わせる（規則は本体の`sumYear`と同じ）。
/// 本人のひとこと（`90_system/period-notes/PN-*.json`）は記録そのものを読む。残す依頼は`period-note`。

const periodsPath = '90_system/periods';
final periodFilePattern = RegExp(r'^90_system/periods/(\d{4}-\d{2})\.json$');
final periodNoteFilePattern = RegExp(
  r'^90_system/period-notes/(PN-[0-9A-HJKMNP-TV-Z]{26})\.json$',
);
final _period = RegExp(r'^20\d\d(-(0[1-9]|1[0-2]))?$');

/// 月（YYYY-MM）か年（YYYY）か（本体の`periodSchema`と同じく2000〜2099年）。
bool validPeriod(Object? value) => value is String && _period.hasMatch(value);
bool isYearPeriod(String period) => period.length == 4;

/// 期間の名前（「2026年12月」「2026年」）。
String periodLabel(String period) => isYearPeriod(period)
    ? '$period年'
    : '${period.substring(0, 4)}年${int.parse(period.substring(5))}月';

/// 期間を[delta]だけ前後に移す（月なら月、年なら年）。
String shiftPeriod(String period, int delta) {
  final y = int.parse(period.substring(0, 4));
  if (isYearPeriod(period)) return '${y + delta}';
  final d = DateTime.utc(y, int.parse(period.substring(5)) + delta);
  return '${d.year}-${d.month.toString().padLeft(2, '0')}';
}

/// 本体が知らせる、月と年のふりかえりの決まり（`intake-features.json`の`period_review`）。
typedef PeriodReviewLimits = ({
  int noteMaxChars,
  int noteMaxLines,
  int longProgressDays,
  int monthEntryDays,
  String yearFrom,
  String yearUntil,
});

/// 今日、「記録」に入口を出す期間（月替わりの最初の数日は前の月、年末年始はその年。年を先に並べる。本体の`periodEntries`と同じ）。
List<String> periodEntries(String today, PeriodReviewLimits limits) {
  final year = today.substring(0, 4), monthDay = today.substring(5);
  return [
    if (monthDay.compareTo(limits.yearFrom) >= 0)
      year
    else if (monthDay.compareTo(limits.yearUntil) <= 0)
      shiftPeriod(year, -1),
    if (int.parse(today.substring(8)) <= limits.monthEntryDays)
      shiftPeriod(today.substring(0, 7), -1),
  ];
}

/// 期間の件数（書いたメモ・片付けた項目・片付けた定例の回）。
class PeriodCounts {
  const PeriodCounts([
    this.inputs = 0,
    this.resolved = 0,
    this.occurrences = 0,
  ]);
  final int inputs, resolved, occurrences;

  static PeriodCounts read(JsonRecord r) => PeriodCounts(
    r.integer('inputs', min: 0),
    r.integer('resolved', min: 0),
    r.integer('occurrences', min: 0),
  );
  PeriodCounts operator +(PeriodCounts o) => PeriodCounts(
    inputs + o.inputs,
    resolved + o.resolved,
    occurrences + o.occurrences,
  );
  int get total => inputs + resolved + occurrences;

  /// 「書いたもの3件・片付けたこと2件・繰り返しの回1件」（繰り返しの回は、あるときだけ）。[inputs]には、自分のメモのほかに、
  /// AIの作業の記録と足したやることも入るので、「メモ」とは呼ばない（「この7日間」の「メモ」は、自分のメモだけ）。
  String get text =>
      '書いたもの$inputs件・片付けたこと$resolved件${occurrences > 0 ? '・繰り返しの回$occurrences件' : ''}';
}

/// 一覧に並べる1行。
class PeriodRow {
  const PeriodRow({
    required this.on,
    required this.text,
    this.projectId,
    this.project,
    this.resolutionId,
    this.chosen,
    this.redecidedOn,
    this.notes = const [],
    this.question = false,
    this.dropped = false,
    this.highlight = false,
  });
  final String on, text;

  /// プロジェクト。[projectId]はプロジェクト未定なら`_unassigned`、目標のようにプロジェクトを持たない行ではnull。
  final String? projectId, project;

  /// 決めたことと答え合わせの、決めた報告の記録ID（RES-…）と、選んだ案（残していなければnull）、後で決め直した日。
  final String? resolutionId, chosen, redecidedOn;

  /// 添える短い語（本人のひとこと・決めた理由・答え合わせの結果・取りかかり中だった日数など）。
  final List<String> notes;

  /// 片付けた項目のうち、まだ決めていないことを決めたものか。
  final bool question;

  /// 閉じた目標のうち、やめたものか。
  final bool dropped;

  /// 片付けた項目のうち、先に読むもの（取りかかり中が長かった・決めた理由がある）。
  final bool highlight;
}

/// 数字の始めと終わり。[start]は期間の前の最後の値（なければ期間の最初の値）、[end]は期間の最後の値。
class PeriodMetric {
  const PeriodMetric({
    required this.id,
    required this.projectId,
    required this.project,
    required this.name,
    required this.unit,
    required this.start,
    required this.end,
  });
  final String id, projectId, project, name;
  final String? unit;
  final ({String on, num value}) start, end;

  /// 「40 → 72点」。
  String get change =>
      '${metricNumber(start.value)} → ${metricNumber(end.value)}${unit ?? ''}';
}

typedef PeriodProject = ({String id, String title, PeriodCounts counts});

/// 1つの期間のまとめ。月はファイルを読んだもの、年は[PeriodSummary.year]で足し合わせたもの。
class PeriodSummary {
  const PeriodSummary({
    required this.period,
    required this.complete,
    required this.counts,
    this.finished = const [],
    this.milestones = const [],
    this.goals = const [],
    this.decisions = const [],
    this.checks = const [],
    this.metrics = const [],
    this.resolved = const [],
    this.projects = const [],
    this.months = const {},
  });
  final String period;

  /// 期間が終わっているか（今月・今年のまとめはfalse）。
  final bool complete;
  final PeriodCounts counts;
  final List<PeriodRow> finished, milestones, goals, decisions, checks;
  final List<PeriodMetric> metrics;

  /// 片付けた項目（先に読むものを先に、続けて日付の古い順。本体の上限まで。件数は[PeriodCounts.resolved]）。
  final List<PeriodRow> resolved;

  /// プロジェクトごとの件数（多い順。プロジェクト未定を含む）。
  final List<PeriodProject> projects;

  /// 年のとき、月（YYYY-MM）ごとの件数（12か月。記録のない月は0件）。
  final Map<String, PeriodCounts> months;

  bool get isEmpty =>
      counts.total == 0 &&
      finished.isEmpty &&
      milestones.isEmpty &&
      goals.isEmpty &&
      decisions.isEmpty &&
      checks.isEmpty &&
      metrics.isEmpty;

  /// 月のまとめのファイルを読む。[month]はファイル名の月。
  static PeriodSummary read(
    JsonRecord r,
    String month, {
    required int longProgressDays,
  }) {
    r.requireVersion(1);
    r.check('month', r.str('month') == month, 'ファイル名の月と違います');
    PeriodRow row(
      JsonRecord e,
      String text, {
      List<String> notes = const [],
      bool question = false,
      bool dropped = false,
      bool highlight = false,
    }) => PeriodRow(
      on: e.date('on'),
      text: e.str(text),
      projectId: e.optStr('project_id'),
      project: e.optStr('project'),
      resolutionId: e.optStr('resolution_id'),
      chosen: e.optStr('chosen'),
      redecidedOn: e.optDate('redecided_on'),
      notes: notes,
      question: question,
      dropped: dropped,
      highlight: highlight,
    );
    ({String on, num value}) point(JsonRecord e) {
      final value = e.raw['value'];
      return (on: e.date('on'), value: value is num ? value : e.fail('value'));
    }

    final resolved = [
      for (final e in r.records('resolved'))
        () {
          final days = e.optInt('progress_days', min: 0),
              long = days != null && days >= longProgressDays,
              reason = e.optStr('reason');
          return row(
            e,
            'text',
            notes: [
              if (long) '取りかかり中$days日',
              if (reason != null) '理由: $reason',
            ],
            question: e.str('section') == 'open',
            highlight: long || reason != null,
          );
        }(),
    ];
    return PeriodSummary(
      period: month,
      complete: r.boolean('complete'),
      counts: PeriodCounts.read(r.record('counts')),
      finished: [
        for (final e in r.records('finished'))
          row(e, 'project', notes: [?e.optStr('note')]),
      ],
      milestones: [
        for (final e in r.records('milestones'))
          row(e, 'title', notes: [?e.optStr('note')]),
      ],
      goals: [
        for (final e in r.records('goals'))
          row(
            e,
            'title',
            notes: [?e.optStr('note')],
            dropped:
                e.oneOf('outcome', const ['achieved', 'dropped']) == 'dropped',
          ),
      ],
      decisions: [
        for (final e in r.records('decisions'))
          row(
            e,
            'question',
            notes: [if (e.optStr('reason') case final reason?) '理由: $reason'],
          ),
      ],
      checks: [
        for (final e in r.records('checks'))
          row(
            e,
            'question',
            notes: [
              decisionCheckOutcomeLabels[e.oneOf('outcome', const [
                'good',
                'bad',
              ])]!,
              ?e.optStr('note'),
            ],
          ),
      ],
      metrics: [
        for (final e in r.records('metrics'))
          PeriodMetric(
            id: e.str('metric_id'),
            projectId: e.str('project_id'),
            project: e.str('project'),
            name: e.str('name'),
            unit: e.optStr('unit'),
            start: point(e.record('start')),
            end: point(e.record('end')),
          ),
      ],
      resolved: resolved,
      projects: [
        for (final e in r.records('projects'))
          (
            id: e.str('project_id'),
            title: e.str('project'),
            counts: PeriodCounts.read(e),
          ),
      ],
    );
  }

  /// 年のまとめ。月のまとめ（[months]は月→まとめ）を足し合わせる。[today]は年が終わったかを決めるのに使う。
  static PeriodSummary year(
    String year,
    Map<String, PeriodSummary> months,
    String today,
  ) {
    final rows = [
      for (var i = 1; i <= 12; i++)
        if ('$year-${'$i'.padLeft(2, '0')}' case final m)
          (month: m, summary: months[m]),
    ];
    final found = [
      for (final r in rows)
        ?r.summary,
    ];
    List<PeriodRow> all(List<PeriodRow> Function(PeriodSummary) of) => [
      for (final s in found) ...of(s),
    ];
    final projects = <String, PeriodProject>{},
        metrics = <String, PeriodMetric>{},
        // 終えたプロジェクトは、年のうちにもう一度終えたものを1つにまとめる（後のほうを示す）。
        finished = <String, PeriodRow>{};
    for (final s in found) {
      for (final p in s.projects) {
        final sum = projects[p.id];
        projects[p.id] = sum == null
            ? p
            : (id: sum.id, title: sum.title, counts: sum.counts + p.counts);
      }
      for (final m in s.metrics) {
        final first = metrics[m.id];
        metrics[m.id] = first == null
            ? m
            : PeriodMetric(
                id: m.id,
                projectId: m.projectId,
                project: m.project,
                name: m.name,
                unit: m.unit,
                start: first.start,
                end: m.end,
              );
      }
      for (final f in s.finished) {
        finished['${f.projectId}\n${f.project}'] = f;
      }
    }
    final resolved = all((s) => s.resolved);
    return PeriodSummary(
      period: year,
      complete: year.compareTo(today.substring(0, 4)) < 0,
      counts: found.fold(const PeriodCounts(), (sum, s) => sum + s.counts),
      finished: finished.values.toList()..sort((a, b) => a.on.compareTo(b.on)),
      milestones: all((s) => s.milestones),
      goals: all((s) => s.goals),
      decisions: all((s) => s.decisions),
      checks: all((s) => s.checks),
      metrics: metrics.values.toList()
        ..sort((a, b) {
          final c = a.projectId.compareTo(b.projectId);
          return c != 0 ? c : a.id.compareTo(b.id);
        }),
      resolved: [
        ...resolved.where((r) => r.highlight),
        ...resolved.where((r) => !r.highlight),
      ],
      projects: projects.values.toList()
        ..sort((a, b) {
          final c = b.counts.total.compareTo(a.counts.total);
          return c != 0 ? c : a.id.compareTo(b.id);
        }),
      months: {
        for (final r in rows)
          r.month: r.summary?.counts ?? const PeriodCounts(),
      },
    );
  }
}

/// 期間に残した本人のひとことの記録1件（[note]がnullなら、前のひとことを消した記録）。
typedef PeriodNote = ({String id, String period, String? note});

/// 記録1件を読む。[id]はファイル名の記録ID。
PeriodNote readPeriodNote(JsonRecord r, String id) {
  r.requireVersion(1);
  r.check('id', r.str('id') == id, 'ファイル名の記録IDと違います');
  final period = r.str('period', pattern: _period);
  return (id: id, period: period, note: r.optStr('note'));
}

/// その期間より前の、同じ種類（月なら月、年なら年）の期間に残した最後のひとこと（本体の`previousPeriodNote`と同じ）。
({String period, String note})? previousPeriodNote(
  Map<String, String> notes,
  String period,
) {
  String? before;
  for (final p in notes.keys) {
    if (p.length == period.length &&
        p.compareTo(period) < 0 &&
        (before == null || p.compareTo(before) > 0)) {
      before = p;
    }
  }
  return before == null ? null : (period: before, note: notes[before]!);
}

/// 整えたひとことが本体の検査を通るか。
bool validPeriodNote(Object? value, PeriodReviewLimits limits) =>
    validShortNote(value, limits.noteMaxChars, limits.noteMaxLines);

/// 本体の`period_review`を読む。形が違えばnull（対応前の本体と同じ扱い）。
PeriodReviewLimits? readPeriodReviewLimits(Object? value) => switch (value) {
  {
    'path': periodsPath,
    'note_max_chars': final int chars,
    'note_max_lines': final int lines,
    'long_progress_days': final int long,
    'month_entry_days': final int days,
    'year_entry': {'from': final String from, 'until': final String until},
  }
      when chars >= 1 &&
          lines >= 1 &&
          long >= 1 &&
          days >= 1 &&
          validScheduleDate('2024-$from') &&
          validScheduleDate('2024-$until') =>
    (
      noteMaxChars: chars,
      noteMaxLines: lines,
      longProgressDays: long,
      monthEntryDays: days,
      yearFrom: from,
      yearUntil: until,
    ),
  _ => null,
};
