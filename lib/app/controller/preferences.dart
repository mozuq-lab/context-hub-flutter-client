part of '../controller.dart';

/// 端末ごとの好み（プロジェクトのピン留めと並び順・好みを端末間でそろえる・メモのひな形）と、
/// 同期で届いた変更の自動の読込、メニューの欄の開閉。
extension HubControllerPreferences on HubController {
  static const _maxPinVaults = 12;

  /// ピン留めしたプロジェクトのID。読込済みのVaultにないものは返さない。
  List<String> get pinnedProjectIds =>
      repository?.pinnedProjects.map((p) => p.id).toList() ?? const [];

  List<String> _storedPins() {
    final value = _pins[location?.identity ?? ''];
    final seen = <String>{};
    return [
      if (value is List)
        for (final id in value)
          if (id is String && id.isNotEmpty && seen.add(id)) id,
    ];
  }

  void _applyPins() => _repository?.pinned = _storedPins();

  Future<void> _savePins(List<String> ids) async {
    final target = location, repo = repository;
    if (target == null || repo == null) throw StateError('先にVaultを選んでください。');
    // 呼び出し側が端末の設定を読んでから並びを作る。ここでは待たずに並びを置き、続けて押された操作と入れ違わないようにする。
    final before = _pins[target.identity];
    // いま使っているVaultを最後に置き、古いVaultの分から手放す。
    _pins.remove(target.identity);
    if (ids.isNotEmpty) _pins[target.identity] = ids;
    while (_pins.length > _maxPinVaults) {
      _pins.remove(_pins.keys.first);
    }
    _applyPins();
    final syncing = _markPreference('pins');
    try {
      await _writeSettings();
    } catch (_) {
      // 保存できなかった並びを、保存できたように見せない。
      if (before == null) {
        _pins.remove(target.identity);
      } else {
        _pins[target.identity] = before;
      }
      _applyPins();
      _changed();
      throw StateError('ピン留めを保存できませんでした。もう一度お試しください。');
    }
    _changed();
    if (syncing) _schedulePreferenceSend();
  }

  /// プロジェクトをピン留めする、または外す。新しいピン留めは末尾に加える。
  Future<void> setPinned(String projectId, bool pinned) async {
    final repo = repository;
    if (repo == null) throw StateError('先にVaultを選んでください。');
    if (pinned && !repo.projects.containsKey(projectId)) {
      throw StateError('このVaultにプロジェクトがありません。');
    }
    await _loadSeen();
    // 読めていない記録があるときは、見えないプロジェクトのピン留めを捨てない。
    final ids = _storedPins()
        .where(
          (id) =>
              id != projectId &&
              (repo.snapshot.limitReached || repo.projects.containsKey(id)),
        )
        .toList();
    if (pinned) {
      if (ids.where(repo.projects.containsKey).length >= HubController.maxPins) {
        throw StateError('ピン留めは${HubController.maxPins}件までです。使っていないものを外してください。');
      }
      ids.add(projectId);
    }
    await _savePins(ids);
  }

  /// ピン留めしたプロジェクトを、並びの中で前（-1）または後ろ（+1）へ動かす。
  Future<void> movePin(String projectId, int delta) async {
    final repo = repository;
    if (repo == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    final ids = _storedPins();
    // 画面に見えている並び（Vaultにあるもの）の中で入れ替える。
    final shown = ids.where(repo.projects.containsKey).toList();
    final from = shown.indexOf(projectId), to = from + delta;
    if (from < 0 || to < 0 || to >= shown.length) return;
    final a = ids.indexOf(shown[from]), b = ids.indexOf(shown[to]);
    ids[a] = shown[to];
    ids[b] = shown[from];
    await _savePins(ids);
  }

  Map<String, dynamic>? _syncFor(String? identity) {
    final vaults = _preferenceSync['vaults'];
    final value = vaults is Map ? vaults[identity] : null;
    return value is Map<String, dynamic> ? value : null;
  }

  Map<String, dynamic>? get _syncVault => _syncFor(location?.identity);

  /// このVaultで好みをほかの端末とそろえているか。
  bool get preferenceSyncEnabled => _syncVault != null;

  /// 本体が好みの共有に対応しているか。
  bool get preferenceSyncSupported =>
      repository?.intakeFeatures.preferences ?? false;

  /// 端末間でそろえるまとまり。「今日の3つ」は、対応した本体のときだけ。
  List<String> get preferenceSyncGroups => [
    for (final g in preferenceGroups)
      if (g != todayGroup || todaySyncSupported) g,
  ];

  /// 本体が「今日の3つ」の共有に対応しているか（対応していなければ、この端末だけに残す）。
  bool get todaySyncSupported => repository?.intakeFeatures.todayPicks ?? false;

  /// 今日の3つをそろえられることを知らせるか（対応した本体で、まだそろえておらず、知らせを閉じていないとき）。
  bool get offersTodaySync =>
      todaySyncSupported &&
      !preferenceSyncEnabled &&
      location?.handle != 'sample' &&
      !readNotes.contains(HubController.todaySyncIntro);

  String get _deviceName {
    final current = _preferenceSync['device'];
    if (current is String &&
        RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(current)) {
      return current;
    }
    final random = Random.secure();
    final name =
        'app-${List.generate(12, (_) => random.nextInt(16).toRadixString(16)).join()}';
    _preferenceSync['device'] = name;
    return name;
  }

  static Map<String, dynamic> _mapOf(Map<String, dynamic> vault, String key) =>
      vault[key] is Map
      ? Map<String, dynamic>.from(vault[key] as Map)
      : <String, dynamic>{};

  DateTime? _preferenceTime(String group, [String? identity]) {
    final vault = _syncFor(identity ?? location?.identity);
    return vault == null
        ? null
        : DateTime.tryParse('${_mapOf(vault, 'times')[group]}');
  }

  Set<String> _dirtyOf(String? identity) {
    final dirty = _syncFor(identity)?['dirty'];
    return {
      if (dirty is List)
        for (final g in dirty)
          if (preferenceGroups.contains(g)) g as String,
    };
  }

  /// まだ送っていないまとまりのうち、いまの本体に送れるもの。
  Set<String> _unsent(String? identity) =>
      _dirtyOf(identity).intersection(preferenceSyncGroups.toSet());

  /// まとまりの状態を変える。[at]は持っている版の日時（nullなら、まだ版がないことにする）。[sent]を渡すと、最後に送った受付IDも記録する。
  void _setPreferenceState(
    String identity,
    String group,
    DateTime? at, {
    required bool dirty,
    String? sent,
  }) {
    final vault = _syncFor(identity);
    if (vault == null) return;
    final times = _mapOf(vault, 'times'), pending = _dirtyOf(identity);
    if (at == null) {
      times.remove(group);
    } else {
      times[group] = at.toUtc().toIso8601String();
    }
    dirty ? pending.add(group) : pending.remove(group);
    vault['times'] = times;
    vault['dirty'] = [
      for (final g in preferenceGroups)
        if (pending.contains(g)) g,
    ];
    if (sent != null) vault['sent'] = _mapOf(vault, 'sent')..[group] = sent;
  }

  /// 送っている途中のまとまりの操作IDと、送る内容のhash（端末の設定の`ops`）。なければnull。
  ({String id, String hash})? _preferenceOperation(
    String identity,
    String group,
  ) {
    final vault = _syncFor(identity);
    if (vault == null) return null;
    if (_mapOf(vault, 'ops')[group] case {
      'id': final String id,
      'hash': final String hash,
    } when _operationIdPattern.hasMatch(id)) {
      return (id: id, hash: hash);
    }
    return null;
  }

  /// 送っている途中のまとまりの操作IDを残す。nullなら外す（送り終えた・この操作IDでは送れない）。
  void _setPreferenceOperation(
    String identity,
    String group,
    ({String id, String hash})? operation,
  ) {
    final vault = _syncFor(identity);
    if (vault == null) return;
    final ops = _mapOf(vault, 'ops');
    if (operation == null) {
      ops.remove(group);
    } else {
      ops[group] = {'id': operation.id, 'hash': operation.hash};
    }
    ops.isEmpty ? vault.remove('ops') : vault['ops'] = ops;
  }

  static final _operationIdPattern = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  );

  /// 本人の変更に付ける日時。知っている版（この端末の版とVaultの版）より必ず後にする。
  DateTime _stamp(String identity, String group) {
    var known = _preferenceTime(group, identity);
    if (identity == location?.identity) {
      final shared = repository?.sharedPreferences[group]?.updatedAt;
      if (shared != null && (known == null || shared.isAfter(known))) {
        known = shared;
      }
    }
    final now = DateTime.now().toUtc(),
        after = known?.add(const Duration(milliseconds: 1));
    return after != null && after.isAfter(now) ? after : now;
  }

  /// 本人が変えたまとまりを、待たずに「送っていない変更」として記録する（記録の前に読込が割り込んで、Vaultの版で上書きしないように）。
  /// ひな形は端末で1つなので、そろえているほかのVaultにも、次に開いたときに送る。そろえていなければfalse。
  bool _markPreference(String group) {
    final identity = location?.identity;
    final targets = group == 'templates'
        ? [
            if (_preferenceSync['vaults'] case final Map vaults)
              for (final k in vaults.keys)
                if (k is String) k,
          ]
        : [?identity];
    var marked = false;
    for (final id in targets) {
      if (_syncFor(id) == null) continue;
      _setPreferenceState(id, group, _stamp(id, group), dirty: true);
      marked = true;
    }
    return marked;
  }

  /// 変えたまとまりを、続けて変えるのを待ってから送る。今日の3つは、何度か続けて選ぶことが多く、送るたびにVaultのファイルが
  /// 増えるので、長めに待ってまとめる。
  void _schedulePreferenceSend() {
    final only = _unsent(location?.identity);
    _preferenceTimer?.cancel();
    _preferenceTimer = Timer(
      Duration(seconds: only.length == 1 && only.contains(todayGroup) ? 10 : 2),
      () => sendPreferences().catchError((Object _) {}),
    );
  }

  /// 送るのを待っている好みがあれば、待たずに送る（アプリを隠したとき。そのまま閉じられても、ほかの端末に届くように）。
  void flushPreferences() {
    if (!(_preferenceTimer?.isActive ?? false)) return;
    _preferenceTimer!.cancel();
    sendPreferences().catchError((Object _) {});
  }

  /// 保存確認待ちの操作があって、好みを送るのを止めている間の案内。
  static const preferencesPausedNotice =
      '保存できたか確かめていない操作があるため、好みをほかの端末とそろえるのを止めています。「反映待ち」で確かめ（保存できていなければ破棄）すると、続きを送ります。';

  /// まだ送っていないまとまりを、まとまりごとの受付ファイルで送る。本体が受け付けていないときは何もしない。
  Future<void> sendPreferences() async {
    final target = location, repo = repository;
    if (target == null ||
        repo == null ||
        _disposed ||
        _sendingPreferences ||
        !preferenceSyncEnabled ||
        !repo.intakeFeatures.preferences) {
      return;
    }
    final identity = target.identity;
    // 送るものがなければ、操作の記録も読まない（再読込のたびに呼ばれるため）。
    // 止めていた知らせは、送るものがなくなった（ほかの端末の新しい版を取り込んだなど）ら外す。
    if (_unsent(identity).isEmpty) {
      if (preferenceNotice == preferencesPausedNotice) preferenceNotice = null;
      return;
    }
    bool still() => !_disposed && location?.identity == identity;
    _sendingPreferences = true;
    final notices = <String>[];
    try {
      final service = CaptureService(access, target);
      // 保存確認待ちの操作がある間は、ほかの依頼と同じく送らない（結果が不明のまま、依頼を重ねて作らない）。
      // 読込の途中でも確かめられるよう、操作の記録を直接読む。
      final waiting = await service.pending();
      if (!still()) return;
      if (waiting.isNotEmpty) {
        // 止めている間は、そろえていないことを好みの画面で伝える（黙って止めない）。
        preferenceNotice = preferencesPausedNotice;
        return;
      }
      for (final group in _unsent(identity)) {
        final at = _preferenceTime(group, identity) ?? _stamp(identity, group);
        Map<String, Object?>? value;
        switch (group) {
          case 'pins':
            value = {
              'ids': _storedPins()
                  .where(projectIdPattern.hasMatch)
                  .take(HubController.maxPins)
                  .toList(),
            };
          case 'basket':
            // 読み込んだかごがこのVaultのものでなければ、次の機会に送る（別のVaultの上限を送らない）。
            if (_basketFor == identity) {
              value = {'max_chars': basket.maxChars};
            }
          case todayGroup:
            if (repo.intakeFeatures.todayPickLimits case final limits?) {
              value = encodeToday(today.shared, limits);
            }
          case 'templates':
            final list = await templates.list();
            if (!still()) return;
            if (templates.unreadable) continue;
            final policy = repo.secretPolicy.usable
                ? repo.secretPolicy
                : SecretPolicy.builtin;
            if (list.any(
              (t) => policy.find('${t.name}\n${t.body}').isNotEmpty,
            )) {
              // 秘密情報らしい文字列を、同期するファイルへ広げない（本体も断る）。
              notices.add(
                'ひな形に秘密情報らしい文字列があるため、ひな形はほかの端末とそろえていません。ひな形から取り除くと、そろえます。',
              );
              continue;
            }
            value = {
              'items': [
                for (final t in list)
                  {
                    'id': t.id,
                    'name': t.name.trim(),
                    'body': t.body,
                    'project': ?_templateProject(t, identity),
                  },
              ],
            };
        }
        if (value == null) continue;
        final payload = encodePreferencesPayload(_deviceName, {
          group: (at: at, value: value),
        });
        if (preferenceGroupsOf(payload) == null) {
          // 本体の受付ファイルの上限（32KiB）を超えるなど、送れない形。
          notices.add(
            '${preferenceGroupLabels[group]}が大きすぎるため、ほかの端末とそろえていません。短くすると、そろえます。',
          );
          continue;
        }
        // 同じ内容は同じ操作IDで送る（結果が不明になった後は、新しい依頼を作らずに同じ操作の保存を確かめる）。
        // 操作IDは送る前に端末の設定へ残す。残せなければ、今回は送らない。
        // 本人が破棄した操作・記録を作る前に止まった操作（どちらも何も送っていない）は、新しい操作IDで送る。
        final hash = digest(payload), kept = _preferenceOperation(identity, group);
        final reuse =
            kept != null &&
            kept.hash == hash &&
            await service.journalState(kept.id) != null;
        if (!still()) return;
        final operation = reuse ? kept.id : const Uuid().v4();
        if (!reuse) {
          _setPreferenceOperation(identity, group, (id: operation, hash: hash));
          try {
            await _writeSettings();
          } catch (_) {
            _setPreferenceOperation(identity, group, kept);
            continue;
          }
          if (!still()) return;
        }
        final result = await service.savePreferences(operation, payload);
        if (!still()) return;
        if (!result.saved) {
          // 結果が不明なら、残りのまとまりも送らない。「反映待ち」に、保存を確かめていないものとして出す。
          pending = [
            for (final p in pending)
              if (p.operationId != result.operationId) p,
            result,
          ];
          notices.add(preferencesPausedNotice);
          break;
        }
        _setPreferenceOperation(identity, group, null);
        // 送っている間に本人がもう一度変えたまとまりは、次にまた送る。
        if (_preferenceTime(group, identity) == at) {
          _setPreferenceState(
            identity,
            group,
            at,
            dirty: false,
            sent: result.requestId,
          );
        }
      }
      preferenceNotice = notices.isEmpty ? null : notices.join('\n');
      try {
        await _writeSettings();
      } catch (_) {}
    } finally {
      _sendingPreferences = false;
      _changed();
    }
  }

  /// このVaultで好みをそろえ始める。[useVault]がtrueなら、Vaultにある好みをこの端末へ取り込み、
  /// Vaultにないまとまりだけを送る。falseなら、この端末の好みを送ってほかの端末にそろえてもらう。
  Future<void> enablePreferenceSync({required bool useVault}) async {
    final target = location, repo = repository;
    if (target == null || repo == null) throw StateError('先にVaultを選んでください。');
    if (!repo.intakeFeatures.preferences) {
      throw StateError('Mac miniの本体が好みの共有に対応していません。本体を更新してください。');
    }
    await _loadSeen();
    if (location?.identity != target.identity) return;
    _deviceName;
    final vaults = _preferenceSync['vaults'] is Map
        ? Map<String, dynamic>.from(_preferenceSync['vaults'] as Map)
        : <String, dynamic>{};
    vaults[target.identity] = <String, dynamic>{
      'times': <String, dynamic>{},
      'dirty': <String>[],
    };
    _preferenceSync['vaults'] = vaults;
    for (final group in preferenceSyncGroups) {
      final shared = repo.sharedPreferences[group];
      // 今日の3つは、この端末で何も選んでいなければ送らない（ほかの端末で選んだものを、空で消さない）。
      final nothing = group == todayGroup && today.isEmpty;
      if ((useVault || nothing) && shared != null) {
        await _applySharedPreference(target.identity, group, shared);
      } else if (!nothing) {
        _setPreferenceState(
          target.identity,
          group,
          _stamp(target.identity, group),
          dirty: true,
        );
      }
    }
    // 本人が選んでそろえたので、入れ替わったことは知らせない。
    _todayReplaced = false;
    await _writeSettings();
    _changed();
    await sendPreferences();
  }

  /// このVaultで好みをそろえるのをやめる。この端末の好みはそのまま残る。
  Future<void> disablePreferenceSync() async {
    final vaults = _preferenceSync['vaults'];
    if (vaults is Map) vaults.remove(location?.identity);
    _preferenceTimer?.cancel();
    preferenceNotice = null;
    await _writeSettings();
    _changed();
  }

  /// 読み込んだVaultの好みと、この端末の版を比べる。
  /// - 自分が送った版が記録されていれば、記録の日時を持っている版の日時にする（取り込み直さない）。
  /// - この端末の版より新しい版は取り込む（まだ送っていない変更より新しくても、後の変更が勝つ）。
  /// - 送った依頼が断られていれば、理由を知らせる。
  Future<void> _syncPreferences() async {
    final repo = repository, identity = location?.identity;
    if (repo == null || identity == null || !preferenceSyncEnabled) return;
    var changed = false;
    final notices = <String>[];
    for (final group in preferenceGroups) {
      final vault = _syncFor(identity);
      if (vault == null) return;
      final sent = _mapOf(vault, 'sent')[group];
      final dirty = _dirtyOf(identity).contains(group);
      if (sent is String) {
        final request = repo.intake.where((i) => i.id == sent).firstOrNull;
        if (request != null &&
            const ['rejected', 'conflict'].contains(request.state)) {
          notices.add(
            '${preferenceGroupLabels[group]}をそろえられませんでした: ${request.detail}',
          );
        }
      }
      final shared = repo.sharedPreferences[group],
          local = _preferenceTime(group, identity);
      if (shared == null) continue;
      if (sent is String && shared.requestId == sent) {
        if (!dirty && local != shared.updatedAt) {
          _setPreferenceState(identity, group, shared.updatedAt, dirty: false);
          changed = true;
        }
        continue;
      }
      if (local != null && !shared.updatedAt.isAfter(local)) continue;
      try {
        await _applySharedPreference(identity, group, shared);
        changed = true;
      } catch (_) {
        // 取り込めなかったまとまりは、次の読込で試し直す。
      }
      if (location?.identity != identity) return;
    }
    if (notices.isNotEmpty) preferenceNotice = notices.join('\n');
    if (changed) {
      try {
        await _writeSettings();
      } catch (_) {}
    }
    if (_unsent(identity).isNotEmpty) _schedulePreferenceSend();
  }

  Future<void> _applySharedPreference(
    String identity,
    String group,
    SharedPreference shared,
  ) async {
    if (location?.identity != identity) return;
    switch (group) {
      case 'pins':
        final ids = pinsValue(shared.value);
        if (ids == null) return;
        _pins.remove(identity);
        if (ids.isNotEmpty) _pins[identity] = ids;
        while (_pins.length > _maxPinVaults) {
          _pins.remove(_pins.keys.first);
        }
        _applyPins();
      case 'templates':
        final items = templatesValue(shared.value);
        if (items == null) return;
        final current = {for (final t in await templates.list()) t.id: t};
        if (templates.unreadable || location?.identity != identity) return;
        await templates.save([
          for (final i in items)
            MemoTemplate(
              id: i.template.id,
              name: i.template.name,
              body: i.template.body,
              projects: current[i.template.id]?.projects ?? const {},
            ).withProject(identity, i.project),
        ]);
      case 'basket':
        final max = basketValue(shared.value);
        if (max == null) return;
        final target = location!;
        await _ensureBasket(target);
        if (_basketFor != identity || location?.identity != identity) return;
        basket = Basket(ids: basket.ids, maxChars: max);
        await baskets.write(identity, basket);
      case todayGroup:
        final value = todayValue(shared.value);
        if (value == null) return;
        final before = today;
        _putToday(identity, TodayFocus.shared(value, before));
        // この端末で今日選んでいたものが外れたときだけ知らせる（前の日の残りと、片付いたものは数えない）。
        final now = today.keys, open = _openIn(before);
        if (before.picks.any((p) => open(p) && !now.contains(p.itemKey))) {
          _todayReplaced = true;
        }
    }
    if (location?.identity != identity) return;
    _setPreferenceState(identity, group, shared.updatedAt, dirty: false);
  }

  /// この端末で今日の3つに選んでいたものが、ほかの端末での変更で外れたことの知らせがあるか。
  bool get todayReplaced => _todayReplaced;

  /// 知らせを受け取り、空にする。
  bool takeTodayReplaced() {
    final replaced = _todayReplaced;
    _todayReplaced = false;
    return replaced;
  }

  static String? _templateProject(MemoTemplate t, String identity) {
    final p = t.projects[identity];
    return p != null && projectIdPattern.hasMatch(p) ? p : null;
  }

  /// ひな形の並びを保存する。好みをそろえていれば、ほかの端末へも送る。
  Future<void> saveTemplates(List<MemoTemplate> next) async {
    final syncing = _markPreference('templates');
    await templates.save(next);
    if (syncing) await _preferenceChangedSaved();
  }

  /// 記録した変更を端末の設定に残し、少し待ってから送る。
  Future<void> _preferenceChangedSaved() async {
    try {
      await _writeSettings();
    } catch (_) {}
    _schedulePreferenceSend();
  }

  /// 自動の読込の設定を変える。設定は端末に保存する。
  Future<void> setAutoReload(bool enabled) async {
    if (location == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    final before = autoReload;
    autoReload = enabled;
    try {
      await _writeSettings();
    } catch (_) {
      autoReload = before;
      _changed();
      throw StateError('設定を保存できませんでした。もう一度お試しください。');
    }
    _changed();
  }

  /// 完了の前に確認の画面を出すかを変える。設定は端末に保存する。
  Future<void> setConfirmComplete(bool enabled) async {
    if (location == null) throw StateError('先にVaultを選んでください。');
    await _loadSeen();
    final before = confirmComplete;
    confirmComplete = enabled;
    try {
      await _writeSettings();
    } catch (_) {
      confirmComplete = before;
      _changed();
      throw StateError('設定を保存できませんでした。もう一度お試しください。');
    }
    _changed();
  }

  /// 明るさと、自分の文の書体を変える。表示の好みなので、端末に保存できなくても切り替えは続ける。
  Future<void> setAppearance(HubAppearance value) async {
    await _loadSeen();
    if (_disposed || appearance.value == value) return;
    appearance.value = value;
    _changed();
    try {
      await _writeSettings();
    } catch (_) {
      throw StateError('見た目を変えましたが、端末に保存できませんでした。次に開くと元に戻ります。');
    }
  }

  /// 一度だけ出す知らせを閉じる。端末に残し、次からは出さない。
  Future<void> closeNote(String name) async {
    await _loadSeen();
    if (readNotes.contains(name)) return;
    readNotes = {...readNotes, name};
    _changed();
    try {
      await _writeSettings();
    } catch (_) {
      // 保存できなくても、この起動の間は閉じたままにする。
    }
  }

  /// 前回の読込から変わっていないか。ファイルの更新時刻と大きさが分かる端末ではそれで、分からなければ本文で比べる。
  static bool _sameSnapshot(VaultSnapshot a, VaultSnapshot b) {
    if (!listEquals(a.warnings, b.warnings) || a.recognized != b.recognized) {
      return false;
    }
    if (a.stamps.isNotEmpty && b.stamps.isNotEmpty) {
      if (!mapEquals(a.stamps, b.stamps) ||
          !setEquals(a.files.keys.toSet(), b.files.keys.toSet())) {
        return false;
      }
      // 書き込まれた直後のファイルには更新時刻と大きさが付かない。そうしたファイルは本文で比べる。
      return b.files.keys
          .where((path) => !b.stamps.containsKey(path))
          .every((path) => a.files[path] == b.files[path]);
    }
    return a.fingerprint == b.fingerprint;
  }

  /// 表示を止めずに、同期で届いた変更があれば読み込む。変わっていなければ表示を差し替えない。
  /// 読込・保存・入力の途中では何もしない。読めなかったときは前の表示を残し、知らせない（本人の再読込で示す）。
  /// 読み込んだらtrue。
  Future<bool> refreshQuietly() async {
    final target = location, previous = repository?.snapshot;
    if (target == null ||
        previous == null ||
        loading ||
        saving ||
        composing ||
        error != null ||
        _quietRunning) {
      return false;
    }
    _quietRunning = true;
    try {
      return await _refreshQuietly(target, previous);
    } finally {
      _quietRunning = false;
    }
  }

  Future<bool> _refreshQuietly(
    VaultLocation target,
    VaultSnapshot previous,
  ) async {
    final epoch = _epoch, generation = ++_reloads;
    // 読んでいる間に、確認のための読み直しで記録が新しくなった、または入力・保存が始まったら、結果を使わない。
    bool current() =>
        epoch == _epoch &&
        generation == _reloads &&
        !loading &&
        !saving &&
        !composing &&
        !_disposed &&
        identical(repository?.snapshot, previous);
    try {
      final watch = Stopwatch()..start();
      final data = await access.refreshSnapshot(target, previous);
      _inheritFullRead(data, previous);
      final read = watch.elapsedMilliseconds;
      if (!current()) return false;
      lastCheckedAt = DateTime.now();
      if (_sameSnapshot(previous, data)) {
        // ファイルは変わっていなくても、日付が変われば今日の3つの持ち越しを反映し、反映の遅れなど、時刻で変わる表示を描き直す。
        final rolled = _syncToday();
        if (rolled) await _writeSettings().catchError((Object _) {});
        if (rolled || _clock != _shownClock) _changed();
        return false;
      }
      repository = HubRepository(data);
      final timing = LoadTiming.of(
        data,
        read,
        parseMs: watch.elapsedMilliseconds - read,
      );
      await _ensureBasket(target);
      await _loadSeen();
      bool still() => epoch == _epoch && generation == _reloads && !_disposed;
      if (!still()) return false;
      final seen = _initializeSeen(),
          attended = _syncAttention(),
          rolled = _syncToday();
      if (seen || attended || rolled) {
        await _writeSettings().catchError((Object _) {});
      }
      // 再読込と同じく、ほかの端末がそろえた好み（ピン留めなど）も取り込む。
      if (still()) await _syncPreferences();
      await _pending(target, epoch, still);
      if (still()) lastLoad = timing.finished(watch.elapsedMilliseconds);
      _changed();
      return true;
    } catch (_) {
      return false;
    }
  }
}
