part of '../capture_dialog.dart';

/// ひな形の差し込みと編集。
extension _CaptureTemplates on _CaptureDialogState {
  /// ひな形を本文へ差し込む。本文が空なら全体、空でなければ末尾へ足す。
  void _applyTemplate(MemoTemplate template) {
    final next = insertTemplate(text.text, template.body);
    if (next.text.length > _CaptureForm._memoChars) {
      _tell(() => error = 'ひな形を差し込むと8000文字を超えます。本文を短くしてください。');
      return;
    }
    final preset = template.projects[widget.controller.location?.identity];
    final projects = widget.controller.repository?.projects ?? const {};
    _update(() {
      error = null;
      // 差し込んだところが見えるように、「ほか」を畳む。
      _more = false;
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
      }
    });
    _textFocus.requestFocus();
    _schedulePersist();
  }

  Widget _templateChoices() => HubChoiceRow([
    for (final t in _templates)
      (
        key: Key('template-item-${t.id}'),
        label: t.name,
        onPressed: () => _applyTemplate(t),
      ),
    (
      key: const Key('template-manage'),
      label: _templates.isEmpty ? 'ひな形を作る…' : '編集…',
      onPressed: _manageTemplates,
    ),
  ]);

  Future<void> _manageTemplates() async {
    await showDialog<void>(
      context: context,
      builder: (_) => TemplateManagerDialog(controller: widget.controller),
    );
    final next = await widget.controller.templates.list();
    if (mounted) _update(() => _templates = next);
  }
}
