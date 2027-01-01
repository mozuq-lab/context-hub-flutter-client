import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/periods.dart';
import '../../core/rebase.dart';
import '../parts.dart';
import '../send_written.dart';

/// 書いたひとこと（空文字は消す）と、書いたときに見ていたひとこと（なければnull）。
typedef PeriodNoteEdit = Edit<String?, String>;

/// 月・年のひとことを書く（書き直す・消す）。結果は[PeriodNoteEdit]。
class PeriodNoteDialog extends StatefulWidget {
  const PeriodNoteDialog({
    super.key,
    required this.period,
    required this.limits,
    required this.current,
    required this.initial,
  });
  final String period;
  final PeriodReviewLimits limits;

  /// 今のひとこと（あれば「消す」を出す）と、入力欄の初めの文。
  final String? current, initial;
  @override
  State<PeriodNoteDialog> createState() => _PeriodNoteDialogState();
}

class _PeriodNoteDialogState extends State<PeriodNoteDialog> {
  late final note = TextEditingController(text: widget.initial ?? '');

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  String? get _text => normalizeDayNote(note.text);
  String? get _problem {
    final text = _text, limits = widget.limits;
    if (text == null || validPeriodNote(text, limits)) return null;
    if (text.split('\n').length > limits.noteMaxLines) {
      return '${limits.noteMaxLines}行以内にしてください。';
    }
    if (text.length > limits.noteMaxChars) {
      return '${limits.noteMaxChars}文字以内にしてください。';
    }
    return '使えない文字が含まれています。';
  }

  void _close(String text) => Navigator.pop<PeriodNoteEdit>(context, (
    seen: widget.current,
    next: text,
  ));

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('period-note-dialog'),
    title: Text('${periodLabel(widget.period)}のひとこと'),
    onClose: () => Navigator.pop(context),
    content: SizedBox(
      width: 520,
      child: DialogScroll(
        child: TextField(
          key: const Key('period-note-input'),
          controller: note,
          autofocus: true,
          minLines: 2,
          maxLines: null,
          decoration: InputDecoration(
            labelText: 'どんな${isYearPeriod(widget.period) ? '年' : '月'}だった？',
            counterText: '${_text?.length ?? 0}/${widget.limits.noteMaxChars}',
            errorText: _problem,
            errorMaxLines: 2,
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          key: const Key('period-note-clear'),
          onPressed: () => _close(''),
          child: const Text('消す'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('やめる'),
      ),
      FilledButton(
        key: const Key('period-note-submit'),
        onPressed: _text == null || _problem != null || _text == widget.current
            ? null
            : () => _close(_text!),
        child: const Text('残す'),
      ),
    ],
  );
}

/// 書いたひとことを残すときの名前（[sendWritten]・[keepUndone]。残すものは[PeriodNoteEdit]）。
String periodNoteName(String period) => 'period-note/$period';

/// 月・年のひとことを書いて依頼する。保存の前に秘密情報らしい文字列を確かめる。
Future<void> editPeriodNote(
  BuildContext context,
  HubController c,
  String period,
) async {
  final limits = c.repository?.intakeFeatures.periodReview;
  if (limits == null) return;
  // 開くたびに控える、いまのひとことの記録（書いている間に、別の端末で書き直されていたら、送る前に知らせる）。
  String? seen;
  await sendWritten<PeriodNoteEdit>(
    context,
    c,
    name: periodNoteName(period),
    form: (written) {
      final repo = c.repository!, current = repo.periodNotes[period];
      seen = repo.lastPeriodNoteIds[period];
      return PeriodNoteDialog(
        period: period,
        limits: limits,
        current: current,
        initial: written?.next ?? current,
      );
    },
    hasWords: (edit) => edit.next.isNotEmpty,
    // 別の端末で書き直されていたら、その文を読んでから、書いた内容で書き直すかを決めてもらう。
    since: (edit) => rewrittenElsewhere(
      '今のひとこと',
      edit.seen,
      edit.next,
      c.repository?.periodNotes[period],
    ),
    check: (context, edit) => checkWords(
      context,
      c,
      edit,
      edit.next.isEmpty ? null : edit.next,
      put: (note) => (seen: edit.seen, next: note),
      fits: (note) => validPeriodNote(note, limits),
      over: '伏せ字にすると${limits.noteMaxChars}文字を超えます。ひとことを短くしてください。',
    ),
    send: (edit) => c.requestPeriodNote(
      period,
      edit.next.isEmpty ? null : edit.next,
      seen: seen,
    ),
    saved: (edit) =>
        '${periodLabel(period)}のひとことを${edit.next.isEmpty ? '消しました' : '残しました'}。',
  );
}
