part of '../controller.dart';

/// 好みをそろえ始めたときに行うこと（まとまりの名前）。[sent]はこの端末のものを送るまとまり、[over]はそのうち、ほかの端末で決めた
/// ものが替わるもの、[taken]はVaultにあるものを取り込むまとまり、[replaced]はそのうち、この端末で決めたものが替わるもの。
typedef PreferencePlan = ({
  List<String> sent,
  List<String> over,
  List<String> taken,
  List<String> replaced,
});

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
      if (ids.where(repo.projects.containsKey).length >=
          HubController.maxPins) {
        throw StateError(
          'ピン留めは${HubController.maxPins}件までです。使っていないものを外してください。',
        );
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

  /// 端末間でそろえるまとまり。「今日やること」は、対応した本体のときだけ。
  List<String> get preferenceSyncGroups => [
    for (final g in preferenceGroups)
      if (g != todayGroup || todaySyncSupported) g,
  ];

  /// 本体が「今日やること」の共有に対応しているか（対応していなければ、この端末だけに残す）。
  bool get todaySyncSupported => repository?.intakeFeatures.todayPicks ?? false;

  static const _oldTodayNotice =
      '前の版の端末で選んだ一覧が届きました。この端末の選択は変更していません。すべての端末を更新し、並べ替えなどで選択を確かめ直すと、この端末から共有します。';

  bool _beyondLegacy(TodayFocus focus) =>
      focus.picks.length > 3 || focus.carry.length > 6;

  /// 旧本体の件数や依頼の容量を超えたら、今日の分だけ送受信を止める。先頭の数件だけで上書きしない。
  String? get todaySharingProblem {
    final limits = repository?.intakeFeatures.todayPickLimits;
    final focus = today;
    // 本体の更新直後にも、別の端末から遅れて旧形式の版が届くことがある。
    // 旧端末がすべてを読めなかった可能性があれば、並べ替えなど次の本人操作まで待つ。
    final shared = repository?.sharedPreferences[todayGroup];
    if (preferenceSyncEnabled &&
        shared != null &&
        !shared.allToday &&
        _beyondLegacy(focus) &&
        shared.updatedAt.isAfter(
          _preferenceTime(todayGroup) ?? focus.chosenAt ?? DateTime(0),
        )) {
      return _oldTodayNotice;
    }
    if (limits == null) return null;
    if (limits.max != null &&
        (focus.picks.length > limits.max! ||
            focus.carry.length > limits.carryMax! ||
            _syncVault?['todayAll'] == true ||
            repository?.sharedPreferences[todayGroup]?.allToday == true)) {
      return 'この版の本体では「今日やること」をすべて共有できません。選択は端末に残しています。本体と各端末のアプリを更新してください。';
    }
    final value = _todayValue(focus);
    if ((value['picks'] as List).length != focus.picks.length ||
        ((value['carry'] as List?)?.length ?? 0) != focus.carry.length) {
      return '共有できない項目があるため、「今日やること」は端末だけに残しています。';
    }
    final payload = encodePreferencesPayload(
      preferenceSyncEnabled ? _deviceName : 'app-000000000000',
      {
        todayGroup: (
          at: _preferenceTime(todayGroup) ?? DateTime.now(),
          value: value,
        ),
      },
      allToday: limits.max == null,
    );
    final budget = min(
      preferencesMaxBytes,
      limits.maxBytes ?? preferencesMaxBytes,
    );
    if (utf8.encode(payload).length > budget) {
      return '「今日やること」の共有に必要な容量が上限（$budgetバイト）を超えています。端末にはすべて残しています。項目を減らすと共有できます。';
    }
    return null;
  }

  Map<String, Object?> _todayValue(TodayFocus focus) {
    final limits = repository!.intakeFeatures.todayPickLimits!;
    return encodeToday(
      focus.shared,
      textMaxChars: limits.textMaxChars,
      keep: limits.max == null ? focus.keep : const {},
    );
  }

  /// 今日やることをそろえられることを知らせるか（対応した本体で、まだそろえておらず、知らせを閉じていないとき）。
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
      _dirtyOf(identity).intersection(preferenceSyncGroups.toSet())
        ..removeWhere((group) => workSwitching && group == todayGroup);

  /// まとまりの状態を変える。[at]は持っている版の日時（nullなら、まだ版がないことにする）。[sent]を渡すと、最後に送った受付IDも記録する
  /// （空なら消す）。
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
    if (sent != null) {
      final requests = _mapOf(vault, 'sent')..remove(group);
      vault['sent'] = {...requests, if (sent.isNotEmpty) group: sent};
    }
  }

  /// 送っている途中のまとまりの操作IDと、送る内容のhash（端末の設定の`ops`）。なければnull。
  ({String id, String hash})? _preferenceOperation(
    String identity,
    String group,
  ) {
    final vault = _syncFor(identity);
    if (vault == null) return null;
    if (_mapOf(vault, 'ops')[group]
        case {'id': final String id, 'hash': final String hash}
        when _operationIdPattern.hasMatch(id)) {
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

  /// 本人が取り消した、好みをそろえる依頼（受付ID[requestId]・操作ID[operation]・本文[body]）を、送り終えたものとして残す。この端末の好みは
  /// 変えず、本人がまた変えるまで送らない。変わったらtrue（設定の保存が要る）。
  bool _dropPreference(
    String identity,
    String requestId,
    String operation,
    String? body,
  ) {
    var changed = false;
    for (final group in preferenceGroups) {
      if (_preferenceOperation(identity, group)?.id != operation) continue;
      changed = true;
      // 送っている途中で止まったものは、まだ「送っていない変更」として残っている。同じ操作IDでは、もう送れない。
      _setPreferenceOperation(identity, group, null);
      final at = _preferenceTime(group, identity);
      if (at != null &&
          body != null &&
          preferenceEntryOf(body, group)?.at.millisecondsSinceEpoch ==
              at.millisecondsSinceEpoch) {
        _setPreferenceState(identity, group, at, dirty: false, sent: requestId);
      }
    }
    return changed;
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
  ///
  /// 本人が選び直したのでなければ（[chosen]がfalse）、持っている版のすぐ後の日時を付け、ほかの端末でその後に選んだものには負けるように
  /// する。持っている版がなければ、ほかの端末に伝えるものもない。
  bool _markPreference(String group, {bool chosen = true}) {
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
      final at = chosen
          ? _stamp(id, group)
          : _preferenceTime(group, id)?.add(const Duration(milliseconds: 1));
      if (at == null) continue;
      _setPreferenceState(id, group, at, dirty: true);
      marked = true;
    }
    return marked;
  }

  /// 変えたまとまりを、続けて変えるのを待ってから送る。今日やることは、何度か続けて選ぶことが多く、送るたびにVaultのファイルが
  /// 増えるので、長めに待ってまとめる。
  void _schedulePreferenceSend() {
    final only = _unsent(location?.identity);
    _preferenceTimer?.cancel();
    _preferenceTimer = Timer(
      Duration(seconds: only.length == 1 && only.contains(todayGroup) ? 10 : 2),
      () => sendPreferences().catchError((Object _) {}),
    );
  }

  /// 送れなかった好みを、間をあけて送り直す。1分から始めて、送れない間は倍にし、30分までにする（試すたびに、端末に操作の記録が
  /// 1件増えるため）。本人が変えたとき・読み直したとき・隠したときは、間をあけずに送る。
  void _retryPreferenceSend() {
    final wait = _preferenceRetry ?? const Duration(minutes: 1),
        next = wait * 2;
    _preferenceRetry = next > _maxPreferenceRetry ? _maxPreferenceRetry : next;
    _preferenceTimer?.cancel();
    _preferenceTimer = Timer(
      wait,
      () => sendPreferences().catchError((Object _) {}),
    );
  }

  static const _maxPreferenceRetry = Duration(minutes: 30);

  /// まだ送っていない好みがあれば、待たずに送る（アプリを隠したときと、終えるとき。ほかの端末に届くように）。
  Future<void> flushPreferences() async {
    try {
      // 送っている間に変えたものは、送り終えたところで、また待っている。
      await _preferenceSending;
      if (_unsent(location?.identity).isEmpty) return;
      _preferenceTimer?.cancel();
      await sendPreferences();
    } catch (_) {
      // 送れなくても、変えたことは端末に残っていて、間をあけてまた送る。
    }
  }

  /// 本人の操作が保存確認待ちで、好みを送るのを止めている間の案内と、送った依頼を保存できなかったとき・保存できたか確かめられなかった
  /// ときの案内（どちらも、アプリが間をあけて続ける。[_retryPreferenceSend]）。
  static const preferencesPausedNotice =
          '保存できたか確かめていない操作があるため、好みをほかの端末とそろえるのを止めています。「反映待ち」で確かめ（保存できていなければ破棄）すると、続きを送ります。',
      preferencesUnsavedNotice =
          'ほかの端末とそろえる依頼を、Vaultに保存できませんでした。変えたことはこの端末に残っていて、少し間をあけて、もう一度送ります。',
      preferencesUnsureNotice =
          'ほかの端末とそろえる依頼を、Vaultに保存できたか確かめられませんでした。少し間をあけて、もう一度確かめます。';

  /// 途中で止まった、好みや今日やることをそろえる依頼を片付け、まだ確かめられていない操作（[waiting]の残り）を返す。
  ///
  /// この依頼はアプリが自動で送る（隠したときなど、本人が見ていないところで止まる）ので、本人のほかの操作を止めない（[unconfirmed]）。
  /// 中身は端末の設定にあるので、依頼のファイルがないと確かめられたら、その操作は破棄し、次に送るときに新しい操作として作り直す。
  /// 保存されていたら、次に送るときに、同じ操作として送り終えたことにする。
  Future<List<CaptureResult>> _settlePreferences(
    CaptureService service,
    List<CaptureResult> waiting,
  ) async {
    final left = <CaptureResult>[];
    for (final w in waiting) {
      if (preferenceRequest(w)) {
        try {
          if (w.missing) {
            await _discard(service, w.operationId);
            continue;
          }
          if ((await service.confirm(w.operationId)).saved) continue;
        } catch (_) {
          // 片付けられなければ「反映待ち」に出し、次に送るときに、また確かめる。
        }
      }
      left.add(w);
    }
    return left;
  }

  /// まだ送っていないまとまりを、まとまりごとの受付ファイルで送る。本体が受け付けていないときは何もしない。送っている途中なら、
  /// それが終わるのを待つ。
  Future<void> sendPreferences() => _preferenceSending ??= _sendPreferences()
      .whenComplete(() => _preferenceSending = null);

  Future<void> _sendPreferences() async {
    final target = location, repo = repository;
    if (target == null ||
        repo == null ||
        _disposed ||
        !preferenceSyncEnabled ||
        !repo.intakeFeatures.preferences) {
      return;
    }
    final identity = target.identity;
    // 送るものがなければ、操作の記録も読まない（再読込のたびに呼ばれるため）。
    // 止めていた知らせは、送るものがなくなった（ほかの端末の新しい版を取り込んだなど）ら外す。
    if (_unsent(identity).isEmpty) {
      _preferenceRetry = null;
      if (const [
        preferencesPausedNotice,
        preferencesUnsavedNotice,
        preferencesUnsureNotice,
      ].contains(preferenceNotice)) {
        preferenceNotice = null;
      }
      return;
    }
    // 送っている間に、別のVaultへ移ったか、そろえるのをやめたら、そこで終える。
    bool still() =>
        !_disposed && location?.identity == identity && preferenceSyncEnabled;
    // 送れなかった（間をあけて送り直す）か。途中で投げられたときも、送れなかったことになる。
    var failed = true;
    final notices = <String>[],
        tried = {
          for (final g in _unsent(identity)) g: _preferenceTime(g, identity),
        };
    try {
      final service = CaptureService(
        access,
        target,
        protectItems: workSwitching,
      );
      // 保存確認待ちの操作がある間は、ほかの依頼と同じく送らない（結果が不明のまま、依頼を重ねて作らない）。
      // 読込の途中でも確かめられるよう、操作の記録を直接読む。
      final waiting = await _settlePreferences(
        service,
        await service.pending(),
      );
      if (!still()) return;
      // 片付いた依頼は、「反映待ち」からも外す。
      pending = [
        for (final p in pending)
          if (!preferenceRequest(p) ||
              waiting.any((w) => w.operationId == p.operationId))
            p,
      ];
      if (waiting.isNotEmpty) {
        // 止めている間は、そろえていないことを好みの画面で伝える（黙って止めない）。
        preferenceNotice = waiting.every(preferenceRequest)
            ? preferencesUnsureNotice
            : preferencesPausedNotice;
        return;
      }
      var stuck = false;
      for (final group in tried.keys) {
        if (workSwitching && group == todayGroup) continue;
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
            if (todaySharingProblem case final problem?) {
              notices.add(problem);
              continue;
            }
            if (todaySyncSupported) value = _todayValue(today);
          case 'templates':
            final list = await templates.list();
            if (!still()) return;
            if (templates.unreadable) {
              stuck = true;
              continue;
            }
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
        if (value == null) {
          stuck = true;
          continue;
        }
        final allToday =
            group == todayGroup &&
            repo.intakeFeatures.todayPickLimits?.maxBytes != null;
        final payload = encodePreferencesPayload(_deviceName, {
          group: (at: at, value: value),
        }, allToday: allToday);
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
        final hash = digest(payload),
            kept = _preferenceOperation(identity, group);
        final reuse =
            kept != null &&
            kept.hash == hash &&
            await service.journalState(kept.id) != null;
        if (!still()) return;
        if (reuse) {
          // 送っている途中で止まり、本人が取り消した依頼は、送り直さない（取り消したことを、設定に残せずに終わったとき）。
          final dropped = (await service.withdrawn())
              .where((w) => w.operationId == kept.id)
              .firstOrNull;
          if (!still()) return;
          if (dropped != null) {
            _dropPreference(identity, dropped.requestId, kept.id, payload);
            continue;
          }
        }
        final operation = reuse ? kept.id : const Uuid().v4();
        if (!reuse) {
          _setPreferenceOperation(identity, group, (id: operation, hash: hash));
          try {
            await _writeSettings();
          } catch (_) {
            _setPreferenceOperation(identity, group, kept);
            stuck = true;
            continue;
          }
          if (!still()) return;
        }
        final result = await service.savePreferences(
          operation,
          payload,
          automatic: true,
        );
        if (!still()) return;
        if (!result.saved) {
          // 保存できなかったか、結果が不明なら、残りのまとまりも送らない。片付けられないものは「反映待ち」に、保存を確かめていないものとして
          // 出す。
          final left = await _settlePreferences(service, [result]);
          if (!still()) return;
          pending = [
            for (final p in pending)
              if (p.operationId != result.operationId) p,
            ...left,
          ];
          notices.add(
            left.isEmpty ? preferencesUnsavedNotice : preferencesUnsureNotice,
          );
          stuck = true;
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
      failed = stuck;
      if (!failed) _preferenceRetry = null;
      try {
        await _writeSettings();
      } catch (_) {}
    } finally {
      if (still()) {
        final left = _unsent(identity);
        if (left.any(
          (g) =>
              !tried.containsKey(g) || tried[g] != _preferenceTime(g, identity),
        )) {
          // 送っている間に本人がまた変えたものは、続けて送る。
          _schedulePreferenceSend();
        } else if (failed && left.isNotEmpty) {
          _retryPreferenceSend();
        }
      }
      _changed();
    }
  }

  /// この端末で、まだ何も決めていないまとまりか（空のピン留め・はじめのままのひな形と上限・片付いていないものが、前の日の残りにもない
  /// 今日やること）。
  Future<bool> _undecided(String group) async => switch (group) {
    'pins' => _storedPins().isEmpty,
    'templates' =>
      jsonEncode(await templates.list()) == jsonEncode(defaultTemplates),
    'basket' => basket.maxChars == Basket.defaultMaxChars,
    todayGroup => !_remains(today),
    _ => false,
  };

  /// この端末の今日やることに、まだ版がないとき（そろえ始めるときなど）に、Vaultにある選択[shared]を取り込むか。後から決めたほうを残し、
  /// 残っているもののない選択には替えない。[useVault]は、そろえ始めるときに本人が選んだ答え（どちらも同じ日に決めたときと、Vaultにある選択に
  /// 何も残っていないときに使う）。
  bool _takesToday(SharedPreference shared, {bool? useVault}) {
    final value = todayValue(shared.value), mine = today.chosenAt;
    if (mine == null) return true;
    final repo = repository;
    if (value == null ||
        repo == null ||
        !_remains(
          TodayFocus.shared(
            value,
            const TodayFocus(),
          ).settle((p) => settledPick(repo, p)),
        )) {
      return useVault ?? false;
    }
    return useVault != null && hubToday(shared.updatedAt) == hubToday(mine)
        ? useVault
        : !shared.updatedAt.isBefore(mine);
  }

  /// まだ版のない今日やることを送るときの日時。本人が決めた日時のままにして、ほかの端末でその後に決めたもの（まだ届いていないもの）には
  /// 負けるようにする。Vaultにある[shared]に替えるときは、それより後にする。
  DateTime _todayVersion(SharedPreference? shared) {
    final at = today.chosenAt ?? DateTime.now().toUtc(),
        after = shared?.updatedAt.add(const Duration(milliseconds: 1));
    return after != null && after.isAfter(at) ? after : at;
  }

  /// このVaultで好みをそろえ始めたときに行うこと。[useVault]がtrueなら、Vaultにある好みを使い、Vaultにないまとまりだけを送る。
  /// falseなら、この端末の好みを送って、ほかの端末にそろえてもらう。
  ///
  /// どちらでも、この端末でまだ何も決めていないまとまりは送らず、Vaultにあれば取り込む（空や、はじめのままのものを送って、ほかの端末で
  /// 決めたものを消さない。その依頼がまだ届いていなくても）。今日やることは、どちらでも、後の日に決めたほうにする（[_takesToday]）。
  /// 前の日の残りしかなければ、Vaultに何もない間は送らない。
  Future<PreferencePlan> preferencePlan({required bool useVault}) async {
    final sent = <String>[],
        over = <String>[],
        taken = <String>[],
        replaced = <String>[];
    for (final group in preferenceSyncGroups) {
      if (group == todayGroup && (workSwitching || todaySharingProblem != null)) {
        continue;
      }
      final undecided = await _undecided(group),
          ofToday = group == todayGroup,
          shared = repository?.sharedPreferences[group];
      if (shared == null) {
        if (!undecided && !(ofToday && today.picks.isEmpty)) sent.add(group);
      } else if (undecided ||
          (ofToday ? _takesToday(shared, useVault: useVault) : useVault)) {
        taken.add(group);
        if (!undecided) replaced.add(group);
      } else {
        sent.add(group);
        over.add(group);
      }
    }
    return (sent: sent, over: over, taken: taken, replaced: replaced);
  }

  /// 「この端末の設定でそろえる」と「Vaultにある設定を使う」で、それぞれ行うこと。
  Future<({PreferencePlan device, PreferencePlan vault})>
  preferencePlans() async => (
    device: await preferencePlan(useVault: false),
    vault: await preferencePlan(useVault: true),
  );

  /// このVaultで好みをそろえ始める（[preferencePlan]）。[shown]は、本人に見せた、選べるそれぞれの内容。その後に届いた変更で
  /// どちらかでも替わっていたら、始めない。
  Future<void> enablePreferenceSync({
    required bool useVault,
    ({PreferencePlan device, PreferencePlan vault})? shown,
  }) async {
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
    final plans = await preferencePlans();
    if (location?.identity != target.identity) return;
    if (shown != null &&
        !(samePlan(plans.device, shown.device) &&
            samePlan(plans.vault, shown.vault))) {
      throw StateError('ほかの端末の変更が届いて、替わるものが変わりました。確かめてから、もう一度押してください。');
    }
    final plan = useVault ? plans.vault : plans.device;
    _preferenceSync['vaults'] = vaults;
    if (!workSwitching &&
        todaySyncSupported &&
        todaySharingProblem != null &&
        !today.isEmpty) {
      _setPreferenceState(
        target.identity,
        todayGroup,
        _todayVersion(null),
        dirty: true,
      );
    }
    // 送るほうに、先に印を付ける（取り込むのを待つ間に自動の読込が割り込んで、Vaultにあるもので上書きしないように）。
    for (final group in plan.sent) {
      final shared = repository?.sharedPreferences[group];
      _setPreferenceState(
        target.identity,
        group,
        group == todayGroup
            ? _todayVersion(shared)
            : _stamp(target.identity, group),
        dirty: true,
      );
    }
    for (final group in plan.taken) {
      final shared = repository?.sharedPreferences[group];
      if (shared != null) {
        await _applySharedPreference(target.identity, group, shared);
      }
    }
    // 本人が選んでそろえたので、入れ替わったことは知らせない。
    _todayReplaced = false;
    await _writeSettings();
    _changed();
    await sendPreferences();
  }

  /// 行うことが同じか。
  static bool samePlan(PreferencePlan a, PreferencePlan b) =>
      listEquals(a.sent, b.sent) &&
      listEquals(a.over, b.over) &&
      listEquals(a.taken, b.taken) &&
      listEquals(a.replaced, b.replaced);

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
  /// - この端末の版より新しい版は取り込む（まだ送っていない変更より新しくても、後の変更が勝つ）。送った版の日時は、本体が受け取った
  ///   時刻より後にはならない（時計の進んだ端末でも、その後にほかの端末で変えたものを取り込む）。本体が記録しなかった版は、同じ日時か、
  ///   それより新しい版に負けている（受け取ったことの記録だけが先に届いている間は、それより古い版に戻さない）。
  /// - 送った依頼が断られていれば、理由を知らせる。
  Future<void> _syncPreferences() async {
    final repo = repository, identity = location?.identity;
    if (repo == null || identity == null || !preferenceSyncEnabled) return;
    var changed = false;
    final notices = <String>[];
    for (final group in preferenceGroups) {
      if (workSwitching && group == todayGroup) continue;
      final vault = _syncFor(identity);
      if (vault == null) return;
      final sent = _mapOf(vault, 'sent')[group];
      final dirty = _dirtyOf(identity).contains(group),
          request = sent is String
              ? repo.intake.where((i) => i.id == sent).firstOrNull
              : null;
      if (request != null &&
          const ['rejected', 'conflict'].contains(request.state)) {
        notices.add(
          '${preferenceGroupLabels[group]}をそろえられませんでした: ${request.detail}',
        );
      }
      final shared = repo.sharedPreferences[group];
      var local = _preferenceTime(group, identity);
      if (shared == null) continue;
      if (group == todayGroup) {
        if (todaySharingProblem != null ||
            (!shared.allToday && vault['todayAll'] == true)) {
          continue;
        }
      }
      if (sent is String && shared.requestId == sent) {
        // 保存した段階ではまだ本体に届いていない。本体が実際に新形式を記録してから、旧形式への逆戻りを止める。
        if (group == todayGroup &&
            shared.allToday &&
            vault['todayAll'] != true) {
          vault['todayAll'] = true;
          changed = true;
        }
        if (!dirty && local != shared.updatedAt) {
          _setPreferenceState(identity, group, shared.updatedAt, dirty: false);
          changed = true;
        }
        continue;
      }
      if (request?.received case (:final at, :final groups)?
          when !dirty && local != null) {
        if (at != null && at.isBefore(local)) local = at;
        if (!groups.contains(group)) {
          local = local.subtract(const Duration(milliseconds: 1));
        }
      }
      if (local != null && !shared.updatedAt.isAfter(local)) continue;
      // 受け取り時刻で補正した後に旧形式のほうが新しくなる場合も、端末の全件を残す。
      if (local != null &&
          group == todayGroup &&
          !shared.allToday &&
          _beyondLegacy(today)) {
        notices.add(_oldTodayNotice);
        continue;
      }
      // そろえ始めた後に本体やアプリが対応したときなど、この端末の選択にまだ版がなければ、後から決めたほうを残す。
      if (local == null &&
          group == todayGroup &&
          _remains(today) &&
          !_takesToday(shared)) {
        _setPreferenceState(
          identity,
          group,
          _todayVersion(shared),
          dirty: true,
        );
        changed = true;
        continue;
      }
      try {
        await _applySharedPreference(identity, group, shared);
        changed = true;
      } catch (_) {
        // 取り込めなかったまとまりは、次の読込で試し直す。
      }
      if (location?.identity != identity) return;
    }
    // 受け取った選択の行の名前が、もう変わっていれば、いまの名前を送り直す。
    if (_syncToday()) changed = true;
    if (notices.isNotEmpty) preferenceNotice = notices.join('\n');
    if (changed) {
      try {
        await _writeSettings();
      } catch (e) {
        if (e is StateError &&
            e.message == HubControllerSeen.settingsTooLarge) {
          todayStorageProblem = e.message;
        }
      }
    }
    // 送れなくて間をあけている間は、読み込むたびには試さない。
    if (_unsent(identity).isNotEmpty &&
        !(_preferenceRetry != null && (_preferenceTimer?.isActive ?? false))) {
      _schedulePreferenceSend();
    }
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
        final before = today, first = _preferenceTime(group, identity) == null;
        _putToday(
          identity,
          TodayFocus.shared(
            value,
            before,
            at: shared.updatedAt,
            keep: sharedTodayKeep(shared),
          ),
        );
        if (shared.allToday) _syncVault?['todayAll'] = true;
        // この端末で選んだ今日やることが外れたときだけ知らせる（前の日の残りと、片付いたもの、もう一覧に見つからないもの、ほかの端末で
        // 選んだままのものは数えない）。はじめて取り込むときは、ほかの端末がまだ知らない、前の日の残りも数える。
        final now = today, open = _openIn(before), repo = repository;
        bool listed(TodayPick p) =>
            p.request != null || repo != null && !todayEntry(repo, p).missing;
        if (!before.elsewhere &&
            [
              for (final p in before.picks)
                if (!now.picked(p.itemKey)) p,
              if (first)
                for (final p in before.carry)
                  if (!now.keys.contains(p.itemKey)) p,
            ].any((p) => listed(p) && open(p))) {
          _todayReplaced = true;
        }
    }
    if (location?.identity != identity) return;
    _setPreferenceState(
      identity,
      group,
      shared.updatedAt,
      dirty: false,
      // この端末が前に送ったものは、もう比べない。
      sent: '',
    );
  }

  /// この端末で今日やることに選んでいたものが、ほかの端末での変更で外れたことの知らせがあるか。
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
  /// 前に読めなかった知らせを出している間は、読めるようになっていたら、読み直して知らせを消す。
  /// 読み込んだらtrue。
  Future<bool> refreshQuietly() async {
    final target = location, previous = repository?.snapshot;
    if (target == null ||
        previous == null ||
        loading ||
        saving ||
        composing ||
        _quietRunning) {
      return false;
    }
    _quietRunning = true;
    try {
      return error == null
          ? await _refreshQuietly(target, previous)
          : await _recoverQuietly(target, previous);
    } finally {
      _quietRunning = false;
    }
  }

  /// 読めないままなら、出している知らせを変えない。
  Future<bool> _recoverQuietly(
    VaultLocation target,
    VaultSnapshot previous,
  ) async {
    final epoch = _epoch, generation = _reloads;
    try {
      await access.refreshSnapshot(target, previous);
    } catch (_) {
      return false;
    }
    if (epoch != _epoch ||
        generation != _reloads ||
        loading ||
        saving ||
        composing ||
        _disposed) {
      return false;
    }
    await reload();
    return error == null;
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
        // ファイルは変わっていなくても、日付が変われば今日やることの持ち越しを反映し、反映の遅れなど、時刻で変わる表示を描き直す。
        if (workSwitching && (work.view.updating || _clock != _shownClock)) {
          await _syncWorkSwitch(target);
          if (!current()) return false;
          _changed();
        }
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
      await _syncWorkSwitch(target);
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
      if (current() && workSwitching) {
        _pauseWork();
        _changed();
      }
      return false;
    }
  }
}
