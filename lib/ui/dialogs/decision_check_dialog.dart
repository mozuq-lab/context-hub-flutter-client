import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/decision_checks.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'capture_dialog.dart' show showCapture;
import 'preset_date_field.dart';

/// 決めたことの答え合わせのダイアログ: 解決にするときの「答え合わせの日」の欄（[DecisionCheckDateField]）、
/// 未解決を解決にする確認（[ResolveDialog]）、答え合わせに答える（[DecisionCheckAnswerDialog]と[answerDecisionCheck]）。
/// AIは評価しない。答えとひとことは本人が選び・書いたものだけを送る。

/// 答え合わせの日の欄。付けない・既定の候補（解決した日から1か月後・3か月後など）・日付を選ぶ。
/// [value]は選んだ日（付けないならnull）。[from]は候補の起点（今日）。[none]を出さないとき（「まだ分からない」の次の日）は既定の候補から選ぶ。
class DecisionCheckDateField extends StatelessWidget {
  const DecisionCheckDateField({
    super.key,
    required this.value,
    required this.limits,
    required this.onChanged,
    this.label = '答え合わせの日（任意）',
    this.none = true,
  });
  final String? value;
  final DecisionCheckLimits limits;
  final ValueChanged<String?> onChanged;
  final String label;
  final bool none;

  @override
  Widget build(BuildContext context) => PresetDateField(
    prefix: 'decision-check',
    value: value,
    months: limits.presetMonths,
    maxDays: limits.maxDays,
    onChanged: onChanged,
    label: label,
    help: '答え合わせの日',
    noneLabel: none ? '付けない' : null,
    note: none
        ? 'この日に「確認」と週次レビューで「どうだった？」と聞きます。よかった・まずかった・まだ分からないを選んで、ひとことを残せます。'
        : null,
  );
}

/// 未解決を解決にする確認。本体が答え合わせに対応していれば、答え合わせの日を選べる。
/// 「解決にする」で、選んだ日（なければnull）と、続けて次の一手を足すか（[followUp]のときだけ選べる）を返し、やめたらnull。
class ResolveDialog extends StatefulWidget {
  const ResolveDialog({
    super.key,
    required this.item,
    required this.limits,
    this.followUp = false,
  });
  final NowItemRef item;
  final DecisionCheckLimits limits;

  /// 「決めたことを次の一手に足す」を選べる。
  final bool followUp;

  @override
  State<ResolveDialog> createState() => _ResolveDialogState();
}

class _ResolveDialogState extends State<ResolveDialog> {
  String? checkOn;
  bool followUp = false;

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('resolve-dialog'),
    title: const Text('解決にする'),
    onClose: () => Navigator.pop(context),
    content: SizedBox(
      width: 520,
      child: DialogScroll(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.item.shown),
            const SizedBox(height: 8),
            const Text(
              'この項目を現状の「解決済み・完了」へ移すよう依頼します。原文とAIの読み取り結果は変わりません。',
            ),
            const SizedBox(height: 16),
            DecisionCheckDateField(
              value: checkOn,
              limits: widget.limits,
              onChanged: (v) => setState(() => checkOn = v),
            ),
            if (widget.followUp)
              FollowUpCheck(
                value: followUp,
                onChanged: (v) => setState(() => followUp = v),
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
      FilledButton(
        key: const Key('confirm-action'),
        onPressed: () => Navigator.pop(context, (
          checkOn: checkOn,
          followUp: followUp,
        )),
        child: const Text('解決にする'),
      ),
    ],
  );
}

/// 解決にした後、続けて「次の一手を追加」を開くかの選択。
class FollowUpCheck extends StatelessWidget {
  const FollowUpCheck({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => CheckboxListTile(
    key: const Key('resolve-follow-up'),
    contentPadding: EdgeInsets.zero,
    controlAffinity: ListTileControlAffinity.leading,
    title: const Text('続けて、決めたことを次の一手に足す'),
    value: value,
    onChanged: (v) => onChanged(v ?? false),
  );
}

/// 答え合わせの答え（[outcome]と、ひとこと[note]・「まだ分からない」の次に確かめる日[checkOn]）。
typedef DecisionCheckAnswer = ({String outcome, String? note, String? checkOn});

/// 答え合わせに答えるダイアログ。よかった・まずかった・まだ分からない（次に確かめる日を選ぶ）と、ひとこと（任意）。
class DecisionCheckAnswerDialog extends StatefulWidget {
  const DecisionCheckAnswerDialog({
    super.key,
    required this.view,
    required this.limits,
    this.initial,
  });
  final DecisionCheckView view;
  final DecisionCheckLimits limits;

  /// 最初に入れておく答え（秘密情報の確認から戻ったときの、前に書いた内容）。
  final DecisionCheckAnswer? initial;

  @override
  State<DecisionCheckAnswerDialog> createState() =>
      _DecisionCheckAnswerDialogState();
}

class _DecisionCheckAnswerDialogState extends State<DecisionCheckAnswerDialog> {
  late String? outcome = widget.initial?.outcome;
  late String? checkOn = widget.initial?.checkOn;
  late final note = TextEditingController(text: widget.initial?.note ?? '');

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  String? get _note => note.text.trim().isEmpty ? null : note.text.trim();

  String? get problem {
    final v = _note;
    return v == null || validDecisionCheckNote(v, widget.limits.noteMaxChars)
        ? null
        : '1行・${widget.limits.noteMaxChars}文字以内で入力してください。';
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.view;
    final ready =
        outcome != null &&
        problem == null &&
        (outcome != 'unsure' || checkOn != null);
    return HubAlertDialog(
      key: const Key('decision-check-dialog'),
      title: const Text('答え合わせ'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${v.decided()}（${v.resolvedOn}・${elapsedLabel(v.resolvedOn, hubToday())}前）。どうだった？',
              ),
              if (v.chosen != null) ...[
                const SizedBox(height: 4),
                Text('問い: ${v.record.text}', style: noteStyle(context)),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final o in decisionCheckOutcomes)
                    ChoiceChip(
                      key: Key('decision-check-outcome-$o'),
                      label: Text(decisionCheckOutcomeLabels[o]!),
                      selected: outcome == o,
                      onSelected: (_) => setState(() {
                        outcome = o;
                        if (o != 'unsure') checkOn = null;
                      }),
                    ),
                ],
              ),
              if (outcome == 'unsure') ...[
                const SizedBox(height: 12),
                DecisionCheckDateField(
                  value: checkOn,
                  limits: widget.limits,
                  none: false,
                  label: '次に確かめる日',
                  onChanged: (d) => setState(() => checkOn = d),
                ),
              ],
              const SizedBox(height: 8),
              TextField(
                key: const Key('decision-check-note'),
                controller: note,
                decoration: InputDecoration(
                  labelText: 'ひとこと（任意）',
                  hintText: '例: 審査待ちがなく早く試せた',
                  counterText:
                      '${note.text.trim().length}/${widget.limits.noteMaxChars}',
                  errorText: problem,
                  errorMaxLines: 2,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              Text(
                '答えは経緯（HISTORY.md）と項目の詳細に残ります。AIは評価しません。',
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
        FilledButton(
          key: const Key('decision-check-submit'),
          onPressed: ready
              ? () => Navigator.pop<DecisionCheckAnswer>(context, (
                  outcome: outcome!,
                  note: _note,
                  checkOn: checkOn,
                ))
              : null,
          child: const Text('残す'),
        ),
      ],
    );
  }
}

/// 答え合わせに答える。答えを保存できたらtrue。[quick]を渡すと、ダイアログを開かずに、その答えだけを送る（ひとことは付けない）。
/// ダイアログのひとことは、保存の前に秘密情報らしい文字列を確かめる。
/// 「まずかった」を保存したら、元の問いを未解決に戻すか、メモに書いて新しい問いにするかを選べる（どちらも任意）。
Future<bool> answerDecisionCheck(
  BuildContext context,
  HubController c,
  DecisionCheckView view, {
  DecisionCheckAnswer? quick,
}) async {
  final repo = c.repository;
  final limits = repo?.intakeFeatures.decisionCheckLimits;
  if (repo == null || limits == null) return false;
  final answer = quick ?? await _askOutcome(context, view, repo, limits);
  if (answer == null || !context.mounted) return false;
  try {
    final result = await c.requestDecisionCheck(
      view.record.resolution,
      answer.outcome,
      note: answer.note,
      checkOn: answer.checkOn,
    );
    if (!context.mounted) return result.saved;
    requestNotice(
      context,
      c,
      result,
      answer.outcome == 'unsure'
          ? '「まだ分からない」と答えました。${answer.checkOn}に、もう一度聞きます。'
          : '「${decisionCheckOutcomeLabels[answer.outcome]}」と答えました。',
    );
    if (!result.saved) return false;
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
    return false;
  }
  if (answer.outcome == 'bad' && context.mounted) {
    await _afterBad(context, c, view);
  }
  return true;
}

/// 答え合わせのダイアログで、答えとひとことを聞く。やめたらnull。
Future<DecisionCheckAnswer?> _askOutcome(
  BuildContext context,
  DecisionCheckView view,
  HubRepository repo,
  DecisionCheckLimits limits,
) async {
  DecisionCheckAnswer? initial;
  while (true) {
    final value = await showDialog<DecisionCheckAnswer>(
      context: context,
      // 書きかけのひとことを、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => DecisionCheckAnswerDialog(
        view: view,
        limits: limits,
        initial: initial,
      ),
    );
    if (value == null || !context.mounted) return null;
    final note = value.note;
    if (note == null) return value;
    final checked = await checkSecretsBeforeSave(
      context,
      note,
      secrets: repo.secretPolicy,
    );
    if (!context.mounted) return null;
    if (checked != null &&
        validDecisionCheckNote(checked, limits.noteMaxChars)) {
      return (outcome: value.outcome, note: checked, checkOn: value.checkOn);
    }
    if (checked != null) {
      notice(context, '伏せ字にすると${limits.noteMaxChars}文字を超えます。ひとことを短くしてください。');
    }
    initial = value;
  }
}

/// 「まずかった」の後に、元の問いを未解決に戻すか、メモに書いて新しい問いにするかを選ぶ。
Future<void> _afterBad(
  BuildContext context,
  HubController c,
  DecisionCheckView view,
) async {
  final choice = await showDialog<String>(
    context: context,
    builder: (context) => HubAlertDialog(
      key: const Key('decision-check-after-bad'),
      title: const Text('まずかった決めごとをどうするか'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: Text(
          '${view.decided()}のがまずかったときは、元の問い「${view.record.text}」を「まだ決めていないこと」に戻すか、'
          'メモに書いて新しい問いにできます。どちらもしなくてもかまいません。',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('このまま'),
        ),
        TextButton(
          key: const Key('decision-check-memo'),
          onPressed: () => Navigator.pop(context, 'memo'),
          child: const Text('メモに書く'),
        ),
        FilledButton(
          key: const Key('decision-check-reopen'),
          onPressed: () => Navigator.pop(context, 'reopen'),
          child: const Text('問いを元に戻す'),
        ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == 'memo') {
    // 元の問いのもとになったメモの続きとして書く（本人が書いた本文から、整理で新しい未解決になる）。
    await showCapture(
      context,
      c,
      continues: c.repository?.inputRecord(view.record.inputId),
    );
    return;
  }
  try {
    final result = await c.requestItemResolution(
      view.scope,
      view.itemKey,
      'reopen',
    );
    if (context.mounted) {
      requestNotice(
        context,
        c,
        result,
        '問いを「まだ決めていないこと」に戻すよう依頼しました。反映されると戻ります。',
      );
    }
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}
