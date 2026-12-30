part of '../controller.dart';

/// メモ・作業要約の保存、訂正、保存の確認、メモに添えるファイル、
/// 確かめた記録に結び付けた依頼の保存（[_confirmedRequest]。ほかの依頼の拡張から使う）。
extension HubControllerCapture on HubController {
  Future<CaptureResult> save(CaptureDraft draft) async {
    if (location == null ||
        repository == null ||
        loading ||
        error != null ||
        captureWarning != null ||
        saving) {
      throw StateError('保存先と確認情報を先に確認してください。');
    }
    if (draft.continues != null && !repository!.intakeFeatures.continues) {
      throw StateError('Mac miniの本体が「続き」に対応していません。本体を更新してください。');
    }
    if (draft.aboutItem != null && !repository!.intakeFeatures.aboutItem) {
      throw StateError('Mac miniの本体が「項目についてのメモ」に対応していません。本体を更新してください。');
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
      saving = false;
      await reload();
      _changed();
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
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError('保存先と確認情報を先に確認してください。');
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
      saving = false;
      if (!_disposed) await reload();
      _changed();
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
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError('保存先と確認情報を先に確認してください。');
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
      final service = CaptureService(access, target);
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
        await service.dropRewrite(operationId);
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
      await service.journalRequests();
      if (service.unfinishedRewrites.entries.any(
        (e) =>
            e.key == before || (e.value == requestId && e.key != operationId),
      )) {
        throw StateError('前の編集の保存がまだ終わっていません。少し待ってから、もう一度「保存」を押してください。');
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
        await service.dropRewrite(operationId);
        if (e is RequestTakenError) rethrow;
        throw RewriteDropped('${HubController.message(e)}書いた文はこのまま残っています。');
      }
      _tracked.remove(requestId);
      _reviewOperations.removeWhere((_, value) => value == before);
      _track(result);
      return _collect(result);
    } finally {
      saving = false;
      if (!_disposed) await reload();
      _changed();
    }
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

  /// 前の依頼の取り下げまで済んでいない書き直し（保存確認待ちから確かめた・途中でアプリが止まった）の続きを行う。
  /// 前の依頼が先に受け取られていたら、書いた文を失わないよう両方を残す。
  /// 失敗しても読み込みは止めず、次の読み込みでもう一度試す。
  Future<void> _resumeRewrites(
    CaptureService service,
    VaultLocation target,
    bool Function() still,
  ) async {
    final repo = repository;
    if (service.unfinishedRewrites.isEmpty ||
        saving ||
        _rewriteHolds > 0 ||
        repo == null) {
      return;
    }
    // 続きを行う間は、ほかの保存や取り下げを始めさせない。
    saving = true;
    _changed();
    var changed = false;
    try {
      for (final e in {...service.unfinishedRewrites}.entries) {
        if (!still() || _rewriteHolds > 0) break;
        try {
          final old = repo.intake.where((s) => s.id == e.value).firstOrNull;
          // 一覧にないだけでは、消えたのか読めなかったのか分からない。ないと確かめられたときだけやめる。
          final gone = old == null
              ? await access.readRequest(target, e.value) == null
              : old.state != 'waiting' || repo.inputOfRequest(e.value) != null;
          if (gone) {
            await service.finishRewrite(e.key);
            continue;
          }
          // 書き直した依頼が残っていると確かめてから、前の依頼を消す。
          if (old == null || !(await service.confirm(e.key)).saved) continue;
          if (!still() || _rewriteHolds > 0) break;
          changed = true;
          await service.retireOriginal(e.key, e.value);
        } on RequestTakenError {
          await service.finishRewrite(e.key).catchError((Object _) {});
        } catch (_) {
          // 次の読み込みでもう一度試す。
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
        _unconfirmedActions.removeWhere((_, v) => v.operationId == operation);
      }
      return _collect(result);
    } finally {
      saving = false;
      await reload();
      _changed();
    }
  }

  /// 保存を確かめられない操作を破棄する。Inputに依頼のファイルがないと確かめられたとき（[CaptureResult.missing]）だけ。
  /// 破棄すると保存確認待ちから外れ、ほかの保存を再開できる。同じ内容は、新しい操作として送り直す。
  /// 変えるのはこの端末の記録だけで、Vaultのファイルには触れない。
  Future<void> discardPending(String operation) async {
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
      await CaptureService(access, target).discard(operation);
      // 破棄した操作IDは使い回さない（同じ内容の次の依頼は、新しい操作IDで送る）。
      _reviewOperations.removeWhere((_, value) => value == operation);
      _restoreUnconfirmedAction(operation);
    } finally {
      saving = false;
      if (!_disposed) await reload();
      _changed();
    }
  }

  /// 保存できたか確かめていない操作のうち、本人が送ったもの。残っている間は、新しい依頼を重ねない。
  ///
  /// アプリが自動で送る「好みをそろえる」依頼は数えない（本人の操作とは関わらず、アプリが自分で確かめ直す）。「反映待ち」には、
  /// どちらも出す（[pending]）。
  List<CaptureResult> get unconfirmed => [
    for (final p in pending)
      if (!preferenceRequest(p)) p,
  ];

  /// [request]が、アプリが自動で送った、好みや今日の3つをほかの端末とそろえる依頼か（そろえている間は、破棄しても、あとで送り直す）。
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
    final target = location, epoch = _epoch;
    if (target == null ||
        repository == null ||
        loading ||
        saving ||
        error != null ||
        captureWarning != null) {
      throw StateError('保存先と確認情報を先に確認してください。');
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
        CaptureService(access, target),
        parsed,
        operation,
      );
      if (result.saved) _reviewOperations.remove(key);
      return _collect(result);
    } finally {
      saving = false;
      if (!_disposed) await reload();
      _changed();
    }
  }
}
