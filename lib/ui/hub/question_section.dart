import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/question_answer_dialog.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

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

  /// 「…」の操作に並べる、質問に答える操作。依頼が反映待ちの間は出さない。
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

  /// 項目の詳細に出す、質問と答え。質問がなければnull。
  String? questionDetail(NowItemRef item) {
    final q = item.question;
    if (q == null) return null;
    return [
      '${q.text}（${questionAskedLabel(item)}）',
      if (q.open && q.choices.isNotEmpty) '候補: ${q.choices.join(' / ')}',
      switch (q.state) {
        'open' => questionState(item) ?? '答えないまま、任せるのをやめた',
        'dismissed' => '${q.answeredOn}に、答えなくてよいことにした',
        _ => '答え（${q.answeredOn}）: ${q.answer}',
      },
    ].join('\n');
  }

  /// 答えを待っている質問の今の状態。待っていなければnull。
  String? questionState(NowItemRef item) => !questionWaiting(item)
      ? null
      : repo.answerRequestIdFor(item.key) != null
      ? '答えを依頼済み（反映待ち）'
      : 'あなたの答え待ち';

  /// 行の下に添える、答えを待っている質問と「答える」。依頼が反映待ちならそのことを示す。
  Widget questionLine(String scope, NowItemRef item, {bool merged = false}) {
    final tag = item.key.substring(0, 12);
    if (repo.answerRequestIdFor(item.key) != null) {
      return Padding(
        key: Key('question-pending-$tag'),
        padding: const EdgeInsets.only(top: 2),
        child: Text('AIからの質問への答えを依頼済み（反映待ち）', style: noteStyle(context)),
      );
    }
    if (!questionAvailable(item, merged: merged) ||
        !questionWaiting(item) ||
        !repo.questionAnswerable(item)) {
      return const SizedBox.shrink();
    }
    final text = item.question!.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhraseText('AIからの質問: $text', style: HubLook.of(context).bodyStyle),
          HubLink(
            '答える',
            key: Key('question-label-$tag'),
            semanticLabel: '答える: $text',
            onPressed: busy
                ? null
                : () => answerItemQuestion(context, c, scope, item),
          ),
        ],
      ),
    );
  }
}
