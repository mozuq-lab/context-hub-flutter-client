part of '../controller.dart';

/// 一時Vaultの比較画面だけから使う。従来の好みには比較用のIDを混ぜない。
extension HubWork on HubController {
  WorkState get work =>
      _work ?? WorkState(readWorkView(const {}), const [], const []);
  bool get shareWorkToday => preferenceSyncEnabled && todaySyncSupported;
  Future<void> _queueWork(Future<void> Function(VaultLocation target) run) {
    final epoch = _epoch, target = location;
    final done = _workQueue.then((_) async {
      if (target == null || remote != null || _disposed || epoch != _epoch) {
        throw StateError('一時Vaultを選び直してください。');
      }
      _settling++;
      try {
        await run(target);
      } finally {
        _settling--;
      }
    });
    _workQueue = done.catchError((Object _) {});
    return done;
  }

  Future<void> refreshWork() => _queueWork((target) async {
    await reload();
    await _updateWork(target);
  });

  Future<void> _updateWork(
    VaultLocation target, {
    String? toggle,
    bool on = false,
  }) async {
    final root = digest(target.identity), snapshot = repository?.snapshot;
    WorkView? previous = _work?.view;
    if (previous == null && keepSnapshot) {
      try {
        final cache = jsonDecode(
          await access.readState('work-cache.json') ?? '{}',
        );
        if (cache['root'] == root) previous = restoreWorkView(cache['screen']);
      } catch (_) {
        /* 壊れた写しを使わず、Vaultの一式を検査する。 */
      }
    }
    final files = error == null && snapshot != null
        ? snapshot.files
        : const <String, String>{};
    final view = readWorkView(files, previous: previous), screen = view.screen;
    final requests = await CaptureService(
      access,
      target,
    ).readWork(files, screen?['view']);
    final day = screen?['day'];
    final saved = jsonDecode(
      await access.readState('work-picks.json') ?? '{}',
    ) as WorkRow;
    final same = saved[root]?['day'] == day && day != null;
    final local = same ? List<String>.from(saved[root]['ids']) : <String>[];
    final handled = same
        ? Set<String>.from(saved[root]['handled'])
        : <String>{};
    if (screen != null && !view.updating) {
      final open = <String, WorkRow>{
        for (final r in (screen['view']['items'] as List).whereType<WorkRow>())
          if (r['state'] == 'open') r['item_id']: r,
      };
      String? due(String id) =>
          open[id]?['repeat'] == null ? null : open[id]!['due'];
      local.removeWhere(
        (id) => !open.containsKey(id) || saved[root]?['due']?[id] != due(id),
      );
      for (final r in requests) {
        if (r.localDay != day ||
            r.status != WorkStatus.reflected ||
            !handled.add(r.id)) {
          continue;
        }
        final id = r.result!['item_id'];
        if (id is String && open.containsKey(id) && !local.contains(id)) {
          local.add(id);
        }
      }
      if (toggle != null) {
        if (shareWorkToday ||
            view.generation != work.view.generation ||
            on && !open.containsKey(toggle)) {
          throw StateError('選択できる項目を読み直してください。');
        }
        local.remove(toggle);
        if (on) local.add(toggle);
      }
      if (same || local.isNotEmpty || handled.isNotEmpty) {
        saved[root] = {
          'day': day,
          'ids': local,
          'due': {
            for (final id in local)
              if (due(id) != null) id: due(id),
          },
          'handled': handled.toList(),
        };
        final raw = jsonEncode(saved);
        if (utf8.encode(raw).length > 65536) {
          throw StateError('端末の選択を保存できる容量を超えました。');
        }
        await access.writeState('work-picks.json', raw);
      }
      if (keepSnapshot && previous?.generation != view.generation) {
        await access.writeState(
          'work-cache.json',
          jsonEncode({'root': root, 'screen': screen}),
        );
      }
    } else if (toggle != null) {
      throw StateError('更新中です。表示を更新してから選んでください。');
    }
    if (location != target || _disposed) return;
    _work = WorkState(
      view,
      requests.where((r) => r.status != WorkStatus.reflected).toList(),
      local,
    );
    _changed();
  }

  Future<void> clearRefusedWork(String id) => _queueWork((target) async {
    if (!work.pending.any(
      (r) => r.id == id && r.status == WorkStatus.refused,
    )) {
      throw StateError('見直せる入力がありません。');
    }
    await CaptureService(access, target).forgetRefusedWork(id);
    await _updateWork(target);
  });

  Future<void> setLocalWorkToday(String id, bool on) =>
      _queueWork((target) async {
        await reload();
        await _updateWork(target, toggle: id, on: on);
      });

  Future<void> sendWork(
    WorkRow command,
    String generation, {
    bool localToday = false,
  }) {
    final cmd = jsonDecode(jsonEncode(command)) as WorkRow;
    final shared = shareWorkToday;
    return _queueWork((target) async {
      final previous = work.view;
      if (previous.generation != generation ||
          previous.updating ||
          work.blocked(cmd)) {
        throw StateError('反映待ちか更新中です。表示を更新してから確認してください。');
      }
      await _confirmedRequest(
        (parsed) {
          final fresh = readWorkView(parsed.snapshot.files, previous: previous);
          if (!fresh.supported) throw StateError('この本体では比較用の操作を送れません。');
          if (fresh.updating ||
              fresh.generation != generation ||
              parsed.snapshot.limitReached) {
            throw StateError('表示が変わりました。入力を残して、最新の内容を確認してください。');
          }
          final message = workChangeError(cmd, fresh.screen!, fresh.actions);
          if (message != null) throw StateError(message);
          final pick =
              ['select', 'unselect'].contains(cmd['action']) ||
              cmd.containsKey('today');
          if (pick && (!shared || !shareWorkToday) ||
              localToday &&
                  (shared || !['create', 'accept'].contains(cmd['action']))) {
            throw StateError('今日の選択の共有設定を確認してください。');
          }
          final policy = parsed.secretPolicy;
          if (!parsed.snapshot.files.containsKey(privacyPatternsPath) ||
              !policy.usable ||
              policy.find(jsonEncode(cmd)).isNotEmpty) {
            throw StateError('秘密情報の検査に通りませんでした。入力を確認してください。');
          }
          return 'work-change/${digest(jsonEncode(cmd))}/$localToday';
        },
        (service, parsed, id) => service.saveWork(
          id,
          cmd,
          localDay: localToday ? previous.screen!['day'] : null,
        ),
      );
      await _updateWork(target);
    });
  }
}
