part of '../app.dart';

/// 左の並び・メニュー（狭い画面の「その他」）・下のタブ・右下の「メモを追加」と、メニューに出す件数。
extension _HubShellNavigation on _HubShellState {
  /// 左の並びの幅。窓の幅がないときは、印だけに縮める。
  static const navWidth = 224.0, railWidth = 64.0;

  /// メニューに出す件数。[fresh]（まだ見ていない件数）があれば藍と「新着」で示す。
  Widget? countBadge(String name, int count, {int fresh = 0}) {
    if (count == 0) return null;
    final look = HubLook.of(context);
    return Semantics(
      label: fresh > 0 ? '$count件、うち新着$fresh件' : '$count件',
      excludeSemantics: true,
      child: Padding(
        key: Key('badge-$name'),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Text(
          fresh > 0 ? '$count · 新着$fresh' : '$count',
          style: look.numberStyle.copyWith(
            fontWeight: fresh > 0 ? FontWeight.w600 : null,
            color: fresh > 0 ? look.acc : null,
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
    final look = HubLook.of(context);
    final collapsed = section != null && c.navCollapsed.contains(section);
    final label = Text(text, style: look.noteStyle);
    // 文字を大きくしても切れないよう、高さは中身に合わせて伸ばす。
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 16, 4, 2),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 32),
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
                        child: Container(
                          constraints: BoxConstraints(
                            minHeight: look.touch ? 48 : 0,
                          ),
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
                                color: look.sub,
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
    final look = HubLook.of(context), repo = c.repository;
    void go(String target) {
      show(target);
      if (drawer) Navigator.pop(context);
    }

    // 開いている画面の行は、少し持ち上げた面にする。
    Widget row(bool selected, Widget tile) => !selected
        ? tile
        : DecoratedBox(
            decoration: BoxDecoration(
              color: look.navOn,
              borderRadius: BorderRadius.circular(look.r1),
              boxShadow: Theme.of(context).brightness == Brightness.dark
                  ? null
                  : [
                      BoxShadow(
                        color: HubLook.shade.withValues(alpha: .12),
                        blurRadius: 2,
                        offset: const Offset(0, 1),
                      ),
                    ],
            ),
            child: Material(type: MaterialType.transparency, child: tile),
          );
    Text name(String text, bool selected) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: selected ? const TextStyle(fontWeight: FontWeight.w600) : null,
    );
    Widget mark(IconData icon, bool selected, {String? label}) => Icon(
      icon,
      size: 19,
      color: selected ? look.acc : look.sub,
      semanticLabel: label,
    );

    Widget item(
      String target,
      String label,
      IconData icon, {
      IconData? selectedIcon,
      Widget? trailing,
    }) {
      final selected = selectedPage(target);
      return row(
        selected,
        ListTile(
          key: Key('nav-$target'),
          leading: mark(selected ? selectedIcon ?? icon : icon, selected),
          title: name(label, selected),
          trailing: trailing,
          selected: selected,
          onTap: () => go(target),
        ),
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
    final side = look.touch ? 12.0 : 10.0;
    return SafeArea(
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 16, 12),
            child: Row(
              children: [
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: look.btn,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    Icons.auto_stories_outlined,
                    size: 16,
                    color: look.onBtn,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'ContextHub',
                        style: look.sectionStyle(15).copyWith(height: 1.3),
                      ),
                      if (c.location != null)
                        Text(
                          c.location!.name,
                          key: const Key('nav-vault'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: look.noteStyle.copyWith(height: 1.3),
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
                    color: look.bg,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(look.r1),
                      side: BorderSide(
                        color: page == 'search' ? look.acc : look.line2,
                      ),
                    ),
                    child: HubTap(
                      key: const Key('nav-search'),
                      radius: look.r1,
                      label: '検索',
                      selected: page == 'search',
                      onTap: () => goTo('search'),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: look.touch ? 48 : 36,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Row(
                            children: [
                              HubIcon(HubIcons.find, size: 18, color: look.sub),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  '検索',
                                  style: look.bodyStyle.copyWith(
                                    color: look.sub,
                                  ),
                                ),
                              ),
                              // 文字を大きくして入りきらないときは、切らずに縮める。
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    keyLabel(HubCommand.search.activator),
                                    maxLines: 1,
                                    style: look.numberStyle.copyWith(
                                      color: look.mute,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    key: const Key('new-memo'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 40),
                    ),
                    onPressed: composing
                        ? () => showCapture(context, c, onNavigate: show)
                        : null,
                    icon: const HubIcon(HubIcons.pen, size: 18),
                    label: const Text('メモを追加'),
                  ),
                  const SizedBox(height: 4),
                  if (canAddAction(c))
                    _navAction(
                      const Key('new-action'),
                      Icons.add_task,
                      '次の一手を追加',
                      canAct ? addAction : null,
                    ),
                  _navAction(
                    const Key('open-guided'),
                    Icons.forum_outlined,
                    '質問に答えてまとめる',
                    composing ? () => showGuided(context, c) : null,
                  ),
                ],
              ),
            ),
          Expanded(
            child: _navTiles(
              // 数は限られているので、画面の外の行も組み立てておく（キー操作や読み上げで、続けてたどれる）。
              SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(side, 4, side, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!drawer)
                      for (final (target, label, icon, selectedIcon)
                          in _HubShellState.primaryPages)
                        item(
                          target,
                          label,
                          icon,
                          selectedIcon: selectedIcon,
                          // 確認待ちは採用・却下を待つ候補、ホームは答えを待っているAIからの質問の件数。
                          trailing: attentionBadge(target),
                        ),
                    if (drawer && repo != null)
                      ListTile(
                        key: const Key('nav-guided'),
                        leading: mark(Icons.forum_outlined, false),
                        title: name('質問に答えてまとめる', false),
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
                              visualDensity: look.touch
                                  ? VisualDensity.standard
                                  : VisualDensity.compact,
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
                              icon: const HubIcon(HubIcons.plus, size: 17),
                            ),
                    ),
                    for (final project in menuProjects)
                      if (!projectsCollapsed || page == 'project:${project.id}')
                        row(
                          page == 'project:${project.id}',
                          ListTile(
                            key: Key('project-${project.id}'),
                            leading: mark(
                              repo!.isPinned(project.id)
                                  ? Icons.push_pin_outlined
                                  : project.active
                                  ? Icons.folder_outlined
                                  : Icons.folder_off_outlined,
                              page == 'project:${project.id}',
                              label: repo.isPinned(project.id) ? 'ピン留め' : null,
                            ),
                            title: name(
                              project.title,
                              page == 'project:${project.id}',
                            ),
                            // 状態は、題より薄い色で添える（行の文字の色に上書きされないよう、文字のほうに付ける）。
                            subtitle: switch (project.lifecycle != 'active'
                                ? project.lifecycleLabel
                                : project.stale(DateTime.now())
                                ? '停滞'
                                : null) {
                              final state? => Text(
                                state,
                                style: TextStyle(color: look.sub),
                              ),
                              null => null,
                            },
                            // 作業記録の下書きと、手で書き換えて止まったNOW。
                            trailing: attentionBadge('project:${project.id}'),
                            selected: page == 'project:${project.id}',
                            onTap: () => go('project:${project.id}'),
                          ),
                        ),
                    // 作成を依頼したプロジェクトは、畳んでいても出す（＋で作った結果をその場で示すため）。
                    for (final pending
                        in repo?.pendingProjectCreations ??
                            const <PendingProjectCreation>[])
                      ListTile(
                        key: Key('pending-project-${pending.projectId}'),
                        enabled: false,
                        leading: mark(Icons.create_new_folder_outlined, false),
                        title: name(pending.title, false),
                        subtitle: Text(
                          pending.state == 'accepted' ? '作成済み・同期待ち' : '作成依頼中',
                        ),
                      ),
                    // 先頭の数件に入らないプロジェクトと統合済みのプロジェクトは、一覧の画面から開く。
                    if (repo != null &&
                        (((hiddenProjects > 0 || mergedProjects > 0) &&
                                (!projectsCollapsed || allProjectsSelected)) ||
                            page == 'projects'))
                      row(
                        allProjectsSelected,
                        ListTile(
                          key: const Key('nav-projects'),
                          leading: mark(Icons.more_horiz, allProjectsSelected),
                          title: name(
                            hiddenProjects > 0
                                ? 'すべて表示（ほか$hiddenProjects件）'
                                : mergedProjects > 0
                                ? 'すべて表示（統合済み$mergedProjects件）'
                                : 'すべて表示',
                            allProjectsSelected,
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
                      ),
                    if (repo != null &&
                        listedProjects.isEmpty &&
                        !projectsCollapsed)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                        child: Text('まだありません', style: look.noteStyle),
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
          ),
          if (repo != null || c.location != null) ...[
            // 上の一覧は流れるので、設定と反映の様子との境に線を引く。
            Divider(height: 1, color: look.line),
            Padding(
              padding: EdgeInsets.fromLTRB(side, 6, side, 12),
              child: _navTiles(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    item(
                      'settings',
                      '設定',
                      Icons.settings_outlined,
                      selectedIcon: Icons.settings,
                    ),
                    if (repo != null)
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: SyncButton(
                                key: const Key('nav-sync'),
                                state: reflectionNow(c),
                                selected: page == 'intake',
                                onPressed: (at) => openSync(at, drawer: drawer),
                              ),
                            ),
                          ),
                          _lookButton(drawer: drawer),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 左の並びの行の形。指で押す端末では高く、マウスで押すMacでは詰めて、低いウインドウでもプロジェクトの一覧まで見えるようにする。
  Widget _navTiles(Widget child) {
    final look = HubLook.of(context);
    return ListTileTheme.merge(
      dense: true,
      visualDensity: VisualDensity(vertical: look.touch ? 0 : -3.5),
      minVerticalPadding: 0,
      titleTextStyle: look.bodyStyle.copyWith(height: 1.4),
      subtitleTextStyle: look.noteStyle.copyWith(fontSize: 12, height: 1.3),
      textColor: look.ink,
      iconColor: look.sub,
      selectedColor: look.ink,
      selectedTileColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.r1),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      minLeadingWidth: 19,
      horizontalTitleGap: 11,
      child: child,
    );
  }

  /// 左の並びの上に置く、控えめな操作。
  Widget _navAction(
    Key key,
    IconData icon,
    String label,
    VoidCallback? onPressed,
  ) {
    final look = HubLook.of(context);
    return TextButton.icon(
      key: key,
      style: TextButton.styleFrom(
        minimumSize: Size(0, look.touch ? 48 : 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: AlignmentDirectional.centerStart,
        foregroundColor: look.sub,
        iconColor: look.sub,
        textStyle: look.bodyStyle.copyWith(height: 1.4),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 18),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  /// 見た目の設定を開く印。
  Widget _lookButton({required bool drawer}) => Builder(
    builder: (context) => IconButton(
      key: const Key('nav-look'),
      tooltip: '見た目',
      constraints: HubLook.of(context).touch
          ? const BoxConstraints.tightFor(width: 48, height: 48)
          : null,
      onPressed: () => openLook(context, drawer: drawer),
      icon: const HubIcon(HubIcons.look, size: 18),
    ),
  );

  /// 印だけに縮めた左の並び（[railWidth]の幅）。プロジェクトなど、ここにない画面はメニューから開く。
  /// 全部は入らない低い画面（横向きのスマートフォン）では、反映の様子だけを下に残してほかを流し、
  /// 選んでいる画面の印が見えるところまで送る。
  Widget rail() {
    final look = HubLook.of(context),
        composing = c.captureWarning == null && !c.loading,
        size = look.touch ? 48.0 : 44.0,
        box = BoxConstraints.tightFor(width: size, height: size);
    Widget button(
      Key key,
      String tooltip,
      Widget icon,
      VoidCallback? onPressed, {
      bool selected = false,
      Widget? badge,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: KeepInView(
        active: selected,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: selected ? look.navOn : null,
                borderRadius: BorderRadius.circular(look.r1),
              ),
              child: Material(
                type: MaterialType.transparency,
                child: IconButton(
                  key: key,
                  tooltip: tooltip,
                  isSelected: selected,
                  constraints: box,
                  onPressed: onPressed,
                  icon: icon,
                ),
              ),
            ),
            if (badge != null)
              Positioned(right: 0, top: 2, child: IgnorePointer(child: badge)),
          ],
        ),
      ),
    );
    Widget? count(String target) {
      final n = c.attentionCount(target);
      if (n == 0) return null;
      final fresh = c.attentionFresh(target) > 0;
      return Badge(
        key: Key('badge-$target'),
        label: Text('$n'),
        backgroundColor: fresh ? look.acc : look.line2,
        textColor: fresh ? look.bg : look.ink,
      );
    }

    final settings = selectedPage('settings'),
            // ここに印のない画面（プロジェクト・ふりかえりなど）を開いている間は、メニューを選んでいる印にする。
            elsewhere =
            !settings &&
            page != 'search' &&
            page != 'intake' &&
            !_HubShellState.primaryPages.any((p) => selectedPage(p.$1));
    final top = Column(
      children: [
        button(
          const Key('nav-more'),
          'メニューを開く',
          const Icon(Icons.menu, size: 20),
          () => shellScaffold.currentState?.openDrawer(),
          selected: elsewhere,
        ),
        button(
          const Key('nav-search'),
          '検索',
          const HubIcon(HubIcons.find, size: 20),
          () => goTo('search'),
          selected: page == 'search',
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: IconButton.filled(
            key: const Key('new-memo'),
            tooltip: 'メモを追加',
            constraints: box,
            style: IconButton.styleFrom(
              backgroundColor: look.btn,
              foregroundColor: look.onBtn,
              disabledBackgroundColor: look.line,
            ),
            onPressed: composing
                ? () => showCapture(context, c, onNavigate: show)
                : null,
            icon: const HubIcon(HubIcons.pen, size: 20),
          ),
        ),
        if (canAddAction(c))
          button(
            const Key('new-action'),
            '次の一手を追加',
            const Icon(Icons.add_task, size: 20),
            canAct ? addAction : null,
          ),
        for (final (target, label, icon, selectedIcon)
            in _HubShellState.primaryPages)
          button(
            Key('nav-$target'),
            label,
            Icon(selectedPage(target) ? selectedIcon : icon, size: 20),
            () => show(target),
            selected: selectedPage(target),
            badge: count(target),
          ),
      ],
    );
    final sync = SyncButton(
      key: const Key('nav-sync'),
      state: reflectionNow(c),
      iconOnly: true,
      selected: page == 'intake',
      onPressed: openSync,
    );
    // 上に並べる印と下の3つを、流さずに置ける高さ。
    final icons =
            3 +
            (canAddAction(c) ? 1 : 0) +
            _HubShellState.primaryPages.length +
            3,
        whole = icons * (size + 4) + 28;
    return SafeArea(
      right: false,
      child: LayoutBuilder(
        builder: (context, space) {
          final low = space.maxHeight < whole;
          final list = LayoutBuilder(
            builder: (context, space) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: space.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      top,
                      Column(
                        children: [
                          button(
                            const Key('nav-settings'),
                            '設定',
                            Icon(
                              settings
                                  ? Icons.settings
                                  : Icons.settings_outlined,
                              size: 20,
                            ),
                            () => show('settings'),
                            selected: settings,
                          ),
                          if (!low) sync,
                          _lookButton(drawer: false),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          if (!low) return list;
          return Column(
            children: [
              Expanded(child: list),
              Divider(height: 1, color: look.line),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: sync,
              ),
            ],
          );
        },
      ),
    );
  }

  /// 押したボタンの位置。指で押す端末では、面を下から出すのでnull。
  Rect? _panelAnchor(BuildContext at) {
    if (HubLook.of(context).touch) return null;
    final box = at.findRenderObject()! as RenderBox,
        overlay =
            Navigator.of(
                  context,
                  rootNavigator: true,
                ).overlay!.context.findRenderObject()!
                as RenderBox;
    return box.localToGlobal(Offset.zero, ancestor: overlay) & box.size;
  }

  /// 反映の様子と、待っているものの一覧を開く。
  void openSync(BuildContext at, {bool drawer = false}) {
    final anchor = _panelAnchor(at);
    if (drawer) Navigator.pop(context);
    showSyncPanel(
      context,
      c,
      anchor: anchor,
      onNavigate: show,
      onRecord: openRecord,
    );
  }

  /// 見た目の設定を開く。
  void openLook(BuildContext at, {bool drawer = false}) {
    final anchor = _panelAnchor(at);
    if (drawer) Navigator.pop(context);
    showHubPanel(
      context,
      anchor: anchor,
      label: '見た目の設定を閉じる',
      builder: (context) {
        final look = HubLook.of(context);
        return Column(
          key: const Key('look-panel'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text('見た目', style: look.sectionStyle(15)),
            ),
            const SizedBox(height: 8),
            AppearanceControls(controller: c, name: 'panel-look'),
          ],
        );
      },
    );
  }

  /// 本文の領域に記録を開く。
  void openRecord(HubRecord record) => contentNavigator.currentState?.push(
    MaterialPageRoute<void>(
      builder: (_) => RecordView(controller: c, record: record),
    ),
  );

  /// 狭い画面の右下の「メモを追加」と、その左の小さな「次の一手を追加」。
  /// 「次の一手」の画面には足す欄があるので、小さなボタンは出さない。
  Widget memoButton() {
    final look = HubLook.of(context),
        enabled = c.captureWarning == null && !c.loading;
    final memo = FloatingActionButton.extended(
      key: const Key('new-memo'),
      heroTag: 'new-memo',
      onPressed: enabled
          ? () => showCapture(context, c, onNavigate: show)
          : null,
      backgroundColor: enabled ? look.btn : look.line,
      foregroundColor: enabled ? look.onBtn : look.mute,
      icon: const HubIcon(HubIcons.pen),
      label: const Text('メモを追加'),
    );
    if (!canAddAction(c) || page == 'next') return memo;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloatingActionButton.small(
          key: const Key('new-action'),
          heroTag: 'new-action',
          tooltip: '次の一手を追加',
          onPressed: canAct ? addAction : null,
          backgroundColor: canAct ? look.card : look.line,
          foregroundColor: canAct ? look.acc : look.mute,
          // 暗い表示では影が見えないので、枠で本文と分ける。
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(hubRadius),
            side: BorderSide(color: look.line2),
          ),
          child: const Icon(Icons.add_task),
        ),
        const SizedBox(width: 12),
        memo,
      ],
    );
  }

  /// 狭い画面の下のタブ。毎日使う4つの画面と、それ以外を開く「その他」。
  Widget bottomBar() {
    final index = _HubShellState.primaryPages.indexWhere(
      (p) => selectedPage(p.$1),
    );
    final look = HubLook.of(context);
    final bar = NavigationBar(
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
        for (final (target, label, icon, selectedIcon)
            in _HubShellState.primaryPages)
          NavigationDestination(
            key: Key('nav-$target'),
            icon: c.attentionCount(target) > 0
                ? Badge(
                    key: Key('badge-$target'),
                    label: Text('${c.attentionCount(target)}'),
                    // 新着がなければ、目立たない色にする（メニューの件数と同じ）。
                    backgroundColor: c.attentionFresh(target) > 0
                        ? look.acc
                        : look.line2,
                    textColor: c.attentionFresh(target) > 0
                        ? look.bg
                        : look.ink,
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
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: look.line)),
      ),
      child: bar,
    );
  }
}
