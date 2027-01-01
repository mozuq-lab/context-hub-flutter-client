import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/question_answer_dialog.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'next_row.dart' show nextOn, nextWritten;

/// 「AIに任せる」の印を付けた項目に、任されたAIが残した質問（本体のitem-questions）。
/// 答えるまでAIが進めないので、「確認」のカードに1件ずつ出す（confirm_card.dart）。ここには、項目の行の下と右の欄に出す分を置く。
/// 答えは本人だけが書く。
extension HubQuestions on HubViewState {
  /// 答える・答えを直す操作を出せる項目か。任せるのをやめた項目は、答えを読むAIがいないので出さない。
  bool questionAvailable(NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.questionAnswers &&
      !merged &&
      item.delegated &&
      item.question != null;

  /// 「ほか」に並べる、質問に答える操作。依頼が反映待ちの間は出さない。
  List<ItemAction> questionMenu(
    String scope,
    NowItemRef item,
    String tag, {
    required bool enabled,
    String prefix = '',
  }) => [
    if (enabled && repo.answerRequestIdFor(item.key) == null)
      ItemAction(
        ItemOp.answer,
        key: Key('${prefix}answer-$tag'),
        label: item.question!.answered ? '質問への答えを直す' : 'AIからの質問に答える',
        run: () => answerItemQuestion(context, c, scope, item),
      ),
  ];

  /// 質問のその後（答え・答えなくてよいことにした日など）。
  String questionAfter(NowItemRef item) {
    final q = item.question!;
    return switch (q.state) {
      'open' when repo.answerRequestIdFor(item.key) != null => '答えを送りました（反映待ち）',
      'open' when questionWaiting(item) => 'あなたの答え待ち',
      'open' => '答えないまま、任せるのをやめた',
      'dismissed' => '${nextOn(q.answeredOn!, hubToday())}、答えなくてよいことにした',
      _ => '${nextWritten(q.answeredOn!, hubToday())}の答え: ${q.answer}',
    };
  }

  /// 右の欄で「答える」を出せる、答えを待っている質問があるか。
  bool questionWaits(NowItemRef item, {bool merged = false}) =>
      questionAvailable(item, merged: merged) &&
      questionWaiting(item) &&
      repo.answerRequestIdFor(item.key) == null &&
      repo.questionAnswerable(item);

  /// 右の欄に出す、答えを待っている質問と「答える」。答えられる質問がなければnull。
  Widget? questionLine(String scope, NowItemRef item, {bool merged = false}) {
    if (!questionWaits(item, merged: merged)) return null;
    final look = HubLook.of(context), q = item.question!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PhraseText('AIからの質問: ${q.text}', style: look.bodyStyle),
        PhraseText(
          [
            questionAskedLabel(item),
            if (q.choices.isNotEmpty) '候補: ${q.choices.join(' / ')}',
          ].join('・'),
          style: look.noteStyle,
        ),
        HubLink(
          '答える',
          key: Key('question-label-${item.key.substring(0, 12)}'),
          semanticLabel: '答える: ${q.text}',
          onPressed: busy
              ? null
              : () => answerItemQuestion(context, c, scope, item),
        ),
      ],
    );
  }
}
