import 'package:flutter/material.dart';

import '../../core/models.dart';
import 'focus_block.dart';
import 'look.dart';

/// 日の帯の1日。[count]は期日のあるものの数、[late]はそのうち過ぎたものの数（今日にまとめる）。
typedef HubStripDay = ({String date, int count, int late});

/// 今日からの日を横に並べ、期日のある日に小さな丸を付ける。押すと、その日だけに絞る。
class DayStrip extends StatelessWidget {
  const DayStrip({
    super.key,
    required this.days,
    required this.selected,
    required this.onChanged,
    this.edge = 0,
  });
  final List<HubStripDay> days;

  /// 選んでいる日（YYYY-MM-DD）。選んでいなければnull。
  final String? selected;

  /// 押した日。選んでいる日をもう一度押すとnull。
  final ValueChanged<String?> onChanged;

  /// 横に流して並べるときに、画面の端まで続けて見せるための左右の余白。
  final double edge;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    return FocusBlock(
      child: LayoutBuilder(
        builder: (context, box) {
          // 14日が1列に収まれば等分に、収まらなければ横に流す。
          final least = (look.touch ? 46.0 : 32.0) * scale,
              fits = !look.touch && box.maxWidth >= least * days.length,
              circle = (look.touch
                  ? 34.0
                  : box.maxWidth >= 36 * days.length
                  ? 30.0
                  : 26.0);
          Widget day(HubStripDay d, {double? width}) => SizedBox(
            width: width,
            child: _Day(
              day: d,
              today: d.date == days.first.date,
              selected: d.date == selected,
              circle: circle * scale,
              onTap: () => onChanged(d.date == selected ? null : d.date),
            ),
          );
          if (fits) {
            return Row(
              children: [for (final d in days) Expanded(child: day(d))],
            );
          }
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: EdgeInsets.symmetric(horizontal: edge),
            child: Row(
              children: [for (final d in days) day(d, width: least)],
            ),
          );
        },
      ),
    );
  }
}

class _Day extends StatelessWidget {
  const _Day({
    required this.day,
    required this.today,
    required this.selected,
    required this.circle,
    required this.onTap,
  });
  final HubStripDay day;
  final bool today, selected;
  final double circle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        weekday = scheduleWeekday(day.date),
        name = RepeatRule.weekdayNames[weekday - 1],
        month = int.parse(day.date.substring(5, 7)),
        number = int.parse(day.date.substring(8, 10));
    return Semantics(
      button: true,
      selected: selected,
      label: [
        '$month月$number日($name)${today ? '、今日' : ''}',
        day.count == 0
            ? '期日のあるものはありません'
            : '期日のあるもの${day.count}件${day.late > 0 ? '（うち過ぎたもの${day.late}件）' : ''}',
      ].join('、'),
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: Key('next-day-${day.date}'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(look.r1),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(look.r1),
            border: selected
                ? Border.all(color: look.acc, width: 1.5)
                : Border.all(color: Colors.transparent, width: 1.5),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(0, look.touch ? 5 : 4, 0, 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(name, maxLines: 1, style: look.noteStyle),
                const SizedBox(height: 1),
                Container(
                  width: circle,
                  height: circle,
                  alignment: Alignment.center,
                  decoration: today
                      ? BoxDecoration(color: look.btn, shape: BoxShape.circle)
                      : null,
                  child: Text(
                    '$number',
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: look.numberStyle.copyWith(
                      fontSize: look.touch ? look.large : look.row,
                      height: 1.2,
                      fontWeight: today ? FontWeight.w600 : FontWeight.w400,
                      color: today
                          ? look.onBtn
                          : weekday >= 6
                          ? look.sub
                          : look.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 1),
                SizedBox(
                  height: 9,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < day.count && i < 3; i++) ...[
                        if (i > 0) const SizedBox(width: 3),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: i < day.late ? look.shu : look.ring,
                              width: 1.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
