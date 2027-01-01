part of '../capture_dialog.dart';

/// フォームの欄の組み立て（buildの骨組みから呼ぶ。下のボタンは閉じるボタンと並べて見比べられるようbuildに置く）。描き直しの範囲を変えないよう、Widgetのクラスにはせずメソッドで返す。
extension _CaptureForm on _CaptureDialogState {
  /// 戻した書きかけ・前のメモ（続き）・答える問いの案内。
  List<Widget> _noticeFields(BuildContext context) => [
    if (_restoredAt != null && result?.saved != true) ...[
      const SizedBox(height: 12),
      NoticeBox(
        locked && text.text.isEmpty
            ? '前回、保存結果を確かめられないまま閉じたメモです（${timeLabel(_restoredAt)}）。書いた内容は、この端末に残っていません。同じ内容を送り直さず、「同じ操作を確認」を押してください。'
            : locked
            ? '前回、保存結果を確かめられないまま閉じた書きかけです（${timeLabel(_restoredAt)}）。同じ内容を送り直さず、「同じ操作を確認」を押してください。'
            : '前回の書きかけを戻しました（${timeLabel(_restoredAt)}）。',
        key: const Key('draft-restored'),
      ),
      if (!locked) _newButton('書きかけを破棄して新しく書く'),
    ],
    if (!locked && _lostWords) ...[
      const SizedBox(height: 12),
      NoticeBox(_notKept, key: const Key('draft-not-kept')),
    ],
    if (!locked && widget.rewritten) ...[
      const SizedBox(height: 12),
      const NoticeBox(
        'このメモは、もう書き直して送ってあります。添えていたファイルを選び直していなかったので、前の依頼が残っています。'
        '要らなければ「片付ける」で消せます。',
        key: Key('rewrite-sent'),
      ),
    ],
    if (!locked && _notCarried.isNotEmpty) ...[
      const SizedBox(height: 12),
      NoticeBox(
        '前の依頼の${_notCarried.join('・')}は、いまは引き継げません。このまま送ると、付けずに送ります。',
        key: const Key('rewrite-not-carried'),
      ),
    ],
    if (widget.continues case final previous?) ...[
      const SizedBox(height: 12),
      NoticeBox(
        '前のメモの続きとして保存します。前のメモは変わりません。Mac miniのAI読み取りでは、前のメモを前提として読みます。\n前のメモ: ${clip(previous.title.replaceAll(RegExp(r'\s+'), ' '), 80)}',
        key: const Key('continues-previous'),
      ),
    ],
    if (widget.about case final about?) ...[
      const SizedBox(height: 12),
      NoticeBox(
        '${about.item.section == 'next' ? '次の一手' : 'まだ決めていないこと'}「${clip(about.item.text.replaceAll(RegExp(r'\s+'), ' '), 120)}」についてのメモとして保存します。項目の状態は変わりません。'
        'Mac miniのAI読み取りでは、この項目の話として読みます。',
        key: const Key('about-item'),
      ),
    ],
    if (widget.research != null) ...[
      const SizedBox(height: 12),
      NoticeBox(
        [
          '「調べてまとめる」でAIが書いた下書き（未検証）から作ります。出典を開いて確かめ、直してから保存してください。',
          if (!_canReference)
            'この本体は資料棚に対応していないため、普通のメモとして保存します。'
          else if (reference)
            '保存したメモは資料棚に載ります。'
          else
            '「資料として保存」を外したので、普通のメモとして保存します。',
          if (researchMemo(widget.research!).clipped)
            '\n下書きが$researchMemoMaxChars文字を超えるため、出典の一覧を残して下書きの後ろを切っています。',
        ].join(''),
        key: const Key('research-seed'),
      ),
    ],
    if (widget.answer case final answer?) ...[
      const SizedBox(height: 12),
      Container(
        key: const Key('answer-question'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: HubLook.of(context).sel,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('今週の気づきの問い（AIの推定・未検証）', style: noteStyle(context)),
            const SizedBox(height: 4),
            Text(answer.question, style: const TextStyle(height: 1.6)),
          ],
        ),
      ),
      fieldNote(
        context,
        '答えはふつうのメモとして保存し、この問いへの答えだと分かるように記録します。次の週の読み直しで使われます。',
        top: 8,
      ),
    ],
  ];

  /// 書きかけから離れて、新しいメモを書き始めるボタン。
  Widget _newButton(String label) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      key: const Key('draft-discard'),
      onPressed: busy ? null : _discard,
      child: Text(label),
    ),
  );

  /// 種類とひな形、本文、関係ありそうな記録、プロジェクト、出来事の日付、資料の欄。
  List<Widget> _bodyFields(BuildContext context) => [
    const SizedBox(height: 16),
    // 種類は、本文の上に2つの切り替えで並べる（ほとんどはメモのまま）。ひな形は、収まれば同じ行の右に、狭い画面では次の行に置く。
    if (widget.answer == null && widget.research == null)
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            // 項目についてのメモは、種類をメモに固定する。
            if (widget.about == null) _kindChooser(context),
            if (!locked) _templateMenu(context),
          ],
        ),
      ),
    // 下書きから作る入力では、下の案内が同じことを伝えるので出さない。
    if (widget.answer == null && widget.draft == null && kind == 'work-summary')
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: fieldNote(
          context,
          'AIが書いた作業の報告を貼るときの種類です。AIの報告（未検証）として読み取り、プロジェクトの現在地・次の一手の材料にします。',
          key: const Key('memo-kind-note'),
          top: 0,
        ),
      ),
    TextField(
      key: const Key('memo-text'),
      controller: text,
      focusNode: _textFocus,
      // Macではキーボードで開いたまま書けるよう、本文へ移る。
      autofocus: usesCommandKey,
      readOnly: locked,
      minLines: 5,
      maxLines: 10,
      // 上限は本体と同じくUTF-16の長さで数える（絵文字は2と数える）。
      inputFormatters: [Utf16LengthLimit(8000)],
      buildCounter: utf16Counter(text, 8000),
      decoration: InputDecoration(
        hintText: widget.answer != null ? '1行からで構いません' : '断片的なメモ、疑問、あとで考えたいこと…',
        alignLabelWithHint: true,
      ),
    ),
    _tagSuggestions(),
    _researchNote(context),
    _splitButton(),
    if (_related.isNotEmpty && _showRelated && !locked) _relatedBox(),
    fieldGap,
    DropdownButtonFormField<String>(
      key: ValueKey('memo-project-$_formGeneration'),
      initialValue: project ?? '',
      isExpanded: true,
      style: fieldTextStyle(context),
      decoration: const InputDecoration(labelText: 'プロジェクト（任意）'),
      items: [
        // 続きでは、指定しなければ本体が前のメモのプロジェクトを引き継ぐので、そのとおりに示す。
        DropdownMenuItem(
          value: '',
          child: Text(
            widget.about != null
                ? 'プロジェクト未定'
                : _inheritedTitle == null
                ? '指定しない'
                : '前のメモと同じ（$_inheritedTitle）',
          ),
        ),
        // 統合済みのプロジェクトは選ばせない（統合先を選ぶ）。
        for (final p
            in (widget.controller.repository?.projects.values ??
                    const <HubProject>[])
                .where((p) => !p.merged || p.id == project))
          DropdownMenuItem(
            value: p.id,
            child: Text(p.title, overflow: TextOverflow.ellipsis),
          ),
      ],
      // 下書きは同じプロジェクトの入力でだけ使用済みになるため、項目についてのメモは項目の置き場に保存するため、プロジェクトを固定する。
      onChanged: locked || widget.draft != null || widget.about != null
          ? null
          : (v) {
              _update(() => project = v == '' ? null : v);
              _schedulePersist();
              _scheduleRelated();
            },
    ),
    if (_canBackdate) ...[fieldGap, _happenedChooser(context)],
    if (_canReference) ...[
      const SizedBox(height: 12),
      _referenceChooser(context),
    ],
    if (widget.draft != null && kind == 'work-summary')
      const Padding(
        padding: EdgeInsets.only(top: 12),
        child: NoticeBox(
          'AIの作業の記録として保存すると、プロジェクトの現在地・次の一手はこの本文から作られます。次の一手を書き足してください。',
        ),
      ),
    fieldNote(
      context,
      '保存すると、同期の後にMac miniが受け取り、AIが読み取ります。進み具合は「反映待ち」で見られます。',
      top: 16,
    ),
  ];

  /// この端末だけの設定（書きかけを残す・関係ありそうな記録を出す）。
  List<Widget> _deviceFields(BuildContext context) => [
    // この端末だけの設定は、メモの中身の欄と見出しで分けて、控えめにまとめる。
    if (_draftKey != null || widget.answer == null) ...[
      fieldGap,
      fieldLabel(context, 'この端末の設定'),
    ],
    if (_draftKey != null)
      CheckboxListTile(
        key: const Key('keep-drafts'),
        contentPadding: EdgeInsets.zero,
        visualDensity: formTileDensity,
        horizontalTitleGap: formTileGap,
        controlAffinity: ListTileControlAffinity.leading,
        value: _keepDrafts,
        onChanged: (v) => _setKeepDrafts(v ?? true),
        title: Text('書きかけをこの端末に残す', style: formTileTitle(context)),
        subtitle: const Text(
          'フォームを閉じたりアプリが終了したりしても、次に開いたときに続きから書けます。保存が確かめられたら消します。Vaultには書きません。',
        ),
      ),
    if (widget.answer == null)
      CheckboxListTile(
        key: const Key('show-related'),
        contentPadding: EdgeInsets.zero,
        visualDensity: formTileDensity,
        horizontalTitleGap: formTileGap,
        controlAffinity: ListTileControlAffinity.leading,
        value: _showRelated,
        onChanged: (v) => _setShowRelated(v ?? true),
        title: Text('書いている途中に、関係ありそうな過去の記録を出す', style: formTileTitle(context)),
        subtitle: const Text('この端末に読み込んだ記録だけを比べます。ネットワークにもAIにも送りません。'),
      ),
  ];

  /// 保存の結果・誤り・次に話すことがある人・操作ID。
  List<Widget> _resultFields(BuildContext context) => [
    if (_info != null)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: NoticeBox(_info!, key: const Key('memo-split-info')),
      ),
    if (error != null)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: NoticeBox(error!, error: true),
      ),
    if (result != null)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: NoticeBox(
          !result!.saved
              ? '${uncertainSaveText(result!, kept: text.text.isNotEmpty)}${_rest == null ? '' : ' まだ保存していない残りの話は、確認した後に入力欄へ戻します。${_keepDrafts ? '' : '書きかけを残さない設定なので、フォームを閉じると残りの話は失われます。'}'}'
              : _splitSaved > 1
              ? '$_splitSaved件のメモに分けて、この端末に保存しました'
              : 'この端末に保存しました',
        ),
      ),
    if (result?.saved != true && locked && !busy && _rest != null)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const Key('memo-split-resume'),
          onPressed: () => _resumeRest(saved: false),
          child: const Text('残りの話を入力欄に戻す'),
        ),
      ),
    if (result != null && !result!.saved && result!.missing)
      DiscardUnsavedButton(
        onPressed: busy ? null : discardUnsaved,
        kept: text.text.isNotEmpty,
      ),
    // 保存結果が不明なまま閉じた書きかけは、同じ操作を確かめてからでないと閉じられない。
    // 先に閉じると新しい操作IDで同じ内容を送り直しやすくなるため。
    // 話ごとに分けて送る途中の残りの話があるときは、捨てずに入力欄へ戻す（上の「残りの話を入力欄に戻す」）。
    // 受け付けられなかったメモの書き直しは、離れても前の文から始まり、同じメモをもう1件送れてしまうので、離れさせない（届いていないと
    // 確かめられたら、上の「破棄」で進める）。
    if (locked &&
        result?.saved != true &&
        _restoredAt != null &&
        _confirmedOnce &&
        _rest == null &&
        widget.refused == null)
      _newButton('書きかけを閉じて新しく書く'),
    // メモに出てきた人と「次に話すこと」があれば、会う前・会った後に見返せるよう知らせる。
    if (result?.saved == true)
      for (final (:person, :count) in _agendaPeople)
        Padding(
          key: Key('capture-agenda-${person.id}'),
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              const Icon(Icons.forum_outlined, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text('${person.name}と次に話すことが$count件あります')),
              if (widget.onNavigate case final go?)
                TextButton(
                  key: Key('capture-agenda-open-${person.id}'),
                  onPressed: () {
                    Navigator.pop(context);
                    go('person:${person.id}');
                  },
                  child: const Text('見る'),
                ),
            ],
          ),
        ),
    if (locked)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: SelectableText(
          '操作ID: $operation',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ),
  ];
}
