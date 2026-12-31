part of '../repository.dart';

/// 月と年のふりかえり（本体が`90_system/periods/`に書く月ごとのまとめ）と、本人のひとこと（`90_system/period-notes/`）の読み取り。
extension HubRepositoryPeriods on HubRepository {
  /// 月ごとのまとめとひとことを読む。対応前の本体（`intake-features.json`の`period_review`がない）では読まない。
  void _readPeriods() {
    final limits = intakeFeatures.periodReview;
    if (!intakeFeatures.periods || limits == null) return;
    final notes = <PeriodNote>[];
    for (final path in _files.keys) {
      final month = periodFilePattern.firstMatch(path)?[1],
          note = periodNoteFilePattern.firstMatch(path)?[1];
      if (month == null && note == null) continue;
      try {
        final record = JsonRecord.decode(_files[path]!);
        if (newerSchema(record.raw)) {
          _noteNewer(path);
        } else if (month != null) {
          _periodMonths[month] = PeriodSummary.read(
            record,
            month,
            longProgressDays: limits.longProgressDays,
          );
        } else {
          notes.add(readPeriodNote(record, note!));
        }
      } catch (error) {
        _problem(path, error);
      }
    }
    // 期間ごとに、最後の記録を有効とする（記録IDは作った順に並ぶ）。
    for (final n in notes..sort((a, b) => a.id.compareTo(b.id))) {
      _periodNoteIds.add(n.id);
      lastPeriodNoteIds[n.period] = n.id;
      if (n.note case final text?) {
        periodNotes[n.period] = text;
      } else {
        periodNotes.remove(n.period);
      }
    }
  }

  /// まとめのある月（古い順）。
  List<String> get periodMonths => _periodMonths.keys.toList()..sort();

  /// 月（YYYY-MM）か年（YYYY）のまとめ。記録のない期間は空のまとめを返す。
  PeriodSummary periodSummary(String period, {DateTime? now}) {
    final today = hubToday(now);
    return isYearPeriod(period)
        ? _periodYears['$period/$today'] ??= PeriodSummary.year(
            period,
            _periodMonths,
            today,
          )
        : _periodMonths[period] ??
              PeriodSummary(
                period: period,
                complete: period.compareTo(today.substring(0, 7)) < 0,
                counts: const PeriodCounts(),
              );
  }

  /// 今日、入口を出す期間のまとめ（記録のある期間だけ。年を先に並べる）。
  List<PeriodSummary> periodEntrySummaries([DateTime? now]) {
    final limits = intakeFeatures.periodReview;
    if (!intakeFeatures.periods || limits == null) return const [];
    return [
      for (final p in periodEntries(hubToday(now), limits))
        if (periodSummary(p, now: now) case final s when s.counts.total > 0) s,
    ];
  }

  /// 期間ごとの、本人のひとこと。反映を待っているものは、書いた文（消す依頼なら、なし）で示す。
  Map<String, String> get shownPeriodNotes => {
    for (final e in periodNotes.entries)
      if (!pendingPeriodNotes.containsKey(e.key)) e.key: e.value,
    for (final e in pendingPeriodNotes.entries) e.key: ?e.value.note,
  };

  /// 依頼の反映状況。結果の記録が同期されていれば反映済みとする。[note]は、書いた文（消す依頼ではnull）。
  void _periodNoteRequest(
    IntakeStatus item,
    String period,
    String? note,
    String? recordId,
  ) {
    if (item.state == 'waiting' ||
        (item.state == 'accepted' && !_periodNoteIds.contains(recordId))) {
      // 新しい依頼を後に数える（同じ端末から続けて送った依頼は、最後の依頼を待つ）。
      final previous = pendingPeriodNotes[period]?.requestId;
      if (previous == null || previous.compareTo(item.id) < 0) {
        pendingPeriodNotes[period] = (requestId: item.id, note: note);
      }
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。ひとことの記録の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '${periodLabel(period)}のひとことをMac miniが記録しました。';
    }
  }
}
