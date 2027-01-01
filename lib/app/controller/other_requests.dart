part of '../controller.dart';

/// そのほかの依頼（整理のやり直し・資料・人・送った依頼の取り下げ・記録に聞く・「片付いたかも」の見送り・
/// 生成物の競合・アイデアを束ねる・今週の気づきへの反応・下書きの見送り）。
extension HubControllerOtherRequests on HubController {
  /// 整理（AIの読み取り）に失敗したメモ1件を、次の整理でもう一度試すよう頼む。
  /// 本人が見た失敗の試行回数に結び付け、同じ失敗へは重ねて頼まない（本体も1回だけ試す）。
  Future<CaptureResult> requestOrganizeRetry(String inputId) {
    late int attempts;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.organizeRetry) {
          throw StateError('Mac miniの本体が、メモをもう一度読むことに対応していません。本体を更新してください。');
        }
        final found = parsed.failedAttemptsFor(inputId);
        if (found == null) {
          throw StateError('このメモは、AIの読み取りに失敗していません。表示を確認してください。');
        }
        if (!parsed.organizeRetryable(inputId)) {
          throw StateError('このメモは、後から編集してあります（または、編集の反映を待っています）。編集した後の文をAIが読むので、もう一度頼む必要はありません。');
        }
        if (parsed.organizeRetryRequestIdFor(inputId) != null ||
            parsed.organizeRetryQueued(inputId)) {
          throw StateError('このメモは、もう一度読んでもらうよう頼んであります。Mac miniが次に動くのを待ってください。');
        }
        attempts = found;
        return 'organize-retry/$inputId/$attempts';
      },
      (service, parsed, operation) =>
          service.saveOrganizeRetry(operation, inputId, attempts),
    );
  }

  /// メモ1件を、自動読み取りから外す（[skip]）・それをやめるよう頼む。メモは残り、読み取りの対象から外れるだけ。
  Future<CaptureResult> requestOrganizeSkip(
    String inputId, {
    required bool skip,
  }) => _confirmedRequest(
    (parsed) {
      if (!parsed.intakeFeatures.organizeSkip) {
        throw StateError('Mac miniの本体が、自動読み取りから外す操作に対応していません。本体を更新してください。');
      }
      if (!parsed.organizeSkippable(inputId, skip: skip)) {
        throw StateError(
          'このメモは、AIがもう読み終えているか、後から編集してあります（または、編集の反映を待っています）。読み直して、表示を確認してください。',
        );
      }
      if (parsed.organizeSkipRequestIdFor(inputId) != null) {
        throw StateError('このメモへの依頼が反映待ちです。「反映待ち」で確かめてください。');
      }
      if (parsed.organizeSkipped(inputId) == skip) {
        throw StateError(
          skip ? 'このメモは、すでに自動読み取りから外れています。' : 'このメモは、自動読み取りから外れていません。',
        );
      }
      return 'organize-skip/$inputId/$skip/${parsed.organizeSkipRecordOf(inputId) ?? ''}';
    },
    (service, parsed, operation) =>
        service.saveOrganizeSkip(operation, inputId, skip: skip),
  );

  /// 保存済みのメモを資料に加える・名前を変える・外した資料を戻す（[action]が`add`）か、資料から外す（`remove`）依頼。
  /// [title]は本人が付ける資料の名前（`add`だけ）。nullならAIの要約を資料の名前にする。
  Future<CaptureResult> requestReferenceMark(
    String inputId,
    String action, {
    String? title,
    ({String? title})? seen,
  }) {
    late int max;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.references) {
          throw StateError('Mac miniの本体が、資料を直す操作に対応していません。本体を更新してください。');
        }
        max = features.referenceTitleMax ?? referenceTitleChars;
        if (!const ['add', 'remove'].contains(action) ||
            (title != null &&
                (action != 'add' || !validReferenceTitle(title, max: max)))) {
          throw StateError('資料の名前は1行・$max文字以内で、前後に空白を付けずに書いてください。');
        }
        if (title != null && parsed.secretInReferenceTitle(title)) {
          throw StateError(referenceTitleSecretMessage);
        }
        final input = parsed.inputRecord(inputId);
        if (input == null) {
          throw StateError('資料にするメモが見つかりません。同期してから、表示を確認してください。');
        }
        if (input.kind != 'memo' && input.kind != 'work-summary') {
          throw StateError('資料にできるのはメモと、AIの作業の記録だけです。');
        }
        if (parsed.referenceRequestIdFor(inputId) != null) {
          throw StateError('この資料への依頼が反映待ちです。反映されてから、もう一度操作してください。');
        }
        final entry = parsed.referenceEntryOf(inputId);
        if (action == 'remove' && entry == null) {
          throw StateError('このメモは資料にありません。表示を確認してください。');
        }
        if (action == 'add') {
          if (seen != null && entry == null) {
            throw StateError('この資料は、別の端末などで資料から外れています。名前は変えていません。');
          }
          if (seen == null && entry != null) {
            throw StateError('このメモはすでに資料にあります。今の名前を確かめてから操作してください。');
          }
          if (entry?.title != seen?.title) {
            throw StateError('この資料の名前は、別の端末などで変わっています。今の名前を確かめてから操作してください。');
          }
          if (entry != null && entry.title == title) {
            throw StateError('資料の名前は変わっていません。');
          }
        }
        return 'reference-mark/$inputId/$action/${title ?? ''}';
      },
      (service, parsed, operation) => service.saveReferenceMark(
        operation,
        inputId,
        action,
        title: title,
        titleMax: max,
      ),
    );
  }

  /// 人の登録（[personId]がまだない人）・名前と呼び名の変更・外す依頼。
  /// 変更と外すは、表示中の定義hash（[expectedHash]）に結び付ける。[draft]は外すときだけnull。
  Future<CaptureResult> requestPerson(
    String personId,
    String action, {
    String? expectedHash,
    PersonDraft? draft,
  }) => _confirmedRequest(
    (parsed) {
      if (!parsed.intakeFeatures.people) {
        throw StateError('Mac miniの本体がまだ人の登録に対応していません。本体を更新してください。');
      }
      final found = parsed.people[personId];
      if (action == 'add') {
        if (found != null ||
            parsed.pendingPersonAdds.any((p) => p.personId == personId)) {
          // 同じ登録の保存結果が不明だった場合の確認は、同じ操作IDで受け付ける。
          if (!parsed.pendingPersonAdds.any(
            (p) => p.personId == personId && p.name == draft?.name,
          )) {
            throw StateError('同じIDの人が既にいます。画面を開き直してください。');
          }
        }
      } else {
        if (found == null || found.definitionHash != expectedHash) {
          throw StateError('人の定義が変更されています。表示を確認してから操作してください。');
        }
        if (parsed.personRequestIdFor(personId) != null) {
          throw StateError('この人への依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
      }
      if (draft != null) {
        final problem = draft.problem;
        if (problem != null) throw StateError(problem);
        final other = draft.overlap(parsed.peopleForOverlap, except: personId);
        if (other != null) {
          throw StateError('名前か呼び名が「${other.name}」と重なります。別の呼び名にしてください。');
        }
        if (found != null && action == 'edit' && draft.sameAs(found)) {
          throw StateError('名前・呼び名に変更がありません。');
        }
      }
      return 'person-definition/$personId/$action/${expectedHash ?? '-'}/${digest(jsonEncode([draft?.name, draft?.aliases]))}/${parsed.latestPersonChangeId(personId) ?? '-'}';
    },
    (service, parsed, operation) => service.savePersonDefinition(
      operation,
      personId: personId,
      action: action,
      expectedHash: expectedHash,
      draft: draft,
    ),
  );

  /// この端末が保存し、まだMac miniが受け付けていない依頼か（取り下げられる）。
  /// 受け付けられなかった依頼（形式の誤り・理由付きで断ったもの）も、ファイルを消して片付けられる。途中で止まった依頼は、
  /// Mac miniが写しを持って続きから試すので、片付けられない。
  bool canWithdraw(IntakeStatus status) =>
      access.withdrawSupported &&
      ownRequests.containsKey(status.id) &&
      const ['waiting', 'rejected'].contains(status.state) &&
      !status.retrying;

  /// 取り消した依頼[request]を、Mac miniが先に受け取っていたか（取り消しが間に合わなかった）。
  bool withdrawnTooLate(WithdrawnRequest request) =>
      repository?.snapshot.files.containsKey(
        '90_system/intake/${request.requestId}.json',
      ) ??
      false;

  /// この端末が保存した依頼を1件取り下げる（[withdrawRequests]）。取り下げられなければ、その訳を投げる。
  Future<void> withdrawRequest(String requestId, {String? title}) async {
    Object? left;
    await withdrawRequests(
      [requestId],
      title: title,
      each: (_, failure) {
        left = failure;
        return true;
      },
    );
    if (left case final failure?) throw failure;
  }

  /// この端末が保存した依頼[requestIds]を、順に取り下げる（Inputの依頼と添えたファイルを消す）。消す前にVaultを読み直し、
  /// 受け付けの記録が同期されていれば消さない。削除がMac miniへ伝わる前に受け付けられることはあり得るので、
  /// 結果は取り下げた依頼の一覧（[withdrawnRequests]）で、受付の記録が後から届いたかを見て示す。[title]は、その一覧に残す名前（省くと
  /// 依頼の見出し）。
  ///
  /// 1件を試すたびに[each]を呼ぶ（`failure`は、取り下げられなかった訳。falseを返すと、残りは取り下げない）。残らず試した後に[done]を
  /// 呼び、それから1回だけ読み直す。依頼と一緒に消えた文は、この2つの中で書きかけへ戻す（読み直しに数秒かかるVaultもあり、その間に
  /// アプリが終わると、どこにも残らない）。
  Future<void> withdrawRequests(
    List<String> requestIds, {
    String? title,
    required FutureOr<bool> Function(String requestId, Object? failure) each,
    FutureOr<void> Function()? done,
  }) async {
    if (error != null) await _readAgain();
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      final why = StateError(error ?? '保存先と確認情報を先に確認してください。');
      for (final id in requestIds) {
        if (!await each(id, why)) break;
      }
      return;
    }
    saving = true;
    _changed();
    try {
      HubRepository? fresh;
      for (final id in requestIds) {
        Object? failure;
        try {
          final operation = ownRequests[id];
          if (operation == null || !access.withdrawSupported) {
            throw StateError('この端末から保存した依頼だけを取り消せます。');
          }
          final now = fresh ?? HubRepository(await _readAll(target));
          if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
          if (fresh == null) {
            repository = fresh = now;
            _changed();
          }
          await _withdrawFrom(now, target, id, operation, title);
        } catch (e) {
          failure = e;
        }
        if (!await each(id, failure)) break;
      }
      await done?.call();
    } finally {
      await _settle();
    }
  }

  /// 読み直したばかりの[fresh]で、依頼[requestId]（操作[operationId]）がまだ受け取られていないことを確かめて、取り下げる。
  Future<void> _withdrawFrom(
    HubRepository fresh,
    VaultLocation target,
    String requestId,
    String operationId,
    String? title,
  ) async {
    final status = fresh.intake.where((s) => s.id == requestId).firstOrNull;
    if (status == null) {
      throw StateError('依頼が見つかりません。既に取り消したか、同期で消えた可能性があります。');
    }
    if (!const ['waiting', 'rejected'].contains(status.state) ||
        status.retrying) {
      // 食い違い・新しい形式の受付は、反映を確かめられないので、受け取られた依頼とは分ける。
      throw status.retrying ||
              const ['accepted', 'organized', 'failed'].contains(status.state)
          ? RequestTakenError()
          : StateError(RequestTakenError.text);
    }
    // 好みや今日やることをそろえる依頼は、続けて送っても最後の1件だけを示している（`sentRequests`）。その前に送ったものだけがほかの端末に
    // 届かないよう、待っているものを一緒に取り消す（古いものから。途中で止まっても、示している最後の1件が残る）。
    final earlier = {
      if (status.sharing != null && status.state == 'waiting')
        for (final s in fresh.intake.reversed)
          if (s.id != requestId &&
              s.sharing == status.sharing &&
              s.state == 'waiting')
            s: ?ownRequests[s.id],
    };
    for (final MapEntry(key: s, value: operation) in {
      ...earlier,
      status: operationId,
    }.entries) {
      Future<void> forget() async {
        if (s.sharing != null &&
            _dropPreference(
              target.identity,
              s.id,
              operation,
              _requestBody(fresh.snapshot, s.id),
            )) {
          await _writeSettings().catchError((Object _) {});
        }
        // 同じ操作をもう一度したときに、取り下げた操作IDを使い回さない（新しい依頼として保存する）。
        _reviewOperations.removeWhere((_, value) => value == operation);
      }

      try {
        await CaptureService(access, target).withdrawAsked(
          operation,
          operation == operationId ? title ?? s.title : s.title,
        );
      } on WithdrawUnsureError {
        // 消えたかもしれない操作IDでも、保存し直せない。
        await forget();
        // 送り直したものと、今日やることに2つ並ばないように。
        await _dropAdded(s.id);
        // iPad版では、つながったときに取り消しの続きをするので、書きかけた文もここで消す（消えることは、確かめる画面で伝えてある）。
        // ほかでは、依頼が残っていることもあるので、片付けられたと分かるまで残す。
        if (remote != null && s.state == 'rejected') {
          await _dropRefusedDraft(s.id);
        }
        rethrow;
      }
      _tracked.remove(s.id);
      await forget();
    }
    if (status.state == 'rejected') unawaited(_dropRefusedDraft(requestId));
    // 「今日」の画面で足したものを取り消したら、今日やることからも外す。
    await _dropAdded(requestId);
  }

  /// 依頼[requestId]のファイルの本文。ないか、読めなければnull。
  static String? _requestBody(VaultSnapshot vault, String requestId) {
    try {
      return parseMarkdown(vault.files['Input/$requestId.md'] ?? '').body;
    } catch (_) {
      return null;
    }
  }

  /// 読み込み・保存が終わるまで待つ（案内の「取り消す」を、自動の読み込みと重なって断らないため）。長くても30秒で待つのをやめる。
  Future<void> whenIdle() async {
    if (!loading && !saving) return;
    final done = Completer<void>();
    void check() {
      if (!loading && !saving && !done.isCompleted) done.complete();
    }

    addListener(check);
    try {
      await done.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    } finally {
      removeListener(check);
    }
  }

  /// 未解決に足した問い（依頼[requestId]）が載ったら、「選択肢を並べる」を案内する。
  void offerOptionsWhenReflected(String projectId, String requestId) =>
      _optionsOffer = (projectId: projectId, requestId: requestId);

  /// 「選択肢を並べる」の案内のために、反映を待っている問いがあるか。
  bool get hasOptionsOffer => _optionsOffer != null;

  /// 待っていた問いが未解決に載っていれば待つのをやめ、まだ選択肢を並べられるなら返す。
  ({String projectId, NowItemRef item})? takeOptionsOffer() {
    final offer = _optionsOffer, repo = repository;
    if (offer == null || repo == null) return null;
    final inputId = repo.questionInputs[offer.requestId];
    final item = inputId == null
        ? null
        : repo.projects[offer.projectId]?.nowItems
              .where((i) => i.action && i.inputId == inputId)
              .firstOrNull;
    if (item == null) return null;
    _optionsOffer = null;
    return repo.intakeFeatures.options &&
            !item.resolved &&
            item.options.isEmpty &&
            repo.optionsRequestIdFor(item.key) == null
        ? (projectId: offer.projectId, item: item)
        : null;
  }

  /// 「記録に聞く」の問いを保存する。答えは本体の次の整理のときに作られ、同期で届く。
  Future<CaptureResult> requestAsk(String question, String? project) {
    final text = question.trim();
    if (text.isEmpty || text.length > askQuestionChars) {
      throw StateError('問いは1〜$askQuestionChars文字で入力してください。');
    }
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.ask) {
          throw StateError('今は「AIに聞く」を使えません。Mac miniの本体を更新するか、この機能をオンにしてください。');
        }
        if (project != null && !parsed.projects.containsKey(project)) {
          throw StateError('プロジェクトが見つかりません。選び直してください。');
        }
        // 同じ問いを聞き直す場合も、新しい問いとして送る（前の答えの後に記録が増えていることがあるため）。
        return 'ask/${digest('$text\n${project ?? ''}')}/${parsed.asks.length}';
      },
      (service, parsed, operation) => service.saveAsk(operation, text, project),
    );
  }

  /// 「調べてまとめる」の依頼を保存する。本体が次のAI読み取りのときに調べ、下書きが同期で届く。
  Future<CaptureResult> requestResearch(
    String question,
    String? project, {
    bool useRecords = true,
  }) {
    final text = question.trim();
    if (text.isEmpty || text.length > researchQuestionChars) {
      throw StateError('調べることは1〜$researchQuestionChars文字で入力してください。');
    }
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.research) {
          throw StateError('今は「調べてまとめる」を使えません。Mac miniの本体を更新するか、この機能をオンにしてください。');
        }
        if (project != null && !parsed.projects.containsKey(project)) {
          throw StateError('プロジェクトが見つかりません。選び直してください。');
        }
        // 同じ依頼を頼み直す場合も、新しい依頼として送る（Webの情報は変わるため）。
        return 'research/${digest('$text\n${project ?? ''}\n$useRecords')}/${parsed.researches.length}';
      },
      (service, parsed, operation) =>
          service.saveResearch(operation, text, project, useRecords),
    );
  }

  /// 調べ待ちの「調べてまとめる」[researchId]を取り消す依頼を保存する。読み直して、もう調べ待ちでなければ送らない。
  Future<CaptureResult> requestResearchCancel(String researchId) =>
      _confirmedRequest(
        (parsed) {
          if (!parsed.intakeFeatures.researchCancel) {
            throw StateError('Mac miniの本体が、調べてまとめるの取り消しに対応していません。本体を更新してください。');
          }
          final found = parsed.researches
              .map((t) => t.result)
              .where((r) => r?.id == researchId)
              .firstOrNull;
          if (found == null || !found.pending) {
            throw StateError('この依頼は、もう調べ待ちではありません。表示を確かめてください。');
          }
          if (found.attempts == null) {
            throw StateError('調べ始めたか確かめられないため、取り消せません。読み直してください。');
          }
          if (!found.cancellable) {
            throw StateError('Mac miniがもう調べ始めているため、取り消せません。');
          }
          final sent = parsed.researchCancels[researchId];
          if (sent != null && !const ['rejected', 'conflict'].contains(sent.state)) {
            throw StateError('この依頼の取り消しは、もう送ってあります。');
          }
          // 断られた後に送り直すときは、新しい依頼にする。
          return 'research-cancel/$researchId/${sent?.id ?? ''}';
        },
        (service, parsed, operation) =>
            service.saveResearchCancel(operation, researchId),
      );

  /// 「片付いたかも」や「関係ありそうなメモ」が違うとき、そのメモからの推測を見送る依頼を保存する。項目の完了・解決は変えない。
  Future<CaptureResult> requestHintDismiss(
    String projectId,
    String itemKey,
    String inputId,
  ) {
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        // 定義だけ先に同期された統合済みのプロジェクトには、古いNOWの項目が残っていても依頼しない（本体が断る）。
        if (parsed.projects[projectId] case final owner?) {
          HubController._refuseMerged(parsed, owner);
        }
        final found = parsed.projects[projectId]?.nowItems
            .where((i) => i.key == itemKey)
            .firstOrNull;
        if (found == null ||
            found.resolved ||
            !found.hinted(inputId)) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (parsed.itemRequestIdFor(itemKey) != null) {
          throw StateError('この項目は、もう片付けたことにしています。「反映待ち」で確かめてください。');
        }
        if (parsed.hintDismissRequestIdFor(itemKey, inputId) != null) {
          throw StateError('この候補は見送り済みです。「反映待ち」で確かめてください。');
        }
        item = found;
        return 'hint/$projectId/$itemKey/$inputId';
      },
      (service, parsed, operation) =>
          service.saveHintDismiss(operation, projectId, item, inputId),
    );
  }

  /// ほぼ同じ行として本体がまとめた行（方針の候補を含む）を分けて、元の欄へ戻す依頼を保存する。
  /// [scope]はプロジェクトID・`_unassigned`・`_policies`、[key]はまとめた行のキー（方針の候補は候補ID）。
  Future<CaptureResult> requestUnfold(String scope, String key) =>
      _confirmedRequest(
        (parsed) {
          if (!parsed.intakeFeatures.unfold) {
            throw StateError('Mac miniの本体が古いため、分けられません。本体を更新してください。');
          }
          if (parsed.projects[scope] case final owner?) {
            HubController._refuseMerged(parsed, owner);
          }
          // 読み直した一覧で、まだまとめられている行（方針の候補はまとめられた確認待ちの候補）だけを分ける。
          final stillFolded = scope == policyFoldScope
              ? ReviewRepository(parsed.snapshot).byId(key)?.foldedInto != null
              : parsed.foldsIn(scope).any((f) => f.key == key);
          if (!stillFolded) {
            throw StateError('現状が更新されています。表示を確認してから操作してください。');
          }
          if (parsed.unfoldRequestIdFor(scope, key) != null) {
            throw StateError('この行は分ける依頼をしています。「反映待ち」で確かめてください。');
          }
          return 'unfold/$scope/$key';
        },
        (service, parsed, operation) =>
            service.saveUnfold(operation, scope, key),
      );

  /// 連絡待ちの「返事が来たかも」が違うとき、そのメモからの候補を見送る依頼を保存する。連絡待ちの印は変えない。
  /// [scope]はプロジェクトIDか、プロジェクト未定の[unassignedScope]。
  Future<CaptureResult> requestWaitReplyDismiss(
    String scope,
    String itemKey,
    String inputId,
  ) {
    late NowItemRef item;
    return _confirmedRequest(
      (parsed) {
        if (!parsed.intakeFeatures.waitReplies) {
          throw StateError('Mac miniの本体が「返事が来たかも」に対応していません。本体を更新してください。');
        }
        if (parsed.projects[scope] case final owner?) {
          HubController._refuseMerged(parsed, owner);
        }
        final found =
            (scope == unassignedScope
                    ? parsed.unassignedItems
                    : parsed.projects[scope]?.nowItems ?? const <NowItemRef>[])
                .where((i) => i.key == itemKey)
                .firstOrNull;
        if (parsed.waitReplyDismissRequestIdFor(scope, itemKey, inputId) !=
            null) {
          throw StateError('この候補は「返事ではない」を送信済みです。「反映待ち」で確かめてください。');
        }
        if (found == null ||
            parsed.waitReplyFor(scope, found)?.inputId != inputId) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        item = found;
        return 'wait-reply/$scope/$itemKey/$inputId';
      },
      (service, parsed, operation) =>
          service.saveWaitReplyDismiss(operation, scope, item, inputId),
    );
  }

  /// 手で書き換えて止まったNOWを、表示中のNOW.mdのhashに結び付けて生成版へ戻す依頼を保存する。
  Future<CaptureResult> requestConflictResolve(
    String projectId,
    String expectedHash,
  ) {
    late HubProject project;
    return _confirmedRequest(
      (parsed) {
        final found = parsed.projects[projectId];
        if (found?.nowConflict?.nowHash != expectedHash) {
          throw StateError('現状が更新されています。表示を確認してから操作してください。');
        }
        if (parsed.conflictRequestIdFor(projectId) != null) {
          throw StateError('AIの版に戻す依頼は送信済みです。「反映待ち」で確かめてください。');
        }
        project = found!;
        return 'conflict-resolve/$projectId/$expectedHash';
      },
      (service, parsed, operation) =>
          service.saveConflictResolve(operation, project),
    );
  }

  /// 表示中のアイデアのhash。確認の画面を出すときに取り、依頼に渡す。読めなければnull。
  String? ideaSeenHash(String id) {
    final repo = repository, record = repo?.ideaRecord(id);
    final raw = record == null ? null : repo!.snapshot.files[record.path];
    return raw == null ? null : digest(raw);
  }

  /// 似ているアイデアの組を束ねる（link）か、別の話とする（separate）依頼を保存する。
  /// 束ねるのは索引にある未確認の組、束から外すのは同じ束にある組、別の話とするのはそのどちらか。
  ///
  /// [seenA]・[seenB]は、本人が確認の画面で見ていた時点の両方のアイデアのhash（[ideaSeenHash]）。
  /// 読み直した内容と食い違えば、依頼を保存せずに止める。
  Future<CaptureResult> requestIdeaLink(
    String a,
    String b,
    String action, {
    required String seenA,
    required String seenB,
  }) {
    late String hashA, hashB;
    return _confirmedRequest(
      (parsed) {
        final key = ideaPairKey(a, b);
        final candidate = parsed.ideaCandidates
            .where((c) => ideaPairKey(c.a, c.b) == key)
            .firstOrNull;
        // 束から外せるのは、本人が直接束ねた組だけ（束を間接につないでいる組は外しても束に残る）。
        final linked = parsed.ideaGroupOf(a)?.linksDirectly(a, b) ?? false;
        if (!ideaLinkActions.contains(action) ||
            (action == 'link' && candidate == null) ||
            (action == 'separate' && candidate == null && !linked)) {
          throw StateError('似ているアイデアの一覧が更新されています。表示を確認してから操作してください。');
        }
        if (parsed.ideaLinkRequestIdFor(a, b) != null) {
          throw StateError('この組は依頼済みです。「反映待ち」で確かめてください。');
        }
        final ra = parsed.ideaRecord(a), rb = parsed.ideaRecord(b);
        if (ra == null || rb == null) {
          throw StateError('アイデアが見つかりません。読み直して確かめてください。');
        }
        // 依頼には、本人が見ていた内容のhashを付ける。読み直した内容が変わっていれば止める。
        hashA = digest(parsed.snapshot.files[ra.path]!);
        hashB = digest(parsed.snapshot.files[rb.path]!);
        if (hashA != seenA || hashB != seenB) {
          throw StateError('アイデアの内容が更新されました。表示を確認してから、もう一度操作してください。');
        }
        // 索引がアイデアより先に（または後に）同期されている間は、束ねる依頼を出さない。
        if (candidate != null &&
            action == 'link' &&
            ((candidate.a == a ? candidate.hashA : candidate.hashB) != hashA ||
                (candidate.a == b ? candidate.hashA : candidate.hashB) !=
                    hashB)) {
          throw StateError('似ているアイデアの一覧が、まだ最後まで届いていません。同期の後に読み直してから、もう一度操作してください。');
        }
        return 'idea-link/$key/$action/$hashA/$hashB';
      },
      (service, parsed, operation) =>
          service.saveIdeaLink(operation, a, hashA, b, hashB, action),
    );
  }

  /// 今週の気づきの項目へ反応（[insightReactions]）を付ける依頼を保存する。noneは反応を外す。
  /// 一覧が別の週の気づきに入れ替わっていれば、保存せずに止める。
  Future<CaptureResult> requestInsightReaction(
    String runId,
    String itemKey,
    String reaction,
  ) => _confirmedRequest(
    (parsed) {
      final current = parsed.insights;
      if (!insightReactions.contains(reaction) ||
          current?.runId != runId ||
          !current!.items.any((i) => i.key == itemKey)) {
        throw StateError('今週の気づきが更新されています。表示を確認してから操作してください。');
      }
      return 'insight-reaction/$runId/$itemKey/$reaction';
    },
    (service, parsed, operation) =>
        service.saveInsightReaction(operation, runId, itemKey, reaction),
  );

  /// 作業記録の下書きを見送る依頼を保存する。
  Future<CaptureResult> requestGitDraftDismiss(
    String draftId,
    String expectedHash,
  ) {
    late GitDraft draft;
    return _confirmedRequest(
      (parsed) {
        final found = parsed.gitDrafts[draftId];
        if (found == null || found.hash != expectedHash) {
          throw StateError('下書きが更新されています。表示を確認してから操作してください。');
        }
        if (parsed.draftRequestIdFor(draftId) != null) {
          throw StateError('この下書きは操作済みです。「反映待ち」で確かめてください。');
        }
        draft = found;
        return 'git-draft-dismiss/$draftId/$expectedHash';
      },
      (service, parsed, operation) =>
          service.saveGitDraftDismiss(operation, draft),
    );
  }

  /// 記録の「また読む日」を依頼する。[on]がYYYY-MM-DDなら予約（付け直しを含む）、nullなら外す（[reason]は読んだ`read`か取りやめた`cancelled`）。
  /// [seen]は本人が見ていた予約（付いていなければnull）。
  Future<CaptureResult> requestRecordRevisit(
    String inputId, {
    required String? on,
    String? note,
    String? reason,
    required RevisitMark? seen,
  }) {
    late int noteMax;
    // 訂正のIDで頼まれても、元の記録のIDで送る（同じ内容の再試行を同じ操作にするため）。
    late String root;
    return _confirmedRequest(
      (parsed) {
        final features = parsed.intakeFeatures;
        if (!features.revisits) {
          throw StateError('Mac miniの本体が「また読む日」に対応していません。本体を更新してください。');
        }
        noteMax = features.revisitLimits!.noteMaxChars;
        if (on == null
            ? !const ['read', 'cancelled'].contains(reason) || note != null
            : !validScheduleDate(on) || reason != null) {
          throw StateError('読み返す日を確認してください。');
        }
        if (note != null && !validRevisitNote(note, noteMax)) {
          throw StateError('ひとことは$noteMax文字以内の1行で、前後に空白を付けずに書いてください。');
        }
        root = parsed.revisitRootOf(inputId);
        final input = parsed.inputRecord(root);
        if (input == null) {
          throw StateError('記録が見つかりません。同期してから、表示を確認してください。');
        }
        if (input.kind != 'memo' && input.kind != 'work-summary') {
          throw StateError('読み返す日を付けられるのはメモと、AIの作業の記録だけです。');
        }
        if (parsed.revisitRequestIdFor(root) != null) {
          throw StateError('この記録の読み返しの依頼が反映待ちです。「反映待ち」で確かめてください。');
        }
        final current = parsed.revisitOf(root);
        if (on == null && current == null) {
          throw StateError('この記録に読み返す日は付いていません。');
        }
        if (revisitMark(current) != seen) {
          throw StateError(
            'この記録の「また読む日」は、別の端末などで変わっています。今の日とひとことを確かめてから操作してください。',
          );
        }
        if (on != null && current?.on == on && current?.note == note) {
          throw StateError('読み返す日は変わっていません。');
        }
        // 元の記録と最新の判断の記録を含め、同じ内容の再試行だけを同じ操作にする。
        return 'record-revisit/$root/${parsed.latestRevisitIdFor(root) ?? '-'}/${on ?? reason}/${digest(jsonEncode([note]))}';
      },
      (service, parsed, operation) => service.saveRecordRevisit(
        operation,
        root,
        on: on,
        note: note,
        reason: reason,
        noteMaxChars: noteMax,
      ),
    );
  }
}
