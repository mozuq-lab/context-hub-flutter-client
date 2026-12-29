part of '../review_candidates.dart';

/// 確認待ち一覧（`90_system/review/index.json`）の読み取りと候補ごとの形の確かめ、読み取った一覧からの取り出し。
extension ReviewRepositoryIndex on ReviewRepository {
  /// 一覧を読み、[ReviewRepository.projects]・[ReviewRepository.items]・[ReviewRepository.warnings]を埋める。コンストラクターから1回だけ呼ぶ。
  void _readIndex() {
    final staleRejects = IntakeFeatures.parse(
      snapshot.files[intakeFeaturesPath],
    ).staleReject;
    final raw = snapshot.files['90_system/review/index.json'];
    if (raw == null) {
      warnings.add('候補の一覧が、まだこの端末に届いていません。Mac miniが一覧を作り、同期されると、「確認」に並びます。');
      return;
    }
    try {
      final root = jsonDecode(raw) as Map;
      if (root['schema_version'] != 1 ||
          timestamp(root['generated_at']) == null ||
          root['items'] is! List) {
        throw const FormatException();
      }
      generatedAt = timestamp(root['generated_at']);
      for (final value in root['projects'] as List? ?? []) {
        final p = Map<String, dynamic>.from(value as Map), id = p['id'];
        if (id is! String ||
            !projectIdPattern.hasMatch(id) ||
            p['title'] is! String ||
            p['path'] != '10_projects/$id/project.md' ||
            p['hash'] is! String ||
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(p['hash']) ||
            projects.any((v) => v['id'] == id)) {
          throw const FormatException();
        }
        // 定義が未同期か、一覧を作った後に変わったプロジェクトは「使う場所」から外すだけにする
        // （1件の食い違いで、確認待ち全体を読めない扱いにしない）。その定義に依る候補は、下の依存の照合で操作できなくなる。
        final raw = snapshot.files[p['path']];
        if (raw == null || digest(raw) != p['hash']) {
          if (!warnings.contains(ReviewRepository.projectsStaleWarning)) {
            warnings.add(ReviewRepository.projectsStaleWarning);
          }
          continue;
        }
        projects.add(p);
      }
      final rows = List<dynamic>.from(root['items'] as List);
      if (root.containsKey('pages')) {
        final pages = root['pages'] as List, seen = <String>{};
        if (rows.isNotEmpty || pages.length > 5000) {
          throw const FormatException();
        }
        for (final page in pages) {
          try {
            final path = page['path'] as String;
            if (!RegExp(
                  r'^90_system/review/page-\d{5}\.json$',
                ).hasMatch(path) ||
                !seen.add(path)) {
              throw const FormatException();
            }
            final value = snapshot.files[path];
            if (value == null || digest(value) != page['hash']) {
              throw const FormatException();
            }
            final parsed = jsonDecode(value) as Map;
            if (parsed['schema_version'] != 1 || parsed['items'] is! List) {
              throw const FormatException();
            }
            rows.addAll(parsed['items'] as List);
          } catch (_) {
            warnings.add('候補の一覧の一部が、まだこの端末に届いていません。同期されると、「確認」に並びます。');
          }
        }
      }
      if (rows.length > 5000) throw const FormatException();
      // 候補ごとに読み直さないよう、未整理のメモのmetaとファイルのhashは1回だけ求める。
      // 読めないメモはnullとして残す（根拠のあるすべての候補を未同期扱いにする）。
      final inbox = <Map<String, dynamic>?>[
        for (final entry in snapshot.files.entries)
          // 同期の競合コピーは原文として数えない（読めない写しで根拠のある候補が全部未同期にならないように）。
          if (entry.key.startsWith('00_inbox/') &&
              entry.key.endsWith('.md') &&
              !isConflictCopy(entry.key))
            _metaOf(entry.value),
      ];
      final hashes = <String, String?>{};
      String? hashOf(String path) => hashes.putIfAbsent(path, () {
        final actual = snapshot.files[path];
        return actual == null ? null : digest(actual);
      });
      final ids = <String>{};
      for (final row in rows) {
        try {
          final data = Map<String, dynamic>.from(row as Map);
          _validate(data);
          final c = ReviewCandidate(data, staleReject: staleRejects);
          if (!ids.add(c.id)) {
            items.removeWhere((i) => i.id == c.id);
            warnings.add('候補の一覧に同じ候補が重なっているため、その候補は出していません。Mac miniが一覧を作り直すのを待ってください。');
            continue;
          }
          var valid = snapshot.recognized && snapshot.warnings.isEmpty;
          for (final entry in c.dependencies.entries) {
            if (hashOf(entry.key) != entry.value) valid = false;
          }
          // indexの生成後に到着した訂正も調べる。正本の最終判定はMiniが行う。
          final found = <String>{};
          var historyCorrection = false;
          for (final m in inbox) {
            if (m == null) {
              if (c.inputIds.isNotEmpty) valid = false;
              continue;
            }
            if (c.inputIds.contains(m['id'])) found.add(m['id'] as String);
            if (c.inputIds.contains(m['corrects_input_id']) &&
                !c.inputIds.contains(m['id'])) {
              if (c.actionable) {
                valid = false;
              } else if (['approved', 'rejected'].contains(c.status)) {
                historyCorrection = true;
              }
            }
          }
          if (!found.containsAll(c.inputIds)) valid = false;
          if (historyCorrection && !c.warnings.any((w) => w.contains('訂正'))) {
            c.warnings.add('判断後に元のメモが訂正されています。判断時点の内容を表示しています。');
          }
          items.add(
            valid
                ? c
                : ReviewCandidate(
                    data,
                    status: 'unavailable',
                    reflected: false,
                    warnings: [
                      ...c.warnings,
                      'この候補の記録がそろっていません（同期の途中か、後から変わったのかもしれません）。同期の後に読み直してください。',
                    ],
                  ),
          );
        } catch (_) {
          warnings.add('形の正しくない候補があるため、その候補は出していません。Mac miniが一覧を作り直すのを待ってください。');
        }
      }
    } catch (_) {
      warnings.add(
        _newer(raw)
            ? '候補の一覧を、本体が新しい形式で書いています。アプリを更新してください。'
            : '候補の一覧を読めません。同期の途中かもしれません。同期が済んでも続くときは、Mac miniが一覧を作り直すのを待ってください。',
      );
    }
  }

  static bool _newer(String raw) {
    try {
      return newerSchema(jsonDecode(raw));
    } catch (_) {
      return false;
    }
  }

  static void _validate(Map<String, dynamic> d) {
    if (d['retired'] != null && d['retired'] is! bool) {
      throw const FormatException();
    }
    for (final key in ['suggestedTarget', 'adoptedTarget']) {
      if (d[key] != null) {
        AdoptionTarget.fromJson(Map<String, dynamic>.from(d[key] as Map));
      }
    }
    for (final value in d['projectSuggestions'] as List? ?? []) {
      final p = value as Map;
      if (p['projectId'] is! String ||
          !projectIdPattern.hasMatch(p['projectId']) ||
          p['title'] is! String ||
          !['explicit', 'inferred'].contains(p['source']) ||
          p['confidence'] != null &&
              (p['confidence'] is! num ||
                  p['confidence'] < 0 ||
                  p['confidence'] > 1)) {
        throw const FormatException();
      }
    }

    final id = d['id'] as String,
        kind = d['kind'] as String,
        status = d['status'] as String,
        path = d['path'] as String;
    if (!RegExp(r'^(?:P?CAN)-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(id) ||
        ![
          'project',
          'knowledge',
          'decision',
          'preference',
          'unknown',
        ].contains(kind) ||
        ![
          'pending',
          'approved',
          'rejected',
          'stale',
          'unavailable',
        ].contains(status) ||
        path !=
            '90_system/${id.startsWith('PCAN-') ? 'project-candidates' : 'candidates'}/$id.md') {
      throw const FormatException();
    }
    for (final key in ['title', 'claim', 'rationale', 'candidateHash']) {
      if (d[key] is! String) throw const FormatException();
    }
    for (final key in [
      'supersedes',
      'targetPath',
      'decisionId',
      'confirmationToken',
      'generatedAt',
    ]) {
      if (d[key] != null && d[key] is! String) throw const FormatException();
    }
    for (final key in ['aliases', 'keywords']) {
      if (d[key] != null) {
        final values = List<String>.from(d[key] as List);
        if (values.length > 100 || values.any((s) => s.length > 1000)) {
          throw const FormatException();
        }
      }
    }
    if (d['supersedes'] != null &&
        !RegExp(
          r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$',
        ).hasMatch(d['supersedes'] as String)) {
      throw const FormatException();
    }
    // 同じ対象を指すプロジェクト案のまとめ。代表の案（duplicates）とまとめられた案（duplicateOf）は両立しない。
    final proposal = RegExp(r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$');
    for (final key in ['duplicateOf', 'coveredBy']) {
      final other = d[key];
      if (other != null &&
          (kind != 'project' ||
              other is! String ||
              !proposal.hasMatch(other) ||
              other == id)) {
        throw const FormatException();
      }
    }
    if (d['duplicates'] != null) {
      final others = List<String>.from(d['duplicates'] as List);
      if (kind != 'project' ||
          d['duplicateOf'] != null ||
          others.isEmpty ||
          others.length > 5000 ||
          others.toSet().length != others.length ||
          others.any((o) => !proposal.hasMatch(o) || o == id)) {
        throw const FormatException();
      }
    }
    // ほぼ同じ内容としてまとめた方針の候補（代表の候補のfoldedと、まとめた候補のfoldedInto）。両立しない。
    final knowledgeId = RegExp(r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$');
    if (d['foldedInto'] != null &&
        (kind == 'project' ||
            d['foldedInto'] is! String ||
            !knowledgeId.hasMatch(d['foldedInto']) ||
            d['foldedInto'] == id ||
            d['folded'] != null)) {
      throw const FormatException();
    }
    if (d['folded'] != null) {
      final folded = d['folded'];
      if (kind == 'project' ||
          folded is! List ||
          folded.isEmpty ||
          folded.length > 5000 ||
          folded.any(
            (f) =>
                f is! Map ||
                f['id'] is! String ||
                !knowledgeId.hasMatch(f['id']) ||
                f['id'] == id ||
                !const ['same-text', 'ai'].contains(f['source']),
          )) {
        throw const FormatException();
      }
    }
    // 既にあるプロジェクトと似ている確認待ちの案に付く、似ているプロジェクトのID。
    if (d['similarProjects'] != null) {
      final similar = List<String>.from(d['similarProjects'] as List);
      if (kind != 'project' ||
          similar.length > 100 ||
          similar.any((id) => !projectIdPattern.hasMatch(id))) {
        throw const FormatException();
      }
    }
    if (d['targetPath'] != null && !validPath(d['targetPath'] as String)) {
      throw const FormatException();
    }
    final inputs = List<String>.from(d['inputIds'] as List),
        warn = List<String>.from(d['warnings'] as List),
        deps = Map<String, dynamic>.from(d['dependencies'] as Map);
    if (inputs.length > 33 ||
        inputs.any((i) => !inputIdPattern.hasMatch(i)) ||
        warn.length > 100 ||
        d['reflected'] is! bool) {
      throw const FormatException();
    }
    final sha = RegExp(r'^[a-f0-9]{64}$');
    for (final e in deps.entries) {
      if (!validPath(e.key) ||
          !RegExp(
            r'^(00_inbox|10_projects|30_knowledge|90_system)/',
          ).hasMatch(e.key) ||
          (e.value != null &&
              (e.value is! String || !sha.hasMatch(e.value as String)))) {
        throw const FormatException();
      }
    }
    if (status == 'pending') {
      final project = kind == 'project',
          apr =
              '90_system/${project ? 'project-approvals/PAPR-' : 'approvals/APR-'}${id.substring(project ? 5 : 4)}.json';
      if (kind == 'unknown' ||
          (project && (d['aliases'] is! List || d['keywords'] is! List)) ||
          id.startsWith('PCAN-') != project ||
          !sha.hasMatch(d['candidateHash'] as String) ||
          deps[path] != d['candidateHash'] ||
          !deps.containsKey(apr) ||
          deps[apr] != null ||
          (project &&
              (d['confirmationToken'] is! String ||
                  !sha.hasMatch(d['confirmationToken'] as String)))) {
        throw const FormatException();
      }
    }
  }

  void validateTarget(AdoptionTarget target) {
    if (!targetAvailable(target)) {
      throw const FormatException('使う場所のプロジェクトが変わったか、まだ同期されていません。');
    }
  }

  /// 採用先として今も選べるか（プロジェクトなら、確認待ち一覧のプロジェクトの定義と一致している）。
  bool targetAvailable(AdoptionTarget target) {
    if (target.scope == 'global') return true;
    final p = projects.where((p) => p['id'] == target.projectId).firstOrNull;
    return p != null &&
        p['hash'] == target.projectHash &&
        digest(snapshot.files[p['path']] ?? '') == target.projectHash;
  }

  List<ReviewCandidate> get pending =>
      items.where((i) => i.status == 'pending').toList();
  List<ReviewCandidate> get attention =>
      items.where((i) => ['stale', 'unavailable'].contains(i.status)).toList();
  List<ReviewCandidate> get history =>
      items.where((i) => ['approved', 'rejected'].contains(i.status)).toList();
  ReviewCandidate? byId(String id) => _byId[id];
}

/// 未整理のメモのmeta。読めなければnull。
Map<String, dynamic>? _metaOf(String raw) {
  try {
    return parseMarkdown(raw).meta;
  } catch (_) {
    return null;
  }
}
