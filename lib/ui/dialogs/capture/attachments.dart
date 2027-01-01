part of '../capture_dialog.dart';

/// メモに添えるファイルと、資料として保存する欄。
extension _CaptureAttachments on _CaptureDialogState {
  /// ファイルを添えられるか。下書きから作る入力と問いへの答えには出さず、端末と本体の両方が対応しているときだけ。
  bool get _canAttach =>
      _canReference &&
      widget.draft == null &&
      widget.controller.attachmentsAvailable;

  ({int maxBytes, int nameMaxBytes}) get _attachmentLimits =>
      widget.controller.repository?.intakeFeatures.attachmentLimits ??
      (maxBytes: 0, nameMaxBytes: fileNameMaxBytes);

  Future<void> _pickAttachment() async {
    try {
      final picked = await widget.controller.pickAttachment();
      if (picked == null || !mounted) return;
      final max = _attachmentLimits.maxBytes;
      final problem = picked.bytes < 1
          ? '空のファイルは添えられません。'
          : picked.bytes > max
          ? 'ファイルが大きすぎます（上限${fileLimitLabel(max)}を超えています）。小さくしてから選び直してください。'
          : (widget.controller.repository?.secretInReferenceTitle(
                  picked.name,
                ) ??
                false)
          ? fileNameSecretMessage
          : null;
      if (problem != null) return _tell(() => error = problem);
      _choose(() {
        error = null;
        attachment = picked;
        _lostAttachment = null;
        // ファイルを添えたメモは、資料として保存するメモにする。
        reference = true;
        kind = 'memo';
      });
    } catch (e) {
      if (mounted) _tell(() => error = HubController.message(e));
    }
  }

  /// 資料として保存できるか。問いへの答えは資料にせず、対応前の本体にも出さない。
  bool get _canReference =>
      widget.answer == null &&
      (widget.controller.repository?.intakeFeatures.references ?? false);

  /// 資料の名前の上限（本体が示す値）。
  int get _referenceTitleMax =>
      widget.controller.repository?.intakeFeatures.referenceTitleMax ??
      referenceTitleChars;

  /// 送る資料の名前（前後の空白を除き、空ならnull）。
  String? get _referenceTitleValue {
    final v = referenceTitle.text.trim();
    return v.isEmpty ? null : v;
  }

  /// ファイルを添える・資料として保存する・資料の名前。
  Widget _attachChooser(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_canAttach)
        if (attachment case final file?) ...[
          WriteTags([
            WriteTag(
              '${file.name}（${fileSizeLabel(file.bytes)}）',
              key: const Key('capture-attachment'),
              onRemove: () => _choose(() => attachment = null),
            ),
          ], top: 0),
          if (HubImageSource.picked(widget.controller, file) case final image?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: HubImage(
                controller: widget.controller,
                source: image,
                maxHeight: 160,
              ),
            ),
          const WriteNote(
            '「資料」から開けます。中身はAIへ渡さず、AIが読むのはメモの本文だけです。何のファイルかを書いておくと、探しやすくなります'
            '（空なら、ファイル名を本文にします）。',
            key: Key('capture-attachment-note'),
            top: 6,
          ),
        ] else
          HubChoiceRow([
            (
              key: const Key('capture-attach'),
              label: 'ファイルを添える…',
              onPressed: busy ? null : _pickAttachment,
            ),
          ]),
      HubCheck(
        '資料として保存',
        key: const Key('capture-reference'),
        value: reference,
        // ファイルを添えたメモは、必ず資料として保存する。
        onChanged: attachment != null
            ? null
            : (on) => _choose(() => reference = on),
        note: attachment != null
            ? 'ファイルを添えたメモは、資料として保存します。'
            : 'AIの分類に関係なく、「資料」に並べます。やることの候補などには使いません。',
      ),
      if (reference)
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 4),
          child: FieldName(
            '資料の名前',
            controller: referenceTitle,
            child: TextField(
              key: const Key('capture-reference-title'),
              controller: referenceTitle,
              style: HubLook.of(context).bodyStyle,
              // 上限は本体と同じくUTF-16の長さで数える（絵文字は2と数える）。超えた分は保存の前に知らせる。
              buildCounter:
                  (
                    context, {
                    required currentLength,
                    required isFocused,
                    maxLength,
                  }) {
                    final length = referenceTitle.text.trim().length;
                    return length <= _referenceTitleMax * 3 ~/ 4
                        ? null
                        : Text(
                            '$length / $_referenceTitleMax',
                            style: HubLook.of(context).noteStyle,
                          );
                  },
              decoration: const InputDecoration(
                hintText: '資料の名前（書かなくてもかまいません）',
              ),
            ),
          ),
        ),
    ],
  );
}
