part of '../controller.dart';

/// 受け付けられなかったメモを、もう書き直してあるときの、書き直した方のようす（[HubControllerCapture.rewriteOf]）。
/// いくつもあるときは、先に並べたものを優先する。
enum RewriteState {
  /// 送ってある。前の依頼は、片付けるのを待っている。
  sent,

  /// 保存できたか、まだ確かめられない。
  unsure,

  /// 取り消しが、まだ終わっていない。
  withdrawing,

  /// 送ってある。添えていたファイルを選び直さなかったので、前の依頼を残した。
  left,
}

/// メモ・作業要約の保存、訂正、保存の確認、メモに添えるファイル、
/// 確かめた記録に結び付けた依頼の保存（[_confirmedRequest]。ほかの依頼の拡張から使う）。
extension HubControllerCapture on HubController {
  /// 比較画面で本人が明示した資料だけ。保存の直前に対応状況と伏せ字の規則を確かめる。
  Future<CaptureResult> requestReferenceOnly(
    String text, {
    String? title,
    String? project,
  }) => _confirmedRequest(
    (parsed) {
      if (!parsed.intakeFeatures.referenceOnly) {
        throw StateError('資料専用の保存に未対応です。Mac miniの更新と同期を確認してください。');
      }
      final policy = parsed.secretPolicy;
      if (!parsed.snapshot.files.containsKey(privacyPatternsPath) ||
          !policy.usable ||
          policy.find(text).isNotEmpty ||
          (title != null && policy.find(title).isNotEmpty)) {
        throw StateError('秘密情報の検査に通りませんでした。同期と資料の内容を確認してください。');
      }
      return 'reference-only/${digest(jsonEncode([project, title, text]))}';
    },
    (service, parsed, operation) => service.saveReferenceOnly(
      operation,
      text,
      project: project,
      title: title,
      textMax: parsed.intakeFeatures.referenceBodyMax!,
      titleMax: parsed.intakeFeatures.referenceTitleMax!,
    ),
  );

  Future<CaptureResult> save(CaptureDraft draft) async {
    if (error != null) await _readAgain();
    if (location == null ||
        repository == null ||
        loading ||
        error != null ||
        captureWarning != null ||
        saving) {
      throw StateError(error ?? '保存先と確認情報を先に確認してください。');
    }
    if (draft.continues != null && !repository!.intakeFeatures.continues) {
      throw StateError('Mac miniの本体が「続き」に対応していません。本体を更新してください。');
    }
    if (draft.aboutItem != null && !repository!.intakeFeatures.aboutItem) {
      throw StateError('Mac miniの本体が「項目についてのメモ」に対応していません。本体を更新してください。');
    }
    if (draft.research != null && !repository!.intakeFeatures.memoResearch) {
      throw StateError('今は、メモから「調べてまとめる」を頼めません。Mac miniの本体を更新するか、この機能をオンにしてください。');
    }
    if (draft.reference && !repository!.intakeFeatures.references) {
      throw StateError('Mac miniの本体が「資料として保存」に対応していません。本体を更新してください。');
    }
    if (draft.referenceTitle != null &&
        repository!.secretInReferenceTitle(draft.referenceTitle!)) {
      throw StateError(referenceTitleSecretMessage);
    }
    if (draft.attachment case final file?) {
      if (!attachmentsAvailable) {
        throw StateError('この端末か、Mac miniの本体がファイルの添付に対応していません。');
      }
      if (repository!.secretInReferenceTitle(file.name)) {
        throw StateError(fileNameSecretMessage);
      }
    }
    final draftId = draft.gitDraftId;
    if (draftId != null) {
      // 保存確認待ちの操作がある間は、同じ下書きから二重に入力を作らない。
      if (unconfirmed.isNotEmpty) {
        throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから保存してください。');
      }
      final found = repository!.gitDrafts[draftId];
      if (found == null ||
          found.hash != draft.gitDraftHash ||
          found.projectId != draft.project ||
          repository!.draftRequestIdFor(draftId) != null) {
        throw StateError('下書きが更新されたか、操作済みです。表示を確認してください。');
      }
    }
    saving = true;
    _changed();
    try {
      final result = await CaptureService(access, location!).save(draft);
      _track(result);
      return _collect(result);
    } finally {
      await _settle();
    }
  }

  /// メモを話ごとに分ける依頼。[textId]・[text]は、分け方を選んだときの最新の本文の入力と本文。
  Future<CaptureResult> requestMemoSplit(
    String inputId,
    String textId,
    String text,
    List<MemoSplitPart> parts,
  ) => _confirmedRequest(
    (parsed) {
      _requireMemoSplits(parsed, inputId);
      final record = parsed.inputRecord(inputId),
          latest = record == null ? null : parsed.splittableMemo(record.id);
      if (latest == null || latest.sourceId != textId || latest.body != text) {
        throw StateError(memoSplitMessages['changed']!);
      }
      final problem = memoSplitProblem(
        text,
        parts,
        max: parsed.intakeFeatures.memoSplitPartsMax!,
        secrets: parsed.secretPolicy,
      );
      if (problem != null) throw StateError(problem);
      for (final p in parts) {
        final project = parsed.projects[p.project];
        if (p.project != null && (project == null || project.merged)) {
          throw StateError('行き先のプロジェクトが変わりました。選び直してください。');
        }
      }
      return 'memo-split/$inputId/$textId/${parsed.memoSplits.ids.length}/${digest([for (final p in parts) '${p.start}-${p.end}-${p.project ?? ''}'].join(','))}';
    },
    (service, parsed, operation) =>
        service.saveMemoSplit(operation, inputId, textId, text, parts),
  );

  /// 分けるのをやめて、元のメモに戻す依頼。
  Future<CaptureResult> requestMemoSplitUndo(String inputId) =>
      _confirmedRequest(
        (parsed) {
          _requireMemoSplits(parsed, inputId);
          final split = parsed.memoSplits.splits[inputId];
          if (split == null) {
            throw StateError(memoSplitMessages['not-split']!);
          }
          return 'memo-split-undo/${split.id}';
        },
        (service, parsed, operation) => service.saveMemoSplitUndo(
          operation,
          inputId,
          parsed.memoSplits.splits[inputId]!.id,
        ),
      );

  /// 「混ざっているかも」に「このままでいい」と答える依頼。
  Future<CaptureResult> requestMemoKeep(String inputId) => _confirmedRequest(
    (parsed) {
      _requireMemoSplits(parsed, inputId);
      if (!parsed.mixedMemos.memos.any((m) => m.inputId == inputId)) {
        throw StateError('このメモには、もう答えています。表示を確かめてください。');
      }
      return 'memo-keep/$inputId';
    },
    (service, parsed, operation) => service.saveMemoKeep(operation, inputId),
  );

  static void _requireMemoSplits(HubRepository parsed, String inputId) {
    if (!parsed.intakeFeatures.memoSplits) {
      throw StateError('Mac miniの本体が「話ごとに分ける」に対応していません。本体を更新してください。');
    }
    if (parsed.memoSplitRequestFor(inputId) != null) {
      throw StateError('このメモへの依頼は反映待ちです。「反映待ち」で確かめてください。');
    }
  }

  /// 現在のVaultでの書きかけのキー。Vaultが未選択ならnull。
  String? draftKey({
    String? gitDraftId,
    String? answerTo,
    String? continues,
    String? research,
    String? aboutItem,
    String? refused,
  }) {
    final target = location;
    return target == null
        ? null
        : DraftStore.keyFor(
            target.identity,
            gitDraftId: gitDraftId,
            answerTo: answerTo,
            continues: continues,
            research: research,
            aboutItem: aboutItem,
            refused: refused,
          );
  }

  /// 受け付けられなかった依頼[requestId]を片付けたので、「書き直す」で書きかけた文も消す（開くところがなくなる）。
  /// [sent]なら、保存を確かめた操作の文だけを消す（まだ送っていない文は残す）。
  Future<void> _dropRefusedDraft(String requestId, {bool sent = false}) async {
    final key = draftKey(refused: requestId);
    if (key == null) return;
    for (final key in [key, DraftStore.sideKey(key)]) {
      if (sent) {
        final op = (await drafts.read(key))?.operationId;
        if (op == null ||
            !ownRequests.containsKey(CaptureServiceCapture.requestOf(op))) {
          continue;
        }
      }
      await drafts.remove(key);
    }
  }

  /// 書きかけに残した操作IDの保存状態。journalがなければnull、読めなければ再送を防ぐため'uncertain'。
  Future<String?> operationState(String operationId) async {
    final target = location;
    if (target == null) return 'uncertain';
    try {
      return await CaptureService(access, target).journalState(operationId);
    } catch (_) {
      return 'uncertain';
    }
  }

  /// 表示中の記録の訂正チェーンを最新のVaultで確かめ、最新の入力（expectedLatestId）への訂正を保存する。
  /// 操作IDは入力フォームが持ち、保存結果が不明なときは同じ操作IDで確認する。
  Future<CaptureResult> requestCorrection(
    String operationId,
    String recordId,
    String expectedLatestId,
    String text,
  ) async {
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
      // 結果不明の依頼が残っていると、同じチェーンへの訂正が届いているかを判断できない。
      if (unconfirmed.isNotEmpty) {
        throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから編集してください。');
      }
      final fresh = await _readAll(target);
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      final parsed = HubRepository(fresh);
      repository = parsed;
      _changed();
      final chain = parsed.correctionChainOf(recordId);
      if (chain == null || chain.last.sourceId != expectedLatestId) {
        throw CorrectionTargetChanged();
      }
      if (parsed.correctionRequestIdFor(recordId) != null) {
        throw StateError('このメモの編集は反映待ちです。「反映待ち」で確かめてください。');
      }
      _checkCorrection(chain, text);
      final result = await CaptureService(
        access,
        target,
      ).saveCorrection(operationId, expectedLatestId, text);
      _track(result);
      return _collect(result);
    } finally {
      await _settle();
    }
  }

  /// 反映待ちのメモ（この端末が保存し、Mac miniがまだ受け取っていない依頼）を書き直せるか。
  /// 添えたファイルは取り下げると消えるので、ファイル付きのメモは受け取られてから編集する。
  bool canEditPending(HubRecord memo) {
    final status = repository?.intake
        .where((s) => s.id == memo.sourceId)
        .firstOrNull;
    return status != null &&
        status.state == 'waiting' &&
        canWithdraw(status) &&
        // 「もう済んでいる」は、本人が文を書いていない（取り消すだけにする）。
        memo.metadata['done'] != true &&
        !memo.metadata.containsKey('attachment');
  }

  /// 反映待ちのメモを書き直す。新しい依頼を保存してから、前の依頼を取り下げる。
  /// 先に受け取られていたら書き直した依頼を残さず[RequestTakenError]を投げる（受け取り後の編集に切り替えてもらう）。
  /// 保存を確かめられなければ前の依頼は残し、同じ操作IDでもう一度呼べば続きから行う。
  Future<CaptureResult> rewritePending(
    String operationId,
    String requestId,
    String text, {
    bool changeProject = false,
    String? project,
  }) async {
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
    final before = ownRequests[requestId];
    if (before == null || !access.withdrawSupported) {
      throw StateError('この端末から保存したメモだけを編集できます。');
    }
    saving = true;
    _changed();
    try {
      // 結果不明の依頼が残っていると、同じメモの書き直しが重なっていないかを判断できない（続きの同じ操作は通す）。
      if (unconfirmed.any((p) => p.operationId != operationId)) {
        throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから編集してください。');
      }
      final fresh = HubRepository(await _readAll(target));
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      repository = fresh;
      _changed();
      final service = CaptureService(
        access,
        target,
        protectItems: workSwitching,
      );
      final status = fresh.intake.where((s) => s.id == requestId).firstOrNull,
          memo = fresh.pendingMemos
              .where((r) => r.sourceId == requestId)
              .firstOrNull;
      if (status == null) {
        // 前回の続きを済ませていた（前の依頼を消した後）なら、書き直した依頼の結果を返す。
        if (await service.journalState(operationId) == 'saved') {
          final result = await service.confirm(operationId),
              saved = fresh.pendingMemos
                  .where((r) => r.sourceId == result.requestId)
                  .firstOrNull;
          // その後に書き足した文は、まだ保存していない。保存したことにしない。
          if (saved?.body.trim() != text.trim() ||
              (changeProject && saved?.metadata['project'] != project)) {
            throw RewriteAlreadySaved(result.requestId);
          }
          return result;
        }
        throw StateError('編集する前のメモが見当たりません。既に取り消したか、同期で消えた可能性があります。');
      }
      if (status.state != 'waiting' || memo == null) {
        if (const ['rejected', 'conflict', 'unknown'].contains(status.state)) {
          throw StateError('このメモは受け付けられませんでした。「送ったものの一覧」で確かめてください。');
        }
        await _dropRewrite(service, operationId);
        throw RequestTakenError();
      }
      if (text.trim() == memo.body.trim() &&
          (!changeProject || project == memo.metadata['project'])) {
        throw StateError('編集する前と同じ内容です。直したい箇所を書き換えてください。');
      }
      if (memo.kind == 'correction') {
        final chain = _editedChain(fresh, memo);
        if (chain != null) _checkCorrection(chain, text);
      }
      if (changeProject &&
          project != null &&
          project != memo.metadata['project']) {
        final p = fresh.projects[project];
        if (p == null || p.merged) {
          throw StateError('プロジェクトが変わりました。選び直してください。');
        }
      }
      // このメモの書き直しか、このメモが書き直した前の依頼がまだ残っていれば、先にその後始末を済ませる（3つ目を重ねない）。
      // 前の依頼が受け付けられなかったもの（端末から消せないなど）なら、重ねて受け取られることはないので、後始末を引き継いで進める。
      await service.journalRequests();
      for (final r in service.rewrites) {
        if (r.leaves ||
            !(r.operationId != operationId && r.before.contains(requestId)) &&
                (r.operationId != before ||
                    r.before.every((id) => _refused(fresh, id)))) {
          continue;
        }
        if (!r.withdrawn || _taken(fresh, r.requestId)) {
          throw StateError(
            r.saved
                ? '前の編集の保存がまだ終わっていません。少し待ってから、もう一度「保存」を押してください。'
                : '保存できたか確かめていない操作があります。「反映待ち」で確かめてから編集してください。',
          );
        }
        // 取り消し終えた編集は、数えない（一覧にないだけでは、読めないだけかもしれない）。返事が届かなかった取り消しは、つながって
        // いれば、先に続きを済ませる。
        await remote?.sendWaiting();
        if (!await requestGone(r.requestId)) {
          throw StateError('前の編集の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。');
        }
      }
      final result = await service.saveRewrite(
        operationId,
        requestId,
        text,
        changeProject: changeProject,
        project: project,
      );
      if (!result.saved) return result;
      try {
        await service.retireOriginal(operationId, requestId);
      } catch (e) {
        // 前の依頼が残っている。両方が受け取られて二重にならないよう、書き直した依頼の方を消す。
        await _dropRewrite(service, operationId);
        if (e is RequestTakenError) rethrow;
        throw RewriteDropped('${HubController.message(e)}書いた文はこのまま残っています。');
      }
      _tracked.remove(requestId);
      _rewrittenAs[requestId] = result.requestId;
      _reviewOperations.removeWhere((_, value) => value == before);
      _track(result);
      return _collect(result);
    } finally {
      await _settle();
    }
  }

  /// 使わないことにした書き直しの依頼を消す。消せたかを確かめられなければ、残っているとは言わず、消えてから保存し直してもらう。
  Future<void> _dropRewrite(CaptureService service, String operationId) async {
    try {
      await service.dropRewrite(operationId);
    } on WithdrawUnsureError catch (e) {
      throw RewriteDropped(
        '編集した文の依頼を取り消せたか、まだ確かめられません。${HubController.message(e)}'
        '書いた文はこのまま残っています。少し待ってから、もう一度「保存」を押してください。',
      );
    }
  }

  /// 反映待ちの間に書き直していれば、書き直した後の依頼のID（書き直していなければ、[requestId]のまま）。開いていたメモを、開いたままにするのに使う。
  String currentRequest(String requestId) {
    var id = requestId;
    for (String? next = id; next != null; next = _rewrittenAs[id]) {
      id = next;
    }
    return id;
  }

  /// 反映待ちの訂正[edit]が直そうとしているメモの、訂正のチェーン。
  List<HubRecord>? _editedChain(HubRepository repo, HubRecord edit) {
    final target = repo.inputRecord('${edit.metadata['target_id']}');
    return target == null ? null : repo.correctionChainOf(target.id);
  }

  /// 訂正として送れる本文か（直す前と同じでない・行動は1行・本体の上限に収まる）を確かめる。
  void _checkCorrection(List<HubRecord> chain, String text) {
    if (text.trim() == chain.last.body.trim()) {
      throw StateError('編集する前と同じ本文です。直したい箇所を書き換えてください。');
    }
    // 行動の文面は、行動と同じく1行・200文字以内にする（本体が断るため）。
    if (workSwitching && chain.first.kind == 'action') {
      throw StateError(oldItemMessage);
    }
    if (chain.first.kind == 'action' && !validActionText(text)) {
      throw StateError('次の一手の文面は1行・$actionTextChars文字以内で、前後に空白を付けずに入力してください。');
    }
    // 本体は訂正を32件まで、元のメモと訂正の合計を32000文字までに制限する。
    if (chain.length > 32 ||
        chain.fold<int>(text.length, (n, r) => n + r.body.length) > 32000) {
      throw StateError('このメモは編集できる回数か長さの上限に達しています。新しいメモとして書いてください。');
    }
  }

  /// [body]（取り下げるかを尋ねるなど）の間は、書き直しの続きを行わない。
  /// 残す方を選んでもらっている間に前の依頼が消えると、書き直した依頼の取り下げで両方が消えるため。
  Future<T> holdRewrites<T>(Future<T> Function() body) async {
    _rewriteHolds++;
    try {
      return await body();
    } finally {
      _rewriteHolds--;
    }
  }

  /// 依頼[requestId]が、理由を付けて断られたか、形を読めなかったか（もう受け取られない。途中で止まっただけの依頼は含まない）。
  static bool _refused(HubRepository repo, String requestId) => repo.intake.any(
    (s) => s.id == requestId && s.state == 'rejected' && !s.retrying,
  );

  /// 依頼[requestId]を、Mac miniが受け取ったか（受付の記録か、依頼から作った原文が届いている）。
  static bool _taken(HubRepository repo, String requestId) =>
      repo.inputOfRequest(requestId) != null ||
      repo.intake.any(
        (s) =>
            s.id == requestId &&
            const ['accepted', 'organized', 'failed'].contains(s.state),
      );

  /// 受け付けられなかった依頼[requestId]を、もう書き直してあるなら、その操作とようす。`drafted`は、「書き直す」の書きかけが、その操作の
  /// ものか（開けば、続きから確かめられる）。
  ///
  /// 端末に残した保存の記録で答える。受付の一覧や書きかけだけでは、一時的に読めないだけの依頼を、送っていないものと取り違える。
  Future<({String operationId, RewriteState state, bool drafted})?> rewriteOf(
    String requestId,
  ) async {
    final target = location,
        repo = repository,
        key = draftKey(refused: requestId);
    if (target == null || repo == null || key == null) return null;
    final service = CaptureService(access, target),
        drafted = [
          for (final key in [key, DraftStore.sideKey(key)])
            ?(await drafts.read(key))?.operationId,
        ];
    await service.journalRequests();
    await _markOldRewrites(service, target);
    ({String operationId, RewriteState state, bool drafted})? found;
    for (final r in service.rewrites) {
      if (!r.before.contains(requestId)) continue;
      final taken = _taken(repo, r.requestId);
      // 取り消し終えたもの（一覧にないだけでは、読めないだけかもしれない）と、届いたか分からないまま受け付けられなかったものは、送って
      // いないのと同じ。
      if (!taken &&
          ((r.withdrawn || !r.saved) && _refused(repo, r.requestId) ||
              r.withdrawn && await requestGone(r.requestId))) {
        continue;
      }
      final state = taken || r.saved && !r.withdrawn
          ? (r.leaves ? RewriteState.left : RewriteState.sent)
          : r.withdrawn
          ? RewriteState.withdrawing
          : RewriteState.unsure;
      if (found != null && found.state.index <= state.index) continue;
      found = (
        operationId: r.operationId,
        state: state,
        drafted: drafted.contains(r.operationId),
      );
    }
    return found;
  }

  /// v0.10.0は、書き直して送ったことを、書きかけに残した操作だけで覚えていた。その操作の記録に、いまの印を付ける。保存を確かめられて
  /// いない操作にも付ける（後から確かめたときに、前の依頼を片付けてよいかが分かるように）。書き直した方をさらに書き直したり編集したり
  /// しても引き継げるよう、読み込むたびに見る。[service]は、[CaptureService.journalRequests]を読んだもの。
  Future<void> _markOldRewrites(
    CaptureService service,
    VaultLocation target,
  ) async {
    final repo = repository;
    var marked = false;
    for (final MapEntry(key: requestId, value: operation)
        in (await drafts.rewritten(target.identity)).entries) {
      // 一覧にない依頼は、もう片付いたか、いまは読めないだけか分からない。
      final old = repo?.intake.where((s) => s.id == requestId).firstOrNull;
      if (old == null ||
          service.rewrites.any(
            (r) => r.operationId == operation && r.before.contains(requestId),
          ) ||
          await service.journalState(operation) == null) {
        continue;
      }
      var leave = repo?.refusedMemo(old)?.fileName != null;
      if (leave) {
        try {
          final raw = await access.readRequest(
            target,
            CaptureServiceCapture.requestOf(operation),
          );
          leave =
              raw == null || !parseMarkdown(raw).meta.containsKey('attachment');
        } catch (_) {
          // 選び直したか分からなければ、添えていたファイルを失わないよう、前の依頼を残す。
        }
      }
      await service.markRewrite(operation, requestId, leave: leave);
      marked = true;
    }
    if (marked) await service.journalRequests();
  }

  /// 依頼[requestId]のファイルが、もうないと確かめられたか（一覧には、読み直すまで残る）。読めなければfalse。
  Future<bool> requestGone(String requestId) async {
    final target = location;
    if (target == null) return false;
    try {
      return await access.readRequest(target, requestId) == null;
    } catch (_) {
      return false;
    }
  }

  /// 書き直した操作[operation]の依頼が、受付の一覧にあるか、もう受け取られたか（一覧にないだけでは、届いていないとは限らない）。
  bool rewriteArrived(String operation) {
    final repo = repository, id = CaptureServiceCapture.requestOf(operation);
    return repo != null &&
        (repo.intake.any((s) => s.id == id) || repo.inputOfRequest(id) != null);
  }

  /// 前の依頼の取り下げまで済んでいない書き直し（保存確認待ちから確かめた・途中でアプリが止まった）の続きを行う。受け付けられなかった
  /// メモを書き直したときの前の依頼も、ここで片付ける。
  /// 前の依頼が先に受け取られていたら、書いた文を失わないよう両方を残す。
  /// 失敗しても読み込みは止めず、次の読み込みでもう一度試す。
  Future<void> _resumeRewrites(
    CaptureService service,
    VaultLocation target,
    bool Function() still,
  ) async {
    final repo = repository;
    if (saving || _rewriteHolds > 0 || repo == null) return;
    // 取り消せたか分からなかった書き直しが、もうないと分かったら、印を外す（取り消した記録が流れた後に、送ってあるものに戻さない）。
    for (final r in service.rewrites) {
      if (r.withdrawn &&
          !_taken(repo, r.requestId) &&
          await requestGone(r.requestId)) {
        await service.forgetRewrite(r.operationId).catchError((Object _) {});
      }
    }
    if (!still() || saving || _rewriteHolds > 0) return;
    // Mac miniとつながっていないか（iPad版だけ）。
    bool cut() => remote?.status.value.problem != null;
    // 受け付けられなかった依頼は、もう受け取られず、長く残ることもある。書き直した方が届いていると分かるときだけ片付ける（一覧に
    // ないだけでは、読めなかったのか、本体がまとめて片付けたのか分からない）。消せなければ、次に開いたときに試す（つながって
    // いなかっただけなら、つながったときに試す）。
    // 書き直した方を取り消したときは、前の依頼を残す。取り消しが間に合わずに受け取られていたら、送ったものと同じに扱う。
    final left = [
      for (final r in service.rewrites)
        if (r.saved && !r.leaves && (!r.withdrawn || _taken(repo, r.requestId)))
          for (final before in r.before)
            if (!_refused(repo, before) ||
                !_unretired.contains(before) &&
                    !cut() &&
                    rewriteArrived(r.operationId))
              (operation: r.operationId, before: before),
    ];
    if (left.isEmpty) return;
    // 続きを行う間は、ほかの保存や取り下げを始めさせない。
    saving = true;
    _changed();
    var changed = false;
    try {
      for (final (:operation, :before) in left) {
        if (!still() || _rewriteHolds > 0) break;
        final refused = _refused(repo, before);
        var retiring = false;
        try {
          final old = repo.intake.where((s) => s.id == before).firstOrNull;
          // 一覧にないだけでは、消えたのか読めなかったのか分からない。ないと確かめられたときだけやめる。
          final gone = old == null
              ? await access.readRequest(target, before) == null
              : !refused && old.state != 'waiting' ||
                    repo.inputOfRequest(before) != null;
          if (gone) {
            await service.finishRewrite(operation, before);
            continue;
          }
          if (old == null) continue;
          // 書き直した依頼が残っている（か、もう受け取られた）と確かめてから、前の依頼を消す。
          final sent = CaptureServiceCapture.requestOf(operation);
          if (!_taken(repo, sent) &&
              !(await service.confirm(operation)).saved) {
            continue;
          }
          if (!still() || _rewriteHolds > 0) break;
          changed = retiring = true;
          await service.retireOriginal(
            operation,
            before,
            title: refused ? '書き直す前のメモ' : '編集する前のメモ',
          );
          if (refused) await _dropRefusedDraft(before, sent: true);
        } catch (e) {
          if (refused) {
            if (retiring && !cut()) _unretired.add(before);
          } else if (e is RequestTakenError) {
            await service
                .finishRewrite(operation, before)
                .catchError((Object _) {});
          }
          // ほかは、次の読み込みでもう一度試す。
        }
      }
      if (!changed || !still()) return;
      final data = await access.refreshSnapshot(target, repo.snapshot);
      _inheritFullRead(data, repo.snapshot);
      final withdrawn = await service.withdrawn();
      if (!still()) return;
      repository = HubRepository(data);
      withdrawnRequests = withdrawn;
    } catch (_) {
      // 表示は次の読み込みで合わせる。
    } finally {
      saving = false;
      _changed();
    }
  }

  Future<CaptureResult> confirm(String operation) async {
    if (saving) await whenIdle();
    if (location == null || saving) {
      throw StateError('保存先を確認してください。');
    }
    saving = true;
    _changed();
    try {
      final result = await CaptureService(access, location!).confirm(operation);
      // 受付状況から保存を確認できた操作は、同じ内容の次の依頼で使い回さない。
      if (result.saved) {
        _reviewOperations.removeWhere((_, value) => value == operation);
      }
      return _collect(result);
    } finally {
      await _settle();
    }
  }

  /// 保存を確かめられない操作を破棄する。Inputに依頼のファイルがないと確かめられたとき（[CaptureResult.missing]）だけ。
  /// 破棄すると保存確認待ちから外れ、ほかの保存を再開できる。同じ内容は、新しい操作として送り直す。
  /// 変えるのはこの端末の記録だけで、Vaultのファイルには触れない。
  Future<void> discardPending(String operation) async {
    if (saving) await whenIdle();
    final target = location, epoch = _epoch;
    if (target == null || saving) {
      throw StateError('保存先を確認してください。');
    }
    saving = true;
    _changed();
    try {
      // Mac miniが受け付けた（または断った）記録が届いている依頼は、書き込みが届いていたものなので破棄しない。
      // 画面に出ている読込が古いこともあるため、いまのVaultを読み直して確かめる。読めなければ破棄しない。
      final requestId = 'REQ-${operation.replaceAll('-', '')}';
      final VaultSnapshot fresh;
      try {
        fresh = await _readAll(target);
      } catch (_) {
        throw StateError(
          'Mac miniがこの依頼を受け付けていないかを確かめられないため、破棄できません。読み直してから、もう一度試してください。',
        );
      }
      if (epoch != _epoch || _disposed) throw StateError('Vaultが切り替わりました。');
      // 読取の上限で一部しか読めなかったときは、記録が届いていないと言い切れない。
      if (fresh.limitReached) {
        throw StateError(
          'Mac miniがこの依頼を受け付けていないかを確かめられないため（読取の上限）、破棄できません。',
        );
      }
      if (fresh.files.containsKey('90_system/intake/$requestId.json') ||
          fresh.files.containsKey(
            '90_system/intake-errors/${digest('Input/$requestId.md')}.json',
          )) {
        throw StateError('Mac miniにこの依頼が届いています。破棄せずに、読み直して「反映待ち」を確かめてください。');
      }
      await _discard(CaptureService(access, target), operation);
    } finally {
      await _settle();
    }
  }

  /// 依頼のファイルがないと確かめられた操作[operation]を破棄する。破棄した操作IDは使い回さない（同じ内容の次の依頼は、新しい操作IDで
  /// 送る）。
  Future<void> _discard(CaptureService service, String operation) async {
    await service.discard(operation);
    _reviewOperations.removeWhere((_, value) => value == operation);
  }

  /// 保存できたか確かめていない操作のうち、本人が送ったもの。残っている間は、新しい依頼を重ねない。
  ///
  /// アプリが自動で送る「好みをそろえる」依頼は数えない（本人の操作とは関わらず、アプリが自分で確かめ直す）。「反映待ち」には、
  /// どちらも出す（[pending]）。
  List<CaptureResult> get unconfirmed => [
    for (final p in pending)
      if (!preferenceRequest(p)) p,
  ];

  /// [request]が、アプリが自動で送った、好みや今日やることをほかの端末とそろえる依頼か（そろえている間は、破棄しても、あとで送り直す）。
  bool preferenceRequest(CaptureResult request) {
    if (request.automatic) return true;
    // 前の版のアプリが送った依頼には印がないので、送っている途中のものとして設定に残した操作IDで見分ける。
    final identity = location?.identity;
    return identity != null &&
        preferenceGroups.any(
          (g) => _preferenceOperation(identity, g)?.id == request.operationId,
        );
  }

  /// ファイルを選んでメモに添えられるか（端末と本体の両方が対応し、架空サンプルでない）。
  bool get attachmentsAvailable =>
      access.attachmentsSupported &&
      location != null &&
      location!.handle != 'sample' &&
      (repository?.intakeFeatures.attachments ?? false);

  /// メモに添えるファイルを選ぶ（端末の選択画面）。名前は本体の規則で整える。選ばなければnull。
  Future<PickedAttachment?> pickAttachment() async {
    final picked = await access.pickAttachment();
    if (picked == null) return null;
    final max =
        repository?.intakeFeatures.attachmentLimits?.nameMaxBytes ??
        fileNameMaxBytes;
    return PickedAttachment(
      picked.token,
      sanitizeFileName(picked.name, maxBytes: max),
      picked.bytes,
    );
  }

  /// メモに添えたファイル（Vaultの05_files）を、端末の既定のアプリで開く。
  Future<void> openVaultFile(HubFile file) async {
    if (location == null || !access.attachmentsSupported) {
      throw StateError('この端末ではファイルを開けません。');
    }
    if (!attachmentPathPattern.hasMatch(file.path)) {
      throw StateError('ファイルの場所を確かめられません。');
    }
    // 開くとプログラムとして動く種類のファイルは開かない（Vaultに書ける誰かが置いたものを実行しないため）。
    if (launchableFileName(file.name) ||
        launchableFileName(file.path.split('/').last)) {
      throw StateError(attachmentFailureMessages['file_launchable']!);
    }
    try {
      await access.openVaultFile(location!, file.path);
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError('ファイルを開けません。Vaultを読めるか（保存先と権限）を確かめてください。');
    }
  }

  /// 添えた画像をアプリの中で表示できるか（ファイルを開ける端末で、架空サンプルでない）。
  bool get imagesAvailable =>
      access.attachmentsSupported &&
      location != null &&
      location!.handle != 'sample';

  /// メモに添えた画像（Vaultの05_files）を、表示のためにメモリへ読む。
  Future<Uint8List> readVaultImage(HubFile file, {required int maxBytes}) {
    final location = this.location;
    if (location == null || !imagesAvailable) {
      throw StateError('この端末では画像を表示できません。');
    }
    if (!attachmentPathPattern.hasMatch(file.path)) {
      throw StateError('ファイルの場所を確かめられません。');
    }
    return _readImage(
      () => access.readVaultFile(location, file.path, maxBytes: maxBytes),
      '画像を読めません。Vaultを読めるか（保存先と権限）を確かめてください。',
    );
  }

  /// 添える前に選んだ画像を、表示のためにメモリへ読む。
  Future<Uint8List> readPickedImage(
    PickedAttachment file, {
    required int maxBytes,
  }) => _readImage(
    () => access.readPickedAttachment(file, maxBytes: maxBytes),
    '選んだ画像を読めません。',
  );

  Future<Uint8List> _readImage(
    Future<Uint8List> Function() read,
    String failure,
  ) async {
    try {
      return await read();
    } on StateError {
      rethrow;
    } catch (_) {
      throw StateError(failure);
    }
  }

  /// [body]の間に本人の操作で保存した依頼を、保存した順に[into]へ入れる。途中で失敗しても、保存できた分は入る。
  /// 保存を確かめられていない依頼と、好みをそろえるために自動で送る依頼は入れない。
  Future<T> collectSaved<T>(
    List<CaptureResult> into,
    Future<T> Function() body,
  ) async {
    _collecting.add(into);
    try {
      return await body();
    } finally {
      _collecting.removeWhere((list) => identical(list, into));
    }
  }

  /// 本人の操作で保存した[result]を、[collectSaved]で待っているところへ1回だけ渡す。
  CaptureResult _collect(CaptureResult result) {
    if (!result.saved) return result;
    for (final into in _collecting) {
      if (into.every((r) => r.requestId != result.requestId)) into.add(result);
    }
    return result;
  }

  /// 最新のVaultを読み直して確認し、同じ確認内容には同じ操作IDを使って依頼を保存する。
  Future<CaptureResult> _confirmedRequest(
    String Function(HubRepository parsed) keyFor,
    Future<CaptureResult> Function(
      CaptureService service,
      HubRepository parsed,
      String operation,
    )
    save,
  ) async {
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
      final key = '${target.identity}/${keyFor(parsed)}';
      if (unconfirmed.isNotEmpty) {
        throw StateError('保存できたか確かめていない操作があります。「反映待ち」で確かめてから依頼してください。');
      }
      final operation = _reviewOperations.putIfAbsent(
        key,
        () => const Uuid().v4(),
      );
      final result = await save(
        CaptureService(access, target, protectItems: workSwitching),
        parsed,
        operation,
      );
      if (result.saved) _reviewOperations.remove(key);
      return _collect(result);
    } finally {
      await _settle();
    }
  }
}
