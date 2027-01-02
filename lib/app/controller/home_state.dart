part of '../controller.dart';

/// 反映の様子と「確認」の件数、この端末から保存したメモの進み具合の知らせ、今日やること、Androidのホーム画面ウィジェット、
/// 端末の通知（確認すること・期日）。
extension HubControllerHomeState on HubController {
  // ---- 反映の様子と、「確認」の件数 ----

  /// いまの反映の様子。サンプルを開いている間は、Mac miniがないので遅れを数えない。
  Reflection get reflection => repository == null
      ? const Reflection()
      : Reflection.of(
          repository!,
          mine: (s) => ownRequests.containsKey(s.id),
          missed: withdrawnRequests
              .where(
                (w) =>
                    DateTime.now().difference(w.at) < Reflection.missedFor &&
                    withdrawnTooLate(w),
              )
              .length,
          // 読み直している間も、前に確かめた時刻のまま示す（遅れの知らせが、読み直すたびに消えないように）。
          checkedAt: location?.handle == 'sample' ? null : confirmedAt,
        );

  /// 聞いたことに、本体が次の反映を待たずに答えるか（受付の見張りが動いていて、答えるところまで続けるとき）。
  bool get answersSoon {
    final watch = repository?.runStatus?.watch;
    return watch != null &&
        watch.running &&
        watch.answers &&
        DateTime.now().difference(watch.checkedAt) < Reflection.quietAfter;
  }

  /// 記録が変わらなくても、時刻だけで変わる表示（今日の日付で決まるものと、反映の様子）。
  Object get _clock => (hubToday(), reflection.flow);

  /// 「確認」の画面で1件ずつ答えるものの数。左の並び・下のタブ・Macのドック・ウィジェットに、同じ数を出す。
  int get confirmCount => repository == null
      ? 0
      : confirmCardsOf(
          repository!,
          reflection: reflection,
          now: hubNow(),
          workSwitching: workSwitching,
        ).length;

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
      if (stage.index >= CaptureStage.organized.index) {
        _tracked.remove(e.key);
      } else {
        _tracked[e.key] = stage;
      }
    }
  }

  // ---- 今日やること（端末の設定に、Vaultごとに持つ） ----
  // settings.jsonの`today`に、Vaultのidentityごとの今日選んだ項目と、持ち越しの確認を保存する。
  // 好みを端末間でそろえているときは、本人が変えるたびに送り、ほかの端末で後から決めたものを取り込む（preferences.dart）。
  static const _maxTodayVaults = 6;

  /// 今日やること。日付が変わっていれば、片付いていない項目を持ち越しの確認へ回した状態を返す
  /// （保存は次に設定を書くとき。読むたびに持ち越しの日数は増えない）。
  TodayFocus get today {
    final stored = TodayFocus.fromJson(_today[location?.identity ?? '']),
        repo = repository,
        date = stored.date;
    if (repo == null) return stored;
    // 足したばかりだったものは、一覧に載っていれば、その項目の選択にしてから日付を確かめる。
    final settled = stored.settle((p) => settledPick(repo, p)),
            // ほかの端末で決めたもので、その日を締めてあれば、残っているものは「明日も」と答えたもの。
            closed =
            settled.inferKeep && date != null && repo.dayClosed(date);
    // 区切りが分からない間（起動してすぐに本体の一覧を読めなかったなど）は、いちばん遅い区切りでも日付が変わるまで、残りにしない。
    if (!repo.dayStartKnown && date == dayOf(DateTime.now(), dayStartMax)) {
      return settled;
    }
    return (closed ? settled.keepAll() : settled).rollOver(
      hubToday(),
      (p) => todayOpen(repo, p, since: stored.sinceOf(p)),
    );
  }

  /// 日付が変わった後の状態を記録へ反映する。記録が変わったらtrue（設定の保存が要る）。
  ///
  /// 日付が変わって残りになっただけでは、ほかの端末へ送らない（どの端末でも同じように決まり、送ると、ほかの端末で選んだものに
  /// 後から勝ってしまう）。選んだものの行の名前が変わったとき（文の編集・引き取り・移動）だけは、途中の行を見ていない端末では
  /// 引き直せないので、いまの名前を送り直す。選び直したのではないので、ほかの端末で選んだものには負けるようにする。
  bool _syncToday() {
    final target = location;
    if (workSwitching || target == null || repository == null) return false;
    final stored = _today[target.identity];
    if (stored == null) return false;
    final next = today;
    if (jsonEncode(next.toJson()) == jsonEncode(stored)) return false;
    try {
      _putToday(target.identity, next);
    } on StateError {
      // 容量を超えても前の記録は失わず、日付の判定は表示のたびに行う。
      return false;
    }
    if (TodayFocus.fromJson(stored).renamedIn(next)) {
      _markPreference(todayGroup, chosen: false);
    }
    return true;
  }

  void _putToday(String identity, TodayFocus value) {
    // 設定にはほかのVaultの分も残す。容量や保存先の数を超えても、古い項目を黙って消さない。
    final next = {..._today}..remove(identity);
    if (!value.isEmpty) next[identity] = value.toJson();
    final bytes = utf8.encode(jsonEncode(next)).length;
    if (next.length > _maxTodayVaults ||
        (bytes > HubControllerSeen._settingsBudget &&
            bytes > utf8.encode(jsonEncode(_today)).length)) {
      todayStorageProblem = next.length > _maxTodayVaults
          ? '「今日やること」を保存できるVaultの数が上限に達しました。別のVaultで選択を外してください。'
          : '「今日やること」が端末の設定の容量を超えました。項目を減らしてから、もう一度お試しください。';
      throw StateError(todayStorageProblem!);
    }
    todayStorageProblem = null;
    _today = next;
  }

  /// 今日やることを変えて、端末に保存する。好みを端末間でそろえているときは、選んだものが変わったら（1日を締める[closing]・締めを
  /// 取り消す[reopening]ときは、変わらなくても。ほかの端末にも「明日も」と答えたことが伝わるように）、少し待ってほかの端末へも送る。
  ///
  /// 選んだものや順番を変えていないとき（前の日の残りを外す・締める）は、選び直したのではないので、ほかの端末で選んだものには負けるように
  /// する（まだ届いていない選択を、空の一覧などで消さない）。
  ///
  /// 決めた日時（[TodayFocus.at]）は、選んだものが変わったら、いまにする。締める・締めを取り消すときは、[change]が決める。
  /// 締めたことをまだ送らないうちに取り消して、締める前の選択（`before`）に戻るなら、版も締める前に戻す（締めなかったのと同じ）。
  Future<void> _saveToday(
    TodayFocus Function(TodayFocus current) change, {
    bool closing = false,
    ({TodayFocus? before})? reopening,
  }) async {
    final target = location;
    if (target == null || repository == null) {
      throw StateError('先にVaultを選んでください。');
    }
    await _loadSeen();
    if (workSwitching) throw StateError(oldItemMessage);
    final identity = target.identity,
        before = Map<String, dynamic>.from(_today),
        version = _preferenceTime(todayGroup, identity),
        unsent = _dirtyOf(identity).contains(todayGroup),
        now = today,
        next = change(now),
        chosen = !next.samePicks(now),
        answered = closing || reopening != null,
        closed = _closedToday;
    _putToday(
      identity,
      chosen && !answered ? next.decided(DateTime.now().toUtc()) : next,
    );
    final bool sharing;
    if (reopening?.before case final back?
        when next.sameChoice(back) &&
            closed != null &&
            closed.vault == identity &&
            closed.at == version &&
            unsent &&
            _preferenceOperation(identity, todayGroup) == null) {
      sharing = closed.unsent;
      _setPreferenceState(identity, todayGroup, closed.before, dirty: sharing);
    } else {
      sharing =
          (answered ? !now.isEmpty || !next.isEmpty : !next.sameChoice(now)) &&
          _markPreference(todayGroup, chosen: chosen);
    }
    _closedToday = closing
        ? (
            vault: identity,
            at: _preferenceTime(todayGroup, identity),
            before: version,
            unsent: unsent,
          )
        : null;
    try {
      await _writeSettings();
    } catch (e) {
      // 保存できなかった選択を、保存できたように見せない。
      _today = before;
      _setPreferenceState(identity, todayGroup, version, dirty: unsent);
      _closedToday = closed;
      _changed();
      if (e is StateError && e.message == HubControllerSeen.settingsTooLarge) {
        rethrow;
      }
      throw StateError('今日やることを保存できませんでした。もう一度お試しください。');
    }
    _changed();
    if (sharing) _schedulePreferenceSend();
  }

  /// 項目のキーを頼りに上または下へ動かし、順番も他の端末に伝える。
  Future<void> moveToday(String itemKey, int by) =>
      _saveToday((t) => t.move(itemKey, by));

  bool Function(TodayPick) _openIn(TodayFocus focus) {
    final repo = repository;
    return (p) => repo == null || todayOpen(repo, p, since: focus.sinceOf(p));
  }

  /// [focus]に、まだ片付いていないものが残っているか（片付いた残りは、画面に出ていない）。
  bool _remains(TodayFocus focus) =>
      [...focus.picks, ...focus.carry].any(_openIn(focus));

  Future<void> _addPick(TodayPick pick) => _saveToday((t) {
    final date = t.date;
    // 締めた日には、追加した項目に「明日も」を付ける。ほかの端末から届いた選択の印は変えない。
    return t.add(pick, tomorrow: date != null && repository!.dayClosed(date));
  });

  /// 次の一手・未解決の項目を、今日やることに加える（[on]がfalseなら外す）。
  /// 持ち越しの確認にある項目を加えると、「今日も続ける」として持ち越しから移す。
  Future<void> setToday(String projectId, String itemKey, bool on) async {
    if (!on) return _saveToday((t) => t.remove(itemKey));
    // 足したばかりで、まだ一覧に載っていない残りは、そのまま移す。
    final adding = today.carry
        .where((p) => p.itemKey == itemKey && p.request != null)
        .firstOrNull;
    if (adding != null) return _addPick(adding);
    final repo = repository;
    // プロジェクト未定の行は、本体の項目一覧（_unassigned）から選ぶ。
    final item =
        (projectId == unassignedScope
                ? repo?.unassignedItems
                : repo?.projects[projectId]?.nowItems)
            ?.where((i) => i.key == itemKey)
            .firstOrNull;
    if (item == null || item.resolved) {
      throw StateError('この項目は、片付いたか、一覧から見つかりません。読み直して確かめてください。');
    }
    await _addPick(TodayPick.of(projectId, item));
  }

  /// 「今日」の画面で足した文（足した依頼が[requestId]）を、今日やることに加える。一覧に載ったら、その項目の選択に置き換わる。
  Future<void> addToday(String requestId, String text) =>
      _addPick(TodayPick.added(requestId, text));

  /// 足した依頼を取り消したら、今日やることからも外す。端末の設定に書けなくても、取り消しそのものは済んでいるので続ける。
  Future<void> _dropAdded(String requestId) async {
    final added = [
      for (final p in [...today.picks, ...today.carry])
        if (p.request == requestId) p.itemKey,
    ];
    for (final key in added) {
      try {
        await _saveToday((t) => t.remove(key));
      } catch (_) {}
    }
  }

  /// [day]を締めて、今日やることと前の日の残りのうち、[keep]を「明日も」と残し（次の日も、確かめずに今日やることに入る）、[drop]を外す。
  Future<void> closeToday(
    String day, {
    required Iterable<TodayPick> keep,
    required Iterable<TodayPick> drop,
  }) {
    final repo = repository;
    // 締める画面を開いている間に、足したばかりのものが一覧に載ることがあるので、いまの名前でも探す。
    Set<String> names(Iterable<TodayPick> picks) => {
      for (final p in picks) ...{
        p.itemKey,
        if (repo != null) ?settledPick(repo, p)?.itemKey,
      },
    };
    return _saveToday((t) {
      final next = t.close(day, keep: names(keep), drop: names(drop));
      // 「明日も」と残したことも、いま決めたこと。
      return next.keep.isEmpty && next.samePicks(t)
          ? next
          : next.decided(DateTime.now().toUtc());
    }, closing: true);
  }

  /// 締める前の選択に、締めた後で足したものも残す。
  Future<void> reopenToday(TodayFocus? before) =>
      _saveToday((t) => t.reopen(before), reopening: (before: before));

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
    if (repo != null && workSwitching) {
      // 旧形式の件数や本文を別の画面に残さない。表示するのは端末で確認済みの件数だけ。
      final counts = workActive ? work.view.screen!['summary']['counts'] : null;
      content = encodeHomeWidget({
        'schema_version': 1,
        'title': 'ContextHub',
        'counts': counts == null
            ? '一覧を確認してください'
            : "やること ${counts['tasks']}件 · 検討中 ${counts['questions']}件",
        'lines': const <String>[],
        'footer': '本人の一覧',
      });
    } else if (repo != null) {
      try {
        content = encodeHomeWidget(
          homeWidgetContent(
            repo,
            settings: homeWidget,
            focus: today,
            confirm: confirmCount,
          ),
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

  /// 読み込んだ判断待ちを、通知が要らないものとして記録する。記録が変わったらtrue（設定の保存が要る）。
  bool _syncAttention() {
    final repo = repository, target = location;
    if (repo == null || target == null) return false;
    _attentionFor = repo;
    final List<AttentionItem> items;
    final bool complete;
    try {
      items = attentionItems(repo);
      complete = attentionComplete(repo);
    } catch (_) {
      // 判断待ちを数えられなくても、閲覧と操作は続ける。
      return false;
    }
    // アプリで件数を出したので、端末に出ている通知は消す。失敗しても操作は続ける。
    if (access.attentionNotificationsSupported) {
      access.clearAttentionNotification().catchError((Object _) {});
    }
    final next = _attention.sync(
      target.identity,
      items,
      // 同期の途中や読取の失敗で判断待ちが欠けて見えるときは、見つからない記録を消さない。
      prune: complete,
    );
    if (next == _attention) return false;
    _attention = next;
    return true;
  }

  /// Macのドックのアイコンに、「確認」の件数を出す。読込中と再読込の失敗では前の件数を残す。
  void _syncDockBadge() {
    if (!access.dockBadgeSupported) return;
    if (repository == null && loading) return;
    final int count;
    try {
      count = workSwitching ? 0 : confirmCount;
    } catch (_) {
      // 件数を作れなくても、閲覧と操作は続ける。
      return;
    }
    if (count == _dockBadgeSent) return;
    _dockBadgeSent = count;
    // 表示の更新に失敗しても、アプリの操作は続ける。
    access.setDockBadge(count).catchError((Object _) {});
  }

  /// 「確認することが増えた」の通知の設定を変える。有効にできなかった（端末で通知が許可されていない）ときはfalse。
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
