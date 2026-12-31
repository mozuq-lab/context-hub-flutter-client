import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/periods.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart' show keptNotice, requestNotice, restoredNotice;

/// 月・年のひとことを書く（書き直す・消す）。結果は整えたひとこと（空文字は消す）。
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
          onPressed: () => Navigator.pop(context, ''),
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
            : () => Navigator.pop(context, _text),
        child: const Text('残す'),
      ),
    ],
  );
}

String _kept(String period) => 'period-note/$period';

/// 書いたひとことを残しておき、次に開いたときに戻す（送れなかったときと、送った依頼を取り消したとき）。
void keepPeriodNote(
  HubController c,
  String? vault,
  String period,
  String text,
) => c.keepWritten(vault, _kept(period), text);

/// 月・年のひとことを書いて依頼する。保存の前に秘密情報らしい文字列を確かめる。保存できなければ、書いた文のまま開き直す
/// （保存している間に画面を移っていたら、次に開いたときに戻す）。
Future<void> editPeriodNote(
  BuildContext context,
  HubController c,
  String period,
) async {
  final repo = c.repository, limits = repo?.intakeFeatures.periodReview;
  if (repo == null || limits == null) return;
  final vault = c.location?.identity, to = NoticeTarget(context);
  var initial =
      c.takeWritten<String>(_kept(period)) ?? repo.periodNotes[period];
  while (true) {
    if (!context.mounted) return;
    // 断られて開き直すときは、別の端末で書き直された今のひとことを示す。
    final latest = c.repository ?? repo,
        current = latest.periodNotes[period],
        seen = latest.lastPeriodNoteIds[period];
    final value = await showDialog<String>(
      context: context,
      // 書きかけのひとことを、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => PeriodNoteDialog(
        period: period,
        limits: limits,
        current: current,
        initial: initial,
      ),
    );
    if (value == null || !context.mounted) return;
    initial = value;
    String? note;
    if (value.isNotEmpty) {
      note = await checkSecretsBeforeSave(
        context,
        value,
        secrets: repo.secretPolicy,
      );
      if (!context.mounted) return;
      if (note == null) continue;
      if (!validPeriodNote(note, limits)) {
        notice(context, '伏せ字にすると${limits.noteMaxChars}文字を超えます。ひとことを短くしてください。');
        continue;
      }
    }
    try {
      final result = await c.requestPeriodNote(period, note, seen: seen);
      return to.show(
        (at) => requestNotice(
          at,
          c,
          result,
          note == null
              ? '${periodLabel(period)}のひとことを消しました。'
              : '${periodLabel(period)}のひとことを残しました。',
          written: note != null,
          undone: note == null
              ? null
              : () {
                  keepPeriodNote(c, vault, period, value);
                  return restoredNotice;
                },
        ),
      );
    } catch (e) {
      // 書いたひとことを失わないよう、理由を示してから同じ内容で開き直す（消すときは書いたものがないので閉じる）。
      if (value.isEmpty) return to.failure(e);
      if (!context.mounted) {
        keepPeriodNote(c, vault, period, value);
        return to.say('${HubController.message(e)}$keptNotice');
      }
      to.failure(e);
    }
  }
}
