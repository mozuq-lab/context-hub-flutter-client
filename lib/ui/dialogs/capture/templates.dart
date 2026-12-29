part of '../capture_dialog.dart';

/// ひな形の差し込み・管理と、種類（メモ・作業要約）の切り替え。
extension _CaptureTemplates on _CaptureDialogState {
  /// ひな形を本文へ差し込む。本文が空なら全体、空でなければ末尾へ足す。
  void _applyTemplate(MemoTemplate template) {
    final next = insertTemplate(text.text, template.body);
    if (next.text.length > 8000) {
      _update(() => error = 'ひな形を差し込むと8000文字を超えます。本文を短くしてください。');
      return;
    }
    final preset = template.projects[widget.controller.location?.identity];
    final projects = widget.controller.repository?.projects ?? const {};
    _update(() {
      error = null;
      text.value = TextEditingValue(
        text: next.text,
        selection: TextSelection.collapsed(offset: next.cursor),
      );
      // ひな形の既定のプロジェクトは、未指定のときだけ使う（本人が選んだものを変えない）。
      // 項目についてのメモは項目の置き場に保存するので使わない（プロジェクト未定の項目が別のプロジェクトのメモになる）。
      if (widget.draft == null &&
          widget.about == null &&
          project == null &&
          preset != null &&
          projects.containsKey(preset)) {
        // 統合済みのプロジェクトが既定なら、統合先にする。
        project = projects[preset]!.mergeTarget ?? preset;
        _formGeneration++;
      }
    });
    _textFocus.requestFocus();
    _schedulePersist();
  }

  /// ひな形の見出しを本文へ差し込むメニュー。
  Widget _templateMenu(BuildContext context) => PopupMenuButton<String>(
    key: const Key('template-menu'),
    tooltip: 'ひな形の見出しを本文へ差し込む',
    onSelected: (id) {
      if (id == _CaptureDialogState._editTemplates) {
        _manageTemplates();
        return;
      }
      for (final t in _templates) {
        if (t.id == id) _applyTemplate(t);
      }
    },
    itemBuilder: (context) => [
      for (final t in _templates)
        PopupMenuItem(
          key: Key('template-item-${t.id}'),
          value: t.id,
          child: Text(t.name, overflow: TextOverflow.ellipsis),
        ),
      if (_templates.isNotEmpty) const PopupMenuDivider(),
      const PopupMenuItem(
        key: Key('template-manage'),
        value: _CaptureDialogState._editTemplates,
        child: Text('ひな形を編集…'),
      ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.playlist_add,
            size: 18,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(width: 6),
          Text(
            'ひな形',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
    ),
  );

  /// メモの種類の切り替え。ふつうのメモと、AIの作業の報告（作業要約）の2つを横に並べ、どちらか1つを選ぶ。
  Widget _kindChooser(BuildContext context) => SegmentedButton<String>(
    key: const Key('memo-kind'),
    showSelectedIcon: false,
    style: SegmentedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
    // 2つは同じ幅になる。狭い画面では印を外し、「AIの作業要約」が途中で折り返さないようにする。
    segments: [
      ButtonSegment(
        value: 'memo',
        icon: wideKindChooser(context)
            ? const Icon(Icons.edit_note, size: 18)
            : null,
        label: const Text('メモ', key: Key('memo-kind-memo')),
        tooltip: '思いつき・疑問・作業の記録など、ふつうはこちら',
      ),
      ButtonSegment(
        value: 'work-summary',
        icon: wideKindChooser(context)
            ? const Icon(Icons.smart_toy_outlined, size: 18)
            : null,
        label: const Text('AIの作業の記録', key: Key('memo-kind-work-summary')),
        tooltip: 'AIが書いた作業の報告を貼るとき（未検証として扱う）',
      ),
    ],
    selected: {kind},
    // ファイルを添えたメモは、種類を変えない（ファイルはメモにだけ添える）。
    onSelectionChanged: locked || attachment != null
        ? null
        : (v) {
            _update(() => kind = v.first);
            _schedulePersist();
          },
  );

  Future<void> _manageTemplates() async {
    await showDialog<void>(
      context: context,
      builder: (_) => TemplateManagerDialog(controller: widget.controller),
    );
    final next = await widget.controller.templates.list();
    if (mounted) _update(() => _templates = next);
  }
}
