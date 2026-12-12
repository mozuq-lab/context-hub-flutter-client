import 'package:flutter/material.dart';
import 'package:unorm_dart/unorm_dart.dart' as unicode;

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';

/// 記録の「また読む日」と、任意のひとことを入力する。結果の`note`がnullならひとことなし。
/// [current]は今付いている予約（なければnull。付け直すときは日とひとことを引き継ぐ）。
class RevisitDialog extends StatefulWidget {
  const RevisitDialog({
    super.key,
    required this.title,
    this.current,
    this.noteMaxChars = revisitNoteChars,
  });
  final String title;
  final RecordRevisit? current;

  /// ひとことの文字数の上限（本体の`record_revisits.note_max_chars`）。
  final int noteMaxChars;

  @override
  State<RevisitDialog> createState() => _RevisitDialogState();
}

class _RevisitDialogState extends State<RevisitDialog> {
  late final note = TextEditingController(text: widget.current?.note ?? ''),
      on = TextEditingController(
        text: widget.current == null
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
                    ActionChip(
                      key: Key('revisit-on-$days'),
                      label: Text(label),
                      onPressed: () => setState(
                        () => on.text = addScheduleDays(hubToday(), days),
                      ),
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
                'その日になると、ホームの「今日読み返す」に出ます。「読んだ」を押すか日を進めるまで残ります。',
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
              ? () => Navigator.pop(context, (on: onValue, note: noteValue))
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
  final repo = c.repository;
  if (repo == null) return;
  final max =
      repo.intakeFeatures.revisitLimits?.noteMaxChars ?? revisitNoteChars;
  final current = repo.revisitOf(inputId);
  final value = await showDialog<({String on, String? note})>(
    context: context,
    builder: (_) =>
        RevisitDialog(title: title, current: current, noteMaxChars: max),
  );
  if (value == null || !context.mounted) return;
  var note = value.note;
  if (note != null) {
    note = await checkSecretsBeforeSave(
      context,
      note,
      secrets: repo.secretPolicy,
    );
    if (note == null || !context.mounted) return;
    if (!validRevisitNote(note, max)) {
      notice(context, '伏せ字にすると$max文字を超えます。ひとことを短くしてください。');
      return;
    }
  }
  await sendRecordRevisit(
    context,
    c,
    inputId,
    on: value.on,
    note: note,
    saved: '読み返す日（${value.on}）の依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

/// 「また読む日」の依頼を保存し、結果を知らせる。[on]がnullなら外す（[reason]は`read`か`cancelled`）。
Future<void> sendRecordRevisit(
  BuildContext context,
  HubController c,
  String inputId, {
  required String? on,
  String? note,
  String? reason,
  required String saved,
}) async {
  try {
    final result = await c.requestRecordRevisit(
      inputId,
      on: on,
      note: note,
      reason: reason,
    );
    if (context.mounted) {
      notice(
        context,
        result.saved ? saved : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
      );
    }
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}
