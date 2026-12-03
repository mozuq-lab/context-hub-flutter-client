part of '../repository.dart';

/// 受付（Input/の依頼と、本体の受け取り・断りの記録）と、訂正のチェーン・整理のやり直しの読み取り。
extension HubRepositoryIntake on HubRepository {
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
    const actionNotice = '行動の文面を直しました。現状への反映未確認です。元の文面も原文に残っています。';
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
        if (snapshot.files.containsKey(associationPath)) {
          try {
            final association =
                jsonDecode(snapshot.files[associationPath]!) as Map;
            if (association['input_id'] != root.sourceId ||
                association['evidence_hash'] != evidenceHash ||
                association['registry_hash'] != registry) {
              throw const FormatException();
            }
            if (association['status'] == 'associated') {
              final at = timestamp(association['associated_at']);
              // 本体と同じく、関連の見直しより後の読み直しを優先する。
              if (reread == null || at == null || reread.at.isBefore(at)) {
                candidates = association['project_candidates'];
              }
            }
          } catch (_) {
            _problem(associationPath);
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
      _units.add((
        root: root,
        chain: chain,
        receipt: receipt,
        related: related,
        owner: owner,
        summary: summary,
      ));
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
          r.warnings.add(action ? '行動の文面を直しています。元の文面も原文に残っています。' : notice);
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

  void _readIntake() {
    final ideaLinkItems = <(IntakeStatus, Map, String?)>[];
    // 札の語彙を変える依頼（好みのcontexts）。最後の依頼が反映されるまで、その値を語彙として使う。
    // 2番目は依頼の変えた日時（受け付けた後は本体が記録した日時: 受け付けた時刻より先なら受け付けた時刻）と値。
    // 領域の語彙（好みのareas）も同じ扱いで、まとまりごとに分ける。
    final vocabularyItems = {
      for (final g in vaultPreferenceGroups)
        g: <(IntakeStatus, ({DateTime at, Map<String, dynamic> value}))>[],
    };
    final reactionItems = <(IntakeStatus, Map, String?)>[];
    for (final e in _files.entries.where(
      (e) => e.key.startsWith('Input/') && e.key.endsWith('.md'),
    )) {
      try {
        final doc = parseMarkdown(e.value), m = doc.meta, id = m['request_id'];
        if (m['schema_version'] != 1 ||
            id is! String ||
            !requestIdPattern.hasMatch(id) ||
            e.key != 'Input/$id.md' ||
            ![
              'capture',
              'correct',
              'project-approve',
              'project-reject',
              'knowledge-approve',
              'knowledge-reject',
              'knowledge-retire',
              'project-status',
              'project-definition',
              'project-area',
              'organize-retry',
              'item-steps',
              'item-resolution',
              'item-schedule',
              'item-occurrence',
              'item-effort',
              'item-contexts',
              'item-wait',
              'item-agenda',
              'item-progress',
              'item-someday',
              'someday-review',
              'weekly-review',
              'item-hint-dismiss',
              'git-draft-dismiss',
              'project-create',
              'conflict-resolve',
              'idea-link',
              'project-merge',
              'project-unmerge',
              'insight-reaction',
              'person-definition',
              'ask',
              'client-preferences',
              'policy-keep',
              'reference-mark',
              'item-blocks',
              'day-close',
            ].contains(m['operation']) ||
            timestamp(m['occurred_at']) == null) {
          throw const FormatException();
        }
        _checkIntakeRequest(m, doc);
        // 依頼の種類の判定（statusChangeなど）は、_readIntake・_checkIntakeRequest・_intakeTitleの3か所で同じに保つ。
        final statusChange = m['operation'] == 'project-status';
        String? changeId;
        final mergeChange = const [
          'project-merge',
          'project-unmerge',
        ].contains(m['operation']);
        final definitionChange = m['operation'] == 'project-definition';
        final areaChange = m['operation'] == 'project-area';
        final referenceMark = m['operation'] == 'reference-mark',
            referenceCapture =
                m['operation'] == 'capture' && m['reference'] == true;
        final organizeRetry = m['operation'] == 'organize-retry';
        final itemStepsChange = m['operation'] == 'item-steps';
        // 先に済ませること。afterは変更後の全体（先の項目の置き場とキー）で、nullは外す依頼。付けられるのはプロジェクトの項目だけ。
        final itemBlocksChange = m['operation'] == 'item-blocks';
        // 1日の締め（本文は明日へのひとこと。なければ空）と、表示中のひとことを消す依頼（本文は空）。
        final dayCloseChange = m['operation'] == 'day-close';
        final personChange = m['operation'] == 'person-definition';
        String? personChangeId;
        final itemReport = m['operation'] == 'item-resolution',
            draftDismiss = m['operation'] == 'git-draft-dismiss';
        final itemSchedule = m['operation'] == 'item-schedule';
        final itemEffort = m['operation'] == 'item-effort';
        final itemContexts = m['operation'] == 'item-contexts';
        final itemWait = m['operation'] == 'item-wait';
        final itemAgenda = m['operation'] == 'item-agenda';
        final itemProgress = m['operation'] == 'item-progress';
        final itemSomeday = m['operation'] == 'item-someday';
        final somedayReview = m['operation'] == 'someday-review';
        // 週次レビューを見直した報告。本文は空で、見直した日だけを送る。
        final weeklyDone = m['operation'] == 'weekly-review';
        final occurrence = m['operation'] == 'item-occurrence';
        final asking = m['operation'] == 'ask';
        final preferring = m['operation'] == 'client-preferences';
        final hintDismiss = m['operation'] == 'item-hint-dismiss';
        final ideaLink = m['operation'] == 'idea-link';
        final reacting = m['operation'] == 'insight-reaction';
        String? reactionId;
        final creation = m['operation'] == 'project-create',
            conflictResolve = m['operation'] == 'conflict-resolve';
        // 作成に添えた最初の次の一手が引き継ぐ元の行と、本体が保存した行動の入力ID。
        final creationFrom = creation
            ? HubRepositoryUnassigned._creationActionSource(m)
            : null;
        String? creationActionId;
        String? conflictProject;
        var acceptedMemo = false;
        if (conflictResolve) {
          final target = m['target'];
          conflictProject = target is String
              ? RegExp(
                  r'^10_projects/([a-z0-9][a-z0-9-]{1,40})/NOW\.md$',
                ).firstMatch(target)?.group(1)
              : null;
        }
        final correction = m['operation'] == 'correct';
        var correctionSynced = false;
        // 本人が次の一手へ直接追加する行動（capture・kind: action）。本文は1行の本人の言葉で、プロジェクトの指定が要る。
        final actionCapture =
            m['operation'] == 'capture' && m['kind'] == 'action';
        String? capturedInputId;
        // 下書きから作った入力は、本体に届くまで下書きを使用中として扱う。
        final usedDraft = m['operation'] == 'capture' && m['meta'] is Map
            ? (m['meta'] as Map)['git_draft']
            : null;
        String? resolutionId,
            scheduleId,
            effortId,
            contextId,
            stepsId,
            blocksId,
            dayCloseId,
            areaChangeId,
            retryId,
            referenceMarkId,
            waitId,
            agendaId,
            progressId,
            somedayId,
            reviewId,
            weeklyReviewId,
            ideaLinkId,
            occurrenceNext,
            askId;
        DateTime? occurrenceAt, askReceived;
        // 好みの依頼の受領記録: 札の語彙（contexts）を記録したかと、受け付けた時刻。
        ({List applied, DateTime? received})? preferenceAck;
        final decision = [
          'project-approve',
          'project-reject',
          'knowledge-approve',
          'knowledge-reject',
        ].contains(m['operation']);
        final keeping = m['operation'] == 'policy-keep';
        final retiring = m['operation'] == 'knowledge-retire';
        final item = IntakeStatus(
          id: id,
          path: e.key,
          title: _intakeTitle(m, doc, conflictProject),
          at: timestamp(m['occurred_at']),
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
            if (retiring) {
              final r = ack['result'] as Map;
              if (r['knowledgeId'] != m['target_id'] ||
                  r['retirementId'] !=
                      'KRET-${(m['target_id'] as String).substring(4)}' ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              item.detail = '適用停止をMac miniが受け取りました。本文と採用履歴は保持されます。';
            }
            if (keeping) {
              final r = ack['result'] as Map;
              if (r['knowledgeId'] != m['knowledge_id'] ||
                  r['reviewId'] is! String ||
                  !RegExp(
                    r'^PREV-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['reviewId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              item.detail = '「まだ有効」をMac miniが記録しました。見直しの日数はここから数え直します。';
            }
            if (statusChange) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['status'] != m['status'] ||
                  r['changeId'] is! String ||
                  !RegExp(
                    r'^PST-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['changeId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              changeId = r['changeId'] as String;
            }
            if (mergeChange) {
              final r = ack['result'] as Map;
              if (r['fromId'] != m['project_id'] ||
                  r['intoId'] != m['into_id'] ||
                  r['action'] !=
                      (m['operation'] == 'project-merge'
                          ? 'merge'
                          : 'unmerge') ||
                  r['mergeId'] is! String ||
                  !RegExp(
                    r'^PMG-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['mergeId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              changeId = r['mergeId'] as String;
            }
            if (definitionChange) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['changeId'] is! String ||
                  !RegExp(
                    r'^PDEF-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['changeId']) ||
                  r['changed'] is! List ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              changeId = r['changeId'] as String;
            }
            if (personChange) {
              final r = ack['result'] as Map;
              if (r['personId'] != m['person_id'] ||
                  r['action'] != m['action'] ||
                  r['changeId'] is! String ||
                  !RegExp(
                    r'^PPL-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['changeId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              personChangeId = r['changeId'] as String;
            }
            if (itemReport) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['action'] != m['action'] ||
                  r['resolutionId'] is! String ||
                  !RegExp(
                    r'^RES-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['resolutionId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              resolutionId = r['resolutionId'] as String;
            }
            if (itemSchedule) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['scheduleId'] is! String ||
                  !RegExp(
                    r'^SCH-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['scheduleId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              scheduleId = r['scheduleId'] as String;
            }
            if (itemEffort) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['effortId'] is! String ||
                  !RegExp(
                    r'^EFF-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['effortId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              effortId = r['effortId'] as String;
            }
            if (itemStepsChange) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['stepsId'] is! String ||
                  !RegExp(
                    r'^STP-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['stepsId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              stepsId = r['stepsId'] as String;
            }
            if (itemBlocksChange) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['blocksId'] is! String ||
                  !RegExp(r'^BLK-[0-9A-HJKMNP-TV-Z]{26}$')
                      .hasMatch(r['blocksId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              blocksId = r['blocksId'] as String;
            }
            if (dayCloseChange) {
              final r = ack['result'] as Map;
              if (r['action'] != m['action'] ||
                  r['dayCloseId'] is! String ||
                  !RegExp(r'^DAY-[0-9A-HJKMNP-TV-Z]{26}$')
                      .hasMatch(r['dayCloseId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              dayCloseId = r['dayCloseId'] as String;
            }
            if (areaChange) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['area'] != m['area'] ||
                  r['areaChangeId'] is! String ||
                  !RegExp(
                    r'^PAREA-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['areaChangeId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              areaChangeId = r['areaChangeId'] as String;
            }
            if (organizeRetry) {
              final r = ack['result'] as Map;
              if (r['inputId'] != m['input_id'] ||
                  r['retryId'] is! String ||
                  !RegExp(
                    r'^ORT-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['retryId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              retryId = r['retryId'] as String;
            }
            if (referenceMark) {
              final r = ack['result'] as Map;
              if (r['inputId'] != m['input_id'] ||
                  r['action'] != m['action'] ||
                  r['markId'] is! String ||
                  !RegExp(
                    r'^REFM-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['markId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              referenceMarkId = r['markId'] as String;
            }
            if (itemContexts) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['contextId'] is! String ||
                  !RegExp(
                    r'^CTX-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['contextId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              contextId = r['contextId'] as String;
            }
            if (itemWait) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['waitId'] is! String ||
                  !RegExp(
                    r'^WAIT-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['waitId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              waitId = r['waitId'] as String;
            }
            if (itemAgenda) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['agendaId'] is! String ||
                  !RegExp(r'^AGD-[0-9A-HJKMNP-TV-Z]{26}$')
                      .hasMatch(r['agendaId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              agendaId = r['agendaId'] as String;
            }
            if (itemProgress) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['progressId'] is! String ||
                  !RegExp(
                    r'^PROG-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['progressId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              progressId = r['progressId'] as String;
            }
            if (itemSomeday) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['somedayId'] is! String ||
                  !RegExp(
                    r'^SMD-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['somedayId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              somedayId = r['somedayId'] as String;
            }
            if (somedayReview) {
              final r = ack['result'] as Map;
              if (r['target'] != m['target'] ||
                  r['targetId'] != m['target_id'] ||
                  r['action'] != m['action'] ||
                  r['reviewId'] is! String ||
                  !RegExp(
                    r'^SDR-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['reviewId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              reviewId = r['reviewId'] as String;
            }
            if (weeklyDone) {
              final r = ack['result'] as Map;
              if (r['on'] != m['on'] ||
                  r['weeklyReviewId'] is! String ||
                  !RegExp(r'^WRV-[0-9A-HJKMNP-TV-Z]{26}$')
                      .hasMatch(r['weeklyReviewId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              weeklyReviewId = r['weeklyReviewId'] as String;
            }
            if (occurrence) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['action'] != m['action'] ||
                  r['occurrenceId'] is! String ||
                  !RegExp(
                    r'^OCC-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['occurrenceId']) ||
                  !validScheduleDate(r['nextDue']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              occurrenceNext = r['nextDue'] as String;
              occurrenceAt = timestamp(ack['received_at']);
            }
            if (asking) {
              final r = ack['result'] as Map;
              if (r['askId'] is! String ||
                  !RegExp(
                    r'^ASK-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['askId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              askId = r['askId'] as String;
              askReceived = timestamp(ack['received_at']);
            }
            if (preferring) {
              final r = ack['result'] as Map, applied = r['applied'];
              if (applied is! List ||
                  !applied.every(sharedPreferenceGroups.contains) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              preferenceAck = (
                applied: applied,
                received: timestamp(ack['received_at']),
              );
              item.detail = applied.isEmpty
                  ? 'Mac miniが受け取り済み。ほかの端末の変更の方が新しいか、同じ内容のため、記録は変わりませんでした。'
                  : 'Mac miniが記録しました（${applied.map((g) => preferenceGroupLabels[g]).join('・')}）。';
            }
            if (creation) {
              final r = ack['result'] as Map,
                  memo = r['firstMemoInputId'],
                  first = r['firstActionInputId'];
              if (first != null &&
                  (first is! String || !inputIdPattern.hasMatch(first))) {
                throw const FormatException();
              }
              creationActionId = first as String?;
              if (r['projectId'] != m['project_id'] ||
                  r['creationId'] is! String ||
                  !RegExp(
                    r'^PCR-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['creationId']) ||
                  (memo != null &&
                      (memo is! String || !inputIdPattern.hasMatch(memo))) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              item.detail = projects.containsKey(m['project_id'])
                  ? 'プロジェクトを作成しました。'
                  : 'Mac miniが受け取り済み。プロジェクト定義の同期を待っています。';
            }
            if (conflictResolve) {
              final r = ack['result'] as Map;
              if (r['target'] != m['target'] ||
                  r['conflictResolutionId'] is! String ||
                  !RegExp(
                    r'^CRS-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['conflictResolutionId']) ||
                  (r['memoInputId'] != null &&
                      (r['memoInputId'] is! String ||
                          !inputIdPattern.hasMatch(r['memoInputId']))) ||
                  r['archived'] is! int ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              acceptedMemo = r['memoInputId'] is String;
            }
            if (ideaLink) {
              final r = ack['result'] as Map;
              if (r['action'] != m['action'] ||
                  r['linkId'] is! String ||
                  !RegExp(
                    r'^ILNK-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['linkId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              ideaLinkId = r['linkId'] as String;
              item.detail = m['action'] == 'link'
                  ? 'Mac miniがアイデアを束ねました。'
                  : 'Mac miniが別の話として記録しました。';
            }
            if (reacting) {
              final r = ack['result'] as Map;
              if (r['runId'] != m['run_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['reaction'] != m['reaction'] ||
                  r['reactionId'] is! String ||
                  !RegExp(
                    r'^IRX-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['reactionId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              reactionId = r['reactionId'] as String;
              item.detail = 'Mac miniが反応を記録しました。';
            }
            if (hintDismiss) {
              final r = ack['result'] as Map;
              if (r['projectId'] != m['project_id'] ||
                  r['itemKey'] != m['item_key'] ||
                  r['hintInputId'] != m['input_id'] ||
                  r['dismissalId'] is! String ||
                  !RegExp(
                    r'^HDM-[0-9A-HJKMNP-TV-Z]{26}$',
                  ).hasMatch(r['dismissalId']) ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
            }
            if (draftDismiss) {
              final r = ack['result'] as Map;
              if (r['draftId'] != m['draft_id'] ||
                  r['dismissed'] != true ||
                  r['deduped'] is! bool) {
                throw const FormatException();
              }
              item.detail = 'Mac miniが見送りを受け取りました。';
            }
            if (decision) {
              final result = ack['result'] as Map,
                  project = (m['operation'] as String).startsWith('project-');
              if (result['candidateId'] != m['candidate_id'] ||
                  result['deduped'] is! bool ||
                  !(project
                          ? RegExp(r'^PAPR-[0-9A-HJKMNP-TV-Z]{26}$')
                          : RegExp(r'^APR-[0-9A-HJKMNP-TV-Z]{26}$'))
                      .hasMatch(
                        '${result[project ? 'decisionId' : 'approvalId']}',
                      )) {
                throw const FormatException();
              }
              final candidate = review.byId(m['candidate_id'] as String);
              item.detail = candidate == null
                  ? 'Mac miniが受け取り済み。判断・反映結果の同期を待っています。'
                  : candidate.status == 'approved'
                  ? (candidate.reflected ? '承認済み・反映済み' : '承認済み・反映待ち')
                  : candidate.status == 'rejected'
                  ? '却下済み'
                  : 'Mac miniが受け取り済み。判断・反映結果を再同期してください。';
            }
            // やり直し・資料の依頼の受領結果の入力は、対象のメモ（依頼で作った入力ではない）なので、依頼の状態には使わない。
            final input = organizeRetry || referenceMark
                ? null
                : _inputs[(ack['result'] as Map)['inputId']];
            if (actionCapture || referenceCapture) {
              final id = (ack['result'] as Map)['inputId'];
              if (id is! String || !inputIdPattern.hasMatch(id)) {
                throw const FormatException();
              }
              capturedInputId = id;
            }
            // 本体は同じ対象・同じ本文の既存の訂正を重複として返すことがあるため、出典ではなく受領結果の入力で判断する。
            if (correction &&
                input != null &&
                input.kind == 'correction' &&
                input.metadata['corrects_input_id'] == m['target_id']) {
              correctionSynced = true;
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
            item.detail = clip(_intakeErrorDetail(error), 300);
            // 引き継ぐ行を確かめられずに断られた作成依頼は、行のことだと分かる文にする（本体はプロジェクトを作る前に断る）。
            final reason = error['reason'];
            if (creation &&
                item.state == 'rejected' &&
                reason is Map &&
                const ['item-closed', 'item-missing'].contains(reason['code'])) {
              item.detail =
                  '${reason['code'] == 'item-closed' ? '最初の次の一手にする行が、既に完了・却下されていました。' : '最初の次の一手にする行が、一覧に見当たりませんでした（既に「やることに確定」したか、別の置き場へ移した可能性があります）。'}'
                  'プロジェクトは作成していません。行を確かめてから、もう一度依頼してください。';
            }
          }
        }
        // 訂正は、本体が受け付けて訂正原文が同期されるまで反映待ちとする。
        if (correction &&
            (item.state == 'waiting' ||
                (item.state == 'accepted' && !correctionSynced))) {
          _outstandingCorrections[m['target_id'] as String] = item.id;
          if (item.state == 'accepted') {
            item.detail = 'Mac miniが受け取り済み。訂正原文の同期を待っています。';
          }
        }
        if (statusChange) {
          _projectRequest(
            item,
            m,
            changeId,
            records: _statusChanges,
            latest: latestStatusChangeId,
            outstanding: _outstandingStatus,
            what: '状態の変更',
          );
        }
        if (definitionChange) {
          _projectRequest(
            item,
            m,
            changeId,
            records: _definitionChanges,
            latest: latestDefinitionChangeId,
            outstanding: _outstandingDefinition,
            what: m.containsKey('outcome')
                ? '呼び名・キーワード・望む結果の変更'
                : '呼び名とキーワードの変更',
          );
        }
        if (personChange) _personRequest(item, m, personChangeId);
        if (mergeChange) {
          _projectRequest(
            item,
            m,
            changeId,
            records: _mergeChanges,
            latest: latestMergeChangeId,
            outstanding: _outstandingMerge,
            what: m['operation'] == 'project-merge' ? '統合' : '統合の取り消し',
          );
          // 統合先の別名・キーワードも変わるため、反映されるまで統合先への依頼も止める。
          // 統合元の定義だけが先に同期されることがあるので、統合先の定義が記録の変更前のままの間も待つ。
          final into = m['into_id'] as String, record = _mergeChanges[changeId];
          if (_outstandingMerge[m['project_id']] == item.id) {
            _outstandingMergeInto[into] = item.id;
          } else if (item.state == 'accepted' &&
              record != null &&
              record['into_before_hash'] is String &&
              record['into_before_hash'] != record['into_after_hash'] &&
              projects[into]?.definitionHash == record['into_before_hash'] &&
              _latestMergeIntoId(into) == changeId) {
            _outstandingMergeInto[into] = item.id;
            _outstandingMergeInto[m['project_id'] as String] = item.id;
            item.detail = 'Mac miniが受け取り済み。統合先のプロジェクト定義の同期を待っています。';
          }
        }
        // 作成に添えた最初の次の一手が元の行を引き継ぐ依頼は、行動が新しいプロジェクトの一覧に載るまで、元の行を「反映待ち」として示す
        // （プロジェクトがこの端末に届くまで移した先に出せないので、元の行は隠さない）。断られた依頼では、元の行をそのまま操作できる。
        // 受け付けた結果に行動がない依頼（作成の後に止まり、再送までに元の行が片付いたとき）は、行を引き継いでいないので示さない。
        if (creationFrom != null &&
            (item.state == 'waiting' ||
                (item.state == 'accepted' &&
                    creationActionId != null &&
                    !projects.values.any(
                      (p) => p.nowItems.any(
                        (i) => i.inputId == creationActionId && i.action,
                      ),
                    )))) {
          _creationActionRefs['${creationFrom.inputId}\n${creationFrom.text}'] =
              m['title'] as String;
          _creationActionInputs[creationFrom.inputId] = m['title'] as String;
        }
        if (creation &&
            ['waiting', 'accepted'].contains(item.state) &&
            !projects.containsKey(m['project_id'])) {
          pendingProjectCreations.add(
            PendingProjectCreation(
              requestId: item.id,
              projectId: m['project_id'] as String,
              title: m['title'] as String,
              state: item.state,
            ),
          );
        }
        if (conflictProject != null) {
          final conflict = projects[conflictProject]?.nowConflict;
          if (item.state == 'waiting' &&
              conflict?.nowHash == m['target_hash']) {
            _outstandingConflicts[conflictProject] = item.id;
          } else if (item.state == 'accepted') {
            // 確認したNOWのままなら同期待ち。片付け後に新しく止まったNOWは、別の競合として扱う。
            if (conflict != null && conflict.nowHash == m['target_hash']) {
              _outstandingConflicts[conflictProject] = item.id;
              item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
            } else {
              item.detail = acceptedMemo
                  ? '現状を生成版に戻しました。手で変えた行はメモとして残っています。'
                  : '現状を生成版に戻しました。';
            }
          }
        }
        if (itemReport) _itemRequest(item, m, resolutionId);
        if (actionCapture) _actionRequest(item, m, doc.body, capturedInputId);
        if (ideaLink) ideaLinkItems.add((item, m, ideaLinkId));
        if (preferring) {
          for (final group in vaultPreferenceGroups) {
            final entry = preferenceEntryOf(doc.body, group);
            if (entry == null) continue;
            final ack = preferenceAck, received = ack?.received;
            // 受け付けたが語彙を記録しなかった依頼（ほかの端末の変更の方が新しい）は、反映待ちにしない。
            if (item.state == 'waiting' ||
                (item.state == 'accepted' &&
                    ack != null &&
                    ack.applied.contains(group))) {
              vocabularyItems[group]!.add((
                item,
                (
                  at: received != null && entry.at.isAfter(received)
                      ? received
                      : entry.at,
                  value: entry.value,
                ),
              ));
            }
          }
        }
        if (reacting) reactionItems.add((item, m, reactionId));
        if (itemSchedule) {
          _itemRequest(
            item,
            m,
            scheduleId,
            times: _scheduleTimes,
            outstanding: _outstandingSchedules,
            what: '日付',
          );
        }
        if (itemEffort) {
          _itemRequest(
            item,
            m,
            effortId,
            times: _effortTimes,
            outstanding: _outstandingEfforts,
            what: '手間の目安',
          );
        }
        if (itemStepsChange) {
          _itemRequest(
            item,
            m,
            stepsId,
            times: _stepTimes,
            outstanding: _outstandingSteps,
            what: '手順',
          );
        }
        if (itemBlocksChange) {
          _itemRequest(
            item,
            m,
            blocksId,
            times: _blockTimes,
            outstanding: _outstandingBlocks,
            what: '先に済ませること',
          );
        }
        if (dayCloseChange) {
          if (item.state == 'waiting' ||
              (item.state == 'accepted' &&
                  !_dayCloseIds.contains(dayCloseId))) {
            // 新しい依頼を後に数える（同じ端末から続けて送った依頼は、最後の依頼を待つ）。
            final previous = dayCloseRequestId;
            if (previous == null || previous.compareTo(item.id) < 0) {
              dayCloseRequestId = item.id;
            }
            if (item.state == 'accepted') {
              item.detail = 'Mac miniが受け取り済み。締めの記録の同期を待っています。';
            }
          } else if (item.state == 'accepted') {
            item.detail = m['action'] == 'dismiss'
                ? 'ひとことを消しました。'
                : '締めをMac miniが記録しました。';
          }
        }
        if (areaChange) {
          _projectRequest(
            item,
            m,
            areaChangeId,
            records: _areaChanges,
            latest: latestAreaChangeId,
            outstanding: _outstandingArea,
            what: '領域の変更',
          );
        }
        if (referenceMark) _referenceRequest(item, m, referenceMarkId);
        if (referenceCapture) _captureReferenceRequest(item, capturedInputId);
        if (organizeRetry) {
          final inputId = m['input_id'] as String;
          if (item.state == 'waiting') {
            _outstandingRetries[inputId] = item.id;
          } else if (item.state == 'accepted') {
            final recorded = _organizeRetries.any((r) => r.id == retryId);
            final status = _inputs[inputId]?.status;
            if (!recorded) {
              _outstandingRetries[inputId] = item.id;
              item.detail = 'Mac miniが受け取り済み。やり直しの記録の同期を待っています。';
            } else if (status == 'organized') {
              item.detail = 'やり直した整理が終わりました。';
            } else if (organizeRetryQueued(inputId)) {
              item.detail = 'Mac miniがやり直しを記録しました。次の整理でもう一度試します。';
            } else {
              item.detail = 'やり直した整理も失敗しました。理由を確かめてください。';
            }
          }
        }
        if (itemContexts) {
          _itemRequest(
            item,
            m,
            contextId,
            times: _contextTimes,
            outstanding: _outstandingContexts,
            what: '場所・道具の札',
          );
        }
        if (itemWait) {
          _itemRequest(
            item,
            m,
            waitId,
            times: _waitTimes,
            outstanding: _outstandingWaits,
            what: '連絡待ち',
          );
        }
        if (itemAgenda) {
          _itemRequest(
            item,
            m,
            agendaId,
            times: _agendaTimes,
            outstanding: _outstandingAgendas,
            what: '次に話すこと',
          );
        }
        if (itemProgress) {
          _itemRequest(
            item,
            m,
            progressId,
            times: _progressTimes,
            outstanding: _outstandingProgress,
            what: '取りかかり中',
          );
        }
        if (itemSomeday) {
          _itemRequest(
            item,
            m,
            somedayId,
            times: _somedayTimes,
            outstanding: _outstandingSomedays,
            what: '「いつかやる」',
          );
        }
        if (somedayReview) _somedayReviewRequest(item, m, reviewId);
        if (weeklyDone) _weeklyReviewRequest(item, weeklyReviewId);
        if (hintDismiss) _hintDismissRequest(item, m);
        if (occurrence) {
          _occurrenceRequest(item, m, occurrenceNext, occurrenceAt);
        }
        if (asking) _askRequest(item, m, doc.body, askId, askReceived);
        if (draftDismiss &&
            ['waiting', 'accepted'].contains(item.state) &&
            gitDrafts.containsKey(m['draft_id'])) {
          _outstandingDrafts[m['draft_id'] as String] = item.id;
        }
        if (usedDraft is String &&
            ['waiting', 'accepted'].contains(item.state) &&
            gitDrafts.containsKey(usedDraft)) {
          _outstandingDrafts[usedDraft] = item.id;
        }
        intake.add(item);
      } catch (_) {
        _problem(e.key);
      }
    }
    intake.sort((a, b) => b.at?.compareTo(a.at ?? DateTime(0)) ?? 0);
    // 札の語彙は、記録より新しい最後の変更が受け付け前か、受け付けたが記録に載る前なら、その値を使う。
    // 断られた変更と、ほかの端末のより新しい変更に負けた変更は使わない。
    for (final MapEntry(key: group, value: items) in vocabularyItems.entries) {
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
    for (final (item, m, _) in ideaLinkItems) {
      final ids = List<String>.from(m['idea_ids'] as List),
          key = ideaPairKey(ids[0], ids[1]),
          current = latest[key];
      if (current == null ||
          (item.at ?? DateTime(0)).compareTo(current.at ?? DateTime(0)) > 0 ||
          (item.at == current.at && item.id.compareTo(current.id) > 0)) {
        latest[key] = item;
      }
    }
    for (final (item, m, linkId) in ideaLinkItems) {
      final ids = List<String>.from(m['idea_ids'] as List);
      if (item.state == 'waiting' ||
          latest[ideaPairKey(ids[0], ids[1])] == item) {
        _ideaLinkRequest(item, m, linkId);
      }
    }
    _insightReactionRequests(reactionItems);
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
        'closed' => '先に済ませる項目は、既に完了・解決しているか外しています。残っている項目を選んでください。',
        'cycle' =>
          '先に済ませる項目が、この項目を先に済ませることとして待っています（互いに待つと、どちらも動けなくなります）。別の項目を選んでください。',
        _ => '先に済ませることを受け付けられませんでした。再読込して確かめてください。',
      };
    }
    if (reason is Map && reason['code'] == 'day-close-refused') {
      return reason['cause'] == 'missing'
          ? '消す明日へのひとことが見当たりませんでした。別の端末で締め直したか、既に消してあります。'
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
        'changed' => '確かめた後に方針の内容が変わっていました。再読込して、採用履歴で確かめ直してください。',
        'inactive' => 'この方針はもう有効ではありませんでした（適用停止・置き換えなど）。再読込して確かめてください。',
        _ => '確かめた方針が見つかりませんでした。同期を確認してください。',
      };
    }
    if (reason is Map && reason['code'] == 'conflict-missing') {
      return '戻す必要のある競合がありませんでした。既に生成版に戻っている可能性があります。';
    }
    if (reason is Map && reason['code'] == 'reference-refused') {
      return switch (reason['cause']) {
        'secret' => referenceTitleSecretMessage,
        'kind' => '資料にできるのはメモと作業要約だけです（本人が追加した行動と訂正は資料にできません）。',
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
