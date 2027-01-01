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

/// 本体が候補に付ける注意と、画面での言い方。
const reviewWarnings = {
  '根拠に新しい訂正があります。': _editedLater,
  '根拠に新しい訂正があります。最新の候補を確認してください。': _editedLater,
  '元候補が変更・欠損しています。承認時点の内容を表示しています。':
      '決めた後に、候補が作り直されたか、なくなっています。ここにあるのは、決めたときの内容です。',
  'まとめて判断した後に元候補が変更されています。': 'まとめて決めた後に、この候補が作り直されています。',
  '承認記録はありますが、プロジェクトへの反映を確認できません。': 'プロジェクトにすると決めてありますが、できたことを、まだ確かめられません。',
  '承認記録はありますが、知識への反映を確認できません。': '使うと決めてありますが、反映されたことを、まだ確かめられません。',
  '採用した知識のファイルが手で変更されているため、方針から外しています。手での変更を戻すか、ファイルを削除すると承認記録から作り直します。':
      '方針のファイルが手で変えられているため、いまは使っていません。手で変えたところを戻すか、ファイルを消すと、決めたときの内容で作り直します。',
  '候補が古いか、確認情報の同期が不足しています。': '候補が古いか、決めるための情報が、まだ届いていません。',
  '根拠のメモか確認情報が未同期です。同期後に確認してください。': _notHere,
  '根拠の原文または訂正が未同期です。': _notHere,
  '整理記録が未同期です。': _notHere,
  '候補・承認記録の形式や同期状態を確認してください。': _unread,
  '候補・根拠・承認記録を確認できません。': _unread,
  '根拠の原文・訂正・整理記録を確認できません。': _unread,
  '候補と根拠の整理記録が一致しません。': 'もとのメモを読み直した後の内容と、合っていません。読み直した後の候補があれば、そちらで決めてください。',
  '候補の出典と原文を確認できません。': 'どのメモから作った候補かを確かめられないため、決められません。',
  '承認記録のない反映先が存在します。': 'この候補と同じファイルが、決めた記録のないまま、すでにあります。',
  '置き換え元の知識を確認できません。': _noEarlier,
  '置き換え元の承認状態を確認できません。': _noEarlier,
  '置き換え元には別の後継があります。': 'この候補で置き換えるはずだったものは、もう別のものに替わっています。',
  '置き換え元への後継登録が未完了です。Miniの回復処理を待ってください。': '前に決めたものから、置き換えている途中です。次の反映を待ってください。',
  '一覧の取得中に根拠が変更されました。再読込してください。':
      'Mac miniが一覧を作っている間に、もとのメモか記録が変わりました。次の反映の後に、もう一度確かめてください。',
  '読めない判断記録があるため、判断済みの案かどうかを確認できません。Macでdoctorを実行して確認してください。':
      '前に決めた記録に読めないものがあるため、もう決めた案かどうかを確かめられません。Mac miniでdoctorを動かして確かめてください。',
  '候補の参照数が端末の上限を超えています。Mac側で確認してください。':
      '関わる記録が多すぎるため、アプリでは決められません。Mac miniで確かめてください。',
};
const _editedLater = 'もとのメモを、後から編集しています。編集した後の文から作った候補があれば、そちらで決めてください。',
    _notHere = 'もとのメモか、AIが読み取った記録が、まだ届いていません。同期した後に、もう一度確かめてください。',
    _unread = '候補か、そのもとになる記録を読めません。同期の途中なら、済んだ後に、もう一度確かめてください。',
    _noEarlier = 'この候補で置き換える、前に決めたものを確かめられません。同期した後に、もう一度確かめてください。';

/// 候補の注意[warnings]の、画面での言い方。同じことは1度だけ言い、知らない注意は、そのまま出す。
Set<String> reviewNotices(Iterable<String> warnings) => {
  for (final warning in warnings) reviewWarnings[warning] ?? warning,
};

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
  return '「${blocker.title}」をプロジェクトにする依頼が反映待ちです。反映されると、名前か呼び名が同じ${names(clashes)}は古い案になり、その案を含むまとめた依頼は全体が受け付けられなくなります。反映されるまで、まとめては決められません。${clashes.any((c) => c.id == lead.id) ? '同期して、反映を確かめてから決めてください（すべてのチェックを外すと、この案だけなら決められます）。' : '${names(clashes)}のチェックを外すと、残りの案を決められます。'}';
}

/// 方針・知識・プロジェクトにしたときに起きること（種類ごと）。
String adoptMeaning(String kind) => switch (kind) {
  'project' => 'プロジェクトにすると、この名前で新しく作ります。',
  'knowledge' => '知識にすると、必要なときにAIが参考にします。',
  _ =>
    '方針にすると、使う場所に選んだプロジェクトの画面と、「確認」の「いま有効な方針」に並びます。'
        'AIがメモを読むとき・AIと考えるとき・AIに渡す文章に、この内容を添えます。合わなくなったら、いつでも使うのをやめられます。\n'
        'これからの進め方を決めた内容でなければ、外して構いません（もとのメモとアイデアは残ります）。',
};
