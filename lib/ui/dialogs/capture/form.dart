part of '../capture_dialog.dart';

/// 面の中身の組み立て。描き直しの範囲を変えないよう、Widgetのクラスにはせずメソッドで返す。
extension _CaptureForm on _CaptureDialogState {
  String get _title => widget.answer != null
      ? '問いに答える'
      : widget.research != null
      ? '調べた結果を資料として保存'
      : widget.continues != null
      ? '続きを書く'
      : widget.about != null
      ? 'この件のメモ'
      : widget.refused != null
      ? '書き直す'
      : widget.draft != null
      ? '下書きを直して保存'
      : 'メモを書く';

  Widget _body(BuildContext context) => _thinks
      ? _thinking!.body(context)
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ..._subject(context),
            if (way == WriteWay.think) ..._thinking!.above(context),
            ..._notes(context),
            const SizedBox(height: 4),
            WriteField(
              // 上の知らせが増えたり減ったりしても、書き方を替えても、書いているところを作り直さない。
              key: const ValueKey('write-field'),
              name: const Key('memo-text'),
              label: switch (way) {
                WriteWay.memo => widget.answer != null ? '答え' : 'メモの文',
                WriteWay.action => 'やることの文',
                WriteWay.think => 'AIと考えるきっかけ',
              },
              controller: text,
              focusNode: _textFocus,
              hint: switch (way) {
                WriteWay.memo =>
                  widget.answer != null ? '1行からで構いません' : '思いついたことを、そのまま',
                WriteWay.action => _action!.hint,
                WriteWay.think => _thinking!.hint,
              },
              own: way != WriteWay.action,
              small: _small,
              readOnly: locked || _held,
              // 上限は本体と同じくUTF-16の長さで数える（絵文字は2と数える）。
              limit: _memoChars,
            ),
            ...switch (way) {
              WriteWay.memo => _memoBelow(context),
              WriteWay.action => [_action!.below(context)],
              WriteWay.think => [_thinking!.below(context)],
            },
          ],
        );

  /// メモの、書く欄の下（文字数・タグの候補・選んだものの札・「ほか」・保存の結果）。
  List<Widget> _memoBelow(BuildContext context) => [
    WriteCount(text, max: _memoChars, over: '短くしてください。'),
    _tagSuggestions(),
    _researchNote(),
    if (!_more) WriteTags(_chosen(context)),
    if (_more && !locked)
      KeepInView(
        key: const Key('write-more-parts'),
        child: _moreParts(context),
      ),
    KeepInView(
      active: _told > 0,
      turn: _told,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _outcome(context),
      ),
    ),
  ];

  /// 本文の長さの上限（本体と同じ）。
  static const _memoChars = 8000;

  /// 何について書くか（続きのもとのメモ・項目・問い・調べた結果）。
  List<Widget> _subject(BuildContext context) {
    final look = HubLook.of(context);
    String line(String text) => clip(text.replaceAll(RegExp(r'\s+'), ' '), 120);
    return [
      if (widget.continues case final previous?)
        WriteQuote(
          key: const Key('continues-previous'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('前のメモ', style: look.noteStyle),
              Text(
                line(
                  widget.controller.repository
                          ?.correctionChainOf(previous.id)
                          ?.last
                          .body ??
                      previous.body,
                ).trim(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: previous.origin == 'user-note'
                    ? look.ownStyle()
                    : look.bodyStyle.copyWith(color: look.sub),
              ),
            ],
          ),
        ),
      if (widget.about case final about?)
        WriteQuote(
          key: const Key('about-item'),
          child: Text(
            line(about.item.text),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: look.bodyStyle.copyWith(color: look.sub),
          ),
        ),
      if (widget.answer case final answer?)
        WriteQuote(
          key: const Key('answer-question'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('今週の気づきの問い（AIの推測）', style: look.noteStyle),
              Text(answer.question, style: look.rowStyle),
            ],
          ),
        ),
      if (widget.research case final research?)
        WriteNote(
          [
            'AIが書いた下書き（未検証）です。出典を開いて確かめ、直してから保存してください。',
            if (!_canReference)
              'この本体は資料に対応していないため、普通のメモとして保存します。'
            else if (!reference)
              '「資料として保存」を外したので、普通のメモとして保存します。',
            if (researchMemo(research).clipped) '長いので、出典の一覧を残して、下書きの後ろを切っています。',
          ].join(),
          key: const Key('research-seed'),
        ),
    ];
  }

  /// 本文の上に出す知らせ（戻した書きかけ、引き継げないもの）。
  List<Widget> _notes(BuildContext context) {
    final gap = _subjectShown ? 10.0 : 0.0, wrote = compactTime(_restoredAt);
    return [
      if (_leftUnsure)
        WriteNote.boxed(
          '前回、保存できたか確かめられないまま閉じた${text.text.isEmpty ? 'メモです（$wrote）。書いた内容は、この端末に残っていません。' : '書きかけです（$wrote）。'}'
          '同じ内容を送り直さず、「同じ操作を確認」を押してください。',
          key: const Key('draft-restored'),
          late: true,
          top: gap,
        )
      else if ((_restoredAt != null || _leftLines) && (!locked || busy))
        _untilWritten(
          WriteNote(
            _leftLines ? '前に書いて、まだ足していない内容です。' : '書きかけの続きです（$wrote）。',
            key: const Key('draft-restored'),
            top: gap,
            action: (
              key: const Key('draft-discard'),
              label: _seedText.isEmpty ? '消して書く' : 'はじめの文に戻す',
              onPressed: busy ? null : _discard,
            ),
          ),
        ),
      if (_unread)
        WriteNote.boxed(
          '前の書きかけを、いまは読めません。閉じて開き直すと、出ることがあります。',
          key: const Key('draft-unread'),
          late: true,
          top: gap,
        )
      else if (_unkept)
        WriteNote.boxed(
          '書きかけを、この端末に書き込めません。アプリを閉じると、ここに書いたことは残りません。',
          key: const Key('draft-unkept'),
          late: true,
          top: gap,
        ),
      if (_another)
        WriteNote(
          'ほかにも、前の書きかけがあります。いま書いてあるものを保存するか消してから、もう一度開くと出ます。',
          key: const Key('draft-another'),
          top: gap,
        ),
      if (_unsureLines case [final first, ...])
        WriteNote.boxed(
          '前に足そうとした${_unsureLines.length > 1 ? '${_unsureLines.length}件' : '「${clip(first.text, 40)}」'}は、保存できたか確かめられていません。'
          '「反映待ち」で確かめてください。',
          key: const Key('lines-unsure'),
          late: true,
          top: gap,
        ),
      if (_heldLines > 0)
        WriteNote(
          '足せなかったやることが、ほかに$_heldLines件あります。いま書いてあるものを保存するか消してから、もう一度開くと出ます。',
          key: const Key('lines-held'),
          top: gap,
        ),
      if (!locked && _dropped != null)
        _untilWritten(
          WriteNote(
            _seedText.isEmpty ? '書きかけを消しました。' : 'はじめの文に戻しました。',
            top: gap,
            action: (
              key: const Key('draft-back'),
              label: '書きかけに戻す',
              onPressed: busy ? null : _undrop,
            ),
          ),
        ),
      if (!locked && _lostWords)
        WriteNote(_notKept, key: const Key('draft-not-kept'), top: gap),
      if (way == WriteWay.memo) ..._memoNotes(gap),
    ];
  }

  /// メモにだけ関わる知らせ（書き直す前の依頼から引き継げないもの・選べない日付・戻せないファイル）。
  List<Widget> _memoNotes(double gap) => [
    if (!locked && widget.rewritten)
      const WriteNote.boxed(
        'このメモは、もう書き直して送ってあります。添えていたファイルを選び直していなかったので、前の依頼が残っています。'
        '要らなければ「片付ける」で消せます。',
        key: Key('rewrite-sent'),
      ),
    if (!locked && _notCarried.isNotEmpty)
      WriteNote(
        '前の依頼の${_notCarried.join('・')}は、いまは引き継げません。このまま送ると、付けずに送ります。',
        key: const Key('rewrite-not-carried'),
        top: gap,
      ),
    if (!locked && happenedOn == null)
      if (_lostDate case final day?)
        WriteNote(
          '${day == widget.refused?.happenedOn ? '前の依頼の日付' : '選んでいた日付'}（$day）は、いまは選べません（$_maxBackdateDays日前まで）。このまま送ると、今日のことになります。',
          key: const Key('memo-happened-lost'),
          top: gap,
        ),
    if (!locked && attachment == null && _canAttach)
      if (_lostAttachment case final name?)
        WriteNote(
          name == widget.refused?.fileName
              ? '前の依頼に添えたファイル（$name）は、引き継げません。添える場合は、元のファイルを選び直してください。選び直さずに送ると、前の依頼は、片付けずに残します。'
              : '選んでいたファイル（$name）は、戻せません。添える場合は、選び直してください。',
          key: const Key('capture-attachment-lost'),
          top: gap,
          action: (
            key: const Key('capture-attach-again'),
            label: '選び直す',
            onPressed: busy ? null : _pickAttachment,
          ),
        ),
  ];

  bool get _subjectShown =>
      widget.continues != null ||
      widget.about != null ||
      widget.answer != null ||
      widget.research != null;

  /// 書き始めたら引っ込める知らせ。
  Widget _untilWritten(Widget note) =>
      UntilWritten(text, as: _asLeft, child: note);

  /// 下の帯の、プロジェクトの欄と「ほか」。
  List<WriteTool> _tools(BuildContext context) => switch (way) {
    WriteWay.action => _action!.tools(context),
    WriteWay.think => _thinking!.tools(context),
    WriteWay.memo => [
      (width: null, build: _projectSelect),
      if (!locked)
        moreTool(context, open: _more, onPressed: busy ? null : _toggleMore),
    ],
  };

  Widget _projectSelect(bool expand) {
    final repo = widget.controller.repository;
    return HubSelect<String>(
      key: const Key('memo-project'),
      label: 'プロジェクト',
      icon: HubIcons.project,
      expand: expand,
      // 下の帯に置く欄はこれだけなので、長い名前も読めるように広げる。
      widest: 260,
      value: project ?? '',
      // 閉じているときは、狭くてもどのプロジェクトかが分かるよう、名前を先に出す。
      shown: switch (_inheritedTitle) {
        final title? when project == null && widget.about == null =>
          '$title（前と同じ）',
        _ => null,
      },
      options: [
        // 続きでは、指定しなければ本体が前のメモのプロジェクトを引き継ぐので、そのとおりに示す。
        (
          value: '',
          label: widget.about != null
              ? 'プロジェクト未定'
              : _inheritedTitle == null
              ? 'AIが選ぶ'
              : '前のメモと同じ（$_inheritedTitle）',
          key: null,
        ),
        // 統合済みのプロジェクトは選ばせない（統合先を選ぶ）。
        for (final p in repo?.projects.values ?? const <HubProject>[])
          if (!p.merged || p.id == project)
            (value: p.id, label: p.title, key: null),
      ],
      // 下書きは同じプロジェクトの入力でだけ使用済みになるため、項目についてのメモは項目の置き場に保存するため、プロジェクトを固定する。
      onChanged: locked || busy || widget.draft != null || widget.about != null
          ? null
          : (id) => _setProject(id.isEmpty ? null : id),
    );
  }

  void _setProject(String? id) {
    _update(() => project = id);
    _schedulePersist();
    _scheduleRelated();
    // Macでは、選んだ欄に止まったままになるので、書く欄へ戻す。
    if (onDesktop) _textFocus.requestFocus();
  }

  void _toggleMore() {
    // 指で押す端末では、開いたところがキーボードに隠れないよう、先に下げる。
    if (!_more && !onDesktop) _textFocus.unfocus();
    _update(() => _more = !_more);
  }

  /// 保存の結果・直してほしいことと、続けてできる操作。
  List<Widget> _outcome(BuildContext context) {
    final look = HubLook.of(context), unsure = result;
    return [
      if (_info case final info?)
        WriteNote.boxed(info, key: const Key('memo-split-info')),
      if (error case final error?)
        WriteNote.boxed(error, key: const Key('memo-error'), late: true),
      if (unsure != null && !unsure.saved)
        WriteNote.boxed(
          [
            uncertainSaveText(unsure, kept: text.text.isNotEmpty),
            if (_rest != null) ...[
              'まだ保存していない残りの話は、確認した後に、書く欄へ戻します。',
              if (!_keepDrafts) '書きかけを残さない設定なので、閉じると残りの話は失われます。',
            ],
          ].join(),
          key: const Key('memo-unsure'),
          late: true,
        ),
      Wrap(
        spacing: 18,
        children: [
          // 保存できていないと分かった話は、下の「破棄」で、残りと一緒に書く欄へ戻る。
          if (locked &&
              !busy &&
              !_finished &&
              _rest != null &&
              unsure?.missing != true)
            HubLink(
              '残りの話を、書く欄に戻す',
              key: const Key('memo-split-resume'),
              onPressed: () => _resumeRest(saved: false),
            ),
          if (unsure != null && !unsure.saved && unsure.missing)
            HubLink(
              text.text.isEmpty ? 'この操作を破棄する' : 'この操作を破棄する（書いた内容は残ります）',
              key: const Key('discard-unsaved'),
              onPressed: busy ? null : discardUnsaved,
            ),
          // 保存結果が不明なまま閉じた書きかけは、同じ操作を確かめてからでないと離れられない。先に離れると、新しい操作IDで同じ内容を
          // 送り直しやすくなるため。話ごとに分けて送る途中の残りの話があるときは、捨てずに書く欄へ戻す。
          // 受け付けられなかったメモの書き直しは、離れても前の文から始まり、同じメモをもう1件送れてしまうので、離れさせない（届いていないと
          // 確かめられたら、上の「破棄」で進める）。
          if (locked &&
              !_finished &&
              _leftUnsure &&
              _confirmedOnce &&
              _rest == null &&
              widget.refused == null)
            HubLink(
              'この書きかけから離れて、新しく書く',
              key: const Key('draft-leave'),
              onPressed: busy ? null : _discard,
            ),
        ],
      ),
      if (locked && !_finished)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: SelectableText('操作ID: $operation', style: look.noteStyle),
        ),
    ];
  }

  /// 閉じる。書いたことは、書きかけに残る。残さない設定のときは、消してよいかを先に聞く。
  Future<void> _close() async {
    if (_held) return;
    if (_thinks) return _leaveThinking();
    // 初めに入れてあった文のままなら、書いたことにしない。
    final wrote = text.text.trim().isNotEmpty && text.text != _seedText,
        slot = _keepDrafts ? _slot : null,
        kept = slot != null;
    // 保存できたか確かめられていないものは、「反映待ち」に残る。届いていないと分かったものは、書いたことと同じに扱う。
    if (!kept &&
        (_rest != null || wrote && (!locked || (result?.missing ?? false)))) {
      final lose = await askToLoseWriting(context, note: notKeptWriting);
      if (!lose || !mounted) return;
    } else {
      _persistNow();
    }
    leaveWriting(
      context,
      // 途中まで足してあれば、そのことを知らせる（取り消しも、そこからできる）。
      _action?.stopped(
            widget.controller,
            _linesBack,
            kept: kept && wrote && way == WriteWay.action,
          ) ??
          (kept && wrote && !locked ? draftKept(_drafts, slot) : null),
    );
  }

  /// 問答の途中で閉じる。問答は、別に端末へ残っている。
  void _leaveThinking() {
    _keepBeside();
    leaveWriting(context, _thinking!.left());
  }

  /// 前の問答を続けていて、書く欄に別の文があれば、書きかけに残す。残さない設定のときは、次に開いたときに戻す。
  void _keepBeside() {
    final key = _draftKey;
    if (!_keepDrafts &&
        key != null &&
        !_thinking!.taken &&
        text.text.trim().isNotEmpty) {
      keepWriting(widget.controller, _vault, key, _writing());
    }
    _persistNow();
  }

  /// 残らず送れたので、書きかけを消す（この後は、残し直さない）。
  Future<void> _clear() async {
    _finished = true;
    _debounce?.cancel();
    if (_slot case final key?) await _drafts.remove(key);
  }

  /// 残らず保存できた。書きかけを消して閉じ、下の画面で知らせる。
  Future<void> _finish() async {
    await _clear();
    if (mounted) leaveWriting(context, _savedEnd());
  }

  /// 保存できたときの結果と案内。取り消した文は、書きかけに戻す。メモに出てきた人と「次に話すこと」があれば、会う前・会った後に
  /// 見返せるように添える。
  WriteEnd _savedEnd() {
    final c = widget.controller,
        vault = _vault,
        key = _draftKey,
        memo = c.draftKey(),
        refused = widget.refused?.requestId,
        go = widget.onNavigate,
        sent = [..._sent],
        many = sent.length > 1,
        asked = sent.where((s) => _asksResearch(s.draft)).length,
        people =
            c.repository?.agendaPeopleIn(
              [for (final s in sent) s.draft.text].join('\n'),
            ) ??
            const <({HubPerson person, int count})>[],
        talk = switch (people) {
          [] => '',
          [final one] => '${one.person.name}と次に話すことが、${one.count}件あります。',
          _ =>
            '${people.take(3).map((p) => p.person.name).join('・')}${people.length > 3 ? 'など${people.length}人' : ''}と、次に話すことがあります。',
        },
        see = people.isEmpty || go == null
            ? null
            : (
                label: '見る',
                onPressed: () => go(
                  people.length == 1
                      ? 'person:${people.first.person.id}'
                      : 'people',
                ),
              );
    Future<String> back(WritingDraft draft) {
      // 書き直しは、前の依頼がもう片付いていると、「書き直す」を開けない。「書く」に戻す。
      final gone =
          refused != null &&
          (c.location?.identity != vault ||
              c.repository?.intake.any((s) => s.id == refused) != true);
      return putBackWriting(
        c,
        vault: vault,
        key: gone ? memo : key,
        draft: draft,
        place: gone ? '書く' : null,
      );
    }

    // 話ごとに分けて送ったもの（ふつうのメモだけ）は、つないで戻す。行き先が別々だったら、選び直してもらう。
    Future<String> backParts(List<WritingDraft> parts) async {
      final to = {for (final part in parts) part.project},
          told = await putBackWriting(
            c,
            vault: vault,
            key: key,
            draft: WritingDraft(
              text: [for (final part in parts) part.text].join('\n\n'),
              project: to.length > 1 ? null : to.single,
              happenedOn: parts.first.happenedOn,
              noResearch: parts.any((part) => part.noResearch),
              updatedAt: parts.first.updatedAt,
            ),
          );
      return to.length > 1 ? '$toldプロジェクトは、選び直してください。' : told;
    }

    // 書いた内容がこの端末に残っていなかったとき（前回の保存を確かめただけのとき）は、戻す文がない。
    final undone = many || sent.first.draft.text.isEmpty
        ? null
        : () => back(sent.first.draft);
    return WriteEnd(
      saved: sent.last.result,
      undone: undone,
      tell: (at) => requestNotice(
        at,
        c,
        sent.first.result,
        '${many
            ? '${sent.length}件のメモに分けて保存しました。'
            : refused != null
            ? '書き直したメモを保存しました。'
            : '保存しました。'}次の反映で、AIが読みます。${asked == 0
            ? ''
            : many
            ? '「調べて」の印がある$asked件は、Webでも調べます。'
            : 'その後に、Webでも調べます。'}$talk',
        also: [for (final s in sent.skip(1)) s.result],
        more: see,
        undone: undone,
        undoneMany: many
            ? (gone) => backParts([
                for (final s in sent)
                  if (gone.contains(s.result.requestId)) s.draft,
              ])
            : null,
      ),
    );
  }
}
