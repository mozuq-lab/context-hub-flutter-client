part of '../app.dart';

/// サイドバー・メニュー（狭い画面の「その他」）・下のタブ・右下の「メモを追加」と、メニューに出す件数。
extension _HubShellNavigation on _HubShellState {
  /// メニューに出す件数。[fresh]（まだ見ていない件数）があれば色と「新着」で示す。
  Widget? countBadge(String name, int count, {int fresh = 0}) {
    if (count == 0) return null;
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: fresh > 0 ? '$count件、うち新着$fresh件' : '$count件',
      excludeSemantics: true,
      child: Container(
        key: Key('badge-$name'),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: fresh > 0 ? scheme.primary : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          fresh > 0 ? '$count · 新着$fresh' : '$count',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: fresh > 0 ? scheme.onPrimary : scheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  /// [target]の画面で判断できる判断待ちの件数。
  Widget? attentionBadge(String target) => countBadge(
    target,
    c.attentionCount(target),
    fresh: c.attentionFresh(target),
  );

  /// メニューの見出し。[trailing]は見出しの右に置く小さな操作。
  /// [section]を渡すと、見出しを押して欄を畳む・開くことができる（開閉は端末に保存する）。
  /// 畳んでいる間は、欄に隠れた判断待ちの件数を[badge]で見出しに出す。
  Widget navHeading(
    String text, {
    Widget? trailing,
    String? section,
    Widget? badge,
  }) {
    final theme = Theme.of(context);
    final collapsed = section != null && c.navCollapsed.contains(section);
    final label = Text(
      text,
      style: theme.textTheme.labelMedium?.copyWith(
        fontSize: 12,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    // 文字を大きくしても切れないよう、高さは中身に合わせて伸ばす。
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 16, 4, 2),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(
          children: [
            Expanded(
              child: section == null
                  ? Padding(
                      padding: const EdgeInsets.only(left: 10),
                      child: label,
                    )
                  : Semantics(
                      button: true,
                      expanded: !collapsed,
                      child: InkWell(
                        key: Key('nav-toggle-$section'),
                        borderRadius: BorderRadius.circular(hubRadiusSmall),
                        onTap: () => c.setNavCollapsed(section, !collapsed),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                          child: Row(
                            children: [
                              Flexible(child: label),
                              const SizedBox(width: 2),
                              Icon(
                                collapsed
                                    ? Icons.chevron_right
                                    : Icons.expand_more,
                                size: 16,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              if (collapsed && badge != null) ...[
                                const SizedBox(width: 6),
                                badge,
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  /// サイドバー（広い画面）とメニュー（狭い画面の「その他」）。
  /// 毎日使う画面を上に、プロジェクトを中ほどに、ときどき使う画面を下にまとめ、設定は下端の1か所にまとめる。
  /// 狭い画面では、毎日使う画面と検索・メモの追加は下のタブと上の帯にあるので、ここには出さない。
  Widget navigation(bool drawer) {
    final scheme = Theme.of(context).colorScheme;
    final repo = c.repository;
    void go(String target) {
      show(target);
      if (drawer) Navigator.pop(context);
    }

    Widget item(
      String target,
      String label,
      IconData icon, {
      IconData? selectedIcon,
      Widget? trailing,
    }) {
      final selected = selectedPage(target);
      return ListTile(
        key: Key('nav-$target'),
        leading: Icon(selected ? selectedIcon ?? icon : icon, size: 20),
        title: Text(label),
        trailing: trailing,
        selected: selected,
        onTap: () => go(target),
      );
    }

    final composing = repo != null && c.captureWarning == null && !c.loading;
    // メニューのプロジェクトは、統合済みを除いて先頭の[menuProjectLimit]件まで（ピン留め→進行中→休止・完了の順）。
    final listedProjects =
            repo?.orderedProjects.where((p) => !p.merged).toList() ??
            const <HubProject>[],
        menuProjects = listedProjects.take(menuProjectLimit).toList(),
        menuIds = {for (final p in menuProjects) p.id},
        hiddenProjects = listedProjects.length - menuProjects.length,
        mergedProjects = (repo?.projects.length ?? 0) - listedProjects.length,
            // 一覧の画面と、メニューに出していないプロジェクトの画面では「すべて表示」を選んでいる印にする。
            allProjectsSelected =
            page == 'projects' ||
            (openProject != null &&
                !menuIds.contains(openProject) &&
                repo?.projects[openProject] != null);
    // 見出しを押して畳んだ欄は、開いている画面の行だけを残す。
    final projectsCollapsed = c.navCollapsed.contains('projects'),
        browseCollapsed = c.navCollapsed.contains('browse');
    bool shownInBrowse(String target) =>
        !browseCollapsed || selectedPage(target);
    (int, int) attentionOf(bool Function(String id) where) {
      var sum = (0, 0);
      for (final id in repo?.projects.keys ?? const <String>[]) {
        if (!where(id)) continue;
        sum = (
          sum.$1 + c.attentionCount('project:$id'),
          sum.$2 + c.attentionFresh('project:$id'),
        );
      }
      return sum;
    }

    // メニューに出していないプロジェクトの判断待ちは「すべて表示」に、畳んでいる間は見出しにまとめる。
    final hiddenAttention = attentionOf((id) => !menuIds.contains(id)),
        collapsedAttention = attentionOf(
          (id) =>
              id != openProject &&
              (menuIds.contains(id) || !allProjectsSelected),
        );
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.auto_stories_outlined,
                    size: 17,
                    color: scheme.onPrimary,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ContextHub',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                      if (c.location != null)
                        Text(
                          c.location!.name,
                          key: const Key('nav-vault'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontSize: 11.5, height: 1.3),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (!drawer && repo != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 検索は入力欄の形にして、いつでも探せることを示す。
                  Material(
                    color: scheme.surfaceContainerLowest,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(hubRadiusSmall),
                      side: BorderSide(
                        color: page == 'search'
                            ? scheme.primary
                            : scheme.outlineVariant,
                      ),
                    ),
                    child: InkWell(
                      key: const Key('nav-search'),
                      borderRadius: BorderRadius.circular(hubRadiusSmall),
                      onTap: () => goTo('search'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '検索',
                                style: TextStyle(
                                  fontSize: 14,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Text(
                              keyLabel(HubCommand.search.activator),
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.outline,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('new-memo'),
                    onPressed: composing
                        ? () => showCapture(context, c, onNavigate: show)
                        : null,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('メモを追加'),
                  ),
                  const SizedBox(height: 2),
                  if (canAddAction(c))
                    TextButton.icon(
                      key: const Key('new-action'),
                      style: TextButton.styleFrom(
                        alignment: Alignment.centerLeft,
                        foregroundColor: scheme.onSurfaceVariant,
                      ),
                      onPressed: canAct ? addAction : null,
                      icon: const Icon(Icons.add_task, size: 18),
                      label: const Text('次の一手を追加'),
                    ),
                  TextButton.icon(
                    key: const Key('open-guided'),
                    style: TextButton.styleFrom(
                      alignment: Alignment.centerLeft,
                      foregroundColor: scheme.onSurfaceVariant,
                    ),
                    onPressed: composing ? () => showGuided(context, c) : null,
                    icon: const Icon(Icons.forum_outlined, size: 18),
                    label: const Text('質問に答えてまとめる'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListTileTheme.merge(
              // 項目を詰めて、低いウインドウでもプロジェクトの一覧まで見えるようにする。
              dense: true,
              visualDensity: const VisualDensity(vertical: -2),
              minVerticalPadding: 0,
              titleTextStyle: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(fontWeight: FontWeight.w500),
              subtitleTextStyle: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontSize: 11.5, height: 1.3),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(hubRadiusSmall),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
              minLeadingWidth: 20,
              horizontalTitleGap: 12,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 12),
                children: [
                  if (!drawer)
                    for (final (target, label, icon, selectedIcon)
                        in _HubShellState.primaryPages)
                      item(
                        target,
                        label,
                        icon,
                        selectedIcon: selectedIcon,
                        // 確認待ちは、採用・却下を待つ候補の件数。
                        trailing: target == 'review'
                            ? attentionBadge('review')
                            : null,
                      ),
                  if (drawer && repo != null)
                    ListTile(
                      key: const Key('nav-guided'),
                      leading: const Icon(Icons.forum_outlined, size: 20),
                      title: const Text('質問に答えてまとめる'),
                      enabled: c.captureWarning == null && !c.loading,
                      onTap: () async {
                        Navigator.pop(context);
                        await showGuided(context, c);
                      },
                    ),
                  navHeading(
                    'プロジェクト',
                    section: 'projects',
                    badge: countBadge(
                      'projects-collapsed',
                      collapsedAttention.$1,
                      fresh: collapsedAttention.$2,
                    ),
                    trailing: repo == null
                        ? null
                        : IconButton(
                            key: const Key('new-project'),
                            tooltip: '新しいプロジェクト',
                            visualDensity: VisualDensity.compact,
                            iconSize: 18,
                            onPressed:
                                !c.loading &&
                                    !c.saving &&
                                    c.error == null &&
                                    c.captureWarning == null
                                ? () async {
                                    if (drawer) Navigator.pop(context);
                                    await showProjectCreate(context, c);
                                  }
                                : null,
                            icon: const Icon(Icons.add),
                          ),
                  ),
                  for (final project in menuProjects)
                    if (!projectsCollapsed || page == 'project:${project.id}')
                      ListTile(
                        key: Key('project-${project.id}'),
                        leading: Icon(
                          repo!.isPinned(project.id)
                              ? Icons.push_pin_outlined
                              : project.active
                              ? Icons.folder_outlined
                              : Icons.folder_off_outlined,
                          size: 19,
                          semanticLabel: repo.isPinned(project.id)
                              ? 'ピン留め'
                              : null,
                        ),
                        title: Text(
                          project.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: project.lifecycle != 'active'
                            ? Text(project.lifecycleLabel)
                            : project.stale(DateTime.now())
                            ? const Text('停滞')
                            : null,
                        // 作業記録の下書きと、手で書き換えて止まったNOW。
                        trailing: attentionBadge('project:${project.id}'),
                        selected: page == 'project:${project.id}',
                        onTap: () => go('project:${project.id}'),
                      ),
                  // 作成を依頼したプロジェクトは、畳んでいても出す（＋で作った結果をその場で示すため）。
                  for (final pending
                      in repo?.pendingProjectCreations ??
                          const <PendingProjectCreation>[])
                    ListTile(
                      key: Key('pending-project-${pending.projectId}'),
                      enabled: false,
                      leading: const Icon(
                        Icons.create_new_folder_outlined,
                        size: 19,
                      ),
                      title: Text(
                        pending.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        pending.state == 'accepted' ? '作成済み・同期待ち' : '作成依頼中',
                      ),
                    ),
                  // 先頭の数件に入らないプロジェクトと統合済みのプロジェクトは、一覧の画面から開く。
                  if (repo != null &&
                      (((hiddenProjects > 0 || mergedProjects > 0) &&
                              (!projectsCollapsed || allProjectsSelected)) ||
                          page == 'projects'))
                    ListTile(
                      key: const Key('nav-projects'),
                      leading: const Icon(Icons.more_horiz, size: 19),
                      title: Text(
                        hiddenProjects > 0
                            ? 'すべて表示（ほか$hiddenProjects件）'
                            : mergedProjects > 0
                            ? 'すべて表示（統合済み$mergedProjects件）'
                            : 'すべて表示',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      // メニューに出していないプロジェクトの判断待ちは、ここにまとめて数える。
                      trailing: countBadge(
                        'projects',
                        hiddenAttention.$1,
                        fresh: hiddenAttention.$2,
                      ),
                      selected: allProjectsSelected,
                      onTap: () => go('projects'),
                    ),
                  if (repo != null &&
                      listedProjects.isEmpty &&
                      !projectsCollapsed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Text(
                        'まだありません',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  navHeading('見直す・調べる', section: 'browse'),
                  // 畳んでいる間も、開いている画面の行だけは残す。
                  if (shownInBrowse('digest'))
                    item('digest', 'ふりかえり', Icons.event_note_outlined),
                  if (shownInBrowse('days'))
                    item('days', '日付から振り返る', Icons.calendar_month_outlined),
                  // いつかやるは、一覧に行があるとき（または開いている間）だけメニューに出す。
                  // 空のうちは、項目の「…」やアイデアの画面から置くと現れる。
                  if (((repo?.somedayEntries.isNotEmpty ?? false) ||
                          page == 'someday') &&
                      shownInBrowse('someday'))
                    item('someday', 'いつかやる', Icons.inventory_2_outlined),
                  if (shownInBrowse('ideas'))
                    item('ideas', 'アイデア', Icons.lightbulb_outline),
                  if (shownInBrowse('people'))
                    item('people', '人', Icons.people_outline),
                  // 最近開いたものは、履歴があるとき（または開いている間）だけメニューに出す。
                  if ((c.recents.isNotEmpty || page == 'recents') &&
                      shownInBrowse('recents'))
                    item('recents', '最近開いたもの', Icons.history),
                  // 記録に聞くは、本体が対応しているとき（または問いがあるとき）だけメニューに出す。
                  if ((repo?.intakeFeatures.ask == true ||
                          (repo?.asks.isNotEmpty ?? false) ||
                          page == 'ask') &&
                      shownInBrowse('ask'))
                    item('ask', '記録に聞く', Icons.question_answer_outlined),
                  // 調べてまとめるは、本体で有効にしているとき（または依頼があるとき）だけメニューに出す。
                  if ((repo?.intakeFeatures.research == true ||
                          (repo?.researches.isNotEmpty ?? false) ||
                          page == 'research') &&
                      shownInBrowse('research'))
                    item('research', '調べてまとめる', Icons.travel_explore),
                  // 文脈かごは、記録を入れたとき（または開いている間）だけメニューに出す。
                  if ((c.basket.ids.isNotEmpty || page == 'basket') &&
                      shownInBrowse('basket'))
                    item(
                      'basket',
                      c.basket.ids.isNotEmpty
                          ? '文脈かご（${c.basket.ids.length}）'
                          : '文脈かご',
                      Icons.shopping_basket_outlined,
                    ),
                ],
              ),
            ),
          ),
          if (repo != null || c.location != null)
            DecoratedBox(
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: ListTileTheme.merge(
                dense: true,
                visualDensity: const VisualDensity(vertical: -2),
                minVerticalPadding: 0,
                titleTextStyle: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w500),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(hubRadiusSmall),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                minLeadingWidth: 20,
                horizontalTitleGap: 12,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                  child: Column(
                    children: [
                      // 保存と反映は、この端末で保存を確かめられていない操作があるときだけ件数を出す。
                      if (repo != null)
                        item(
                          'intake',
                          '保存と反映',
                          Icons.sync_outlined,
                          trailing: countBadge('intake', c.pending.length),
                        ),
                      item(
                        'settings',
                        '設定',
                        Icons.settings_outlined,
                        selectedIcon: Icons.settings,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 狭い画面の右下の「メモを追加」と、その左の小さな「次の一手を追加」。
  /// 横に並べる（縦に重ねると、一覧の末尾の行と案内に重なる高さが増える）。
  /// 押せないとき（読込中・保存の確認情報を読めないとき）は薄く示す。次の一手は、本体が行動の追加に対応しているときだけ出す。
  Widget memoButton() {
    final scheme = Theme.of(context).colorScheme;
    final enabled = c.captureWarning == null && !c.loading;
    final off = scheme.onSurface.withValues(alpha: .38);
    final memo = FloatingActionButton.extended(
      key: const Key('new-memo'),
      heroTag: 'new-memo',
      onPressed: enabled
          ? () => showCapture(context, c, onNavigate: show)
          : null,
      backgroundColor: enabled ? null : scheme.surfaceContainerHighest,
      foregroundColor: enabled ? null : off,
      icon: const Icon(Icons.edit_outlined),
      label: const Text('メモを追加'),
    );
    if (!canAddAction(c)) return memo;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloatingActionButton.small(
          key: const Key('new-action'),
          heroTag: 'new-action',
          tooltip: '次の一手を追加',
          onPressed: canAct ? addAction : null,
          backgroundColor: canAct
              ? scheme.surfaceContainerHigh
              : scheme.surfaceContainerHighest,
          foregroundColor: canAct ? scheme.primary : off,
          child: const Icon(Icons.add_task),
        ),
        const SizedBox(width: 12),
        memo,
      ],
    );
  }

  /// 狭い画面の下のタブ。毎日使う4つの画面と、それ以外を開く「その他」。
  Widget bottomBar() {
    final index = _HubShellState.primaryPages.indexWhere((p) => selectedPage(p.$1));
    final reviewCount = c.attentionCount('review'),
        reviewFresh = c.attentionFresh('review');
    return NavigationBar(
      key: const Key('bottom-bar'),
      selectedIndex: index < 0 ? _HubShellState.primaryPages.length : index,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      onDestinationSelected: (i) {
        // 本文の領域に選択肢の一覧などを開いている間は、ほかの画面へ移らない（サイドバー以外の移動と同じ扱い）。
        if (!idle) return;
        if (i == _HubShellState.primaryPages.length) {
          shellScaffold.currentState?.openDrawer();
        } else {
          show(_HubShellState.primaryPages[i].$1);
        }
      },
      destinations: [
        for (final (target, label, icon, selectedIcon) in _HubShellState.primaryPages)
          NavigationDestination(
            key: Key('nav-$target'),
            icon: target == 'review' && reviewCount > 0
                ? Badge(
                    key: const Key('badge-review'),
                    label: Text('$reviewCount'),
                    // 新着がなければ、目立たない色にする（メニューの件数と同じ）。
                    backgroundColor: reviewFresh > 0
                        ? null
                        : Theme.of(context).colorScheme.surfaceContainerHighest,
                    textColor: reviewFresh > 0
                        ? null
                        : Theme.of(context).colorScheme.onSurface,
                    child: Icon(icon),
                  )
                : Icon(icon),
            selectedIcon: Icon(selectedIcon),
            label: label,
          ),
        const NavigationDestination(
          key: Key('nav-more'),
          icon: Icon(Icons.menu),
          label: 'その他',
        ),
      ],
    );
  }
}
