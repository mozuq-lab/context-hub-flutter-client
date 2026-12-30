part of '../models.dart';

/// 本体と同じ、AIからの質問と答えの上限（QUESTION_TEXT_CHARS・QUESTION_CHOICES_MAX・QUESTION_CHOICE_CHARS・
/// QUESTION_ANSWER_CHARS・QUESTION_ANSWER_LINES）。答えの上限は本体の一覧（`item_questions`）が優先する。
const questionTextChars = 200,
    questionChoicesMax = 4,
    questionChoiceChars = 60,
    questionAnswerChars = 500,
    questionAnswerLines = 20;

final questionIdPattern = RegExp(r'^QST-[0-9A-HJKMNP-TV-Z]{26}$');

/// 「AIに任せる」の印を付けた項目に、任されたAIが残した質問と、本人の答え（本体のitem-questions。項目一覧の`question`）。
/// 項目ごとに最後の質問だけを持つ。
class ItemQuestion {
  const ItemQuestion({
    required this.id,
    required this.askId,
    required this.state,
    required this.text,
    required this.askedOn,
    this.choices = const [],
    this.by,
    this.answer,
    this.answeredOn,
  });

  /// 効いている記録のIDと、質問そのもののID（答えるときに指定する）。
  final String id, askId;

  /// open（答えを待っている）・answered（答えた）・dismissed（取り下げた）。
  final String state;
  final String text, askedOn;

  /// 答えの候補（AIが並べた順）。ないこともある。
  final List<String> choices;

  /// 質問したAIのツール名（分かるときだけ）。
  final String? by;

  /// [by]の見せ方。
  String? get asker => by == null ? null : agentLabel(by!);
  final String? answer, answeredOn;

  bool get open => state == 'open';
  bool get answered => state == 'answered';

  /// 項目一覧の値を読む。形が合わなければnull（質問だけを出さず、項目一覧の全体は捨てない）。
  static ItemQuestion? tryParse(Object? raw) {
    if (raw is! Map) return null;
    bool line(Object? v, int max) =>
        v is String &&
        v.trim().isNotEmpty &&
        v.runes.length <= max &&
        !RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch(v);
    bool id(Object? v) => v is String && questionIdPattern.hasMatch(v);
    final state = raw['state'], choices = raw['choices'], by = raw['by'];
    final answer = raw['answer'], answeredOn = raw['answered_on'];
    // 文字数の上限は本体で変わりうるので、ここでは広めに確かめる。
    if (!id(raw['id']) ||
        !id(raw['ask_id']) ||
        !const ['open', 'answered', 'dismissed'].contains(state) ||
        !line(raw['text'], 1000) ||
        !validScheduleDate(raw['asked_on']) ||
        (choices != null &&
            (choices is! List ||
                choices.length > 20 ||
                !choices.every((c) => line(c, 1000)))) ||
        (by != null && !line(by, 200)) ||
        (answer != null) != (state == 'answered') ||
        (answer != null && (answer is! String || answer.length > 10000)) ||
        (answeredOn != null) != (state != 'open') ||
        (answeredOn != null && !validScheduleDate(answeredOn))) {
      return null;
    }
    return ItemQuestion(
      id: raw['id'],
      askId: raw['ask_id'],
      state: state,
      text: raw['text'],
      askedOn: raw['asked_on'],
      choices: choices is List
          ? List.unmodifiable(choices.cast<String>())
          : const [],
      by: by,
      answer: answer,
      answeredOn: answeredOn,
    );
  }
}

/// 答えの本文を整える（本体の`parseQuestionAnswer`と同じ。改行をそろえ、前後の空行と行末の空白を除く）。
/// 空・上限を超える・使えない文字があるときはnull。
String? parseQuestionAnswer(
  String text, {
  int maxChars = questionAnswerChars,
  int maxLines = questionAnswerLines,
}) {
  final lines = [
    for (final l in text.replaceAll(RegExp(r'\r\n?'), '\n').split('\n'))
      l.trimRight(),
  ];
  while (lines.isNotEmpty && lines.first.trim().isEmpty) {
    lines.removeAt(0);
  }
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  final answer = lines.join('\n');
  return lines.isEmpty ||
          lines.length > maxLines ||
          answer.runes.length > maxChars ||
          lines.any(RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]').hasMatch)
      ? null
      : answer;
}

/// 本人の答えを待っている質問か（任せた印のある項目の、答えていない質問。本体の`questionWaiting`と同じ）。
bool questionWaiting(NowItemRef item) =>
    item.delegated && (item.question?.open ?? false);

/// 「AIに任せる」の最後に動いた日（任せた日・作業したAIが作業要約で名指しした日・AIが質問した日・本人が答えた日の
/// いちばん新しいもの）。本体の`delegationMoved`と同じ。
String delegationMoved(NowItemRef item) =>
    [
      item.worked?.on,
      item.question?.askedOn,
      item.question?.answeredOn,
    ].nonNulls.fold(
      item.delegationSince!,
      (latest, day) => day.compareTo(latest) > 0 ? day : latest,
    );

/// 任せてから[days]日以上動きがないか（本体の`delegationStale`と同じ）。
/// 本人の答えを待っている間は、止まっているのはAIではないので数えない。
bool delegationStale(NowItemRef item, String today, int days) =>
    !(item.question?.open ?? false) &&
    waitingDays(delegationMoved(item), today) >= days;
