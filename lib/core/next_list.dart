import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'parser.dart' show plainInline;
import 'question_title.dart';
import 'repository.dart';

// 「次の一手」の画面に並べる行と、まとまりの計算。画面の部品は使わない。
//
// まん中の一覧には本人のもの（本人が足した行動と、期日・取りかかり中などの印を本人が付けた行）だけを並べ、
// AIが拾っただけの行は「やることの候補」に分ける。1つの行は、1つのまとまりにだけ入れる。

/// 「次の一手」の画面の1行。項目（[item]）、反映待ちの追加（[pending]）、項目に結び付かないNOWの行（[entry]だけ）のどれか。
class NextRow {
  const NextRow({
    required this.id,
    required this.scope,
    required this.section,
    required this.text,
    this.project,
    this.entry,
    this.item,
    this.pending,
    this.memo,
    this.source,
    this.proposalKey,
    this.title,
    this.candidate = false,
    this.reading = false,
    this.order = 0,
  });

  /// 選んでいる行を覚えるための名前。同じ行は、読み直しても同じ名前になる。
  final String id;

  /// 置き場（プロジェクトIDかプロジェクト未定）と、NOWの欄（next・open・proposals）。
  final String scope, section;

  /// 行の文そのもの。区分の語（「本人が追加: 」など）は含めない。
  final String text;

  /// 置き場のプロジェクト。プロジェクト未定ではnull。
  final HubProject? project;
  final NowEntry? entry;
  final NowItemRef? item;

  /// 本人が足して、まだNOWに載っていない行動・問い。
  final PendingAction? pending;

  /// プロジェクト未定の候補の、元のメモ。
  final UnassignedMemo? memo;

  /// 「やることにする」で引き取る元の行。引き取れない行ではnull。
  final ActionSource? source;

  /// 「提案」の行の項目キー（項目に結び付かないので、「やらない」だけがこれで指す）。分からなければnull。
  final String? proposalKey;

  /// 「提案」の短い見出し、または元のメモで補った問い。なければ項目のもの（[NowItemRef.title]）を使う。
  final String? title;

  /// AIが拾っただけの行（本人は、まだ自分のやることにしていない）。
  final bool candidate;

  /// 決めることの欄に載っていても、決めることではない、AIの読み取り（[HubRepository.openReading]）。
  final bool reading;

  /// 置き場の中での並び順。
  final int order;

  /// 見出しと知らせに出す文（強調やコードの印を除いたもの）。
  String get shown => plainInline(text);

  /// 一覧の行に出す文。AIが付けた短い見出しがあればそれを出し、もとの文は、行を押した先に出す。
  String get line => question && item?.action == true
      ? shown
      : title ?? item?.title ?? shown;

  bool get unassigned => scope == unassignedScope;
  bool get question => section == 'open';

  /// 「やらない」にするときに指す候補。候補でない行と、まだ外せない行（本体の項目一覧にない行など）ではnull。
  CandidateTarget? get dropTarget => !candidate
      ? null
      : proposalKey != null
      ? (scope: scope, key: proposalKey!)
      : item != null && source != null
      ? (scope: scope, key: item!.key)
      : null;

  /// 「もう済んでいる」を選べる候補か。項目キーのある行は、そのまま完了にする。「提案」の行は、引き取ると同時に完了にするので、
  /// 対応した本体が要る（[doneSupported]）。
  bool settles({required bool doneSupported}) =>
      candidate &&
      (item != null ||
          section == 'proposals' && source != null && doneSupported);
  String? get due => item?.due ?? pending?.due;

  /// 元のメモの入力ID。本人が足した行動では、引き取った元の行のメモ（なければnull）。
  String? get memoId => pending != null
      ? pending!.from?.inputId
      : item != null
      ? (item!.action ? item!.fromInputId : item!.inputId)
      : source?.inputId ?? memo?.inputId;
}

/// 1つのプロジェクトのまとまり。
typedef NextProject = ({HubProject project, List<NextRow> rows});

/// 行の絞り込み（手間の目安・場所や道具の札・期日の日）。両方を選ぶと、両方に合う行だけにする。
class NextFilter {
  const NextFilter({this.effort, this.context, this.day});
  final String? effort, context;

  /// この日が期日の行（YYYY-MM-DD）。今日を選ぶと、過ぎたものも含める。
  final String? day;
  bool get active => effort != null || context != null || day != null;

  bool _fits(NextRow row, String today) {
    if (effort != null || context != null) {
      // 反映待ちの追加と、項目に結び付かない行は、目安も札も分からないので合わない。
      final item = row.item;
      if (item == null ||
          !effortFits(effort, item.effort) ||
          !contextFits(context, item.contexts)) {
        return false;
      }
    }
    return day == null || nextDueOn(row.due, day!, today);
  }
}

/// [due]を日の帯のどの日に出すか。過ぎたものは今日に含める。
bool nextDueOn(String? due, String day, String today) =>
    due != null && (due == day || (day == today && due.compareTo(today) < 0));

/// 「次の一手」（または「まだ決めていないこと」）に並べるもの。
class NextList {
  NextList._(this.section, this.today, this.filter);
  final String section, today;
  final NextFilter filter;

  /// 「返事が来たかも」の候補がある連絡待ちと、見直す日が来た連絡待ち（「確認」で1件ずつ答える）。絞り込んでいる間は出さない。
  final List<NextRow> replies = [], checks = [];

  /// 取りかかり中・先に済ませることが片付いた項目・期日のあるもの・目安の日を過ぎたもの・頼まれたこと。
  final List<NextRow> progress = [],
      ready = [],
      due = [],
      softLate = [],
      promised = [];

  /// 動いている（かピン留めした）プロジェクトと、しばらく動いていないプロジェクトの、期日のない行。
  final List<NextProject> projects = [], stale = [];
  final List<NextRow> unassigned = [];

  /// 待っているもの（連絡待ち・AIに任せた・先に済ませることが残っている）。絞り込んでいる間は出さない。
  final List<NextRow> waiting = [];

  /// 次の回を待っている定例と、見直す日まで休ませている項目。絞り込んでいる間は出さない。
  final List<NextRow> routines = [], resting = [];

  /// 期日の付いた行（日の帯と、「今日」の「期日が近いもの」に出す）。連絡待ちと休ませている項目は除く。絞り込みはかけない。
  final List<NextRow> dated = [];

  /// AIが拾った「やることの候補」（新しいメモの順）。
  final List<NextRow> candidates = [];

  /// まだ決めていないことの欄に載っていても、決めることではない、AIの読み取り（[HubRepository.openReading]）。件数には入れない。
  final List<NextRow> readings = [];

  /// 本人のものも候補もないプロジェクト。
  final List<HubProject> empty = [];

  /// 手間の目安（[effortFilters]のキー）と札（札なしは[contextFilterNone]）の、いまの絞り込みでの件数。
  /// 当てはまる行が1つもない札は載せない（選んでいる札は残す）。
  final Map<String, int> efforts = {}, contexts = {};

  /// 置き場（プロジェクトIDかプロジェクト未定）ごとの件数。連絡待ち・「いつかやる」・候補と、片付ける報告を送った行は数えない。
  final Map<String, int> counts = {};

  /// 見出しの件数。
  int get count => counts.values.fold(0, (sum, n) => sum + n);

  /// 絞り込みに合った行の数（上限で畳む前）。
  int matched = 0;

  /// 画面に並ぶ行（候補を含む）。
  Iterable<NextRow> get rows => [
    ...replies,
    ...checks,
    ...progress,
    ...ready,
    ...due,
    ...softLate,
    ...promised,
    for (final p in projects) ...p.rows,
    ...unassigned,
    ...waiting,
    for (final p in stale) ...p.rows,
    ...routines,
    ...resting,
    ...candidates,
    ...readings,
  ];

  /// プロジェクトの画面の「次の一手」に並べる行（一覧に添える件数も、これで数える）。取りかかっているもの・先に済ませることが
  /// 片付いたもの・期日の近いもの・約束・ふつうのもの・目安の過ぎたもの・待っているものの順。次の回を待っている繰り返し、
  /// 見直す日まで休ませている項目、候補は含めない。
  Iterable<NextRow> get inHand => [
    ...progress,
    ...ready,
    ...due,
    ...promised,
    for (final p in [...projects, ...stale]) ...p.rows,
    ...softLate,
    ...replies,
    ...checks,
    ...waiting,
  ];

  /// 名前で行を探す。見つからなければnull。
  NextRow? find(String? id) =>
      id == null ? null : rows.where((r) => r.id == id).firstOrNull;

  /// 期日が[days]日より先の行（期日の近い順）。
  List<NextRow> datedAfter(int days) {
    final end = addScheduleDays(today, days - 1);
    return [
      for (final r in dated)
        if (r.due!.compareTo(end) > 0) r,
    ]..sort((a, b) => a.due!.compareTo(b.due!));
  }

  /// [day]が期日の行（今日には過ぎたものを含める）。
  List<NextRow> datedOn(String day) => [
    for (final r in dated)
      if (nextDueOn(r.due, day, today)) r,
  ];
}

/// 本人の印が付いた行か（AIが拾った行でも、本人が期日などを付けていれば本人のものとして並べる）。
/// [picked]は「今日やること」に選んだ項目と、持ち越しの確認に残る項目のキー（`TodayFocus.keys`）。
bool nextMarked(NowItemRef item, Set<String> picked) =>
    item.action ||
    item.scheduled ||
    item.progressSince != null ||
    item.waitingSince != null ||
    item.promiseSince != null ||
    item.delegationSince != null ||
    item.question != null ||
    item.somedaySince != null ||
    item.effort != null ||
    item.contexts.isNotEmpty ||
    item.references.isNotEmpty ||
    item.steps != null ||
    item.after != null ||
    item.agendaId != null ||
    item.options.isNotEmpty ||
    item.milestoneId != null ||
    item.notes != null ||
    picked.contains(item.key);

/// 本人のものとして並べる項目か。AIが拾っただけの行（「やることの候補」）と、AIの読み取りでは、false。
/// AIの行で「やることにする」を選べない古い本体では、どの項目も本人のものとして並べる。[picked]は[nextMarked]と同じ。
bool ownItem(HubRepository repo, NowItemRef item, Set<String> picked) =>
    !repo.intakeFeatures.actions ||
    nextMarked(item, picked) ||
    item.section == 'open' &&
        !(repo.intakeFeatures.openActions && repo.unverifiedNext(item)) &&
        !repo.openReading(item);

/// 先に済ませることの、今の状態（先に済ませる順）。付けていなければ空。
List<PrerequisiteState> prerequisiteStatesOf(
  HubRepository repo,
  NowItemRef item,
) => [
  for (final a in item.after?.items ?? const <ItemAfterRef>[])
    repo.prerequisiteState(a),
];

/// 先に済ませることが残っている（先待ち）か。
bool blockedItem(HubRepository repo, NowItemRef item) =>
    item.after != null &&
    !item.resolved &&
    !blockSettled(prerequisiteStatesOf(repo, item));

/// 先に済ませることがすべて片付き、取りかかれるようになったか。
bool readyItem(HubRepository repo, NowItemRef item) =>
    item.after != null &&
    !item.resolved &&
    blockSettled(prerequisiteStatesOf(repo, item));

/// 反映待ちの追加の行の名前の頭（続けて、依頼のID）。
const nextPendingPrefix = 'pending:';

/// 項目の行の名前。
String nextItemId(String scope, String key) => '$scope:$key';

/// 項目1つを、まとまりの外に1行で出すときの行（「今日やること」・確認のカードなど）。本人のものとして並べる。
NextRow nextRowOf(HubRepository repo, String scope, NowItemRef item) {
  final project = repo.projects[scope];
  return NextRow(
    id: nextItemId(scope, item.key),
    scope: scope,
    section: item.section,
    text: item.text.trim(),
    project: project,
    entry: project?.entryOf(item),
    title: questionTitle(repo, item),
    item: item,
    source: item.action
        ? null
        : ActionSource(inputId: item.inputId, text: item.text, key: item.key),
  );
}

/// 名前が[id]の項目の行。どの一覧にも並ばない項目（片付いたもの・「いつかやる」へ移したもの）も探す。
NextRow? nextRowById(HubRepository repo, String id) {
  for (final item in repo.unassignedItems) {
    if (nextItemId(unassignedScope, item.key) == id) {
      return nextRowOf(repo, unassignedScope, item);
    }
  }
  for (final p in repo.projects.values) {
    for (final item in p.nowItems) {
      if (nextItemId(p.id, item.key) == id) return nextRowOf(repo, p.id, item);
    }
  }
  return null;
}

/// 「次の一手」（[section]がopenなら、まだ決めていないこと）に並べる行を、まとまりに分ける。
/// [picked]は[nextMarked]と同じ。[now]は止まっているプロジェクトの判定と、今日の日付に使う。
/// [of]を渡すと、そのプロジェクトの行だけにする（休んでいる・終わったプロジェクトの行も並べる。プロジェクトの画面で使う）。
NextList nextListOf(
  HubRepository repo, {
  String section = 'next',
  required DateTime now,
  NextFilter filter = const NextFilter(),
  Set<String> picked = const {},
  HubProject? of,
}) {
  final today = hubToday(now), list = NextList._(section, today, filter);
  final next = section == 'next',
          // AIの行で「やることにする」を選べない古い本体では、候補に分けず、これまでどおり全部を並べる。
          split =
          repo.intakeFeatures.actions,
      taken = repo.takenOverRefs;
  // 絞り込みを当てる行（いま手を付けられるもの）。札の件数もこれで数える。
  final doable = <NextRow>[];
  bool fits(NextRow row) {
    doable.add(row);
    final ok = filter._fits(row, today);
    if (ok) list.matched++;
    return ok;
  }

  /// 期日の付いた行を、日の帯に出すために覚える。
  void date(NextRow row) {
    if (row.due != null) list.dated.add(row);
  }

  /// 「やることにする」「やらない」を選んだ行と、完了・外す報告を送った行。反映を待たずに、候補から外す。
  /// 「やらない」が反映された後も、行の載ったファイル（NOW.md・メモの一覧）が項目一覧より後に届くことがある。
  bool settled(String scope, String? inputId, String text, String? key) =>
      taken.contains('$inputId\n$text') ||
      (key == null
          ? repo.alreadyDeclined(scope, inputId: inputId, text: text)
          : repo.itemRequestIdFor(key) != null);

  /// 完了などの報告を送った行（反映されるまで一覧に残すが、件数には入れない）。
  bool reported(NowItemRef? item) =>
      item != null && repo.itemRequestIdFor(item.key) != null;

  // 待っているもの・次の回を待つ定例・休ませている項目は、いま手を付けられないので、絞り込んでいる間は出さない。
  // ただし期日の日を選んだときは、その日が期日のものとして出す。
  void aside(List<NextRow> group, NextRow row) {
    if (!filter.active) {
      group.add(row);
    } else if (filter.day != null && filter._fits(row, today)) {
      list.matched++;
      group.add(row);
    }
  }

  /// 本人の行を、まとまりに入れる。どこにも入らなければ[rest]（プロジェクトごと・プロジェクト未定）へ。
  void place(NextRow row, List<NextRow> rest) {
    final item = row.item;
    if (item == null) {
      // 反映待ちの追加・項目に結び付かない行。
      if (row.due case final due?) {
        list.dated.add(row);
        final b = scheduleBucket(due, null, today).bucket;
        final late =
            duePlacement(b, row.pending?.firmness) == DuePlacement.softLate;
        if (fits(row)) (late ? list.softLate : list.due).add(row);
        return;
      }
      if (fits(row)) rest.add(row);
      return;
    }
    if (item.promised) {
      date(row);
      if (fits(row)) list.promised.add(row);
      return;
    }
    if (item.delegated) {
      date(row);
      aside(list.waiting, row);
      return;
    }
    if (item.waiting) {
      if (filter.active) return;
      if (repo.waitReplyFor(row.scope, item) != null) {
        list.replies.add(row);
      } else if (waitingCheckDue(item, today)) {
        list.checks.add(row);
      } else {
        list.waiting.add(row);
      }
      return;
    }
    if (blockedItem(repo, item)) {
      date(row);
      aside(list.waiting, row);
      return;
    }
    if (next && item.progressing) {
      date(row);
      if (fits(row)) list.progress.add(row);
      return;
    }
    if (readyItem(repo, item)) {
      date(row);
      if (fits(row)) list.ready.add(row);
      return;
    }
    if (!item.scheduled) {
      if (fits(row)) rest.add(row);
      return;
    }
    final b = scheduleBucket(item.due, item.reviewAfter, today);
    if (b.hidden) {
      if (!filter.active) list.resting.add(row);
      return;
    }
    if (item.due == null) {
      if (fits(row)) rest.add(row);
      return;
    }
    list.dated.add(row);
    if (awaitingRound(item, today)) {
      aside(list.routines, row);
      return;
    }
    if (!fits(row)) return;
    (duePlacement(b.bucket, item.firmness) == DuePlacement.softLate
            ? list.softLate
            : list.due)
        .add(row);
  }

  for (final project in of == null ? repo.actionableProjects : [of]) {
    final items = {for (final i in project.nowItems) i.key: i},
        rest = <NextRow>[];
    var own = 0, order = 0, listed = false;
    final before = list.candidates.length;
    NextRow row(
      NowEntry entry,
      NowItemRef? item,
      String section, {
      bool candidate = false,
      bool reading = false,
    }) => NextRow(
      id: item == null
          ? '${project.id}:entry:${digest('$section\n${entry.raw}').substring(0, 16)}'
          : nextItemId(project.id, item.key),
      scope: project.id,
      section: section,
      text: item?.text.trim() ?? entry.text,
      title: item == null || candidate || reading
          ? null
          : questionTitle(repo, item),
      project: project,
      entry: entry,
      item: item,
      source: item == null || item.action
          ? null
          : ActionSource(inputId: item.inputId, text: item.text, key: item.key),
      candidate: candidate,
      reading: reading,
      order: order,
    );
    for (final action
        in next ? project.pendingActions : project.pendingQuestions) {
      own++;
      listed = true;
      place(
        NextRow(
          id: '$nextPendingPrefix${action.requestId}',
          scope: project.id,
          section: section,
          text: action.text,
          project: project,
          pending: action,
          order: order++,
        ),
        rest,
      );
    }

    for (final entry in project.entriesWithSource(section)) {
      order++;
      final item = items[entry.itemKey];
      if (item != null && item.someday) continue;
      if (split && item != null && !nextMarked(item, picked)) {
        if (next) {
          if (!settled(project.id, item.inputId, item.text, item.key)) {
            list.candidates.add(row(entry, item, section, candidate: true));
          }
          continue;
        }
        // 次の一手のほうにも「未確認」として載る読み取りは、候補として出す（ここには並べない）。
        if (repo.intakeFeatures.openActions && repo.unverifiedNext(item)) {
          continue;
        }
        if (repo.openReading(item)) {
          if (!settled(project.id, item.inputId, item.text, item.key)) {
            list.readings.add(row(entry, item, section, reading: true));
          }
          continue;
        }
      }
      if (!(item != null &&
              item.waiting &&
              !item.promised &&
              !item.delegated) &&
          !reported(item)) {
        own++;
      }
      listed = true;
      place(row(entry, item, section), rest);
    }
    if (next) {
      // 未解決の欄の連絡待ち・頼まれたこと・AIに任せた項目も、次の一手の画面にまとめる（本体のHOMEと同じ。件数には入れない）。
      for (final entry in project.entriesWithSource('open')) {
        order++;
        final item = items[entry.itemKey];
        if (item == null || item.someday) continue;
        if (item.delegated || item.promised || item.waiting) {
          place(row(entry, item, 'open'), rest);
        } else if (split &&
            repo.intakeFeatures.openActions &&
            !nextMarked(item, picked) &&
            repo.unverifiedNext(item) &&
            !settled(project.id, item.inputId, item.text, item.key)) {
          list.candidates.add(row(entry, item, 'open', candidate: true));
        }
      }
      if (split) {
        for (final entry in project.entriesWithSource('proposals')) {
          order++;
          final source = repo.proposalSource(entry),
              key = repo.proposalKey(project, entry);
          if (settled(project.id, source?.inputId, source?.text ?? '', key)) {
            continue;
          }
          list.candidates.add(
            NextRow(
              id: '${project.id}:proposal:${digest(entry.raw).substring(0, 16)}',
              scope: project.id,
              section: 'proposals',
              text: source?.text.trim() ?? HubRepository.proposalText(entry),
              project: project,
              entry: entry,
              source: source,
              proposalKey: key,
              title: project.proposals
                  .where((p) => p.key == key)
                  .firstOrNull
                  ?.title,
              candidate: true,
              order: order,
            ),
          );
        }
      }
    }
    list.counts[project.id] = own;
    if (rest.isNotEmpty) {
      // ピン留めしたプロジェクトは、しばらく動いていなくても、本人が決めた順で先頭に並べる。
      (project.stale(now) && !repo.isPinned(project.id)
              ? list.stale
              : list.projects)
          .add((project: project, rows: rest));
    }
    if (!listed && list.candidates.length == before) list.empty.add(project);
  }
  if (next && of == null) {
    var order = 0, own = 0;
    for (final action in repo.unassignedPendingActions) {
      own++;
      place(
        NextRow(
          id: '$nextPendingPrefix${action.requestId}',
          scope: unassignedScope,
          section: 'next',
          text: action.text,
          pending: action,
          order: order++,
        ),
        list.unassigned,
      );
    }
    for (final item in repo.unassignedItems) {
      if (!item.action || item.resolved) continue;
      order++;
      if (item.someday) continue;
      if ((!item.waiting || item.promised || item.delegated) &&
          !reported(item)) {
        own++;
      }
      place(
        NextRow(
          id: nextItemId(unassignedScope, item.key),
          scope: unassignedScope,
          section: 'next',
          text: item.text.trim(),
          item: item,
          order: order,
        ),
        list.unassigned,
      );
    }
    // プロジェクト未定の行の操作を知らない古い本体では、項目として扱わない（どの操作も断られるため）。
    final rows = {
      if (repo.intakeFeatures.unassignedItems)
        for (final i in repo.unassignedItems) '${i.inputId}\n${i.text}': i,
    };
    for (final memo in repo.unassignedMemos) {
      final seen = <String>{};
      for (final text in [if (memo.task) memo.text, ...memo.suggestions]) {
        final ref = '${memo.inputId}\n$text', item = rows[ref];
        // 引き取った行・片付けた行・新しいプロジェクトへ引き継ぐ行は、候補に出さない。
        if (!seen.add(text) ||
            settled(unassignedScope, memo.inputId, text, item?.key) ||
            (item != null &&
                (item.resolved || repo.projectCreationTaking(item) != null))) {
          continue;
        }
        order++;
        final row = NextRow(
          id: item == null
              ? '$unassignedScope:memo:${digest(ref).substring(0, 16)}'
              : nextItemId(unassignedScope, item.key),
          scope: unassignedScope,
          section: item?.section ?? 'next',
          text: text,
          item: item,
          memo: memo,
          // 本体の項目一覧に載っていない行は、操作できない（本体が見つけられず断るため）。
          source: item != null && repo.intakeFeatures.unassignedActions
              ? ActionSource(inputId: memo.inputId, text: text, key: item.key)
              : null,
          candidate: split && (item == null || !nextMarked(item, picked)),
          order: order,
        );
        // 今日やることに選んだ行など、本人の印が付いた行は、まん中の一覧に並べる。
        if (row.candidate) {
          list.candidates.add(row);
        } else {
          if (split) own++;
          place(row, list.unassigned);
        }
      }
    }
    list.counts[unassignedScope] = own;
  }

  int byScope(NextRow a, NextRow b) {
    final s = a.scope.compareTo(b.scope);
    return s != 0 ? s : a.order.compareTo(b.order);
  }

  int byDue(NextRow a, NextRow b) {
    final d = a.due!.compareTo(b.due!);
    return d != 0 ? d : byScope(a, b);
  }

  // 「必ず」の期限切れ・今日を先頭に、残りは期日の近い順。
  bool first(NextRow r) =>
      (r.item?.firmness ?? r.pending?.firmness) == 'firm' &&
      r.due!.compareTo(today) <= 0;
  list.due.sort((a, b) {
    final f = (first(b) ? 1 : 0) - (first(a) ? 1 : 0);
    return f != 0 ? f : byDue(a, b);
  });
  for (final group in [list.softLate, list.routines, list.dated]) {
    group.sort(byDue);
  }
  // 取りかかり中は、印を更新した日の新しい順（同じ日は始めた日の古い順）。
  list.progress.sort((a, b) {
    final u = b.item!.progressUpdated!.compareTo(a.item!.progressUpdated!);
    if (u != 0) return u;
    final s = a.item!.progressSince!.compareTo(b.item!.progressSince!);
    return s != 0 ? s : byScope(a, b);
  });
  // 頼まれたことは、期日を過ぎたもの・期日の近いもの・頼まれた日の古いものの順（本体のHOMEと同じ）。
  list.promised.sort((a, b) {
    final d = (a.due ?? '9999').compareTo(b.due ?? '9999');
    if (d != 0) return d;
    final s = a.item!.promiseSince!.compareTo(b.item!.promiseSince!);
    return s != 0 ? s : byScope(a, b);
  });
  // 待っているものは、待ち始めた日の古い順。先に済ませることが残っている項目は、後ろにまとめる。
  String since(NextRow r) =>
      r.item!.delegationSince ?? r.item!.waitingSince ?? '9999';
  for (final group in [list.replies, list.checks, list.waiting]) {
    group.sort((a, b) {
      final s = since(a).compareTo(since(b));
      return s != 0 ? s : byScope(a, b);
    });
  }
  // 候補は新しいメモの順。同じメモの中は、元の並び。
  final at = <String, DateTime?>{};
  DateTime? when(NextRow r) {
    final id = r.item?.inputId ?? r.source?.inputId ?? r.memo?.inputId;
    return r.memo?.at ??
        (id == null ? null : at[id] ??= repo.inputRecord(id)?.at);
  }

  list.candidates.sort((a, b) {
    final x = when(a), y = when(b);
    if (x != null && y != null && x != y) return y.compareTo(x);
    if ((x == null) != (y == null)) return x == null ? 1 : -1;
    return byScope(a, b);
  });

  // 札の件数。ほかの絞り込みを当てたまま、その札を選んだときに並ぶ件数にする。
  // 使っていない札（目安を1つも付けていないときの「目安なし」など）は載せない。
  int hits(NextFilter f) => doable.where((r) => f._fits(r, today)).length;
  bool used(bool Function(NowItemRef item) test) =>
      doable.any((r) => r.item != null && test(r.item!));
  if (repo.intakeFeatures.effort) {
    for (final key in effortFilters.keys) {
      final on = switch (key) {
        'quick' => used((i) => i.effort == 'quick'),
        'hour' => used((i) => i.effort == 'hour'),
        _ => used((i) => i.effort != null) && used((i) => i.effort == null),
      };
      if (filter.effort != key && !on) continue;
      list.efforts[key] = hits(
        NextFilter(effort: key, context: filter.context, day: filter.day),
      );
    }
  }
  if (repo.intakeFeatures.contexts) {
    for (final tag in [...repo.contextTagsInUse, contextFilterNone]) {
      final on = tag == contextFilterNone
          ? used((i) => i.contexts.isNotEmpty) &&
                used((i) => i.contexts.isEmpty)
          : used((i) => i.contexts.contains(tag));
      if (filter.context != tag && !on) continue;
      list.contexts[tag] = hits(
        NextFilter(effort: filter.effort, context: tag, day: filter.day),
      );
    }
  }
  return list;
}
