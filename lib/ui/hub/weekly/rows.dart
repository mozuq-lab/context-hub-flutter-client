part of '../weekly_page.dart';

/// 週次レビューの段で使う、点検の行の選び方と、行・面・見出しの部品。
extension HubWeeklyRows on HubViewState {
  /// 点検の一覧の行のうち、今の項目一覧で[keep]に合う項目（片付いた行・状態が変わった行は除く）。
  /// プロジェクトの項目はNOWの行と一緒に、プロジェクト未定の行動は項目だけを返す。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> weeklyRows(
    List<WeeklyItem> rows,
    bool Function(NowItemRef item, WeeklyItem row) keep,
  ) {
    final result = <(WeeklyItem, HubProject?, NowEntry?, NowItemRef)>[];
    for (final w in rows) {
      if (w.scope == unassignedScope) {
        final item = currentItem(unassignedScope, w.key);
        if (item != null && !item.resolved && keep(item, w)) {
          result.add((w, null, null, item));
        }
        continue;
      }
      final project = repo.projects[w.scope];
      if (project == null || !project.active || project.merged) continue;
      final entry = project
          .entriesWithSource(w.section)
          .where((e) => project.itemOf(e)?.key == w.key)
          .firstOrNull;
      final item = entry == null ? null : project.itemOf(entry);
      if (item != null && !item.resolved && keep(item, w)) {
        result.add((w, project, entry, item));
      }
    }
    return result;
  }

  /// 点検の行。置き場の名前（と[head]）の下に、次の一手の画面と同じ行と操作を出す。
  Widget weeklyRow(
    (WeeklyItem, HubProject?, NowEntry?, NowItemRef) row, {
    String? head,
  }) {
    final (w, project, entry, item) = row;
    final place = project == null
        ? 'プロジェクト未定'
        : '${project.title}${w.section == 'open' ? '・未解決' : ''}';
    return Column(
      key: Key('weekly-row-${w.key.substring(0, 12)}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        InkWell(
          onTap: project == null
              ? null
              : () => widget.onNavigate('project:${project.id}'),
          child: Text(
            head == null ? place : '$place · $head',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
        if (project != null && entry != null)
          nowEntry(project, w.section, entry, const {}, top: 2)
        else
          unassignedOwnRow(item, top: 2),
      ],
    );
  }

  /// 長く残っている項目（期日・連絡待ち・いつかやるを付けたものは除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> get weeklyLingering =>
      weeklyRows(
        repo.weeklyReview?.lingering ?? const [],
        (i, _) =>
            !i.waiting &&
            !i.someday &&
            !i.scheduled &&
            !i.progressing &&
            !i.promised &&
            !i.delegated,
      );

  /// 止まった取りかかり中（印を外した・ひとことを書き直して動き出した・片付けた項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)>
  get weeklyStalledProgress => weeklyRows(
    repo.weeklyReview?.progressStale ?? const [],
    (i, _) =>
        !i.waiting &&
        !i.someday &&
        !i.delegated &&
        !blockedNow(i) &&
        progressStale(i, hubToday(), progressStaleDays),
  );

  /// 動きのない「AIに任せた」項目（印を外した・作業要約で名指しされて動いた・片付けた項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)>
  get weeklyDelegatedStale => weeklyRows(
    repo.weeklyReview?.delegatedStale ?? const [],
    (i, _) =>
        i.delegated &&
        waitingDays(delegationMoved(i), hubToday()) >= delegationStaleDays,
  );

  /// 期日のない「頼まれたこと」（印を外した・期日を付けた・片付けた項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)>
  get weeklyPromiseUndated => weeklyRows(
    repo.weeklyReview?.promiseUndated ?? const [],
    (i, _) =>
        i.promised &&
        i.due == null &&
        waitingDays(i.promiseSince!, hubToday()) >= promiseUndatedDays,
  );

  /// 決めかねている問い（選択肢を外した・片付けた項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> get weeklyUndecided =>
      weeklyRows(
        repo.weeklyReview?.undecided ?? const [],
        (i, _) => i.choosing,
      );

  /// 連絡待ちの行（印を外した項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> get weeklyWaiting =>
      weeklyRows(
        repo.weeklyReview?.waiting ?? const [],
        (i, _) => i.waiting && !i.promised && !i.delegated,
      );

  /// 期日の行（期日を付け直した・連絡待ちやいつかやるにした項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> get weeklyDated =>
      weeklyRows(
        repo.weeklyReview?.dated ?? const [],
        // 次の回を待っている定例は、本体の週次レビューも期日の行に入れない（古い本体の一覧や、反映前に今の回を片付けた項目を除く）。
        (i, w) =>
            !i.waiting &&
            !i.someday &&
            i.due == w.date &&
            !awaitingRound(i, hubToday()),
      );

  /// 「目安」の期日を過ぎたままの項目（付け直した・外した・必ずに変えた・いつかやるへ移した項目は除く）。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> get weeklySoftLate =>
      weeklyRows(
        repo.weeklyReview?.softLate ?? const [],
        (i, w) =>
            !i.waiting &&
            !i.someday &&
            i.due == w.date &&
            i.firmness == 'soft' &&
            repo.scheduleRequestIdFor(i.key) == null,
      );

  /// 続いていない定例（本体が項目一覧に付けた直近の回の続き具合で、見送りが続く・完了が少ない定例）。
  /// いつかやる・連絡待ちの項目と、「そのまま」を依頼済みの項目は除く。見送りが長く続いている順。
  List<(WeeklyItem, HubProject?, NowEntry?, NowItemRef)> get weeklyLagging {
    WeeklyItem row(String scope, String section, NowItemRef i) => WeeklyItem(
      scope: scope,
      key: i.key,
      section: section,
      label: i.label,
      text: i.text,
      date: i.due ?? '',
    );
    bool keep(NowItemRef i) =>
        i.lagging &&
        !i.someday &&
        !i.waiting &&
        repo.roundKeepRequestIdFor(i.key) == null &&
        // 日付の依頼・完了などの報告が反映待ちの項目は、本体が「そのまま」を断るので出さない。
        repo.scheduleRequestIdFor(i.key) == null &&
        repo.itemRequestIdFor(i.key) == null;
    final rows = <(WeeklyItem, HubProject?, NowEntry?, NowItemRef)>[
      for (final project in repo.projects.values)
        if (project.active && !project.merged)
          for (final section in const ['next', 'open'])
            for (final entry in project.entriesWithSource(section))
              if (project.itemOf(entry) case final item?
                  when !item.resolved && keep(item))
                (row(project.id, section, item), project, entry, item),
      for (final item in repo.unassignedOwnActions)
        if (keep(item)) (row(unassignedScope, 'next', item), null, null, item),
    ];
    // 本体の週次レビュー（lagging_repeats）と同じ順: 見送りの連続が長い順、完了の割合が低い順、置き場、項目キー。
    double ratio(ItemRounds? r) =>
        r == null || r.recent.isEmpty ? 0 : r.done / r.recent.length;
    rows.sort((a, b) {
      final ra = a.$4.rounds, rb = b.$4.rounds;
      final streak = (rb?.skipStreak ?? 0).compareTo(ra?.skipStreak ?? 0);
      if (streak != 0) return streak;
      final done = ratio(ra).compareTo(ratio(rb));
      if (done != 0) return done;
      final scope = a.$1.scope.compareTo(b.$1.scope);
      return scope != 0 ? scope : a.$1.key.compareTo(b.$1.key);
    });
    return rows;
  }

  /// 残りが続けて増えている進行中のプロジェクトとプロジェクト未定（本体の増えた・片付けたの推移から）。
  List<FlowScope> get weeklyGrowing => [
    for (final s in repo.itemFlow?.scopes ?? const <FlowScope>[])
      if (s.growing)
        if (s.scope == unassignedScope ||
            (repo.projects[s.scope]?.active == true &&
                repo.projects[s.scope]?.merged == false))
          s,
  ];

  /// 次の一手も連絡待ちもない進行中のプロジェクト（足した行動が反映待ちのものは除く）。
  List<HubProject> get weeklyEmptyProjects => [
    for (final p in repo.weeklyReview?.projects ?? const <WeeklyProject>[])
      if (p.empty)
        if (repo.projects[p.id] case final project?
            when project.active &&
                !project.merged &&
                project.nextCount == 0 &&
                project.waitingEntries('next').isEmpty &&
                project.waitingEntries('open').isEmpty)
          project,
  ];

  /// 停滞している進行中のプロジェクト（長く止まっている順）。本体の点検の一覧と同じ日数（`project_stale_days`）で判断する。
  List<HubProject> get weeklyStaleProjects =>
      [
        for (final p in repo.weeklyReview?.projects ?? const <WeeklyProject>[])
          if (p.stale)
            if (repo.projects[p.id] case final project?
                when project.active && !project.merged)
              project,
      ]..sort(
        (a, b) => (a.lastActivityAt ?? DateTime(0)).compareTo(
          b.lastActivityAt ?? DateTime(0),
        ),
      );

  /// プロジェクトを1行で示し、次の一手を足す・状態を変える操作を添える（次の一手がない・停滞しているプロジェクト）。
  Widget weeklyProjectRow(HubProject project, DateTime now, {String? note}) =>
      KeyedSubtree(
        key: Key('weekly-project-${project.id}'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            InkWell(
              onTap: () => widget.onNavigate('project:${project.id}'),
              child: Text(
                project.title,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            Text(
              note ?? projectStatusLine(project, now),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            // 望む結果を添え、再開するか・休止か・完了かを判断しやすくする。
            if (project.outcomeLines.isNotEmpty)
              Text(
                '望む結果: ${project.outcomeLines.join(' / ')}',
                key: Key('weekly-outcome-${project.id}'),
                style: Theme.of(context).textTheme.bodySmall,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (repo.intakeFeatures.actions)
                  OutlinedButton.icon(
                    key: Key('weekly-add-${project.id}'),
                    style: compactOutlinedStyle(context),
                    onPressed: busy || c.composing
                        ? null
                        : () => addAction(project: project),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('次の一手を追加'),
                  ),
                if (project.definitionHash != null)
                  OutlinedButton(
                    key: Key('weekly-status-${project.id}'),
                    style: compactOutlinedStyle(context),
                    onPressed:
                        busy ||
                            c.composing ||
                            repo.projectStatusRequestIdFor(project.id) != null
                        ? null
                        : () => changeStatus(project),
                    child: Text(
                      repo.projectStatusRequestIdFor(project.id) != null
                          ? '状態の変更を依頼済み'
                          : '休止・完了にする',
                    ),
                  ),
              ],
            ),
          ],
        ),
      );

  /// 週次レビューの段の行を1枚の面にまとめる。行の間に線を引き、操作がどの行のものかを分かりやすくする。
  /// 1行で完結する行（ListTile）は、上下の余白を足さない（[gap]を0にする）。
  Widget weeklyCard(List<Widget> rows, {double gap = 12}) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 14, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: dividedRows(rows, gap: gap),
      ),
    ),
  );

  Widget weeklyHeading(String text, {Key? key}) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Text(
      text,
      key: key,
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(fontWeight: FontWeight.w700),
    ),
  );
}
