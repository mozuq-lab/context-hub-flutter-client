import 'package:flutter/material.dart';

import '../../core/models.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'period_section.dart';

/// 「月と年のふりかえり」の画面。日ごとの記録は「記録」の一覧で読む。
extension HubDays on HubViewState {
  List<Widget> daysView() {
    final today = hubToday(), month = dayMonth ?? today.substring(0, 7);
    return [
      title('月と年のふりかえり', ''),
      SegmentedButton<DaySpan>(
        key: const Key('day-span'),
        segments: const [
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
      ...periodView(
        daySpan == DaySpan.year ? month.substring(0, 4) : month,
        today,
      ),
    ];
  }

  /// 読む長さを変える。[month]があれば、その月（年を読むなら、その月の年）へ移る。
  void showDaySpan(DaySpan span, {String? month}) => refresh(() {
    daySpan = span;
    if (month != null) dayMonth = month;
    periodItemsShown = false;
  });
}
