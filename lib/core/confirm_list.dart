import 'decision_checks.dart';
import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'next_list.dart';
import 'reflection.dart';
import 'repository.dart';
import 'review_candidates.dart';

// 「確認」の画面に並べるものの計算。画面の部品は使わない。
//
// 1件ずつ答えるもの（[ConfirmCard]）と、急がないので種類ごとにまとめて見るもの（[ConfirmGroup]）に分ける。
// 左の並びの「確認」の数・「今日」の「ひとつだけ確認」・ウィジェットの件数も、ここの数を使う。
// この端末から答えて反映を待っているものは、もう答えたものなので並べない。

/// 1件ずつ答えるもの。
sealed class ConfirmCard {
  const ConfirmCard();

  /// カードを覚えるための名前。同じ件は、読み直しても同じ名前になる。
  String get id;
}

/// この端末から送って、受け付けられなかった依頼。
class RefusedCard extends ConfirmCard {
  const RefusedCard(this.status);
  final IntakeStatus status;
  @override
  String get id => 'refused:${status.id}';
}

/// AIが読めなかったメモ。
class UnreadCard extends ConfirmCard {
  const UnreadCard(this.memo);
  final HubRecord memo;
  @override
  String get id => 'unread:${memo.id}';
}

/// バックアップの注意。Mac miniで確かめるもので、アプリからは答えられない。
class BackupCard extends ConfirmCard {
  const BackupCard(this.warnings);
  final List<String> warnings;
  @override
  String get id => 'backup';
}

/// 手で書き換えたため、まとめの更新が止まったプロジェクト。
class ConflictCard extends ConfirmCard {
  const ConflictCard(this.project, this.conflict);
  final HubProject project;
  final NowConflict conflict;
  @override
  String get id => 'conflict:${project.id}';
}

/// 項目についての確認（質問・返事・返事待ちの見直す日）。
sealed class ItemCard extends ConfirmCard {
  const ItemCard(this.scope, this.item);

  /// 置き場（プロジェクトIDかプロジェクト未定）と項目。
  final String scope;
  final NowItemRef item;
}

/// 任せたAIからの質問。
class QuestionCard extends ItemCard {
  const QuestionCard(super.scope, super.item);
  @override
  String get id => 'question:${item.question!.askId}';
}

/// 返事が来たかもしれない、返事待ちの項目。
class ReplyCard extends ItemCard {
  const ReplyCard(super.scope, super.item, this.reply);
  final WaitReply reply;
  @override
  String get id => 'reply:${nextItemId(scope, item.key)}:${reply.inputId}';
}

/// 見直す日が来た、返事待ちの項目。
class WaitCheckCard extends ItemCard {
  const WaitCheckCard(super.scope, super.item);
  @override
  String get id => 'check:${nextItemId(scope, item.key)}';
}

/// また始めるかを考える日が来た、休んでいるプロジェクト。
class ResumeCard extends ConfirmCard {
  const ResumeCard(this.entry, this.project);
  final SomedayEntry entry;
  final HubProject project;
  @override
  String get id => 'resume:${project.id}';
}

/// また読む日が来たメモ。
class RevisitCard extends ConfirmCard {
  const RevisitCard(this.revisit);
  final DueRevisit revisit;
  @override
  String get id => 'revisit:${revisit.revisit.inputId}';
}

/// 見直す日が来た懸念。
class ConcernCard extends ConfirmCard {
  const ConcernCard(this.project, this.concern);
  final HubProject project;
  final Concern concern;
  @override
  String get id => 'concern:${project.id}:${concern.id}';
}

/// 1件ずつ答えるものを、答える順に並べる。手当てが要るもの（失敗・止まったもの）、AIや人が待っているもの、日が来たものの順。
/// [reflection]は反映の様子（受け付けられなかった依頼と、読めなかったメモ）。
List<ConfirmCard> confirmCardsOf(
  HubRepository repo, {
  required Reflection reflection,
  required DateTime now,
  bool workSwitching = false,
}) {
  final today = hubToday(now), backup = repo.backup.warnings(now);
  final replies = <ReplyCard>[], checks = <WaitCheckCard>[];
  void wait(String scope, NowItemRef item) {
    // 頼まれたこと・AIに任せたことは、返事待ちとは別に扱う（本体と同じ）。
    if (!item.waiting ||
        item.resolved ||
        item.promised ||
        item.delegated ||
        repo.itemRequestIdFor(item.key) != null ||
        repo.waitRequestIdFor(item.key) != null) {
      return;
    }
    if (repo.waitReplyFor(scope, item) case final reply?) {
      replies.add(ReplyCard(scope, item, reply));
    } else if (waitingCheckDue(item, today) &&
        repo.scheduleRequestIdFor(item.key) == null) {
      checks.add(WaitCheckCard(scope, item));
    }
  }

  // 質問への返答も返事待ちの確認も、従来の項目を変更する操作。切り替え中は数にも含めない。
  if (!workSwitching) {
    for (final p in repo.actionableProjects) {
      for (final i in p.nowItems) {
        wait(p.id, i);
      }
    }
    for (final i in repo.unassignedWaitingActions) {
      wait(unassignedScope, i);
    }
  }
  int since(ItemCard a, ItemCard b) =>
      (a.item.waitingSince ?? '').compareTo(b.item.waitingSince ?? '');
  return [
    for (final s in reflection.refused) RefusedCard(s),
    for (final r in reflection.unread) UnreadCard(r),
    if (backup.isNotEmpty) BackupCard(backup),
    for (final p in repo.orderedProjects)
      if (p.nowConflict != null && repo.conflictRequestIdFor(p.id) == null)
        ConflictCard(p, p.nowConflict!),
    if (!workSwitching && repo.intakeFeatures.questionAnswers)
      for (final q in repo.waitingQuestions) QuestionCard(q.scope, q.item),
    ...replies..sort(since),
    ...checks..sort(since),
    for (final e in repo.dueResumes(today))
      if (repo.somedayReviewRequestIdFor('project', e.id) == null &&
          repo.projectStatusRequestIdFor(e.id) == null)
        ResumeCard(e, repo.projects[e.id]!),
    for (final r in repo.dueRevisits(today).due)
      if (repo.revisitRequestIdFor(r.revisit.inputId) == null) RevisitCard(r),
    for (final r in repo.dueConcernsAll(today))
      if (repo.concernsRequestIdFor(r.project.id) == null)
        ConcernCard(r.project, r.concern),
  ];
}

/// 種類ごとにまとめて見るもの。並べる順に書く。
enum ConfirmGroup {
  done('片付いたかも', 'あとから書いたメモに、済んだと読める文があります。'),
  stall('止まっているプロジェクト', '$projectStaleDays日以上、動きがありません。休むと、次の一手からも外れます。'),
  check('答え合わせ', '前に決めたことが、どうだったかを残します。'),
  proposal('プロジェクト案', 'プロジェクト未定のメモが、いくつかつながっています。'),
  candidate('やることの候補', 'AIがメモから拾いました。丸を押すと、自分のやることになります。'),
  policy('方針の候補', '方針にすると、AIがメモを読むときに守ります。メモに書いた言葉から拾いました。'),
  open('まだ決めていないこと', '決めたら、プロジェクトの画面の「片付けたこと」に残ります。'),
  draft('コミット履歴の下書き', 'コミットの履歴から、メモの下書きを作りました。保存するまでは、メモになりません。'),
  someday('「いつかやる」の見直し', 'しばらく見直していないものです。続けるか、やめるかを決めます。');

  const ConfirmGroup(this.title, this.note);

  /// 種類の名前と、その画面の頭に添える説明。
  final String title, note;

  /// 従来の項目だけを扱う種類。切り替え後は以前の一覧へ直接戻るときも開かない。
  bool get oldItems => const {done, check, candidate, open}.contains(this);
}

/// 済んだと読める文が見つかった項目（[hints]は、まだ「違う」と答えていないもの）。
typedef DoneHint = ({
  HubProject project,
  NowItemRef item,
  List<NowItemHint> hints,
});

/// 種類ごとにまとめて見るものの中身。使うときに、種類ごとに計算する。
class ConfirmGroups {
  ConfirmGroups(
    this.repo, {
    required this.now,
    this.picked = const {},
    this.of,
    this.workSwitching = false,
  });
  final bool workSwitching;
  final HubRepository repo;
  final DateTime now;

  /// 「今日やること」に選んだ項目のキーと、行を並べる1つのプロジェクト（[nextListOf]と同じ）。
  /// [of]が効くのは、「次の一手」と「まだ決めていないこと」の行だけ。
  final Set<String> picked;
  final HubProject? of;
  late final String today = hubToday(now);

  late final List<DoneHint> done = [
    for (final p in repo.actionableProjects)
      for (final i in p.nowItems)
        if (!i.resolved &&
            !i.someday &&
            i.hints.isNotEmpty &&
            repo.itemRequestIdFor(i.key) == null)
          if ([
                for (final h in i.hints)
                  if (repo.hintDismissRequestIdFor(i.key, h.inputId) == null) h,
              ]
              case final hints when hints.isNotEmpty)
            (project: p, item: i, hints: hints),
  ];

  /// 動きが止まっているプロジェクト（長く止まっている順）。
  late final List<HubProject> stalled = [
    for (final p in repo.actionableProjects)
      if (p.stale(now) && repo.projectStatusRequestIdFor(p.id) == null) p,
  ]..sort((a, b) => a.lastActivityAt!.compareTo(b.lastActivityAt!));

  late final List<DecisionCheckView> checks = [
    for (final v in repo.dueDecisionChecks(today))
      if (repo.decisionCheckRequestIdFor(v.record.resolution) == null) v,
  ];

  /// プロジェクト案。まとめた案の分も含めて、もとのメモが多いものから並べる（同じ数なら、本体の一覧の順）。
  late final List<ReviewCandidate> proposals = () {
    final rows = [
      for (final (i, c) in repo.review.pendingRows.indexed)
        if (c.kind == 'project' && repo.review.requestIdFor(c.id) == null)
          (at: i, item: c, memos: proposalInputs(c).length),
    ]..sort((a, b) => a.memos != b.memos ? b.memos - a.memos : a.at - b.at);
    return [for (final r in rows) r.item];
  }();

  /// プロジェクト案[item]の、もとのメモの入力ID（まとめた案の分も含む）。
  Set<String> proposalInputs(ReviewCandidate item) => {
    for (final c in [item, ...repo.review.groupMembers(item)]) ...c.inputIds,
  };

  late final List<ReviewCandidate> policies = repo.review.undecidedPolicies;

  /// 「次の一手」の並び（絞り込みなし）。
  late final NextList next = nextListOf(repo, now: now, picked: picked, of: of);
  List<NextRow> get candidates => next.candidates;

  /// 「まだ決めていないこと」の行の並び（絞り込みなし）。
  late final NextList openList = nextListOf(
    repo,
    section: 'open',
    now: now,
    picked: picked,
    of: of,
  );

  /// まだ決めていないこと。待っているもの（返事待ち・任せたこと・頼まれたこと）は「次の一手」の画面に並ぶので除く。
  /// 決まった・決めなくてよいと答えて、反映を待っているものも入っている。
  late final List<NextRow> openRows = [
    ...openList.ready,
    ...openList.due,
    ...openList.softLate,
    for (final p in openList.projects) ...p.rows,
    for (final p in openList.stale) ...p.rows,
  ];

  /// まだ決めていないこと（[openRows]）から、答えたものを、反映を待たずに外したもの。
  late final List<NextRow> open = _unanswered(openRows);

  /// 「まだ決めていないこと」のうち、いまは決めないもの（順番待ち・見直す日まで休ませたもの・次の回を待つもの）。
  /// 下に畳んで出し、件数には入れない。
  late final List<NextRow> shelved = _unanswered([
    for (final r in openList.waiting)
      if (r.item case final i? when !i.waiting && !i.delegated) r,
    ...openList.resting,
    ...openList.routines,
  ]);

  List<NextRow> _unanswered(List<NextRow> rows) => [
    for (final r in rows)
      if (r.item == null || repo.itemRequestIdFor(r.item!.key) == null) r,
  ];

  /// 「まだ決めていないこと」の下に畳んで出す、AIの読み取り。決めることではないので、件数には入れない。
  List<NextRow> get readings => openList.readings;

  late final List<({HubProject project, GitDraft draft})> drafts = [
    for (final p in repo.orderedProjects)
      if (!p.merged)
        for (final d in p.drafts)
          if (repo.draftRequestIdFor(d.id) == null) (project: p, draft: d),
  ];

  late final List<SomedayEntry> someday = [
    for (final e in repo.staleSomedayEntries(today))
      if ((!workSwitching || e.kind != 'item') && !repo.somedayAsked(e)) e,
  ];

  int count(ConfirmGroup group) => switch (group) {
    _ when workSwitching && group.oldItems => 0,
    ConfirmGroup.done => done.length,
    ConfirmGroup.stall => stalled.length,
    ConfirmGroup.check => checks.length,
    ConfirmGroup.proposal => proposals.length,
    ConfirmGroup.candidate => candidates.length,
    ConfirmGroup.policy => policies.length,
    ConfirmGroup.open => open.length,
    ConfirmGroup.draft => drafts.length,
    ConfirmGroup.someday => someday.length,
  };

  /// 中身のある種類（並べる順）。
  late final List<ConfirmGroup> present = [
    for (final g in ConfirmGroup.values)
      if (count(g) > 0) g,
  ];
}
