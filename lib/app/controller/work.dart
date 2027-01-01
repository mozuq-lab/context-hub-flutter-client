part of '../controller.dart';

/// 本人の一覧。従来の好みには新しいIDを混ぜない。
extension HubWork on HubController {
  WorkState get work =>
      _work ?? WorkState(readWorkView(const {}), const [], const []);
  bool get shareWorkToday => preferenceSyncEnabled && todaySyncSupported;
  Future<void> _queueWork(Future<void> Function(VaultLocation target) run) {
    final epoch = _epoch, target = location;
    final done = _workQueue.then((_) async {
      if (target == null || remote != null || _disposed || epoch != _epoch) {
        throw StateError('Vaultを選び直してください。');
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
    if (workComparison) await _updateWork(target);
  });

  Future<void> _updateWork(
    VaultLocation target, {
    WorkView? verified,
    bool Function()? current,
    String? toggle,
    bool on = false,
    bool moving = false,
    String? after,
  }) async {
    final root = digest(target.identity), snapshot = repository?.snapshot;
    if (verified == null && !workComparison && !workActive) {
      throw StateError('表示を更新し、切り替え状態を確認してください。');
    }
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
    final view = verified == null
        ? readWorkView(files, previous: previous)
        : verified.screen == null
        ? readWorkView(const {}, previous: previous)
        : verified;
    if (verified == null &&
        workActive &&
        view.generation != _activation?.generation) {
      throw StateError('表示を更新し、切り替え状態を確認してください。');
    }
    final screen = view.screen;
    final requests = await CaptureService(
      access,
      target,
    ).readWork(files, view.updating ? null : screen?['view']);
    final day = screen?['day'];
    final previousPicks = await access.readState('work-picks.json') ?? '{}';
    final saved = jsonDecode(previousPicks) as WorkRow;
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
      // 同じ移行での再開は解除や並べ替えを維持する。旧画面へ戻してやり直した移行では選び直した分も照合する。
      String? imported = same ? saved[root]['imported_plan'] : null;
      if (_workReady && _workApproved && imported != _activation!.plan) {
        imported = _activation!.plan;
        if (!preferenceSyncEnabled) {
          final previousIds = _oldLocalIds(screen);
          local.removeWhere(previousIds.contains);
          local.insertAll(0, previousIds);
        }
      }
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
        if (moving) {
          final position = after == null ? 0 : local.indexOf(after) + 1;
          if (!on || (after != null && position == 0)) {
            throw StateError('選んだ並びを確認してください。');
          }
          local.insert(position, toggle);
        } else if (on) {
          local.add(toggle);
        }
      }
      if (same || local.isNotEmpty || handled.isNotEmpty || imported != null) {
        saved[root] = {
          'day': day,
          'ids': local,
          'due': {
            for (final id in local)
              if (due(id) != null) id: due(id),
          },
          'handled': handled.toList(),
          'imported_plan': ?imported,
        };
        final raw = jsonEncode(saved);
        if (utf8.encode(raw).length > 65536) {
          throw StateError('端末の選択を保存できる容量を超えました。');
        }
        if (raw != previousPicks) {
          await access.writeState('work-picks.json', raw);
        }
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
    if (location != target || _disposed || (current != null && !current())) {
      return;
    }
    _work = WorkState(
      view,
      requests.where((r) => r.status != WorkStatus.reflected).toList(),
      local,
    );
    if (verified == null) _changed();
  }

  Future<void> clearRefusedWork(String id) => _queueWork((target) async {
    if (!work.pending.any(
      (r) => r.id == id && r.status == WorkStatus.refused,
    )) {
      throw StateError('見直せる入力がありません。');
    }
    await CaptureService(access, target).forgetRefusedWork(id);
    if (workComparison) {
      await _updateWork(target);
    } else {
      await _syncWorkSwitch(target);
      _changed();
    }
  });

  Future<void> setLocalWorkToday(String id, bool on) =>
      _queueWork((target) async {
        await reload();
        await _updateWork(target, toggle: id, on: on);
      });

  Future<void> moveWorkToday(String id, String? after) async {
    final screen = work.view.screen;
    if (screen == null || work.view.updating) throw StateError('表示を更新してください。');
    final picks = (screen['view']['picks'] as List).cast<WorkRow>().where(
      (p) => p['carry'] != true,
    );
    final ids = shareWorkToday
        ? picks.map((p) => p['item_id']).toList()
        : work.local;
    if (!ids.contains(id) ||
        id == after ||
        (after != null && !ids.contains(after))) {
      throw StateError('選択した並びが変わりました。');
    }
    if (shareWorkToday) {
      final row = (screen['view']['items'] as List).firstWhere(
        (r) => r['item_id'] == id,
      );
      await sendWork({
        'action': 'select',
        'item_id': id,
        'expected_revision': row['revision'],
        'day': screen['day'],
        'after': after,
        'keep': picks.firstWhere((p) => p['item_id'] == id)['keep'] == true,
      }, screen['generation']);
      return;
    }
    await _queueWork((target) async {
      await reload();
      await _updateWork(
        target,
        toggle: id,
        on: true,
        moving: true,
        after: after,
      );
    });
  }

  // 比較用の画面より編集・資料化が先に届くことがある。原文を読み直した結果で確認する。
  void _verifySource(HubRepository parsed, WorkRow cmd, WorkRow screen) {
    final id = cmd['candidate_id'];
    WorkRow? candidate;
    if (id != null) {
      final WorkRow v = screen['view'];
      final rows = <WorkRow>[
        ...(v['candidates'] as List).cast<WorkRow>(),
        ...(v['changes'] as List).cast<WorkRow>(),
        for (final r in v['replies']) r['candidate'],
      ];
      candidate = rows.where((r) => r['candidate_id'] == id).firstOrNull;
    }
    final WorkRow? ref = candidate?['source_ref'] ?? cmd['source_ref'];
    if (ref == null) return;
    final root = parsed.inputRecord(ref['input_id']);
    final actual = root == null
        ? null
        : parsed.correctionChainOf(root.id)?.last;
    if (root == null ||
        actual == null ||
        actual.sourceId != ref['revision'] ||
        actual.pending ||
        actual.warnings.isNotEmpty ||
        parsed.correctionRequestIdForInput(root.sourceId) != null ||
        parsed.correctionRequestIdForInput(actual.sourceId) != null) {
      throw StateError('出典の編集や同期を確認し、表示を更新してください。');
    }
    final points = actual.body
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .runes
        .toList();
    final int start = ref['start'], end = ref['end'];
    if (end > points.length ||
        (candidate != null &&
            String.fromCharCodes(points.sublist(start, end)) !=
                candidate['quote'])) {
      throw StateError('原文と抜粋が一致しません。表示を更新してください。');
    }
    if (candidate != null && ['accept', 'link'].contains(cmd['action'])) {
      for (final record in {root, actual}) {
        final key = record.sourceId;
        if (record.metadata['reference_only'] == true ||
            parsed.referenceEntryOf(key) != null ||
            parsed.referenceRequestIdFor(key) != null ||
            parsed.organizeSkipped(key) ||
            parsed.organizeSkipRequestIdFor(key) != null) {
          throw StateError('資料や読み取りの設定が変わりました。表示を更新してください。');
        }
      }
    }
  }

  Future<void> sendWork(
    WorkRow command,
    String generation, {
    bool localToday = false,
  }) {
    final cmd = jsonDecode(jsonEncode(command)) as WorkRow;
    final shared = shareWorkToday;
    final shown = _activation;
    final comparison = workComparison;
    return _queueWork((target) async {
      final previous = work.view;
      if ((!comparison && !workActive) ||
          previous.generation != generation ||
          previous.updating ||
          work.blocked(cmd)) {
        throw StateError('反映待ちか更新中です。表示を更新してから確認してください。');
      }
      final saved = await _confirmedRequest(
        (parsed) {
          if (comparison
              ? !workComparison
              : !workActive || shown == null || !_declaration.matches(shown)) {
            throw StateError('切り替え状態が変わりました。入力を残して表示を更新してください。');
          }
          final fresh = readWorkView(parsed.snapshot.files, previous: previous);
          if (!fresh.supported) throw StateError('この本体では比較用の操作を送れません。');
          if (fresh.updating ||
              fresh.generation != generation ||
              parsed.snapshot.limitReached) {
            throw StateError('表示が変わりました。入力を残して、最新の内容を確認してください。');
          }
          final message = workChangeError(cmd, fresh.screen!, fresh.actions);
          if (message != null) throw StateError(message);
          _verifySource(parsed, cmd, fresh.screen!);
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
          return 'work-change/${shown?.epoch}/${digest(jsonEncode(cmd))}/$localToday';
        },
        (service, parsed, id) => service.saveWork(
          id,
          cmd,
          activationEpoch: shown?.epoch,
          localDay: localToday ? previous.screen!['day'] : null,
        ),
      );
      try {
        if (workComparison) {
          await _updateWork(target);
        } else if (!workActive) {
          throw StateError('表示を更新してください。');
        }
      } catch (_) {
        // Inputへの保存後に端末の確認情報を読めなくても、別の受付IDで同じ結論を送らない。
        if (!_disposed && location == target) {
          _work = WorkState(readWorkView(const {}, previous: previous), [
            ...work.pending,
            if (!work.pending.any((r) => r.id == saved.requestId))
              WorkRequest(
                saved.requestId,
                cmd,
                saved.saved ? WorkStatus.saved : WorkStatus.uncertain,
              ),
          ], work.local);
          _changed();
        }
        // 通常の保存時と同様にフォームを閉じ、以降は一覧の同じ受付IDで状態を追う。
      }
    });
  }
}
