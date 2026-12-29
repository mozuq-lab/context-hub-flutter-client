import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../dialogs/guide_dialog.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/text_width.dart';
import '../shell/sync_panel.dart';
import 'columns.dart';
import 'hub_view.dart';

/// 主な画面（今日・確認・次の一手・記録・プロジェクト）の頭。
///
/// 上の帯は付けず、画面が自分で見出しを書く。反映の様子は、広い画面では左の並びの下にいつも出し、狭い画面では、
/// 示すことがあるときだけ見出しの右に出す。
extension HubScreenHead on HubViewState {
  /// 使い方の「?」。この画面の説明だけを開く。
  Widget get guideMark => GuideButton(controller: c, page: widget.page);

  /// 見出し。[count]は見出しの隣に小さく添える件数など、[trailing]は右端に置くもの。
  Widget screenHead(
    String text, {
    String? count,
    Key? countKey,
    List<Widget> trailing = const [],
  }) {
    final look = HubLook.of(context),
        title = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              // 文字を大きくしていて幅が足りなければ、件数は見出しの下へ送る。
              child: Wrap(
                spacing: 14,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Semantics(
                    header: true,
                    child: PhraseText(text, style: look.headingStyle),
                  ),
                  if (count != null)
                    Padding(
                      // 大きな見出しの文字の下端に、小さな件数の下端をそろえる。
                      padding: EdgeInsets.only(top: look.touch ? 6 : 10),
                      child: Text(
                        count,
                        key: countKey,
                        style: look.numberStyle,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 2),
            guideMark,
          ],
        );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
      child: LayoutBuilder(
        builder: (context, box) {
          final now = c.reflection,
                  // 見出しと件数を1行に出したうえで、反映の様子を文字で出す幅が残るか。残らなければ、印だけにする。
                  roomy =
                  textWidth(context, text, look.headingStyle) +
                      (count == null
                          ? 0
                          : 14 + textWidth(context, count, look.numberStyle)) +
                      2 +
                      GuideButton.widthOf(context) +
                      SyncButton.widthOf(context, now) <=
                  box.maxWidth;
          return Row(
            children: [
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  heightFactor: 1,
                  child: title,
                ),
              ),
              ...trailing,
              if (!wideWindow) ?syncMark(iconOnly: !roomy),
            ],
          );
        },
      ),
    );
  }

  /// 狭い画面の「今日」と「次の一手」の頭。日付・反映の様子・見た目の印と、2つの画面の切り替え。
  Widget dayHead() {
    final look = HubLook.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          // 見た目の印は、右端を本文の右端にそろえる。押せる範囲が欠けないよう、行の地の端までを使う。
          padding: EdgeInsetsDirectional.only(
            start: HubRow.overhang(look),
            end: math.max(0, HubRow.overhang(look) - (_lookWidth - 20) / 2),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
            child: LayoutBuilder(
              builder: (context, box) => _dayBar(context, box.maxWidth),
            ),
          ),
        ),
        SizedBox(height: look.touch ? 4 : 8),
        nextInset(
          HubSegments<String>(
            key: const Key('day-switch'),
            name: 'day-switch',
            label: '今日と次の一手',
            expand: true,
            values: const [('home', '今日'), ('next', '次の一手')],
            selected: widget.page,
            onChanged: widget.onNavigate,
          ),
        ),
      ],
    );
  }

  /// 見た目の印の、押せる範囲の幅。
  double get _lookWidth {
    final look = HubLook.of(context);
    return look.touch ? 48 : look.iconBox;
  }

  /// [dayHead]の1行目。日付が折り返さないよう、入る幅を測り、入らなければ反映の様子を印だけにし、まだ入らなければ曜日を省く。
  Widget _dayBar(BuildContext context, double width) {
    final look = HubLook.of(context),
        now = c.reflection,
        today = hubToday(),
        date = monthDay(today),
        weekday = '\u2002${weekdayName(today)}',
        quiet = look.bodyStyle.copyWith(fontSize: look.row, color: look.sub),
        week = textWidth(context, weekday, quiet),
        rest =
            width -
            textWidth(context, date, look.sectionStyle()) -
            GuideButton.widthOf(context) -
            _lookWidth,
        labelled = week + SyncButton.widthOf(context, now) <= rest,
        named = week + (now.notable ? SyncButton.iconWidth(look) : 0) <= rest;
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: Semantics(
                  header: true,
                  child: Text.rich(
                    key: const Key('day-date'),
                    TextSpan(
                      text: date,
                      style: look.sectionStyle(),
                      children: [
                        if (named) TextSpan(text: weekday, style: quiet),
                      ],
                    ),
                  ),
                ),
              ),
              guideMark,
            ],
          ),
        ),
        ?syncMark(iconOnly: !labelled),
        Builder(
          builder: (context) => IconButton(
            key: const Key('nav-look'),
            tooltip: '見た目と設定',
            constraints: BoxConstraints.tightFor(
              width: _lookWidth,
              height: _lookWidth,
            ),
            onPressed: () => widget.shell.look(context),
            icon: const HubIcon(HubIcons.look, size: 20),
          ),
        ),
      ],
    );
  }

  /// 狭い画面の右上に出す、反映の様子（示すことがあるときだけ）。画面の中で開いたところ（種類の画面・選ぶ画面）にも置く。
  Widget? syncMark({bool iconOnly = false}) {
    final now = c.reflection;
    return now.notable
        ? SyncButton(
            key: const Key('bar-sync'),
            state: now,
            iconOnly: iconOnly,
            onPressed: widget.shell.sync,
          )
        : null;
  }
}

/// 日付の言い方（「12月29日」）。
String monthDay(String date) =>
    '${int.parse(date.substring(5, 7))}月${int.parse(date.substring(8, 10))}日';

/// 曜日の名前（「火曜日」）。
String weekdayName(String date) =>
    '${RepeatRule.weekdayNames[scheduleWeekday(date) - 1]}曜日';
