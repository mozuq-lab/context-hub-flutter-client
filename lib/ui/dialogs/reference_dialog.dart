import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/rebase.dart';
import '../../core/repository.dart';
import '../ask_before.dart';
import '../parts.dart';
import '../send_written.dart';
import '../undo.dart';

/// 資料に付けた名前（付けていなければnull）。
typedef ReferenceTitle = ({String? title});

/// 書いた名前と、書いたときに見ていた名前（資料にしていないメモならnull）。
typedef ReferenceTitleEdit = Edit<ReferenceTitle?, ReferenceTitle>;

/// 資料の名前を書く。空なら名前を付けず、AIの要約を資料の名前にする。結果は[ReferenceTitleEdit]。
class ReferenceTitleDialog extends StatefulWidget {
  const ReferenceTitleDialog({
    super.key,
    this.current,
    this.initial,
    this.aiSummary,
    this.max = referenceTitleChars,
    this.adding = false,
    this.secret,
  });

  /// 今の名前（付けていなければnull）と、入力欄の初めの文。
  final String? current, initial;
  final String? aiSummary;
  final int max;

  /// 名前に秘密情報らしい文字列があるか（なければ調べない）。
  final bool Function(String title)? secret;

  /// 資料にしていないメモを、名前を付けて加えるとき。
  final bool adding;
  @override
  State<ReferenceTitleDialog> createState() => _ReferenceTitleDialogState();
}

class _ReferenceTitleDialogState extends State<ReferenceTitleDialog> {
  late final text = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  String? get _title => switch (text.text.trim()) {
    '' => null,
    final title => title,
  };

  /// このままでは送れない訳。
  String? get _problem {
    final title = _title;
    if (title == null) return null;
    if (!validReferenceTitle(title, max: widget.max)) {
      return '1行・${widget.max}文字以内で書いてください。';
    }
    return widget.secret?.call(title) ?? false
        ? referenceTitleSecretMessage
        : null;
  }

  bool get _ready =>
      _problem == null && (widget.adding || _title != widget.current);

  void _submit() {
    if (!_ready) return;
    Navigator.pop<ReferenceTitleEdit>(context, (
      seen: widget.adding ? null : (title: widget.current),
      next: (title: _title),
    ));
  }

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('reference-dialog'),
    title: Text(widget.adding ? '資料に加える' : '資料の名前を変える'),
    onClose: () => Navigator.pop(context),
    content: SizedBox(
      width: 520,
      child: DialogScroll(
        child: TextField(
          key: const Key('reference-title-field'),
          controller: text,
          autofocus: true,
          decoration: InputDecoration(
            labelText: '資料の名前（任意）',
            helperText: widget.aiSummary == null
                ? '空のままなら、AIが読み取った要約を資料の名前にします。'
                : '空のままなら、AIの要約（${widget.aiSummary}）を資料の名前にします。',
            helperMaxLines: 5,
            // 上限は本体と同じくUTF-16の長さで数える（絵文字は2と数える）。
            counterText: '${_title?.length ?? 0}/${widget.max}',
            errorText: _problem,
            errorMaxLines: 5,
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('やめる'),
      ),
      FilledButton(
        key: const Key('reference-title-save'),
        onPressed: _ready ? _submit : null,
        child: Text(widget.adding ? '加える' : '変える'),
      ),
    ],
  );
}

/// 資料の名前を変える（資料にしていないメモなら、名前を付けて資料に加える）。
Future<void> renameReference(
  BuildContext context,
  HubController c,
  String inputId,
) async {
  await sendWritten<ReferenceTitleEdit>(
    context,
    c,
    name: 'reference/$inputId',
    form: (written) {
      final repo = c.repository!, entry = repo.referenceEntryOf(inputId);
      return ReferenceTitleDialog(
        current: entry?.title,
        initial: written == null ? entry?.title : written.next.title,
        aiSummary: entry?.aiSummary,
        max: repo.intakeFeatures.referenceTitleMax ?? referenceTitleChars,
        adding: entry == null,
        secret: repo.secretInReferenceTitle,
      );
    },
    hasWords: (edit) =>
        edit.next.title != null && edit.next.title != edit.seen?.title,
    since: (edit) => rewrittenElsewhere(
      '今の名前',
      edit.seen?.title,
      edit.next.title,
      c.repository?.referenceEntryOf(inputId)?.title,
    ),
    send: (edit) => c.requestReferenceMark(
      inputId,
      'add',
      title: edit.next.title,
      seen: edit.seen,
    ),
    saved: (edit) => edit.seen == null
        ? '資料に加えます。Mac miniで処理されると、「資料」に並びます。'
        : '資料の名前を変えます。Mac miniで処理されると反映されます。',
  );
}

/// 資料から外す。メモは残り、いつでも戻せるので、完了の前に確かめる設定のときだけ先に聞く。
Future<void> removeReference(
  BuildContext context,
  HubController c,
  String inputId,
  String label,
) async {
  if (c.confirmComplete &&
      (!await askBefore(
            context,
            '資料から外す',
            '$label\n\nメモと、AIが読み取った内容は残ります。外した資料は、「外した資料」から戻せます。',
            '外す',
          ) ||
          !context.mounted)) {
    return;
  }
  await sendRequest(
    context,
    c,
    () => c.requestReferenceMark(inputId, 'remove'),
    '「${clip(label, 40)}」を、資料から外します。Mac miniで処理されると反映されます。',
  );
}

/// 外した資料[removed]を、外す前の名前で戻す。
Future<void> restoreReference(
  BuildContext context,
  HubController c,
  RemovedReference removed,
) => sendRequest(
  context,
  c,
  () => c.requestReferenceMark(removed.inputId, 'add', title: removed.title),
  '「${clip(removed.label, 40)}」を、資料に戻します。Mac miniで処理されると反映されます。',
);
