import 'package:flutter/material.dart';
import '../../core/models.dart';
import '../parts.dart';

/// 1日の区切り（何時までを前の日の続きとして数えるか）を選ぶ。選んだ時刻を返し、やめたらnull。
class DayStartDialog extends StatefulWidget {
  const DayStartDialog({
    super.key,
    required this.current,
    required this.pending,
  });
  final int current;

  /// 前に選んだ変更が、まだ本体に反映されていない。
  final bool pending;
  @override
  State<DayStartDialog> createState() => _DayStartDialogState();
}

class _DayStartDialogState extends State<DayStartDialog> {
  late int hour = widget.current;

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('day-start-dialog'),
    title: const Text('1日の区切り'),
    onClose: () => Navigator.pop(context),
    content: SizedBox(
      width: 460,
      child: DialogScroll(
        child: RadioGroup<int>(
          groupValue: hour,
          onChanged: (v) => setState(() => hour = v ?? hour),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '選んだ時刻までは、前の日の続きとして数えます。今日の期日・繰り返し・「今日を締める」・「記録」のカレンダーなどに効き、'
                '同じVaultを使うMacとAndroid、Mac miniの本体でそろいます。時刻の表示は変わりません。\n'
                'ほかの端末のアプリが古い版のままなら、先に更新してください。',
              ),
              const SizedBox(height: 8),
              for (var h = 0; h <= dayStartMax; h++)
                RadioListTile<int>(
                  key: Key('day-start-$h'),
                  value: h,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    '${dayStartLabel(h)}${h == dayStartDefault ? '（はじめの設定）' : ''}',
                  ),
                ),
              if (widget.pending) ...[
                const SizedBox(height: 8),
                Text(
                  '前に選んだ変更が、Mac miniの反映を待っています。',
                  style: noteStyle(context),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('やめる'),
      ),
      FilledButton(
        key: const Key('day-start-submit'),
        onPressed: hour == widget.current
            ? null
            : () => Navigator.pop(context, hour),
        child: const Text('この時刻にする'),
      ),
    ],
  );
}
