part of '../capture_dialog.dart';

/// 「書く」で選ぶ書き方。
enum WriteWay { memo, action, think }

/// メモ・やること・AIと考えるの、3つの切り替え。同じ欄の文とプロジェクトのまま、下に出すものと、主なボタンだけを替える。
extension _CaptureWays on _CaptureDialogState {
  /// 問答を始めているか（始めた後は、書く欄を出さず、ほかの書き方へも移らない）。
  bool get _thinks => way == WriteWay.think && (_thinking?.started ?? false);

  /// 送っている途中か、閉じるところ（押せないままにする）。
  bool get _held =>
      busy ||
      _finished ||
      switch (way) {
        WriteWay.memo => false,
        WriteWay.action => _action!.busy,
        WriteWay.think => _thinking!.saving,
      };

  /// 切り替えを出すか。保存を確かめていないメモが残っている間と、問答を始めた後は出さない。
  bool get _turns => widget.ways && !_thinks && (!locked || busy || _finished);

  Widget _wayTurns(bool expand) => HubSegments<WriteWay>(
    key: const Key('write-ways'),
    name: 'write-way',
    label: '書き方',
    expand: expand,
    values: [
      (WriteWay.memo, 'メモ'),
      if (canAddAction(widget.controller)) (WriteWay.action, 'やること'),
      (WriteWay.think, 'AIと考える'),
    ],
    selected: way,
    onChanged: _held || !_ready ? null : _turn,
  );

  /// 書き方を替える。
  void _turn(WriteWay next) {
    if (next == way) return;
    _update(() {
      _more = false;
      if (_takesOpen) {
        final open = widget.openProject;
        project == (way == WriteWay.action ? open : null)
            ? project = next == WriteWay.action ? open : null
            : _takesOpen = false;
      }
      _toWay(next);
    });
    _schedulePersist();
    _scheduleRelated();
    if (onDesktop) _textFocus.requestFocus();
    if (next == WriteWay.action) _takeLeftLines();
  }

  /// [next]の中身を用意して、書き方をそれにする（使えなければ、メモにする）。[extras]は、やることに選んでおくもの。
  void _toWay(WriteWay next, [WritingExtras? extras]) {
    final c = widget.controller, repo = c.repository;
    way = WriteWay.memo;
    if (!widget.ways || repo == null) return;
    switch (next) {
      case WriteWay.memo:
        return;
      case WriteWay.action:
        if (!canAddAction(c)) return;
        final form = _action ??= ActionForm(
          ActionChoices.of(repo),
          text: text,
          focus: _textFocus,
          place: _place,
        )..addListener(_formChanged);
        if (extras != null) form.extras = extras;
      case WriteWay.think:
        _thinking ??= GuidedForm(
          c,
          text: text,
          focus: _textFocus,
          place: _place,
          finish: _thought,
        )..addListener(_formChanged);
    }
    way = next;
  }

  /// 何も書いていなければ、前に書いて、まだ足していない行を、ここへ移す。
  Future<void> _takeLeftLines() async {
    if (text.text.trim().isNotEmpty) return;
    final c = widget.controller, left = await c.leftLines();
    if (left == null ||
        left.lines.texts.isEmpty ||
        !mounted ||
        way != WriteWay.action ||
        _held ||
        text.text.trim().isNotEmpty) {
      return;
    }
    final draft = WritingDraft.lines(left.lines);
    _update(() {
      _action!.extras = draft.extras!;
      project = draft.project;
      text.text = draft.text;
      _restoredAt = null;
      _leftLines = true;
      _asLeft = text.text;
    });
    await _moved(left);
  }

  /// 控え[left]の行を、欄へ移した。書きかけに残してから、控えから外す。
  Future<void> _moved(LeftLines left) async {
    await _persist();
    await widget.controller.takeLines(left);
  }

  /// 書いた行を足す。足せたか、保存を確かめられずに止まったら、閉じて知らせる。
  Future<void> _addLines() async {
    final form = _action;
    if (form == null || !_ready || _held || form.value == null) return;
    final end = await form.send(
      context,
      widget.controller,
      back: _linesBack,
      draft: _draftKey,
    );
    if (!mounted) return;
    if (end == null) {
      // 足せなかった行は、欄に戻っている。書きかけに残してから、控えを消す。
      if (form.kept case final kept?) {
        await _persist();
        form.kept = null;
        await _drafts.remove(kept);
      }
      return;
    }
    await _clear();
    if (mounted) leaveWriting(context, end);
  }

  /// 足した後に取り消した行を、書きかけへ戻す。
  TakeBack get _linesBack {
    final c = widget.controller, vault = _vault, key = _draftKey;
    return (gone) => putBackWriting(
      c,
      vault: vault,
      key: key,
      draft: WritingDraft.lines(gone),
    );
  }

  /// 問答のまとめを保存できたので、閉じる。きっかけにした文は、書きかけから外れている。
  void _thought(WriteEnd end) {
    if (!mounted) return;
    _keepBeside();
    _finished = true;
    leaveWriting(context, end);
  }

  /// 主なボタン。
  Widget? _primary(BuildContext context) => switch (way) {
    WriteWay.action => _action!.primary(_addLines, blocked: !_ready || _held),
    WriteWay.think => _thinking!.primary(context),
    WriteWay.memo when locked && !_finished => FilledButton(
      key: const Key('confirm-same'),
      onPressed: _held ? null : confirmSame,
      child: const Text('同じ操作を確認'),
    ),
    WriteWay.memo => ListenableBuilder(
      listenable: text,
      builder: (context, _) => FilledButton(
        key: const Key('save-memo'),
        onPressed: _canSubmit ? submit : null,
        child: const Text('保存'),
      ),
    ),
  };

  /// 中身の下の、何もないところを押したとき。
  VoidCallback? get _onBlank => switch (way) {
    WriteWay.memo => locked || _more ? null : () => writeOn(text, _textFocus),
    WriteWay.action => _action!.more ? null : _action!.toText,
    WriteWay.think => _thinks ? null : () => writeOn(text, _textFocus),
  };

  /// ⌘Return（Ctrl+Enter）。主なボタンと同じ操作をする。
  void _onSubmit() {
    switch (way) {
      case WriteWay.memo:
        if (_canSubmit) submit();
      case WriteWay.action:
        _addLines();
      case WriteWay.think:
        _thinking!.submit(context);
    }
  }

  /// Escは、欄が空（変換中でもない）で、ファイルも選んでいないときだけ閉じる（変換をやめるつもりのEscで閉じないように）。
  void _onEscape() {
    if (_thinks
        ? _thinking!.escape()
        : !text.value.composing.isValid &&
              text.text.trim().isEmpty &&
              (way != WriteWay.memo || attachment == null)) {
      _close();
    }
  }
}
