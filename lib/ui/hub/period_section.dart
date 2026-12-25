import 'package:flutter/material.dart';

import '../../core/parser.dart' show clip;
import '../../core/periods.dart';
import '../../core/repository.dart';
import '../dialogs/period_note_dialog.dart';
import '../parts.dart';
import 'day_page.dart';
import 'flow_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// 月と年のふりかえり（「日付から振り返る」の「月」「年」）と、ホームの入口。
/// 月ごとのまとめは本体が記録からモデルを使わずに作る。アプリは並べるだけで、書くのは本人のひとことだけ。
extension HubPeriods on HubViewState {
  /// 片付けた項目がこの件数以下なら、残りを隠さずに全部並べる。
  static const _allItems = 10;

  /// 月（YYYY-MM）か年（YYYY）のまとめ。前に残したひとことを先頭に、今回のひとことを最後に置く。
  List<Widget> periodView(String period, String today) {
    final s = repo.periodSummary(period),
        previous = previousPeriodNote(repo.periodNotes, period),
        year = isYearPeriod(period),
        future = period.compareTo(today.substring(0, period.length)) > 0;
    return [
      if (year) _yearCard(s, today),
      if (year) const SizedBox(height: 16),
      Text(
        '${periodLabel(period)}${s.complete || future ? '' : '（途中）'}',
        key: const Key('period-title'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      if (previous != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Card(
            child: ListTile(
              key: const Key('period-previous-note'),
              leading: const Icon(Icons.format_quote_outlined),
              title: Text(previous.note),
              subtitle: Text('${periodLabel(previous.period)}のひとこと'),
              onTap: () => showDaySpan(
                daySpan,
                month: year ? '${previous.period}-12' : previous.period,
              ),
            ),
          ),
        ),
      if (s.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            future ? 'まだ始まっていません。' : 'この期間の記録はありません。',
            key: const Key('period-empty'),
            style: noteStyle(context),
          ),
        )
      else ...[
        Text(s.counts.text, key: const Key('period-counts')),
        const SizedBox(height: 12),
        ..._rows('finished', '終えたプロジェクト', s.finished, project: false),
        ..._rows('milestones', '越えた節目', s.milestones),
        ..._rows('goals', '閉じた目標', s.goals),
        ..._rows('decisions', '決めたこと', s.decisions),
        ..._rows('checks', '答え合わせ', s.checks),
        ..._metrics(s),
        ..._resolved(s),
        ..._projects(s),
      ],
      if (!future) ..._note(period),
    ];
  }

  /// 年の移動と、12か月の件数の棒グラフ。月を押すと、その月を読む。
  Widget _yearCard(PeriodSummary s, String today) {
    final year = s.period;
    void shift(int delta) => showDaySpan(
      DaySpan.year,
      month: '${shiftPeriod(year, delta)}-01',
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  key: const Key('period-year-previous'),
                  tooltip: '前の年',
                  onPressed: () => shift(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    '$year年',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                IconButton(
                  key: const Key('period-year-next'),
                  tooltip: '次の年',
                  onPressed: year.compareTo(today.substring(0, 4)) >= 0
                      ? null
                      : () => shift(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 4),
            PairBarChart(
              key: const Key('period-year-chart'),
              first: 'メモ',
              second: '片付けた項目',
              bars: [
                for (final e in s.months.entries)
                  (
                    key: Key('period-month-${e.key}'),
                    label: '${int.parse(e.key.substring(5))}月',
                    line:
                        '${int.parse(e.key.substring(5))}月: ${e.value.total == 0 ? '記録なし' : e.value.text}',
                    first: e.value.inputs,
                    second: e.value.resolved,
                    onTap: () => showDaySpan(DaySpan.month, month: e.key),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text('月を押すと、その月を読みます。', style: noteStyle(context)),
          ],
        ),
      ),
    );
  }

  Widget _row(String key, PeriodRow r, {bool project = true}) => ListTile(
    key: Key(key),
    title: Text(clip(r.text, 200)),
    subtitle: Text(
      [
        r.on,
        if (project && r.project != null) r.project!,
        if (r.detail != null) r.detail!.replaceAll('\n', ' / '),
      ].join(' · '),
    ),
    // その日のほかの記録は、日の画面で読む。
    onTap: () => pickDay(r.on),
  );

  List<Widget> _rows(
    String key,
    String heading,
    List<PeriodRow> rows, {
    bool project = true,
  }) => rows.isEmpty
      ? const []
      : [
          sectionHeading('$heading（${rows.length}件）', key: Key('period-$key')),
          groupCard([
            for (final (i, r) in rows.indexed)
              _row('period-$key-$i', r, project: project),
          ]),
          const SizedBox(height: 12),
        ];

  List<Widget> _metrics(PeriodSummary s) => s.metrics.isEmpty
      ? const []
      : [
          sectionHeading(
            '数字の始めと終わり（${s.metrics.length}件）',
            key: const Key('period-metrics'),
          ),
          groupCard([
            for (final m in s.metrics)
              ListTile(
                key: Key('period-metric-${m.id}'),
                title: Text('${m.name}: ${m.text}'),
                subtitle: Text(m.project),
                onTap: _projectTap(m.projectId),
              ),
          ]),
          const SizedBox(height: 12),
        ];

  /// 片付けた項目。多いときは、取りかかり中が長かったもの・決めた理由のあるものだけを先に見せ、残りは開いて読む。
  List<Widget> _resolved(PeriodSummary s) {
    final total = s.counts.resolved;
    if (total == 0) return const [];
    final first = s.resolved.length <= _allItems
            ? s.resolved
            : s.resolved.where((r) => r.highlight).toList(),
        shown = periodItemsShown ? s.resolved : first,
        rest = s.resolved.length - first.length,
        missing = total - s.resolved.length;
    return [
      sectionHeading(
        '片付けた項目（$total件）',
        key: const Key('period-resolved'),
        note: rest == 0 ? null : '長く取りかかっていたものと、決めた理由のあるものを先に並べています。',
      ),
      if (shown.isNotEmpty)
        groupCard([
          for (final (i, r) in shown.indexed) _row('period-resolved-$i', r),
        ]),
      if (rest > 0)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('period-resolved-more'),
            onPressed: () => refresh(() => periodItemsShown = !periodItemsShown),
            child: Text(
              periodItemsShown
                  ? '残りを閉じる'
                  : '${first.isEmpty ? '' : 'ほか'}$rest件を表示',
            ),
          ),
        ),
      if (missing > 0 && (periodItemsShown || rest == 0))
        fieldNote(context, '多い月は、本体が並べる件数の上限まで示しています（ほか$missing件）。日ごとの画面で読めます。'),
      const SizedBox(height: 12),
    ];
  }

  List<Widget> _projects(PeriodSummary s) => s.projects.isEmpty
      ? const []
      : [
          sectionHeading('プロジェクトごと', key: const Key('period-projects')),
          groupCard([
            for (final p in s.projects)
              ListTile(
                key: Key('period-project-${p.id}'),
                title: Text(p.title),
                subtitle: Text(p.counts.text),
                onTap: _projectTap(p.id),
              ),
          ]),
          const SizedBox(height: 12),
        ];

  VoidCallback? _projectTap(String id) {
    final target = repo.resolveProject(id);
    return repo.projects[target] == null
        ? null
        : () => widget.onNavigate('project:$target');
  }

  /// この期間の本人のひとこと。次の月・年を開くと、先頭に出る。
  List<Widget> _note(String period) {
    final note = repo.periodNotes[period],
        waiting = repo.periodNoteRequestIdFor(period) != null;
    return [
      sectionHeading(
        'ひとこと',
        key: const Key('period-note'),
        note: '次の${isYearPeriod(period) ? '年' : '月'}のふりかえりを開くと、先頭に出ます。AIの整理には使いません。',
      ),
      if (note != null)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(note, key: const Key('period-note-text')),
          ),
        ),
      if (waiting) fieldNote(context, 'ひとことを保存済み（反映待ち）です。'),
      if (!waiting)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('period-note-edit'),
            onPressed: c.saving || c.loading
                ? null
                : () => editPeriodNote(context, c, period),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(note == null ? 'ひとことを書く' : 'ひとことを書き直す'),
          ),
        ),
    ];
  }

  /// ホームの入口。月替わりの最初の数日（前の月）と年末年始（その年）だけ、記録のある期間を1行ずつ出す。
  List<Widget> periodHome() {
    final entries = repo.periodEntrySummaries();
    if (entries.isEmpty) return const [];
    return [
      groupCard([
        for (final s in entries)
          ListTile(
            key: Key('home-period-${s.period}'),
            leading: const Icon(Icons.calendar_month_outlined),
            title: Text('${periodLabel(s.period)}をふりかえる'),
            subtitle: Text(s.counts.text),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final year = isYearPeriod(s.period);
              showDaySpan(
                year ? DaySpan.year : DaySpan.month,
                month: year ? '${s.period}-12' : s.period,
              );
              widget.onNavigate('days');
            },
          ),
      ]),
      const SizedBox(height: 12),
    ];
  }
}
