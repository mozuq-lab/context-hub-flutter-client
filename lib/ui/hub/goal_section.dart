import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/goal_dialog.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart';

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

  /// 目標1つ。題と、期間と動きの1行。押すと、達成の目安・結んだプロジェクトと操作（書き直す・閉じる）がその下に出る。
  /// 期間が終わったものと、結んだプロジェクトがすべて完了したものは、どうするかを選ぶので、はじめから開いておく。
  Widget goalTile(GoalSummary s, {bool first = false}) {
    final look = HubLook.of(context),
        quietDays = repo.intakeFeatures.goalLimits?.quietDays ?? goalQuietDays,
        over = HubRow.overhang(look),
        g = s.goal,
        id = g.id!,
        name = 'goal-$id',
        settle = s.ended || s.allDone,
        open = settle ? !nextClosed.contains(name) : nextOpened.contains(name),
        line = goalSummaryLabel(s, quietDays: quietDays),
        editable = goalsEditable && !busy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            border: first ? null : Border(top: BorderSide(color: look.line)),
          ),
          child: HubTap(
            key: Key(name),
            radius: look.r1,
            label: '${g.title}、$line',
            expanded: open,
            onTap: () => refresh(() {
              final set = settle ? nextClosed : nextOpened;
              if (!set.remove(name)) set.add(name);
            }),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: over,
                vertical: look.touch ? 10 : 7,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PhraseText(g.title, style: look.ownStyle(look.row)),
                  const SizedBox(height: 2),
                  PhraseText(
                    line,
                    style: look.noteStyle.copyWith(
                      color: s.ended ? look.shu : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: EdgeInsets.fromLTRB(over, 0, over, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PhraseText(
                  [
                    '期間: ${nextDate(g.start, hubToday())}〜${nextDate(g.end, hubToday())}',
                    if (g.doneWhen case final done?) '達成の目安: $done',
                  ].join('\n'),
                  style: look.noteStyle,
                ),
                for (final p in s.projects)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: HubLink(
                      goalProjectLine(p, quietDays),
                      key: Key('$name-${p.project.id}'),
                      size: look.small,
                      onPressed: () =>
                          widget.onNavigate('project:${p.project.id}'),
                    ),
                  ),
                if (repo.intakeFeatures.goals && repo.goalsRequestId == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        OutlinedButton(
                          key: Key('goal-close-$id'),
                          onPressed: editable
                              ? () => closeGoal(context, c, g)
                              : null,
                          child: const Text('閉じる・持ち越す'),
                        ),
                        TextButton(
                          key: Key('goal-edit-$id'),
                          onPressed: editable
                              ? () => editGoal(context, c, g)
                              : null,
                          child: const Text('書き直す・プロジェクトを結ぶ'),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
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
      nextInset(
        HubSection(
          '目標',
          key: const Key('all-projects-goals'),
          size: pane ? look.row : null,
          count: rows.isEmpty ? null : rows.length,
          trailing: !features.goals
              ? null
              : HubLink(
                  full ? '目標は${limits.max}件まで' : '＋ 目標を置く',
                  key: const Key('goals-add'),
                  onPressed: goalsEditable && !busy && !full
                      ? () => editGoal(context, c, null)
                      : null,
                ),
        ),
      ),
      if (rows.isEmpty)
        nextInset(
          PhraseText(
            'この3か月ほどで進めたいことを${limits?.max ?? 3}件まで置き、進行中のプロジェクトを結べます。',
            style: look.noteStyle,
          ),
        ),
      if (repo.goalsRequestId case final requested?)
        nextInset(
          waitingLine(
            '目標の変更は、まだ反映されていません。',
            key: const Key('goals-requested'),
            requestId: requested,
          ),
        ),
      for (final (i, s) in rows.indexed) goalTile(s, first: i == 0),
      if (unlinked > 0)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PhraseText(
              'どの目標にも結んでいない進行中のプロジェクトが$unlinked件あります。',
              key: const Key('goals-unlinked'),
              style: look.noteStyle,
            ),
          ),
        ),
    ];
  }

  /// プロジェクトの画面の「結んだ目標」の1行。結んだ目標がなければ出さない。
  Widget? projectGoals(HubProject project) {
    final goals = repo.goalsOf(project.id);
    if (goals.isEmpty) return null;
    final today = hubToday();
    return PhraseText(
      '目標: ${[for (final g in goals) '${g.title}（${switch (goalPhase(g.start, g.end, today)) {
          GoalPhase.ended => '期間が終わりました',
          GoalPhase.upcoming => '${nextDate(g.start, today)}から',
          GoalPhase.active => goalDaysLeft(g.end, today) == 0 ? '今日まで' : '残り${goalDaysLeft(g.end, today)}日',
        }}）'].join('・')}',
      key: const Key('project-goals'),
      style: HubLook.of(context).noteStyle,
    );
  }

  /// 週次レビューの「見直す目標」: 期間が終わった目標、結んだプロジェクトがすべて完了した目標、結んだプロジェクトがどれも動いていない目標（本体の週次レビューと同じ）。
  List<GoalSummary> get weeklyGoals => [
    for (final s in repo.goalSummariesAt(DateTime.now()))
      if (s.ended || s.allDone || s.quiet) s,
  ];
}
