import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../parts.dart';
import 'preset_date_field.dart';

/// 再開を考える日の欄。休止にするとき（状態の変更）と、休止中の見直しで使う。
class ProjectResumeDateField extends StatelessWidget {
  const ProjectResumeDateField({
    super.key,
    required this.value,
    required this.limits,
    required this.onChanged,
    this.label = 'また始めるかを考える日（任意）',
  });
  final String? value;
  final ProjectResumeLimits limits;
  final ValueChanged<String?> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) => PresetDateField(
    prefix: 'project-resume',
    value: value,
    months: limits.months,
    maxDays: limits.maxDays,
    onChanged: onChanged,
    label: label,
    help: 'また始めるかを考える日',
    noneLabel: '日を決めない',
    note: 'この日に「確認」と週次レビューで、また始めるか・まだ休むか・完了にするかを聞きます。自動では始めません。',
  );
}

/// 休止中のプロジェクトを「まだ休む」と見直すとき、次に再開を考える日を選ぶ。
/// 決めたら`(on: 選んだ日かnull)`を返し、やめたらnull。
class ProjectRestDialog extends StatefulWidget {
  const ProjectRestDialog({
    super.key,
    required this.title,
    required this.limits,
    this.current,
    this.reviewedToday = false,
  });
  final String title;
  final ProjectResumeLimits limits;

  /// 今決めてある再開を考える日。
  final String? current;

  /// 今日すでに見直しているか（日を変えない見直しは重ねて送れない）。
  final bool reviewedToday;

  @override
  State<ProjectRestDialog> createState() => _ProjectRestDialogState();
}

class _ProjectRestDialogState extends State<ProjectRestDialog> {
  // 日が来た後は、次の日を選び直す（過ぎた日を選んだままにしない）。
  late String? on =
      widget.current != null && widget.current!.compareTo(hubToday()) > 0
      ? widget.current
      : null;

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('project-rest-dialog'),
    title: const Text('まだ休む'),
    onClose: () => Navigator.pop(context),
    content: SizedBox(
      width: 520,
      child: DialogScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.title),
            const SizedBox(height: 8),
            const Text('休んだまま、今日見直したと記録するよう依頼します。次に、また始めるかを考える日を決めておけます。'),
            const SizedBox(height: 16),
            ProjectResumeDateField(
              value: on,
              limits: widget.limits,
              label: '次に、また始めるかを考える日（任意）',
              onChanged: (v) => setState(() => on = v),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('キャンセル'),
      ),
      FilledButton(
        key: const Key('project-rest-submit'),
        onPressed: widget.reviewedToday && on == widget.current
            ? null
            : () => Navigator.pop(context, (on: on)),
        child: const Text('記録を依頼'),
      ),
    ],
  );
}
