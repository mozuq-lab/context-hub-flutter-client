import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../notice.dart';
import '../hub/next_row.dart' show nextOn;
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart' show keptNotice, unsavedNotice;

/// ダイアログの答え。[answer]がnullなら質問を取り下げる。
typedef QuestionReply = ({String? answer});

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

  /// 最初に入れておく答え（秘密情報の確認から戻ったときの、前に書いた内容）。なければ、前に答えた内容。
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
            onPressed: () =>
                Navigator.pop<QuestionReply>(context, (answer: null)),
            child: const Text('答えなくてよい'),
          ),
        FilledButton(
          key: const Key('question-submit'),
          onPressed: parsed == null || parsed == q.answer
              ? null
              : () => Navigator.pop<QuestionReply>(context, (answer: parsed)),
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

/// 任せたAIからの質問に答える（答えを直す・取り下げる）。答えは、保存の前に秘密情報らしい文字列を確かめる。保存できなければ、
/// 書いた答えのまま開き直す（保存している間に画面を移っていたら、次に開いたときに戻す）。
Future<void> answerItemQuestion(
  BuildContext context,
  HubController c,
  String scope,
  NowItemRef item,
) async {
  final repo = c.repository, question = item.question;
  final limits = repo?.intakeFeatures.questionLimits;
  if (repo == null || question == null || limits == null) return;
  final vault = c.location?.identity,
      to = NoticeTarget(context),
      name = 'question-answer/${question.askId}';
  var initial = c.takeWritten<String>(name);
  while (true) {
    if (!context.mounted) return;
    final reply = await showDialog<QuestionReply>(
      context: context,
      // 書きかけの答えを、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => QuestionAnswerDialog(
        item: item,
        question: question,
        maxChars: limits.answerMaxChars,
        maxLines: limits.answerMaxLines,
        initial: initial,
      ),
    );
    if (reply == null || !context.mounted) return;
    final written = reply.answer;
    String? answer;
    if (written != null) {
      initial = written;
      final checked = await checkSecretsBeforeSave(
        context,
        written,
        secrets: repo.secretPolicy,
      );
      if (!context.mounted) return;
      if (checked == null) continue;
      answer = parseQuestionAnswer(
        checked,
        maxChars: limits.answerMaxChars,
        maxLines: limits.answerMaxLines,
      );
      if (answer == null) {
        notice(context, '伏せ字にすると${limits.answerMaxChars}文字を超えます。答えを短くしてください。');
        continue;
      }
    }
    try {
      final result = await c.requestItemAnswer(
        scope,
        item.key,
        question.askId,
        answer,
      );
      to.say(
        !result.saved
            ? unsavedNotice
            : answer == null
            ? '答えなくてよいことにしました。Mac miniで処理されると反映されます。'
            : '答えを保存しました。Mac miniで処理されると、任せたAIが次に一覧を読んだときに受け取ります。',
      );
      return;
    } catch (e) {
      // 書いた答えを失わないよう、理由を示してから同じ内容で開き直す（取り下げは書いたものがないので閉じる）。
      if (written == null) return to.failure(e);
      if (!context.mounted) {
        c.keepWritten(vault, name, written);
        return to.say('${HubController.message(e)}$keptNotice');
      }
      to.failure(e);
    }
  }
}
