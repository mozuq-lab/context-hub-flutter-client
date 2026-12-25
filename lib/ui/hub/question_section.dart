import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/question_answer_dialog.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_detail_page.dart';

/// 「AIに任せる」の印を付けた項目に、任されたAIが残した質問（本体のitem-questions）。
/// 答えるまでAIが進めないので、ホームと「次の一手」の先頭のほうに置く。答えは本人だけが書く。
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
        'dismissed' => '${q.answeredOn}に取り下げた',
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

  /// 行の下に添える、答えを待っている質問。押すと答えるダイアログを開く。依頼が反映待ちならそのことを示す。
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
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: Key('question-label-$tag'),
      onTap: busy ? null : () => answerItemQuestion(context, c, scope, item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.help_outline, size: 14, color: scheme.primary),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                'AIからの質問: ${item.question!.text}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 「AIからの質問」の欄（聞いた日の古い順）。[prefix]は画面ごとの鍵の頭。[limit]件を超えたら残りの件数を示す。
  List<Widget> questionSection(String prefix, {int? limit}) {
    if (!repo.intakeFeatures.questionAnswers) return const [];
    final rows = repo.waitingQuestions;
    if (rows.isEmpty) return const [];
    final shown = limit == null ? rows : rows.take(limit).toList();
    return [
      sectionHeading(
        'AIからの質問（${rows.length}件）',
        key: Key('$prefix-questions'),
        note: '任せた項目について、AIがあなたに聞いています。答えると、任せたAIが次に一覧を読んだときに受け取ります。答えなくてよければ取り下げてください。',
      ),
      groupCard([
        for (final r in shown)
          ListTile(
            key: Key('$prefix-question-${r.item.key.substring(0, 12)}'),
            title: Text(r.item.question!.text),
            subtitle: Text(
              [
                questionAskedLabel(r.item),
                '${r.scope == unassignedScope ? 'プロジェクト未定' : repo.projects[r.scope]?.title ?? r.scope}の「${clip(r.item.display, 60)}」',
                if (r.item.question!.choices.isNotEmpty)
                  '候補: ${r.item.question!.choices.join(' / ')}',
              ].join('\n'),
            ),
            trailing: TextButton(
              key: Key('$prefix-answer-${r.item.key.substring(0, 12)}'),
              onPressed: busy
                  ? null
                  : () => answerItemQuestion(context, c, r.scope, r.item),
              child: const Text('答える'),
            ),
            onTap: () => openItemDetail(r.scope, r.item),
          ),
      ]),
      if (rows.length > shown.length)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            'ほかに${rows.length - shown.length}件あります（「次の一手」の「AIからの質問」にすべて並びます）。',
            style: noteStyle(context),
          ),
        ),
      const SizedBox(height: 12),
    ];
  }
}
