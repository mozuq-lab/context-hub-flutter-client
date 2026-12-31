import 'package:flutter/material.dart';

import '../../core/decision_checks.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/decision_check_dialog.dart';
import 'hub_view.dart';
import 'next_row.dart' show nextDate, nextWritten;

/// 決めたことの答え合わせ（本体のHOMEの「答え合わせ」と同じ）。決まったことにしたときに本人が「答え合わせの日」を付けた
/// もののうち、その日が来たもの。「確認」のまとまり（confirm_groups.dart）に出し、
/// よかった・まずかった・まだ分からないを本人が選んでひとことを残す。AIは評価しない。
extension HubDecisionChecks on HubViewState {
  /// 選択肢を並べた「まだ決めていないこと」に添える、同じプロジェクトの最近の答え合わせ（本体の`item show`の
  /// `past_checks`と同じ）。
  List<(Key, String)> pastChecks(String scope) {
    final limits = repo.intakeFeatures.decisionCheckLimits;
    return [
      if (limits != null)
        for (final v in repo.pastDecisionChecks(scope, limit: limits.recent))
          (
            Key('past-decision-check-${v.record.resolution}'),
            '${v.decided((t) => clip(t, 60))} ${decisionCheckAnswerText(v)}',
          ),
    ];
  }

  /// 決まったことにした項目の中身に出す、答えを待つ答え合わせの文と、答える操作（答えが反映待ちの間はnull）。
  /// なければnull。
  ({String text, VoidCallback? answer})? pendingCheck(
    String scope,
    NowItemRef item,
  ) {
    if (!item.resolved || !repo.intakeFeatures.decisionChecks) return null;
    final v = repo.pendingDecisionCheckFor(scope, item.key);
    if (v == null) return null;
    final waiting = repo.decisionCheckRequestIdFor(v.record.resolution) != null,
        today = hubToday(),
        day = v.record.checkOn;
    return (
      text: [
        if (waiting)
          '答えを送りました（反映待ち）'
        else if (day.compareTo(today) > 0)
          '${nextDate(day, today, weekday: false)}に聞きます'
        else
          '${nextWritten(day, today)}から、答えを待っています',
        if (v.record.outcome == 'unsure') '前回は「まだ分からない」',
      ].join('・'),
      answer: waiting || repo.itemRequestIdFor(item.key) != null
          ? null
          : () => answerDecisionCheck(context, c, v),
    );
  }
}
