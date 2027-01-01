part of '../capture_dialog.dart';

/// Inputへの保存と、保存結果が不明なときの「同じ操作を確認」。
extension _CaptureSubmit on _CaptureDialogState {
  /// 保存する項目のキー。書いている間に作業要約が届いて項目のキーが変わっていれば、同じ欄・同じ本文の今の項目のキーにする
  /// （見つからなければ開いたときのキーを送り、本体に任せる）。
  String? get _aboutKey {
    final about = widget.about;
    if (about == null) return null;
    final items =
        widget.controller.repository?.itemsOf(about.scope) ??
        const <NowItemRef>[];
    if (items.any((i) => i.key == about.item.key)) return about.item.key;
    return items
            .where(
              (i) =>
                  !i.resolved &&
                  i.section == about.item.section &&
                  i.text == about.item.text,
            )
            .firstOrNull
            ?.key ??
        about.item.key;
  }

  /// 保存した（か、同じ操作を確かめた）結果を受ける。[draft]は、送ったもの。残らず保存できていれば、閉じる。
  Future<void> _settled(CaptureResult r, WritingDraft draft) async {
    if (r.saved) {
      _sent.add((result: r, draft: draft));
      return _finish();
    }
    await _persist();
    if (mounted) _tell(() => result = r);
  }

  /// 中身を書かなかったひな形の見出しを除いた本文（文字数は取り除いた後の本文で数える）。見出しだけなら理由を示してnull。
  String? _strippedBody() {
    final body = stripEmptyTemplateHeadings(
      text.text,
      templateHeadings(_templates),
    );
    if (body.trim().isEmpty && text.text.trim().isNotEmpty) {
      _tell(() => error = 'ひな形の見出しだけで、中身がありません。見出しの下に書いてから保存してください。');
      return null;
    }
    return body;
  }

  bool _bodyAndDateValid(String body) {
    if (body.trim().isEmpty || body.length > 8000) {
      _tell(() => error = '本文は1〜8000文字で入力してください。');
      return false;
    }
    // 日をまたいで開いていたなどで選べない日付になったときは、保存の前に選び直してもらう。
    if (_canBackdate &&
        happenedOn != null &&
        !validHappenedOn(happenedOn, maxDays: _maxBackdateDays)) {
      _tell(() => error = '「いつのこと」の日付は、昨日から$_maxBackdateDays日前までで選び直してください。');
      return false;
    }
    return true;
  }

  /// 秘密情報らしい文字列を確かめた本文（伏せ字にしたもの、またはそのまま）。戻って直すならnull。
  Future<String?> _withoutSecrets(String body) async {
    final checked = await checkSecretsBeforeSave(
      context,
      body,
      secrets: widget.controller.repository?.secretPolicy,
    );
    if (checked == null || !mounted) return null;
    if (checked != body && checked.length > 8000) {
      _tell(() => error = '伏せ字にすると8000文字を超えます。本文を短くしてください。');
      return null;
    }
    return checked;
  }

  /// 分けて送る前の本文の確かめ（ふつうのメモの保存と同じ）。
  Future<String?> _checkedMemoBody() async {
    final body = _strippedBody();
    return body == null || !_bodyAndDateValid(body)
        ? null
        : await _withoutSecrets(body);
  }

  Future<void> submit() async {
    var body = _strippedBody();
    if (body == null) return;
    final file = attachment;
    if (file != null && (!_canAttach || kind != 'memo' || !reference)) {
      _tell(
        () => error = 'ファイルを添えられなくなりました（本体か保存先が変わりました）。ファイルを外してから保存してください。',
      );
      return;
    }
    // ファイルだけを添えたときは、ファイル名を本文にする。
    if (body.trim().isEmpty && file != null) body = file.name;
    if (!_bodyAndDateValid(body)) return;
    final title = _canReference && reference ? _referenceTitleValue : null;
    if (title != null && !validReferenceTitle(title, max: _referenceTitleMax)) {
      _tell(() => error = '資料の名前は1行・$_referenceTitleMax文字以内で書いてください。');
      return;
    }
    if (title != null &&
        (widget.controller.repository?.secretInReferenceTitle(title) ??
            false)) {
      _tell(() => error = referenceTitleSecretMessage);
      return;
    }
    final checked = await _withoutSecrets(body);
    if (checked == null) return;
    // 保存する本文（空の見出しを除き、選んだ場合は伏せ字にしたもの）を画面にも示す。
    if (checked != text.text) text.text = checked;
    _update(() {
      busy = true;
      locked = true;
      error = null;
      _info = null;
    });
    // 保存中に終了されても同じ操作の確認へ戻れるよう、先に操作IDを書きかけへ残す。
    _debounce?.cancel();
    await _persist();
    final sent = _plain(_writing());
    // 前の依頼の取り消しや、自動の読み込みと重なったら、終わるのを待ってから保存する。
    await widget.controller.whenIdle();
    try {
      final r = await widget.controller.save(
        CaptureDraft(
          operationId: operation,
          text: text.text,
          kind: kind,
          project: project,
          gitDraftId: widget.draft?.id,
          gitDraftHash: widget.draft?.hash,
          meta:
              widget.answer?.meta ??
              (widget.research == null
                  ? null
                  : researchMemoMeta(widget.research!)),
          happenedOn: _canBackdate ? happenedOn : null,
          maxBackdateDays: _maxBackdateDays,
          continues: widget.continues?.sourceId,
          aboutItem: _aboutKey,
          research: _researchFieldFor(text.text),
          reference: _canReference && reference,
          referenceTitle: title,
          referenceTitleMax: _referenceTitleMax,
          attachment: file,
          attachmentMaxBytes: _attachmentLimits.maxBytes,
          fileNameMaxBytes: _attachmentLimits.nameMaxBytes,
          replaces: widget.refused?.requestId,
          // 前の依頼に添えたファイルは、片付けると一緒に消える。選び直していなければ、前の依頼を残す。
          leavesReplaced: widget.refused?.fileName != null && file == null,
        ),
      );
      await _settled(r, sent);
    } catch (e) {
      // 保存の記録（journal）を作る前に止まった場合（ファイルを写せなかった・形式の誤りなど）は、直して送り直せるようにする。
      // 写しかけのファイルと重ならないよう、次の保存は別の操作IDにする。記録後に結果が不明になった場合は、同じ操作IDで確認する。
      final state = await widget.controller.operationState(operation);
      if (mounted) {
        _tell(() {
          error = HubController.message(e);
          if (state == null) {
            locked = false;
            operation = const Uuid().v4();
          }
        });
        if (state == null) await _release();
      }
    } finally {
      if (mounted) {
        _update(() => busy = false);
      }
    }
  }

  /// 操作に結び付かない形にした書きかけ（送った後に取り消した文を、書きかけへ戻すためのもの）。
  WritingDraft _plain(WritingDraft draft) => WritingDraft(
    text: draft.text,
    kind: draft.kind,
    project: draft.project,
    gitDraftHash: draft.gitDraftHash,
    happenedOn: draft.happenedOn,
    reference: draft.reference,
    referenceTitle: draft.referenceTitle,
    attachmentName: draft.attachmentName,
    noResearch: draft.noResearch,
    updatedAt: draft.updatedAt,
  );

  Future<void> confirmSame() async {
    _update(() => busy = true);
    try {
      final r = await widget.controller.confirm(operation);
      if (r.saved && _rest != null) {
        _sent.add((result: r, draft: _plain(_writing())));
        await _resumeRest();
        return;
      }
      _confirmedOnce = true;
      await _settled(r, _plain(_writing()));
    } catch (e) {
      // 「反映待ち」で破棄した操作は、確かめる相手がない。書いた内容を残したまま、保存し直せるようにする。
      final state = await widget.controller.operationState(operation);
      if (state == null) await _unlock();
      if (mounted) {
        _tell(() => error = HubController.message(e));
      }
    } finally {
      if (mounted) {
        _update(() => busy = false);
      }
    }
  }

  /// 保存できていない操作を破棄し、書いた内容を残したまま、新しい操作として送り直せるようにする。
  Future<void> discardUnsaved() async {
    _update(() => busy = true);
    try {
      await widget.controller.discardPending(operation);
      await _unlock();
    } catch (e) {
      if (mounted) {
        _tell(() => error = HubController.message(e));
      }
    } finally {
      if (mounted) {
        _update(() => busy = false);
      }
    }
  }

  /// 破棄した操作から離れる（新しい操作IDにして、保存できる状態へ戻す）。
  Future<void> _unlock() async {
    if (!mounted) return;
    _update(() {
      // 分けて保存している途中だった話は、まだ保存していない残りと一緒に入力欄へ戻す。
      if (_rest != null) {
        text.text = _CaptureSplit._joinRest(text.text, _rest);
        project = null;
        _info = _CaptureSplit._chooseAgain;
      }
      _rest = null;
      // 書きかけを残さない設定で戻した操作には、書いた内容がない（残っているのは、種類とプロジェクトだけ）。初めの文が
      // あれば、本文だけでなく、日付・資料の名前・プロジェクトも初めの値に戻し、そう示す。
      if (text.text.isEmpty) {
        if (_seedText.isNotEmpty) _initial();
        _restoredAt = null;
        _info = _notKept;
      }
      operation = const Uuid().v4();
      locked = _leftUnsure = false;
      result = null;
      error = null;
      _confirmedOnce = false;
    });
    await _release();
  }
}
