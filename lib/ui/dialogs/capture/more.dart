part of '../capture_dialog.dart';

/// 「ほか」に入れるものと、閉じている間も見せる、そこで選んだもの。
extension _CaptureMore on _CaptureDialogState {
  /// 選んだものの札。押すと外せる。
  List<Widget> _chosen(BuildContext context) => [
    if (happenedOn case final day?)
      WriteTag(
        '${nextWritten(day, hubToday())}のこと',
        key: const Key('write-tag-happened'),
        onRemove: locked ? null : () => _choose(() => happenedOn = null),
      ),
    if (attachment case final file?)
      WriteTag(
        '${file.name}（${fileSizeLabel(file.bytes)}）',
        key: const Key('write-tag-file'),
        onRemove: locked ? null : () => _choose(() => attachment = null),
      ),
    if (reference)
      WriteTag(
        _referenceTitleValue == null ? '資料として保存' : '資料: $_referenceTitleValue',
        key: const Key('write-tag-reference'),
        // ファイルを添えたメモは、必ず資料として保存する。
        onRemove: locked || attachment != null
            ? null
            : () => _choose(() => reference = false),
      ),
    if (kind == 'work-summary')
      WriteTag(
        'AIの作業の記録',
        key: const Key('write-tag-kind'),
        onRemove: locked ? null : () => _choose(() => kind = 'memo'),
      ),
  ];

  /// 選んだものを変えて、書きかけに残す。
  void _choose(VoidCallback fn) {
    _update(fn);
    _schedulePersist();
  }

  /// 種類を選べるか（問いへの答え・調べた結果・項目についてのメモは、ふつうのメモに固定する）。
  bool get _canKind =>
      widget.answer == null && widget.research == null && widget.about == null;

  Widget _moreParts(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HubGroups([
          if (_canBackdate) (label: 'いつのこと', child: _happenedChooser(context)),
          if (widget.answer == null && widget.research == null)
            (label: 'ひな形', child: _templateChoices()),
          if (_canReference) (label: '添える', child: _attachChooser(context)),
          if (_canKind) (label: '送り方', child: _sendChooser(context)),
          if (_draftKey != null || widget.answer == null)
            (label: 'この端末', child: _deviceChooser()),
        ]),
        WriteNote(
          [
            if (widget.controller.location case final at?) '保存先: ${at.name}。',
            '保存すると、Mac miniが受け取った後に、AIが読み取ります。進み具合は「反映待ち」で見られます。',
            if (widget.continues != null) '前のメモは変わりません。AIは、前のメモを踏まえて読みます。',
            if (widget.about != null) '項目の状態は変わりません。AIは、この件の話として読みます。',
            if (widget.answer != null)
              '答えはふつうのメモとして保存し、この問いへの答えだと分かるように記録します。次の週の読み直しで使われます。',
          ].join(),
          key: const Key('write-where'),
          top: 6,
        ),
      ],
    ),
  );

  /// 話ごとに分けて送る・AIの作業の記録として保存する。
  Widget _sendChooser(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _splitChoice(),
      HubCheck(
        'AIの作業の記録として保存',
        key: const Key('memo-kind-work-summary'),
        value: kind == 'work-summary',
        // ファイルを添えたメモは、種類を変えない（ファイルはメモにだけ添える）。
        onChanged: attachment != null
            ? null
            : (on) => _choose(() => kind = on ? 'work-summary' : 'memo'),
        note: widget.draft != null && kind == 'work-summary'
            ? 'プロジェクトの現在地・次の一手は、この本文から作られます。次の一手を書き足してください。'
            : 'AIが書いた作業の報告を貼るとき。AIの報告（未検証）として読み取ります。',
      ),
    ],
  );

  /// この端末だけの設定（書きかけを残す・関係ありそうなメモを出す）。
  Widget _deviceChooser() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_draftKey != null)
        HubCheck(
          '書きかけを残す',
          key: const Key('keep-drafts'),
          value: _keepDrafts,
          onChanged: _setKeepDrafts,
          note: '閉じても、アプリが終わっても、次に開くと続きから書けます。Vaultには書きません。',
        ),
      if (widget.answer == null)
        HubCheck(
          '関係ありそうなメモを出す',
          key: const Key('show-related'),
          value: _showRelated,
          onChanged: _setShowRelated,
          note: 'この端末に読み込んだ記録だけを比べます。ネットワークにもAIにも送りません。',
        ),
    ],
  );
}
