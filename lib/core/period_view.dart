import 'periods.dart';
import 'record_list.dart';
import 'repository.dart';

/// 終えたことの種類と、一覧に添える言い方。
enum PeriodMark {
  finished('プロジェクトを終えた'),
  milestone('節目を越えた'),
  achieved('目標を達成した'),
  dropped('目標をやめた');

  const PeriodMark(this.label);
  final String label;
}

/// 「月と年のふりかえり」に並べる1件。[id]は、並びの中で重ならない名前。[entry]は、「記録」の一覧の同じもの（見つからなければnull）。
typedef PeriodLine = ({String id, PeriodRow row, RecordEntry? entry});

/// 「月と年のふりかえり」に並べるもの。本体が書いたまとめの行に、アプリが持つ記録の中の同じものを結び付ける。
class PeriodView {
  const PeriodView._({
    required this.summary,
    required this.marks,
    required this.decisions,
    required this.checks,
    required this.done,
    required this.doneCount,
  });
  final PeriodSummary summary;

  /// 終えたプロジェクト・越えた節目・閉じた目標（古い順）。
  final List<({PeriodMark kind, PeriodRow row})> marks;
  final List<PeriodLine> decisions, checks;

  /// 片付けたこと。[decisions]に並ぶものは、くり返さない。
  final List<PeriodLine> done;

  /// [done]の件数。本体が一覧に並べる上限を超えて、[done]に入っていないものも数える。
  final int doneCount;

  /// 上限を超えて、一覧に入っていない件数。
  int get beyond => doneCount - done.length;

  /// 片付けた数の中に、[decisions]に並べた分があるか（[done]の見出しを「ほかに片付けたこと」にする）。
  bool get alsoDecided => doneCount < summary.counts.resolved;

  factory PeriodView.of(RecordBook book, PeriodSummary s) {
    final byText = <(String?, String), List<RecordEntry>>{};
    for (final e in book.entries) {
      if (e.done case final d?) (byText[(e.day, d.text)] ??= []).add(e);
    }
    // まとめの片付けたことには記録のIDがないので、日と文と置き場で探す。同じ日に同じ文を2回片付けていれば、1件ずつ当てる。
    RecordEntry? take(PeriodRow r) {
      final same = byText[(r.on, r.text)],
          scope = r.projectId == null
              ? null
              : book.repo.resolveProject(r.projectId!),
          at = same?.indexWhere((e) => e.done!.scope == scope) ?? -1;
      return at < 0 ? null : same!.removeAt(at);
    }

    final used = <String>{};
    PeriodLine line(String name, PeriodRow row, RecordEntry? entry) {
      final own = entry?.id;
      return (
        id: own != null && used.add(own) ? own : name,
        row: row,
        entry: entry,
      );
    }

    RecordEntry? answered(PeriodRow r) => book.find('done:${r.resolutionId}');
    (String, String, String?) same(PeriodRow r) => (r.on, r.text, r.projectId);
    final decided = {for (final r in s.decisions) same(r)},
        rest = [
          for (final r in s.resolved)
            if (!r.question || !decided.contains(same(r))) r,
        ];
    return PeriodView._(
      summary: s,
      marks:
          [
            for (final r in s.finished) (kind: PeriodMark.finished, row: r),
            for (final r in s.milestones) (kind: PeriodMark.milestone, row: r),
            for (final r in s.goals)
              (
                kind: r.dropped ? PeriodMark.dropped : PeriodMark.achieved,
                row: r,
              ),
          ]..sort((a, b) {
            final c = a.row.on.compareTo(b.row.on);
            return c != 0 ? c : a.kind.index - b.kind.index;
          }),
      decisions: [
        for (final (i, r) in s.decisions.indexed)
          line('period-decisions-$i', r, answered(r)),
      ],
      done: [
        for (final (i, r) in rest.indexed) line('period-done-$i', r, take(r)),
      ],
      doneCount: s.counts.resolved - (s.resolved.length - rest.length),
      // 決めたことと同じものを指すことがあるので、名前は後に決める。
      checks: [
        for (final (i, r) in s.checks.indexed)
          line('period-checks-$i', r, answered(r)),
      ],
    );
  }
}
