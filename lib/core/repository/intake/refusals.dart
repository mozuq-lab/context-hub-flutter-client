part of '../../repository.dart';

// 受け付けられなかった依頼の理由。

/// 理由のない失敗のとき、本体が記録に書く文の始まり。Mac miniで確かめる人に向けた文なので、画面の言葉に替える。
///
/// 途中で止まったものは、受付の写しが残り、Mac miniが動くたびに続きから試す。形を読めなかったもの（大きすぎる・途中で壊れたなど）は、
/// 送り直すまで変わらない。
const _unfinishedFailure = '受付操作が未完了です', _unreadableFailure = '受付形式・容量';

/// 断られたのではなく、途中で止まった依頼か（[IntakeStatus.retrying]）。
bool _unfinished(Map error) {
  final said = error['code'];
  return error['status'] == 'error' &&
      error['reason'] == null &&
      // 記号だけの古い記録（`capture-error`など）も、同じ扱いにする。
      said is String &&
      (said.startsWith(_unfinishedFailure) || _symbols(said));
}

/// 受け付けられなかった依頼の理由を、画面の言葉で示す（本体の`intakeErrorMessage`と同じ内容。呼び名と、次にすることだけをアプリに合わせる）。
///
/// 知らない理由（新しい本体）では、本体が記録に書いた文をそのまま示す。[scope]は、依頼の対象の置き場。
String _refusalDetail(HubRepository repo, Map error, {Object? scope}) {
  final reason = error['reason'];
  final known = reason is Map ? _refusalReason(repo, reason, scope) : null;
  if (known != null) return known;
  if (error['status'] == 'conflict') {
    return '同じ依頼が、別の内容で先に届いていました。';
  }
  if (_unfinished(error)) {
    return 'Mac miniが、この依頼を最後まで処理できませんでした。動くたびに、もう一度試します。何度も続くときは、Mac miniで確かめてください。';
  }
  final said = error['code'];
  if (said is String && said.startsWith(_unreadableFailure)) {
    return 'Mac miniが、この依頼を読めませんでした。長すぎるか、同期の途中で壊れたのかもしれません。もう一度操作してください。';
  }
  return said is String && !_symbols(said)
      ? said
      : 'Mac miniが、この依頼を受け付けませんでした。';
}

/// 記号だけの文（`capture-error`など。人に見せる文ではない）か。
bool _symbols(String said) => !RegExp(r'[^\x00-\x7f]').hasMatch(said);

/// 依頼[m]が指す項目の置き場。行を移す・引き継ぐ依頼では、元の行のあるところ。
Object? _refusedScope(HubRepository repo, Map<String, dynamic> m) {
  final from = switch (m) {
    {'operation': 'capture', 'meta': {'action_from_key': final String key}} ||
    {'action_from_key': final String key} => key,
    _ => null,
  };
  if (from == null) return m['project_id'];
  return repo.itemsOf(unassignedScope)?.any((i) => i.key == from) ?? false
      ? unassignedScope
      : null;
}

/// 理由の記号（`reason.code`と`reason.cause`）に合う文。知らない記号ではnull。
String? _refusalReason(HubRepository repo, Map reason, Object? scope) {
  final cause = reason['cause'], projectId = reason['project_id'];
  // 理由に入っているプロジェクトは、この端末に届いていれば名前で示す。
  final project = projectId is String && projectIdPattern.hasMatch(projectId)
      ? '「${repo.projects[projectId]?.title ?? projectId}」'
      : '';
  // 片付けた・外した項目を元に戻せるところ。プロジェクト未定の項目は「次の一手」にまとめてある。
  String undone(String section) => scope == unassignedScope
      ? '「次の一手」のいちばん下の「プロジェクト未定の、片付けた行」'
      : 'プロジェクトの画面の「$section」';

  return switch (reason['code']) {
    // ---- 項目 ----
    'item-missing' =>
      'この項目が見当たりませんでした。先に送った操作で片付いたか、似た行にまとめられたのかもしれません。読み直して、一覧を確かめてください。',
    'item-closed' when reason['state'] == 'excluded' =>
      'この項目は、もう外してあります。続けるときは、${undone('外したこと')}から元に戻してください。',
    'item-closed' => 'この項目は、もう片付いています。続けるときは、${undone('片付けたこと')}から元に戻してください。',
    'item-open' => 'この項目は、片付けた状態ではありませんでした。もう元の欄に戻っているのかもしれません。読み直して確かめてください。',
    'item-not-action' => 'この行は、AIが拾った候補です。先に「やることにする」を押してください。',
    'item-unchanged' => 'もう同じ内容になっていたので、何も変えませんでした。',
    'occurrence-changed' =>
      'この回は、もう片付いているか、期日が変わっていました（別の端末で先に片付けたのかもしれません）。'
          '${validScheduleDate(reason['due']) ? '今の期日は ${reason['due']} です。' : ''}読み直して確かめてください。',
    'not-repeating' =>
      'この項目には、繰り返しが付いていませんでした。繰り返しを外したか、日付を変えたのかもしれません。読み直して確かめてください。',
    'occurrence-out-of-range' =>
      '次の回の期日が、記録できる範囲（2099年まで）を超えるため、進めませんでした。繰り返しを外すか、期日を付け直してください。',
    'steps-refused' =>
      cause == 'changed'
          ? 'この項目の手順は、別の端末などで変わっていました。今の手順を確かめてから、もう一度操作してください。'
          : '手順に分けられるのは「次の一手」の項目だけです。「まだ決めていないこと」は、やることを足してから、そちらを手順に分けてください。',
    'progress-refused' => switch (cause) {
      'waiting' => 'この項目は返事待ちです。「返事待ちを外す」を押してから、取りかかってください。',
      'someday' => 'この項目は「いつかやる」に移してあります。元の欄へ戻してから、取りかかってください。',
      'blocked' =>
        'この項目には、まだ済んでいない「先に済ませること」があります。先に片付けるか、「先に済ませること」を外してから取りかかってください。',
      'changed' => 'この項目の「取りかかり中」は、別の端末などで変わっていました。今の様子を確かめてから、もう一度操作してください。',
      _ => '取りかかり中にできるのは「次の一手」の項目だけです。「まだ決めていないこと」は、やることを足してから、そちらに取りかかってください。',
    },
    'blocks-refused' => switch (cause) {
      'self' => '項目そのものは、先に済ませることにできません。',
      'missing' => '先に済ませる項目が見つかりませんでした。同期の後に読み直して、選び直してください。',
      'closed' => '先に済ませる項目は、もう片付いているか、外してあります。残っている項目を選んでください。',
      'cycle' =>
        '先に済ませる項目が、この項目を先に済ませることとして待っています（互いに待つと、どちらも動けなくなります）。別の項目を選んでください。',
      _ => '先に済ませることを受け付けられませんでした。読み直して確かめてください。',
    },
    'someday-refused' => switch (cause) {
      'waiting' => 'この項目は返事待ちです。「返事待ちを外す」を押してから、「いつかやる」へ移してください。',
      'someday' => 'この項目は「いつかやる」に移してあります。元の欄へ戻してから、返事待ちにしてください。',
      'not-someday' => 'この項目は「いつかやる」にありませんでした。読み直して確かめてください。',
      'missing' => '元のアイデアかプロジェクトが見つかりませんでした。同期の後に読み直して、「いつかやる」の一覧を確かめてください。',
      'not-listed' => 'このアイデアは、「いつかやる」に置いてありませんでした。読み直して、一覧を確かめてください。',
      'listed' => 'このアイデアは、もう「いつかやる」に置いてあります。',
      'not-paused' => 'このプロジェクトは、休んでいませんでした。読み直して、一覧を確かめてください。',
      'changed' => 'この項目は、別の日に「いつかやる」へ移し直してありました。読み直して確かめてください。',
      'closed' => 'このアイデアは、もうしまってあります。',
      'not-closed' => 'このアイデアは、しまってありませんでした。読み直して確かめてください。',
      'promise' => '頼まれたことは「いつかやる」へ移せません。返せないなら相手に伝えて、先に「頼まれたことから外す」を押してください。',
      'delegation' => 'AIに任せた項目は「いつかやる」へ移せません。先に「AIに任せるのをやめる」を押してください。',
      _ => null,
    },
    'item-references-refused' => switch (cause) {
      'input-missing' => '資料にする記録が見つかりませんでした。同期の後に読み直して、選び直してください。',
      'input-kind' => '資料にできるのはメモと、AIの作業の記録だけです。編集したメモは、元のメモを選んでください。',
      'url-secret' =>
        'URLに秘密情報らしい文字列（トークンなど）があるため、資料に添えませんでした。その部分を除いたURLを添えてください。',
      _ => referenceTitleSecretMessage,
    },
    'options-refused' => switch (cause) {
      'not-open' => '選択肢を並べられるのは「まだ決めていないこと」の項目だけです。次の一手は、そのまま進めるか完了にしてください。',
      'unassigned' =>
        'プロジェクト未定の行には、選択肢を並べられません。プロジェクトに移してから、その「まだ決めていないこと」に並べてください。',
      'no-options' => 'この項目には、選択肢が並んでいません。読み直して、今の項目を確かめてください。',
      'choice-missing' =>
        '選んだ選択肢が、今の並びにありません。別の端末などで直したのかもしれません。読み直して、今の選択肢から選び直してください。',
      _ => '選んだ選択肢を添えられるのは、決まったことにするときだけです。',
    },
    'question-refused' => switch (cause) {
      'not-delegated' => '質問を残せるのは、自分で「AIに任せる」の印を付けた項目だけです。',
      'open' => 'この項目には、まだ答えていない質問があります。答えが付くまで次の質問は残せません。',
      'missing' => 'この項目に、AIからの質問はありませんでした。読み直して、今の項目を確かめてください。',
      'changed' => 'この質問は、別の質問に変わっていました。読み直して、今の質問を確かめてください。',
      _ => 'この質問には、もう答えてあります。',
    },
    'decision-check-refused' => switch (cause) {
      'target' => '答え合わせの日を付けられるのは、プロジェクトの「まだ決めていないこと」を決まったことにするときだけです。',
      'date' => '答え合わせの日は、明日から$decisionCheckMaxDays日以内の日にしてください。',
      'missing' => 'この決めごとには、答え合わせの日が付いていませんでした。読み直して、今の記録を確かめてください。',
      'answered' => 'この答え合わせには、もう答えてあります。別の端末で答えたのかもしれません。',
      'reopened' => 'この項目は元に戻してあるため、次に確かめる日へは延ばせません（「よかった」「まずかった」は残せます）。',
      _ => '「まだ分からない」には次に確かめる日を付け、ほかの答えには日を付けないでください。',
    },
    'decision-mark-refused' =>
      cause == 'reopened'
          ? 'この項目は元に戻してあります。もう一度決まったことにしてから、「決めたこと」に入れてください。'
          : 'この問いが決まった記録が見つかりませんでした。読み直して、決めたことの一覧を確かめてください。',
    'unfold-refused' => switch (cause) {
      'project-missing' =>
        '分けようとした行のプロジェクトが見つかりませんでした。同期の後に読み直して、もう一度操作してください。',
      'event-conflict' => '同じ依頼で、別の行を分けた記録があります。送ったものの一覧で確かめてください。',
      _ => '分ける依頼を受け付けられませんでした。読み直して、今の行を確かめてください。',
    },
    // ---- メモ・記録 ----
    'stale-correction-target' =>
      'このメモには、先に別の編集が届いていました。読み直して、いまの文を確かめてから、もう一度編集してください。',
    'missing-correction-target' => '編集するメモが見つかりませんでした。同期の後に読み直して、確かめてください。',
    'correction-refused' => switch (cause) {
      'memo-split' => 'このメモは話ごとに分けてあります。分けたメモの方を直すか、分けるのをやめてから直してください。',
      'action-text' => '文は、1行・$actionTextChars文字以内にして、もう一度保存してください。',
      'history-limit' => 'このメモは、編集できる回数か長さの上限を超えています。続きは、新しいメモに書いてください。',
      _ => null,
    },
    'memo-split-refused' =>
      memoSplitMessages[cause] ?? memoSplitMessages['missing']!,
    'organize-retry-refused' => switch (cause) {
      'missing' => 'もう一度読んでもらうメモが見つかりませんでした。同期の後に読み直して、確かめてください。',
      'action' => '自分で足したやることは、AIが読まないので、もう一度読んでもらう必要はありません。',
      'superseded' => 'このメモは、後から編集してあります。編集した後の文をAIが読むので、もう一度頼む必要はありません。',
      'not-failed' => 'このメモは、AIがもう読み終えているか、読む順番を待っているところでした。読み直して確かめてください。',
      'changed' => '頼む前に、AIがこのメモをもう一度読んでいました。結果を確かめて、まだ読めていなければ、もう一度頼んでください。',
      _ => null,
    },
    'attachment-refused' => switch (cause) {
      'too-large' =>
        'ファイルが大きすぎます${reason['max_bytes'] is int ? '（上限${fileLimitLabel(reason['max_bytes'] as int)}）' : ''}。小さくしてから、もう一度保存してください。',
      'secret' => 'ファイルの名前に秘密情報らしい文字列があります。名前を変えてから、もう一度保存してください。',
      _ => '届いたファイルが、保存したときのものと違っていました。もう一度保存してください。',
    },
    'happened-on-invalid' =>
      cause == 'future'
          ? '出来事の日付が、記録した日（日本時間）より後でした。日付を選び直して、もう一度保存してください。'
          : '出来事の日付が古すぎました（${reason['max_days'] is int ? '${reason['max_days']}日' : '本体の設定の日数'}より前は記録できません）。本文に日付を書いて保存してください。',
    'reference-refused' => switch (cause) {
      'secret' => referenceTitleSecretMessage,
      'split' => 'このメモは話ごとに分けている（または、分けるのをやめた）ので、資料にできません。今数えている方のメモを資料にするか、元のメモなら先に分けるのをやめてください。',
      'kind' => '資料にできるのはメモと、AIの作業の記録だけです（自分で足したやることと、編集した後の文は資料にできません）。',
      _ => '資料にするメモが見つかりませんでした。同期の後に読み直して、確かめてください。',
    },
    'revisit-refused' => switch (cause) {
      'kind' => 'また読む日を付けられるのはメモと、AIの作業の記録だけです（次の一手には見直す日を使ってください）。',
      'unchanged' => 'この記録に、外す読み返しの予約はありませんでした。',
      _ => 'また読む日を付ける記録が見つかりませんでした。同期の後に読み直して、確かめてください。',
    },
    'excerpt-refused' => switch (cause) {
      'missing' => '抜き書きする記録が見つかりませんでした。同期の後に読み直して、確かめてください。',
      'kind' => '抜き書きにできるのはメモと、AIの作業の記録だけです。',
      'not-found' =>
        '選んだ文が、記録の本文に見つかりませんでした。後から編集したのかもしれません。読み直して、本文から選び直してください。',
      'duplicate' => 'この記録から同じ文を、もう抜き書きしてあります。',
      'project' => '選んだプロジェクトが見つかりませんでした。同期の後に読み直して、選び直してください。',
      _ => 'この抜き書きは、もう外してあるか、見つかりませんでした。',
    },
    // ---- プロジェクト ----
    'project-exists' => 'このプロジェクトは、もう作ってありました。読み直して、プロジェクトの一覧を確かめてください。',
    'project-overlap' =>
      '名前か別名が、既にあるプロジェクト$projectと重なるため、作りませんでした。名前を変えて作り直すか、既にあるプロジェクトを使ってください。',
    'project-merged' =>
      'このプロジェクトは${project.isEmpty ? '' : '$projectに'}統合してあるため、受け付けられませんでした。読み直して、統合先で操作してください。',
    'project-merge-changed' || 'project-change-refused'
        when cause != 'unchanged' =>
      '確かめた後に、別の端末などで内容が変わっていました。読み直して、今の内容を確かめてから、もう一度操作してください。',
    'project-change-refused' => 'もう同じ内容になっていたので、何も変えませんでした。',
    'project-merge-refused' => switch (cause) {
      'missing' => '統合元か統合先のプロジェクトが見つかりませんでした。同期の後に読み直して、確かめてください。',
      'already-merged' => '統合元は、もう統合してありました。読み直して確かめてください。',
      'target-merged' => '統合先が、統合済みのプロジェクトでした。統合先を選び直してください。',
      'has-sources' => '統合元に、ほかのプロジェクトが統合されています。先にそちらの統合を取り消してください。',
      'not-merged' => '統合されていないため、取り消せませんでした。もう取り消してあるのかもしれません。',
      'target-mismatch' => '統合先が、確かめた内容と違っていました。読み直して確かめてください。',
      _ => '統合を受け付けられませんでした。読み直して、統合元と統合先を確かめてください。',
    },
    'proposal-refused' => switch (cause) {
      'decided' => 'この案には、もう別の答えが付いています。読み直して確かめてください。',
      _ => '確かめた後に、案の内容が変わっていました。読み直して、今の案を確かめてから答えてください。',
    },
    'git-draft-refused' => switch (cause) {
      'missing' => '下書きが見つかりませんでした。もう片付けてあるのかもしれません。',
      'used' => 'この下書きは、もうメモとして保存してあります。',
      _ => '確かめた後に、下書きの内容が変わっていました。読み直して、今の下書きを確かめてください。',
    },
    'conflict-target-changed' => '確かめた後に、現状が変わっていました。読み直して、違いを確かめ直してください。',
    'conflict-missing' => 'AIの版に戻す必要がありませんでした。もう戻っているのかもしれません。',
    'milestone-refused' => switch (cause) {
      'duplicate' => '同じ名前の節目が2つあります。名前を変えてから、もう一度操作してください。',
      'passed' => '越えた節目には、項目を入れられません。今の節目かこの先の節目を選んでください。',
      _ => '選んだ節目がありませんでした。別の端末などで外したのかもしれません。読み直して、今の節目を確かめてから、もう一度操作してください。',
    },
    'metric-refused' => switch (cause) {
      'missing' =>
        '選んだ数字がありませんでした。別の端末などで外したのかもしれません。読み直して、今の数字を確かめてから、もう一度操作してください。',
      'duplicate' => '同じ名前の数字が2つあります。名前を変えてから、もう一度操作してください。',
      'future' => '先の日付の値は記録できません。今日までの日付を選んでください。',
      _ => 'その日の値は記録されていません。',
    },
    'concern-refused' => switch (cause) {
      'missing' =>
        '選んだ懸念がありませんでした。別の端末などで閉じたのかもしれません。読み直して、今の懸念を確かめてから、もう一度操作してください。',
      _ => '同じ文の懸念が2つあります。文を変えてから、もう一度操作してください。',
    },
    'goal-refused' => switch (cause) {
      'missing' =>
        '選んだ目標がありませんでした。別の端末などで閉じたのかもしれません。読み直して、今の目標を確かめてから、もう一度操作してください。',
      'duplicate' => '同じ名前の目標が2つあります。名前を変えてから、もう一度操作してください。',
      'project-missing' => '目標に結び付けるプロジェクトが見つかりませんでした。同期の後に読み直して、もう一度操作してください。',
      'project-not-active' => '目標に新しく結び付けられるのは、進行中のプロジェクトだけです。',
      _ => null,
    },
    'resume-date-refused' =>
      'また始めるかを考える日は、決めた日の翌日から${reason['max_days'] is int ? reason['max_days'] : projectResumeMaxDays}日以内の日にしてください。日を選び直して、もう一度操作してください。',
    // ---- 人・振り返り・AI ----
    'person-overlap' => () {
      final id = reason['person_id'];
      return '名前か呼び名が、登録してある人${id is String && personIdPattern.hasMatch(id) ? '「${repo.people[id]?.name ?? id}」' : ''}と重なるため、受け付けられませんでした。別の呼び名にするか、登録してある人の呼び名を見直してください。';
    }(),
    'person-changed' =>
      '確かめた後に、この人の名前や呼び名が変わっていました。読み直して、内容を確かめてから、もう一度操作してください。',
    'person-missing' => 'この人が見つかりませんでした。もう登録を外してあるのかもしれません。読み直して確かめてください。',
    'person-exists' => '同じ人が、もう登録してありました。読み直して、一覧を確かめてください。',
    'person-unchanged' => '名前・呼び名に変更がなかったため、何も変えませんでした。',
    'person-invalid' => '名前・呼び名を受け付けられませんでした（2〜100文字、呼び名は20件まで）。',
    'day-close-refused' =>
      cause == 'missing'
          ? '消す「明日の自分へ」が見当たりませんでした。別の端末で締め直したか、もう消してあります。'
          : '締めた日から$dayCloseBackDays日を過ぎて届いたため、受け付けられませんでした。',
    'period-note-refused' => 'まだ始まっていない月・年には、ひとことを残せません。',
    'insight-missing' =>
      '今週の気づきが見つかりませんでした（次の週の気づきに入れ替わったのかもしれません）。読み直して確かめてください。',
    'idea-missing' => 'アイデアが見つからないか、分類を取り消してありました。読み直して、一覧を確かめてください。',
    'idea-changed' => '確かめた後に、アイデアが作り直されていました。読み直して、内容を確かめてから、もう一度選んでください。',
    'policy-review-refused' => switch (cause) {
      'changed' => '確かめた後に、方針の内容が変わっていました。読み直して、「確認」の「いま有効な方針」で確かめ直してください。',
      'inactive' => 'この方針は、もう有効ではありませんでした（使うのをやめた・置き換えたなど）。読み直して確かめてください。',
      _ => '確かめた方針が見つかりませんでした。同期の後に読み直して、確かめてください。',
    },
    'ask-disabled' =>
      '「AIに聞く」は、Mac miniの本体の設定（ask.enabled）でオフになっています。オンにしてから、もう一度聞いてください。',
    'ask-project-missing' => '選んだプロジェクトが見つかりませんでした。選び直して、もう一度聞いてください。',
    'research-refused' =>
      cause == 'disabled'
          ? '「調べてまとめる」は、Mac miniの本体の設定（research.enabled）でオフになっています。オンにしてから、もう一度頼んでください。'
          : '選んだプロジェクトが見つかりませんでした。選び直して、もう一度頼んでください。',
    'preferences-secret' => () {
      final labels = reason['labels'];
      return 'ひな形に秘密情報らしい文字列${labels is List && labels.every((l) => l is String) && labels.isNotEmpty ? '（${labels.join('・')}）' : ''}があるため、ほかの端末とそろえませんでした。ひな形から取り除いてから、もう一度そろえてください。';
    }(),
    _ => null,
  };
}
