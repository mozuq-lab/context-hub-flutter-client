part of '../app.dart';

/// キーボード・Macのメニューバーからの操作と、「このアプリについて」。
extension _HubShellMenus on _HubShellState {
  /// キーボード・メニューからの操作。ボタンと同じ条件で受け付ける。
  Future<void> command(HubCommand command) async {
    if (!idle) return;
    switch (command) {
      case HubCommand.newMemo:
        if (canCompose) await showCapture(context, c, onNavigate: show);
      case HubCommand.newAction:
        if (canAct) {
          await addAction();
        } else if (canCompose && !c.saving && !canAddAction(c)) {
          // 一覧とメニューには載っている操作なので、何も起きないままにしない。
          notice(context, _HubShellState._noActionAdd);
        }
      case HubCommand.guided:
        if (canCompose) await showGuided(context, c);
      case HubCommand.search:
        goTo('search');
      case HubCommand.reload:
        if (canReload) await run(c.reload);
      case HubCommand.copyContext:
        await copyContext();
      case HubCommand.settings:
        // Vaultを読めていないときは、ようこそ画面（Vaultを選ぶ・サンプル）から進める。
        if (c.repository != null) show('settings');
      case HubCommand.keyboardHelp:
        await showKeyboardHelp(context);
      case HubCommand.guide:
        await showGuide(context, c);
    }
  }

  /// プロジェクト画面の「別のAIに渡す文章をコピー」と同じ確認を経てコピーする。
  Future<void> copyContext() async {
    final id = openProject;
    if (c.repository == null || c.loading) return;
    if (id == null) {
      notice(context, 'プロジェクトを開いてからコピーしてください。');
      return;
    }
    try {
      final text = await c.context(id);
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) notice(context, '別のAIに渡す文章をコピーしました');
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// Macのメニューバー。項目とキーは画面のショートカットと同じ表から作る。
  List<PlatformMenuItem> menus() {
    final has = c.repository != null;
    PlatformMenuItem item(HubCommand command, bool enabled) => PlatformMenuItem(
      label: command.label,
      shortcut: command.activator,
      onSelected: enabled ? () => this.command(command) : null,
    );
    PlatformMenuItem provided(PlatformProvidedMenuItemType type) =>
        PlatformProvidedMenuItem(type: type);
    bool hasMenu(PlatformProvidedMenuItemType type) =>
        PlatformProvidedMenuItem.hasMenu(type);
    // 入力欄などフォーカスのある部品へ、標準の編集操作をそのまま渡す。
    PlatformMenuItem edit(
      String label,
      LogicalKeyboardKey key,
      Intent intent, {
      bool shift = false,
    }) => PlatformMenuItem(
      label: label,
      shortcut: primaryKey(key, shift: shift),
      onSelected: () {
        final target = FocusManager.instance.primaryFocus?.context;
        if (target != null) Actions.maybeInvoke(target, intent);
      },
    );
    return [
      PlatformMenu(
        label: 'ContextHub',
        menus: [
          PlatformMenuItemGroup(
            members: [
              PlatformMenuItem(
                label: 'ContextHub Clientについて',
                onSelected: () {
                  if (idle) about();
                },
              ),
            ],
          ),
          PlatformMenuItemGroup(
            members: [item(HubCommand.settings, has)],
          ),
          if (hasMenu(PlatformProvidedMenuItemType.servicesSubmenu))
            PlatformMenuItemGroup(
              members: [provided(PlatformProvidedMenuItemType.servicesSubmenu)],
            ),
          PlatformMenuItemGroup(
            members: [
              for (final type in [
                PlatformProvidedMenuItemType.hide,
                PlatformProvidedMenuItemType.hideOtherApplications,
                PlatformProvidedMenuItemType.showAllApplications,
              ])
                if (hasMenu(type)) provided(type),
            ],
          ),
          if (hasMenu(PlatformProvidedMenuItemType.quit))
            provided(PlatformProvidedMenuItemType.quit),
        ],
      ),
      PlatformMenu(
        label: 'ファイル',
        menus: [
          PlatformMenuItemGroup(
            members: [
              item(HubCommand.newMemo, canCompose),
              item(HubCommand.newAction, canAct),
              item(HubCommand.guided, canCompose),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              item(HubCommand.reload, canReload),
              item(
                HubCommand.copyContext,
                has && openProject != null && !c.loading,
              ),
            ],
          ),
        ],
      ),
      // 独自のメニューバーは標準の「編集」を置き換えるため、入力欄の編集操作を同じキーで並べ直す。
      PlatformMenu(
        label: '編集',
        menus: [
          PlatformMenuItemGroup(
            members: [
              edit(
                '取り消す',
                LogicalKeyboardKey.keyZ,
                const UndoTextIntent(SelectionChangedCause.keyboard),
              ),
              edit(
                'やり直す',
                LogicalKeyboardKey.keyZ,
                const RedoTextIntent(SelectionChangedCause.keyboard),
                shift: true,
              ),
            ],
          ),
          PlatformMenuItemGroup(
            members: [
              edit(
                'カット',
                LogicalKeyboardKey.keyX,
                const CopySelectionTextIntent.cut(
                  SelectionChangedCause.keyboard,
                ),
              ),
              edit(
                'コピー',
                LogicalKeyboardKey.keyC,
                CopySelectionTextIntent.copy,
              ),
              edit(
                'ペースト',
                LogicalKeyboardKey.keyV,
                const PasteTextIntent(SelectionChangedCause.keyboard),
              ),
              edit(
                'すべてを選択',
                LogicalKeyboardKey.keyA,
                const SelectAllTextIntent(SelectionChangedCause.keyboard),
              ),
            ],
          ),
        ],
      ),
      PlatformMenu(
        label: '移動',
        menus: [
          for (var i = 0; i < shortcutPages.length; i++)
            PlatformMenuItem(
              label: shortcutPages[i].$2,
              shortcut: pageActivator(i),
              onSelected: has ? () => goTo(shortcutPages[i].$1) : null,
            ),
        ],
      ),
      PlatformMenu(
        label: 'ウインドウ',
        menus: [
          for (final type in [
            PlatformProvidedMenuItemType.minimizeWindow,
            PlatformProvidedMenuItemType.zoomWindow,
            PlatformProvidedMenuItemType.toggleFullScreen,
          ])
            if (hasMenu(type)) provided(type),
        ],
      ),
      PlatformMenu(
        label: 'ヘルプ',
        menus: [
          item(HubCommand.guide, true),
          item(HubCommand.keyboardHelp, true),
        ],
      ),
    ];
  }

  /// このアプリについて。Flutter の showAboutDialog は題名に閉じるボタンを置けないので、
  /// ほかのダイアログと同じ形（右上に閉じるボタン）で同じ内容を出す。
  void about() {
    const name = 'ContextHub Client', legalese = 'MIT License · mozuq-lab';
    showDialog<void>(
      context: context,
      builder: (dialog) => HubAlertDialog(
        key: const Key('about-dialog'),
        title: const Text(name),
        onClose: () => Navigator.pop(dialog),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('バージョン $appVersion'),
            const SizedBox(height: 12),
            Text(legalese, style: noteStyle(dialog)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => showLicensePage(
              context: dialog,
              applicationName: name,
              applicationVersion: appVersion,
              applicationLegalese: legalese,
            ),
            child: const Text('ライセンスを表示'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  /// 画面全体のショートカット。Macではメニューバーにも同じ操作を並べる。
  Widget keyboard(Widget child) {
    final shortcuts = Shortcuts(
      shortcuts: hubShortcuts(),
      child: Actions(
        actions: {
          HubCommandIntent: CallbackAction<HubCommandIntent>(
            onInvoke: (intent) {
              command(intent.command);
              return null;
            },
          ),
          GoToPageIntent: CallbackAction<GoToPageIntent>(
            onInvoke: (intent) {
              goTo(intent.page);
              return null;
            },
          ),
        },
        child: Focus(
          focusNode: shellFocus,
          autofocus: true,
          skipTraversal: true,
          child: child,
        ),
      ),
    );
    return defaultTargetPlatform == TargetPlatform.macOS
        ? PlatformMenuBar(menus: menus(), child: shortcuts)
        : shortcuts;
  }
}
