import 'answer_undos.dart' show undoneAnswerOf;
import 'json_record.dart';
import 'models.dart' show scheduleDatePattern, validScheduleDate, addScheduleDays;
import 'parser.dart' show inputIdPattern, projectIdPattern;

/// 決めたことの答え合わせ（本体の`packages/core/src/item-decision-checks.ts`）。
/// 未解決を解決にするとき、本人が任意で「答え合わせの日」を付ける（item-resolutionの`check_on`）。その日が来たら、
/// 「確認」と週次レビューに「「直接渡す」にした（3か月前）どうだった？」と出し、本人が「よかった」「まずかった」
/// 「まだ分からない（日を延ばす）」とひとことを残す（item-decision-check）。AIは評価しない。NOW・整理用のモデルには載せない。
/// 記録は`90_system/decision-checks/DCK-*.json`（答え合わせの日を付けた記録と、答えた記録）。

/// 記録の置き場。
const decisionChecksDir = '90_system/decision-checks';
final decisionCheckPathPattern = RegExp(
  r'^90_system/decision-checks/(DCK-[0-9A-HJKMNP-TV-Z]{26})\.json$',
);
final _resolutionId = RegExp(r'^RES-[0-9A-HJKMNP-TV-Z]{26}$');
final _itemKey = RegExp(r'^[a-f0-9]{64}$');

/// 答えの値と表示（本体の`decisionCheckOutcomeLabels`と同じ）。
const decisionCheckOutcomes = ['good', 'bad', 'unsure'];
const decisionCheckOutcomeLabels = {
  'good': 'よかった',
  'bad': 'まずかった',
  'unsure': 'まだ分からない',
};

/// 答え合わせの日として付けられる、今日からの日数の上限（本体の`DECISION_CHECK_MAX_DAYS`。断られた理由の文に使う）。
const decisionCheckMaxDays = 731;

/// 本体の`intake-features.json`の`item_decision_checks`（対応前の本体はnull）。
typedef DecisionCheckLimits = ({
  int noteMaxChars,
  List<int> presetMonths,
  int maxDays,
  int homeLimit,
  int recent,
});

/// 1件の記録。[outcome]がnullなら答え合わせの日を付けた最初の記録、答えた記録は答えとひとこと（任意）を持つ。
class DecisionCheck {
  const DecisionCheck({
    required this.id,
    required this.projectId,
    required this.itemKey,
    required this.text,
    required this.inputId,
    required this.resolution,
    required this.checkOn,
    required this.outcome,
    required this.createdAt,
    this.note,
    this.undoes,
  });

  /// 記録ID（DCK-…）と、記録したときのプロジェクト・項目キー・本文・根拠の入力。
  final String id, projectId, itemKey, text, inputId;

  /// 解決の記録ID（RES-…）と答え合わせの日（「まだ分からない」なら延ばした日）。
  final String resolution, checkOn;
  final String? outcome, note;
  final DateTime createdAt;

  /// 答えを取り消して、答える前に戻した記録なら、取り消した答えの記録のID。
  final String? undoes;

  /// よかった・まずかったで答え終えたか。
  bool get answered => outcome == 'good' || outcome == 'bad';

  /// 記録の本文を読む。形が違えば[RecordFormatException]（上位の版は呼び出し側が先に区別する）。
  factory DecisionCheck.read(JsonRecord r, String id) {
    r.requireVersion(1);
    r.check('id', r['id'] == id);
    r.check('section', r['section'] == 'open');
    final outcome = r.has('outcome')
        ? r.oneOf('outcome', decisionCheckOutcomes)
        : null;
    final note = r.optStr('note', nonBlank: true);
    r.check('note', note == null || outcome != null, '答えた記録にだけ付けます');
    r.check('note', note == null || validDecisionCheckNote(note, 1000));
    return DecisionCheck(
      id: id,
      projectId: r.str('project_id', pattern: projectIdPattern),
      itemKey: r.str('item_key', pattern: _itemKey),
      text: r.str('text'),
      inputId: r.str('input_id', pattern: inputIdPattern),
      resolution: r.str('resolution', pattern: _resolutionId),
      checkOn: r.date('check_on'),
      outcome: outcome,
      note: note,
      createdAt: r.time('created_at'),
      undoes: undoneAnswerOf(r['source_event_id']),
    );
  }
}

/// 「確認」・週次レビュー・詳細に出す答え合わせ（本体の`DecisionCheckView`）。
class DecisionCheckView {
  const DecisionCheckView({
    required this.record,
    required this.scope,
    required this.itemKey,
    required this.resolvedOn,
    this.chosen,
    this.answeredOn,
  });

  /// 解決の記録IDごとの最後の記録。
  final DecisionCheck record;

  /// 今の置き場（統合したプロジェクトは統合先）と、そこでの項目キー。
  final String scope, itemKey;

  /// 解決した日（日本時間）と、残した決めたこと（選んだ案の名前か、自分で書いた文）、答えた日（よかった・まずかったのとき）。
  final String resolvedOn;
  final String? chosen, answeredOn;

  /// 何を決めたか（「「X」にした」か「「本文」を決めた」）。
  String decided([String Function(String text)? clip]) =>
      decidedText(chosen, record.text, clip);
}

/// 何を決めたかの表示（本体の`decidedText`にあたる。言い方はアプリの呼び名に合わせる）。
String decidedText(
  String? chosen,
  String text, [
  String Function(String text)? clip,
]) => chosen != null
    ? '「$chosen」にした'
    : '「${clip == null ? text : clip(text)}」を決めた';

/// 答えた答え合わせの経緯の行（「→ 3か月後: よかった（ひとこと）」）。本体の`decisionCheckAnswerText`と同じ。
String decisionCheckAnswerText(DecisionCheckView v) {
  final outcome = v.record.outcome;
  if (outcome == null) return '';
  final note = v.record.note;
  return '→ ${v.answeredOn != null ? '${elapsedLabel(v.resolvedOn, v.answeredOn!)}後' : '答え合わせ'}: ${decisionCheckOutcomeLabels[outcome]}${note != null ? '（$note）' : ''}';
}

/// ひとことの形（本体の`decisionCheckNoteSchema`と同じ: 1行・[max]文字以内・前後に空白なし・制御文字と行区切りなし）。
/// 文字数は本体と同じくUTF-16の長さで数える。
bool validDecisionCheckNote(String note, int max) =>
    note.isNotEmpty &&
    note.length <= max &&
    note.trim() == note &&
    !RegExp(r'[\u0000-\u001f\u007f-\u009f\u2028\u2029]').hasMatch(note);

int _daysInMonth(int year, int month) =>
    DateTime.utc(year, month + 1, 0).day;

/// 日付に[months]か月を足す（その月にない日は月末に丸める）。本体の`addMonthsClamped`と同じ。
String addMonthsClamped(String date, int months) {
  final m = scheduleDatePattern.firstMatch(date)!;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final index = y * 12 + (mo - 1) + months;
  final year = (index / 12).floor(), month = index - year * 12 + 1;
  final day = d < _daysInMonth(year, month) ? d : _daysInMonth(year, month);
  return '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
}

/// 2つの日の間の長さの表示（「3か月」「12日」）。本体の`elapsedLabel`と同じ。
String elapsedLabel(String from, String to) {
  if (to.compareTo(from) <= 0) return '0日';
  final f = scheduleDatePattern.firstMatch(from)!,
      t = scheduleDatePattern.firstMatch(to)!;
  final fy = int.parse(f[1]!), fm = int.parse(f[2]!), fd = int.parse(f[3]!);
  final ty = int.parse(t[1]!), tm = int.parse(t[2]!), td = int.parse(t[3]!);
  var months = (ty - fy) * 12 + (tm - fm);
  if (addMonthsClamped(from, months).compareTo(to) > 0) months--;
  if (months >= 1) return '$monthsか月';
  return '${DateTime.utc(ty, tm, td).difference(DateTime.utc(fy, fm, fd)).inDays}日';
}

/// 答え合わせの日として受け付けるか（明日から[maxDays]日以内）。本体の`decisionCheckDateAllowed`と同じ。
bool decisionCheckDateAllowed(String date, String today, int maxDays) =>
    validScheduleDate(date) &&
    date.compareTo(today) > 0 &&
    date.compareTo(addScheduleDays(today, maxDays)) <= 0;
