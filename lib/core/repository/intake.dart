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

  /// AIの読み取りに失敗していて、本人が答えないと進まないメモ（新しい順）。やり直しを頼んだもの・自動でやり直すもの・
  /// 「自動読み取りから外す」としたものは除く（本体の`screen-state`の`unread`と同じ）。
  List<HubRecord> get organizeFailures => [
    for (final e in _receipts.entries)
      if (e.value['status'] == 'failed' &&
          organizeRetryable(e.key) &&
          organizeRetryRequestIdFor(e.key) == null &&
          organizeSkipRequestIdFor(e.key) == null &&
          !organizeSkipped(e.key) &&
          !organizeAwaited(e.key) &&
          organizeAutoRetryAt(e.key) == null)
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
        final retry = OrganizeRetry.from(
          jsonDecode(e.value) as Map<String, dynamic>,
        );
        if (retry == null || retry.id != match.group(1)) {
          throw const FormatException();
        }
        _organizeRetries.add(retry);
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  // ---- 自動読み取りから外すメモ（本体の`organize-skips.ts`） ----

  /// 本人が「自動読み取りから外す」とした、まだ読み終えていないメモか（反映を待っている依頼も含む）。
  bool organizeSkipped(String inputId) =>
      _receipts[inputId]?['status'] != 'organized' &&
      (_outstandingSkips[inputId]?.skip ??
          _skipState.skipped.contains(inputId));

  /// 反映を待っている、「自動読み取りから外す」とする（またはやめる）依頼。
  String? organizeSkipRequestIdFor(String inputId) =>
      _outstandingSkips[inputId]?.requestId;

  /// このメモへの、最後の「自動読み取りから外す」・それをやめる記録のID。まだなければnull。
  String? organizeSkipRecordOf(String inputId) => [
    for (final r in _organizeSkips)
      if (r.inputId == inputId) r.id,
  ].fold(null, (a, b) => a == null || b.compareTo(a) > 0 ? b : a);

  /// 印を外した（または、もう一度読んでもらうよう頼んだ）ので、次の整理で読まれるのを待っている失敗か。
  bool organizeAwaited(String inputId) =>
      organizeRetryQueued(inputId) || _skipState.reopened.contains(inputId);

  /// 「自動読み取りから外す」を選べるか（本体が断らないもの）。自分で足した行動と、編集した（編集の反映を待っている）前の文、
  /// もう読み終えたメモは除く。編集する前の文をAIが読み終えているメモも、読み取ったことと編集した文が食い違ったままになるので、
  /// 自動読み取りから外すことは選べない（[skip]がfalseの、やめるほうは選べる）。
  bool organizeSkippable(String inputId, {bool skip = true}) {
    final record = _inputs[inputId];
    if (record == null ||
        record.kind == 'action' ||
        _receipts[inputId]?['status'] == 'organized') {
      return false;
    }
    final chain = correctionChainOf(record.id);
    return chain != null &&
        chain.last.sourceId == inputId &&
        correctionRequestIdFor(record.id) == null &&
        !(skip &&
            chain.any((r) => _receipts[r.sourceId]?['status'] == 'organized'));
  }

  /// 1回読めなかったメモを、本体が自動でやり直す時刻（本体の`autoRetryPlanned`と同じ）。やり直さないものはnull。
  DateTime? organizeAutoRetryAt(String inputId) {
    final hours = intakeFeatures.organizeAutoRetryHours,
        receipt = _receipts[inputId];
    return hours == null ||
            failedAttemptsFor(inputId) != 1 ||
            receipt!['error'] == 'prompt-too-large' ||
            organizeSkipped(inputId)
        ? null
        : timestamp(receipt['organized_at'])?.add(Duration(hours: hours));
  }

  void _readOrganizeSkips() {
    final pattern = RegExp(
      r'^90_system/organize-skips/(OSK-[0-9A-HJKMNP-TV-Z]{26})\.json$',
    );
    for (final e in _files.entries) {
      final match = pattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        _organizeSkips.add(OrganizeSkip.decode(e.value, id: match.group(1)!));
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  // ---- 本体の動作状況 ----

  /// 補助の記録なので、読めなくても、これまでどおり一覧の時刻で示す。
  RunStatus? _readRunStatus() {
    final raw = snapshot.files[runStatusPath];
    if (raw == null) return null;
    try {
      return RunStatus.decode(raw);
    } catch (_) {
      return null;
    }
  }

  void _corrections() {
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
    // NOWの自動領域も、プロジェクトごとに1回だけ読む。
    final summaries = <String, String?>{};
    String? summaryOf(HubProject project) =>
        summaries.putIfAbsent(project.id, () {
          final raw = snapshot.files['10_projects/${project.id}/NOW.md'];
          return raw == null || project.generatedAt == null || !project.intact
              ? null
              : autoRegion(parseMarkdown(raw).body)?.auto;
        });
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
      final last = chain.last,
          pending = !action && receipt?['input_id'] != last.sourceId,
          // 本体が、訂正した後の文を受け取った（行動）・読み取った（メモ）日時。
          taken = pending
              ? null
              : action
              ? last.receivedAt
              : timestamp(receipt!['organized_at']);
      final ids = chain.map((r) => r.sourceId).toSet();
      for (final r in records.values) {
        final own = ids.contains(r.sourceId);
        if (!own &&
            !r.references.any((id) => ids.contains(records[id]?.sourceId))) {
          continue;
        }
        // メモを根拠にするアイデア・知識。訂正した後のメモから作ってあれば、根拠に訂正のIDがある。
        if (!own && !action && r.kind != 'project') {
          final made = r.metadata['input_ids'];
          r.edits.add(
            pending
                ? MemoEditState.unread
                : made is List && made.contains(last.sourceId)
                ? MemoEditState.reached
                : MemoEditState.behind,
          );
        }
        for (final c in chain) {
          if (c.id != r.id && !r.references.contains(c.id)) {
            r.references.add(c.id);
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
        final now = summaryOf(project);
        var reached = false;
        if (now != null && taken != null) {
          final later = !project.generatedAt!.isBefore(taken);
          // 本体は、訂正したメモの行に、訂正までのつながりを書く。載っている行が1つもないのは、そのメモから
          // 拾ったものがない（または、もう片付けた・別のプロジェクトへ移した）ときで、後で書いたNOWなら届いている。
          reached = now.contains('[${last.sourceId}](../../${last.path})')
              ? action || later
              : later && !ids.any((id) => now.contains('[$id]('));
        }
        project.edits.add(
          pending
              ? MemoEditState.unread
              : reached
              ? MemoEditState.reached
              : MemoEditState.behind,
        );
        for (final c in chain) {
          if (!project.references.contains(c.id)) project.references.add(c.id);
        }
      }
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
        // 比較用の受付と拒否は比較画面で照合する。従来の未処理件数には含めない。
        if (m['operation'] == 'work-change') continue;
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
          written: kind.words?.call(m, doc).isNotEmpty ?? true,
          count: m['candidates'] is List ? (m['candidates'] as List).length : 1,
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
            if (kind.record case final record?) {
              read.recordId = record(item.operation, result);
            }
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
            item.retrying = item.state == 'rejected' && _unfinished(error);
            item.detail = clip(
              _refusalDetail(this, error, scope: _refusedScope(this, m)),
              300,
            );
            kind.refused?.call(read, error);
          }
        }
        if (read.recordId case final id? when answerIdPattern.hasMatch(id)) {
          _answerReads[id] = read;
        }
        if (answerUndos.containsKey(read.recordId)) {
          // 取り消した答えは、もう反映を待たない（見送った候補が、また一覧に出る）。
          item.detail = 'この答えは、その後に元に戻しました。';
        } else {
          kind.apply?.call(this, read, scan);
        }
        if (kind.reverse case final reverse?) {
          _reversals[id] = () => switch (item.state) {
            'waiting' ||
            'accepted' ||
            'organized' ||
            'failed' => reverse(this, read),
            _ => null,
          };
        }
        intake.add(item);
      } catch (_) {
        _problem(e.key);
      }
    }
    final taken = RegExp(r'^90_system/intake/([^/]+)\.json$');
    for (final e in _files.entries) {
      final id = taken.firstMatch(e.key)?[1];
      if (id != null && !_files.containsKey('Input/$id.md')) {
        _readTakenAnswer(id, e.value);
      }
    }
    intake.sort((a, b) => b.at?.compareTo(a.at ?? DateTime(0)) ?? 0);
    // 札・領域の語彙と1日の区切りは、記録より新しい最後の変更が受け付け前か、受け付けたが記録に載る前なら、その値を使う。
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
        if (group == 'day') {
          if (dayStartValue(entry.value) case final hour?) {
            _pendingDayStart = (hour: hour, at: entry.at);
            hubDayStart = dayStartHour;
          }
          continue;
        }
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
    _candidateDeclineRequests(scan.candidateDeclines);
    _answerUndoRequests(scan.answerUndos);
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

  /// [ids]の記録。編集したメモは編集の前後で別の記録になるが、1つのメモとして、元の記録を1回だけ返す。
  List<HubRecord> sourcesOf(Iterable<String> ids) {
    final out = <String, HubRecord>{};
    for (final id in ids) {
      final found = records[id];
      if (found == null) continue;
      final root = correctionChainOf(id)?.first ?? found;
      out.putIfAbsent(root.id, () => root);
    }
    return [...out.values];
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
