part of '../app.dart';

/// 設定の画面（この端末での表示・通知、Vaultの切り替え、ヘルプ）。
extension _HubShellSettings on _HubShellState {
  /// 設定。この端末での表示・通知と、Vaultの切り替え、ヘルプをまとめる。
  Widget settingsView({required bool wide}) {
    final theme = Theme.of(context);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 24, 4, 8),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    Widget group(List<Widget> children) => Card(
      child: Column(
        children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const Divider(indent: 16, endIndent: 16),
            child,
          ],
        ],
      ),
    );
    const chevron = Icon(Icons.chevron_right, size: 20);
    final has = c.repository != null;
    final device = <Widget>[
      if (has)
        SwitchListTile(
          key: const Key('confirm-complete'),
          secondary: const Icon(Icons.check_circle_outline),
          title: const Text('完了などの前に確かめる'),
          subtitle: const Text(
            'オンにすると、完了・やらない・返事待ちを外すときなどに、先に確かめます。オフなら1回で送り、間違えたら画面下の「取り消す」で戻せます',
          ),
          value: c.confirmComplete,
          onChanged: c.loading
              ? null
              : (v) => run(() => c.setConfirmComplete(v)),
        ),
      if (c.homeScreenSupported && has)
        ListTile(
          key: const Key('home-widget-settings'),
          leading: const Icon(Icons.widgets_outlined),
          title: const Text('ウィジェットの表示'),
          subtitle: const Text('ホーム画面に置いたウィジェットに出す内容'),
          trailing: chevron,
          enabled: !c.loading,
          onTap: () => showHomeWidgetSettings(context, c),
        ),
      if (c.attentionNotificationsSupported && has)
        ListTile(
          key: const Key('attention-settings'),
          leading: const Icon(Icons.notifications_none_outlined),
          title: const Text('確認することの通知'),
          subtitle: Text(c.attentionNotify ? 'オン' : 'オフ'),
          trailing: chevron,
          enabled: !c.loading,
          onTap: () => showAttentionSettings(context, c),
        ),
      if (c.attentionNotificationsSupported && has)
        ListTile(
          key: const Key('due-settings'),
          leading: const Icon(Icons.event_outlined),
          title: const Text('期日の通知'),
          subtitle: Text(c.dueNotify ? 'オン' : 'オフ'),
          trailing: chevron,
          enabled: !c.loading,
          onTap: () => showDueSettings(context, c),
        ),
      if (has && (c.preferenceSyncSupported || c.preferenceSyncEnabled))
        ListTile(
          key: const Key('preference-sync-settings'),
          leading: const Icon(Icons.devices_outlined),
          title: Text(
            c.preferenceSyncEnabled ? '好みを端末間でそろえています' : '好みを端末間でそろえる',
          ),
          subtitle: Text(
            'ピン留めと並び順・ひな形・かごの上限${c.todaySyncSupported ? '・今日やること' : ''}',
          ),
          trailing: chevron,
          enabled: !c.loading,
          onTap: () => showPreferenceSync(context, c),
        ),
    ];
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          key: const ValueKey('settings'),
          padding: EdgeInsets.fromLTRB(
            wide ? 40 : 16,
            wide ? 32 : 12,
            wide ? 40 : 16,
            40,
          ),
          children: [
            heading('Vault'),
            group([
              ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(c.location?.name ?? '未選択'),
                subtitle: Text(
                  has
                      ? '${c.repository!.projects.length}プロジェクト · ${c.repository!.recentMemos.length}件のメモ · 読み込み: ${timeLabel(c.repository!.snapshot.loadedAt)}'
                      : '手元のMarkdownを表示しています',
                  key: const Key('vault-counts'),
                ),
              ),
              if (has && c.workSwitching)
                ListTile(
                  key: const Key('work-settings'),
                  leading: const Icon(Icons.checklist_outlined),
                  title: Text(c.workActive ? '今日と次の一手' : '一覧の切り替え'),
                  subtitle: Text(c.workStatus),
                  trailing: chevron,
                  onTap: () => show('home'),
                )
              else if (has &&
                  c.remote == null &&
                  c.location?.handle != 'sample' &&
                  c.workComparison)
                ListTile(
                  key: const Key('work-trial'),
                  leading: const Icon(Icons.compare_outlined),
                  title: const Text('比較用の一覧を試す'),
                  subtitle: const Text('一時Vault専用'),
                  trailing: chevron,
                  enabled: !c.loading && !c.saving,
                  onTap: () => openWorkTrial(context, c),
                ),
              if (c.remote case final remote?
                  when c.location != null && c.location!.handle != 'sample')
                ListTile(
                  key: const Key('remote-state'),
                  leading: const Icon(Icons.sync_alt),
                  title: const Text('Mac miniとのつながり'),
                  subtitle: Text(remoteSummary(remote.status.value)),
                ),
              if (c.repository?.backup.line(DateTime.now()) case final line?)
                ListTile(
                  key: const Key('backup-line'),
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: const Text('バックアップ'),
                  subtitle: Text(line),
                ),
              if (c.remote == null)
                ListTile(
                  key: const Key('choose-vault'),
                  leading: const Icon(Icons.drive_folder_upload_outlined),
                  title: const Text('Vaultを選び直す'),
                  trailing: chevron,
                  enabled: !c.loading,
                  onTap: () => run(c.chooseVault),
                )
              else
                ListTile(
                  key: const Key('connect-remote'),
                  leading: const Icon(Icons.link),
                  title: const Text('Mac miniにつなぐ'),
                  subtitle: const Text('つなぐ先のURLと合鍵を入れ直します'),
                  trailing: chevron,
                  enabled: !c.loading,
                  onTap: () => showConnectRemote(context, c),
                ),
            ]),
            if (has) ...[
              heading('読み込み'),
              group([
                SwitchListTile(
                  key: const Key('auto-reload'),
                  secondary: const Icon(Icons.sync_outlined),
                  title: Text(
                    c.remote == null ? '同期した変更を自動で読み込む' : 'Mac miniの変更を自動で受け取る',
                  ),
                  subtitle: const Text('開いている間と、アプリに戻ったときに確かめます'),
                  value: c.autoReload,
                  onChanged: c.loading
                      ? null
                      : (v) => run(() => c.setAutoReload(v)),
                ),
                if (c.snapshotCacheSupported)
                  SwitchListTile(
                    key: const Key('keep-snapshot'),
                    secondary: const Icon(Icons.bolt_outlined),
                    title: const Text('前回読んだ内容をこの端末に残す'),
                    subtitle: const Text(
                      '次に開いたとき、変わったファイルだけを読むので早く使えます。外すと、残した内容を消します',
                    ),
                    value: c.keepSnapshot,
                    onChanged: c.loading
                        ? null
                        : (v) => run(() => c.setKeepSnapshot(v)),
                  ),
                ListTile(
                  key: const Key('load-timing'),
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('読み込みにかかった時間'),
                  subtitle: Text(loadTimingSummary(c)),
                  trailing: chevron,
                  onTap: () => showLoadTiming(context, c),
                ),
              ]),
            ],
            if (c.repository case final repo? when repo.dayStartSupported) ...[
              heading('日付'),
              group([
                ListTile(
                  key: const Key('day-start-settings'),
                  leading: const Icon(Icons.nightlight_outlined),
                  title: const Text('1日の区切り'),
                  subtitle: Text(
                    '${dayStartLabel(repo.dayStartHour)}${repo.dayStartHour == 0 ? '' : 'までは、前の日の続きとして数えます'}${repo.dayStartPending ? '・Mac miniの反映待ち' : ''}',
                  ),
                  trailing: chevron,
                  enabled: !c.loading,
                  onTap: () => _editDayStart(repo),
                ),
              ]),
            ],
            heading('見た目'),
            group([
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  child: AppearanceControls(controller: c, name: 'settings'),
                ),
              ),
            ]),
            if (device.isNotEmpty) ...[heading('この端末'), group(device)],
            heading('ヘルプ'),
            group([
              ListTile(
                key: const Key('guide'),
                leading: const Icon(Icons.help_outline),
                title: const Text('使い方を探す'),
                subtitle: const Text('できることの説明を、言葉で絞り込みます'),
                trailing: chevron,
                onTap: () => showGuide(context, c),
              ),
              if (wide)
                ListTile(
                  key: const Key('keyboard-help-button'),
                  leading: const Icon(Icons.keyboard_outlined),
                  title: const Text('キーボード操作'),
                  trailing: Text(
                    keyLabel(HubCommand.keyboardHelp.activator),
                    style: theme.textTheme.bodySmall,
                  ),
                  onTap: () => showKeyboardHelp(context),
                ),
              ListTile(
                key: const Key('error-log'),
                leading: const Icon(Icons.bug_report_outlined),
                title: const Text('不具合の記録'),
                subtitle: const Text('想定外のエラーの記録と、報告の文面'),
                trailing: chevron,
                onTap: () => showErrorLog(context, c),
              ),
              ListTile(
                key: const Key('about'),
                leading: const Icon(Icons.info_outline),
                title: const Text('このアプリについて'),
                subtitle: Text(
                  [
                    'バージョン $appVersion',
                    if (c.repository?.runStatus case final core?)
                      'Mac miniの本体 ${core.label}',
                  ].join('\n'),
                ),
                trailing: chevron,
                onTap: about,
              ),
            ]),
          ],
        ),
      ),
    );
  }

  /// 1日の区切りを選んで、Vaultの好みとして依頼する。
  Future<void> _editDayStart(HubRepository repo) async {
    final hour = await showForm<int>(
      context,
      (_) => DayStartDialog(
        current: repo.dayStartHour,
        pending: repo.dayStartPending,
      ),
    );
    if (hour == null || !mounted) return;
    final to = NoticeTarget(context);
    try {
      final result = await c.requestDayStart(hour);
      to.say(
        result.saved
            ? '1日の区切りを${dayStartLabel(hour)}にしました。Mac miniで処理されると、ほかの端末にも反映されます。'
            : unsavedNotice,
      );
    } catch (e) {
      to.failure(e);
    }
  }
}
