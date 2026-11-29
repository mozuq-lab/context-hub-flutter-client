import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../parts.dart';
import 'contexts_dialog.dart';
import 'schedule_fields.dart';

/// 次の一手を追加する画面で決めた内容。[texts]は追加する行動（1行に1件。ふつうは1件）。
typedef ActionDraft = ({
  String projectId,
  List<String> texts,
  String? effort,
  List<String>? contexts,
  String? due,
  RepeatRule? repeat,
});

/// 本人が決めた行動を「次の一手」に追加する画面。AIの読み取り（提案など）を行動にするときは、元の行を初期値にする。
class ActionDialog extends StatefulWidget {
  const ActionDialog({
    super.key,
    required this.projects,
    this.from,
    this.allowUnassigned = false,
    this.unassigned = false,
    this.initialProject,
    this.effortChoice = false,
    this.contextChoices,
    this.dueChoice = false,
    this.repeatChoice = false,
    this.multiple = false,
  });

  /// 追加と一緒に期日を選べる（対応した本体で、新しく足す行動のとき）。
  final bool dueChoice;

  /// 期日と一緒に定例の繰り返しを選べる（[dueChoice]のときだけ効く）。
  final bool repeatChoice;

  /// 改行で区切って、1行に1件ずつまとめて追加できる（新しく足す行動のとき）。
  final bool multiple;

  /// 追加と一緒に手間の目安を選べる（対応した本体で、新しく足す行動のとき）。
  final bool effortChoice;

  /// 追加と一緒に選べる場所・道具の札（語彙）。nullなら札の欄を出さない。
  final List<String>? contextChoices;

  /// 追加先に選べるプロジェクト。1件で[allowUnassigned]でなければ、そのプロジェクトに決まっている。
  final List<HubProject> projects;

  /// 追加先に「プロジェクト未定」も選べる（本体が対応しているとき）。
  final bool allowUnassigned;

  /// 最初から「プロジェクト未定」を選んでおく（[allowUnassigned]のときだけ効く）。
  final bool unassigned;

  /// 最初から選んでおくプロジェクトのID（[projects]にあるときだけ効き、[unassigned]より優先する）。
  final String? initialProject;

  /// AIが読み取った行を行動にするときの元の行。
  final ActionSource? from;
  @override
  State<ActionDialog> createState() => _ActionDialogState();
}

class _ActionDialogState extends State<ActionDialog> {
  late final text = TextEditingController(
    text: widget.from?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '',
  );
  late String project =
      widget.projects.any((p) => p.id == widget.initialProject)
      ? widget.initialProject!
      : widget.allowUnassigned &&
            (widget.unassigned || widget.projects.isEmpty)
      ? unassignedScope
      : widget.projects.first.id;
  final due = TextEditingController();
  String? effort;
  RepeatRule? repeat;
  List<String> contexts = const [];

  @override
  void dispose() {
    text.dispose();
    due.dispose();
    super.dispose();
  }

  /// 追加する行動。まとめて追加できるときは、空の行を除いた1行に1件（同じ文面の行は1件にする）。
  List<String> get lines => widget.multiple
      ? {
          for (final line in text.text.split('\n'))
            if (line.trim().isNotEmpty) line.trim(),
        }.toList()
      : [if (text.text.trim().isNotEmpty) text.text.trim()];

  @override
  Widget build(BuildContext context) {
    final value = text.text.trim(), lines = this.lines;
    final dueOn = widget.dueChoice && due.text.trim().isNotEmpty
        ? due.text.trim()
        : null;
    // 繰り返しは期日があるときだけ付く。期日を消したら繰り返しも外れる。
    final nextRepeat = dueOn != null && widget.repeatChoice ? repeat : null;
    final tooMany = lines.length > actionBatchMax,
        valid =
            lines.isNotEmpty &&
            !tooMany &&
            lines.every(validActionText) &&
            contexts.length <= contextTagsMax &&
            (!widget.dueChoice || scheduleDateProblem(due.text) == null);
    return HubAlertDialog(
      key: const Key('action-dialog'),
      title: Text(widget.from == null ? '次の一手を追加' : '自分の行動にする'),
      onClose: () => Navigator.pop(context),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.projects.length + (widget.allowUnassigned ? 1 : 0) ==
                  1)
                Text(
                  widget.projects.firstOrNull?.title ?? 'プロジェクト未定',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                )
              else
                DropdownButtonFormField<String>(
                  key: const Key('action-project'),
                  style: fieldTextStyle(context),
                  initialValue: project,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'プロジェクト'),
                  items: [
                    for (final p in widget.projects)
                      DropdownMenuItem(
                        value: p.id,
                        child: Text(p.title, overflow: TextOverflow.ellipsis),
                      ),
                    if (widget.allowUnassigned)
                      const DropdownMenuItem(
                        key: Key('action-project-unassigned'),
                        value: unassignedScope,
                        child: Text('プロジェクト未定'),
                      ),
                  ],
                  onChanged: (v) => setState(() => project = v ?? project),
                ),
              if (widget.from case final from?) ...[
                const SizedBox(height: 16),
                Text(
                  '元の行（AIの読み取り）: ${from.text}',
                  key: const Key('action-from'),
                  style: noteStyle(context),
                ),
              ],
              const SizedBox(height: 16),
              TextField(
                key: const Key('action-text'),
                controller: text,
                autofocus: true,
                minLines: 1,
                maxLines: widget.multiple ? 6 : 1,
                keyboardType: widget.multiple ? TextInputType.multiline : null,
                decoration: InputDecoration(
                  labelText: widget.multiple ? '次にやること（1行に1件）' : '次にやること（1行）',
                  helperText: widget.multiple
                      ? '自分の言葉で書いてください。AIは書き換えません。改行すると、行ごとに別の項目として追加します（$actionBatchMax件まで）。'
                      : '自分の言葉で書いてください。AIは書き換えません。',
                  helperMaxLines: 3,
                  // 本体の検査と同じ数え方（UTF-16の単位。絵文字などは2文字と数える）で示す。
                  counterText: lines.length > 1
                      ? '${lines.length}件'
                      : '${value.length} / $actionTextChars',
                  errorText: tooMany
                      ? 'まとめて追加できるのは$actionBatchMax件までです。'
                      : lines.every(validActionText)
                      ? null
                      : lines.length > 1
                      ? '1件は$actionTextChars文字以内で入力してください。'
                      : '1行・$actionTextChars文字以内で入力してください。',
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (widget.dueChoice) ...[
                const SizedBox(height: 16),
                ScheduleDateField(
                  keyPrefix: 'action-due',
                  label: '期日（任意）',
                  help: '過ぎた・今日・7日以内になると「次の一手」の先頭に出ます。',
                  controller: due,
                  onChanged: () => setState(() {}),
                  offsets: scheduleDayOffsets.take(4).toList(),
                ),
                if (widget.repeatChoice) ...[
                  const SizedBox(height: 14),
                  fieldLabel(context, '繰り返し（定例・任意）'),
                  RepeatChips(
                    keyPrefix: 'action-repeat',
                    selected: nextRepeat,
                    enabled: dueOn != null,
                    onChanged: (r) => setState(() => repeat = r),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    dueOn == null
                        ? '繰り返しは期日を入れると選べます。'
                        : '繰り返しを付けると、「今回を完了」「今回は見送る」で期日が次の回へ進み、項目は欄に残ります。',
                    style: noteStyle(context),
                  ),
                ],
              ],
              if (widget.effortChoice) ...[
                const SizedBox(height: 16),
                fieldLabel(context, '手間の目安（任意）'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final e in itemEfforts)
                      ChoiceChip(
                        key: Key('action-effort-$e'),
                        label: Text(itemEffortLabels[e]!),
                        selected: effort == e,
                        onSelected: (on) =>
                            setState(() => effort = on ? e : null),
                      ),
                  ],
                ),
              ],
              if (widget.contextChoices case final choices?
                  when choices.isNotEmpty) ...[
                const SizedBox(height: 16),
                fieldLabel(context, '場所・道具の札（任意・いくつでも）'),
                ContextChips(
                  keyPrefix: 'action-context',
                  options: choices,
                  vocabulary: choices,
                  selected: contexts,
                  onChanged: (next) => setState(() => contexts = next),
                ),
                if (contexts.length > contextTagsMax)
                  Text(
                    '札は1つの項目に$contextTagsMax個までです。',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
              const SizedBox(height: 8),
              Text(
                project == unassignedScope
                    ? widget.from == null
                          ? '本人が追加した行動として、プロジェクト未定の次の一手に載ります。AIは書き換えず、完了か却下するまで残ります。'
                          : '本人が追加した行動としてプロジェクト未定の次の一手に載り、元の行はAIの読み取りの欄から外れます。完了か却下するまで残ります。'
                    : widget.from == null
                    ? '本人が追加した行動として、そのまま次の一手に載ります。AIは書き換えず、完了か誤りとして外すと報告するまで、新しい作業要約が届いても残ります。Mac miniで処理されると現状に反映されます。'
                    : '本人が追加した行動として次の一手に載り、元の行はAIの読み取りの欄から外れます。完了か誤りとして外すと報告するまで、新しい作業要約が届いても残ります。Mac miniで処理されると現状に反映されます。',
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
          key: const Key('action-submit'),
          onPressed: valid
              ? () => Navigator.pop<ActionDraft>(context, (
                  projectId: project,
                  texts: lines,
                  effort: widget.effortChoice ? effort : null,
                  contexts: widget.contextChoices != null && contexts.isNotEmpty
                      ? contexts
                      : null,
                  due: dueOn,
                  repeat: nextRepeat,
                ))
              : null,
          child: Text(lines.length > 1 ? '${lines.length}件を追加する' : '追加する'),
        ),
      ],
    );
  }
}
