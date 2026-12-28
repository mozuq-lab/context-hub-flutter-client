part of '../controller.dart';

/// この端末から保存したメモの進み具合の知らせ、今日の3つ、Androidのホーム画面ウィジェット、
/// 判断待ちの件数・既読と通知（確認待ち・期日）。
extension HubControllerHomeState on HubController {
  // ---- この端末から保存したメモの進み具合（アプリを開いている間だけ。どこにも保存しない） ----
  static const _maxTracked = 50;

  /// 段階が進んだことの知らせがあるか。
  bool get hasCaptureNotices => _notices.isNotEmpty;

  /// 段階が進んだことの知らせを受け取り、空にする。
  List<CaptureNotice> takeCaptureNotices() {
    final out = List<CaptureNotice>.of(_notices);
    _notices.clear();
    return out;
  }

  void _track(CaptureResult result) {
    if (!result.saved) return;
    _tracked[result.requestId] = CaptureStage.saved;
    while (_tracked.length > _maxTracked) {
      _tracked.remove(_tracked.keys.first);
    }
  }

  /// 読み込んだ記録で、保存したメモの段階が進んだかを確かめる。整理済み・受け付けられなかったものは見届けて外す。
  void _syncProgress() {
    final repo = repository;
    if (repo == null) return;
    for (final e in _tracked.entries.toList()) {
      final stage = captureStage(repo, e.key);
      if (stage.index <= e.value.index) continue;
      _notices.add(CaptureNotice(e.key, stage));
      if (stage == CaptureStage.organized || stage == CaptureStage.failed) {
        _tracked.remove(e.key);
      } else {
        _tracked[e.key] = stage;
      }
    }
  }

  // ---- 今日の3つ（端末ごと・Vaultごと。Vaultには書かない） ----
  // settings.jsonの`today`に、Vaultのidentityごとの今日選んだ項目と、持ち越しの確認を保存する。
  static const _maxTodayVaults = 6;

  /// 今日の3つ。日付が変わっていれば、片付いていない項目を持ち越しの確認へ回した状態を返す
  /// （保存は次に設定を書くとき。読むたびに持ち越しの日数は増えない）。
  TodayFocus get today {
    final stored = TodayFocus.fromJson(_today[location?.identity ?? '']);
    final repo = repository;
    if (repo == null) return stored;
    return stored.rollOver(
      hubToday(),
      (p) => todayOpen(repo, p, since: stored.date),
    );
  }

  /// 日付が変わった後の状態を記録へ反映する。記録が変わったらtrue（設定の保存が要る）。
  bool _syncToday() {
    final target = location;
    if (target == null || repository == null) return false;
    final stored = _today[target.identity];
    if (stored == null) return false;
    final next = today;
    if (jsonEncode(next.toJson()) == jsonEncode(stored)) return false;
    _putToday(target.identity, next);
    return true;
  }

  void _putToday(String identity, TodayFocus value) {
    // いま使っているVaultを最後に置き、古いVaultの分から手放す。
    _today.remove(identity);
    if (!value.isEmpty) _today[identity] = value.toJson();
    while (_today.length > _maxTodayVaults) {
      _today.remove(_today.keys.first);
    }
  }

  Future<void> _saveToday(
    TodayFocus Function(TodayFocus current) change,
  ) async {
    final target = location;
    if (target == null || repository == null) {
      throw StateError('先にVaultを選んでください。');
    }
    await _loadSeen();
    final before = Map<String, dynamic>.from(_today);
    _putToday(target.identity, change(today));
    try {
      await _writeSettings();
    } catch (_) {
      // 保存できなかった選択を、保存できたように見せない。
      _today = before;
      _changed();
      throw StateError('今日の3つを保存できませんでした。もう一度お試しください。');
    }
    _changed();
  }

  /// 次の一手・未解決の項目を、今日の3つに加える（[on]がfalseなら外す）。
  /// 持ち越しの確認にある項目を加えると、「今日も続ける」として持ち越しから移す。
  Future<void> setToday(String projectId, String itemKey, bool on) async {
    if (!on) return _saveToday((t) => t.remove(itemKey));
    final repo = repository;
    // プロジェクト未定の行は、本体の項目一覧（_unassigned）から選ぶ。
    if (projectId == unassignedScope) {
      final item = repo?.unassignedItems
          .where((i) => i.key == itemKey)
          .firstOrNull;
      if (item == null || item.resolved) {
        throw StateError('この行は片付いたか、一覧から見つかりません。再読込して確かめてください。');
      }
      return _saveToday((t) => t.add(TodayPick.unassigned(item)));
    }
    final project = repo?.projects[projectId];
    final item = project?.nowItems.where((i) => i.key == itemKey).firstOrNull;
    if (project == null || item == null || item.resolved) {
      throw StateError('この項目は片付いたか、現状から見つかりません。再読込して確かめてください。');
    }
    await _saveToday((t) => t.add(TodayPick.of(project, item)));
  }

  /// 持ち越しの確認から外す（今日はやらない）。
  Future<void> dropCarried(String itemKey) =>
      _saveToday((t) => t.remove(itemKey));

  /// 持ち越しの確認をすべて外す。
  Future<void> clearCarried() => _saveToday((t) => t.clearCarry());

  HomeWidgetSettings get homeWidget =>
      HomeWidgetSettings.fromJson(_homeWidgets[location?.identity]);
  bool get homeScreenSupported => access.homeScreenSupported;

  /// 読込済みの記録が変わったら、ウィジェットに出す内容を渡し直す。
  /// 読込中と再読込の失敗では前の内容を残し、表示できる記録がなくなったら内容を消す。
  void _syncHomeWidget() {
    if (!access.homeScreenSupported) return;
    final repo = repository;
    if (repo == null && loading) return;
    String? content;
    if (repo != null) {
      try {
        content = encodeHomeWidget(
          homeWidgetContent(repo, settings: homeWidget, focus: today.picks),
        );
      } catch (_) {
        content = null;
      }
    }
    if (_homeWidgetEverSent && content == _homeWidgetSent) return;
    _homeWidgetEverSent = true;
    _homeWidgetSent = content;
    // 表示の更新に失敗しても、アプリの操作は続ける。
    access.updateHomeWidget(content).catchError((Object _) {});
  }

  /// ウィジェットの表示設定を変える。設定は端末に保存する。
  Future<void> setHomeWidget(HomeWidgetSettings settings) async {
    final target = location;
    if (target == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    if (settings == const HomeWidgetSettings()) {
      _homeWidgets.remove(target.identity);
    } else {
      _homeWidgets[target.identity] = settings.toJson();
    }
    await _writeSettings();
    _changed();
  }

  bool get attentionNotificationsSupported =>
      access.attentionNotificationsSupported;

  /// [page]で判断できる判断待ちの件数。
  int attentionCount(String page) =>
      attention.where((i) => i.page == page).length;

  /// [page]の判断待ちのうち、まだその画面で見ていない件数。
  int attentionFresh(String page) =>
      attention.where((i) => i.page == page && !_attention.seen(i)).length;

  /// 通知から開く画面。直近に届いた判断待ち（なければ、まだ見ていない判断待ち）を判断できる画面で、
  /// どちらもなければ確認待ちの一覧。
  String get attentionLanding {
    final fresh = attention.where((i) => !_attention.seen(i)).toList();
    return fresh
            .where((i) => _attentionArrived.contains(i.key))
            .firstOrNull
            ?.page ??
        fresh.firstOrNull?.page ??
        'review';
  }

  /// 読み込んだ判断待ちを既読の記録へ反映する。記録が変わったらtrue（設定の保存が要る）。
  bool _syncAttention() {
    final repo = repository, target = location;
    if (repo == null || target == null) return false;
    _attentionFor = repo;
    var complete = false;
    try {
      attention = attentionItems(repo);
      complete = attentionComplete(repo);
    } catch (_) {
      // 件数を作れなくても、閲覧と操作は続ける。
      attention = const [];
      return false;
    }
    if (_attention.identity == target.identity) {
      final arrived = _attention.unknown(attention);
      if (arrived.isNotEmpty) {
        _attentionArrived = {for (final i in arrived) i.key};
      }
    } else {
      _attentionArrived = const {};
    }
    // アプリで件数を出したので、端末に出ている通知は消す。失敗しても操作は続ける。
    if (access.attentionNotificationsSupported) {
      access.clearAttentionNotification().catchError((Object _) {});
    }
    final next = _attention.sync(
      target.identity,
      attention,
      visible: _shown ? _visiblePage : null,
      // 同期の途中や読取の失敗で判断待ちが欠けて見えるときは、見つからない記録を消さない。
      prune: complete,
    );
    if (next == _attention) return false;
    _attention = next;
    return true;
  }

  /// Macのドックのアイコンに判断待ちの件数を出す。読込中と再読込の失敗では前の件数を残す。
  void _syncDockBadge() {
    if (!access.dockBadgeSupported) return;
    if (repository == null && loading) return;
    final count = repository == null ? 0 : attention.length;
    if (count == _dockBadgeSent) return;
    _dockBadgeSent = count;
    // 表示の更新に失敗しても、アプリの操作は続ける。
    access.setDockBadge(count).catchError((Object _) {});
  }

  /// ウインドウが見えるようになった・隠れたことを伝える。見えるようになったら、開いている画面のものを既読にする。
  Future<void> setShown(bool shown) async {
    if (_shown == shown) return;
    _shown = shown;
    if (shown) await showPage(_visiblePage);
  }

  /// 開いている画面を伝える。その画面で判断できるものは見たものとして既読にする。
  Future<void> showPage(String page) async {
    _visiblePage = page;
    errorLog.page = page;
    final next = _attention.markSeen(page, attention);
    if (next == _attention) return;
    _attention = next;
    try {
      await _writeSettings();
    } catch (_) {
      // 既読の記録に失敗しても閲覧は続ける。
    }
    _changed();
  }

  /// 確認待ちの通知の設定を変える。有効にできなかった（端末で通知が許可されていない）ときはfalse。
  Future<bool> setAttentionNotify(bool enabled) async {
    if (location == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    if (!await _switchNotifications('attention', enabled)) return false;
    attentionNotify = enabled;
    attentionNotifyBlocked = false;
    await _writeSettings();
    _changed();
    return true;
  }

  /// 期日の通知の設定を変える。有効にできなかった（端末で通知が許可されていない）ときはfalse。
  Future<bool> setDueNotify(bool enabled) async {
    if (location == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    if (!await _switchNotifications('due', enabled)) return false;
    dueNotify = enabled;
    dueNotifyBlocked = false;
    await _writeSettings();
    _changed();
    return true;
  }

  /// 有効にしている通知の種類。[change]の種類だけを入れ替えて数える。
  Set<String> _notifyKinds([String? change, bool enabled = false]) => {
    if (change == 'attention' ? enabled : attentionNotify) 'attention',
    if (change == 'due' ? enabled : dueNotify) 'due',
  };

  /// [kind]の通知を切り替える。数時間おきの確認は2種類で共有するため、もう一方の通知を
  /// 使っている間は、無効にしても確認の登録を残し、[kind]の出ている通知だけを消す。
  /// 有効にするときは、許可がまだなら端末の許可画面を出す。許可されなければfalse。
  Future<bool> _switchNotifications(String kind, bool enabled) async {
    final active = _notifyKinds(kind, enabled);
    if (enabled) {
      final ok = await access.setAttentionNotifications(
        enabled: true,
        request: true,
        kind: kind,
        active: active,
      );
      // 許可画面で許可されたら、もう一方の「許可されていない」表示も確かめ直す。
      if (ok) await _recheckBlocked(kind == 'attention' ? 'due' : 'attention');
      return ok;
    }
    final rest = active.firstOrNull;
    if (rest == null) {
      await access.setAttentionNotifications(
        enabled: false,
        kind: kind,
        active: const {},
      );
    } else {
      // 残る種類だけを確認の対象として伝え直す（残る種類も止められていれば、確認の登録を消す）。
      final ok = await access.setAttentionNotifications(
        enabled: true,
        kind: rest,
        active: active,
      );
      _setBlocked(rest, !ok);
      await access.clearAttentionNotification(kind: kind);
    }
    return true;
  }

  /// [kind]の通知が有効で「許可されていない」と示しているとき、許可を確かめ直す。
  Future<void> _recheckBlocked(String kind) async {
    final blocked = kind == 'attention'
        ? attentionNotifyBlocked
        : dueNotifyBlocked;
    if (!blocked || !_notifyKinds().contains(kind)) return;
    try {
      final ok = await access.setAttentionNotifications(
        enabled: true,
        kind: kind,
        active: _notifyKinds(),
      );
      _setBlocked(kind, !ok);
    } catch (_) {
      // 確かめられなくても、切り替えは続ける。
    }
  }

  void _setBlocked(String kind, bool blocked) {
    if (kind == 'attention') {
      attentionNotifyBlocked = blocked;
    } else {
      dueNotifyBlocked = blocked;
    }
  }

  /// 起動のたびに一度、設定が有効なら数時間おきの確認を登録し直す（端末の再起動で消えるため）。
  void _ensureAttentionSchedule() {
    if (_attentionScheduleChecked) return;
    _attentionScheduleChecked = true;
    if (!access.attentionNotificationsSupported) return;
    final active = _notifyKinds();
    for (final kind in active) {
      access
          .setAttentionNotifications(enabled: true, kind: kind, active: active)
          .then((granted) {
            if (granted || _disposed || !_notifyKinds().contains(kind)) return;
            // 端末の設定で通知を止められている。設定の画面で知らせる。
            _setBlocked(kind, true);
            _notifyListeners();
          })
          .catchError((Object _) {});
    }
  }
}
