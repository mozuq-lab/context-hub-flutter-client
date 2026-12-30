part of '../weekly_page.dart';

/// 週次レビューの「進行中のプロジェクト」の段。
extension HubWeeklyProjects on HubViewState {
  /// 見直す懸念（本体の一覧の行のうち、今も見直す日が来ている・重さ「大」で長く見直していない懸念。見直した・閉じた懸念は除く）。
  List<(WeeklyConcern, HubProject, Concern)> get weeklyConcerns {
    final review = repo.weeklyReview;
    if (review == null) return const [];
    final today = hubToday();
    return [
      for (final row in review.concerns)
        if (repo.projects[row.projectId] case final project?
            when project.active)
          if (repo
                  .concernsOf(project.id)
                  ?.concerns
                  .where((c) => c.id == row.concernId)
                  .firstOrNull
              case final concern?
              when concern.due(today) ||
                  concern.quiet(today, review.concernQuietDays))
            (row, project, concern),
    ];
  }

  /// 「進行中のプロジェクト」の段: 領域の見渡し、次の一手がないプロジェクト、長く残っている項目、止まった取りかかり中、残りが増えている置き場、片付いたかも。
  List<Widget> weeklyProjectsStep(WeeklyFrame f) {
    final now = f.now, today = f.today, review = f.review;
    final body = <Widget>[];
    final empty = weeklyEmptyProjects,
        lingering = weeklyLingering,
        stalled = weeklyStalledProgress,
        delegatedStale = weeklyDelegatedStale,
        undecided = weeklyUndecided,
        checks = repo.intakeFeatures.decisionChecks
            ? repo.dueDecisionChecks(today)
            : const <DecisionCheckView>[],
        concerns = weeklyConcerns,
        goals = weeklyGoals,
        hinted = [
          for (final p in review.projects)
            if (p.hints > 0)
              if (repo.projects[p.id] case final project?
                  when project.active && !project.merged)
                (project, p.hints),
        ];
    body.add(
      Text(
        '進行中のプロジェクトを1つずつ確かめます。次の一手がなければ足すか、休みにするか、終わりにします。もとのメモから、次の一手は${review.nextStaleDays}日、「まだ決めていないこと」は${review.openStaleDays}日以上たった項目は、まだ続けるかを決めてください（期日・見直す日を付けた項目は除いています）。',
        style: const TextStyle(fontSize: 12),
      ),
    );
    // 領域を付けていれば、先に領域ごとの数を見渡す（進行中のない領域・長く動いていない領域を示す）。
    if (repo.usesAreas) {
      body.add(const SizedBox(height: 12));
      body.add(
        Column(
          key: const Key('weekly-areas'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('領域を見渡す', style: Theme.of(context).textTheme.titleSmall),
            for (final a in repo.areaOverview(now))
              Text(
                '${a.area ?? noAreaLabel}: 進行中 ${a.active}件・休み ${a.paused}件・完了 ${a.done}件${a.noActive
                    ? '（進行中なし）'
                    : a.quiet
                    ? '（30日以上動いていない）'
                    : ''}',
                key: Key('weekly-area-${a.area ?? noAreaLabel}'),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.7,
                  color: a.noActive || a.quiet
                      ? Theme.of(context).colorScheme.error
                      : null,
                ),
              ),
          ],
        ),
      );
    }
    if (empty.isEmpty &&
        lingering.isEmpty &&
        stalled.isEmpty &&
        delegatedStale.isEmpty &&
        undecided.isEmpty &&
        checks.isEmpty &&
        concerns.isEmpty &&
        goals.isEmpty &&
        hinted.isEmpty) {
      body.add(const SizedBox(height: 12));
      body.add(
        const Text(
          '次の一手がないプロジェクトも、長く残っている項目もありません。',
          key: Key('weekly-projects-empty'),
        ),
      );
    }
    // 見直す目標（期間が終わったもの・結んだプロジェクトがすべて完了したもの・どれも動いていないもの）。複数のプロジェクトをまたぐので先に置く。
    if (goals.isNotEmpty) {
      body.add(
        weeklyHeading(
          '見直す目標（${goals.length}件）',
          key: const Key('weekly-goals'),
        ),
      );
      body.add(
        Text(
          '期間が終わった目標は「閉じる・持ち越す」から達成・持ち越す・やめるを選びます。結んだプロジェクトがすべて完了した目標は、達成にするかを決めます。結んだプロジェクトがどれも${repo.intakeFeatures.goalLimits?.quietDays ?? goalQuietDays}日動いていない目標は、続けるか、結ぶプロジェクトを見直してください。',
          style: const TextStyle(fontSize: 12),
        ),
      );
      body.add(const SizedBox(height: 8));
      body.add(
        weeklyCard([
          for (final (i, s) in goals.indexed) goalTile(s, first: i == 0),
        ]),
      );
    }
    if (empty.isNotEmpty) {
      body.add(
        weeklyHeading(
          '次の一手がないプロジェクト（${empty.length}件）',
          key: const Key('weekly-empty-projects'),
        ),
      );
      body.add(weeklyCard([for (final p in empty) weeklyProjectRow(p, now)]));
    }
    if (lingering.isNotEmpty) {
      body.add(
        weeklyHeading(
          '長く残っている項目（${lingering.length}件）',
          key: const Key('weekly-lingering'),
        ),
      );
      body.add(
        weeklyCard([
          for (final r in lingering)
            weeklyRow(r, head: 'もとのメモから${waitingDays(r.$1.date, today)}日'),
        ]),
      );
    }
    if (review.lingeringTotal > review.lingering.length) {
      body.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'ほかに${review.lingeringTotal - review.lingering.length}件あります（もとのメモの古い${review.lingering.length}件だけを並べています）。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
    }
    if (stalled.isNotEmpty) {
      body.add(
        weeklyHeading(
          '止まった取りかかり中（${stalled.length}件）',
          key: const Key('weekly-progress-stale'),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '取りかかり中のまま$progressStaleDays日以上、印もひとことも更新していない項目です。続けるなら「どこまで進んだか書く」で書き直し、手を止めているなら「取りかかり中をやめる」か「いつかやる」へ移してください。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
      body.add(
        weeklyCard([
          for (final r in stalled)
            weeklyRow(
              r,
              head: '${waitingDays(progressMoved(r.$4), today)}日更新なし',
            ),
        ]),
      );
      if (review.progressStaleTotal > review.progressStale.length) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'ほかに${review.progressStaleTotal - review.progressStale.length}件あります（更新の古い${review.progressStale.length}件だけを並べています）。',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        );
      }
    }
    if (delegatedStale.isNotEmpty) {
      body.add(
        weeklyHeading(
          '動きのないAIに任せた項目（${delegatedStale.length}件）',
          key: const Key('weekly-delegated-stale'),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'AIに任せてから$delegationStaleDays日以上、AIの作業の記録で進めたと名指しされていない項目です。自分でやるなら「AIに任せるのをやめる」、任せ直すなら「AIへの任せ方を変える」でひとことを書き直し、要らなければ外してください。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
      body.add(
        weeklyCard([
          for (final r in delegatedStale)
            weeklyRow(
              r,
              head: '${waitingDays(delegationMoved(r.$4), today)}日動きなし',
            ),
        ]),
      );
      if (review.delegatedStaleTotal > review.delegatedStale.length) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'ほかに${review.delegatedStaleTotal - review.delegatedStale.length}件あります（動きの古い${review.delegatedStale.length}件だけを並べています）。',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        );
      }
    }
    if (undecided.isNotEmpty) {
      body.add(
        weeklyHeading(
          '決めかねている問い（${undecided.length}件）',
          key: const Key('weekly-undecided'),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '選択肢を並べて${review.undecidedDays}日以上、まだ決めていない問いです。項目を開いて、選択肢から決めるか、選択肢を直す・外すを選んでください。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
      body.add(
        weeklyCard([
          for (final r in undecided)
            weeklyRow(
              r,
              head:
                  '選択肢${r.$4.options.length}個・並べてから${waitingDays(r.$4.optionsSince ?? r.$1.date, today)}日',
            ),
        ]),
      );
      if (review.undecidedTotal > review.undecided.length) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'ほかに${review.undecidedTotal - review.undecided.length}件あります（並べた日の古い${review.undecided.length}件だけを並べています）。',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        );
      }
    }
    // 答え合わせの日が来た決めごと（本体の週次レビューの段3と同じく、決めかねている問いの次に置く）。
    if (checks.isNotEmpty) {
      body.add(
        weeklyHeading(
          '答え合わせ（${checks.length}件）',
          key: const Key('weekly-decision-checks'),
        ),
      );
      body.add(
        const Padding(
          padding: EdgeInsets.only(bottom: 4),
          child: Text(
            '決めたときに、答え合わせの日を付けたものです。よかった・まずかった・まだ分からないを選んで、ひとことを残してください。',
            style: TextStyle(fontSize: 12),
          ),
        ),
      );
      body.add(weeklyCard([for (final v in checks) decisionCheckTile(v)]));
    }
    if (concerns.isNotEmpty) {
      body.add(
        weeklyHeading(
          '見直す懸念（${concerns.length}件）',
          key: const Key('weekly-concerns'),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '見直す日が来た懸念と、重さ「大」で${review.concernQuietDays}日以上見直していない懸念です。まだあるなら次の見直す日を決め、起きたら備えを次の一手に、心配がなくなったら閉じてください。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
      body.add(
        weeklyCard([
          for (final (_, project, concern) in concerns)
            concernTile(
              project,
              concern,
              projectTitle: project.title,
              note: concern.due(today)
                  ? concernLine(concern, today)
                  : '重さ大・${waitingDays(concern.lastLooked, today)}日見直していない（最後に見直した日 ${concern.lastLooked}）',
              editable: concernsEditable(project),
            ),
        ]),
      );
      if (review.concernsTotal > review.concerns.length) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'ほかに${review.concernsTotal - review.concerns.length}件あります（一覧を作ったときに古い${review.concerns.length}件だけを選び、その後に見直したものは除いています）。',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        );
      }
    }
    // 残りが続けて増えている置き場。次の一手を絞るか、いつかやるへ移すかを考える。
    final growing = weeklyGrowing;
    if (growing.isNotEmpty) {
      body.add(
        weeklyHeading(
          '残りが${repo.itemFlow!.growingWeeks}週続けて増えている',
          key: const Key('weekly-growing'),
        ),
      );
      body.add(
        weeklyCard([
          for (final g in growing)
            ListTile(
              key: Key('weekly-growing-${g.scope}'),
              contentPadding: EdgeInsets.zero,
              title: Text(g.scope == unassignedScope ? 'プロジェクト未定' : g.title),
              subtitle: Text(
                '残り ${g.weeks.where((w) => w.open != null).map((w) => '${w.open}').join(' → ')} 件',
              ),
              trailing: g.scope == unassignedScope
                  ? null
                  : const Icon(Icons.chevron_right),
              onTap: g.scope == unassignedScope
                  ? null
                  : () => widget.onNavigate('project:${g.scope}'),
            ),
        ], gap: 0),
      );
    }
    if (hinted.isNotEmpty) {
      body.add(weeklyHeading('片付いたかも'));
      body.add(
        weeklyCard([
          for (final (project, n) in hinted)
            ListTile(
              key: Key('weekly-hints-${project.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${project.title}: 片付いたかも $n件'),
              subtitle: const Text('片付いたと読めるメモがある項目です。プロジェクトの画面で確かめます'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => widget.onNavigate('project:${project.id}'),
            ),
        ], gap: 0),
      );
    }
    return body;
  }
}
