part of '../controller.dart';

/// 端末の設定ファイル（settings.json）の読み書きと、前回見てからの変化。
extension HubControllerSeen on HubController {
  // ---- 前回見てからの変化（端末ごと・Vaultごと。Vaultには書かない） ----
  // settings.jsonの`seen`に、Vaultのidentityごと・プロジェクトごとの最後に見たNOWの項目を保存する。
  // 状態ファイルは64KiBまでなので、保存先の設定と合わせて[_settingsBudget]以内に収める。
  static const _settingsBudget = 48 * 1024;

  /// 端末の設定ファイルを読めない間に、設定を書こうとしたときの文。
  static const settingsUnreadableMessage =
      '端末に残した設定を読めなかったため、変更を保存できませんでした。少し待ってから、もう一度操作してください。';

  Future<void> _loadSeen() async {
    if (_seenLoaded) return;
    String? raw;
    try {
      raw = await access.readState('settings.json');
      _settingsReadFailures.succeed();
    } catch (_) {
      // 読み出しそのものに失敗した間は、読めたことにしない（壊れた内容とは分ける）。
      // 読めるまでは[_writeSettings]も書かず、残した既読・ピン留め・今日の3つなどを空で上書きしない。
      // 続けて読めないときは、端末が受け付けない中身とみなし、壊れた記録と同じに空から始める。
      if (!_settingsReadFailures.fail()) return;
    }
    try {
      final value = raw == null ? null : jsonDecode(raw);
      if (value is Map && value['seen'] is Map) {
        _seen = Map<String, dynamic>.from(value['seen'] as Map);
      }
      if (value is Map && value['homeWidget'] is Map) {
        _homeWidgets = Map<String, dynamic>.from(value['homeWidget'] as Map);
      }
      if (value is Map && value['pins'] is Map) {
        _pins = Map<String, dynamic>.from(value['pins'] as Map);
      }
      if (value is Map && value['preferenceSync'] is Map) {
        _preferenceSync =
            jsonDecode(jsonEncode(value['preferenceSync']))
                as Map<String, dynamic>;
      }
      if (value is Map) autoReload = value['autoReload'] != false;
      if (value is Map) keepSnapshot = value['keepSnapshot'] != false;
      if (value is Map) confirmComplete = value['confirmComplete'] == true;
      // Vaultを選ぶ前に変えた見た目は、残してある設定より新しいので、上書きしない。
      if (value is Map && appearance.value.isDefault) {
        appearance.value = HubAppearance.fromJson(value['look']);
      }
      if (value is Map && value['navCollapsed'] is List) {
        navCollapsed = {
          for (final v in value['navCollapsed'] as List)
            if (v is String) v,
        };
      }
      if (value is Map && value['readNotes'] is List) {
        readNotes = {
          for (final v in value['readNotes'] as List)
            if (v is String) v,
        };
      }
      if (value is Map && value['today'] is Map) {
        _today = Map<String, dynamic>.from(value['today'] as Map);
      }
      if (value is Map && value['weeklyReview'] is Map) {
        _weekly = Map<String, dynamic>.from(value['weeklyReview'] as Map);
      }
      if (value is Map) {
        final settings = AttentionSettings.fromJson(value['attention']);
        _attention = settings.state;
        attentionNotify = settings.notify;
        dueNotify = settings.due;
      }
    } catch (_) {
      // 壊れた記録は空として扱う。保存先の設定はrestoreで別に扱う。
    }
    _seenLoaded = true;
    _applyPins();
    _ensureAttentionSchedule();
  }

  /// 保存先の設定を書く。既読の記録は容量内に収め、書けなくても保存先の設定は残す。
  /// 端末に残した設定を読む前には書かない（読む前に書くと、既読・ピン留め・ウィジェットの設定を消してしまう）。
  Future<void> _writeSettings() async {
    final target = location;
    if (target == null) return;
    await _loadSeen();
    if (!_seenLoaded) throw StateError(settingsUnreadableMessage);
    String encoded;
    try {
      encoded = _encodeSettings(target);
    } catch (_) {
      _seen = {};
      encoded = jsonEncode({..._settingsBase(target)});
    }
    await access.writeState('settings.json', encoded);
  }

  Map<String, Object?> _settingsBase(VaultLocation target) => {
    ...target.toJson(),
    if (_homeWidgets.isNotEmpty) 'homeWidget': _homeWidgets,
    if (_pins.isNotEmpty) 'pins': _pins,
    if (_preferenceSync.isNotEmpty) 'preferenceSync': _preferenceSync,
    if (_today.isNotEmpty) 'today': _today,
    if (_weekly.isNotEmpty) 'weeklyReview': _weekly,
    if (!autoReload) 'autoReload': false,
    if (!keepSnapshot) 'keepSnapshot': false,
    if (confirmComplete) 'confirmComplete': true,
    if (!appearance.value.isDefault) 'look': appearance.value.toJson(),
    if (navCollapsed.isNotEmpty) 'navCollapsed': navCollapsed.toList()..sort(),
    if (readNotes.isNotEmpty) 'readNotes': readNotes.toList()..sort(),
    if (_attention.identity != null || attentionNotify || dueNotify)
      'attention': AttentionSettings(
        _attention,
        attentionNotify,
        due: dueNotify,
      ).toJson(),
  };

  /// 既読の記録を容量内に収めて設定を作る。古いVault→本文→古いプロジェクトの順に削る。
  String _encodeSettings(VaultLocation target) {
    String encode() => jsonEncode({..._settingsBase(target), 'seen': _seen});
    bool fits(String v) => utf8.encode(v).length <= _settingsBudget;
    final current = _seen[target.identity];
    final repo = repository;
    if (current is Map && repo != null) {
      // 定義が読めない・同期の途中で一覧にないだけのプロジェクト（フォルダーはある）の既読は消さない。
      // 消すと、読めるようになったときに、見た内容がすべて新着に戻るため。
      final folder = RegExp(r'^10_projects/([^/]+)/');
      final folders = {
        for (final path in repo.snapshot.files.keys)
          ?folder.firstMatch(path)?[1],
      };
      current.removeWhere(
        (id, _) => !repo.projects.containsKey(id) && !folders.contains(id),
      );
    }
    String at(Object? v) => v is Map && v['at'] is String ? v['at'] : '';
    String vaultAt(Object? v) => v is Map
        ? v.values.map(at).fold('', (a, b) => a.compareTo(b) >= 0 ? a : b)
        : '';
    var value = encode();
    while (!fits(value)) {
      final others = _seen.keys.where((k) => k != target.identity).toList()
        ..sort((a, b) => vaultAt(_seen[a]).compareTo(vaultAt(_seen[b])));
      if (others.isEmpty) break;
      _seen.remove(others.first);
      value = encode();
    }
    if (current is! Map) return value;
    final order = current.keys.toList()
      ..sort((a, b) => at(current[a]).compareTo(at(current[b])));
    for (final id in order) {
      if (fits(value)) break;
      final items = (current[id] as Map?)?['items'];
      if (items is List) {
        for (final i in items) {
          if (i is Map) i.remove('t');
        }
      }
      value = encode();
    }
    for (final id in order) {
      if (fits(value)) break;
      current.remove(id);
      value = encode();
    }
    return value;
  }

  Map<String, dynamic> get _seenForVault {
    final identity = location?.identity ?? '';
    final value = _seen[identity];
    if (value is Map<String, dynamic>) return value;
    final created = <String, dynamic>{};
    _seen[identity] = created;
    return created;
  }

  List<SeenItem>? _stored(String projectId) {
    final value = (_seen[location?.identity ?? ''] as Map?)?[projectId];
    if (value is! Map || value['items'] is! List) return null;
    // 旧形式（hashのない記録）は記録なしとして扱い、今の内容で記録し直す。
    if ((value['items'] as List).any((i) => i is! Map || i['h'] is! String)) {
      return null;
    }
    return [
      for (final i in value['items'] as List)
        if (i is Map && i['s'] is String && i['h'] is String)
          SeenItem(
            i['s'] as String,
            i['h'] as String,
            i['t'] is String ? i['t'] as String : '',
          ),
    ];
  }

  void _store(HubProject project) {
    _seenForVault[project.id] = {
      'at': DateTime.now().toUtc().toIso8601String(),
      'items': [
        for (final i in HubController.seenItemsOf(project).take(300))
          {'s': i.section, 'h': i.hash, 't': i.text},
      ],
    };
  }

  /// まだ記録のないプロジェクトは、今の内容を既読として記録する（初回にすべてを新着にしない）。
  bool _initializeSeen() {
    final repo = repository;
    if (repo == null) return false;
    var changed = false;
    for (final project in repo.projects.values) {
      if (project.nowRecordId == null || _stored(project.id) != null) continue;
      _store(project);
      changed = true;
    }
    return changed;
  }

  /// 前回見たときから増えた項目と外れた項目。記録がなければnull。
  ProjectChanges? changesSince(HubProject project, {bool visit = false}) {
    final base = visit && _visits.containsKey(project.id)
        ? _visits[project.id]
        : _stored(project.id);
    if (base == null) return null;
    final now = HubController.seenItemsOf(project),
        before = base.map((i) => i.id).toSet(),
        after = now.map((i) => i.id).toSet();
    return ProjectChanges(
      added: now.where((i) => !before.contains(i.id)).toList(),
      removed: base.where((i) => !after.contains(i.id)).toList(),
    );
  }

  /// プロジェクトを開いたとき、表示中の比較の基準を固定してから今の内容を既読にする。
  Future<void> beginVisit(String projectId) async {
    final project = repository?.projects[projectId];
    if (project == null || project.nowRecordId == null) return;
    await _loadSeen();
    _visits[projectId] = _stored(projectId);
    _store(project);
    try {
      await _writeSettings();
    } catch (_) {
      // 既読の記録に失敗しても閲覧は続ける。
    }
    _changed();
  }

  /// すべてのプロジェクトを既読にする。
  Future<void> markAllSeen() async {
    final repo = repository;
    if (repo == null) return;
    await _loadSeen();
    for (final project in repo.projects.values) {
      if (project.nowRecordId != null) _store(project);
    }
    _visits.clear();
    await _writeSettings();
    _changed();
  }
}
