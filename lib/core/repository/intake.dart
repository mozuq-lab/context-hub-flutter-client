part of '../repository.dart';

/// 受付（Input/の依頼と、本体の受け取り・断りの記録）と、訂正のチェーン・整理のやり直しの読み取り。
final _associationIndexes = Expando<Map<String, List<String>>>();
final _hash64 = RegExp(r'^[0-9a-f]{64}$');
final _epoch = DateTime.utc(1970);

extension HubRepositoryIntake on HubRepository {
  /// この依頼を、Mac miniがもう受け取ったか（取り消せるのは受け取る前まで。画面には、次の反映で載る）。
  bool requestReceived(String? requestId) =>
      requestId != null &&
      intake.any((s) => s.id == requestId && s.state != 'waiting');

  /// 整理（AIの読み取り）に失敗したメモの、本体のreceiptの試行回数。失敗していない・receiptがなければnull。
  int? failedAttemptsFor(String inputId) {
    final receipt = _receipts[inputId];
    if (receipt == null || receipt['status'] != 'failed') return null;
    final attempts = receipt['attempts'];
    return attempts is int && attempts >= 1 ? attempts : null;
  }

  /// 失敗したメモのreceiptに本体が書いた理由（モデルの応答の誤りなど）。なければnull。
  String? organizeErrorFor(String inputId) {
    final receipt = _receipts[inputId];
    if (receipt == null || receipt['status'] != 'failed') return null;
    return receipt['error'] as String?;
  }

  /// やり直しを本体が記録し、次の整理で試すのを待っている（今の失敗と同じ試行回数の依頼がある）。
  bool organizeRetryQueued(String inputId) {
    final attempts = failedAttemptsFor(inputId);
    return attempts != null &&
        _organizeRetries.any(
          (r) => r.inputId == inputId && r.attempts == attempts,
        );
  }

  /// やり直しを頼める失敗か（本体が断らないもの）。訂正が届いた・訂正を依頼中のメモは、訂正した後のメモが整理されるので頼まない。
  bool organizeRetryable(String inputId) {
    final record = _inputs[inputId];
    if (record == null ||
        record.kind == 'action' ||
        failedAttemptsFor(inputId) == null) {
      return false;
    }
    final chain = correctionChainOf(record.id);
    return chain != null &&
        chain.last.sourceId == inputId &&
        correctionRequestIdFor(record.id) == null;
  }

  /// AIの読み取りに失敗していて、まだやり直しを頼んでいないメモ（新しい順）。
  List<HubRecord> get organizeFailures => [
    for (final e in _receipts.entries)
      if (e.value['status'] == 'failed' &&
          organizeRetryable(e.key) &&
          organizeRetryRequestIdFor(e.key) == null &&
          !organizeRetryQueued(e.key))
        ?_inputs[e.key],
  ]..sort((a, b) => (b.at ?? _epoch).compareTo(a.at ?? _epoch));

  /// 関連付けの記録（90_system/associations/<メモのID>/<ファイル>）を、メモのIDごとにまとめた索引。
  /// メモごとにVault全体を探さないよう、読み込みごとに1回だけ作る。
  Map<String, List<String>> get _associationIndex =>
      _associationIndexes[snapshot] ??= () {
        const root = '90_system/associations/';
        final index = <String, List<String>>{};
        for (final path in snapshot.files.keys) {
          if (!path.startsWith(root)) continue;
          final rest = path.substring(root.length), slash = rest.indexOf('/');
          if (slash <= 0 || rest.indexOf('/', slash + 1) != -1) continue;
          (index[rest.substring(0, slash)] ??= []).add(path);
        }
        return index;
      }();

  /// 前の定義一覧で求めた関連付けのうち、関連が付いた最新のもの（今の定義一覧のものは除く）。壊れた記録は飛ばす（doctorが示す）。
  Map? _previousAssociation(
    String inputId,
    String evidenceHash,
    String registry,
  ) {
    final prefix = '$evidenceHash.';
    Map? best;
    DateTime? bestAt;
    for (final path in _associationIndex[inputId] ?? const <String>[]) {
      final name = path.substring(path.lastIndexOf('/') + 1);
      if (!name.startsWith(prefix) || !name.endsWith('.json')) continue;
      final other = name.substring(prefix.length, name.length - 5);
      // 本体と同じく、<証拠のハッシュ>.<定義一覧のハッシュ>.json の形の記録だけを見る。
      if (other == registry || !_hash64.hasMatch(other)) continue;
      final text = snapshot.files[path];
      if (text == null) continue;
      try {
        final record = jsonDecode(text) as Map;
        final at = timestamp(record['associated_at']);
        if (record['status'] != 'associated' ||
            record['input_id'] != inputId ||
            record['evidence_hash'] != evidenceHash ||
            record['registry_hash'] != other ||
            at == null) {
          continue;
        }
        if (bestAt == null || at.isAfter(bestAt)) {
          best = record;
          bestAt = at;
        }
      } catch (_) {
        continue;
      }
    }
    return best;
  }

  /// 反映を待っている（本体がまだ記録していない）、このメモのやり直しの依頼。
  String? organizeRetryRequestIdFor(String inputId) =>
      _outstandingRetries[inputId];

  /// 整理のやり直しの記録。今のreceiptが失敗のままで試行回数が同じ間は、次の整理で試すのを待っている。
  void _readOrganizeRetries() {
    final pattern = RegExp(
      r'^90_system/organize-retries/(ORT-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        final attempts = j['attempts'];
        if (j['schema_version'] != 1 ||
            j['id'] != match.group(1) ||
            j['input_id'] is! String ||
            !inputIdPattern.hasMatch(j['input_id']) ||
            attempts is! int ||
            attempts < 1) {
          throw const FormatException();
        }
        _organizeRetries.add((
          id: j['id'] as String,
          inputId: j['input_id'] as String,
          attempts: attempts,
        ));
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  void _corrections() {
    const pendingNotice = '訂正未反映です。旧要約の可能性があるため、訂正原文を確認してください。';
    const unconfirmedNotice = '訂正を読み取り済みですが、表示への反映未確認です。訂正原文も確認してください。';
    const reflectedNotice = '訂正原文と対応する要約です。未検証の内容を確認してください。';
    // 行動の文面の訂正は整理しない。NOWに直した文面が載るまで、表示への反映を確かめていない。
    const actionNotice = '次の一手の文面を直しました。現状への反映未確認です。元の文面も原文に残っています。';
    final projectStates = <String, List<String>>{};
    final children = <String, HubRecord>{}, visited = <String>{};
    for (final r in _inputs.values.where((r) => r.kind == 'correction')) {
      final target = r.metadata['corrects_input_id'] as String;
      if (!_inputs.containsKey(target) ||
          children.containsKey(target) ||
          target == r.sourceId) {
        _problem(r.path);
        continue;
      }
      children[target] = r;
    }
    // 登録簿hashは、元メモごとに変わらないので1回だけ計算する。
    String? registryCache;
    String registryHash() => registryCache ??= projectRegistryHash(
      projects.values,
      withOutcome: intakeFeatures.projectOutcome != null,
    );

    // ファイルのhashも、訂正の連なりごとに計算し直さない。
    final fileHashes = <String, String>{};
    String fileHash(String path) =>
        fileHashes[path] ??= digest(snapshot.files[path]!);
    final roots = _inputs.values.where((r) => r.kind != 'correction').toList()
      ..sort((a, b) => (a.at?.compareTo(b.at ?? DateTime(0)) ?? 0));
    for (final root in roots) {
      final chain = <HubRecord>[root], seen = <String>{root.sourceId};
      while (children.containsKey(chain.last.sourceId)) {
        final next = children[chain.last.sourceId]!;
        if (!seen.add(next.sourceId) || chain.length > 32) {
          _problem(next.path);
          break;
        }
        chain.add(next);
        visited.add(next.sourceId);
      }
      Map<String, dynamic>? receipt;
      for (final r in chain) {
        final candidate = _receipts[r.sourceId];
        if (candidate?['status'] == 'organized') receipt = candidate;
      }
      final processedIndex = chain.indexWhere(
        (r) => r.sourceId == receipt?['input_id'],
      );
      if (processedIndex > 0) {
        final evidence = chain.take(processedIndex + 1).toList();
        if (receipt!['root_input_id'] != root.sourceId ||
            jsonEncode(receipt['evidence_ids']) !=
                jsonEncode(evidence.map((r) => r.sourceId).toList()) ||
            receipt['evidence_hash'] !=
                digest(
                  evidence
                      .map((r) => '${r.sourceId}:${fileHash(r.path)}')
                      .join('\n'),
                )) {
          _problem(chain[processedIndex].path);
          receipt = null;
        }
      }
      // 統合済みのプロジェクトを指す帰属（本人の指定・AIの関連候補）は、統合先のものとして読む。
      final owner = root.metadata['project'] is String
          ? resolveProject(root.metadata['project'] as String)
          : null;
      final related = <String>{?owner};
      String? summary;
      if (receipt != null) {
        final organizedResult = receipt['result'] as Map;
        if (organizedResult['summary'] is String) {
          summary = organizedResult['summary'] as String;
        }
        var candidates = organizedResult['project_candidates'];
        final registry = registryHash();
        final evidence = chain
            .take(processedIndex + 1)
            .map((r) => '${r.sourceId}:${fileHash(r.path)}')
            .join('\n');
        final evidenceHash = digest(evidence);
        // 誤りとして外した項目のメモを本体が読み直していれば、その関連候補を使う。
        final reread = _appliedReread(root, chain.last, receipt, evidenceHash);
        if (reread != null) {
          candidates = reread.candidates;
          // 本体のoverlayRereadと同じく、アイデアとして保存した入力と、読み直しでアイデアへ変わった入力は要約を変えない。
          if (organizedResult['category'] != 'idea' &&
              reread.category != 'idea' &&
              reread.summary is String) {
            summary = reread.summary as String;
          }
        }
        final associationPath =
            '90_system/associations/${root.sourceId}/$evidenceHash.$registry.json';
        Map? association;
        if (snapshot.files.containsKey(associationPath)) {
          try {
            final current =
                jsonDecode(snapshot.files[associationPath]!) as Map;
            if (current['input_id'] != root.sourceId ||
                current['evidence_hash'] != evidenceHash ||
                current['registry_hash'] != registry) {
              throw const FormatException();
            }
            association = current;
          } catch (_) {
            _problem(associationPath);
          }
        }
        // 本体（associations.tsのpreviousAssociation）と同じく、今の定義一覧での関連付けがまだない（または失敗した）間は、
        // 前の定義一覧で求めた関連付けのうち最新のものを使う（定義を少し変えただけで関連が消えないように）。
        if ((association == null || association['status'] == 'failed') &&
            owner == null &&
            receipt['project_registry_hash'] != registry) {
          association =
              _previousAssociation(root.sourceId, evidenceHash, registry) ??
              association;
        }
        if (association != null && association['status'] == 'associated') {
          final at = timestamp(association['associated_at']);
          // 本体と同じく、関連の見直しより後の読み直しを優先する。
          if (reread == null || at == null || reread.at.isBefore(at)) {
            candidates = association['project_candidates'];
          }
        }
        // 本人が「別のプロジェクトの話」として外したプロジェクトは、AIが推定した関連から除く（本人が指定したプロジェクトは変えない）。
        // 本体と同じく、外す記録と本人の指定はどちらも統合先に読み替えて比べる。
        final wrong = {
          for (final x in _exclusions.values)
            if (x.inputId == root.sourceId &&
                x.reason == 'wrong-project' &&
                resolveProject(x.projectId) != owner)
              resolveProject(x.projectId),
        };
        if (candidates is List) {
          for (final c in candidates) {
            if (c is Map &&
                c['id'] is String &&
                c['confidence'] is num &&
                c['confidence'] >= 0.7 &&
                !wrong.contains(resolveProject(c['id'] as String)) &&
                projects.containsKey(c['id'])) {
              related.add(resolveProject(c['id'] as String));
            }
          }
        }
      }
      // 話ごとに分けている元のメモと、分けるのをやめたメモは、開けるように訂正のつながりだけを残し、数えない。
      final hidden = memoSplits.hides(
        root.sourceId,
        fromSplit: root.metadata['split_from'] != null,
      );
      if (hidden) _splitHidden.addAll(chain.map((r) => r.sourceId));
      (hidden ? _hiddenUnits : _units).add((
        root: root,
        chain: chain,
        receipt: receipt,
        related: related,
        owner: owner,
        summary: summary,
      ));
      if (hidden) continue;
      // 本人が追加した行動はモデルで整理しないため処理記録がない。訂正を含めて「本人が追加した行動」の状態にする。
      final action = root.kind == 'action';
      if (action) {
        for (final r in chain) {
          r.status = 'action';
        }
      }
      if (chain.length == 1) continue;
      // 行動は最新の文面をそのままNOWに載せるため、訂正は整理を待たない（NOWへの反映だけを確かめる）。
      final pending = !action && receipt?['input_id'] != chain.last.sourceId;
      final notice = pending
          ? pendingNotice
          : action
          ? actionNotice
          : unconfirmedNotice;
      final ids = chain.map((r) => r.sourceId).toSet();
      for (final r in records.values) {
        if (ids.contains(r.sourceId) ||
            r.references.any((id) => ids.contains(records[id]?.sourceId))) {
          // 行動の文面を直した注意は、その行動の原文にだけ付ける（NOWはプロジェクトと注意を共有し、反映の注意が別に付く）。
          // 同じ注意は重ねない（訂正が何本あっても1本）。
          final text = action ? '次の一手の文面を直しています。元の文面も原文に残っています。' : notice;
          if ((!action || ids.contains(r.sourceId)) &&
              !r.warnings.contains(text)) {
            r.warnings.add(text);
          }
          for (final c in chain) {
            if (c.id != r.id && !r.references.contains(c.id)) {
              r.references.add(c.id);
            }
          }
        }
      }
      for (final project in projects.values) {
        if (!related.contains(project.id) &&
            !project.references.any(
              (id) => ids.contains(records[id]?.sourceId),
            )) {
          continue;
        }
        final raw = snapshot.files['10_projects/${project.id}/NOW.md'];
        var reflected = false;
        if (!pending &&
            raw != null &&
            project.generatedAt != null &&
            (action || receipt != null) &&
            !project.warnings.any((w) => w.contains('整合性'))) {
          final region = autoRegion(parseMarkdown(raw).body);
          reflected =
              (action ||
                  !project.generatedAt!.isBefore(
                    timestamp(receipt!['organized_at'])!,
                  )) &&
              (region?.auto.contains(
                    '[${chain.last.sourceId}](../../${chain.last.path})',
                  ) ??
                  false);
        }
        projectStates
            .putIfAbsent(project.id, () => [])
            .add(reflected ? reflectedNotice : notice);
        for (final c in chain) {
          if (!project.references.contains(c.id)) project.references.add(c.id);
        }
      }
    }
    // NOWのrecordとprojectはwarningを共有する。全チェーンの判定後に集約し、
    // 後の反映成功で別チェーンの未反映を消さない。
    for (final entry in projectStates.entries) {
      final project = projects[entry.key]!;
      project.warnings.removeWhere(
        (w) => [
          pendingNotice,
          unconfirmedNotice,
          reflectedNotice,
          actionNotice,
        ].contains(w),
      );
      final unresolved = entry.value.where((w) => w != reflectedNotice).toSet();
      project.warnings.addAll(
        unresolved.isEmpty ? [reflectedNotice] : unresolved,
      );
    }
    for (final r in _inputs.values.where(
      (r) => r.kind == 'correction' && !visited.contains(r.sourceId),
    )) {
      _problem(r.path);
    }
  }

  /// 受付ファイル（`Input/`）を読む。依頼の種類ごとの形の確認・見出し・受領結果の確認・反映待ちの記録は、
  /// 登録表（[_intakeKinds]、`repository/intake/`）の定義で行う。
  void _readIntake() {
    final scan = _IntakeScan();
    for (final e in _files.entries.where(
      (e) => e.key.startsWith('Input/') && e.key.endsWith('.md'),
    )) {
      try {
        final doc = parseMarkdown(e.value), m = doc.meta, id = m['request_id'];
        final kind = _intakeKindByOperation[m['operation']];
        if (m['schema_version'] != 1 ||
            id is! String ||
            !requestIdPattern.hasMatch(id) ||
            e.key != 'Input/$id.md' ||
            kind == null ||
            timestamp(m['occurred_at']) == null) {
          throw const FormatException();
        }
        kind.check?.call(this, m, doc);
        final read = _IntakeRead(m, doc);
        kind.prepare?.call(this, read);
        final item = read.item = IntakeStatus(
          id: id,
          path: e.key,
          title: kind.title(this, read),
          at: timestamp(m['occurred_at']),
          operation: m['operation'] as String,
          written: kind.words?.call(m, doc) ?? true,
        );
        final ackPath = '90_system/intake/$id.json',
            ackRaw = snapshot.files[ackPath];
        if (ackRaw != null) {
          final ack = jsonDecode(ackRaw) as Map;
          if (newerSchema(ack)) {
            // 本体が新しい形式で受付を記録した。競合ではないので、更新を案内する。
            item.state = 'unknown';
            item.detail = 'Mac miniが新しい形式で受け取りを記録しました。アプリを更新してください。';
            _noteNewer(ackPath);
          } else if (ack['schema_version'] != 1 ||
              ack['status'] != 'accepted' ||
              ack['path'] != e.key ||
              ack['request_id'] != id ||
              ack['operation'] != m['operation'] ||
              ack['request_hash'] != digest(e.value)) {
            item.state = 'conflict';
          } else {
            item.state = 'accepted';
            final result = ack['result'] as Map;
            final input = kind.resultInput ? _inputs[result['inputId']] : null;
            kind.accept?.call(this, read, result, ack, input);
            if (input?.status == 'organized') item.state = 'organized';
            if (input?.status == 'failed') item.state = 'failed';
          }
        }
        final errorPath = '90_system/intake-errors/${digest(e.key)}.json',
            errorRaw = snapshot.files[errorPath];
        final error = errorRaw == null ? null : jsonDecode(errorRaw) as Map;
        if (error != null && newerSchema(error)) {
          _noteNewer(errorPath);
        } else if (error != null) {
          if (error['schema_version'] != 1 ||
              error['path'] != e.key ||
              !['error', 'conflict'].contains(error['status'])) {
            throw const FormatException();
          }
          if (error['file_hash'] == digest(e.value) &&
              ['waiting', 'conflict'].contains(item.state)) {
            item.state =
                item.state == 'conflict' || error['status'] == 'conflict'
                ? 'conflict'
                : 'rejected';
            item.detail = clip(_intakeErrorDetail(error), 300);
            kind.refused?.call(read, error);
          }
        }
        kind.apply?.call(this, read, scan);
        intake.add(item);
      } catch (_) {
        _problem(e.key);
      }
    }
    intake.sort((a, b) => b.at?.compareTo(a.at ?? DateTime(0)) ?? 0);
    // 札の語彙は、記録より新しい最後の変更が受け付け前か、受け付けたが記録に載る前なら、その値を使う。
    // 断られた変更と、ほかの端末のより新しい変更に負けた変更は使わない。
    for (final MapEntry(key: group, value: items)
        in scan.vocabularies.entries) {
      final shared = sharedPreferences[group];
      (IntakeStatus, ({DateTime at, Map<String, dynamic> value}))? newest;
      for (final v in items) {
        // 同じ日時なら、本体と同じく先に届いた方（受付IDの小さい方）を残す。
        if (newest == null ||
            v.$2.at.isAfter(newest.$2.at) ||
            (v.$2.at == newest.$2.at && v.$1.id.compareTo(newest.$1.id) < 0)) {
          newest = v;
        }
      }
      if (newest case (final item, final entry)?
          when shared?.requestId != item.id &&
              (shared == null || entry.at.isAfter(shared.updatedAt))) {
        final value = group == 'areas'
            ? areasValue(entry.value)
            : contextsValue(entry.value);
        if (value != null) {
          _pendingVocabularies[group] = (items: value, at: entry.at);
        }
      }
    }
    // 同じ組への判断は最後の依頼だけが有効。古い依頼が索引と食い違っても反映待ちにしない。
    final latest = <String, IntakeStatus>{};
    for (final (item, m, _) in scan.ideaLinks) {
      final ids = List<String>.from(m['idea_ids'] as List),
          key = ideaPairKey(ids[0], ids[1]),
          current = latest[key];
      if (current == null ||
          (item.at ?? DateTime(0)).compareTo(current.at ?? DateTime(0)) > 0 ||
          (item.at == current.at && item.id.compareTo(current.id) > 0)) {
        latest[key] = item;
      }
    }
    for (final (item, m, linkId) in scan.ideaLinks) {
      final ids = List<String>.from(m['idea_ids'] as List);
      if (item.state == 'waiting' ||
          latest[ideaPairKey(ids[0], ids[1])] == item) {
        _ideaLinkRequest(item, m, linkId);
      }
    }
    _insightReactionRequests(scan.reactions);
    // CLIなど、この端末の受付ファイルからではない問いの答えも並べる。
    final shown = asks.map((a) => a.answer?.id).whereType<String>().toSet();
    for (final answer in _answers.values) {
      if (shown.contains(answer.id)) continue;
      asks.add(
        AskThread(
          question: answer.question,
          project: answer.project,
          at: answer.askedAt,
          answer: answer,
        ),
      );
    }
    asks.sort((a, b) => b.at.compareTo(a.at));
    _researchFromElsewhere();
  }

  /// 受付失敗の理由。本体のintakeErrorMessageと同じ内容を、アプリの操作に合わせた文で示す。
  static String _intakeErrorDetail(Map error) {
    final reason = error['reason'];
    if (reason is Map && reason['code'] == 'stale-correction-target') {
      final latest = reason['latest_input_id'];
      return '訂正対象が古くなっています（先に別の訂正が届いていました）。'
          '最新の訂正${latest is String && inputIdPattern.hasMatch(latest) ? '（$latest）' : ''}を開き、もう一度訂正してください。';
    }
    if (reason is Map && reason['code'] == 'missing-correction-target') {
      return '訂正対象のメモが見つかりません。同期を確認してください。';
    }
    if (reason is Map && reason['code'] == 'project-exists') {
      return '同じIDのプロジェクトが既にあります。もう一度作成してください。';
    }
    if (reason is Map && reason['code'] == 'project-overlap') {
      final other = reason['project_id'];
      return '名前か別名が既存のプロジェクト${other is String && projectIdPattern.hasMatch(other) ? '（$other）' : ''}と重なるため、作成しませんでした。名前を変えて作成し直すか、既存のプロジェクトを使ってください。';
    }
    if (reason is Map && reason['code'] == 'conflict-target-changed') {
      return '確認した後に現状が変わっていました。再読込して差分を確認し直してください。';
    }
    if (reason is Map && reason['code'] == 'insight-missing') {
      return '今週の気づきが見つかりません（次の週の気づきに入れ替わった可能性があります）。再読込して確かめてください。';
    }
    if (reason is Map && reason['code'] == 'idea-missing') {
      return 'アイデアが見つからないか、分類が取り消されていました。再読込して一覧を確認してください。';
    }
    if (reason is Map && reason['code'] == 'idea-changed') {
      return '確認した後にアイデアが作り直されていました。再読込して内容を確認し、もう一度選んでください。';
    }
    if (reason is Map && reason['code'] == 'project-merged') {
      final target = reason['project_id'];
      return 'このプロジェクトは${target is String && projectIdPattern.hasMatch(target) ? '（$target）に' : ''}統合済みのため、受け付けられませんでした。再読込して、統合先で操作してください。';
    }
    if (reason is Map && reason['code'] == 'project-merge-changed') {
      return '確認した後にプロジェクト定義が変わっていました。再読込して内容を確認し、もう一度依頼してください。';
    }
    if (reason is Map && reason['code'] == 'project-merge-refused') {
      return switch (reason['cause']) {
        'missing' => '統合元か統合先のプロジェクトが見つかりませんでした。同期を確認してください。',
        'already-merged' => '統合元は既に統合済みでした。再読込して確認してください。',
        'target-merged' => '統合先が統合済みのプロジェクトでした。統合先を選び直してください。',
        'has-sources' => '統合元にほかのプロジェクトが統合されています。先にそちらの統合を取り消してください。',
        'not-merged' => '統合されていないため、取り消せませんでした。既に取り消されている可能性があります。',
        'target-mismatch' => '統合先が確認した内容と違っていました。再読込して確認してください。',
        _ => '統合を受け付けられませんでした。再読込して、統合元と統合先を確認してください。',
      };
    }
    if (reason is Map && reason['code'] == 'blocks-refused') {
      return switch (reason['cause']) {
        'self' => '項目そのものは、先に済ませることにできません。',
        'missing' => '先に済ませる項目が見つかりませんでした。同期して現状を確かめ、選び直してください。',
        'closed' => '先に済ませる項目は、もう片付いているか外しています。残っている項目を選んでください。',
        'cycle' =>
          '先に済ませる項目が、この項目を先に済ませることとして待っています（互いに待つと、どちらも動けなくなります）。別の項目を選んでください。',
        _ => '先に済ませることを受け付けられませんでした。再読込して確かめてください。',
      };
    }
    if (reason is Map && reason['code'] == 'day-close-refused') {
      return reason['cause'] == 'missing'
          ? '消す「明日の自分へ」が見当たりませんでした。別の端末で締め直したか、既に消してあります。'
          : '締める日は、今日から$dayCloseBackDays日前までの日を選んでください。';
    }
    if (reason is Map && reason['code'] == 'person-overlap') {
      final other = reason['person_id'];
      return '名前か呼び名が、登録済みの人${other is String && personIdPattern.hasMatch(other) ? '（$other）' : ''}と重なるため、受け付けられませんでした。別の呼び名にするか、登録済みの人の呼び名を見直してください。';
    }
    if (reason is Map && reason['code'] == 'person-changed') {
      return '確認した後に人の定義が変わっていました。再読込して内容を確かめ、もう一度依頼してください。';
    }
    if (reason is Map && reason['code'] == 'person-missing') {
      return '人が見つかりませんでした。既に外されている可能性があります。再読込してください。';
    }
    if (reason is Map && reason['code'] == 'person-exists') {
      return '同じIDの人が既に登録されていました。再読込して一覧を確かめてください。';
    }
    if (reason is Map && reason['code'] == 'person-unchanged') {
      return '名前・呼び名に変更がなかったため、受け付けられませんでした。';
    }
    if (reason is Map && reason['code'] == 'person-invalid') {
      return '名前・呼び名を受け付けられませんでした（${error['code'] ?? '2〜100文字、呼び名は20件まで'}）。';
    }
    if (reason is Map && reason['code'] == 'occurrence-changed') {
      final due = reason['due'];
      return '確認した回の期日が変わっていました（別の端末で先に片付けたか、日付が変わった可能性があります）。'
          '${validScheduleDate(due) ? '今の期日は $due です。' : ''}再読込して確認してください。';
    }
    if (reason is Map && reason['code'] == 'not-repeating') {
      return 'この項目には繰り返しが付いていませんでした。繰り返しが外されたか、日付が変わった可能性があります。再読込して確認してください。';
    }
    if (reason is Map && reason['code'] == 'preferences-secret') {
      final labels = reason['labels'];
      return 'ひな形に秘密情報らしい文字列${labels is List && labels.every((l) => l is String) && labels.isNotEmpty ? '（${labels.join('・')}）' : ''}があるため、ほかの端末とそろえませんでした。ひな形から取り除いてから、もう一度そろえてください。';
    }
    if (reason is Map && reason['code'] == 'happened-on-invalid') {
      final max = reason['max_days'];
      return reason['cause'] == 'future'
          ? '出来事の日付が、記録した日（日本時間）より後でした。日付を選び直して、もう一度保存してください。'
          : '出来事の日付が古すぎました（${max is int ? '$max日' : '本体の設定の日数'}より前は記録できません）。本文に日付を書いて保存してください。';
    }
    if (reason is Map && reason['code'] == 'policy-review-refused') {
      return switch (reason['cause']) {
        'changed' => '確かめた後に方針の内容が変わっていました。再読込して、「確認」の「いま有効な方針」で確かめ直してください。',
        'inactive' => 'この方針はもう有効ではありませんでした（使うのをやめた・置き換えたなど）。再読込して確かめてください。',
        _ => '確かめた方針が見つかりませんでした。同期を確認してください。',
      };
    }
    if (reason is Map && reason['code'] == 'conflict-missing') {
      return '戻す必要のある競合がありませんでした。既に生成版に戻っている可能性があります。';
    }
    if (reason is Map && reason['code'] == 'milestone-refused') {
      // 本体のmilestoneMessageと同じ文。
      return switch (reason['cause']) {
        'duplicate' => '同じ名前の節目が2つあります。名前を変えてから、もう一度操作してください。',
        'passed' => '越えた節目には、項目を入れられません。今の節目かこの先の節目を選んでください。',
        _ => '選んだ節目がありません。別の端末などで外された可能性があります。同期して今の節目を確かめてから、もう一度操作してください。',
      };
    }
    if (reason is Map && reason['code'] == 'revisit-refused') {
      // 本体のrevisitMessageと同じ文。
      return switch (reason['cause']) {
        'kind' => 'また読む日を付けられるのはメモと、AIの作業の記録だけです（次の一手には見直す日を使ってください）。',
        'unchanged' => 'この記録に外す読み返しの予約はありません。',
        _ => 'また読む日を付ける記録が見つかりません。同期してから、記録を確かめ直してください。',
      };
    }
    if (reason is Map && reason['code'] == 'excerpt-refused') {
      // 本体のexcerptMessageと同じ文。
      return switch (reason['cause']) {
        'missing' => '抜き書きする記録が見つかりません。同期してから、記録を確かめ直してください。',
        'kind' => '抜き書きにできるのはメモと、AIの作業の記録だけです。',
        'not-found' => '選んだ文が記録の本文に見つかりません。記録が訂正された可能性があります。再読込して、本文から選び直してください。',
        'duplicate' => 'この記録から同じ文を既に抜き書きしています。',
        'project' => '指定したプロジェクトがありません。同期してから、プロジェクトを選び直してください。',
        _ => 'この抜き書きは既に外されているか、見つかりません。',
      };
    }
    if (reason is Map && reason['code'] == 'metric-refused') {
      // 本体のmetricMessageと同じ文。
      return switch (reason['cause']) {
        'missing' => '選んだ数字がありません。別の端末などで外された可能性があります。同期して今の数字を確かめてから、もう一度操作してください。',
        'duplicate' => '同じ名前の数字が2つあります。名前を変えてから、もう一度操作してください。',
        'future' => '先の日付の値は記録できません。今日までの日付を選んでください。',
        _ => 'その日の値は記録されていません。',
      };
    }
    if (reason is Map && reason['code'] == 'concern-refused') {
      // 本体のconcernMessageと同じ文。
      return switch (reason['cause']) {
        'missing' => '選んだ懸念がありません。別の端末などで閉じられた可能性があります。同期して今の懸念を確かめてから、もう一度操作してください。',
        _ => '同じ文の懸念が2つあります。文を変えてから、もう一度操作してください。',
      };
    }
    if (reason is Map && reason['code'] == 'decision-check-refused') {
      // 本体のdecisionCheckMessageと同じ文。
      return switch (reason['cause']) {
        'target' => '答え合わせの日を付けられるのは、プロジェクトの「まだ決めていないこと」を決まったことにするときだけです。',
        'date' => '答え合わせの日は、明日から$decisionCheckMaxDays日以内の日にしてください。',
        'missing' => 'この決めごとには、答え合わせの日が付いていません。同期して今の記録を確かめてください。',
        'answered' => 'この答え合わせはもう答えています。別の端末で答えた可能性があります。',
        'reopened' => 'この項目は元に戻したため、次に確かめる日へは延ばせません（よかった・まずかった は残せます）。',
        _ => '「まだ分からない」には次に確かめる日を付け、ほかの答えには日を付けないでください。',
      };
    }
    if (reason is Map && reason['code'] == 'decision-mark-refused') {
      // 本体のdecisionMarkMessageと同じ文。
      return switch (reason['cause']) {
        'reopened' => 'この項目は元に戻しています。もう一度決まったことにしてから、「決めたこと」に入れてください。',
        _ => 'この問いが決まった記録が見つかりません。同期して決めたことの一覧を確かめてください。',
      };
    }
    if (reason is Map && reason['code'] == 'memo-split-refused') {
      return memoSplitMessages[reason['cause']] ??
          memoSplitMessages['missing']!;
    }
    if (reason is Map &&
        reason['code'] == 'correction-refused' &&
        reason['cause'] == 'memo-split') {
      return 'このメモは話ごとに分けています。分けたメモの方を直すか、分けるのをやめてから直してください。';
    }
    if (reason is Map && reason['code'] == 'period-note-refused') {
      // 本体のperiodNoteMessageと同じ文。
      return 'まだ始まっていない月・年には、ひとことを残せません。';
    }
    if (reason is Map && reason['code'] == 'resume-date-refused') {
      // 本体のprojectResumeMessageと同じ文。
      final days = reason['max_days'];
      return 'また始めるかを考える日は、決めた日の翌日から${days is int ? days : projectResumeMaxDays}日以内の日にしてください。日を選び直して、もう一度操作してください。';
    }
    if (reason is Map && reason['code'] == 'options-refused') {
      // 本体のitemOptionsMessageと同じ文。
      return switch (reason['cause']) {
        'not-open' => '選択肢を並べられるのは「まだ決めていないこと」の項目だけです。次の一手は、そのまま進めるか完了にしてください。',
        'unassigned' => 'プロジェクト未定の行には選択肢を並べられません。プロジェクトに移してから、その「まだ決めていないこと」に並べてください。',
        'no-options' => 'この項目には選択肢が並んでいません。同期して今の項目を確かめてください。',
        'choice-missing' => '選んだ選択肢が、今の並びにありません。別の端末などで選択肢が直された可能性があります。同期して今の選択肢から選び直してください。',
        _ => '選んだ選択肢を添えられるのは、決まったことにするときだけです。',
      };
    }
    if (reason is Map && reason['code'] == 'question-refused') {
      // 本体のquestionMessageと同じ文。
      return switch (reason['cause']) {
        'not-delegated' => '質問を残せるのは、自分で「AIに任せる」の印を付けた項目だけです。',
        'open' => 'この項目には、まだ答えていない質問があります。答えが付くまで次の質問は残せません。',
        'missing' => 'この項目にAIからの質問はありません。同期して今の項目を確かめてください。',
        'changed' => 'この質問は、別の質問に変わっています。同期して今の質問を確かめてください。',
        _ => 'この質問にはもう答えています（取り消せるのは、答えていない質問だけです）。',
      };
    }
    if (reason is Map && reason['code'] == 'unfold-refused') {
      // 本体のunfoldMessageと同じ文。
      return switch (reason['cause']) {
        'project-missing' =>
          '分けようとした行のプロジェクトが見つかりません。同期して今のプロジェクトを確かめてから、もう一度操作してください。',
        'event-conflict' => '同じ受付IDで別の行を分ける記録があります。「反映待ち」から依頼を確かめてください。',
        _ => '分ける依頼を受け付けられませんでした。同期して今の行を確かめてください。',
      };
    }
    if (reason is Map && reason['code'] == 'reference-refused') {
      return switch (reason['cause']) {
        'secret' => referenceTitleSecretMessage,
        'split' =>
          'このメモは話ごとに分けている（または、分けるのをやめた）ので、資料にできません。今数えている方のメモを資料にするか、元のメモなら先に分けるのをやめてください。',
        'kind' => '資料にできるのはメモと、AIの作業の記録だけです（自分で足したやることと訂正は資料にできません）。',
        _ => '資料にするメモが見つかりませんでした。同期してから、メモを確かめ直してください。',
      };
    }
    return '${error['code'] ?? '受け付けられず'}';
  }

  /// 原文の記録（メモ・作業要約・訂正）が属する訂正チェーン。元の記録が先頭、最新の訂正が末尾。原文でなければnull。
  List<HubRecord>? correctionChainOf(String recordId) {
    final record = records[recordId];
    if (record == null ||
        !const [
          'memo',
          'work-summary',
          'action',
          'correction',
        ].contains(record.kind)) {
      return null;
    }
    return _unitBySource[record.sourceId]?.chain;
  }

  /// 入力（訂正前の元の入力のID）への訂正で、まだ反映されていない依頼のREQ ID。
  String? correctionRequestIdForInput(String inputId) {
    final record = _inputs[inputId];
    return record == null ? null : correctionRequestIdFor(record.id);
  }

  /// このチェーンへの訂正で、まだ反映されていない依頼のREQ ID。
  String? correctionRequestIdFor(String recordId) {
    for (final r in correctionChainOf(recordId) ?? const <HubRecord>[]) {
      final id = _outstandingCorrections[r.sourceId];
      if (id != null) return id;
    }
    return null;
  }
}
