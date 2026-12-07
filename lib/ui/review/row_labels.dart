part of '../review_view.dart';

// 一覧の行と詳細に添える表示（状態・まとめた案・似ているプロジェクト・方針の見直し・依頼の状況・使う場所）と、採用したときの説明。

String reviewState(ReviewCandidate i) => switch (i.status) {
  'pending' => '未承認',
  'approved' =>
    i.retired
        ? '承認済み・適用停止'
        : i.reflected
        ? '承認済み・反映済み'
        : '承認済み・反映待ち',
  'rejected' => '却下済み',
  'stale' => '古い候補・採用できません',
  _ => '同期・形式の確認が必要',
};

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

/// 確認待ちのプロジェクト案（[items]）と同じ対象を指すと本体が見なした、既にあるプロジェクトの名前。
/// 名前は確認待ち一覧のプロジェクトの一覧から引き、見つからなければIDを示す。対応前の本体では空。
List<String> similarProjectTitles(
  ReviewRepository r,
  Iterable<ReviewCandidate> items,
) => [
  for (final id in {for (final i in items) ...i.similarProjects})
    r.projects.where((p) => p['id'] == id).firstOrNull?['title'] as String? ??
        id,
];

/// 既にあるプロジェクトと似ている確認待ちのプロジェクト案を、一覧の行で示す。
String similarNote(ReviewRepository r, ReviewCandidate i) {
  final titles = similarProjectTitles(r, [i, ...r.groupMembers(i)]);
  return titles.isEmpty ? '' : '\n似たプロジェクトがあります: ${titles.join('、')}';
}

/// 採用した方針の見直しの状態を、一覧の行に添える。見直す時期の方針と、「まだ有効」の依頼を保存済みの方針だけ。
String policyNote(ReviewRepository r, ReviewCandidate i) {
  final review = i.policyReview;
  if (!i.keepable || review == null) return '';
  if (r.policyKeepRequestIdFor(i.id) != null) {
    return '\n「まだ有効」を依頼済み・Mac miniの記録待ち';
  }
  return review.due
      ? '\n見直す時期（${review.confirmedAt == null ? '採用' : '前回確かめて'}から${review.days}日）'
      : '';
}

/// 採用・却下の依頼の状況を、一覧の行に添える。
String requestNote(ReviewRepository r, ReviewCandidate i) => !i.rejectable
    ? ''
    : r.requestIdFor(i.id) != null
    ? '\n依頼保存済み・Mac miniの判断待ち'
    : r.failedRequestIdFor(i.id) != null
    ? '\n前の依頼は受け付けられませんでした'
    : r.groupMembers(i).any((m) => r.failedRequestIdFor(m.id) != null)
    ? '\nまとめた案の前の依頼は受け付けられませんでした'
    : '';

/// まとめた判断を止めている理由と、どの案を外せば判断できるかの説明。
/// [clashes]は、採用を依頼済みの[blocker]と名前か別名が同じ、判断する案（代表の案[lead]とまとめる案）。
String groupBlockedNote(
  ReviewCandidate blocker,
  ReviewCandidate lead,
  List<ReviewCandidate> clashes,
) {
  String names(Iterable<ReviewCandidate> items) =>
      items.map((c) => '「${c.title}」').join();
  return '「${blocker.title}」の採用を依頼済みです。採用が反映されると、名前か別名が同じ${names(clashes)}は古い案になり、その案を含むまとめた依頼は全体が受け付けられなくなります。反映されるまで、まとめた判断は依頼できません。${clashes.any((c) => c.id == lead.id) ? '同期して、採用の反映を確かめてから判断してください（すべてのチェックを外すと、この案だけの判断はできます）。' : '${names(clashes)}のチェックを外すと、残りの案を判断できます。'}';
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

/// 採用したときに起きること（種類ごと）。
String adoptMeaning(String kind) => switch (kind) {
  'project' => '採用すると、このプロジェクトを作ります。',
  'knowledge' => '採用すると、参考の知識として、必要なときにAIが参照します。',
  _ =>
    '採用すると「方針」になり、使う場所に選んだプロジェクトの画面と、確認待ちの「いま有効な方針」に並びます。'
        'AIがメモを整理するとき・質問に答えてまとめるとき・AI向けにコピーする資料に、この内容を添えます。合わなくなったら適用停止できます。\n'
        'これからの進め方を決めた内容でなければ、却下して構いません（元のメモとアイデアは残ります）。',
};
