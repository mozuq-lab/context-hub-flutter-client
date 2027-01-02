import 'dart:math' as math;

import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'record_list.dart';
import 'repository.dart';

/// 件数の多さを、色の濃さの3段で表す（0はなし）。いちばん多いもの（[most]）を、いちばん濃くする。
/// どれも少ないとき（3件まで）は、1件を薄いまま見せる。カレンダーと、「この7日間」の表で使う。
int recordShade(int count, int most) =>
    count <= 0 ? 0 : (count * 3 / math.max(most, math.max(count, 3))).ceil();

/// 1つのプロジェクトの、日ごとの動き。
class WeekRow {
  const WeekRow({
    required this.project,
    required this.title,
    required this.counts,
  });

  /// プロジェクトのID。プロジェクト未定ではnull。
  final String? project;
  final String title;

  /// [WeekView.days]と同じ並びの、書いたものと片付けたものの件数。
  final List<int> counts;
  int get total => counts.fold<int>(0, (sum, n) => sum + n);
}

/// 今日までの数日間に、何を書いて何を片付けたか（「この7日間」）。
///
/// 書いたもの（メモ・AIの作業の記録・足したやることと問い）と、片付けたもの（やること・決めたこと・繰り返しの回）を、
/// 日とプロジェクトごとに数える。AIが作った文（アイデア・知識）と、1日の締め・週次レビューは数えない。
class WeekView {
  const WeekView._({
    required this.days,
    required this.rows,
    required this.memos,
    required this.done,
    required this.rounds,
    required this.closed,
  });

  /// 日付（YYYY-MM-DD）。古い順で、最後が今日。
  final List<String> days;

  /// 動きのあったプロジェクト。件数の多い順で、同じなら後に動いた順。プロジェクト未定は最後。
  final List<WeekRow> rows;

  /// 書いたメモと、片付けたこと（決めたことを含む）、片付けた繰り返しの回の件数。
  final int memos, done, rounds;

  /// 片付けたことと、決めたこと（新しい順）。
  final List<RecordEntry> closed;
  bool get isEmpty => rows.isEmpty;

  /// いちばん多いマスの件数。
  int get most => rows.fold<int>(0, (n, r) => r.counts.fold(n, math.max));

  factory WeekView.of(RecordBook book, {required String today, int days = 7}) {
    final repo = book.repo,
        list = [for (var i = days - 1; i >= 0; i--) addScheduleDays(today, -i)],
        at = {for (final (i, day) in list.indexed) day: i},
        counts = <String?, List<int>>{},
        closed = <RecordEntry>[];
    var memos = 0, done = 0, rounds = 0;
    void add(String? project, int day) =>
        (counts[project] ??= List.filled(days, 0))[day]++;
    for (final e in book.entries) {
      final i = at[e.day];
      if (i == null) continue;
      switch (e.kind) {
        case RecordKind.memo:
          memos++;
        case RecordKind.done || RecordKind.decided:
          done++;
          closed.add(e);
        case RecordKind.work || RecordKind.action || RecordKind.question:
          break;
        case RecordKind.history ||
            RecordKind.idea ||
            RecordKind.knowledge ||
            RecordKind.round ||
            RecordKind.close ||
            RecordKind.review:
          continue;
      }
      final places = {for (final p in e.places) repo.resolveProject(p)};
      if (places.isEmpty) add(null, i);
      for (final p in places) {
        add(p, i);
      }
    }
    if (!book.switched) {
      for (final (i, day) in list.indexed) {
        for (final r in repo.dayView(day).routines) {
          rounds++;
          add(
            r.scope == unassignedScope ? null : repo.resolveProject(r.scope),
            i,
          );
        }
      }
    }
    final rows = [
      for (final MapEntry(key: p, value: counts) in counts.entries)
        WeekRow(
          project: p,
          title: repo.dayPlaceTitle(p ?? unassignedScope),
          counts: counts,
        ),
    ];
    int last(WeekRow r) => r.counts.lastIndexWhere((n) => n > 0);
    rows.sort((a, b) {
      if ((a.project == null) != (b.project == null)) {
        return a.project == null ? 1 : -1;
      }
      final many = b.total.compareTo(a.total);
      if (many != 0) return many;
      final late = last(b).compareTo(last(a));
      return late != 0 ? late : a.title.compareTo(b.title);
    });
    return WeekView._(
      days: list,
      rows: rows,
      memos: memos,
      done: done,
      rounds: rounds,
      closed: closed,
    );
  }
}
