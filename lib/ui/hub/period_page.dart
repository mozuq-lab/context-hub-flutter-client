import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/period_view.dart';
import '../../core/periods.dart';
import '../../core/repository.dart';
import '../dialogs/period_note_dialog.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../send_written.dart';
import 'columns.dart';
import 'flow_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'project_pane.dart';
import 'record_nav.dart';
import 'records_page.dart';
import 'screen_head.dart';
import 'session.dart';

/// 「月と年のふりかえり」の画面。その月・その年に終えたことと決めたことを読み返し、本人がひとことを残す。
///
/// 月ごとのまとめは、本体が記録からモデルを使わずに作る（`90_system/periods/`）。アプリは並べるだけで、書くのは本人のひとことだけ。
extension HubPeriods on HubViewState {
  /// はじめに並べる、片付けたことの数と、ほかのもの（決めたことなど）の数。
  static const _done = 10, _few = 5;

  /// [to]（「2026-12」か「2026」）をふりかえる。[from]は、年の棒から月へ進むときの、その年。
  void showPeriod(String to, {String? from}) {
    if (widget.page != 'days') {
      widget.shell.open('days', HubPlace(period: to));
      return;
    }
    refresh(() {
      if (!isYearPeriod(period)) periodMonth = period;
      period = to;
      fromYear = from;
      // カレンダーも、読んでいる月に合わせる。
      dayMonth = null;
      nextOpened.removeWhere((name) => name.startsWith('period-'));
    });
    scrollMiddle(0);
  }

  /// 並べるもの。同じ記録と期間の間は、描き直しても数え直さない。
  PeriodView get _view {
    final key = (repo, period, hubToday());
    if (periodSeen case (final at, final view)? when at == key) return view;
    final view = PeriodView.of(book, repo.periodSummary(period));
    periodSeen = (key, view);
    return view;
  }

  Widget periodScreen(List<Widget> notices) {
    final view = _view,
        s = view.summary,
        year = isYearPeriod(period),
        name = year ? '年' : '月',
        future = period.compareTo(hubToday().substring(0, period.length)) > 0,
        supported = repo.intakeFeatures.periods,
        before = previousPeriodNote(repo.shownPeriodNotes, period);
    return columns(
      at: 'days',
      rows: [
        for (final line in view.decisions) line.id,
        for (final line in view.checks) line.id,
        for (final line in view.done.take(listLimit('period-done', _done)))
          line.id,
      ],
      notices: notices,
      middle: (frame) {
        final look = HubLook.of(context);
        return [
          pageHead(
            periodLabel(period),
            wide: frame.wide,
            place: '記録',
            titleKey: const Key('period-title'),
            note: supported && !s.complete && !future ? '途中' : null,
            noteKey: const Key('period-open'),
            actions: !supported
                ? null
                : (room) => (
                    width: 2 * (look.touch ? 48 : look.iconBox),
                    children: _steps(name),
                  ),
          ),
          if (!supported)
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: PhraseText(
                  'Mac miniの本体が、まだ月と年のふりかえりに対応していません。本体を更新すると使えます。',
                  key: const Key('period-unsupported'),
                  style: look.bodyStyle,
                ),
              ),
            )
          else ...[
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: HubSegments<bool>(
                    key: const Key('day-span'),
                    name: 'day-span',
                    label: 'ふりかえる長さ',
                    expand: !frame.wide,
                    values: const [(false, '月'), (true, '年')],
                    selected: year,
                    onChanged: (to) {
                      if (to != year) showPeriod(_other());
                    },
                  ),
                ),
              ),
            ),
            if (before != null) _fromBefore(before),
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 18),
                child: PhraseText(
                  future
                      ? 'まだ始まっていません。'
                      : s.isEmpty
                      ? 'この$nameの記録は${s.complete ? 'ありません' : '、まだありません'}。'
                      : _lead(s.counts),
                  key: Key(s.isEmpty ? 'period-empty' : 'period-counts'),
                  style: look.bodyStyle.copyWith(
                    fontSize: look.large,
                    height: 1.75,
                  ),
                ),
              ),
            ),
            if (!future && s.counts.inputs > 0)
              nextInset(
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: PhraseText(
                    '書いた数には、足したやることと、AIの作業の記録も入っています。',
                    key: const Key('period-counts-note'),
                    style: look.noteStyle,
                  ),
                ),
              ),
            if (!s.isEmpty) ...[
              if (year) _months(s, frame),
              if (view.marks.isNotEmpty) _marks(view, frame),
              if (view.decisions.isNotEmpty)
                _lines('decisions', '決めたこと', view.decisions, frame),
              if (view.checks.isNotEmpty)
                _lines('checks', '答え合わせ', view.checks, frame),
              if (s.metrics.isNotEmpty) _metrics(s),
              if (view.doneCount > 0) _finished(view, frame),
              if (s.projects.isNotEmpty) _projects(s),
            ],
            if (!future) _note(name),
          ],
        ];
      },
      side: recordSide,
    );
  }

  /// 書いた数と片付けた数の1文。
  static String _lead(PeriodCounts n) => [
    if (n.inputs > 0 && n.resolved > 0)
      '${n.inputs}件書いて、${n.resolved}件片付けました。'
    else if (n.inputs > 0)
      '${n.inputs}件書きました。'
    else if (n.resolved > 0)
      '${n.resolved}件片付けました。',
    if (n.occurrences > 0)
      '${n.inputs + n.resolved > 0 ? 'ほかに、' : ''}繰り返しの回を${n.occurrences}回分進めました。',
  ].join();

  // ---- 期間を移る ----

  /// 前と次の期間へ移る操作。前は記録のある月まで、次は今月・今年まで。
  List<Widget> _steps(String name) {
    final now = hubToday(),
        first = [
          now,
          ?repo.dayDates.firstOrNull,
          ?repo.periodMonths.firstOrNull,
        ].reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    bool within(String to) =>
        to.compareTo(first.substring(0, to.length)) >= 0 &&
        to.compareTo(now.substring(0, to.length)) <= 0;
    Widget step(String key, String label, HubIcons icon, int by) {
      final to = shiftPeriod(period, by), from = fromYear;
      return IconButton(
        key: Key(key),
        tooltip: '$labelの$name',
        onPressed: within(to)
            ? () => showPeriod(
                to,
                // 年から進んできた月の中を移っている間は、「戻る」で、その年へ戻れるままにする。
                from: from != null && to.startsWith(from) ? from : null,
              )
            : null,
        icon: HubIcon(icon, size: 18),
      );
    }

    return [
      step('period-previous', '前', HubIcons.back, -1),
      step('period-next', '次', HubIcons.forward, 1),
    ];
  }

  /// 月から年へ、年から月へ切り替えたときに読む期間。月は、前に読んでいた月がその年にあればそこへ、なければ今月か、その年の12月。
  String _other() {
    if (!isYearPeriod(period)) return period.substring(0, 4);
    final now = hubToday().substring(0, 7), last = periodMonth;
    return last != null && last.startsWith(period)
        ? last
        : now.startsWith(period)
        ? now
        : '$period-12';
  }

  /// 前の月・年の自分が残したひとこと。
  Widget _fromBefore(({String period, String note}) before) {
    final look = HubLook.of(context),
        long = before.note.contains('\n') || before.note.length > 26,
        from = isYearPeriod(period) || !before.period.startsWith(_year(period))
            ? periodLabel(before.period)
            : '${int.parse(before.period.substring(5))}月';
    return nextInset(
      Padding(
        key: const Key('period-before'),
        padding: const EdgeInsets.only(top: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              before.note,
              key: const Key('period-before-text'),
              style: look
                  .ownStyle(long ? look.large : look.title)
                  .copyWith(height: 1.65),
            ),
            HubLink(
              '$fromの自分から',
              key: const Key('period-before-note'),
              size: look.small,
              color: look.sub,
              semanticLabel:
                  '$fromの自分から（その${isYearPeriod(period) ? '年' : '月'}を開く）',
              onPressed: () => showPeriod(before.period),
            ),
          ],
        ),
      ),
    );
  }

  static String _year(String date) => date.substring(0, 4);

  /// 年の、月ごとの件数の棒。棒を押すと、その月を読む。狭い画面では、12か月の名前が触れ合わないよう、数字だけを添える。
  Widget _months(PeriodSummary s, ColumnFrame frame) {
    final now = hubToday().substring(0, 7);
    return screenPart('period-months', [
      nextInset(const HubSection('月ごと', note: '棒を押すと、その月を読みます。')),
      const SizedBox(height: 10),
      nextInset(
        PairBarChart(
          key: const Key('period-year-chart'),
          first: '書いたもの',
          second: '片付けたこと',
          bars: [
            for (final MapEntry(key: month, value: counts) in s.months.entries)
              (
                key: Key('period-month-$month'),
                label:
                    '${int.parse(month.substring(5))}${frame.wide ? '月' : ''}',
                line:
                    '${int.parse(month.substring(5))}月: ${counts.total == 0 ? '記録なし' : counts.text}',
                first: counts.inputs,
                second: counts.resolved,
                onTap: month.compareTo(now) > 0
                    ? null
                    : () => showPeriod(month, from: period),
              ),
          ],
        ),
      ),
    ]);
  }

  // ---- 並べるもの ----

  /// 「12/5」。読んでいる年と違うときだけ、年を付ける。
  String _on(String day) => day.startsWith(_year(period))
      ? shortDay(day)
      : '${_year(day)}/${shortDay(day)}';

  /// 置き場の名前。プロジェクトを持たない行ではnull。
  String? _place(String? id, String? title) => id == null
      ? null
      : id == unassignedScope
      ? 'プロジェクト未定'
      : repo.projects[repo.resolveProject(id)]?.title ?? title;

  VoidCallback? _openProject(String? id) {
    final target = id == null ? null : repo.resolveProject(id);
    return repo.projects[target] == null
        ? null
        : () => widget.onNavigate('project:$target');
  }

  Widget _mark(Widget mark) => SizedBox.fromSize(
    size: HubLook.of(context).ringBox,
    child: Center(child: mark),
  );

  /// 節の見出し。
  Widget _head(String name, String title, {int? count, String? note}) =>
      nextInset(
        HubSection(title, key: Key('period-$name'), count: count, note: note),
      );

  /// 終えたプロジェクト・越えた節目・閉じた目標。
  Widget _marks(PeriodView view, ColumnFrame frame) {
    const name = 'period-marks';
    return screenPart(name, [
      _head('marks', '終えたこと・越えた節目', count: view.marks.length),
      ...cutList(name, '終えたこと・越えた節目', view.marks, limit: _few, indent: true, (
        m,
        i,
      ) {
        final r = m.row,
            project = m.kind == PeriodMark.milestone
                ? _place(r.projectId, r.project)
                : null,
            note = [m.kind.label, for (final n in r.notes) _short(n)].join('・');
        return HubRow(
          key: Key('$name-$i'),
          mark: _mark(
            RingMark(
              m.kind == PeriodMark.dropped ? RingState.resting : RingState.sent,
            ),
          ),
          text: m.kind == PeriodMark.finished
              ? _place(r.projectId, r.project)!
              : r.text,
          // 押しても中身の欄は出ないので、ここで読めるように、ほかの行より長く出す。
          lines: 4,
          note: note,
          project: project,
          when: _on(r.on),
          shape: frame.shape,
          semanticLabel: [r.text, note, ?project, _on(r.on)].join('、'),
          onTap: _openProject(r.projectId),
        );
      }),
    ]);
  }

  /// 決めたことか、答え合わせ。
  Widget _lines(
    String name,
    String title,
    List<PeriodLine> lines,
    ColumnFrame frame,
  ) => screenPart('period-$name', [
    _head(name, title, count: lines.length),
    ...cutList(
      'period-$name',
      title,
      lines,
      limit: _few,
      indent: true,
      (line, _) => _line(line, frame),
    ),
  ]);

  static String _short(String text) => clip(text.replaceAll('\n', ' / '), 160);

  /// 決めたこと・答え合わせ・片付けたことの1行。押すと、右の欄に中身を出す（記録が見つからなければ、その日を開く）。
  Widget _line(PeriodLine line, ColumnFrame frame) {
    final r = line.row,
        entry = line.entry,
        chosen = r.chosen,
        text = _short(chosen ?? r.text),
        notes = [
          for (final n in r.notes) _short(n),
          if (r.redecidedOn case final on?) '${_on(on)}に決め直した',
        ].join('・'),
        note = [
          if (chosen != null) _short(r.text),
          if (notes.isNotEmpty) notes,
        ].join('\n'),
        place = _place(r.projectId, r.project),
        when = _on(r.on);
    return HubRow(
      key: Key('period-line-${line.id}'),
      mark: _mark(
        r.question || r.resolutionId != null
            ? const DiamondMark(DiamondState.sent)
            : const RingMark(RingState.sent),
      ),
      text: text,
      lines: 2,
      note: note.isEmpty ? null : note,
      project: place,
      when: when,
      shape: frame.shape,
      selected: frame.wide && entry != null && nextPicked == entry.id,
      focusNode: nextLine(line.id),
      semanticLabel: [
        text,
        if (note.isNotEmpty) note.replaceAll('\n', '、'),
        ?place,
        when,
      ].join('、'),
      onTap: entry == null ? () => findDay(r.on) : () => openRecord(entry.id),
    );
  }

  /// 追っている数字の、始めと終わり。
  Widget _metrics(PeriodSummary s) => screenPart('period-metrics', [
    _head('metrics', '数字の始めと終わり'),
    ...cutList(
      'period-metrics',
      '数字の始めと終わり',
      s.metrics,
      limit: _few,
      (m, i) => HubLine(
        m.name,
        key: Key('period-metric-${m.id}'),
        note: m.change,
        below: [
          ?_place(m.projectId, m.project),
          '${_on(m.start.on)} 〜 ${_on(m.end.on)}',
        ].join('・'),
        ruled: i > 0,
        onPressed: _openProject(m.projectId),
      ),
    ),
  ]);

  /// 片付けたこと。多いときは、取りかかり中が長かったもの・決めた理由のあるものを先に見せ、残りは開いて読む。
  Widget _finished(PeriodView view, ColumnFrame frame) {
    const name = 'period-done';
    final look = HubLook.of(context),
        lines = view.done,
        shown = listLimit(name, _done),
            // 残りが1件だけなら、畳まずに出す。
            all =
            lines.length <= shown + 1,
        beyond = view.beyond,
        title = view.alsoDecided ? 'ほかに片付けたこと' : '片付けたこと';
    return screenPart(name, [
      _head('done', title, count: view.doneCount),
      if (!all && lines.first.row.highlight)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 6),
            child: PhraseText(
              '長く取りかかっていたものと、理由を残したものから並べています。',
              key: const Key('period-done-note'),
              style: look.noteStyle,
            ),
          ),
        ),
      for (final line in all ? lines : lines.take(shown)) _line(line, frame),
      if (!all)
        ?moreLine(
          name,
          lines.length,
          (i) => lines[i].id,
          key: const Key('period-done-more'),
          title: '$titleの、',
          first: _done,
        )
      else if (beyond > 0)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PhraseText(
              'ほかの$beyond件は、カレンダーの日ごとの記録で読めます。',
              key: const Key('period-done-beyond'),
              style: look.noteStyle,
            ),
          ),
        ),
    ]);
  }

  /// プロジェクトごとの件数。
  Widget _projects(PeriodSummary s) => screenPart('period-projects', [
    _head('projects', 'プロジェクトの動き'),
    ...cutList(
      'period-projects',
      'プロジェクトの動き',
      s.projects,
      limit: _done,
      (p, i) => HubLine(
        _place(p.id, p.title)!,
        key: Key('period-project-${p.id}'),
        note: p.counts.text,
        ruled: i > 0,
        onPressed: _openProject(p.id),
      ),
    ),
  ]);

  // ---- ひとこと ----

  /// この期間の、本人のひとこと。次の月・年を開くと、いちばん上に出る。
  Widget _note(String name) {
    final look = HubLook.of(context),
        waiting = repo.pendingPeriodNotes[period],
        note = repo.shownPeriodNotes[period],
        vault = c.location?.identity,
        at = period;
    return screenPart('period-note', [
      _head('note', 'ひとこと'),
      nextInset(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (note != null)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 4),
                child: SelectableText(
                  note,
                  key: const Key('period-note-text'),
                  style: look.ownStyle(look.large),
                ),
              ),
            PhraseText(
              note == null
                  ? 'どんな$nameだったかを書いておくと、次の$nameのふりかえりの、いちばん上に出ます。AIの読み取りには使いません。'
                  : '次の$nameのふりかえりの、いちばん上に出ます。',
              style: look.noteStyle,
            ),
            const SizedBox(height: 6),
            if (waiting == null)
              HubLink(
                note == null ? 'ひとことを書く' : '書き直す',
                key: const Key('period-note-edit'),
                semanticLabel: note == null
                    ? null
                    : '書き直す（${periodLabel(period)}のひとこと）',
                onPressed: busy
                    ? null
                    : () => editPeriodNote(context, c, period),
              )
            else
              waitingLine(
                [
                  if (note == null) 'ひとことを消す依頼は、',
                  repo.requestReceived(waiting.requestId)
                      ? 'Mac miniが受け取りました。次の反映で載ります。'
                      : 'まだ反映されていません。',
                ].join(),
                key: const Key('period-note-waiting'),
                requestId: waiting.requestId,
                // 書いた文ごと消えるので、次に開いたときに戻す。
                undone: note == null
                    ? null
                    : () => keepUndone(c, vault, periodNoteName(at), (
                        seen: repo.periodNotes[at],
                        next: note,
                      )),
              ),
          ],
        ),
      ),
    ]);
  }
}
