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
      _update(() {
        error = null;
        attachment = picked;
        _lostAttachment = null;
        // ファイルを添えたメモは、資料として保存するメモにする。
        reference = true;
        kind = 'memo';
      });
      _schedulePersist();
    } catch (e) {
      if (mounted) _tell(() => error = HubController.message(e));
    }
  }

  Widget _attachmentChooser(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (attachment case final file?)
          InputChip(
            key: const Key('capture-attachment'),
            avatar: const Icon(Icons.attach_file, size: 18),
            label: Text(
              '${file.name}（${fileSizeLabel(file.bytes)}）',
              overflow: TextOverflow.ellipsis,
            ),
            deleteButtonTooltipMessage: 'ファイルを外す',
            onDeleted: locked
                ? null
                : () {
                    _update(() => attachment = null);
                    _schedulePersist();
                  },
          )
        else
          OutlinedButton.icon(
            key: const Key('capture-attach'),
            style: compactOutlinedStyle(context),
            icon: const Icon(Icons.attach_file, size: 18),
            label: const Text('ファイルを添える（PDF・画像など）'),
            onPressed: locked || busy ? null : _pickAttachment,
          ),
        if (attachment case final file?)
          if (HubImageSource.picked(widget.controller, file) case final image?)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: HubImage(
                controller: widget.controller,
                source: image,
                maxHeight: 160,
              ),
            ),
        if (attachment != null)
          fieldNote(
            context,
            'ファイルはMac miniのVault（05_files）に置き、資料棚から開けます。中身はAIへ渡さず、AIが読むのはメモの本文だけです。何のファイルかを本文に書いておくと探しやすくなります（空ならファイル名を本文にします）。',
            key: const Key('capture-attachment-note'),
          )
        else if (_lostAttachment case final name? when !locked)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: NoticeBox(
              name == widget.refused?.fileName
                  ? '前の依頼に添えたファイル（$name）は、引き継げません。添える場合は、元のファイルを選び直してください。選び直さずに送ると、前の依頼は、片付けずに残します。'
                  : '書きかけで選んでいたファイル（$name）は戻せません。添える場合は選び直してください。',
              key: const Key('capture-attachment-lost'),
            ),
          ),
      ],
    ),
  );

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

  Widget _referenceChooser(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      CheckboxListTile(
        key: const Key('capture-reference'),
        contentPadding: EdgeInsets.zero,
        visualDensity: formTileDensity,
        horizontalTitleGap: formTileGap,
        controlAffinity: ListTileControlAffinity.leading,
        value: reference,
        // ファイルを添えたメモは、必ず資料として保存する。
        onChanged: locked || attachment != null
            ? null
            : (v) {
                _update(() => reference = v ?? false);
                _schedulePersist();
              },
        title: Text('資料として保存', style: formTileTitle(context)),
        subtitle: Text(
          attachment != null
              ? 'ファイルを添えたメモは資料として保存します。'
              : 'AIの分類に関係なく、資料棚に載せます。アイデアや、やることの候補としては扱いません。',
        ),
      ),
      if (_canAttach) _attachmentChooser(context),
      if (reference) ...[
        const SizedBox(height: 12),
        TextField(
          key: const Key('capture-reference-title'),
          controller: referenceTitle,
          enabled: !locked,
          // 上限は本体と同じくUTF-16の長さで数える（絵文字は2と数える）。超えた分は保存の前に知らせる。
          buildCounter:
              (
                context, {
                required currentLength,
                required isFocused,
                maxLength,
              }) => Text(
                '${referenceTitle.text.trim().length}/$_referenceTitleMax',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          decoration: const InputDecoration(
            labelText: '資料の名前（任意）',
            helperText: '空のままなら、AIが読み取った要約を資料の名前にします。後から変えられます。',
            helperMaxLines: 3,
          ),
        ),
      ],
    ],
  );
}
