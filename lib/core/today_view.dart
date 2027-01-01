import 'models.dart';
import 'next_list.dart';
import 'parser.dart' show clip, plainInline;
import 'repository.dart';
import 'today.dart';

// 「今日」の画面に並べるものの計算（「今日の3つ」そのものは`today.dart`）。画面の部品は使わない。

/// まだ選んでいないときに出す、今日やることの候補の数。
const todayOffers = 3;

/// 「続きから」に並べるプロジェクトの数。
const todayContinues = 3;

/// 期日が[row]の日を「期日が近いもの」に出すか。過ぎたもの・今日・明日と、「必ず」の期日は2日先まで。
/// 「目安」の日を過ぎただけのものは、毎日せかさないよう出さない（期日の知らせと同じ）。
bool todayNear(NextRow row, String today) {
  final due = row.due;
  if (due == null) return false;
  final firmness = row.item?.firmness ?? row.pending?.firmness;
  if (duePlacement(scheduleBucket(due, null, today).bucket, firmness) ==
      DuePlacement.softLate) {
    return false;
  }
  return due.compareTo(addScheduleDays(today, firmness == 'firm' ? 2 : 1)) <= 0;
}

/// 「続きから」に添える文が、何の文か。
enum ContinueKind {
  /// 本人が書いた現在地・AIがまとめた現在地・最後のメモ（本人の文とAIの作業の記録）・まだ何もない。
  own,
  summary,
  memo,
  record,
  none,
}

/// 「続きから」の1行。
class ContinueRow {
  const ContinueRow(this.project, this.kind, this.text, this.day);
  final HubProject project;
  final ContinueKind kind;
  final String text;

  /// 文の日付（YYYY-MM-DD）。分からなければnull。
  final String? day;
}

/// 「今日」の画面に並べるもの。
class TodayView {
  TodayView(this.repo, {required this.now, required this.focus});
  final HubRepository repo;
  final DateTime now;
  final TodayFocus focus;
  late final String today = hubToday(now);

  /// 「次の一手」の並び（絞り込みなし）と、「まだ決めていないこと」の並び（期日の付いたものだけを使う）。
  late final NextList list = nextListOf(repo, now: now, picked: focus.keys);
  late final NextList open = nextListOf(
    repo,
    section: 'open',
    now: now,
    picked: focus.keys,
  );

  /// 今日の締め（反映を待っているものを含む）。まだ締めていなければnull。
  late final DayClose? closed = switch (repo.pendingDayClose) {
    final pending? when pending.on == today => pending,
    _ => repo.dayCloseOn(today),
  };

  /// 前の日までに書いた、いちばん新しい「明日の自分へ」（反映を待っているものを含む）。今日を締めた後と、消すよう頼んだ後はnull。
  late final DayClose? note = () {
    if (closed != null) return null;
    final latest =
        repo.pendingDayClose ??
        (repo.dayCloseRequestId == null ? repo.currentDayNote : null);
    return latest?.note == null || latest!.on.compareTo(today) >= 0
        ? null
        : latest;
  }();

  /// 前の日の残り。反映されて片付いたものは、もう残りではないので出さない。片付ける依頼を送ったものは、反映されるまで残す。
  late final List<TodayEntry> carry = [
    for (final p in focus.carry)
      if (todayEntry(repo, p) case final e
          when !todaySettled(repo, e, since: focus.sinceOf(p)))
        e,
  ];

  /// 足したばかり・ほかのプロジェクトへ移したばかりで、まだ一覧に載っていないもの[entry]の、反映待ちの行。
  NextRow? addingRow(TodayEntry entry) {
    if (!entry.missing) return null;
    final request =
        entry.pick.request ?? repo.movingRequestIdFor(entry.pick.itemKey);
    if (request == null) return null;
    final id = '$nextPendingPrefix$request';
    return list.find(id) ?? open.find(id);
  }

  /// 前の日の残り[entry]に、今日もやるかを聞くか。見つからないものと、片付ける依頼を送ったものには聞かない。
  bool asks(TodayEntry entry) => entry.missing
      ? addingRow(entry) != null
      : todayOpen(repo, entry.pick, since: focus.sinceOf(entry.pick));

  /// 今日の3つに、もう1つ選べないか。
  late final bool full = focus.full(
    (p) => todayOpen(repo, p, since: focus.sinceOf(p)),
  );

  /// 取りかかり中のもの。「続きから」の先頭に出す。今日の3つと持ち越し・期日が近いものに出ているものは除く。
  late final List<NextRow> doing = [
    for (final r in list.progress)
      if (!_picked(r) && !near.any((n) => n.id == r.id)) r,
  ];

  /// 今日の3つか、前の日の残りに出ているか（締めた後は、前の日の残りの欄はない）。
  bool _picked(NextRow row) =>
      row.item != null &&
      (focus.picked(row.item!.key) ||
          closed == null && focus.carried(row.item!.key));

  /// 期日が近いもの（期日の近い順。同じ日の中は、やること、決めることの順）。今日の3つと持ち越しに出ているもの・次の回を待つ定例と、
  /// AIに任せていて期日がまだ先のものは除く。期日の通知で数えるもの（due_notice.dart）は、ここか今日の3つに必ず出る。
  late final List<NextRow> near = () {
    final rows = <String, NextRow>{
      for (final r in [...list.dated, ...open.dated])
        if (todayNear(r, today) &&
            !_picked(r) &&
            !((r.item?.delegated ?? false) && r.due!.compareTo(today) > 0) &&
            !(r.item != null && awaitingRound(r.item!, today)))
          r.id: r,
    }.values.indexed.toList();
    rows.sort((a, b) {
      final day = a.$2.due!.compareTo(b.$2.due!);
      return day != 0 ? day : a.$1.compareTo(b.$1);
    });
    return [for (final (_, r) in rows) r];
  }();

  /// 今日やることの候補。取りかかり中、7日以内の期日、期日のないもの（自分で足したものを先に、動いているプロジェクトを先に）の順。
  late final List<NextRow> offers = () {
    final shown = {for (final r in near) r.id};
    bool free(NextRow r) =>
        r.item != null &&
        !_picked(r) &&
        !shown.contains(r.id) &&
        repo.itemRequestIdFor(r.item!.key) == null &&
        !repo.roundRequested(r.item!.key);
    final end = addScheduleDays(today, 7),
        loose = [
          ...list.ready,
          for (final p in list.projects) ...p.rows,
          ...list.unassigned,
          for (final p in list.stale) ...p.rows,
        ];
    return [
      ...list.progress,
      for (final r in [...list.due, ...list.promised])
        if (r.due != null && r.due!.compareTo(end) <= 0) r,
      for (final r in loose)
        if (r.item?.action ?? false) r,
      for (final r in loose)
        if (!(r.item?.action ?? false)) r,
    ].where(free).take(todayOffers).toList();
  }();

  /// 続きから書けるプロジェクト。現在地のあるもの、ないもの、止まっているものの順。その中は、ピン留め・最後に動いた日の新しい順。
  late final List<ContinueRow> continues = () {
    final projects = repo.actionableProjects,
        last = latestMemos(repo, projects);
    int rank(ContinueRow r) => r.project.stale(now)
        ? 2
        : r.kind == ContinueKind.own || r.kind == ContinueKind.summary
        ? 0
        : 1;
    final zero = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        rows = [
          for (final p in projects)
            continueRowOf(repo, p, now: now, memo: last[p.id]),
        ];
    // 並べ替えは安定ではないので、同じ値のときの順も決める。
    return (rows..sort((a, b) {
          final byRank = rank(a).compareTo(rank(b));
          if (byRank != 0) return byRank;
          final byPin =
              (repo.isPinned(b.project.id) ? 1 : 0) -
              (repo.isPinned(a.project.id) ? 1 : 0);
          if (byPin != 0) return byPin;
          final byTime = (b.project.lastActivityAt ?? zero).compareTo(
            a.project.lastActivityAt ?? zero,
          );
          return byTime != 0 ? byTime : a.project.id.compareTo(b.project.id);
        }))
        .take(todayContinues)
        .toList();
  }();
}

/// そのプロジェクトに、いちばん新しく書いてあること。自分の現在地、AIがまとめた現在地、最後のメモ（[memo]）の順に探す。
/// 「今日」の「続きから」と、プロジェクトの一覧に添える。
ContinueRow continueRowOf(
  HubRepository repo,
  HubProject p, {
  required DateTime now,
  RecentMemo? memo,
}) {
  final pending = repo.pendingCurrentOf(p.id);
  if (pending != null && pending.lines.isNotEmpty) {
    return ContinueRow(
      p,
      ContinueKind.own,
      pending.lines.first,
      hubToday(pending.at ?? now),
    );
  }
  if (p.ownCurrent case final own? when pending == null) {
    return ContinueRow(p, ContinueKind.own, own.lines.first, own.writtenOn);
  }
  // メモからの下書きは、作業の記録のまとめより新しいときだけ、本体が載せる。
  if (p.currentDraft case final draft? when pending == null) {
    return ContinueRow(
      p,
      ContinueKind.summary,
      plainInline(draft.texts.first),
      hubToday(draft.createdAt),
    );
  }
  final entry = p.entriesWithSource('current').where((e) => !e.own).firstOrNull;
  if (entry != null) {
    final at = p.lastEvidenceAt;
    return ContinueRow(
      p,
      ContinueKind.summary,
      plainInline(entry.text),
      at == null ? null : hubToday(at),
    );
  }
  if (memo == null) return ContinueRow(p, ContinueKind.none, '', null);
  final at = memo.root.at ?? memo.root.receivedAt,
      own = memo.shown.origin == 'user-note';
  return ContinueRow(
    p,
    own ? ContinueKind.memo : ContinueKind.record,
    clip(_line(own ? memo.shown.body : memo.shown.title), 70),
    at == null ? null : hubToday(at),
  );
}

/// プロジェクトごとの、いちばん新しいメモ。
Map<String, RecentMemo> latestMemos(
  HubRepository repo,
  Iterable<HubProject> projects,
) {
  final left = {for (final p in projects) p.id}, out = <String, RecentMemo>{};
  for (final m in repo.recentMemos) {
    if (left.isEmpty) break;
    // 足した行動は、一覧の行として出ているので、メモとしては出さない。
    if (m.root.pending || m.root.kind == 'action') continue;
    for (final id in [...left]) {
      if (repo.projectRelation(m.root, id) != null) {
        out[id] = m;
        left.remove(id);
      }
    }
  }
  return out;
}

/// 文の最初の、中身のある行。
String _line(String text) => plainInline(
  text
      .split('\n')
      .map((l) => l.replaceFirst(RegExp(r'^[#>\-*\s]+'), '').trim())
      .firstWhere((l) => l.isNotEmpty, orElse: () => ''),
);
