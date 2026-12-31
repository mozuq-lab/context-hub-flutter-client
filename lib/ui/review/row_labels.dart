part of '../review_view.dart';

// 一覧の行と詳細に添える表示（状態・まとめた案・似ているプロジェクト・方針の見直し・依頼の状況・使う場所）と、採用したときの説明。

/// 候補の決め方の言葉。プロジェクト案は「プロジェクトにする・作らない」、参考の知識は「知識にする・外す」、
/// 方針は「方針にする・外す」。[take]・[drop]はボタン、[taken]・[dropped]は決めた後の言葉。
({String take, String drop, String taken, String dropped}) reviewWords(
  String kind,
) => switch (kind) {
  'project' => (
    take: 'プロジェクトにする',
    drop: '作らない',
    taken: 'プロジェクトにしました',
    dropped: '作らないことにしました',
  ),
  'knowledge' => (
    take: '知識にする',
    drop: '外す',
    taken: '知識にしました',
    dropped: '外しました',
  ),
  _ => (take: '方針にする', drop: '外す', taken: '方針にしました', dropped: '外しました'),
};

String reviewState(ReviewCandidate i) {
  final words = reviewWords(i.kind);
  return switch (i.status) {
    'pending' => i.broughtBack ? '元に戻しました・まだ決めていません' : 'まだ決めていません',
    'approved' =>
      i.retired
          ? '${words.taken}・いまは使っていません'
          : i.reflected
          ? '${words.taken}・反映済み'
          : '${words.taken}・反映待ち',
    'rejected' =>
      !i.undone
          ? words.dropped
          : i.undoneAs == null
          ? '${words.dropped}・もう選べません'
          : '${words.dropped}・元に戻しました',
    'stale' => '古くなった候補',
    _ => '同期か形式を確かめてください',
  };
}

/// 同じ対象を指すプロジェクト案のまとめを、一覧の行に添える。
/// 代表の案には根拠のメモの件数（まとめた案の数＋1）を、まとめて判断された案には代表の案の名前を示す。
String groupNote(ReviewRepository r, ReviewCandidate i) {
  final members = r.groupMembers(i).length;
  if (members > 0) return ' · 根拠のメモ${members + 1}件（同じ対象の案をまとめて表示）';
  if (i.coveredBy case final lead?) {
    return ' · 「${r.byId(lead)?.title ?? lead}」とまとめて判断';
  }
  return '';
}

/// 決めていないプロジェクト案（[items]）と同じ対象を指すと本体が見なした、既にあるプロジェクトの名前。
/// 名前は「確認」の一覧のプロジェクトの一覧から引き、見つからなければIDを示す。対応前の本体では空。
List<String> similarProjectTitles(
  ReviewRepository r,
  Iterable<ReviewCandidate> items,
) => [
  for (final id in {for (final i in items) ...i.similarProjects})
    r.projects.where((p) => p['id'] == id).firstOrNull?['title'] as String? ??
        id,
];

/// 既にあるプロジェクトと似ている、決めていないプロジェクト案を、一覧の行で示す。
String similarNote(ReviewRepository r, ReviewCandidate i) {
  final titles = similarProjectTitles(r, [i, ...r.groupMembers(i)]);
  return titles.isEmpty ? '' : '\n似たプロジェクトがあります: ${titles.join('、')}';
}

/// 決めた方針の見直しの状態を、一覧の行に添える。見直す時期の方針と、「まだ有効」の依頼を保存済みの方針だけ。
String policyNote(ReviewRepository r, ReviewCandidate i) {
  final review = i.policyReview;
  if (!i.keepable || review == null) return '';
  if (r.policyKeepRequestIdFor(i.id) != null) {
    return '\n「まだ有効」と記録（反映待ち）';
  }
  return review.due
      ? '\n見直す時期（${review.confirmedAt == null ? '決めて' : '前回確かめて'}から${review.days}日）'
      : '';
}

/// 方針にする・外すなどの依頼の状況を、一覧の行に添える。
String requestNote(ReviewRepository r, ReviewCandidate i) => !i.rejectable
    ? ''
    : r.requestIdFor(i.id) != null
    ? '\n決めたことは反映待ち'
    : r.failedRequestIdFor(i.id) != null
    ? '\n前の依頼は受け付けられませんでした'
    : r.groupMembers(i).any((m) => r.failedRequestIdFor(m.id) != null)
    ? '\nまとめた案の前の依頼は受け付けられませんでした'
    : '';

/// まとめた判断を止めている理由と、どの案を外せば判断できるかの説明。
/// [clashes]は、プロジェクトにする依頼を済ませた[blocker]と名前か別名が同じ、判断する案（代表の案[lead]とまとめる案）。
String groupBlockedNote(
  ReviewCandidate blocker,
  ReviewCandidate lead,
  List<ReviewCandidate> clashes,
) {
  String names(Iterable<ReviewCandidate> items) =>
      items.map((c) => '「${c.title}」').join();
  return '「${blocker.title}」をプロジェクトにする依頼が反映待ちです。反映されると、名前か別名が同じ${names(clashes)}は古い案になり、その案を含むまとめた依頼は全体が受け付けられなくなります。反映されるまで、まとめては決められません。${clashes.any((c) => c.id == lead.id) ? '同期して、反映を確かめてから決めてください（すべてのチェックを外すと、この案だけなら決められます）。' : '${names(clashes)}のチェックを外すと、残りの案を決められます。'}';
}

/// プロジェクトの名前。分からないとき（プロジェクトが未同期など）はnull。
String? _projectTitle(HubController c, String? id) {
  final title = c.repository?.projects[id]?.title;
  return title == null || title.trim().isEmpty ? null : title;
}

/// 使う場所の表示。プロジェクトは名前で示し、名前が分からないときだけIDで示す。
String targetLabel(HubController c, AdoptionTarget target) =>
    target.label(_projectTitle(c, target.projectId));

/// 使う場所を名前で示したプロジェクトのID（名前に小さく添える）。共通の方針と、IDで示しているときはnull。
String? targetIdNote(HubController c, AdoptionTarget target) =>
    _projectTitle(c, target.projectId) == null ? null : target.projectId;

/// 方針・知識・プロジェクトにしたときに起きること（種類ごと）。
String adoptMeaning(String kind) => switch (kind) {
  'project' => 'プロジェクトにすると、この名前で新しく作ります。',
  'knowledge' => '知識にすると、必要なときにAIが参考にします。',
  _ =>
    '方針にすると、使う場所に選んだプロジェクトの画面と、「確認」の「いま有効な方針」に並びます。'
        'AIがメモを読むとき・AIと考えるとき・AIに渡す文章に、この内容を添えます。合わなくなったら、いつでも使うのをやめられます。\n'
        'これからの進め方を決めた内容でなければ、外して構いません（元のメモとアイデアは残ります）。',
};
