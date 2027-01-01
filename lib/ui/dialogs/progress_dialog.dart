import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/rebase.dart';
import '../labels.dart' show dayOffsetLabel;
import '../parts.dart';

/// 書き直した、取りかかり中の印（始めた日と、どこまで進んだかのひとこと）と、書いたときに見ていた項目。
typedef ProgressEdit = Edit<NowItemRef, ProgressMark>;

/// 書き直した欄だけを、その後に別の端末などで変わった、今の項目[now]の印に重ねる。
ProgressMark rebaseProgress(ProgressEdit edit, NowItemRef now) => rebaseFields(
  edit.seen.progressMark,
  edit.next,
  now.progressMark,
  (seen, next, now) => (
    since: rebaseValue(seen.since, next.since, now.since),
    note: rebaseValue(seen.note, next.note, now.note),
  ),
);

/// 取りかかり中の印の、どこまで進んだかのひとことと始めた日を入力する。結果は[ProgressEdit]。
/// ひとこと（note）がnullならひとことを外す。印を付けていない項目では、始めた日の既定は今日。
class ProgressDialog extends StatefulWidget {
  const ProgressDialog({
    super.key,
    required this.item,
    this.initial,
    this.noteMaxChars = progressNoteChars,
  });
  final NowItemRef item;

  /// 最初に入れておく、前に書いた内容（`sendWritten`）。nullなら項目の今の内容。
  final ProgressMark? initial;

  /// ひとことの文字数の上限（本体の`item_progress.note_max_chars`）。
  final int noteMaxChars;
  @override
  State<ProgressDialog> createState() => _ProgressDialogState();
}

class _ProgressDialogState extends State<ProgressDialog> {
  late final ProgressMark _start =
      widget.initial ??
      widget.item.progressMark ??
      (since: hubToday(), note: null);
  late final note = TextEditingController(text: _start.note ?? ''),
      since = TextEditingController(text: _start.since);

  @override
  void dispose() {
    note.dispose();
    since.dispose();
    super.dispose();
  }

  String? get noteValue => note.text.trim().isEmpty ? null : note.text.trim();
  String? get noteProblem {
    final v = noteValue;
    return v == null || validProgressNote(v, widget.noteMaxChars)
        ? null
        : '1行・${widget.noteMaxChars}文字以内で入力してください。';
  }

  String? get sinceProblem {
    final v = since.text.trim();
    if (!validScheduleDate(v)) return 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
    return v.compareTo(hubToday()) > 0 ? '始めた日に先の日付は付けられません。' : null;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item,
        valid = noteProblem == null && sinceProblem == null,
        next = (since: since.text.trim(), note: noteValue);
    return HubAlertDialog(
      key: const Key('progress-dialog'),
      title: Text(item.progressing ? 'どこまで進んだかを書く' : '取りかかる'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.shown,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 16),
              TextField(
                key: const Key('progress-note'),
                controller: note,
                autofocus: true,
                decoration: InputDecoration(
                  // 本体と同じく、絵文字などはUTF-16の長さで数える（maxLengthは見た目の文字数で数えるため使わない）。
                  counterText:
                      '${note.text.trim().length}/${widget.noteMaxChars}',
                  labelText: 'どこまで進んだか（任意）',
                  hintText: '例: 見積もりの表は半分まで。残りは単価の確認',
                  helperText: '次に手を付けるときの自分へのメモです。AIに渡す文章には載りません。',
                  helperMaxLines: 3,
                  errorText: noteProblem,
                  suffixIcon: note.text.isEmpty
                      ? null
                      : IconButton(
                          key: const Key('progress-note-clear'),
                          tooltip: '消す',
                          icon: const Icon(Icons.clear),
                          onPressed: () => setState(note.clear),
                        ),
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              TextField(
                key: const Key('progress-since'),
                controller: since,
                decoration: InputDecoration(
                  labelText: '始めた日',
                  hintText: 'YYYY-MM-DD',
                  errorText: sinceProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final (label, days) in const [
                    ('今日', 0),
                    ('昨日', -1),
                    ('3日前', -3),
                    ('1週間前', -7),
                  ])
                    if (addScheduleDays(hubToday(), days) case final day)
                      ActionChip(
                        key: Key('progress-since-$days'),
                        label: Text(dayOffsetLabel(label, days)),
                        onPressed: () => setState(() => since.text = day),
                      ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '取りかかり中の項目は、「次の一手」の「取りかかり中」と「今日」の「続きから」に並びます。終えたら「完了にする」、手を止めるなら「取りかかり中をやめる」を選んでください。',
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
          key: const Key('progress-submit'),
          onPressed: valid && next != item.progressMark
              ? () => Navigator.pop<ProgressEdit>(context, (
                  seen: item,
                  next: next,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}
