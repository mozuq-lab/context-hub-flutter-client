part of '../controller.dart';

/// 本体の移行とこの端末での利用開始を分ける。未対応端末でも宣言を見たら旧操作は止める。
extension HubWorkSwitch on HubController {
  // 一覧を描くたびに全ファイルの名前を探さず、読み込んだ一式ごとに一度だけ確認する。
  static final _declarations = Expando<WorkDeclaration>();
  WorkDeclaration get _declaration {
    final snapshot = repository?.snapshot;
    if (snapshot == null) return const WorkDeclaration(null, true);
    return _declarations[snapshot] ??= WorkDeclaration.read(snapshot.files);
  }

  bool get workSwitching =>
      _workSwitching || !_declaration.matches(_activation);
  bool get workActive =>
      _workApproved &&
      _workReady &&
      _declaration.matches(_activation) &&
      !work.view.updating;
  bool get canEnableWork =>
      !_workApproved && _workReady && _declaration.matches(_activation);
  int? get workEpoch => _activation?.epoch;
  bool get workComparison => !workSwitching && _declaration.initial;
  String get workStatus {
    if (!workSwitching) return '従来の画面を使用中です。';
    if (remote != null) return 'この端末は新しい画面に未対応です。MacかAndroidで確認してください。';
    if (_activation?.mode == 'legacy' && work.pending.isNotEmpty) {
      return '従来の画面に戻す前に、新しい一覧の反映待ちを確認してください。入力はこの端末に残しています。';
    }
    if (_activation?.mode == 'paused') {
      return '本体が操作を一時停止しています。表示は閲覧専用です。';
    }
    if (_activation?.mode == 'staging') return '本体で切り替えの準備中です。メモは保存できます。';
    if (canEnableWork) return '新しい一覧の内容を確認し、この端末で使うか選んでください。従来の項目の変更は停止中です。';
    if (workActive) return 'この端末で新しい一覧を使用中です。';
    return '切り替え状態や一覧を確認できません。従来の項目と新しい項目の変更を止めています。本体と同期を確認し、表示を更新してください。';
  }

  TodayFocus get _previousToday =>
      TodayFocus.fromJson(_today[location?.identity ?? '']);

  /// 旧画面で端末だけに残した当日の選択。本文や表示順から対応を推測しない。
  List<String> _oldLocalIds(WorkRow screen) {
    final old = _previousToday;
    if (old.date != screen['day'] || old.picks.isEmpty) return const [];
    final aliases = <String, List<WorkRow>>{};
    for (final item in (screen['view']['items'] as List).cast<WorkRow>()) {
      for (final key in (item['legacy_keys'] as List).cast<String>()) {
        (aliases[key] ??= []).add(item);
      }
    }
    final found = <String>{};
    for (final pick in old.picks) {
      final matches = aliases[pick.itemKey];
      if (pick.request != null || matches == null || matches.length != 1) {
        continue;
      }
      final row = matches.single;
      if (row['state'] != 'open' ||
          (row['marks'] as List).contains('someday') ||
          row['repeat'] != null &&
              (pick.due == null || pick.due != row['due'])) {
        continue;
      }
      found.add(row['item_id']);
    }
    return found.toList();
  }

  String? get workTodayMessage {
    if (!workSwitching || location == null) return null;
    if (preferenceSyncEnabled &&
        _dirtyOf(location!.identity).contains(todayGroup)) {
      return '従来の画面で選んだ今日の項目に未送信の変更があります。端末に残し、共有は止めています。';
    }
    final old = _previousToday, screen = work.view.screen;
    if (preferenceSyncEnabled ||
        screen == null ||
        old.date != screen['day'] ||
        old.picks.isEmpty) {
      return null;
    }
    final left = old.picks.length - _oldLocalIds(screen).length;
    if (left > 0) return '従来の今日の選択のうち、対応を確認できない$left件は以前の設定に残します。';
    return null;
  }

  List<String> get oldWorkPicks =>
      _previousToday.picks.map((p) => p.text).toList();

  void _pauseWork() {
    if (_activation == null && !workSwitching) return;
    _workSwitching = true;
    _workReady = false;
    final w = _work;
    if (w != null) _work = WorkState(w.view.readOnly(), w.pending, w.local);
    _syncRecordBook();
  }

  /// 同時に複数の読み込みが終わっても、古い確認情報で新しい確認情報を上書きしない。
  Future<void> _syncWorkSwitch(
    VaultLocation target, {
    WorkActivation? approve,
  }) {
    if (target.handle == 'sample') return Future.value();
    final snapshot = repository?.snapshot;
    final epoch = _epoch;
    bool current() =>
        !_disposed &&
        _epoch == epoch &&
        identical(snapshot, repository?.snapshot);
    final done = _switchQueue.then((_) async {
      if (snapshot == null || !current()) return;
      final declaration = _declaration;
      if (remote != null) {
        if (!declaration.initial) _pauseWork();
        return;
      }
      // 端末の控えや同期先が不完全でも、反映待ちの入力の確認は独立して行う。
      Future<void> hold() async {
        if (!current()) return;
        _workSwitching = true;
        _pauseWork();
        await _updateWork(
          target,
          verified: readWorkView(const {}, previous: _work?.view),
          current: current,
        );
      }

      try {
        final root = digest(target.identity);
        final all = jsonDecode(
          await access.readState(workSwitchState) ?? '{}',
        ) as WorkRow;
        if (!current()) return;
        final prior = all[root];
        if (declaration.initial &&
            prior == null &&
            _activation == null &&
            !_workSwitching) {
          return;
        }
        _workSwitching = true;
        _pauseWork();
        final next = declaration.latest;
        if (next == null) {
          if (prior == null) {
            all[root] = {'waiting': true};
            await access.writeState(workSwitchState, jsonEncode(all));
          }
          await hold();
          return;
        }
        final old = prior == null || prior['waiting'] == true
            ? null
            : WorkApproval.read(prior);
        if (old != null && !old.permits(next)) {
          await hold();
          return;
        }
        final same = next.samePlan(old?.signal);
        final enabled = same && old!.enabled;
        final legacy = next.mode == 'legacy';
        final previous = _work?.view;
        final fresh = readWorkView(snapshot.files, previous: previous);
        final at = fresh.screen == null
            ? null
            : DateTime.parse(fresh.screen!['generated_at']);
        final valid =
            declaration.coherent &&
            next.generation != null &&
            fresh.generation == next.generation &&
            !fresh.updating &&
            fresh.supported &&
            at != null &&
            (old == null || old.continues(next, at)) &&
            error == null &&
            !snapshot.limitReached;
        final ready = valid && next.mode == 'active';
        final confirming =
            approve != null && ready && declaration.matches(approve);
        // 同期途中の別世代は検証済みの控えにしない。新しい停止の宣言は一式より先に記録する。
        final mark = ready || !same
            ? WorkApproval(next, enabled || confirming, ready ? at : null)
            : old!;
        if (jsonEncode(mark.toJson()) != jsonEncode(prior)) {
          all[root] = mark.toJson();
          await access.writeState(workSwitchState, jsonEncode(all));
          if (!current()) return;
        }
        if (!declaration.coherent) {
          await hold();
          return;
        }
        _activation = next;
        _workApproved = mark.enabled;
        _workReady = ready;
        final view = next.mode == 'paused'
            ? pausedWorkView(snapshot.files, next.generation) ??
                  readWorkView(const {}, previous: previous)
            : ready || (valid && next.mode == 'staging')
            ? (ready && _workApproved ? fresh : fresh.readOnly())
            : readWorkView(const {}, previous: previous);
        await _updateWork(target, verified: view, current: current);
        if (current()) {
          _workSwitching =
              !legacy || snapshot.limitReached || work.pending.isNotEmpty;
        }
      } catch (_) {
        await hold().catchError((Object _) {});
      } finally {
        if (current()) _syncRecordBook();
      }
    });
    _switchQueue = done;
    return done;
  }

  /// 利用者が確認した画面と、今Vaultにある一式が一致した場合だけ端末に印を残す。
  Future<void> enableWork() {
    final shown = _activation;
    return _queueWork((target) async {
      if (!canEnableWork || shown == null || loading || saving) {
        throw StateError('一覧を更新し、切り替え状態を確認してください。');
      }
      final fresh = await _readAll(target);
      if (!WorkDeclaration.read(fresh.files).matches(shown)) {
        _pauseWork();
        await reload();
        throw StateError('切り替え状態が変わりました。もう一度確認してください。');
      }
      repository = HubRepository(fresh);
      await _syncWorkSwitch(target, approve: shown);
      _changed();
      if (!workActive) throw StateError('この端末で利用を開始できません。保存先と同期を確認してください。');
    });
  }
}
