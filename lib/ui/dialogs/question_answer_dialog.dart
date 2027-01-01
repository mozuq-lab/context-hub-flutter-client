import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/rebase.dart';
import '../hub/next_row.dart' show nextOn;
import '../parts.dart';
import '../send_written.dart';

/// ダイアログの答え（nullなら質問を取り下げる）と、書いたときに見ていた答え（まだ答えていなければnull）。
typedef QuestionReply = Edit<String?, String?>;

/// 任せたAIからの質問に答えるダイアログ。候補を選ぶか、自分の言葉で書く。答えていない質問は取り下げられる。
class QuestionAnswerDialog extends StatefulWidget {
  const QuestionAnswerDialog({
    super.key,
    required this.item,
    required this.question,
    this.maxChars = questionAnswerChars,
    this.maxLines = questionAnswerLines,
    this.initial,
  });
  final NowItemRef item;
  final ItemQuestion question;

  /// 答えの文字数と行数の上限（本体の`item_questions`）。
  final int maxChars, maxLines;

  /// 最初に入れておく、前に書いた答え（[sendWritten]）。なければ、前に答えた内容。
  final String? initial;

  @override
  State<QuestionAnswerDialog> createState() => _QuestionAnswerDialogState();
}

class _QuestionAnswerDialogState extends State<QuestionAnswerDialog> {
  late final answer = TextEditingController(
    text: widget.initial ?? widget.question.answer ?? '',
  );

  @override
  void dispose() {
    answer.dispose();
    super.dispose();
  }

  void _close(String? text) => Navigator.pop<QuestionReply>(context, (
    seen: widget.question.answer,
    next: text,
  ));

  void _pick(String choice) => setState(
    () => answer.value = TextEditingValue(
      text: choice,
      selection: TextSelection.collapsed(offset: choice.length),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final q = widget.question,
        theme = Theme.of(context),
        parsed = parseQuestionAnswer(
          answer.text,
          maxChars: widget.maxChars,
          maxLines: widget.maxLines,
        );
    final problem = parsed == null && answer.text.trim().isNotEmpty
        ? '${widget.maxChars}文字・${widget.maxLines}行までの文章で入力してください。'
        : null;
    return HubAlertDialog(
      key: const Key('question-dialog'),
      title: Text(q.answered ? '質問への答えを直す' : 'AIからの質問に答える'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('任せた項目: ${widget.item.shown}', style: noteStyle(context)),
              const SizedBox(height: 8),
              SelectableText(
                q.text,
                key: const Key('question-text'),
                style: theme.textTheme.titleSmall?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 4),
              Text(questionAskedLabel(widget.item), style: noteStyle(context)),
              if (q.choices.isNotEmpty) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (i, choice) in q.choices.indexed)
                      ChoiceChip(
                        key: Key('question-choice-$i'),
                        // 長い候補も、途中で切らずに折り返して示す。
                        label: Text(choice, softWrap: true, maxLines: 4),
                        selected: answer.text.trim() == choice,
                        onSelected: (_) => _pick(choice),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                key: const Key('question-answer'),
                controller: answer,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: q.choices.isEmpty ? '答え' : '答え（候補を選ぶか、自分の言葉で）',
                  alignLabelWithHint: true,
                  counterText:
                      '${answer.text.trim().runes.length}/${widget.maxChars}',
                  errorText: problem,
                  errorMaxLines: 2,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Text(
                '答えは、任せたAIが次に任せた項目の一覧を読んだときに受け取ります。項目の状態や期日は変わりません。'
                '${q.open ? '答えなくてよければ「答えなくてよい」を選んでください。' : ''}',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        if (q.open)
          TextButton(
            key: const Key('question-dismiss'),
            onPressed: () => _close(null),
            child: const Text('答えなくてよい'),
          ),
        FilledButton(
          key: const Key('question-submit'),
          onPressed: parsed == null || parsed == q.answer
              ? null
              : () => _close(parsed),
          child: Text(q.answered ? '直す' : '答える'),
        ),
      ],
    );
  }
}

/// 質問したAIと日付（「codex・12/22に質問」）。AIの名前が分からなければ、任せた相手の名前を使う。
String questionAskedLabel(NowItemRef item) => [
  ?item.question!.asker ?? item.delegationTo,
  '${nextOn(item.question!.askedOn, hubToday())}質問',
].join('・');

/// 任せたAIからの質問に答える（答えを直す・取り下げる）。答えは、保存の前に秘密情報らしい文字列を確かめる。
Future<void> answerItemQuestion(
  BuildContext context,
  HubController c,
  String scope,
  NowItemRef item,
) async {
  final asked = item.question,
      limits = c.repository?.intakeFeatures.questionLimits;
  if (asked == null || limits == null) return;
  // 答えている間に別の質問に変わっていたら、書いた答えを違う質問の下に出さないよう、開いたときの質問のままにする（送ると断られる）。
  ItemQuestion now() => switch (latestItem(c, scope, item).question) {
    final now? when now.askId == asked.askId => now,
    _ => asked,
  };
  String? parse(String text) => parseQuestionAnswer(
    text,
    maxChars: limits.answerMaxChars,
    maxLines: limits.answerMaxLines,
  );
  await sendWritten<QuestionReply>(
    context,
    c,
    name: 'question-answer/${asked.askId}',
    form: (written) => QuestionAnswerDialog(
      item: item,
      question: now(),
      maxChars: limits.answerMaxChars,
      maxLines: limits.answerMaxLines,
      initial: written?.next,
    ),
    hasWords: (reply) => reply.next != null,
    since: (reply) =>
        rewrittenElsewhere('今の答え', reply.seen, reply.next, now().answer),
    check: (context, reply) => checkWords(
      context,
      c,
      reply,
      reply.next,
      put: (answer) => (seen: reply.seen, next: parse(answer)),
      fits: (answer) => parse(answer) != null,
      over: '伏せ字にすると${limits.answerMaxChars}文字を超えます。答えを短くしてください。',
    ),
    send: (reply) => c.requestItemAnswer(
      scope,
      item.key,
      asked.askId,
      reply.next,
      seen: reply.seen,
    ),
    saved: (reply) => reply.next == null
        ? '答えなくてよいことにしました。Mac miniで処理されると反映されます。'
        : '答えを保存しました。Mac miniで処理されると、任せたAIが次に一覧を読んだときに受け取ります。',
  );
}
