import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart' show hubToday;
import '../../core/parser.dart' show clip, plainInline;
import '../../core/periods.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/tap.dart';
import '../parts.dart';
import 'columns.dart';
import 'day_page.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart' show nextDate;
import 'screen_head.dart';

/// 入口の1つ。[name]は鍵に付ける名前。
typedef _Place = ({String name, String label, int? count, VoidCallback open});

/// 「記録」の画面。書いたものを探す・AIに聞く・振り返るための入口と、最近のメモを並べる。
///
/// 入口の先（検索・この7日間・日付から振り返るなど）は、それぞれの画面のまま開く。
extension HubRecords on HubViewState {
  Widget recordsScreen(List<Widget> notices) {
    final look = HubLook.of(context), today = hubToday();
    return columns(
      at: 'recent',
      rows: const [],
      notices: notices,
      middle: (frame) {
        final memos = repo.recentMemos,
            waiting = memos.where((m) => m.shown.pending).length,
            nudges = frame.wide ? const <Widget>[] : _nudges(),
            back = frame.wide ? const <Widget>[] : _lookingBack(today);
        return [
          nextInset(screenHead('記録')),
          SizedBox(height: frame.wide ? 24 : 16),
          nextInset(_searchBox()),
          if (!frame.wide) ...[
            const SizedBox(height: 12),
            nextInset(
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final p in _places())
                    OutlinedButton(
                      key: Key('records-${p.name}'),
                      onPressed: p.open,
                      child: Text(
                        '${p.label}${p.count == null ? '' : ' ${p.count}'}',
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (nudges.isNotEmpty) screenPart('nudges', nudges, gap: 16),
          if (back.isNotEmpty) screenPart('back', back),
          screenPart('memos', [
            nextInset(
              HubSection(
                '最近のメモ',
                key: const Key('records-memos'),
                count: memos.isEmpty ? null : memos.length,
                note: waiting == 0 ? null : 'うち反映待ち$waiting件',
              ),
            ),
            SizedBox(height: look.touch ? 8 : 6),
            nextInset(
              memos.isEmpty
                  ? emptyText(context, 'まだ何も書いていません。書いたものは、ここに並びます。')
                  : recentList(memos.take(shown)),
            ),
            nextInset(moreButton(memos.length)),
          ]),
        ];
      },
      side: ({required roomy}) => sidePane(
        null,
        today: today,
        roomy: roomy,
        idleLabel: '聞く・振り返る',
        idle: () {
          final nudges = _nudges(), back = _lookingBack(today);
          Widget part(List<Widget> children) => FocusBlock(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          );
          return nextStack([
            part([
              nextInset(HubSection('聞く・振り返る', size: look.row)),
              const SizedBox(height: 2),
              for (final (i, p) in _places().indexed)
                HubLine(
                  p.label,
                  key: Key('records-${p.name}'),
                  note: p.count == null ? null : '${p.count}件',
                  ruled: i > 0,
                  onPressed: p.open,
                ),
            ]),
            if (nudges.isNotEmpty) part(nudges),
            if (back.isNotEmpty) part(back),
          ], gap: 28);
        },
      ),
    );
  }

  /// 検索の画面を開く欄。書くのは、開いた先の検索欄で行う。
  Widget _searchBox() {
    final look = HubLook.of(context);
    return Material(
      color: look.bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.r1),
        side: BorderSide(color: look.ring),
      ),
      child: HubTap(
        key: const Key('records-search'),
        radius: look.r1,
        label: '記録を探す',
        // 押したら、そのまま書き始められるようにする。
        onTap: () {
          widget.onNavigate('search');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.searchFocus?.requestFocus();
          });
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              children: [
                HubIcon(HubIcons.find, size: 18, color: look.sub),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    '記録を探す',
                    style: look.rowStyle.copyWith(color: look.sub),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 聞く・振り返るための入口。本体が対応していないものと、まだ使っていないものは出さない。
  List<_Place> _places() {
    final features = repo.intakeFeatures, basket = c.basket.ids.length;
    _Place to(String page, String label, [int? count]) => (
      name: page,
      label: label,
      count: count,
      open: () => widget.onNavigate(page),
    );
    return [
      if (features.ask || repo.asks.isNotEmpty) to('ask', 'AIに聞く'),
      to('digest', 'この7日間'),
      to('days', '日付から振り返る'),
      to('people', '人'),
      to('ideas', 'アイデア', repo.ideas.isEmpty ? null : repo.ideas.length),
      if (features.research || repo.researches.isNotEmpty)
        to('research', '調べてまとめる'),
      if (basket > 0) to('basket', '文脈かご', basket),
      // 左の並びの下に反映の様子がいつも出ている広い画面と違い、狭い画面では、示すことがないと入口がなくなる。
      if (!wideWindow) to('intake', '送ったものの一覧'),
    ];
  }

  /// 今だけ出す入口。間隔を過ぎた（または途中の）週次レビューと、月替わり・年末年始の、終わった期間のふりかえり。
  List<Widget> _nudges() {
    final weekly = repo.weeklyReview,
        today = hubToday(),
        started = c.weeklyProgress != null,
        days = weekly?.daysSinceReview(today);
    final lines = <({Key key, String title, String below, VoidCallback open})>[
      if (weekly != null && (started || weekly.due(today)))
        (
          key: const Key('records-weekly'),
          title: started ? '週次レビューの続き' : '週次レビュー',
          below: days == null ? 'まだ見直した記録がありません' : '前回から$days日',
          open: () => widget.onNavigate('weekly'),
        ),
      for (final s in repo.periodEntrySummaries())
        (
          key: Key('records-period-${s.period}'),
          title: '${periodLabel(s.period)}をふりかえる',
          below: s.counts.text,
          open: () {
            final year = isYearPeriod(s.period);
            showDaySpan(
              year ? DaySpan.year : DaySpan.month,
              month: year ? '${s.period}-12' : s.period,
            );
            widget.onNavigate('days');
          },
        ),
    ];
    return [
      for (final (i, line) in lines.indexed)
        HubLine(
          line.title,
          key: line.key,
          below: line.below,
          ruled: i > 0,
          onPressed: line.open,
        ),
    ];
  }

  /// 前の今ごろ。1か月前・3か月前・半年前・1年前の同じ日に書いたもの。押すと、その日を開く。
  List<Widget> _lookingBack(String today) {
    final days = repo.lookingBack(today);
    if (days.isEmpty) return const [];
    return [
      nextInset(
        HubSection(
          '前の今ごろ',
          key: const Key('records-back'),
          size: wideWindow ? HubLook.of(context).row : null,
        ),
      ),
      const SizedBox(height: 2),
      for (final (i, d) in days.indexed)
        HubLine(
          d.label,
          key: Key('records-back-${d.date}'),
          note: '${nextDate(d.date, today, weekday: false)}・${d.total}件',
          below: d.inputs.isEmpty
              ? null
              : clip(
                  plainInline(
                    d.inputs.first.latest.body
                        .replaceAll(RegExp(r'\s+'), ' ')
                        .trim(),
                  ),
                  60,
                ),
          ruled: i > 0,
          onPressed: () {
            pickDay(d.date);
            widget.onNavigate('days');
          },
        ),
    ];
  }
}
