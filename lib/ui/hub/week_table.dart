import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/week_view.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart' show HubRow;
import '../look/tap.dart';
import 'columns.dart';
import 'hub_view.dart';
import 'records_page.dart';
import 'screen_head.dart' show monthDay, weekdayName;

/// 「この7日間」の、プロジェクトごとの動きの表。1日を1つのますにし、件数が多いほど濃くする。
///
/// 広いところでは、名前とますを1行に並べる。狭いところでは、名前の下にますを並べる。
extension HubWeekTable on HubViewState {
  static const _name = 'week-table';

  /// 名前を押すとプロジェクトを、ますを押すとその日の記録を開く。どのプロジェクトのものでもない行は、名前を押せない。
  Widget weekTable(WeekView week) => LayoutBuilder(
    builder: (context, box) {
      final look = HubLook.of(context),
          over = HubRow.overhang(look),
              // 文字を大きくしていれば、数字がはみ出さないよう、ますも広げる。
              larger =
              (MediaQuery.textScalerOf(context).scale(look.small) / look.small)
                  .clamp(1.0, 1.8),
          names = 150.0 * larger,
          square = (look.touch ? 34.0 : 30.0) * larger,
          aside = box.maxWidth - over * 2 - names >= (square + 6) * 7,
          limit = aside ? 8 : 5,
              // 残りが1件だけなら、畳んでも場所は変わらないので出す。
              cut =
              !nextOpened.contains(_name) && week.rows.length > limit + 1,
          rows = cut ? week.rows.take(limit).toList() : week.rows,
          left = week.rows.length - rows.length;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: over),
            child: ExcludeSemantics(
              child: Row(
                children: [
                  if (aside) SizedBox(width: names),
                  for (final day in week.days)
                    Expanded(child: _dayHead(day, look, square)),
                ],
              ),
            ),
          ),
          SizedBox(height: aside ? 4 : 0),
          for (final row in rows)
            _weekRow(row, week, look, names: aside ? names : null, square),
          if (left > 0)
            nextInset(
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: HubLink(
                  'ほか$left件',
                  key: const Key('week-table-more'),
                  focusNode: nextLine('$_name-more'),
                  semanticLabel: '動きのあったプロジェクトの、ほか$left件を出す',
                  onPressed: () {
                    // キーボードで押したときは、続きの先頭へ移る（この行はなくなる）。
                    final held = nextLine('$_name-more').hasFocus;
                    refresh(() => nextOpened.add(_name));
                    if (held) {
                      focusNext('$_name:${week.rows[limit].project ?? '-'}');
                    }
                  },
                ),
              ),
            ),
        ],
      );
    },
  );

  /// 曜日と日の数字。今日は塗って示す。
  Widget _dayHead(String day, HubLook look, double square) {
    final now = day == hubToday();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          weekdayName(day).substring(0, 1),
          maxLines: 1,
          style: look.noteStyle.copyWith(height: 1.4),
        ),
        const SizedBox(height: 2),
        Container(
          width: square,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 2),
          decoration: now
              ? BoxDecoration(
                  color: look.btn,
                  borderRadius: BorderRadius.circular(look.r1),
                )
              : null,
          child: Text(
            '${int.parse(day.substring(8))}',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: look.numberStyle.copyWith(
              fontSize: look.body,
              height: 1.4,
              color: now ? look.onBtn : look.ink,
              fontWeight: now ? FontWeight.w600 : null,
            ),
          ),
        ),
      ],
    );
  }

  /// 1つのプロジェクトの行。[names]は名前の列の幅で、nullなら、名前をますの上の行に置く。
  Widget _weekRow(
    WeekRow row,
    WeekView week,
    HubLook look,
    double square, {
    required double? names,
  }) {
    final id = row.project, over = HubRow.overhang(look);
    final name = HubTap(
      key: Key('week-project-${id ?? 'none'}'),
      focusNode: nextLine('$_name:${id ?? '-'}'),
      radius: look.r1,
      label: '${row.title}、この7日間で${row.total}件',
      onTap: id == null ? null : () => widget.onNavigate('project:$id'),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 36),
        child: Padding(
          padding: EdgeInsets.fromLTRB(over, 5, 8, 5),
          child: Align(
            // ますの上に置くときは、どの行の名前かが分かるよう、下のますに寄せる。
            alignment: names == null
                ? AlignmentDirectional.bottomStart
                : AlignmentDirectional.centerStart,
            widthFactor: 1,
            heightFactor: 1,
            child: PhraseText(
              row.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: look.rowStyle.copyWith(
                color: id == null ? look.sub : null,
              ),
            ),
          ),
        ),
      ),
    );
    final cells = [
      for (final (i, count) in row.counts.indexed)
        Expanded(child: _cell(row, week.days[i], count, week.most, square)),
    ];
    return names != null
        ? Padding(
            padding: EdgeInsets.only(right: over),
            child: Row(
              children: [
                SizedBox(width: over + names, child: name),
                ...cells,
              ],
            ),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              name,
              Padding(
                padding: EdgeInsets.symmetric(horizontal: over),
                child: Row(children: cells),
              ),
            ],
          );
  }

  /// 1日のます。記録があれば件数を書いて押せるようにし、なければ小さな点だけを置く。
  Widget _cell(WeekRow row, String day, int count, int most, double square) {
    final look = HubLook.of(context),
        height = math.max(look.touch ? 44.0 : 36.0, square + 6);
    if (count == 0) {
      return SizedBox(
        height: height,
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: look.line2,
              shape: BoxShape.circle,
            ),
            child: const SizedBox.square(dimension: 4),
          ),
        ),
      );
    }
    final deep = const [0.0, .13, .23, .34][recordShade(count, most)];
    return HubTap(
      key: Key('week-cell-${row.project ?? 'none'}-$day'),
      radius: look.r1,
      label:
          '${row.title}、${monthDay(day)}（${weekdayName(day).substring(0, 1)}）、$count件',
      onTap: () => findDay(day),
      child: SizedBox(
        height: height,
        // 文字を大きくしていて、ますが幅いっぱいになっても、隣とくっつかないようにする。
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1),
          child: Center(
            child: Ink(
              width: square,
              height: square,
              decoration: BoxDecoration(
                color: look.acc.withValues(alpha: deep),
                borderRadius: BorderRadius.circular(look.touch ? 11 : 9),
              ),
              child: Center(
                child: Text(
                  '$count',
                  maxLines: 1,
                  softWrap: false,
                  style: look.numberStyle.copyWith(
                    color: look.ink,
                    height: 1.2,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
