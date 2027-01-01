part of '../capture_dialog.dart';

/// 書いている途中のメモを、話ごとに分けて送る。分けた話は、それぞれ独立したメモとして1件ずつ保存する
/// （保存したメモを後から分ける`memo-split`とは違い、元のメモは作らない。どの本体でも使える）。
extension _CaptureSplit on _CaptureDialogState {
  /// 分けて送れるのは、ふつうのメモだけ（続き・答え・下書き・項目についてのメモ・資料は、1件であることに意味がある）。
  /// 受け付けられなかったメモの書き直しも、1件で送る。書き直した方を保存できたら前の依頼を消すので、
  /// 分けて送る途中で止まると、まだ保存していない話が、前の依頼と一緒に消えてしまう。
  bool get _canSplit =>
      !locked &&
      kind == 'memo' &&
      !reference &&
      attachment == null &&
      widget.draft == null &&
      widget.answer == null &&
      widget.continues == null &&
      widget.research == null &&
      widget.about == null &&
      widget.refused == null;

  Widget _splitButton() => ListenableBuilder(
    listenable: text,
    builder: (context, _) => !_canSplit || memoBlocks(text.text).length < 2
        ? const SizedBox.shrink()
        : Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('memo-split-send'),
              onPressed: busy ? null : splitAndSubmit,
              icon: const Icon(Icons.call_split, size: 18),
              label: const Text('話ごとに分けて送る'),
            ),
          ),
  );

  static String _joinRest(String text, String? rest) =>
      rest == null ? text : '$text\n\n$rest';

  Future<void> splitAndSubmit() async {
    final body = await _checkedMemoBody();
    if (body == null || !mounted) return;
    if (body != text.text) text.text = body;
    final repo = widget.controller.repository;
    // 書いている間に統合されたプロジェクトは、統合先を選んでおく。
    final target = project == null ? null : repo?.resolveProject(project!);
    final parts = await showDialog<List<MemoSplitPart>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => MemoSplitDialog(
        compose: true,
        composeNote: _splitResearchNote,
        text: body,
        projects: [
          for (final p in repo?.projects.values ?? const <HubProject>[])
            if (!p.merged) p,
        ],
        project: repo?.projects.containsKey(target) ?? false ? target : null,
        max: repo?.intakeFeatures.memoSplitPartsMax ?? _composePartsMax,
        secrets: repo?.secretPolicy,
      ),
    );
    if (parts == null || !mounted) return;
    final texts = [for (final p in parts) body.substring(p.start, p.end)];
    _debounce?.cancel();
    CaptureResult? last;
    try {
      for (final (i, p) in parts.indexed) {
        // 保存を試みる話と、まだ保存していない残りを書きかけへ残してから、1件ずつ保存する。
        // 途中で止まっても、保存できた話を二重に送らず、残りを失わない。
        _update(() {
          if (i > 0) operation = const Uuid().v4();
          text.text = texts[i];
          project = p.project;
          _rest = i + 1 < texts.length
              ? texts.sublist(i + 1).join('\n\n')
              : null;
          busy = true;
          locked = true;
          error = null;
          _info = null;
        });
        await _persist();
        last = await widget.controller.save(
          CaptureDraft(
            operationId: operation,
            text: texts[i],
            kind: 'memo',
            project: p.project,
            happenedOn: _canBackdate ? happenedOn : null,
            maxBackdateDays: _maxBackdateDays,
            research: _researchFieldFor(texts[i]),
          ),
        );
        if (!mounted) return;
        if (!last.saved) break;
        _splitSaved++;
      }
      if (last!.saved) await _finish(last);
      if (!mounted) return;
      _tell(() {
        result = last;
        if (!last!.saved) return;
        text.text = body;
        _agendaPeople = repo?.agendaPeopleIn(body) ?? const [];
      });
    } catch (e) {
      final state = await widget.controller.operationState(operation);
      if (!mounted) return;
      // 保存の記録を作る前に止まった話は、残りと一緒に入力欄へ戻す。記録後に不明になった話は、同じ操作IDで確認する。
      if (state == null) await _unlock();
      if (!mounted) return;
      _tell(() {
        error = HubController.message(e);
        if (_splitSaved > 0) {
          _info = '$_splitSaved件のメモは保存しました。残りの話は入力欄にあります。行き先は選び直してください。';
        }
      });
    } finally {
      if (mounted) _update(() => busy = false);
    }
  }

  static const _composePartsMax = 6;

  static const _chooseAgain = 'まだ保存していない話を、入力欄に戻しました。プロジェクトは選び直してください。';

  /// 保存を試みた話を離れて、まだ保存していない残りの話を書ける状態へ戻す。
  /// [saved]は、試みた話の保存を確かめられたか（確かめられなかった話は「反映待ち」に残る）。
  Future<void> _resumeRest({bool saved = true}) async {
    final rest = _rest;
    if (rest == null || !mounted) return;
    _update(() {
      if (saved) _splitSaved++;
      _rest = null;
      text.text = rest;
      project = null;
      _formGeneration++;
    });
    await _unlock();
    if (!mounted) return;
    _tell(() {
      _restoredAt = null;
      _info = saved
          ? '保存を確かめました。$_chooseAgain'
          : '保存を確かめられなかった話は「反映待ち」で確かめられます。$_chooseAgain';
    });
  }
}
