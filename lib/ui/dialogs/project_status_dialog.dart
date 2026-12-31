import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../hub/session.dart';
import '../parts.dart';
import '../save_checks.dart';
import 'project_resume_dialog.dart';

/// 状態の変更で本人が選んだこと。
class ProjectStatusChoice {
  const ProjectStatusChoice(
    this.status, {
    this.note,
    this.resumeOn,
    this.items = const {},
  });

  /// 新しい状態（[projectLifecycles]）。
  final String status;

  /// 休止・完了に添える締めのひとこと（整えたもの）。付けないときはnull。
  final String? note;

  /// 休止に添える再開を考える日（YYYY-MM-DD）。決めないときはnull。
  final String? resumeOn;

  /// 残っている項目の行き先（項目キー → `resolve`、または`move:<置き場>`）。そのまま残す項目は含めない。
  final Map<String, String> items;
}

/// プロジェクトの状態を切り替える。休止・完了にするときは、望む結果を添え、締めのひとこと（[noteLimits]があるとき）と、
/// 休止なら再開を考える日（[resumeLimits]があるとき）と、
/// 残っている次の一手・未解決の行き先（そのまま残す・完了／解決にする・別の置き場へ移す）を選べる。
/// 項目の操作は既存の依頼として、状態の変更より先に保存する（呼び出し側）。モデルは使わない。
class ProjectStatusDialog extends StatefulWidget {
  const ProjectStatusDialog({
    super.key,
    required this.project,
    required this.draft,
    this.outcomeSupported = true,
    this.noteLimits,
    this.resumeLimits,
    this.initial,
    this.fixed = false,
    this.leftovers = const [],
    this.moveTargets = const [],
    this.moveQuestions = false,
    this.waitingItems = 0,
  });
  final HubProject project;

  /// 書きかけ（前に保存できなかったときの続きから始める）。「やめる」を押したときだけ捨てる。
  final ProjectStatusDraft draft;

  /// 本体が望む結果に対応しているか。対応前の本体では書けないため、未記入の案内を出さない。
  final bool outcomeSupported;

  /// 締めのひとことの上限。本体が対応していなければnullで、ひとことの欄を出さない。
  final ({int maxChars, int maxLines})? noteLimits;

  /// 再開を考える日の候補と上限。本体が対応していなければnullで、日付の欄を出さない。
  final ProjectResumeLimits? resumeLimits;

  /// 開いたときに選んでおく状態。
  final String? initial;

  /// [initial]にすることだけを聞くか（「しばらく休む」「終わりにする」を押して開いたとき）。ほかの状態は選ばせない。
  final bool fixed;

  /// 残っている次の一手・未解決（行き先を選べるもの）。
  final List<NowItemRef> leftovers;

  /// 本人が追加した行動を移せる先（進行中のプロジェクト・プロジェクト未定）。移す操作に対応していなければ空。
  final List<({String id, String title})> moveTargets;

  /// 本人が追加した問い（未解決）も、ほかのプロジェクトへ移せる。
  final bool moveQuestions;

  /// ほかの依頼が反映待ちで、ここでは行き先を選べない項目の数。
  final int waitingItems;

  @override
  State<ProjectStatusDialog> createState() => _ProjectStatusDialogState();
}

class _ProjectStatusDialogState extends State<ProjectStatusDialog> {
  late final ProjectStatusDraft draft = widget.draft;
  late final TextEditingController note = draft.note;
  late final Map<String, String> choices = draft.items;
  String? get selected => widget.initial ?? draft.status;

  @override
  void initState() {
    super.initState();
    // 前に開いたときから、片付いた項目・選べなくなった行き先・過ぎた日付は、残さない。
    final open = {
      for (final i in widget.leftovers)
        i.key: {for (final o in optionsFor(i)) o.value},
    };
    choices.removeWhere((key, to) => !(open[key]?.contains(to) ?? false));
    final on = draft.resumeOn;
    if (on != null && on.compareTo(hubToday()) <= 0) draft.resumeOn = null;
    if (draft.status == widget.project.lifecycle) draft.status = null;
  }

  void _cancel() {
    draft.clear();
    Navigator.pop(context);
  }

  bool get closing => selected != null && selected != 'active';

  /// [ProjectStatusDialog.fixed]のときの、操作の名前。
  String get verb => widget.initial == 'done' ? '終わりにする' : '休みにする';
  bool get noteShown => closing && widget.noteLimits != null;

  String? get noteError {
    final limits = widget.noteLimits;
    final text = normalizeDayNote(note.text);
    if (!noteShown || limits == null || text == null) return null;
    if (text.split('\n').length > limits.maxLines) {
      return '${limits.maxLines}行以内にしてください。';
    }
    if (text.length > limits.maxChars) return '${limits.maxChars}文字以内にしてください。';
    // 本体が示す上限と、アプリが送る前に確かめる上限（本体の既定）の両方に収める。
    if (text.length > statusNoteChars || text.split('\n').length > statusNoteLines) {
      return '$statusNoteLines行・$statusNoteChars文字以内にしてください。';
    }
    return validShortNote(text, limits.maxChars, limits.maxLines)
        ? null
        : '使えない文字が含まれています。';
  }

  List<DropdownMenuItem<String>> optionsFor(NowItemRef item) => [
    const DropdownMenuItem(value: 'keep', child: Text('そのまま残す')),
    DropdownMenuItem(
      value: 'resolve',
      child: Text(item.section == 'next' ? '完了にする' : '決まったことにする'),
    ),
    if (item.action && (item.section == 'next' || widget.moveQuestions))
      for (final t in widget.moveTargets)
        // プロジェクト未定に未解決の欄はないので、問いは移せない。
        if (item.section == 'next' || t.id != unassignedScope)
        DropdownMenuItem(
          value: 'move:${t.id}',
          child: Text('移す: ${clip(t.title, 24)}', overflow: TextOverflow.ellipsis),
        ),
  ];

  @override
  Widget build(BuildContext context) {
    final heading = Theme.of(
      context,
    ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700);
    final label = statusNoteLabels[selected];
    return HubAlertDialog(
      title: Text(
        widget.fixed
            ? '「${widget.project.title}」を$verb'
            : '${widget.project.title}の状態',
      ),
      onClose: _cancel,
      // 端末の「戻る」や枠の外で閉じると、書いたことは残る。
      asks: false,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.fixed) ...[
                Text('現在: ${widget.project.lifecycleLabel}'),
                const SizedBox(height: 12),
              ],
              for (final status in projectLifecycles)
                if (!widget.fixed && status != widget.project.lifecycle)
                  ListTile(
                    key: Key('project-status-$status'),
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      selected == status
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(projectLifecycleLabels[status]!),
                    onTap: () => setState(() => draft.status = status),
                  ),
              // 完了・休止の判断の基準として、本人が書いた望む結果を添える。
              if (closing &&
                  (widget.outcomeSupported ||
                      widget.project.outcomeLines.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: NoticeBox(
                    widget.project.outcomeLines.isEmpty
                        ? '「どうなったら終わりか」は書かれていません。'
                        : 'どうなったら終わりか:\n${widget.project.outcomeLines.join('\n')}${selected == 'done' ? '\nこれを満たしたかを確かめてから終わりにしてください。' : ''}',
                    key: const Key('project-status-outcome'),
                  ),
                ),
              if (noteShown && label != null) ...[
                const SizedBox(height: 12),
                TextField(
                  key: const Key('project-status-note-field'),
                  controller: note,
                  minLines: 2,
                  maxLines: widget.noteLimits!.maxLines + 1,
                  decoration: InputDecoration(
                    labelText: '$label（任意）',
                    helperText:
                        '${selected == 'paused' ? 'どこまで進めたか・どこからまた始めるかなど。' : 'どうなったか・次に活かすことなど。'}'
                        '${widget.noteLimits!.maxLines}行・${widget.noteLimits!.maxChars}文字まで。'
                        'プロジェクトの画面と経緯に出します。メモを読み取るAIには渡しません。',
                    helperMaxLines: 3,
                    errorText: noteError,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ],
              if (selected == 'paused')
                if (widget.resumeLimits case final limits?) ...[
                  const SizedBox(height: 16),
                  ProjectResumeDateField(
                    value: draft.resumeOn,
                    limits: limits,
                    onChanged: (v) => setState(() => draft.resumeOn = v),
                  ),
                ],
              if (closing &&
                  (widget.leftovers.isNotEmpty || widget.waitingItems > 0)) ...[
                const SizedBox(height: 16),
                Text(
                  '残っている次の一手・まだ決めていないこと（${widget.leftovers.length + widget.waitingItems}件）',
                  style: heading,
                ),
                const SizedBox(height: 4),
                for (final item in widget.leftovers)
                  Padding(
                    key: Key('project-status-item-${item.key.substring(0, 12)}'),
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${item.section == 'next' ? '次の一手' : 'まだ決めていないこと'}: ${clip(item.shown, 80)}',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: DropdownButton<String>(
                            key: Key(
                              'project-status-choice-${item.key.substring(0, 12)}',
                            ),
                            isExpanded: true,
                            value: choices[item.key] ?? 'keep',
                            items: optionsFor(item),
                            onChanged: (v) => setState(
                              () => v == null || v == 'keep'
                                  ? choices.remove(item.key)
                                  : choices[item.key] = v,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                Text(
                  [
                    '${projectLifecycleLabels[selected]}にしたプロジェクトの項目は、「次の一手」と「今日」に出しません。片付いたものは完了や決まったことに、続けるものはほかの場所へ移せます（移せるのは自分で足したやることだけです）。',
                    if (widget.waitingItems > 0)
                      'ほかの依頼が反映待ちの${widget.waitingItems}件は、ここでは選べません。',
                  ].join(''),
                  style: noteStyle(context),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                widget.fixed
                    ? '${widget.initial == 'done' ? '終わりにすると' : '休みにすると'}、プロジェクトの一覧の後ろに並び、AIがメモの行き先に選ばなくなります。いつでも、また始められます。'
                    : '休み・完了にすると、プロジェクトの一覧の後ろにまとめて並べ、AIがメモの行き先に選ばなくなります。メモで自分が指定したプロジェクトは引き続き使えます。依頼は保存され、Mac miniで処理されると反映されます。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _cancel,
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('project-status-submit'),
          onPressed: selected == null || noteError != null
              ? null
              : () => Navigator.pop(
                  context,
                  ProjectStatusChoice(
                    selected!,
                    note: noteShown ? normalizeDayNote(note.text) : null,
                    resumeOn: selected == 'paused' ? draft.resumeOn : null,
                    items: closing ? Map.of(choices) : const {},
                  ),
                ),
          child: Text(
            switch ((widget.fixed, closing && choices.isNotEmpty)) {
              (true, true) => '${choices.length}件を片付けて、$verb',
              (true, false) => verb,
              (false, true) => '${choices.length}件の操作と変更を依頼',
              (false, false) => '変更を依頼',
            },
          ),
        ),
      ],
    );
  }
}
