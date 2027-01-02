part of '../controller.dart';

/// プロジェクトの状態・統合と取り消し・名前と別名とキーワード・領域と領域の語彙・新しいプロジェクトの作成の依頼。
extension HubControllerProjectRequests on HubController {
  /// 表示中の定義hashに結び付けて、プロジェクトの状態変更をInputへ依頼する。
  /// [note]は休止・完了に添える締めのひとこと（任意）、[resumeOn]は休止に添える再開を考える日（任意）。本体が対応していなければ断る。
  Future<CaptureResult> requestProjectStatus(
    String projectId,
    String expectedHash,
    String status, {
    String? note,
    String? resumeOn,
  }) async {
    final text = note == null ? null : normalizeDayNote(note);
    if (text != null && (status == 'active' || !validStatusNote(text))) {
      throw StateError(
        '締めのひとことは、休み・完了にするときに$statusNoteLines行・$statusNoteChars文字以内で入力してください。',
      );
    }
    if (resumeOn != null && status != 'paused') {
      throw StateError('また始めるかを考える日は、休みにするときだけ指定できます。');
    }
    if (error != null) await _readAgain();
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError(error ?? '保存先と確認情報を先に確認してください。');
    }
    saving = true;
    _changed();
    try {
      final fresh = await _readAll(target);
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      final parsed = HubRepository(fresh);
      repository = parsed;
      _changed();
      final project = _checkProjectStatus(
        parsed,
        projectId,
        expectedHash,
        text,
        resumeOn,
      );
      // 状態を含めないことで、保存結果が不明なまま別の状態を依頼する二重送信を防ぐ。
      // 最新の変更記録を含め、同じ定義へ戻った後の依頼が過去の操作と混ざらないようにする。
      // ひとこと・再開を考える日も状態と同じく含めない（保存結果が不明なまま、内容を変えて送り直す二重送信を防ぐ）。
      final key =
          '${target.identity}/project-status/$projectId/$expectedHash/${parsed.latestStatusChangeId(projectId) ?? '-'}';
      final operation = _reviewOperations.putIfAbsent(
        key,
        () => const Uuid().v4(),
      );
      final result = await CaptureService(
        access,
        target,
      ).saveProjectStatus(
        operation,
        project,
        status,
        note: text,
        resumeOn: resumeOn,
      );
      if (result.saved) _reviewOperations.remove(key);
      return _collect(result);
    } finally {
      await _settle();
    }
  }

  /// 状態変更を依頼できるかを、今の表示（[repository]）で確かめる。依頼できなければ理由の例外を投げる。
  /// 休止・完了の画面で残っている項目の操作を保存する前に呼び、状態変更だけが断られて項目の操作だけが残ることを避ける。
  void checkProjectStatus(
    String projectId,
    String expectedHash, {
    String? note,
    String? resumeOn,
  }) {
    final parsed = repository;
    if (parsed == null || loading || saving || captureWarning != null) {
      throw StateError(error ?? '保存先と確認情報を先に確認してください。');
    }
    final text = note == null ? null : normalizeDayNote(note);
    if (text != null && !validStatusNote(text)) {
      throw StateError(
        '締めのひとことは、休み・完了にするときに$statusNoteLines行・$statusNoteChars文字以内で入力してください。',
      );
    }
    _checkProjectStatus(parsed, projectId, expectedHash, text, resumeOn);
  }

  /// 状態変更の依頼の前提（定義hash・依頼済み・ひとことへの対応・呼び名と領域の反映待ち・統合・保存確認待ち）。
  HubProject _checkProjectStatus(
    HubRepository parsed,
    String projectId,
    String expectedHash,
    String? note,
    String? resumeOn,
  ) {
    final project = parsed.projects[projectId];
    if (project == null || project.definitionHash != expectedHash) {
      throw StateError('プロジェクト定義が変更されています。表示を確認してから操作してください。');
    }
    if (parsed.projectStatusRequestIdFor(projectId) != null) {
      throw StateError('このプロジェクトの状態変更は依頼済みです。「反映待ち」で確かめてください。');
    }
    if (note != null && !parsed.intakeFeatures.statusNote) {
      throw StateError('Mac miniの本体が締めのひとことに対応していません。本体を更新するか、ひとことを空にしてください。');
    }
    if (resumeOn != null) HubController._checkResume(parsed, resumeOn, hubToday());
    if (parsed.projectDefinitionRequestIdFor(projectId) != null ||
        parsed.projectAreaRequestIdFor(projectId) != null) {
      throw StateError('呼び名とキーワード・領域の変更が反映されるまで待ってから依頼してください。');
    }
    HubController._refuseMerged(parsed, project);
    if (unconfirmed.isNotEmpty) {
      throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから依頼してください。');
    }
    return project;
  }

  /// 表示中の2つの定義hashに結び付けて、プロジェクトの統合（[unmerge]なら取り消し）をInputへ依頼する。
  ///
  /// 統合すると、統合元の入力・完了報告・日付を統合先のものとして読む（原文と記録は動かさない）。
  Future<CaptureResult> requestProjectMerge(
    String fromId,
    String fromHash,
    String intoId,
    String intoHash, {
    bool unmerge = false,
  }) {
    late HubProject from, into;
    return _confirmedRequest(
      (parsed) {
        final a = parsed.projects[fromId], b = parsed.projects[intoId];
        if (a == null ||
            b == null ||
            a.definitionHash != fromHash ||
            b.definitionHash != intoHash) {
          throw StateError('プロジェクト定義が変更されています。表示を確認してから操作してください。');
        }
        for (final p in [a, b]) {
          if (parsed.projectMergeRequestIdFor(p.id) != null ||
              parsed.projectDefinitionRequestIdFor(p.id) != null ||
              parsed.projectStatusRequestIdFor(p.id) != null ||
              parsed.projectAreaRequestIdFor(p.id) != null) {
            throw StateError('「${p.title}」への依頼が反映待ちです。「反映待ち」で確かめてください。');
          }
        }
        if (unmerge) {
          if (a.mergedInto != intoId) {
            throw StateError('統合先が変わっています。表示を確認してから操作してください。');
          }
        } else {
          if (fromId == intoId) throw StateError('別のプロジェクトを統合先に選んでください。');
          if (a.mergedInto != null) {
            throw StateError('「${a.title}」は既に統合済みです。');
          }
          if (b.mergedInto != null) {
            throw StateError('「${b.title}」は統合済みです。統合先を選び直してください。');
          }
          if (parsed.projects.values.any((p) => p.mergedInto == fromId)) {
            throw StateError(
              '「${a.title}」にはほかのプロジェクトが統合されています。先にそちらの統合を取り消してください。',
            );
          }
        }
        from = a;
        into = b;
        // 最新の統合の記録を含め、取り消した後の同じ定義への依頼が過去の操作と混ざらないようにする。
        return 'project-${unmerge ? 'unmerge' : 'merge'}/$fromId/$fromHash/$intoId/$intoHash/${parsed.latestMergeChangeId(fromId) ?? '-'}';
      },
      (service, parsed, operation) =>
          service.saveProjectMerge(operation, from, into, unmerge: unmerge),
    );
  }

  /// 表示中の定義hashに結び付けて、名前・別名・キーワードの変更をInputへ依頼する。
  Future<CaptureResult> requestProjectDefinition(
    String projectId,
    String expectedHash,
    ProjectDefinitionDraft next,
  ) {
    late HubProject project;
    return _confirmedRequest(
      (parsed) {
        final found = parsed.projects[projectId];
        if (found == null || found.definitionHash != expectedHash) {
          throw StateError('プロジェクト定義が変更されています。表示を確認してから操作してください。');
        }
        if (parsed.projectDefinitionRequestIdFor(projectId) != null ||
            parsed.projectStatusRequestIdFor(projectId) != null ||
            parsed.projectAreaRequestIdFor(projectId) != null) {
          throw StateError('このプロジェクトへの依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        HubController._refuseMerged(parsed, found);
        // 望む結果に対応していない本体へ送ると、依頼ごと断られる。
        if (next.outcome != null &&
            parsed.intakeFeatures.projectOutcome == null) {
          throw StateError('Mac miniの本体が「どうなったら終わりか」に対応していません。本体を更新してください。');
        }
        if (next.notDoing != null && !parsed.intakeFeatures.notDoing) {
          throw StateError('Mac miniの本体がやらないことに対応していません。本体を更新してください。');
        }
        final problem = next.problem;
        if (problem != null) throw StateError(problem);
        if (next.sameAs(found)) {
          throw StateError('名前・呼び名・キーワード・「どうなったら終わりか」・やらないことに変更がありません。');
        }
        project = found;
        // 変更後の内容と最新の変更記録を含め、同じ定義へ戻す依頼が過去の操作と混ざらないようにする。
        return 'project-definition/$projectId/$expectedHash/${digest(jsonEncode([next.title, next.aliases, next.keywords, if (next.outcome != null) next.outcome, if (next.notDoing != null) next.notDoing]))}/${parsed.latestDefinitionChangeId(projectId) ?? '-'}';
      },
      (service, parsed, operation) =>
          service.saveProjectDefinition(operation, project, next),
    );
  }

  /// キーワードの候補の語を「候補にしない」依頼。表示中の候補にある語だけを送る（どの端末でも次から出さない）。
  /// 加えるときは定義の変更（[requestProjectDefinition]）を使う。
  Future<CaptureResult> requestKeywordHintDismiss(
    String projectId,
    String term,
  ) {
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.keywordHints) {
          throw StateError('Mac miniの本体がキーワードの候補に対応していません。本体を更新してください。');
        }
        final found = parsed.projects[projectId];
        if (found == null) throw StateError('プロジェクトが見つかりません。');
        HubController._refuseMerged(parsed, found);
        if (parsed.keywordHintDismissRequestIdFor(projectId, term) != null) {
          throw StateError('この語は「候補にしない」を依頼済みです。「反映待ち」で確かめてください。');
        }
        if (!parsed
            .keywordHintsFor(found)
            .any((h) => h.key == keywordTermKey(term))) {
          throw StateError('キーワードの候補が更新されています。表示を確認してから操作してください。');
        }
        return 'keyword-hint-dismiss/$projectId/${digest(keywordTermKey(term))}';
      },
      (service, parsed, operation) =>
          service.saveKeywordHintDismiss(operation, projectId, term),
    );
  }

  /// プロジェクトに領域を付ける・変える・外す（[area]がnull）依頼。表示中の定義hash（[expectedHash]）に結び付ける。
  /// 領域は本人が選び、AIは付けない。本体はメモの関連付けをやり直さない（登録簿のhashに含めない）。
  Future<CaptureResult> requestProjectArea(
    String projectId,
    String expectedHash,
    String? area,
  ) {
    if (area != null && !validArea(area)) {
      throw StateError(
        '領域は1〜$areaChars文字の1行で、前後に空白を付けずに入力してください（「$noAreaLabel」は使えません）。',
      );
    }
    late HubProject project;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.areas) {
          throw StateError('Mac miniの本体が領域に対応していません。本体を更新してください。');
        }
        final found = parsed.projects[projectId];
        if (found == null || found.definitionHash != expectedHash) {
          throw StateError('プロジェクト定義が変更されています。表示を確認してから操作してください。');
        }
        if (parsed.projectDefinitionRequestIdFor(projectId) != null ||
            parsed.projectStatusRequestIdFor(projectId) != null ||
            parsed.projectAreaRequestIdFor(projectId) != null) {
          throw StateError('このプロジェクトへの依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        HubController._refuseMerged(parsed, found);
        if (found.area == area) {
          throw StateError(area == null ? '外す領域はありません。' : '既に領域「$area」です。');
        }
        project = found;
        // 変更後の領域と最新の変更記録を含め、同じ領域へ戻す依頼が過去の操作と混ざらないようにする。
        return 'project-area/$projectId/$expectedHash/${digest(jsonEncode([area]))}/${parsed.latestAreaChangeId(projectId) ?? '-'}';
      },
      (service, parsed, operation) =>
          service.saveProjectArea(operation, project, area),
    );
  }

  /// 領域の語彙（領域を選ぶときの一覧、並びも含む）を変える依頼。Vaultの好みに置き、すべての端末で同じ一覧と並びを使う。
  /// 好みをそろえる設定とは関係なく送る。語彙から外した領域は、付いているプロジェクトに残る。
  Future<CaptureResult> requestAreaVocabulary(
    List<String> items, {
    required List<String> seen,
  }) {
    if (!validAreaVocabulary(items)) {
      throw StateError('領域は$areaVocabularyMax個まで、同じ領域を重ねずに入力してください。');
    }
    late String payload;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.areas) {
          throw StateError('Mac miniの本体が領域に対応していません。本体を更新してください。');
        }
        if (!listEquals(parsed.areaVocabulary, seen)) {
          throw StateError('領域の一覧は、別の端末などで変わっています。今の一覧を確かめてから操作してください。');
        }
        if (listEquals(parsed.areaVocabulary, items)) {
          throw StateError('領域の一覧は変わっていません。');
        }
        final known = parsed.vocabularyAt('areas');
        payload = encodePreferencesPayload(_deviceName, {
          'areas': (at: _afterKnown(known), value: {'items': items}),
        });
        return 'areas-vocabulary/${digest(jsonEncode([parsed.sharedPreferences['areas']?.requestId, known?.toIso8601String(), items]))}';
      },
      (service, parsed, operation) =>
          service.savePreferences(operation, payload),
    );
  }

  /// 1日の区切りの時刻を変える依頼。Vaultの好みに置き、本体とすべての端末で同じ区切りを使う（好みをそろえる設定とは関係なく送る）。
  Future<CaptureResult> requestDayStart(int hour) {
    late String payload;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.dayStartSupported) {
          throw StateError('Mac miniの本体が1日の区切りの変更に対応していません。本体を更新してください。');
        }
        if (parsed.dayStartHour == hour) {
          throw StateError('1日の区切りは変わっていません。');
        }
        final known = parsed.vocabularyAt('day');
        payload = encodePreferencesPayload(_deviceName, {
          'day': (at: _afterKnown(known), value: {'starts_at': hour}),
        });
        return 'day-start/${digest(jsonEncode([parsed.sharedPreferences['day']?.requestId, known?.toIso8601String(), hour]))}';
      },
      (service, parsed, operation) =>
          service.savePreferences(operation, payload),
    );
  }

  /// 好みを変えた日時。知っている版（Vaultの版・反映待ちの版）より必ず後にする（遅れて届いた古い変更で巻き戻さないため）。
  DateTime _afterKnown(DateTime? known) {
    final now = DateTime.now().toUtc(),
        after = known?.add(const Duration(milliseconds: 1));
    return after != null && after.isAfter(now) ? after : now;
  }

  /// 新しいプロジェクトの作成を依頼する。操作IDとプロジェクトIDは入力フォームが持ち、
  /// 保存結果が不明なときは同じ操作IDで確認する。
  Future<CaptureResult> requestProjectCreate(NewProjectRequest request) async {
    if (error != null) await _readAgain();
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError(error ?? '保存先と確認情報を先に確認してください。');
    }
    final problem = request.formatError;
    if (problem != null) throw StateError(problem);
    saving = true;
    _changed();
    try {
      final fresh = await _readAll(target);
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      final parsed = HubRepository(fresh);
      repository = parsed;
      _changed();
      if (unconfirmed.any((p) => p.operationId != request.operationId)) {
        throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから依頼してください。');
      }
      // 望む結果に対応していない本体へ送ると、作成の依頼ごと断られる。
      if (request.outcome.isNotEmpty &&
          parsed.intakeFeatures.projectOutcome == null) {
        throw StateError('Mac miniの本体が「どうなったら終わりか」に対応していません。「どうなったら終わりか」を空にするか、本体を更新してください。');
      }
      if (request.notDoing.isNotEmpty && !parsed.intakeFeatures.notDoing) {
        throw StateError('Mac miniの本体がやらないことに対応していません。やらないことを空にするか、本体を更新してください。');
      }
      if (request.area != null && !parsed.intakeFeatures.areas) {
        throw StateError('Mac miniの本体が領域に対応していません。領域を空にするか、本体を更新してください。');
      }
      if (workSwitching && request.firstAction.isNotEmpty) {
        throw StateError('最初の一手は空にしてプロジェクトを作成し、新しい一覧でやることを追加してください。');
      }
      // 最初の次の一手に対応していない本体へ送ると、作成の依頼ごと断られる。
      if (request.firstAction.isNotEmpty &&
          !parsed.intakeFeatures.projectFirstAction) {
        throw StateError(
          'Mac miniの本体が、作成と一緒に次の一手を足すことに対応していません。次の一手を空にするか、本体を更新してください。',
        );
      }
      // 保存結果が不明だった同じ依頼の確認では、自分自身を作成依頼中として重なりに数えない。
      if (!pending.any((p) => p.operationId == request.operationId)) {
        final overlap = request.overlapError(
          parsed.projects.values,
          parsed.pendingProjectCreations,
        );
        if (overlap != null) throw StateError(overlap);
        // 引き継ぐ元の行は、今の一覧に未解決で載っていて、ほかの依頼が反映待ちでないときだけ送る（本体が断る依頼を作らない）。
        if (request.actionFrom case final from?) {
          _checkCreationSource(parsed, from);
        }
      }
      return _collect(
        await CaptureService(access, target).saveProjectCreate(request),
      );
    } finally {
      await _settle();
    }
  }

  /// 新しいプロジェクトの最初の次の一手として引き継ぐ行を確かめる。引き継げないときは理由を投げる。
  /// 本人が追加した行動は「プロジェクトへ移す」、AIの行は「やることにする」と同じ条件にする。
  static void _checkCreationSource(HubRepository parsed, ActionSource from) {
    final key = from.key;
    final found = key == null
        ? null
        : [
            for (final p in parsed.projects.values) ...p.nowItems,
            ...parsed.unassignedItems,
          ].where((i) => i.key == key).firstOrNull;
    if (found == null ||
        found.section != 'next' ||
        found.inputId != from.inputId ||
        found.text != from.text) {
      throw StateError('現状が更新されています。表示を確認してから操作してください。');
    }
    if (found.resolved) {
      throw StateError('片付けた行は、新しいプロジェクトの次の一手にできません。元に戻してから操作してください。');
    }
    if (parsed.itemRequestIdFor(found.key) != null ||
        parsed.scheduleRequestIdFor(found.key) != null ||
        parsed.effortRequestIdFor(found.key) != null ||
        parsed.contextsRequestIdFor(found.key) != null ||
        parsed.itemReferencesRequestIdFor(found.key) != null ||
        parsed.stepsRequestIdFor(found.key) != null ||
        parsed.waitRequestIdFor(found.key) != null ||
        parsed.agendaRequestIdFor(found.key) != null ||
        parsed.promiseRequestIdFor(found.key) != null ||
        parsed.delegationRequestIdFor(found.key) != null ||
        parsed.answerRequestIdFor(found.key) != null ||
        parsed.progressRequestIdFor(found.key) != null ||
        parsed.somedayRequestIdFor(found.key) != null ||
        (found.action &&
            parsed.correctionRequestIdForInput(found.inputId) != null)) {
      throw StateError('この行への依頼が反映待ちです。「反映待ち」で確かめてください。');
    }
    if (parsed.takenOver(found.inputId, found.text) ||
        parsed.projectCreationTaking(found) != null) {
      throw StateError('この行は既に「やることにする」を押したか、移す依頼をしています。「反映待ち」で確かめてください。');
    }
  }

  /// 本人の言葉で現在地を書く・書き直すよう依頼する。[lines]は分けた行（空なら書いた現在地を下げる）、
  /// [expectedBase]は本人が見た今の現在地の記録ID（書いていなければnull）。
  Future<CaptureResult> requestProjectCurrent(
    String projectId,
    String? expectedBase,
    List<String> lines, {
    DateTime? draft,
  }) {
    late ({int maxLines, int lineMaxChars, int staleDays}) limits;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.projectCurrent) {
          throw StateError('Mac miniの本体が現在地を書くことに対応していません。本体を更新してください。');
        }
        limits = features.projectCurrentLimits!;
        final found = parsed.projects[projectId];
        if (found == null) {
          throw StateError('プロジェクトが見つかりません。表示を確認してから操作してください。');
        }
        HubController._refuseMerged(parsed, found);
        final current = found.ownCurrent;
        if (current?.id != expectedBase) {
          throw StateError('現在地が別の端末などで書き直されています。表示を確認してから操作してください。');
        }
        if (parsed.pendingCurrentOf(projectId) != null) {
          throw StateError('このプロジェクトの現在地の依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        if (!validProjectCurrentLines(
          lines,
          maxLines: limits.maxLines,
          maxChars: limits.lineMaxChars,
        )) {
          throw StateError(
            '現在地は${limits.maxLines}行まで・1行${limits.lineMaxChars}文字以内で書いてください。',
          );
        }
        // AIのまとめた下書きが出ている間は、書いていなくても下げられ、同じ日の同じ文も書き直せる（どちらも下書きを片付ける。本体と同じ）。
        final drafted = found.currentDraft != null;
        if (draft != null && draft != found.currentDraft?.createdAt) {
          throw StateError('AIのまとめが新しくなっています。表示を確認してから操作してください。');
        }
        if (lines.isEmpty && current == null && !drafted) {
          throw StateError('下げる現在地はありません。');
        }
        // 日を改めた同じ文は「今もこのとおり」として書き直せる（本体と同じ）。
        if (lines.isNotEmpty &&
            !drafted &&
            listEquals(lines, current?.lines) &&
            current!.writtenOn == hubToday()) {
          throw StateError('現在地は、今日書いたものと同じです。');
        }
        return 'project-current/$projectId/${expectedBase ?? '-'}/${digest(jsonEncode([lines, if (drafted) found.currentDraft!.createdAt.toIso8601String()]))}';
      },
      (service, parsed, operation) => service.saveProjectCurrent(
        operation,
        projectId,
        expectedBase,
        lines,
        maxLines: limits.maxLines,
        maxChars: limits.lineMaxChars,
      ),
    );
  }

  /// プロジェクトの節目の並びを依頼する。[next]は変更後の並び全体（新しく足す節目はIDなし）、
  /// [expectedBase]は本人が見た今の並びの記録ID（節目がまだなければnull）。
  Future<CaptureResult> requestProjectMilestones(
    String projectId,
    String? expectedBase,
    List<Milestone> next,
  ) {
    late ({int max, int titleMaxChars, int noteMaxChars}) limits;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.milestones) {
          throw StateError('Mac miniの本体が節目に対応していません。本体を更新してください。');
        }
        limits = features.milestoneLimits!;
        final found = parsed.projects[projectId];
        if (found == null) {
          throw StateError('プロジェクトが見つかりません。表示を確認してから操作してください。');
        }
        HubController._refuseMerged(parsed, found);
        final current = parsed.milestonesOf(projectId);
        if (current?.recordId != expectedBase) {
          throw StateError('節目が別の端末などで変わっています。表示を確認してから操作してください。');
        }
        if (parsed.milestonesRequestIdFor(projectId) != null) {
          throw StateError('このプロジェクトの節目の依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        // 振り分けの依頼が反映される前に節目を外すと、振り分けが断られることがある。
        if (found.nowItems.any(
          (i) => parsed.itemMilestoneRequestIdFor(i.key) != null,
        )) {
          throw StateError('このプロジェクトの項目の節目への振り分けが反映されるまで待ってから依頼してください。');
        }
        if (next.length > limits.max) {
          throw StateError('節目は1つのプロジェクトに${limits.max}つまでです。');
        }
        final keys = next.map((m) => milestoneTitleKey(m.title)).toSet();
        if (keys.length != next.length) {
          throw StateError('同じ名前の節目が2つあります。名前を変えてください。');
        }
        if (next.any(
          (m) =>
              !validMilestoneTitle(m.title, limits.titleMaxChars) ||
              (m.note != null &&
                  !validMilestoneNote(m.note, limits.noteMaxChars)),
        )) {
          throw StateError(
            '節目の名前は${limits.titleMaxChars}文字以内、ひとことは${limits.noteMaxChars}文字以内の1行で、前後に空白を付けずに書いてください。',
          );
        }
        final known = {
          for (final m in current?.milestones ?? <Milestone>[]) m.id,
        };
        if (next.any((m) => m.id != null && !known.contains(m.id))) {
          throw StateError('選んだ節目がありません。表示を確認してから操作してください。');
        }
        if (listEquals(next, current?.milestones ?? const <Milestone>[])) {
          throw StateError(next.isEmpty ? '外す節目はありません。' : '節目は今と同じです。');
        }
        // 変更後の並びと確かめた並びを含め、同じ内容の再試行だけを同じ操作にする。
        return 'project-milestones/$projectId/${expectedBase ?? '-'}/${digest(jsonEncode([for (final m in next) m.toRequest()]))}';
      },
      (service, parsed, operation) => service.saveProjectMilestones(
        operation,
        projectId,
        expectedBase,
        next,
        max: limits.max,
        titleMaxChars: limits.titleMaxChars,
        noteMaxChars: limits.noteMaxChars,
      ),
    );
  }
}
