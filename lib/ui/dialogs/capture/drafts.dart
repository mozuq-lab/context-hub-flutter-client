part of '../capture_dialog.dart';

/// 書きかけの復元・保存・破棄（端末内のみ）。入力の監視に渡す`_schedulePersist`・`_persistNow`は、外せるよう状態クラスに置く。
extension _CaptureDrafts on _CaptureDialogState {
  /// 前回の書きかけを戻す。保存済みの操作の書きかけは消し、保存結果が不明なものは確認へ戻す。
  Future<void> _restore() async {
    final key = _draftKey;
    try {
      _templates = await widget.controller.templates.list();
      _showRelated = await _drafts.relatedEnabled();
      if (key == null) return;
      _keepDrafts = await _drafts.enabled();
      final stored = await _drafts.read(key);
      if (stored == null) return;
      final draft = widget.draft;
      final projects = widget.controller.repository?.projects ?? const {};
      if ((draft != null && stored.gitDraftHash != draft.hash) ||
          (draft != null && stored.project != draft.projectId)) {
        // 下書きが作り直された場合、古い本文は戻さない。
        await _drafts.remove(key);
        return;
      }
      final op = stored.operationId;
      final state = op == null
          ? null
          : await widget.controller.operationState(op);
      // 話ごとに分けて保存している途中で閉じたときは、保存できた話を除いた残りを戻す。
      final rest = state == 'saved' ? stored.rest : null;
      if (state == 'saved' && rest == null) {
        if (_rewritten(op!) case final sent? when mounted) {
          // 送ったものを、そのまま見せる。
          text.text = stored.text;
          kind = stored.kind;
          project = projects.containsKey(stored.project)
              ? stored.project
              : null;
          happenedOn = stored.happenedOn;
          reference = stored.reference;
          referenceTitle.text = stored.referenceTitle ?? '';
          _lostDate = _lostAttachment = null;
          operation = op;
          locked = _sentBefore = true;
          result = sent;
          await _finish(sent);
          return;
        }
        await _drafts.remove(key);
        return;
      }
      // 書きかけを残さない設定では、操作IDだけが残っている。その操作を破棄した後は、戻す文がないので、初めの文から書く。
      if (state == null && op != null && stored.text.isEmpty) {
        await _drafts.remove(key);
        _lostWords = _seedText.isNotEmpty;
        return;
      }
      if (!mounted || text.text != _seedText) return;
      text.text =
          rest ??
          (state == null
              ? _CaptureSplit._joinRest(stored.text, stored.rest)
              : stored.text);
      kind =
          widget.answer != null ||
              widget.research != null ||
              widget.about != null
          ? 'memo'
          : stored.kind;
      project = widget.about != null
          ? widget.about!.project
          : draft != null
          ? draft.projectId
          : stored.project != null && projects.containsKey(stored.project)
          ? stored.project
          : null;
      _lostProject = stored.project != null && project == null;
      // 日付が古くなって選べなくなった書きかけは、今日のことに戻し、そう示す。
      happenedOn =
          _canBackdate &&
              validHappenedOn(stored.happenedOn, maxDays: _maxBackdateDays)
          ? stored.happenedOn
          : null;
      if (_canBackdate && happenedOn == null) _lostDate ??= stored.happenedOn;
      reference = _canReference && stored.reference;
      referenceTitle.text = reference ? stored.referenceTitle ?? '' : '';
      // ファイルは戻せないため、選び直してもらう（保存を試みた操作を確かめている間は、案内を出さない）。
      _lostAttachment = reference ? stored.attachmentName : null;
      // 残りの話には、保存を試みた話とは別の行き先を選んでいたかもしれないので、選び直してもらう。
      if (rest != null || (state == null && stored.rest != null)) {
        project = null;
        _info = _CaptureSplit._chooseAgain;
      }
      _restoredAt = stored.updatedAt;
      if (op != null && state != null && rest == null) {
        _rest = stored.rest;
        // 保存を試みた操作は、同じ操作IDで確認だけを行う（再送しない）。
        operation = op;
        locked = true;
        result = CaptureResult(op, '', 'uncertain');
      }
    } catch (_) {
      // 書きかけを戻せなくても入力は始められる。
    } finally {
      if (mounted) _update(() => _ready = true);
    }
  }

  /// 書きかけを残さない設定で、書いた内容が端末に残っていないことの知らせ。
  String get _notKept => widget.refused != null
      ? '直した内容は、この端末に残っていません。前の依頼の内容に戻しました。'
      : _seedText.isNotEmpty
      ? '直した内容は、この端末に残っていません。初めの下書きに戻しました。'
      : '書いた内容は、この端末に残っていません。';

  /// 書き直すメモの値のうち、いまは引き継げないもの（本体が対応していない・プロジェクトがなくなった）。
  List<String> get _notCarried {
    final refused = widget.refused, repo = widget.controller.repository;
    if (refused == null || repo == null) return const [];
    final kept = refused.project == null
        ? null
        : repo.projects[repo.resolveProject(refused.project!)];
    return [
      if (project == null &&
          (_lostProject ||
              refused.project != null && (kept == null || kept.merged)))
        'プロジェクト',
      if (refused.happenedOn case final day? when !_canBackdate) '日付（$day）',
      if (refused.reference && !_canReference)
        refused.referenceTitle == null
            ? '資料の印'
            : '資料の印と名前（${refused.referenceTitle}）',
      if (refused.fileName case final name? when !_canAttach) 'ファイル（$name）',
    ];
  }

  /// もう書き直して送ってあるメモに、前の依頼に添えていたファイルを付けていないか（付けていなければ、前の依頼は片付けない）。
  bool get _keepsRefused =>
      widget.refused?.fileName != null &&
      widget.controller.repository?.sentWithFile(result!.requestId) != true;

  /// 受け付けられなかったメモを、[op]の操作で、もう書き直して送ってあれば、その結果（閉じる前にアプリが終わった・別の画面で
  /// 保存を確かめた）。送った後に取り消していれば、送っていないものとして扱う。
  CaptureResult? _rewritten(String op) {
    if (widget.refused == null) return null;
    final c = widget.controller,
        id = c.ownRequests.entries.where((e) => e.value == op).firstOrNull?.key;
    return c.repository?.intake.any((s) => s.id == id) ?? false
        ? CaptureResult(op, id!, 'saved')
        : null;
  }

  /// 書きかけを残さない設定では、保存を試みた操作IDだけを残す（本文は[DraftStore]が外す）。
  Future<void> _persist() async {
    final key = _draftKey;
    if (key == null || !_ready || _finished) return;
    if (!_keepDrafts && !locked) return;
    await _drafts.write(
      key,
      WritingDraft(
        text: _storable(text.text)!,
        kind: kind,
        project: project,
        gitDraftHash: widget.draft?.hash,
        operationId: locked ? operation : null,
        rest: locked ? _storable(_rest) : null,
        happenedOn: happenedOn,
        reference: reference,
        referenceTitle: reference ? _referenceTitleValue : null,
        attachmentName: reference ? attachment?.name ?? _lostAttachment : null,
        updatedAt: DateTime.now(),
      ),
    );
  }

  /// 端末に残せる長さまで（超えた分は残さない）。
  static String? _storable(String? value) =>
      value != null && value.length > DraftStore.maxChars
      ? value.substring(0, DraftStore.maxChars)
      : value;

  /// 残らず保存できた。書き直しの書きかけは、前の依頼を片付けるときに消す。
  Future<void> _finish(CaptureResult saved) async {
    _finished = true;
    _debounce?.cancel();
    widget.onSaved?.call(saved);
    final key = _draftKey;
    if (key != null && widget.refused == null) await _drafts.remove(key);
  }

  /// 操作から離れた書きかけを残し直す（次に開いたときに、離れた操作の確認へ戻さない）。残さない設定では消す。
  Future<void> _release() async {
    final key = _draftKey;
    if (key == null || _finished) return;
    if (_keepDrafts) {
      await _persist();
    } else {
      await _drafts.remove(key);
    }
  }

  /// 戻した書きかけを捨て、最初の状態から書き直す。
  Future<void> _discard() async {
    final key = _draftKey;
    _debounce?.cancel();
    if (key != null) await _drafts.remove(key);
    if (!mounted) return;
    _update(() {
      _initial();
      operation = const Uuid().v4();
      _rest = null;
      _splitSaved = 0;
      _info = null;
      locked = false;
      result = null;
      error = null;
      _restoredAt = null;
      _confirmedOnce = false;
      _formGeneration++;
    });
    // 最初の状態へ戻した本文の変更で予約された保存を取り消す（破棄した直後に、最初の本文が書きかけとして残らないように）。
    _debounce?.cancel();
    _debounce = null;
  }

  Future<void> _setKeepDrafts(bool value) async {
    _update(() => _keepDrafts = value);
    await _drafts.setEnabled(value);
    if (value) await _persist();
  }
}
