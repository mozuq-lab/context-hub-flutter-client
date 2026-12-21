import 'package:flutter/material.dart';

import '../../core/decision_checks.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/decision_check_dialog.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_detail_page.dart';

/// 決めたことの答え合わせ（本体のHOMEの「答え合わせ」と同じ）。解決にしたときに本人が「答え合わせの日」を付けた
/// 決めごとのうち、その日が来たもの。ホームと週次レビューの段3（プロジェクトごとの点検）に出し、
/// よかった・まずかった・まだ分からないを本人が選んでひとことを残す。AIは評価しない。
extension HubDecisionChecks on HubViewState {
  /// 行の文（「「直接渡す」にした（2026-09-21・3か月前）どうだった？」）。本体の`decisionCheckRowText`と同じ言い方。
  String decisionCheckLine(DecisionCheckView v) =>
      '${v.decided((t) => clip(t, 60))}（${v.resolvedOn}・${elapsedLabel(v.resolvedOn, hubToday())}前${v.record.outcome == 'unsure' ? '・前回は「まだ分からない」' : ''}）どうだった？';

  /// 答え合わせの行（ホームと週次レビューで共有する）。答えを依頼済みなら反映待ちと示す。
  Widget decisionCheckTile(DecisionCheckView v, {bool showScope = true}) {
    final waiting = repo.decisionCheckRequestIdFor(v.record.resolution) != null;
    final item = currentItem(v.scope, v.itemKey);
    // 保存・読込の途中と、この項目への報告の反映待ちの間は答えられない（送る前に断られるため押させない）。
    final busy =
        c.saving || c.loading || repo.itemRequestIdFor(v.itemKey) != null;
    return ListTile(
      key: Key('decision-check-${v.record.resolution}'),
      dense: true,
      title: Text(
        decisionCheckLine(v),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (showScope) scopeTitle(v.scope),
          if (v.chosen != null) '問い: ${clip(v.record.text, 60)}',
          if (waiting) '答えを保存済み（反映待ち）',
        ].join(' / '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: item == null ? null : () => openItemDetail(v.scope, item),
      trailing: waiting
          ? null
          : TextButton(
              key: Key('decision-check-answer-${v.record.resolution}'),
              onPressed: busy ? null : () => answerDecisionCheck(context, c, v),
              child: const Text('答える'),
            ),
    );
  }

  List<Widget> decisionCheckHome() {
    final limits = repo.intakeFeatures.decisionCheckLimits;
    if (!repo.intakeFeatures.decisionChecks || limits == null) return const [];
    final due = repo.dueDecisionChecks();
    if (due.isEmpty) return const [];
    final shown = decisionChecksExpanded ? due : due.take(limits.homeLimit);
    return [
      sectionHeading(
        '答え合わせ（${due.length}件）',
        key: const Key('home-decision-checks'),
        note: '解決にしたときに答え合わせの日を付けた決めごとです。よかった・まずかった・まだ分からないを選んで、ひとことを残してください。',
      ),
      groupCard([for (final v in shown) decisionCheckTile(v)]),
      if (due.length > limits.homeLimit)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('home-decision-checks-more'),
            onPressed: () =>
                refresh(() => decisionChecksExpanded = !decisionChecksExpanded),
            child: Text(
              decisionChecksExpanded
                  ? '先頭の${limits.homeLimit}件だけにする'
                  : 'ほか${due.length - limits.homeLimit}件もすべて表示',
            ),
          ),
        ),
      const SizedBox(height: 12),
    ];
  }

  /// 選択肢を並べた未解決の詳細に添える、同じプロジェクトの最近の答え合わせ（本体の`item show`の`past_checks`と同じ）。
  List<Widget> pastDecisionCheckLines(String scope) {
    final limits = repo.intakeFeatures.decisionCheckLimits;
    if (limits == null) return const [];
    final past = repo.pastDecisionChecks(scope, limit: limits.recent);
    if (past.isEmpty) return const [];
    final style = Theme.of(context).textTheme.bodySmall;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text('このプロジェクトの最近の答え合わせ', style: style),
      ),
      for (final v in past)
        Text(
          '・${v.decided((t) => clip(t, 60))} ${decisionCheckAnswerText(v)}',
          key: Key('past-decision-check-${v.record.resolution}'),
          style: style,
        ),
    ];
  }

  /// 解決にした項目の詳細に出す、答えを待つ答え合わせ（日と「答える」）。なければ空。
  List<Widget> pendingDecisionCheckLines(String scope, NowItemRef item) {
    if (!item.resolved || !repo.intakeFeatures.decisionChecks) {
      return const [];
    }
    final v = repo.pendingDecisionCheckFor(scope, item.key);
    if (v == null) return const [];
    final waiting = repo.decisionCheckRequestIdFor(v.record.resolution) != null;
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              '答え合わせの日: ${v.record.checkOn}${v.record.outcome == 'unsure' ? '（前回は「まだ分からない」）' : ''}${waiting ? '・答えを保存済み（反映待ち）' : ''}',
              key: const Key('item-decision-check'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          if (!waiting)
            TextButton(
              key: const Key('item-decision-check-answer'),
              onPressed:
                  c.saving ||
                      c.loading ||
                      repo.itemRequestIdFor(item.key) != null
                  ? null
                  : () => answerDecisionCheck(context, c, v),
              child: const Text('答える'),
            ),
        ],
      ),
    ];
  }
}
