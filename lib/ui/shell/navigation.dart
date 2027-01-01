part of '../app.dart';

/// 左の並び（広い画面）と下のタブ（狭い画面）、そこから開く反映の様子と見た目の面。
extension _HubShellNavigation on _HubShellState {
  /// 左の並びの幅。窓の幅がないときは、印だけに縮める。
  static const navWidth = 224.0, railWidth = 64.0;

  /// 左の並びに名前を出すプロジェクトの数。ほかは「プロジェクト」の画面から開く。
  static const projectLimit = 5;

  /// 主な画面の印。
  static const _icons = {
    'home': HubIcons.sun,
    'review': HubIcons.review,
    'next': HubIcons.next,
    'recent': HubIcons.record,
    'projects': HubIcons.project,
  };

  /// 左の並び。書くボタン、主な画面、プロジェクトの名前を上から並べ、反映の様子・表示の更新・見た目の印をいちばん下に付けておく。
  /// Tabは、ボタン・画面の一覧・下の帯のそれぞれに1回だけ止まり、中は矢印で動く。
  Widget sideMenu() {
    final look = HubLook.of(context), repo = c.repository!;
    final now = hubNow(),
        // 前のメモから日が空いているプロジェクトは、後ろに薄く並ぶ（ピン留めしたものは先頭のまま）。
        projects = repo.actionableProjects
            .take(projectLimit)
            .toList();
    return SafeArea(
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            // 数は限られているので、画面の外の行も組み立てておく（キー操作や読み上げで、続けてたどれる）。
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 18, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _writeButton(),
                  const SizedBox(height: 16),
                  FocusBlock(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final target in hubMainPages) ...[
                          if (target != hubMainPages.first)
                            const SizedBox(height: 1),
                          _menuItem(target),
                        ],
                        for (final p in projects) ...[
                          const SizedBox(height: 1),
                          _menuProject(p, now),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Divider(height: 1, color: look.line),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: FocusBlock(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?_failures(),
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _syncButton(),
                        ),
                      ),
                      RefreshDisplayButton(c),
                      _lookButton(),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// メモを書くボタン。[icon]なら印だけにする。
  Widget _writeButton({bool icon = false}) {
    final look = HubLook.of(context),
        onPressed = canCompose ? () => unawaited(write()) : null;
    if (icon) {
      return IconButton.filled(
        key: const Key('new-memo'),
        tooltip: '書く',
        constraints: _iconBox(look),
        style: IconButton.styleFrom(
          backgroundColor: look.btn,
          foregroundColor: look.onBtn,
          disabledBackgroundColor: look.line,
        ),
        onPressed: onPressed,
        icon: const HubIcon(HubIcons.pen, size: 20),
      );
    }
    return FilledButton(
      key: const Key('new-memo'),
      style: FilledButton.styleFrom(
        minimumSize: Size(0, look.touch ? 48 : 40),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      onPressed: onPressed,
      child: Row(
        children: [
          const HubIcon(HubIcons.pen, size: 20),
          const SizedBox(width: 9),
          const Expanded(child: Text('書く', maxLines: 1)),
          // キーボードのない端末では、キーを書いても役に立たない。
          if (usesCommandKey)
            ExcludeSemantics(
              child: Text(
                keyLabel(HubCommand.newMemo.activator),
                style: look.numberStyle.copyWith(
                  color: look.onBtn.withValues(alpha: .85),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 選んでいるものの地（少し持ち上げた面）。
  Widget _menuFace(bool selected, Widget child) {
    final look = HubLook.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: selected ? look.navOn : null,
        borderRadius: BorderRadius.circular(look.r1),
        boxShadow: !selected || Theme.of(context).brightness == Brightness.dark
            ? null
            : [
                BoxShadow(
                  color: HubLook.shade.withValues(alpha: .12),
                  blurRadius: 2,
                  offset: const Offset(0, 1),
                ),
              ],
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }

  /// 主な画面の1行。「確認」には、1件ずつ答えるものの数を添える。
  Widget _menuItem(String target) {
    final look = HubLook.of(context),
        name = hubPageTitles[target]!,
        count = target == 'review' ? c.confirmCount : 0,
            // 名前を並べているプロジェクトを開いている間は、その行を選んでいる印にする。
            selected =
            section == target && !_projectShown;
    return _menuFace(
      selected,
      HubTap(
        key: Key('nav-$target'),
        radius: look.r1,
        selected: selected,
        label: count > 0 ? '$name、$count件' : name,
        onTap: () => show(target),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 34),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              children: [
                HubIcon(
                  _icons[target]!,
                  size: 20,
                  color: selected ? look.acc : look.sub,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: look.rowStyle.copyWith(
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                ),
                if (count > 0)
                  Text(
                    '$count',
                    key: Key('badge-$target'),
                    style: look.numberStyle,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// プロジェクトの名前の1行。日が空いているものは、薄くして、最後に動いた日を添える。
  Widget _menuProject(HubProject project, DateTime now) {
    final look = HubLook.of(context),
        target = 'project:${project.id}',
        selected = page == target,
        idle = project.stale(now)
            ? '${daysAgo(project.lastActivityAt!, now)}日前'
            : null;
    return _menuFace(
      selected,
      HubTap(
        key: Key('project-${project.id}'),
        radius: look.r1,
        selected: selected,
        label: idle == null ? project.title : '${project.title}、最後に動いたのは$idle',
        onTap: () => show(target),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 30),
          child: Padding(
            // 名前の左端を、画面の名前の左端にそろえる。
            padding: const EdgeInsets.fromLTRB(40, 3, 10, 3),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    project.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: look.bodyStyle.copyWith(
                      height: 1.4,
                      fontWeight: selected ? FontWeight.w600 : null,
                      color: idle == null || selected ? null : look.sub,
                    ),
                  ),
                ),
                if (idle != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(idle, style: look.numberStyle),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 開いているプロジェクトの名前を、左の並びに出しているか。印だけに縮めているときと、下のタブでは出さない。
  bool get _projectShown =>
      openProject != null &&
      MediaQuery.sizeOf(context).width >= hubRoomyWindow &&
      (c.repository?.actionableProjects
              .take(projectLimit)
              .any((p) => p.id == openProject) ??
          false);

  /// 失敗があるときに出す1行。押すと「確認」の先頭に、手当ての仕方と一緒に出る。[icon]なら印だけにする。
  Widget? _failures({bool icon = false}) {
    final look = HubLook.of(context), count = c.reflection.failures;
    if (count == 0) return null;
    const mark = AlertMark();
    final face = HubTap(
      key: const Key('nav-failures'),
      radius: look.r1,
      label: '失敗 $count件。確認を開く',
      onTap: showFailures,
      child: icon
          ? SizedBox.fromSize(
              size: _iconBox(look).smallest,
              child: const Center(child: mark),
            )
          : ConstrainedBox(
              constraints: BoxConstraints(minHeight: look.touch ? 48 : 32),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    mark,
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '失敗 $count件',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: look.numberStyle.copyWith(color: look.shu),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
    return icon
        ? Tooltip(
            message: '失敗 $count件',
            excludeFromSemantics: true,
            child: face,
          )
        : Align(alignment: AlignmentDirectional.centerStart, child: face);
  }

  /// 反映の様子。失敗は、上の行に分けて出す。
  Widget _syncButton({bool icon = false}) => SyncButton(
    key: const Key('nav-sync'),
    state: c.reflection,
    failures: false,
    iconOnly: icon,
    labelLines: 2,
    selected: page == 'intake',
    onPressed: openSync,
  );

  /// 見た目と、ほかの設定を開く印。
  Widget _lookButton() {
    final look = HubLook.of(context);
    return Builder(
      builder: (context) => IconButton(
        key: const Key('nav-look'),
        tooltip: '見た目と設定',
        isSelected: page == 'settings',
        constraints: look.touch ? _iconBox(look) : null,
        onPressed: () => openLook(context),
        icon: HubIcon(
          HubIcons.look,
          size: 18,
          color: page == 'settings' ? look.acc : null,
        ),
      ),
    );
  }

  /// 印だけのボタンの大きさ。
  static BoxConstraints _iconBox(HubLook look) =>
      BoxConstraints.tight(Size.square(look.touch ? 48 : 44));

  /// 印だけに縮めた左の並び（[railWidth]の幅）。プロジェクトの名前は出さない。
  /// 全部は入らない低い画面（横向きのスマートフォン）では、失敗と反映の様子を下に残してほかを流し、
  /// 選んでいる画面の印が見えるところまで送る。
  Widget rail() {
    final look = HubLook.of(context),
        box = _iconBox(look),
        size = box.maxWidth,
        failures = _failures(icon: true);
    Widget item(String target) {
      final name = hubPageTitles[target]!,
          selected = section == target,
          count = target == 'review' ? c.confirmCount : 0;
      return KeepInView(
        active: selected,
        child: Tooltip(
          message: name,
          excludeFromSemantics: true,
          child: _menuFace(
            selected,
            HubTap(
              key: Key('nav-$target'),
              radius: look.r1,
              selected: selected,
              label: count > 0 ? '$name、$count件' : name,
              onTap: () => show(target),
              child: SizedBox.square(
                dimension: size,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    HubIcon(
                      _icons[target]!,
                      size: 20,
                      color: selected ? look.acc : look.sub,
                    ),
                    if (count > 0)
                      Positioned(
                        left: size / 2 + 3,
                        top: 3,
                        child: _countMark(
                          target,
                          count,
                          around: selected ? look.navOn : look.side,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final top = Column(
      children: [
        _writeButton(icon: true),
        const SizedBox(height: 16),
        FocusBlock(
          child: Column(
            children: [
              for (final target in hubMainPages) ...[
                if (target != hubMainPages.first) const SizedBox(height: 4),
                item(target),
              ],
            ],
          ),
        ),
      ],
    );
    final sync = _syncButton(icon: true);
    // 上に並べる印と下の印を、流さずに置ける高さ。
    final icons = hubMainPages.length + 4 + (failures == null ? 0 : 1),
        whole = icons * (size + 4) + 18 + 12 + 16;
    return SafeArea(
      right: false,
      child: LayoutBuilder(
        builder: (context, space) {
          final low = space.maxHeight < whole,
              state = [?failures, sync, RefreshDisplayButton(c)];
          final list = LayoutBuilder(
            builder: (context, space) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: space.maxHeight),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 18, 0, 12),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      top,
                      FocusBlock(
                        child: Column(
                          children: [if (!low) ...state, _lookButton()],
                        ),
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
                child: FocusBlock(child: Column(children: state)),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 印の右上に重ねる件数。[around]は、印と分けて見せるための縁の色（後ろの地の色）。
  Widget _countMark(String name, int count, {required Color around}) {
    final look = HubLook.of(context);
    return Container(
      key: Key('badge-$name'),
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: look.btn,
        borderRadius: BorderRadius.circular(9),
        boxShadow: [BoxShadow(color: around, spreadRadius: 2)],
      ),
      child: Text(
        '$count',
        textScaler: TextScaler.noScaling,
        style: look.numberStyle.copyWith(
          fontSize: 12,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: look.onBtn,
        ),
      ),
    );
  }

  /// 狭い画面の下のタブ。主な画面と、まん中の書くボタン。「次の一手」は、「今日」の中で切り替える。
  Widget tabBar() {
    final look = HubLook.of(context), current = section;
    Widget tab(String target, int flex) {
      final name = hubPageTitles[target]!,
          selected = current == target || target == 'home' && current == 'next',
          count = target == 'review' ? c.confirmCount : 0,
          color = selected ? look.acc : look.sub;
      return Expanded(
        flex: flex,
        child: HubTap(
          key: Key('nav-$target'),
          radius: look.r1,
          selected: selected,
          label: count > 0 ? '$name、$count件' : name,
          // 本文の領域に選択肢の一覧などを開いている間は、ほかの画面へ移らない。
          onTap: () {
            if (idle) show(target);
          },
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (selected)
                Positioned(
                  top: 0,
                  child: Container(
                    width: 28,
                    height: 3,
                    decoration: BoxDecoration(
                      color: look.acc,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      HubIcon(_icons[target]!, size: 24, color: color),
                      if (count > 0)
                        Positioned(
                          left: 19,
                          top: -7,
                          child: _countMark(target, count, around: look.bg),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  // 幅が足りないとき（文字を大きくしているときなど）は、切らずに縮める。
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      name,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: hubGothic,
                        fontFamilyFallback: hubGothicFallback,
                        fontFeatures: hubPalt,
                        fontSize: 12,
                        height: 1.3,
                        fontWeight: selected ? FontWeight.w600 : null,
                        color: color,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      key: const Key('tab-bar'),
      color: look.bg,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: look.line)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: SizedBox(
              height: 64,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  tab('home', 10),
                  tab('review', 10),
                  SizedBox(
                    width: 64,
                    child: Center(
                      child: IconButton.filled(
                        key: const Key('new-memo'),
                        tooltip: '書く',
                        constraints: const BoxConstraints.tightFor(
                          width: 54,
                          height: 54,
                        ),
                        style: IconButton.styleFrom(
                          shape: const CircleBorder(),
                          backgroundColor: look.btn,
                          foregroundColor: look.onBtn,
                          disabledBackgroundColor: look.line,
                        ),
                        onPressed: canCompose
                            ? () {
                                if (idle) unawaited(write());
                              }
                            : null,
                        icon: const HubIcon(HubIcons.pen, size: 24),
                      ),
                    ),
                  ),
                  tab('projects', 12),
                  tab('recent', 8),
                ],
              ),
            ),
          ),
        ),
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
  void openSync(BuildContext at) => showSyncPanel(
    context,
    c,
    anchor: _panelAnchor(at),
    onNavigate: show,
    onFailures: showFailures,
  );

  /// 見た目の設定と、ほかの設定への入口を開く。どのVaultを開いているかも、ここで確かめられる。
  void openLook(BuildContext at) => showHubPanel(
    context,
    anchor: _panelAnchor(at),
    label: '見た目と設定を閉じる',
    builder: (context) {
      final look = HubLook.of(context), vault = c.location?.name;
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
          const SizedBox(height: 12),
          Divider(height: 1, color: look.line),
          const SizedBox(height: 8),
          if (vault != null)
            Text(
              '開いているVault: $vault',
              key: const Key('nav-vault'),
              style: look.noteStyle,
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HubLink(
              'ほかの設定',
              key: const Key('nav-settings'),
              onPressed: () {
                Navigator.pop(context);
                show('settings');
              },
            ),
          ),
        ],
      );
    },
  );
}
