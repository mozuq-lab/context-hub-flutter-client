part of 'record_list.dart';

/// 本人の一覧を利用中の記録。切り替え中も、検査を終えた一式だけから今の項目を引く。
extension _WorkRecords on RecordBook {
  Iterable<NextRow> _workNow(
    String kind,
    bool Function(String) here,
    bool Function(String) has, {
    bool held = false,
  }) sync* {
    final index = workIndex;
    if (index == null) return;
    for (final item in held ? index.held : index.open) {
      final scope = item['project_id'] as String? ?? unassignedScope;
      if (item['kind'] != kind || !here(scope) || !has(item['text'])) continue;
      yield NextRow(
        id: item['item_id'],
        scope: scope,
        project: repo.projects[scope],
        section: kind == 'task' ? 'next' : 'open',
        text: item['text'],
      );
    }
  }

  Iterable<RecordEntry> _workEntries() sync* {
    final index = workIndex;
    if (index == null) return;
    final covered = <String>{};
    for (final event in index.allEvents()) {
      final d = event.decision;
      final kind = switch (event.action) {
        'complete' => RecordKind.done,
        'record_decision' || 'decide' || 'judgment' =>
          index.activeIds.contains(d?['decision_id'])
              ? RecordKind.decided
              : RecordKind.history,
        'legacy' ||
        'report' ||
        'close' ||
        'skip' ||
        'exclude' ||
        'reopen' ||
        'withdraw' ||
        'reconsider' ||
        'undo_accept' => RecordKind.history,
        _ => null,
      };
      if (kind == null || !covered.add(event.id)) continue;
      final source = d ?? event.item;
      if (source == null) continue;
      final origin =
          d?['legacy_judgment'] ??
          index.legacyReports[d?['legacy_resolution_id']] ??
          d;
      final project = source['project_id'];
      yield RecordEntry(
        id: 'work:${event.id}',
        kind: kind,
        text: event.text,
        question: d?['conclusion'] == null
            ? null
            : origin?['question'] ?? index.items[d?['item_id']]?['text'],
        at: event.at ?? dayBegins(event.date),
        places: project == null ? const [] : [project],
        event: event,
      );
    }
    // 移行されなかった旧報告も当時の文を読めるようにする。同じ文の別件を消さない。
    for (final d in repo.doneItems.reversed) {
      if (!covered.contains(d.id)) yield _doneEntry(d);
    }
  }

  // 旧方式で推定した定例の回や完了を足し直さず、1日分の表示と同じ単位で数える。
  Map<String, int> _countWorkDays() {
    final days = <String, int>{};
    for (final day in repo.dayDates) {
      final view = repo.dayView(day);
      final n = (view.close == null ? 0 : 1) + (view.weeklyReview ? 1 : 0);
      if (n > 0) days[day] = n;
    }
    for (final entry in entries) {
      if (entry.record != null) continue;
      if (entry.day case final day?) days[day] = (days[day] ?? 0) + 1;
    }
    return days;
  }
}
