import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../labels.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_detail_page.dart';
import 'period_section.dart';

/// 曜日の表記（DateTimeのweekdayの1=月〜7=日）。
const _weekdays = ['月', '火', '水', '木', '金', '土', '日'];

/// 「日付から振り返る」の画面。月のカレンダーで日を選び、その日に書いたメモ・完了した項目・片付けた定例の回・締めを読む。
/// 記録から集めて並べるだけで、依頼は作らない（本体の`ctx day show`と同じ規則）。
extension HubDays on HubViewState {
  List<Widget> daysView() {
    final today = hubToday();
    final date = dayDate ?? today, month = dayMonth ?? date.substring(0, 7);
    // 対応前の本体では、これまでどおり日だけを読む。
    final span = repo.intakeFeatures.periods ? daySpan : DaySpan.day;
    if (span == DaySpan.year) {
      return [
        ..._daysTitle(),
        ...periodView(month.substring(0, 4), today),
      ];
    }
    final view = repo.dayView(date);
    return [
      ..._daysTitle(),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: _calendar(month, date, today),
        ),
      ),
      const SizedBox(height: 16),
      if (span == DaySpan.month)
        ...periodView(month, today)
      else ...[
        _dayHeader(view, today),
        const SizedBox(height: 8),
        ..._dayBody(view),
      ],
    ];
  }

  /// 見出しと、読む長さ（日・月・年）の切替。
  List<Widget> _daysTitle() => [
    title(
      '日付から振り返る',
      '${daySpan == DaySpan.day || !repo.intakeFeatures.periods ? 'その日に書いたメモ・完了した項目・片付けた繰り返しの回・締めのひとことを、記録から集めて示します。' : '終えたプロジェクト・越えた節目・決めたこと・片付けたことなどを、プロジェクトをまたいで記録から集めて示します。'}出来事の日付で記録したメモは、その日に数えます。\n読み込み: ${timeLabel(repo.snapshot.loadedAt)}',
    ),
    if (repo.intakeFeatures.periods)
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: SegmentedButton<DaySpan>(
          key: const Key('day-span'),
          segments: const [
            ButtonSegment(
              value: DaySpan.day,
              label: Text('日', key: Key('day-span-day')),
            ),
            ButtonSegment(
              value: DaySpan.month,
              label: Text('月', key: Key('day-span-month')),
            ),
            ButtonSegment(
              value: DaySpan.year,
              label: Text('年', key: Key('day-span-year')),
            ),
          ],
          selected: {daySpan},
          onSelectionChanged: (v) => showDaySpan(v.first),
        ),
      ),
  ];

  /// 読む長さを変える。[month]があれば、その月（年を読むなら、その月の年）へ移る。
  void showDaySpan(DaySpan span, {String? month}) => refresh(() {
    daySpan = span;
    if (month != null) dayMonth = month;
    periodItemsShown = false;
  });

  /// 日を選ぶ。カレンダーの月も、その日の月に合わせる。選んだ日は、この端末の「最近開いたもの」に残す。
  void pickDay(String date) {
    refresh(() {
      daySpan = DaySpan.day;
      dayDate = date;
      dayMonth = date.substring(0, 7);
    });
    final weekday = DateTime.tryParse(date)?.weekday;
    c.rememberRecent(
      'day',
      date,
      weekday == null ? date : '$date（${_weekdays[weekday - 1]}）',
    );
  }

  /// 表示する月を前後に移す（選んでいる日は変えない）。
  void _shiftMonth(String month, int delta) => refresh(() {
    periodItemsShown = false;
    final y = int.parse(month.substring(0, 4)),
        m = int.parse(month.substring(5, 7)) + delta;
    final d = DateTime.utc(y, m);
    dayMonth = '${d.year}-${d.month.toString().padLeft(2, '0')}';
  });

  Widget _calendar(String month, String selected, String today) {
    final theme = Theme.of(context), scheme = theme.colorScheme;
    final y = int.parse(month.substring(0, 4)),
        m = int.parse(month.substring(5, 7));
    final first = DateTime.utc(y, m), days = DateTime.utc(y, m + 1, 0).day;
    final counts = repo.dayCounts(month);
    final most = counts.values.fold(0, (a, b) => a > b ? a : b);
    String key(int d) => '$month-${d.toString().padLeft(2, '0')}';
    final cells = <Widget>[
      for (var i = 1; i < first.weekday; i++) const SizedBox.shrink(),
      for (var d = 1; d <= days; d++)
        Builder(
          builder: (context) {
            final date = key(d), count = counts[date] ?? 0;
            final isSelected = daySpan == DaySpan.day && date == selected,
                isToday = date == today;
            // 件数が多い日ほど濃くする（記録のない日は色を付けない）。
            final tint = count == 0
                ? null
                : scheme.primary.withValues(
                    alpha: .12 + .38 * (count / (most == 0 ? 1 : most)),
                  );
            return Semantics(
              button: true,
              selected: isSelected,
              label: '$m月$d日${count == 0 ? '・記録なし' : '・記録$count件'}',
              child: Padding(
                padding: const EdgeInsets.all(2),
                // 色はInkで塗る（Containerで塗ると、押したときの波紋が色の下に隠れる）。
                child: Ink(
                  decoration: BoxDecoration(
                    color: isSelected ? scheme.primary : tint,
                    borderRadius: BorderRadius.circular(8),
                    border: isToday && !isSelected
                        ? Border.all(color: scheme.primary)
                        : null,
                  ),
                  child: InkWell(
                    key: Key('day-cell-$date'),
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => pickDay(date),
                    child: Center(
                      child: ExcludeSemantics(
                        child: Text(
                          '$d',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: isSelected ? scheme.onPrimary : null,
                            fontWeight: count > 0 ? FontWeight.w600 : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              key: const Key('day-month-previous'),
              tooltip: '前の月',
              onPressed: () => _shiftMonth(month, -1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                '$y年$m月',
                key: const Key('day-month'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              key: const Key('day-month-next'),
              tooltip: '次の月',
              onPressed: () => _shiftMonth(month, 1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          // 文字を大きくしたときは、数字がはみ出さないようセルを高くする。
          childAspectRatio:
              1.4 / MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 2.5),
          children: [
            for (final w in _weekdays)
              Center(child: Text(w, style: noteStyle(context))),
            ...cells,
          ],
        ),
        if (month != today.substring(0, 7) || selected != today)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('day-today'),
              onPressed: () => pickDay(today),
              child: const Text('今日へ'),
            ),
          ),
      ],
    );
  }

  /// 選んだ日の見出しと、記録のある前後の日へ移る操作。
  Widget _dayHeader(DayView view, String today) {
    final d = DateTime.utc(
      int.parse(view.date.substring(0, 4)),
      int.parse(view.date.substring(5, 7)),
      int.parse(view.date.substring(8, 10)),
    );
    final relative = view.date == today
        ? '（今日）'
        : view.date == addScheduleDays(today, -1)
        ? '（昨日）'
        : '';
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${d.year}年${d.month}月${d.day}日（${_weekdays[d.weekday - 1]}）$relative',
          key: const Key('day-title'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        OutlinedButton.icon(
          key: const Key('day-previous'),
          onPressed: view.previous == null
              ? null
              : () => pickDay(view.previous!),
          icon: const Icon(Icons.arrow_back, size: 18),
          label: const Text('前の記録のある日'),
        ),
        OutlinedButton.icon(
          key: const Key('day-next'),
          onPressed: view.next == null ? null : () => pickDay(view.next!),
          icon: const Icon(Icons.arrow_forward, size: 18),
          label: const Text('次の記録のある日'),
        ),
      ],
    );
  }

  List<Widget> _dayBody(DayView view) {
    if (view.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'この日の記録はありません。',
            key: const Key('day-empty'),
            style: noteStyle(context),
          ),
        ),
      ];
    }
    final close = view.close;
    return [
      if (close != null || view.weeklyReview) ...[
        sectionHeading('締めと見直し'),
        Card(
          child: Column(
            children: [
              if (close != null)
                ListTile(
                  key: const Key('day-close'),
                  leading: const Icon(Icons.nightlight_outlined),
                  title: Text(
                    close.note == null ? 'この日を締めた（ひとことなし）' : 'この日を締めた',
                  ),
                  subtitle: close.note == null
                      ? null
                      : Text('「明日の自分へ」: ${close.note}'),
                ),
              if (view.weeklyReview)
                const ListTile(
                  key: Key('day-weekly'),
                  leading: Icon(Icons.fact_check_outlined),
                  title: Text('週次レビューを見直した'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (view.done.isNotEmpty) ...[
        sectionHeading('完了・解決にした項目（${view.done.length}件）'),
        Card(
          child: Column(
            children: [
              for (final (i, d) in view.done.indexed)
                ListTile(
                  key: Key('day-done-$i'),
                  leading: const Icon(Icons.check_circle_outline),
                  title: Text(clip(d.text, 200)),
                  subtitle: Text(
                    '${d.place} · ${d.section == 'next' ? '完了' : '解決'} · ${_time(d.at)}',
                  ),
                  // 項目一覧から外れた項目（完了の後でメモを訂正したなど）は、詳細を開けない。
                  onTap: d.item == null
                      ? null
                      : () => openItemDetail(d.scope, d.item!),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (view.routines.isNotEmpty) ...[
        sectionHeading(
          '片付けた繰り返しの回（${view.routines.length}件）',
          note: 'アプリでは、完了と見送りを分けずに示します。',
        ),
        Card(
          child: Column(
            children: [
              for (final (i, r) in view.routines.indexed)
                ListTile(
                  key: Key('day-routine-$i'),
                  leading: const Icon(Icons.event_repeat_outlined),
                  title: Text(clip(r.text, 200)),
                  subtitle: Text('${r.place} · 次の回 ${r.due} · ${_time(r.at)}'),
                  onTap: r.item == null
                      ? null
                      : () => openItemDetail(r.scope, r.item!),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
      if (view.inputs.isNotEmpty) ...[
        sectionHeading('書いたメモ・AIの作業の記録・足したやること（${view.inputs.length}件）'),
        Card(
          child: Column(
            children: [
              for (final i in view.inputs)
                ListTile(
                  key: Key('day-input-${i.root.id}'),
                  leading: Icon(switch (i.root.kind) {
                    'work-summary' => Icons.summarize_outlined,
                    'action' => Icons.add_task,
                    _ => Icons.notes_outlined,
                  }),
                  title: Text(
                    clip(
                      i.latest.body.trim().replaceAll(RegExp(r'\s+'), ' '),
                      200,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    [
                      searchKindLabels[i.root.kind] ?? i.root.kind,
                      i.recordedOn != null
                          ? '${i.recordedOn}に記録'
                          : i.root.at == null
                          ? null
                          : _time(i.root.at!),
                      if (i.corrected) '編集済み',
                      for (final p in i.projects) repo.dayPlaceTitle(p),
                    ].whereType<String>().join(' · '),
                  ),
                  onTap: () => open(i.root.id),
                ),
            ],
          ),
        ),
      ],
    ];
  }

  /// 時刻（日本時間のHH:MM）。
  String _time(DateTime at) {
    final jst = at.toUtc().add(const Duration(hours: 9));
    return '${jst.hour.toString().padLeft(2, '0')}:${jst.minute.toString().padLeft(2, '0')}';
  }
}
