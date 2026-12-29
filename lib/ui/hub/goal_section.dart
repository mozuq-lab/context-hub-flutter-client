import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/goal_dialog.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// 期間のある目標（本体のgoals）の欄。「プロジェクト」の「目標」と「目標を置く」、
/// プロジェクトの画面の「結んだ目標」、週次レビューの「見直す目標」。
extension HubGoalSection on HubViewState {
  /// 目標を置く・書き直す・閉じる操作ができるか。
  bool get goalsEditable =>
      repo.intakeFeatures.goals &&
      !c.loading &&
      !c.saving &&
      c.captureWarning == null &&
      repo.goalsRequestId == null;

  /// 結んだプロジェクト1つの状態（本体のHOMEと同じ言い方）。
  String goalProjectLine(GoalProjectState s, int quietDays) {
    final p = s.project;
    if (p.lifecycle != 'active') return '${p.title}（${p.lifecycleLabel}）';
    final at = p.lastActivityAt;
    return s.moved == true
        ? '${p.title}（${at == null ? '' : '${hubToday(at)}に'}動いた）'
        : '${p.title}（$quietDays日動いていない）';
  }

  /// 目標1つのまとまり。[actions]なら書き直す・閉じるの操作を添える。
  Widget goalTile(GoalSummary s, {bool actions = true}) {
    final quietDays =
        repo.intakeFeatures.goalLimits?.quietDays ?? goalQuietDays;
    final g = s.goal, id = g.id!;
    final editable = actions && goalsEditable;
    return ListTile(
      key: Key('goal-$id'),
      dense: true,
      title: Text(g.title),
      subtitle: Text(
        [
          '${goalSummaryLabel(s, quietDays: quietDays)}（${g.start}〜${g.end}）',
          if (g.doneWhen != null) '達成の目安: ${g.doneWhen}',
          for (final p in s.projects) '・${goalProjectLine(p, quietDays)}',
        ].join('\n'),
      ),
      trailing: !actions || !repo.intakeFeatures.goals
          ? null
          : repo.goalsRequestId != null
          ? Text('依頼済み', style: noteStyle(context))
          : PopupMenuButton<String>(
              key: Key('goal-menu-$id'),
              enabled: editable && !busy,
              tooltip: '目標の操作',
              onSelected: (v) => v == 'edit'
                  ? editGoal(context, c, g)
                  : closeGoal(context, c, g),
              itemBuilder: (_) => [
                PopupMenuItem(
                  key: Key('goal-edit-$id'),
                  value: 'edit',
                  child: const Text('書き直す・プロジェクトを結ぶ'),
                ),
                PopupMenuItem(
                  key: Key('goal-close-$id'),
                  value: 'close',
                  child: const Text('閉じる・持ち越す'),
                ),
              ],
            ),
    );
  }

  /// 目標の欄の説明（終わった目標・動いていない目標の数を添える）。
  String goalNote(List<GoalSummary> rows) {
    final quietDays =
        repo.intakeFeatures.goalLimits?.quietDays ?? goalQuietDays;
    final ended = rows.where((s) => s.ended).length,
        done = rows.where((s) => !s.ended && s.allDone).length,
        quiet = rows.where((s) => s.quiet).length;
    return [
      '自分で置いた、期間のある目標です。「動いた」は結んだ進行中のプロジェクトのメモ・AIの作業の記録・繰り返しの完了で数えます。',
      if (ended > 0) '期間が終わった目標が$ended件あります。「…」から達成・持ち越す・やめるを選んでください。',
      if (done > 0) '結んだプロジェクトがすべて完了した目標が$done件あります。達成にするなら「…」から閉じてください。',
      if (quiet > 0) '結んだプロジェクトがどれも$quietDays日動いていない目標が$quiet件あります。',
    ].join('');
  }

  /// 「プロジェクト」の「目標」。目標がなくても、対応した本体なら「目標を置く」を出す。[pane]は右の欄に出すか。
  List<Widget> goalList({required bool pane}) {
    final look = HubLook.of(context),
        features = repo.intakeFeatures,
        rows = repo.goalSummariesAt(DateTime.now());
    if (rows.isEmpty && !features.goals) return const [];
    final limits = features.goalLimits,
        full = limits != null && rows.length >= limits.max,
        unlinked = rows.isEmpty ? 0 : repo.unlinkedToGoals().length;
    return [
      HubSection(
        '目標',
        key: const Key('all-projects-goals'),
        size: pane ? look.row : null,
        count: rows.isEmpty ? null : rows.length,
        trailing: !features.goals
            ? null
            : HubLink(
                full ? '目標は${limits.max}件まで' : '目標を置く',
                key: const Key('goals-add'),
                onPressed: goalsEditable && !busy && !full
                    ? () => editGoal(context, c, null)
                    : null,
              ),
      ),
      const SizedBox(height: 4),
      Text(
        rows.isEmpty
            ? 'この3か月ほどで進めたいことを${limits?.max ?? 3}件まで置き、進行中のプロジェクトを結べます。'
            : goalNote(rows),
        style: look.noteStyle,
      ),
      if (repo.goalsRequestId != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('目標の依頼が反映待ちです。', style: look.noteStyle),
        ),
      if (rows.isNotEmpty) ...[
        const SizedBox(height: 8),
        groupCard([for (final s in rows) goalTile(s)]),
      ],
      if (unlinked > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'どの目標にも結んでいない進行中のプロジェクト: $unlinked件',
            key: const Key('goals-unlinked'),
            style: look.noteStyle,
          ),
        ),
    ];
  }

  /// プロジェクトの画面の「結んだ目標」の1行。結んだ目標がなければ出さない。
  Widget projectGoals(HubProject project) {
    final goals = repo.goalsOf(project.id);
    if (goals.isEmpty) return const SizedBox.shrink();
    final today = hubToday();
    return Padding(
      key: const Key('project-goals'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        '結んだ目標: ${[for (final g in goals) '${g.title}（${switch (goalPhase(g.start, g.end, today)) {
            GoalPhase.ended => '期間が終わりました',
            GoalPhase.upcoming => '${g.start}から',
            GoalPhase.active => goalDaysLeft(g.end, today) == 0 ? '今日まで' : '残り${goalDaysLeft(g.end, today)}日',
          }}）'].join('・')}',
        style: inlineLabelStyle(context),
      ),
    );
  }

  /// 週次レビューの「見直す目標」: 期間が終わった目標、結んだプロジェクトがすべて完了した目標、結んだプロジェクトがどれも動いていない目標（本体の週次レビューと同じ）。
  List<GoalSummary> get weeklyGoals => [
    for (final s in repo.goalSummariesAt(DateTime.now()))
      if (s.ended || s.allDone || s.quiet) s,
  ];
}
