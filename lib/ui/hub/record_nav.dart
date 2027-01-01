import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip, plainInline;
import '../../core/people.dart';
import '../../core/periods.dart';
import '../../core/repository.dart';
import '../../core/week_view.dart' show recordShade;
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/tap.dart';
import '../look/text_width.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart' show nextDate, nextWritten;
import 'people_page.dart';
import 'period_page.dart';
import 'project_pane.dart';
import 'record_ask.dart';
import 'record_pane.dart';
import 'records_page.dart';
import 'screen_head.dart' show monthDay, weekdayName;
import 'session.dart';

/// 「記録」で、何も選んでいないときに右の欄へ出すもの（日付・ふりかえり・人）の名前。狭い画面では、この名前で下から出る面を開く。
const recordNavPane = 'nav';

/// 「記録」の右の欄（狭い画面では下から出る面）の、日付・ふりかえり・人の入口。
extension HubRecordNav on HubViewState {
  static const _title = '日付・ふりかえり・人';

  /// 下から出る面に出すとき。題と「閉じる」を添える。
  PaneDetail recordNavDetail({FocusNode? close}) => (
    id: recordNavPane,
    label: _title,
    parts: [
      nextInset(
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(_title, style: HubLook.of(context).sectionStyle()),
              ),
            ),
            paneCloseButton(focus: close),
          ],
        ),
      ),
      nextStack(recordNav(), gap: 28),
    ],
  );

  /// 「記録」と、そこから開く画面の、右の欄。選んだものの中身か、何も選んでいなければ、日付・ふりかえり・人の入口を出す。
  Widget recordSide({required bool roomy}) {
    final id = nextPicked;
    return sidePane(
      id == null || recordPaneName(id) ? null : nextPickedRow(),
      today: hubToday(),
      roomy: roomy,
      idleLabel: _title,
      idle: () => nextStack(recordNav(), gap: 28),
    );
  }

  List<Widget> recordNav() {
    final today = hubToday();
    return [
      _calendar(today),
      _reviews(today),
      ?_lookingBack(today),
      _people(today),
      ?_asks(),
      ?_rest(),
    ];
  }

  // ---- カレンダー ----

  /// カレンダーに出している月（YYYY-MM）。
  String _shownMonth(String today) =>
      dayMonth ??
      switch (widget.page) {
        'days' when !isYearPeriod(period) => period,
        'days' when !today.startsWith(period) => '$period-12',
        _ => (find.day ?? today).substring(0, 7),
      };

  /// 月のカレンダー。記録の多い日ほど濃くし、押すと、その日の記録を並べる。月の名前を押すと、その月をふりかえる。
  Widget _calendar(String today) {
    final look = HubLook.of(context),
        month = _shownMonth(today),
        now = today.substring(0, 7),
        first = book.days.firstOrNull?.substring(0, 7) ?? now,
        counts = book.dayCounts(month),
        most = counts.values.fold(0, math.max),
        y = int.parse(month.substring(0, 4)),
        m = int.parse(month.substring(5)),
        blank = DateTime.utc(y, m).weekday - 1,
        days = DateTime.utc(y, m + 1, 0).day,
        weeks = ((blank + days) / 7).ceil(),
        name = '${month.startsWith(today.substring(0, 4)) ? '' : '$y年'}$m月';
    const gap = 4.0;
    void show(String? to) => refresh(() => dayMonth = to);
    Widget step(String key, String label, HubIcons icon, bool able, int by) =>
        IconButton(
          key: Key(key),
          tooltip: label,
          onPressed: able ? () => show(shiftPeriod(month, by)) : null,
          icon: HubIcon(icon, size: 17),
        );
    return FocusBlock(
      key: const ValueKey('part-calendar'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          nextInset(
            // 前の年の月は名前が長いので、文字が大きいときは「今月へ」を下に置く。
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    step(
                      'day-month-previous',
                      '前の月',
                      HubIcons.back,
                      month.compareTo(first) > 0,
                      -1,
                    ),
                    const SizedBox(width: 2),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        // ふりかえっている月の名前は、押しても変わらないので、ただの文字にする。
                        child:
                            repo.intakeFeatures.periods &&
                                !(widget.page == 'days' && month == period)
                            ? HubLink(
                                name,
                                key: const Key('day-month'),
                                size: look.row,
                                semanticLabel: '$nameをふりかえる',
                                onPressed: () =>
                                    leaveNext(() => showPeriod(month)),
                              )
                            : Text(
                                name,
                                key: const Key('day-month'),
                                style: look.sectionStyle(look.row),
                              ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    step(
                      'day-month-next',
                      '次の月',
                      HubIcons.forward,
                      month.compareTo(now) < 0,
                      1,
                    ),
                  ],
                ),
                if (month != now)
                  HubLink(
                    '今月へ',
                    key: const Key('day-today'),
                    size: look.small,
                    onPressed: () => show(now),
                  ),
              ],
            ),
          ),
          SizedBox(height: look.touch ? 6 : 4),
          nextInset(
            ExcludeSemantics(
              child: Row(
                children: [
                  for (final w in RepeatRule.weekdayNames)
                    Expanded(
                      child: Text(
                        w,
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        style: look.noteStyle,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          nextInset(
            LayoutBuilder(
              builder: (context, box) {
                final style = _dayStyle(context, (box.maxWidth - gap * 6) / 7);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var week = 0; week < weeks; week++)
                      Padding(
                        padding: EdgeInsets.only(top: week == 0 ? 0 : gap),
                        child: Row(
                          children: [
                            for (var i = 0; i < 7; i++) ...[
                              if (i > 0) const SizedBox(width: gap),
                              Expanded(
                                child: switch (week * 7 + i - blank + 1) {
                                  final d when d >= 1 && d <= days => _cell(
                                    '$month-${'$d'.padLeft(2, '0')}',
                                    counts,
                                    most,
                                    today,
                                    style,
                                  ),
                                  _ => const SizedBox.shrink(),
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// 日の数字の形。幅[cell]のますに2桁が収まらなければ、どの日も同じだけ小さくする（隣の日とつながって見えないように）。
  TextStyle _dayStyle(BuildContext context, double cell) {
    final look = HubLook.of(context),
        style = look.numberStyle.copyWith(
          fontSize: look.touch ? look.row : look.body,
          height: 1.2,
        ),
        widest = textWidth(
          context,
          '30',
          style.copyWith(fontWeight: FontWeight.w600),
        );
    return style.copyWith(
      fontSize: style.fontSize! * ((cell - 6) / widest).clamp(.1, 1),
    );
  }

  Widget _cell(
    String date,
    Map<String, int> counts,
    int most,
    String today,
    TextStyle style,
  ) {
    final look = HubLook.of(context),
        count = counts[date] ?? 0,
        now = date == today,
        on = find.day == date;
    // 記録の多さは3段。いちばん多い日を、いちばん濃くする。
    final fill = now
        ? look.btn
        : count == 0
        ? null
        : look.acc.withValues(
            alpha: const [0.0, .11, .21, .32][recordShade(count, most)],
          );
    // 文字を大きくしていれば、数字がはみ出さないよう、ますも高くする。
    final larger =
            MediaQuery.textScalerOf(context).scale(look.body) / look.body,
        height = (look.touch ? 46.0 : 38.0) * larger.clamp(1.0, 1.8);
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.r1),
        side: on ? BorderSide(color: look.acc, width: 1.5) : BorderSide.none,
      ),
      child: Padding(
        // 選んだ今日は、塗りと枠が重ならないように離す。
        padding: EdgeInsets.all(on && now ? 3.5 : 0),
        child: Material(
          color: fill ?? Colors.transparent,
          borderRadius: BorderRadius.circular(look.r1 - (on && now ? 3 : 0)),
          child: HubTap(
            key: Key('day-cell-$date'),
            radius: look.r1,
            selected: on,
            label: [
              '${monthDay(date)}（${weekdayName(date).substring(0, 1)}）',
              if (now) '今日',
              count == 0 ? '記録なし' : '記録$count件',
            ].join('、'),
            onTap: on
                ? () => leaveNext(clearFind)
                : count == 0
                ? null
                : () => leaveNext(() => findDay(date)),
            child: SizedBox(
              height: height - (on && now ? 7 : 0),
              child: Center(
                child: Text(
                  '${int.parse(date.substring(8))}',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: style.copyWith(
                    fontWeight: now ? FontWeight.w600 : null,
                    color: now
                        ? look.onBtn
                        : on
                        ? look.acc
                        : count == 0
                        ? look.mute
                        : look.ink,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---- ふりかえり ----

  /// この7日間と、今だけ出す入口（間隔を過ぎた・途中の週次レビューと、月替わり・年末年始の、終わった期間のふりかえり）。
  Widget _reviews(String today) {
    final weekly = repo.weeklyReview,
        started = c.weeklyProgress != null,
        days = weekly?.daysSinceReview(today),
        week = book.since(addScheduleDays(today, -6));
    final lines = <({Key key, String title, String below, VoidCallback open})>[
      (
        key: const Key('records-digest'),
        title: 'この7日間',
        below: 'メモ${week.memos}件・片付けた${week.done}件',
        open: () => widget.onNavigate('digest'),
      ),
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
          open: () => showPeriod(s.period),
        ),
    ];
    return asidePart('records-reviews', 'ふりかえり', [
      for (final (i, line) in lines.indexed)
        HubLine(
          line.title,
          key: line.key,
          below: line.below,
          ruled: i > 0,
          onPressed: () => leaveNext(line.open),
        ),
    ]);
  }

  /// 前の今ごろ。1か月前・3か月前・半年前・1年前の同じ日に書いたもの。押すと、その日を開く。
  Widget? _lookingBack(String today) {
    final days = repo.lookingBack(today);
    if (days.isEmpty) return null;
    return asidePart('records-back', '前の今ごろ', [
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
          onPressed: () => leaveNext(() => findDay(d.date)),
        ),
    ]);
  }

  // ---- 人 ----

  /// 登録した人。最後に出てきた日の新しい順に並べ、いちばん下で登録する。
  Widget _people(String today) {
    final look = HubLook.of(context),
        people = repo.orderedPeople,
        waiting = repo.pendingPersonAdds,
        supported = repo.intakeFeatures.people;
    final part = asidePart('records-people', '人', [
      if (people.isEmpty && waiting.isEmpty)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: PhraseText(
              supported
                  ? 'よく一緒に仕事をする人や、返事を待っている人を登録すると、その人が出てくるメモや、次に話すことをまとめて見返せます。'
                  : 'Mac miniの本体が、まだ人ごとの見返しに対応していません。本体を更新すると、人を登録できます。',
              key: Key(supported ? 'people-empty' : 'people-unsupported'),
              style: look.noteStyle,
            ),
          ),
        ),
      ...cutList(
        'people',
        '人',
        people,
        limit: 5,
        (person, i) => HubLine(
          person.name,
          key: Key('person-${person.id}'),
          note: _seen(person, today),
          below: _personNote(person),
          ruled: i > 0,
          onPressed: () =>
              leaveNext(() => widget.onNavigate('person:${person.id}')),
        ),
      ),
      for (final (i, pending) in waiting.indexed)
        HubLine(
          pending.name,
          key: Key('pending-person-${pending.personId}'),
          below: pending.state == 'accepted'
              ? 'Mac miniが受け取りました。次の反映で載ります。'
              : '登録の反映待ち',
          ruled: i > 0 || people.isNotEmpty,
          onPressed: null,
        ),
      if (supported)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: HubLink(
                '＋ 人を登録',
                key: const Key('person-add'),
                semanticLabel: '人を登録',
                onPressed: busy ? null : () => leaveNext(addPerson),
              ),
            ),
          ),
        ),
    ]);
    // 「人」を頼まれて開いたときは、見えるところまで送る。
    return KeepInView(active: nextReveal == 'people', child: part);
  }

  /// 最後に出てきた日。
  String? _seen(HubPerson person, String today) => person.lastSeen == null
      ? null
      : nextWritten(hubToday(person.lastSeen), today);

  /// その人と関わる、片付いていないこと。
  String? _personNote(HubPerson person) {
    final promised = repo.promisedItems(person.id).length,
        agenda = repo.agendaFor(person.id).length,
        parts = [
          if (promised > 0 && repo.intakeFeatures.promise) '頼まれていること$promised件',
          if (agenda > 0) '次に話すこと$agenda件',
        ];
    return parts.isEmpty ? null : parts.join('・');
  }

  // ---- AIに頼む ----

  /// AIに頼む入口。本体が対応していないものと、まだ使っていないものは出さない。
  Widget? _asks() {
    final features = repo.intakeFeatures,
        ask = features.ask || repo.asks.isNotEmpty,
        research = features.research || repo.researches.isNotEmpty;
    if (!ask && !research) return null;
    return asidePart('records-ai', 'AIに頼む', [
      if (ask)
        HubLine(
          'AIに聞く',
          key: const Key('records-ask'),
          below: 'メモをつないで、答えてもらう',
          onPressed: () => leaveNext(() => openAsking(Asking.ask)),
        ),
      if (research)
        HubLine(
          '調べてまとめる',
          key: const Key('records-research'),
          below: 'Webを調べて、資料の下書きにしてもらう',
          ruled: ask,
          onPressed: () => leaveNext(() => openAsking(Asking.research)),
        ),
    ]);
  }

  /// 文脈かごと、送ったものの一覧。どちらも、ほかに入口がないときだけ出す。
  Widget? _rest() {
    final basket = c.basket.ids.length;
    final lines = [
      if (basket > 0)
        HubLine(
          '文脈かご',
          key: const Key('records-basket'),
          note: '$basket件',
          onPressed: () => leaveNext(() => widget.onNavigate('basket')),
        ),
      // 左の並びの下に反映の様子がいつも出ている広い画面と違い、狭い画面では、示すことがないと入口がなくなる。
      if (!wideWindow)
        HubLine(
          '送ったものの一覧',
          key: const Key('records-intake'),
          ruled: basket > 0,
          onPressed: () => leaveNext(() => widget.onNavigate('intake')),
        ),
    ];
    return lines.isEmpty
        ? null
        : FocusBlock(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: lines,
            ),
          );
  }
}
