part of '../repository.dart';

/// プロジェクトの定義・状態・領域・統合・作成と、経緯・資料の文書、ピン留めの並びの読み取り。
extension HubRepositoryProjects on HubRepository {
  /// 統合先をたどり、統合済みのプロジェクトに最後の統合先を結び付ける（本体のmergeTargetsと同じ）。
  /// 統合先が見つからない・循環している定義は統合として扱わず、そのプロジェクトのまま読む。
  void _resolveMerges() {
    for (final project in projects.values) {
      var current = project;
      final seen = <String>{project.id};
      String? target;
      while (current.mergedInto != null) {
        final next = projects[current.mergedInto];
        if (next == null || !seen.add(next.id)) {
          target = null;
          break;
        }
        target = next.id;
        current = next;
      }
      project.mergeTarget = target;
      if (project.mergedInto != null && target == null) {
        project.warnings.add(
          '統合先（${project.mergedInto}）が見つからないか、循環しています。統合として扱っていません。',
        );
      }
    }
  }

  /// 統合済みのプロジェクトIDを統合先に読み替える。統合されていなければそのまま返す。
  String resolveProject(String id) => projects[id]?.mergeTarget ?? id;

  /// このプロジェクトに統合されているプロジェクト。
  List<HubProject> mergedSources(String id) => [
    for (final p in projects.values)
      if (p.mergeTarget == id) p,
  ];

  /// 本体が生成するプロジェクトの経緯（`10_projects/<id>/HISTORY.md`）と資料（`REFERENCES.md`）。
  void _readHistories() {
    for (final project in projects.values) {
      for (final (name, label) in const [
        ('HISTORY.md', '経緯'),
        ('REFERENCES.md', '資料'),
      ]) {
        final path = '10_projects/${project.id}/$name',
            raw = snapshot.files[path];
        if (raw == null) continue;
        try {
          final doc = parseMarkdown(raw), m = doc.meta;
          if (m['schema_version'] != 1 || m['project'] != project.id) {
            throw const FormatException();
          }
          final result = HubDigest(
            body: doc.body,
            generatedAt: timestamp(m['generated_at']),
          );
          if (!generatedIntact(raw, m)) {
            result.warnings.add('$labelの整合性を確認できません。手動変更や同期の途中の可能性があります。');
          }
          if (name == 'HISTORY.md') {
            project.history = result;
          } else {
            project.shelf = result;
          }
        } catch (_) {
          _problem(path);
        }
      }
    }
  }

  /// 領域を選ぶときの語彙（本人が決めた並び）。反映を待っている変更があればそれを、なければVaultの好みを使う。
  /// 既定の例は置かない（領域は人によって違うため）。
  List<String> get areaVocabulary {
    if (_pendingVocabularies['areas'] case final pending?) return pending.items;
    final shared = sharedPreferences['areas'];
    return (shared == null ? null : areasValue(shared.value)) ?? const [];
  }

  /// 領域の語彙の変更が、まだ本体に反映されていない。
  bool get areaVocabularyPending => _pendingVocabularies.containsKey('areas');

  /// 語彙と、今のプロジェクト（統合済みを除く）に付いている領域。領域を選ぶ画面と一覧の並びに使う。
  List<String> get areasInUse {
    final out = [...areaVocabulary];
    for (final p in projects.values) {
      if (p.merged) continue;
      if (p.area case final area? when !out.contains(area)) out.add(area);
    }
    return out;
  }

  /// 週次レビューで領域を見渡す行（本体の週次レビューの「領域を見渡す」と同じ数え方）。領域ごとの進行中・休止・完了の数と、
  /// 最後の根拠。進行中のプロジェクトがない・[quietDays]日以上動いていない領域が分かる。統合済みは数えない。
  List<AreaOverview> areaOverview(DateTime now, {int quietDays = 30}) {
    final listed = projects.values.where((p) => !p.merged).toList();
    return [
      for (final area in orderAreas(listed.map((p) => p.area), areaVocabulary))
        () {
          final group = listed.where((p) => p.area == area).toList();
          DateTime? last, activeLast;
          for (final p in group) {
            // 最後の根拠は、本体と同じく完了したプロジェクトを除いて数える。
            if (p.lifecycle == 'done') continue;
            final at = p.lastEvidenceAt, moved = p.lastActivityAt;
            if (at != null && (last == null || at.isAfter(last))) last = at;
            // 「静か」かどうかは、本体と同じく定例の完了も含めた最後に動いた日時で判断する。
            if (p.lifecycle == 'active' &&
                moved != null &&
                (activeLast == null || moved.isAfter(activeLast))) {
              activeLast = moved;
            }
          }
          final active = group.where((p) => p.lifecycle == 'active').length;
          return AreaOverview(
            area: area,
            active: active,
            paused: group.where((p) => p.lifecycle == 'paused').length,
            done: group.where((p) => p.lifecycle == 'done').length,
            lastEvidenceAt: last,
            quiet:
                active > 0 &&
                (activeLast == null ||
                    now.difference(activeLast).inDays >= quietDays),
          );
        }(),
    ];
  }

  /// 領域を1つでも付けている（一覧を領域ごとにまとめる）。本体のusesAreasと同じく、統合済みは数えない。
  bool get usesAreas => projects.values.any((p) => !p.merged && p.area != null);

  /// まだ反映されていない、このプロジェクトの状態変更依頼。
  /// 未受領で現在の定義hashに結び付くもの、または受領済みで定義の同期を待っているものを返す。
  String? projectStatusRequestIdFor(String projectId) =>
      _outstandingStatus[projectId];

  /// 今の状態（休止・完了）にした最後の切り替えに本人が添えた締めのひとこと（本体の`statusNoteOf`と同じ規則）。
  /// 進行中のとき、最後の切り替えが今の状態と合わない（project.mdを手で書き換えた）とき、最後の切り替えにひとことがないときはnull。
  /// 前の休止のひとことを、再開した後や付けずに完了した後へ持ち越さない。
  StatusNote? statusNoteFor(String projectId) {
    final project = projects[projectId];
    if (project == null || project.lifecycle == 'active') return null;
    Map<String, dynamic>? last;
    String at(Map<String, dynamic> c) =>
        c['changed_at'] is String ? c['changed_at'] as String : '';
    for (final c in _statusChanges.values) {
      if (c['project_id'] != projectId) continue;
      if (last == null) {
        last = c;
        continue;
      }
      final order = at(c).compareTo(at(last));
      if (order > 0 ||
          (order == 0 &&
              (c['id'] as String).compareTo(last['id'] as String) > 0)) {
        last = c;
      }
    }
    if (last == null || last['to'] != project.lifecycle) return null;
    final note = last['note'];
    if (note is! String) return null;
    return (status: project.lifecycle, note: note, changedAt: at(last));
  }

  /// 本体が記録した、このプロジェクトの最新の状態変更ID。
  String? latestStatusChangeId(String projectId) {
    final ids =
        _statusChanges.values
            .where((c) => c['project_id'] == projectId)
            .map((c) => c['id'] as String)
            .toList()
          ..sort();
    return ids.lastOrNull;
  }

  /// まだ反映されていない、このプロジェクトの名前・別名・キーワードの変更依頼。
  String? projectDefinitionRequestIdFor(String projectId) =>
      _outstandingDefinition[projectId];

  /// 本体が記録した、このプロジェクトの最新の定義変更ID。
  String? latestDefinitionChangeId(String projectId) {
    final ids =
        _definitionChanges.values
            .where((c) => c['project_id'] == projectId)
            .map((c) => c['id'] as String)
            .toList()
          ..sort();
    return ids.lastOrNull;
  }

  /// まだ反映されていない、このプロジェクトの領域の依頼。
  String? projectAreaRequestIdFor(String projectId) =>
      _outstandingArea[projectId];

  /// 本体が記録した、このプロジェクトの最新の領域の変更ID。
  String? latestAreaChangeId(String projectId) {
    final ids =
        _areaChanges.values
            .where((c) => c['project_id'] == projectId)
            .map((c) => c['id'] as String)
            .toList()
          ..sort();
    return ids.lastOrNull;
  }

  /// まだ反映されていない、このプロジェクトが統合元か統合先になっている統合・取り消しの依頼。
  String? projectMergeRequestIdFor(String projectId) =>
      _outstandingMerge[projectId] ?? _outstandingMergeInto[projectId];

  /// 本体が記録した、このプロジェクトを統合元とする最新の統合・取り消しのID。
  String? latestMergeChangeId(String projectId) {
    final ids =
        _mergeChanges.values
            .where((c) => c['project_id'] == projectId)
            .map((c) => c['id'] as String)
            .toList()
          ..sort();
    return ids.lastOrNull;
  }

  /// 本体が記録した、このプロジェクトを統合先とする最新の統合・取り消しのID。
  String? _latestMergeIntoId(String projectId) {
    final ids =
        _mergeChanges.values
            .where((c) => c['into_id'] == projectId)
            .map((c) => c['id'] as String)
            .toList()
          ..sort();
    return ids.lastOrNull;
  }

  /// 統合と取り消しの記録。反映の確認には統合元と統合先の定義の前後のhashを使う。
  void _readMergeChanges() {
    final pattern = RegExp(
      r'^90_system/project-merges/(PMG-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            !projectMergeActions.contains(j['action']) ||
            j['from_id'] is! String ||
            j['into_id'] is! String ||
            j['from_before_hash'] is! String ||
            j['from_after_hash'] is! String) {
          throw const FormatException();
        }
        _mergeChanges[j['id'] as String] = {
          ...j,
          'project_id': j['from_id'],
          'before_hash': j['from_before_hash'],
          'after_hash': j['from_after_hash'],
        };
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  void _readDefinitionChanges() {
    final pattern = RegExp(
      r'^90_system/project-definitions/(PDEF-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            j['before_hash'] is! String ||
            j['after_hash'] is! String) {
          throw const FormatException();
        }
        _definitionChanges[j['id'] as String] = j;
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  void _readAreaChanges() {
    final pattern = RegExp(
      r'^90_system/project-areas/(PAREA-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            (j['to'] != null && !validArea(j['to'])) ||
            j['before_hash'] is! String ||
            j['after_hash'] is! String) {
          throw const FormatException();
        }
        _areaChanges[j['id'] as String] = j;
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  void _readStatusChanges() {
    final pattern = RegExp(
      r'^90_system/project-status/(PST-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['project_id'] is! String ||
            !projectLifecycles.contains(j['to']) ||
            j['before_hash'] is! String ||
            j['after_hash'] is! String ||
            j['changed_at'] is! String ||
            // 締めのひとこと（任意）は、休止・完了にした記録にだけ、本体の検査を通る形で付く。
            (j.containsKey('note') &&
                (j['to'] == 'active' ||
                    !validStatusNote(j['note']) ||
                    normalizeDayNote(j['note'] as String) != j['note'])) ||
            // 再開を考える日（任意）は、休止にした記録にだけ付く。
            (j.containsKey('resume_on') &&
                (j['to'] != 'paused' || !validScheduleDate(j['resume_on'])))) {
          throw const FormatException();
        }
        _statusChanges[j['id'] as String] = j;
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  bool isPinned(String id) => pinned.contains(id) && projects.containsKey(id);

  /// ピン留めしたプロジェクトを、本人が決めた順に並べる。休止・完了のものも含む。
  List<HubProject> get pinnedProjects {
    final seen = <String>{};
    return [
      for (final id in pinned)
        if (seen.add(id)) ?projects[id],
    ];
  }

  /// 進行中のプロジェクトを、ピン留めしたものから本人が決めた順に、残りは最後に動いた日時（最新の根拠と、定例の回の完了の新しいほう）が新しい順に並べる。
  /// 根拠のないものは後ろへ置き、同じ日時ならID順。
  List<HubProject> get actionableProjects {
    final front = pinnedProjects.where((p) => p.active).toList(),
        ids = front.map((p) => p.id).toSet();
    return [
      ...front,
      ...projects.values.where((p) => p.active && !ids.contains(p.id)).toList()
        ..sort((a, b) {
          final x = a.lastActivityAt, y = b.lastActivityAt;
          if (x != null && y != null && x != y) return y.compareTo(x);
          if ((x == null) != (y == null)) return x == null ? 1 : -1;
          return a.id.compareTo(b.id);
        }),
    ];
  }

  /// ピン留めを先頭に、進行中を次に、休止・完了・統合済みを後ろに並べたプロジェクト。
  List<HubProject> get orderedProjects {
    final front = pinnedProjects, ids = front.map((p) => p.id).toSet();
    final rest = projects.values.where((p) => !ids.contains(p.id));
    return [
      ...front,
      ...rest.where((p) => p.active),
      ...rest.where((p) => !p.active),
    ];
  }

  void _projectRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? changeId, {
    required Map<String, Map<String, dynamic>> records,
    required String? Function(String projectId) latest,
    required Map<String, String> outstanding,
    required String what,
  }) {
    final projectId = m['project_id'] as String,
        current = projects[projectId]?.definitionHash;
    var waiting = false;
    if (item.state == 'accepted') {
      final record = records[changeId];
      if (record == null) {
        waiting = current == m['project_hash'];
        item.detail = waiting
            ? 'Mac miniが受け取り済み。プロジェクト定義の同期を待っています。'
            : 'Mac miniが受け取り済み。変更記録の同期を待っています。';
      } else if (current == record['before_hash'] &&
          latest(projectId) == changeId) {
        waiting = true;
        item.detail = 'Mac miniが受け取り済み。プロジェクト定義の同期を待っています。';
      } else {
        item.detail = current == record['after_hash']
            ? '$whatをMac miniが反映しました。'
            : '$whatをMac miniが反映しました（その後に別の変更があります）。';
      }
    } else if (item.state == 'waiting') {
      waiting = current == m['project_hash'];
    }
    if (waiting) outstanding[projectId] = item.id;
  }

  /// 本体が書くキーワードの候補（90_system/project-keyword-hints.json）を読む。読めなければ問題として示し、候補を出さない。
  void _readKeywordHints() {
    const path = keywordHintsPath;
    final raw = snapshot.files[path];
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      if (newerSchema(j)) {
        _noteNewer(path);
        return;
      }
      int count(Object? v, {int min = 0}) {
        if (v is! int || v < min) throw const FormatException();
        return v;
      }

      final generated = timestamp(j['generated_at']);
      if (j['schema_version'] != 1 ||
          generated == null ||
          j['projects'] is! List) {
        throw const FormatException();
      }
      final byProject = <String, ProjectKeywordHints>{};
      for (final p in j['projects'] as List) {
        if (p is! Map ||
            p['project_id'] is! String ||
            !projectIdPattern.hasMatch(p['project_id']) ||
            p['title'] is! String ||
            p['hints'] is! List) {
          throw const FormatException();
        }
        byProject[p['project_id'] as String] = ProjectKeywordHints(
          projectId: p['project_id'] as String,
          title: p['title'] as String,
          hintless: count(p['hintless']),
          hints: [
            for (final h in p['hints'] as List)
              if (h is! Map ||
                  h['term'] is! String ||
                  (h['term'] as String).isEmpty ||
                  h['input_ids'] is! List ||
                  !(h['input_ids'] as List).every(
                    (id) => id is String && inputIdPattern.hasMatch(id),
                  ))
                throw const FormatException()
              else
                KeywordHint(
                  term: h['term'] as String,
                  memos: count(h['memos'], min: 1),
                  others: count(h['others']),
                  inputIds: List<String>.from(h['input_ids'] as List),
                ),
          ],
        );
      }
      keywordHints = KeywordHints(
        generatedAt: generated,
        windowDays: count(j['window_days'], min: 1),
        minMemos: count(j['min_memos'], min: 1),
        projects: byProject,
      );
    } catch (_) {
      keywordHints = null;
      _problem(path);
    }
  }

  /// このプロジェクトに今出すキーワードの候補。一覧の後で定義に加わった語（名前・別名・キーワード）と、
  /// 「候補にしない」を依頼済みの語は除く。統合済み・進行中でないプロジェクトには出さない（本体と同じ）。
  List<KeywordHint> keywordHintsFor(HubProject project) {
    if (project.merged ||
        project.mergedInto != null ||
        project.lifecycle != 'active') {
      return const [];
    }
    final hints = keywordHints?.projects[project.id]?.hints;
    if (hints == null) return const [];
    final known = {
      for (final t in [project.title, ...project.aliases, ...project.keywords])
        keywordTermKey(t),
    };
    return [
      for (final h in hints)
        // 送れない語（本体の上限を超える・前後に空白があるなど）は、加えることも候補から外すこともできないので出さない。
        if (validKeywordHintTerm(h.term) &&
            !known.contains(h.key) &&
            keywordHintDismissRequestIdFor(project.id, h.term) == null)
          h,
    ];
  }

  /// 反映を待っている、この語の「候補にしない」の依頼。
  String? keywordHintDismissRequestIdFor(String projectId, String term) =>
      _outstandingKeywordHintDismissals['$projectId/${keywordTermKey(term)}'];

  /// 「候補にしない」の反映状況。本体の候補の一覧からその語が消えていれば反映済みとする。
  void _keywordHintDismissRequest(IntakeStatus item, Map<String, dynamic> m) {
    final projectId = m['project_id'] as String,
        key = keywordTermKey(m['term'] as String);
    final shown =
        keywordHints?.projects[projectId]?.hints.any((h) => h.key == key) ??
        false;
    if (item.state == 'waiting' || (item.state == 'accepted' && shown)) {
      _outstandingKeywordHintDismissals['$projectId/$key'] = item.id;
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。キーワードの候補の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '「候補にしない」をMac miniが反映しました。';
    }
  }
}
