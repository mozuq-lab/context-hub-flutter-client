import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/today.dart';
import '../hub/screen_head.dart' show monthDay;
import '../hub/session.dart';
import '../look/buttons.dart';
import '../look/field_name.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../parts.dart';

/// 今日を締める。今日できたこと（完了・解決にした項目と、書いたメモの数）と、今日やることの残りを確かめ、
/// 明日の自分へのひとこと（なくてもよい。[dayNoteLines]行・[dayNoteChars]文字まで）を書く。モデルは使わない。
///
/// 書いたものは[draft]に残す。結果は、「締める」ならtrue、「やめる」（書きかけを捨てる）ならfalse、
/// ほかの閉じ方（×・外側を押した・Escなど）ならnull。
class DayCloseDialog extends StatefulWidget {
  const DayCloseDialog({
    super.key,
    required this.day,
    required this.done,
    required this.memos,
    required this.remaining,
    required this.draft,
  });

  /// 締める日（YYYY-MM-DD）。夜ふけに締めるときに、どの日を締めるかが分かるよう、題に出す。
  final String day;
  final List<(String, NowItemRef)> done;
  final int memos;
  final List<TodayEntry> remaining;
  final DayCloseDraft draft;
  @override
  State<DayCloseDialog> createState() => _DayCloseDialogState();
}

class _DayCloseDialogState extends State<DayCloseDialog> {
  String? get error {
    final text = normalizeDayNote(widget.draft.note.text);
    if (text == null || validDayNote(text)) return null;
    if (text.split('\n').length > dayNoteLines) {
      return '$dayNoteLines行以内にしてください。';
    }
    if (text.length > dayNoteChars) return '$dayNoteChars文字以内にしてください。';
    return '使えない文字が含まれています。';
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        draft = widget.draft,
        sub = look.bodyStyle.copyWith(color: look.sub);
    Widget remaining(TodayEntry e) {
      final key = e.pick.itemKey,
          choice = HubSegments<bool>(
            key: Key('day-close-pick-${key.substring(0, 12)}'),
            name: 'day-close-pick-${key.substring(0, 12)}',
            label: '「${clip(e.text, 40)}」をどうするか',
            values: const [(false, '明日も'), (true, '外す')],
            selected: draft.drop.contains(key),
            onChanged: (drop) => setState(
              () => drop ? draft.drop.add(key) : draft.drop.remove(key),
            ),
          ),
          text = PhraseText(clip(e.text, 80), style: look.rowStyle);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: LayoutBuilder(
          // 幅が狭いときと文字を大きくしたときは、選ぶところを文の下に置く。
          builder: (context, box) =>
              box.maxWidth <
                  340 * MediaQuery.textScalerOf(context).scale(10) / 10
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [text, const SizedBox(height: 4), choice],
                )
              : Row(
                  children: [
                    Expanded(child: text),
                    const SizedBox(width: 16),
                    choice,
                  ],
                ),
        ),
      );
    }

    return HubAlertDialog(
      key: const Key('day-close-dialog'),
      title: Text('今日（${monthDay(widget.day)}）を締める'),
      onClose: () => Navigator.pop(context),
      asks: false,
      content: SizedBox(
        width: 640,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const HubSection('今日できたこと'),
              if (widget.done.isEmpty)
                Text('片付けたものは、まだありません。', style: sub)
              else
                for (final (where, item) in widget.done)
                  Padding(
                    key: Key('day-close-done-${item.key.substring(0, 12)}'),
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 25,
                          child: item.section == 'open'
                              ? const DiamondMark(DiamondState.sent)
                              : const RingMark(RingState.sent),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              text: clip(item.shown.trim(), 80),
                              style: look.rowStyle,
                              children: [
                                TextSpan(
                                  text: '\u2002$where',
                                  style: look.noteStyle,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              if (widget.memos > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '今日書いたメモ ${widget.memos}件',
                    key: const Key('day-close-memos'),
                    style: look.noteStyle,
                  ),
                ),
              if (widget.remaining.isNotEmpty) ...[
                const SizedBox(height: 22),
                const HubSection('残っているもの'),
                for (final e in widget.remaining) remaining(e),
              ],
              const SizedBox(height: 22),
              const HubSection('明日の自分へ', note: '書かなくてもかまいません'),
              const SizedBox(height: 6),
              FieldName(
                '明日の自分へのひとこと',
                controller: draft.note,
                child: TextField(
                  key: const Key('day-close-note'),
                  controller: draft.note,
                  minLines: 2,
                  maxLines: dayNoteLines + 1,
                  style: look.ownStyle(),
                  decoration: InputDecoration(
                    hintText: '明日の朝、最初に見たいひとこと',
                    hintStyle: look.rowStyle.copyWith(color: look.mute),
                    helperText: '$dayNoteLines行・$dayNoteChars文字まで',
                    errorText: error,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('day-close-cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('day-close-submit'),
          onPressed: error != null ? null : () => Navigator.pop(context, true),
          child: const Text('締める'),
        ),
      ],
    );
  }
}
