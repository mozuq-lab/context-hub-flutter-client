import 'package:flutter/material.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../labels.dart' show dayOffsetLabel;
import '../parts.dart';
import '../send_written.dart';
import '../undo.dart';

/// 読み返す日と、任意のひとこと。
typedef RevisitInput = ({String on, String? note});

/// 記録の「また読む日」と、任意のひとことを入力する。結果の`note`がnullならひとことなし。
/// [current]は今付いている予約（なければnull。付け直すときは日とひとことを引き継ぐ）。
class RevisitDialog extends StatefulWidget {
  const RevisitDialog({
    super.key,
    required this.title,
    this.current,
    this.initial,
    this.noteMaxChars = revisitNoteChars,
  });
  final String title;
  final RecordRevisit? current;

  /// 最初に入れておく、前に書いた内容（[sendWritten]）。
  final RevisitInput? initial;

  /// ひとことの文字数の上限（本体の`record_revisits.note_max_chars`）。
  final int noteMaxChars;

  @override
  State<RevisitDialog> createState() => _RevisitDialogState();
}

class _RevisitDialogState extends State<RevisitDialog> {
  late final note = TextEditingController(
        text: widget.initial == null
            ? widget.current?.note ?? ''
            : widget.initial!.note ?? '',
      ),
      on = TextEditingController(
        text: widget.initial != null
            ? widget.initial!.on
            : widget.current == null
            ? addScheduleDays(hubToday(), 7)
            // その日が来た予約を付け直すときは、明日を既定にする（日を進める）。
            : widget.current!.on!.compareTo(hubToday()) <= 0
            ? addScheduleDays(hubToday(), 1)
            : widget.current!.on!,
      );

  @override
  void dispose() {
    note.dispose();
    on.dispose();
    super.dispose();
  }

  // 本体と同じくNFCにそろえる（変わっていないかを本体と同じ形で比べるため）。
  String? get noteValue =>
      note.text.trim().isEmpty ? null : unicode.nfc(note.text.trim());
  String? get noteProblem {
    final v = noteValue;
    return v == null || validRevisitNote(v, widget.noteMaxChars)
        ? null
        : '1行・${widget.noteMaxChars}文字以内で入力してください。';
  }

  String? get onProblem {
    final v = on.text.trim();
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
    return v.compareTo(hubToday()) <= 0 ? '明日以降の日を選んでください。' : null;
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current,
        onValue = on.text.trim(),
        valid = noteProblem == null && onProblem == null,
        changed =
            current == null ||
            current.on != onValue ||
            current.note != noteValue;
    return HubAlertDialog(
      key: const Key('revisit-dialog'),
      title: Text(current == null ? 'また読む日を付ける' : '読み返す日を変える'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('revisit-on'),
                controller: on,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '読み返す日',
                  hintText: 'YYYY-MM-DD',
                  errorText: onProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (label, days) in const [
                    ('明日', 1),
                    ('3日後', 3),
                    ('1週間後', 7),
                    ('2週間後', 14),
                    ('1か月後', 30),
                  ])
                    if (addScheduleDays(hubToday(), days) case final day)
                      ActionChip(
                        key: Key('revisit-on-$days'),
                        label: Text(dayOffsetLabel(label, days)),
                        onPressed: () => setState(() => on.text = day),
                      ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('revisit-note'),
                controller: note,
                decoration: InputDecoration(
                  // 本体と同じく、絵文字などはUTF-16の長さで数える（maxLengthは見た目の文字数で数えるため使わない）。
                  counterText:
                      '${note.text.trim().length}/${widget.noteMaxChars}',
                  labelText: 'なぜ読み返すか（任意）',
                  hintText: '例: 来月の見積もりの前に条件を確かめる',
                  errorText: noteProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              Text(
                'その日になると、「確認」に出ます。「読んだ」を押すか日を進めるまで残ります。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('revisit-submit'),
          onPressed: valid && changed
              ? () => Navigator.pop<RevisitInput>(context, (
                  on: onValue,
                  note: noteValue,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 記録に「また読む日」を付ける・付け直す（ひとことは保存の前に秘密情報らしい文字列を確かめる）。
Future<void> pickRecordRevisit(
  BuildContext context,
  HubController c,
  String inputId,
  String title,
) async {
  if (c.repository == null) return;
  final max =
      c.repository!.intakeFeatures.revisitLimits?.noteMaxChars ??
      revisitNoteChars;
  await sendWritten<RevisitInput>(
    context,
    c,
    name: 'revisit/$inputId',
    form: (written) => RevisitDialog(
      title: title,
      current: c.repository?.revisitOf(inputId),
      initial: written,
      noteMaxChars: max,
    ),
    hasWords: (input) => input.note != null,
    check: (context, input) => checkWords(
      context,
      c,
      input,
      input.note,
      put: (note) => (on: input.on, note: note),
      fits: (note) => validRevisitNote(note, max),
      over: '伏せ字にすると$max文字を超えます。ひとことを短くしてください。',
    ),
    send: (input) =>
        c.requestRecordRevisit(inputId, on: input.on, note: input.note),
    saved: (input) => '読み返す日（${input.on}）の依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

/// 「また読む日」を外す依頼（[reason]は、読んだ`read`か、取りやめた`cancelled`）を保存し、結果を「取り消す」と一緒に知らせる。
Future<void> clearRecordRevisit(
  BuildContext context,
  HubController c,
  String inputId, {
  required String reason,
  required String saved,
}) => sendRequest(
  context,
  c,
  () => c.requestRecordRevisit(inputId, on: null, reason: reason),
  saved,
);
