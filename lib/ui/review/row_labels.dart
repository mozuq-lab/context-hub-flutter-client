part of '../review_view.dart';

// 一覧の行と詳細に添える表示（状態・まとめた案・似ているプロジェクト・方針の見直し・答えの様子）と、方針などにしたときの説明。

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

/// 方針がどこで使われるかの説明（「確認」とプロジェクトの画面でそろえる）。
const policyUseNote = 'AIがメモを読むとき・AIと考えるとき・AIに渡す文章に添えています。';

/// 決めた方針の見直しの状態。見直す時期の方針と、「まだ有効」の依頼を保存済みの方針だけ。ほかはnull。
String? policyNote(ReviewRepository r, ReviewCandidate i) {
  final review = i.policyReview;
  if (!i.keepable || review == null) return null;
  if (r.policyKeepRequestIdFor(i.id) != null) return '「まだ有効」と記録（反映待ち）';
  return review.due
      ? '見直す時期（${review.confirmedAt == null ? '決めて' : '前回確かめて'}から${review.days}日）'
      : null;
}

extension on ReviewCandidate {
  /// 種類を添えるか。「方針にしました」のように、様子だけで種類が分かるものには付けない。
  bool get kindShown => status != 'approved' || kind == 'preference';
}

/// 一覧の行の、文の下に添える短い語。種類、決めた後の様子、まとめた案、似たプロジェクト、答えの様子の順。
List<String> candidateNotes(ReviewRepository r, ReviewCandidate i) {
  final members = r.groupMembers(i),
      similar = similarProjectTitles(r, [i, ...members]),
      retiring = !i.retired && r.retirementRequestIdFor(i.id) != null;
  return [
    if (i.kindShown) i.label,
    if (i.status != 'pending') reviewState(i) else if (i.broughtBack) '元に戻しました',
    if (members.isNotEmpty) '同じ対象の案${members.length}件をまとめています',
    if (i.coveredBy case final lead?)
      '「${r.byId(lead)?.title ?? lead}」とまとめて決めました',
    if (similar.isNotEmpty) '似たプロジェクトがあります: ${similar.join('、')}',
    if (i.rejectable)
      if (r.requestIdFor(i.id) != null)
        '答えは反映待ち'
      else if (r.failedRequestIdFor(i.id) != null)
        '前の答えは受け付けられませんでした'
      else if (members.any((m) => r.failedRequestIdFor(m.id) != null))
        'まとめた案の前の答えは受け付けられませんでした',
    if (retiring) '使うのをやめるよう頼みました（反映待ち）' else ?policyNote(r, i),
  ];
}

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

/// 方針・知識・プロジェクトにしたときに起きること（種類ごと）。
String adoptMeaning(String kind) => switch (kind) {
  'project' => 'プロジェクトにすると、この名前で新しく作ります。',
  'knowledge' => '知識にすると、必要なときにAIが参考にします。',
  _ =>
    '方針にすると、使う場所に選んだプロジェクトの画面と、「確認」の「いま有効な方針」に並びます。'
        'AIがメモを読むとき・AIと考えるとき・AIに渡す文章に、この内容を添えます。合わなくなったら、いつでも使うのをやめられます。\n'
        'これからの進め方を決めた内容でなければ、外して構いません（元のメモとアイデアは残ります）。',
};
