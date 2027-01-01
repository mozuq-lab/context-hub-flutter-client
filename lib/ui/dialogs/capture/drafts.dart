part of '../capture_dialog.dart';

/// 書きかけの復元・保存・破棄（端末内のみ）。入力の監視に渡す`_schedulePersist`・`_persistNow`は、外せるよう状態クラスに置く。
extension _CaptureDrafts on _CaptureDialogState {
  /// 前回の書きかけを戻す。保存済みの操作の書きかけは消し、保存結果が不明なものは確認へ戻す。
  Future<void> _restore() async {
    final key = _draftKey;
    // 送った後に取り消した文のうち、端末のファイルに残していないもの。
    var held = const <WritingDraft>[];
    LeftLines? taken;
    try {
      _templates = await widget.controller.templates.list();
      _showRelated = await _drafts.relatedEnabled();
      if (key == null) return;
      _keepDrafts = await _drafts.enabled();
      held = takeWriting(widget.controller, key);
      var words = await _pickStored(key);
      // 書きかけの前に足す。保存を確かめていない書きかけは、先に片付けてもらう。つなぐと長すぎるものも、1つずつ出す。
      final later = [...held];
      while (later.isNotEmpty && words?.operationId == null) {
        final both = words == null ? later.last : addWriting(later.last, words);
        if (both == null) break;
        words = both;
        later.removeLast();
      }
      if (later.isNotEmpty) _another = true;
      // 前に「やること」として送って、まだ足せていない行。
      final left = widget.ways
              ? await widget.controller.leftLines(writing: true)
              : null,
          lines = left?.lines.texts ?? const <String>[],
          fresh = words == null;
      _unsureLines = left?.unsure ?? const [];
      if (lines.isNotEmpty) {
        final both = _withLines(words, left!.lines);
        if (both == null) {
          _heldLines = lines.length;
        } else {
          words = both;
          taken = left;
        }
      }
      if (words != null && mounted && text.text == _seedText) {
        await _fill(words);
        _leftLines = fresh;
        held = later;
      } else {
        taken = null;
      }
    } catch (_) {
      // 書きかけを戻せなくても入力は始められる。
    } finally {
      for (final draft in held) {
        keepWriting(widget.controller, _vault, key!, draft);
      }
      if (mounted) {
        _update(() {
          _ready = true;
          _asLeft = text.text;
          _small = text.text.length > _longFrom;
        });
        if (!locked && (onDesktop || _seedText.isEmpty)) {
          _textFocus.requestFocus();
        }
      }
    }
    if (taken != null && mounted) await _moved(taken);
  }

  /// 書きかけ[words]の前に、まだ足せていない行[lines]を入れたもの。メモや、選んだものの違う行とは混ぜず、nullを返す。
  static WritingDraft? _withLines(WritingDraft? words, ActionDraft lines) {
    if (words == null) return WritingDraft.lines(lines);
    String choices(ActionDraft of) => jsonEncode([
      of.projectId,
      of.effort,
      of.contexts,
      of.due,
      of.repeat?.toJson(),
      of.firmness,
      of.question,
    ]);
    if (words.operationId != null ||
        words.way != 'action' ||
        choices(words.lines) != choices(lines)) {
      return null;
    }
    return words.withText({...lines.texts, ...words.lines.texts}.join('\n'));
  }

  /// 端末に残っている書きかけのうち、先に出すもの（ほかにもあれば[_another]）。
  ///
  /// 前の書きかけを読めないときは、別の鍵に残していく。後で読めて両方あれば、保存を確かめていないものから、なければ新しいものから出す。
  Future<WritingDraft?> _pickStored(String key) async {
    final first = await _storedDraft(key),
        side = await _storedDraft(DraftStore.sideKey(key));
    _unread = _drafts.unreadable;
    _aside = _unread || first?.operationId == null && side != null;
    _another = first != null && side != null;
    return _aside ? side : first;
  }

  /// はじめからこの長さを超える文が入っていれば、小さめの文字で出す。
  static const _longFrom = 160;

  /// 端末に残っている書きかけ（もう使えないものは、ここで消してnull）。
  Future<WritingDraft?> _storedDraft(String key) async {
    final stored = await _drafts.read(key), draft = widget.draft;
    if (stored == null) return null;
    if ((draft != null && stored.gitDraftHash != draft.hash) ||
        (draft != null && stored.project != draft.projectId)) {
      // 下書きが作り直された場合、古い本文は戻さない。
      await _drafts.remove(key);
      return null;
    }
    final op = stored.operationId;
    if (op == null) return stored;
    final state = await widget.controller.operationState(op);
    // 話ごとに分けて保存している途中で閉じたときは、保存できた話を除いた残りを戻す。
    if (state == 'saved' && stored.rest == null) {
      await _drafts.remove(key);
      return null;
    }
    // 書きかけを残さない設定では、操作IDだけが残っている。その操作を破棄した後は、戻す文がないので、初めの文から書く。
    if (state == null && stored.text.isEmpty) {
      await _drafts.remove(key);
      _lostWords = _seedText.isNotEmpty;
      return null;
    }
    return stored;
  }

  /// 書きかけ[stored]を、面へ戻す。
  Future<void> _fill(WritingDraft stored) async {
    final op = stored.operationId,
        state = op == null ? null : await widget.controller.operationState(op);
    if (!mounted) return;
    final draft = widget.draft,
        projects = widget.controller.repository?.projects ?? const {},
        rest = state == 'saved' ? stored.rest : null;
    _leftLines = false;
    text.text =
        rest ??
        (state == null
            ? _CaptureSplit._joinRest(stored.text, stored.rest)
            : stored.text);
    kind =
        widget.answer != null || widget.research != null || widget.about != null
        ? 'memo'
        : stored.kind;
    project = widget.about != null
        ? widget.about!.project
        : draft != null
        ? draft.projectId
        // 「プロジェクトなし」で書いていたら、プロジェクトの画面から開いても、なしのまま。
        : projects.containsKey(stored.project)
        ? stored.project
        : null;
    _lostProject = stored.project != null && project == null;
    // 「今日」のまま書きかけた書き直しを、日をまたいで開いたら、書いていた日のこととする（[RefusedMemo.happenedOn]と同じ。開いた日の
    // ことにしない）。
    final wrote = hubToday(stored.updatedAt),
        day =
            stored.happenedOn ??
            (widget.refused != null &&
                    stored.text.isNotEmpty &&
                    wrote.compareTo(hubToday()) < 0
                ? wrote
                : null);
    // 日付が古くなって選べなくなった書きかけは、今日のことに戻し、そう示す。
    happenedOn = _canBackdate && validHappenedOn(day, maxDays: _maxBackdateDays)
        ? day
        : null;
    if (_canBackdate && happenedOn == null) _lostDate ??= day;
    reference = _canReference && stored.reference;
    referenceTitle.text = reference ? stored.referenceTitle ?? '' : '';
    // ファイルは戻せないため、選び直してもらう（保存を試みた操作を確かめている間は、案内を出さない）。
    _lostAttachment = reference ? stored.attachmentName : null;
    _researchOff = stored.noResearch;
    // 残りの話には、保存を試みた話とは別の行き先を選んでいたかもしれないので、選び直してもらう。
    if (rest != null || (state == null && stored.rest != null)) {
      project = null;
      _info = _CaptureSplit._chooseAgain;
    }
    _restoredAt = stored.updatedAt;
    _toWay(switch (stored.way) {
      'action' => WriteWay.action,
      'think' => WriteWay.think,
      _ => WriteWay.memo,
    }, stored.extras ?? _noExtras);
    if (op != null && state != null && rest == null) {
      _rest = stored.rest;
      // 保存を試みた操作は、同じ操作IDで確認だけを行う（再送しない）。
      operation = op;
      locked = _leftUnsure = true;
      result = CaptureResult(op, '', 'uncertain');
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

  /// やることに、何も選んでいない様子。
  static const WritingExtras _noExtras = (
    due: null,
    repeat: null,
    firmness: null,
    effort: null,
    contexts: [],
    question: false,
  );

  /// いま書いてあるもの。問答のきっかけに渡した文は問答と一緒に、送っている途中の「やること」は控えに残っているので、入れない。
  WritingDraft _writing() => WritingDraft(
    text: _thinks && _thinking!.taken || (_action?.away ?? false)
        ? ''
        : _storable(text.text)!,
    kind: kind,
    project: project,
    gitDraftHash: widget.draft?.hash,
    operationId: locked ? operation : null,
    rest: locked ? _storable(_rest) : null,
    happenedOn: happenedOn,
    reference: reference,
    referenceTitle: reference ? _referenceTitleValue : null,
    attachmentName: reference ? attachment?.name ?? _lostAttachment : null,
    noResearch: _researchOff,
    way: switch (way) {
      WriteWay.memo => null,
      WriteWay.action => 'action',
      // 前の問答を続けている間は、次に開いたときに、その問答へ戻さない。
      WriteWay.think => _thinks && !_thinking!.seeded ? null : 'think',
    },
    extras: _action == null || _action!.plain ? null : _action!.extras,
    updatedAt: DateTime.now(),
  );

  /// 書きかけを残さない設定では、保存を試みた操作IDだけを残す（本文は[DraftStore]が外す）。
  Future<void> _persist() async {
    final key = _slot;
    if (key == null || !_ready || _finished) return;
    if (!_keepDrafts && !locked) return;
    await _drafts.write(key, _writing());
    final unkept = !await _drafts.kept(key);
    if (mounted && unkept != _unkept) _update(() => _unkept = unkept);
  }

  /// 端末に残せる長さまで（超えた分は残さない）。
  static String? _storable(String? value) =>
      value != null && value.length > DraftStore.maxChars
      ? value.substring(0, DraftStore.maxChars)
      : value;

  /// 操作から離れた書きかけを残し直す（次に開いたときに、離れた操作の確認へ戻さない）。残さない設定では消す。
  Future<void> _release() async {
    final key = _slot;
    if (key == null || _finished) return;
    if (_keepDrafts) {
      await _persist();
    } else {
      await _drafts.remove(key);
    }
  }

  /// 戻した書きかけを消し、最初の状態から書き直す。書き始めるまでは、戻せるようにしておく（保存を試みた操作から離れたときを除く）。
  Future<void> _discard() async {
    final key = _slot, dropped = locked ? null : _writing();
    _debounce?.cancel();
    if (key != null) await _drafts.remove(key);
    if (!mounted) return;
    _update(() {
      _initial();
      _forget();
      _action?.extras = _noExtras;
      _dropped = dropped;
      _asLeft = text.text;
    });
    // 最初の状態へ戻した本文の変更で予約された保存を取り消す（破棄した直後に、最初の本文が書きかけとして残らないように）。
    _debounce?.cancel();
    _debounce = null;
    _textFocus.requestFocus();
  }

  /// 前に書いていたものの様子を忘れて、新しい操作として書ける状態にする。
  void _forget() {
    operation = const Uuid().v4();
    _rest = null;
    _sent.clear();
    _info = null;
    locked = _leftUnsure = false;
    result = null;
    error = null;
    _restoredAt = null;
    _leftLines = false;
    _dropped = null;
    _confirmedOnce = false;
  }

  /// 消した書きかけを、元に戻す。
  Future<void> _undrop() async {
    final dropped = _dropped;
    if (dropped == null) return;
    await _fill(dropped);
    if (!mounted) return;
    _update(() {
      _dropped = null;
      _asLeft = text.text;
    });
    await _persist();
    _textFocus.requestFocus();
  }

  Future<void> _setKeepDrafts(bool value) async {
    _update(() => _keepDrafts = value);
    await _drafts.setEnabled(value);
    if (value) await _persist();
  }
}
