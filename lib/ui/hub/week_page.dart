import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../../core/week_view.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../markdown_view.dart';
import '../save_checks.dart';
import 'columns.dart';
import 'flow_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'insights_section.dart';
import 'next_pane.dart';
import 'next_row.dart' show nextDate, nextWritten;
import 'project_pane.dart';
import 'record_nav.dart';
import 'record_pane.dart';
import 'record_rows.dart';
import 'records_page.dart';
import 'screen_head.dart';
import 'week_review.dart';
import 'week_table.dart';

/// 「この7日間」の画面。何を書いて何を片付けたかを上に並べ、続けて、これから続けるものとやめるものを見直す（週次レビュー）。
extension HubWeek on HubViewState {
  static const _text = 'week-digest';

  /// この7日間の動き。同じ記録と日付の間は、描き直しても数え直さない。
  WeekView get _week {
    final key = (repo, hubToday());
    if (weekSeen case (final at, final week)? when at == key) return week;
    final week = WeekView.of(book, today: key.$2);
    weekSeen = (key, week);
    return week;
  }

  Widget weekScreen(List<Widget> notices) {
    final now = DateTime.now(),
        week = _week,
        checks = weekChecks(now),
        id = nextPicked;
    return columns(
      at: 'digest',
      rows: [for (final e in week.closed) e.id, ...weekRows(checks)],
      notices: notices,
      middle: (frame) => [
        pageHead(
          'この7日間',
          wide: frame.wide,
          place: '記録',
          note: '${_date(week.days.first)} 〜 ${_date(week.days.last)}',
          noteKey: const Key('week-days'),
        ),
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: PhraseText(
              _lead(week, checks.next.count),
              key: const Key('week-lead'),
              style: HubLook.of(context).bodyStyle
                  .copyWith(fontSize: HubLook.of(context).large, height: 1.75),
            ),
          ),
        ),
        if (!week.isEmpty)
          screenPart('week-moves', [
            nextInset(const HubSection('プロジェクトの動き', key: Key('week-moves'))),
            const SizedBox(height: 10),
            weekTable(week),
          ]),
        if (week.closed.isNotEmpty || week.rounds > 0) _closed(week, frame),
        if (repo.insights != null)
          if (insightList() case final parts when parts.isNotEmpty)
            screenPart('week-insights', [
              nextInset(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: parts,
                ),
              ),
            ]),
        ?weekReview(checks, frame),
        ?_digest(),
        ?flowPart(),
      ],
      side: ({required roomy}) => sidePane(
        id == null || recordPaneName(id) ? null : nextPickedRow(),
        today: checks.today,
        roomy: roomy,
        idleLabel: '日付・ふりかえり・人',
        idle: () => nextStack(recordNav(), gap: 28),
      ),
    );
  }

  static String _date(String day) =>
      '${int.parse(day.substring(5, 7))}/${int.parse(day.substring(8))}';

  /// 書いた数と片付けた数、残っている数の1文。[left]は、残っている次の一手の件数。
  static String _lead(WeekView week, int left) => [
    if (week.isEmpty)
      'この7日間の記録は、まだありません。'
    else if (week.memos > 0 && week.done > 0)
      'メモを${week.memos}件書いて、${week.done}件片付けました。'
    else if (week.memos > 0)
      'メモを${week.memos}件書きました。'
    else if (week.done > 0)
      '${week.done}件片付けました。',
    left > 0 ? '次の一手は、あと$left件です。' : '次の一手は、残っていません。',
  ].join();

  // ---- 片付けたこと ----

  /// 片付けたことと、決めたこと（新しい順）。
  Widget _closed(WeekView week, ColumnFrame frame) =>
      screenPart('week-closed', [
        nextInset(
          HubSection(
            '片付けたこと',
            key: const Key('week-closed'),
            count: week.closed.isEmpty ? null : week.closed.length,
          ),
        ),
        ...cutList(
          'week-closed',
          '片付けたこと',
          week.closed,
          limit: 5,
          indent: true,
          (e, _) => _closedLine(e, frame),
        ),
        if (week.rounds > 0)
          nextInset(
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: PhraseText(
                week.closed.isEmpty
                    ? '繰り返しの回を${week.rounds}回分進めました。'
                    : 'ほかに、繰り返しの回を${week.rounds}回分進めました。',
                key: const Key('week-rounds'),
                style: HubLook.of(context).noteStyle,
              ),
            ),
          ),
      ]);

  Widget _closedLine(RecordEntry e, ColumnFrame frame) {
    final look = HubLook.of(context),
        decided = e.kind == RecordKind.decided,
        scope = e.done?.scope,
        place = scope == null || scope == unassignedScope
            ? 'プロジェクト未定'
            : repo.dayPlaceTitle(scope),
        when = nextDate(e.day!, hubToday(), weekday: false);
    return HubRow(
      key: Key('week-closed-${e.id}'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(
          child: decided
              ? const DiamondMark(DiamondState.sent)
              : const RingMark(RingState.sent),
        ),
      ),
      text: e.text,
      lines: 2,
      note: e.question,
      project: place,
      when: when,
      shape: frame.shape,
      selected: frame.wide && nextPicked == e.id,
      focusNode: nextLine(e.id),
      semanticLabel: [e.text, ?e.question, place, when].join('、'),
      onTap: () => openEntry(e, wide: frame.wide),
    );
  }

  // ---- 本体がまとめた文章 ----

  /// Mac miniの本体が作った、ふりかえりの文章（REVIEW.md）。上に並べたものと重なるので、畳んでおく。
  Widget? _digest() {
    final digest = repo.digestDocument;
    if (digest == null) return null;
    final look = HubLook.of(context),
        days = digest.periodDays ?? 7,
        at = digest.generatedAt,
        open = nextOpened.contains(_text);
    return Padding(
      key: const ValueKey('part-$_text'),
      padding: EdgeInsets.only(top: look.touch ? 28 : 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusBlock(
            child: HubFold(
              'Mac miniがまとめた文章',
              tapKey: const Key(_text),
              focusNode: nextLine(_text),
              note: [
                if (days != 7) '$days日分',
                if (at != null) nextWritten(hubToday(at), hubToday()),
              ].join('・'),
              open: open,
              onChanged: (open) => refresh(
                () => open ? nextOpened.add(_text) : nextOpened.remove(_text),
              ),
            ),
          ),
          if (open)
            Padding(
              padding: EdgeInsets.fromLTRB(
                HubRow.textInset(look),
                4,
                HubRow.overhang(look),
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final warning in digest.warnings)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: NoticeBox(warning),
                    ),
                  SafeMarkdown(
                    key: const Key('digest-body'),
                    text: digest.body,
                    sourcePath: 'REVIEW.md',
                    controller: c,
                    onRecord: this.open,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
