import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../labels.dart';
import '../parts.dart';
import 'hub_view.dart';

/// プロジェクトの「現在地」に出す、本人が書いた文（書いた日・書き直しの促し・反映待ち）。
extension OwnCurrentRows on HubViewState {
  List<Widget> ownCurrentRows(HubProject project) {
    final current = project.ownCurrent,
        pending = repo.pendingCurrentOf(project.id),
        theme = Theme.of(context);
    return [
      if (pending != null)
        Padding(
          key: const Key('own-current-pending'),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in pending.lines)
                Text(line, style: const TextStyle(fontSize: 15, height: 1.6)),
              Text(
                '${pending.lines.isEmpty ? '書いた現在地を下げる依頼・' : ''}反映待ち（${intakeStateLabel(pending.state)}）',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      if (current != null)
        Padding(
          key: const Key('own-current'),
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '自分で書いた・${dayLabel(current.writtenOn)}',
                key: const Key('own-current-date'),
                style: theme.textTheme.bodySmall,
              ),
              for (final line in current.lines)
                Text(line, style: const TextStyle(fontSize: 15, height: 1.6)),
              if (staleCurrentRecords(repo, project) case final count?)
                Text(
                  'この後にメモが$count件あります。今の現在地に書き直しますか。',
                  key: const Key('own-current-stale'),
                  style: noteStyle(context),
                ),
            ],
          ),
        ),
    ];
  }
}

/// 書き直しを促すときの、現在地を書いた後の記録の数。促さないならnull。
int? staleCurrentRecords(HubRepository repo, HubProject project) {
  final current = project.ownCurrent,
      limits = repo.intakeFeatures.projectCurrentLimits;
  if (current == null ||
      limits == null ||
      project.merged ||
      repo.pendingCurrentOf(project.id) != null) {
    return null;
  }
  final count = repo.recordsSinceCurrent(project.id, current);
  return projectCurrentStale(
        current.writtenOn,
        hubToday(),
        count,
        days: limits.staleDays,
      )
      ? count
      : null;
}

/// 日付を「12月27日」の形で示す（今年でなければ年も付ける）。
String dayLabel(String date) {
  final parts = date.split('-').map(int.parse).toList();
  return '${date.substring(0, 4) == hubToday().substring(0, 4) ? '' : '${parts[0]}年'}${parts[1]}月${parts[2]}日';
}
