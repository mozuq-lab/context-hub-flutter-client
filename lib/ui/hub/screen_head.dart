import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../dialogs/guide_dialog.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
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
    final look = HubLook.of(context);
    final title = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Semantics(
            header: true,
            child: PhraseText(text, style: look.headingStyle),
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 14),
          Padding(
            // 大きな見出しの文字の下端に、小さな件数の下端をそろえる。
            padding: EdgeInsets.only(top: look.touch ? 6 : 10),
            child: Text(count, key: countKey, style: look.numberStyle),
          ),
        ],
        const SizedBox(width: 2),
        guideMark,
      ],
    );
    final end = [...trailing, if (!wideWindow) ?_syncMark()];
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              heightFactor: 1,
              child: title,
            ),
          ),
          ...end,
        ],
      ),
    );
  }

  /// 狭い画面の「今日」と「次の一手」の頭。日付・反映の様子・見た目の印と、2つの画面の切り替え。
  Widget dayHead() {
    final look = HubLook.of(context),
        today = hubToday(),
            // 幅が狭いときや文字を大きくしたときは、曜日と反映の様子の文字を省く。
            tight =
            MediaQuery.sizeOf(context).width /
                (MediaQuery.textScalerOf(context).scale(10) / 10) <
            370;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text.rich(
                        key: const Key('day-date'),
                        TextSpan(
                          text: monthDay(today),
                          style: look.sectionStyle(),
                          children: [
                            if (!tight)
                              TextSpan(
                                text: '\u2002${weekdayName(today)}',
                                style: look.bodyStyle.copyWith(
                                  fontSize: look.row,
                                  color: look.sub,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    guideMark,
                  ],
                ),
              ),
              ?_syncMark(iconOnly: tight),
              Transform.translate(
                // 印の右端を、本文の右端にそろえる。
                offset: Offset(look.touch ? 14 : 8, 0),
                child: Builder(
                  builder: (context) => IconButton(
                    key: const Key('nav-look'),
                    tooltip: '見た目と設定',
                    constraints: look.touch
                        ? const BoxConstraints.tightFor(width: 48, height: 48)
                        : null,
                    onPressed: () => widget.shell.look(context),
                    icon: const HubIcon(HubIcons.look, size: 20),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: look.touch ? 4 : 8),
        HubSegments<String>(
          key: const Key('day-switch'),
          name: 'day-switch',
          label: '今日と次の一手',
          expand: true,
          values: const [('home', '今日'), ('next', '次の一手')],
          selected: widget.page,
          onChanged: widget.onNavigate,
        ),
      ],
    );
  }

  /// 狭い画面の右上に出す、反映の様子（示すことがあるときだけ）。
  Widget? _syncMark({bool iconOnly = false}) {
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
