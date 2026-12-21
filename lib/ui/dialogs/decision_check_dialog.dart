import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/decision_checks.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import 'capture_dialog.dart' show showCapture;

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
  Widget build(BuildContext context) {
    final today = hubToday();
    final presets = [
      for (final m in limits.presetMonths)
        if (decisionCheckDateAllowed(
          addMonthsClamped(today, m),
          today,
          limits.maxDays,
        ))
          (label: '$mか月後', date: addMonthsClamped(today, m)),
    ];
    final custom =
        value != null && !presets.any((p) => p.date == value);
    Future<void> pick() async {
      final first = DateTime.parse(addScheduleDays(today, 1)),
          last = DateTime.parse(addScheduleDays(today, limits.maxDays));
      final current = value != null ? DateTime.parse(value!) : first;
      final picked = await showDatePicker(
        context: context,
        initialDate: current.isBefore(first) || current.isAfter(last)
            ? first
            : current,
        firstDate: first,
        lastDate: last,
        helpText: '答え合わせの日',
      );
      if (picked != null) onChanged(scheduleDate(picked));
    }

    return Column(
      key: const Key('decision-check-date'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        fieldLabel(context, label),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (none)
              ChoiceChip(
                key: const Key('decision-check-none'),
                label: const Text('付けない'),
                selected: value == null,
                onSelected: (_) => onChanged(null),
              ),
            for (final p in presets)
              ChoiceChip(
                key: Key('decision-check-${p.label}'),
                label: Text('${p.label}（${p.date}）'),
                selected: value == p.date,
                onSelected: (_) => onChanged(p.date),
              ),
            ChoiceChip(
              key: const Key('decision-check-pick'),
              label: Text(custom ? value! : '日付を選ぶ…'),
              selected: custom,
              onSelected: (_) => pick(),
            ),
          ],
        ),
        if (none && value != null)
          fieldNote(
            context,
            'この日にホームと週次レビューで「どうだった？」と聞きます。よかった・まずかった・まだ分からないを選んで、ひとことを残せます。',
            top: 8,
          ),
      ],
    );
  }
}

/// 未解決を解決にする確認。本体が答え合わせに対応していれば、答え合わせの日を選べる。
/// 「解決にする」で`(checkOn: 選んだ日かnull)`を返し、やめたらnull。
class ResolveDialog extends StatefulWidget {
  const ResolveDialog({super.key, required this.item, required this.limits});
  final NowItemRef item;
  final DecisionCheckLimits limits;

  @override
  State<ResolveDialog> createState() => _ResolveDialogState();
}

class _ResolveDialogState extends State<ResolveDialog> {
  String? checkOn;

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
            Text(widget.item.display),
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
        onPressed: () => Navigator.pop(context, (checkOn: checkOn)),
        child: const Text('解決にする'),
      ),
    ],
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

/// 答え合わせに答える。ひとことは保存の前に秘密情報らしい文字列を確かめる。
/// 「まずかった」を保存したら、元の問いを未解決に戻すか、メモに書いて新しい問いにするかを選べる（どちらも任意）。
Future<void> answerDecisionCheck(
  BuildContext context,
  HubController c,
  DecisionCheckView view,
) async {
  final repo = c.repository;
  final limits = repo?.intakeFeatures.decisionCheckLimits;
  if (repo == null || limits == null) return;
  DecisionCheckAnswer? initial;
  DecisionCheckAnswer answer;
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
    if (value == null || !context.mounted) return;
    final note = value.note;
    if (note == null) {
      answer = value;
      break;
    }
    final checked = await checkSecretsBeforeSave(
      context,
      note,
      secrets: repo.secretPolicy,
    );
    if (!context.mounted) return;
    if (checked == null ||
        !validDecisionCheckNote(checked, limits.noteMaxChars)) {
      if (checked != null) {
        notice(context, '伏せ字にすると${limits.noteMaxChars}文字を超えます。ひとことを短くしてください。');
      }
      initial = value;
      continue;
    }
    answer = (outcome: value.outcome, note: checked, checkOn: value.checkOn);
    break;
  }
  try {
    final result = await c.requestDecisionCheck(
      view.record.resolution,
      answer.outcome,
      note: answer.note,
      checkOn: answer.checkOn,
    );
    if (!context.mounted) return;
    if (!result.saved) {
      notice(context, '保存結果を確認できません。保存と反映から同じ操作を確認してください。');
      return;
    }
    notice(
      context,
      answer.outcome == 'unsure'
          ? '「まだ分からない」を保存しました。${answer.checkOn}にもう一度聞きます。'
          : '答え合わせを保存しました。Mac miniで処理されると経緯に残ります。',
    );
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
    return;
  }
  if (answer.outcome != 'bad' || !context.mounted) return;
  await _afterBad(context, c, view);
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
          '${view.decided()}のがまずかったときは、元の問い「${view.record.text}」を未解決に戻すか、'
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
          child: const Text('未解決に戻す'),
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
      notice(
        context,
        result.saved
            ? '元の問いを未解決に戻す報告を保存しました。Mac miniで処理されると現状に反映されます。'
            : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
      );
    }
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}
