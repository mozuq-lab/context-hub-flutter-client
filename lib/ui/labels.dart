import '../core/happened.dart';
import '../core/models.dart';
import '../core/parser.dart' show plainText;
import '../core/repository.dart';
import '../storage/capture_service.dart'
    show CaptureResult, intakeArchiveMinDays;

/// 保存を確かめられなかったときの案内。Inputに依頼のファイルがないと確かめられたときは、同じ操作の確認では進まないので、
/// その操作を破棄して（書いた内容は残して）送り直せることを伝える。[kept]は、書いた内容がこの画面に残っているか。
String uncertainSaveText(
  CaptureResult result, {
  DateTime? now,
  bool kept = true,
}) => !result.missing
    ? '保存できたか確かめられていません。送り直さずに、同じ操作を確認してください。'
    : '${unsavedReason(result, now: now)}'
          '${kept ? '「この操作を破棄する」を押すと、書いた内容を残したまま、新しい操作として送り直せます。' : '「この操作を破棄する」を押すと、もう一度書けます（前に書いた内容は、この端末に残っていません）。'}';

/// Inputに依頼のファイルがない操作の説明。受け付けた依頼をMac miniがまとめて片付けるほど古い操作は、届いていないと言い切らない。
String unsavedReason(CaptureResult result, {DateTime? now}) =>
    result.staleAt(now ?? DateTime.now())
    ? 'Inputにこの依頼のファイルが見当たりません。$intakeArchiveMinDays日以上前の操作のため、Mac miniが受け付けた後に、古い依頼としてまとめて片付けた可能性があります。記録に入っていないことを確かめてから破棄してください。'
    : '保存できていません。Inputにこの依頼のファイルがなく、書き込みが届いていません。';

/// 「前回見てからの変化」に出す、欄の名前。
const sectionLabels = {'current': '現在地', 'next': '次の一手', 'open': 'まだ決めていないこと'};

String timeLabel(DateTime? value) => value == null ? '未取得' : displayTime(value);

/// 手で変えたまとめの行（`NowConflict.manualLines`）を、読める文で。行の後ろに付いている出典（入力ID・日時など）と、箇条書きの
/// 印は除く。
String manualLineLabel(String line) {
  final text = plainText(line.split(RegExp(r'\s*\[IN-[0-9A-Z]+\]\(')).first);
  return text.isEmpty ? line : text;
}

/// 短い日時。時刻と並べるので、日付は1日の区切りではなく暦で示す。今日・昨日はそう書き、今年の日付は年と時間帯（JST）を省く（「今日 08:53」「12月26日 21:04」）。
String compactTime(DateTime? at, [String? today]) {
  final label = timeLabel(at), now = today ?? calendarDay();
  final m = RegExp(r'^(\d{4}-\d{2}-\d{2}) (\d{2}:\d{2})').firstMatch(label);
  if (m == null) return label;
  final date = m[1]!, time = m[2]!;
  if (date == now) return '今日 $time';
  if (date == addScheduleDays(now, -1)) return '昨日 $time';
  return '${_compactDay(date, now)} $time';
}

/// 「今日」「明日」などの選択肢の文。0時から1日の区切りまでは暦の今日とずれるので、どの日かを添える（「明日（12月30日）」）。
String dayChoiceLabel(String label, String date, [DateTime? now]) =>
    hubToday(now) == calendarDay(now)
    ? label
    : '$label（${_compactDay(date, hubToday(now))}）';

/// 今日から[days]日後（負なら前）の日を選ぶ札の文。前後1日だけは、どの日か紛れるので[dayChoiceLabel]にする。
String dayOffsetLabel(String label, int days) => days.abs() > 1
    ? label
    : dayChoiceLabel(label, addScheduleDays(hubToday(), days));

/// 「12月26日」（今年でなければ「2025年12月26日」）。
String _compactDay(String date, String today) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(date);
  if (m == null) return date;
  final md = '${int.parse(m[2]!)}月${int.parse(m[3]!)}日';
  return m[1] != today.substring(0, 4) ? '${m[1]}年$md' : md;
}

/// 記録の短い日時（[compactTime]）。日時がなければ空の文字列。
/// 出来事の日付があれば「M月D日のこと」とし、書いた日時も添える（正午に置いた時刻は出さない）。
String compactWhen(HubRecord record, [String? today]) {
  final h = happenedOf(record), now = today ?? calendarDay();
  // 出来事の日付は、今日より前しか指定できない。
  if (h != null) {
    // 0時から1日の区切りまでは「昨日」が2通りに読めるので、日付で書く。
    final when =
        h.date == addScheduleDays(now, -1) &&
            (today != null || now == hubToday())
        ? '昨日'
        : _compactDay(h.date, now);
    return '$whenのこと（${compactTime(h.recordedAt, now)}に書いた）';
  }
  final at = record.at ?? record.receivedAt ?? record.generatedAt;
  return at == null ? '' : compactTime(at, now);
}

/// 記録の詳細の日時。出来事の日付があれば、その日と実際に書いた日時を示す（発生日時はその日の正午に置いた値なので出さない）。
String recordTimeLines(HubRecord record) {
  final h = happenedOf(record);
  return h == null
      ? '発生: ${timeLabel(record.at)}'
      : '出来事の日付: ${h.date}（自分で指定）\n記録: ${displayTime(h.recordedAt)}';
}

String originLabel(String origin) => switch (origin) {
  'user-note' => '自分のメモ',
  'ai-self-report' => 'AIの作業の記録・未検証',
  'ai-generated' => 'AI生成・未検証',
  _ => origin,
};
String stateLabel(String state) => switch (state) {
  'waiting' => 'Mac miniの受け取り待ち',
  'accepted' => 'Mac miniが受け取り',
  'organized' => '読み取り済み',
  'failed' => '読み取り失敗',
  'rejected' => '受け付けられず',
  'conflict' => '競合',
  'uncertain' => '保存を確かめていない',
  'unknown' => '整合性未確認',
  'action' => '自分で足したやること（AIは書き換えません）',
  _ => state,
};

/// 記録の状態の文言。本人が足した問いは、行動と分けて示す。
/// 原文が届いている記録は、もうMac miniが受け取っている。処理記録がまだなければAIの読み取りを待っている。
String recordStateLabel(HubRecord record) => switch (record.status) {
  'action' when record.isQuestion => '自分で足した問い（AIは書き換えません）',
  'waiting' when !record.pending => 'AIの読み取り待ち',
  _ => stateLabel(record.status),
};

/// 反映待ちのメモ（[HubRecord.pending]）の行に付ける印。
String pendingMemoLabel(HubRecord record) {
  final name = record.kind == 'correction' ? '編集の反映待ち' : '反映待ち';
  return switch (record.status) {
    'accepted' => '$name · Mac miniが受け取りました。同期を待っています',
    _ => '$name · Mac miniが受け取る前です',
  };
}

/// 送ったものの、いまの様子。Mac miniの受け取り待ち → 受け取り済み → 反映済み。
String intakeStateLabel(String state) => switch (state) {
  'waiting' => 'Mac miniの受け取り待ち',
  'accepted' => 'Mac miniが受け取り済み',
  'organized' => '反映済み',
  'failed' => 'AIが読み取れませんでした',
  'rejected' => '受け付けられませんでした',
  'conflict' => '同期が競合しています',
  'unknown' => '様子を確かめられません',
  _ => stateLabel(state),
};

/// 依頼の見出し（「何の依頼: 中身」）を、中身と、何の依頼かに分ける。中身だけの見出し（メモなど）では、[kind]をnullにする。
/// 中身の頭の区分の語（「本人が追加: 」など）は、画面の行と同じく外す。
({String text, String? kind}) intakeParts(IntakeStatus status) {
  final title = status.title;
  return status.operation == 'capture' &&
          !title.startsWith('次の一手に足す') &&
          !title.startsWith('まだ決めていないことに足す') &&
          !title.startsWith('候補に「もう済んでいる」') &&
          !title.startsWith('資料として保存')
      ? (text: title, kind: null)
      : titleParts(title);
}

/// 依頼の見出し[title]を、中身と、何の依頼かに分ける（メモではないと分かっているとき）。
({String text, String? kind}) titleParts(String title) {
  final at = _kindEnd(title);
  if (at <= 0) return (text: title, kind: null);
  var text = title.substring(at + 2);
  for (final label in const [actionLabel, questionLabel]) {
    if (text.startsWith(label)) text = text.substring(label.length);
  }
  return (
    text: text,
    kind: title
        .substring(0, at)
        .replaceFirst(RegExp(r'(の?依頼|報告)(?=（[^（）]*）$|$)'), ''),
  );
}

/// 見出しの、何の依頼かと中身の区切り（「: 」）の位置。「連絡待ちの依頼（相手: 佐藤）」や「「A: 案」にして解決する報告」のように、
/// かっこの中にあるものは数えない。なければ-1。
int _kindEnd(String title) {
  var depth = 0;
  for (var i = 0; i < title.length; i++) {
    switch (title[i]) {
      case '（' || '「':
        depth++;
      case '）' || '」':
        if (depth > 0) depth--;
      case ':' when depth == 0 && title.startsWith(': ', i):
        return i;
    }
  }
  return -1;
}

/// 送ったもの1件の、いまの様子。途中で止まった依頼は、断られた依頼と分ける。
String intakeStatusLabel(IntakeStatus status) =>
    status.retrying ? '途中で止まっています' : intakeStateLabel(status.state);

/// うまくいかなかったときに、次にすること。[removable]は、この端末から片付けられる依頼か（ほかの端末の依頼には「片付ける」が出ない）。
/// [reread]は、読めなかったメモを、もう一度読んでもらえるか。
/// 途中で止まった依頼と、新しい形式の受け取りは、次にすることが説明（[IntakeStatus.detail]）に入っているので、出さない。
String? intakeNextStep(
  IntakeStatus status, {
  required bool removable,
  bool reread = true,
}) => switch (status.state) {
  'rejected' when !status.retrying =>
    '必要なら、元の画面からもう一度操作してください。'
        '${removable ? '要らなければ、「片付ける」で消せます。' : '消すときは、保存した端末で「片付ける」を押してください。'}',
  'conflict' => '同期が終わるのを待って、読み直してください。続くときは、Mac miniの同期を確かめてください。',
  'failed' when reread => 'メモは残っています。「確認」の先頭で、もう一度読んでもらえます。',
  'failed' => 'メモは残っています。Mac miniの本体が動いているか確かめてください。',
  _ => null,
};
