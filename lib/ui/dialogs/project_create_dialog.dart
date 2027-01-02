import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../labels.dart' show uncertainSaveText;
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../send_written.dart' show uncertainFirst;

/// 新しいプロジェクトの作成を依頼する画面を開く。作成の依頼を端末に保存したらtrueを返す。
/// [actionFrom]を渡すと、その行（プロジェクト未定の行など）を最初の次の一手として引き継ぐ。
Future<bool> showProjectCreate(
  BuildContext context,
  HubController c, {
  ActionSource? actionFrom,
}) async {
  if (c.composing) return false;
  if (c.workSwitching && actionFrom != null) {
    notice(context, '先にプロジェクトを作成し、新しい一覧でやることを追加してください。');
    return false;
  }
  if (c.unconfirmed.isNotEmpty) {
    notice(context, uncertainFirst);
    return false;
  }
  c.composing = true;
  // 保存できたかは、閉じ方（ボタン・端末の「戻る」）に関係なく、画面から受け取る。
  var saved = false;
  try {
    await showForm<void>(
      context,
      (_) => ProjectCreateDialog(
        controller: c,
        actionFrom: actionFrom,
        onSaved: () => saved = true,
      ),
    );
    return saved;
  } finally {
    c.composing = false;
  }
}

/// 新しいプロジェクトの作成を依頼するフォーム。IDと操作IDはフォームを開いたときに決め、
/// 保存結果が不明なときは同じ操作IDで確認する。
class ProjectCreateDialog extends StatefulWidget {
  const ProjectCreateDialog({
    super.key,
    required this.controller,
    this.actionFrom,
    this.onSaved,
  });
  final HubController controller;

  /// 作成の依頼を端末に保存できたときに呼ぶ。
  final VoidCallback? onSaved;

  /// 最初の次の一手として引き継ぐ行（プロジェクト未定の行など）。名前と次の一手の初期値にする。
  final ActionSource? actionFrom;
  @override
  State<ProjectCreateDialog> createState() => _ProjectCreateDialogState();
}

class _ProjectCreateDialogState extends State<ProjectCreateDialog> {
  /// 引き継ぐ行の文面（1行にそろえる）。名前は上限に収まるときだけ初期値にする。
  late final String _fromText =
      widget.actionFrom?.text.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
  late final title = TextEditingController(
        text: _fromText.length <= 200 ? _fromText : '',
      ),
      action = TextEditingController(text: _fromText);
  final aliases = TextEditingController(),
      keywords = TextEditingController(),
      outcome = TextEditingController(),
      notDoing = TextEditingController(),
      area = TextEditingController(),
      memo = TextEditingController();
  final projectId = newProjectId();
  String operation = const Uuid().v4();

  /// 本体が領域に対応していれば、選べる領域（語彙と、今のプロジェクトに付いている領域）。対応前の本体ではnull（欄を出さない）。
  List<String>? get areaChoices {
    final repo = widget.controller.repository;
    return repo != null && repo.intakeFeatures.areas ? repo.areasInUse : null;
  }

  /// 本体が、作成と一緒に最初の次の一手を足すことに対応しているか。対応前の本体では欄を出さない。
  // 入力中に切り替わっても書きかけの行動を消さず、送る直前に本体の状態をもう一度確認する。
  late final bool firstActionField =
      !widget.controller.workSwitching &&
      (widget.controller.repository?.intakeFeatures.projectFirstAction ?? false);

  /// 本体が望む結果に対応していれば、その上限。対応前の本体ではnull（欄を出さない）。
  ({int maxChars, int maxLines})? get outcomeLimits =>
      widget.controller.repository?.intakeFeatures.projectOutcome;

  /// 本体がやらないことに対応していれば、その上限。対応前の本体ではnull（欄を出さない）。
  ({int maxItems, int maxChars, String exclusionReason})? get notDoingLimits =>
      widget.controller.repository?.intakeFeatures.notDoingLimits;
  String? error;
  CaptureResult? result;
  bool busy = false, locked = false;

  @override
  void dispose() {
    for (final c in [
      title,
      action,
      aliases,
      keywords,
      outcome,
      notDoing,
      area,
      memo,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  NewProjectRequest get request => NewProjectRequest(
    operationId: operation,
    projectId: projectId,
    title: title.text.trim(),
    aliases: NewProjectRequest.splitNames(aliases.text),
    keywords: NewProjectRequest.splitNames(keywords.text),
    firstMemo: memo.text.trim().isEmpty ? '' : memo.text,
    outcome: outcomeLimits == null ? '' : outcome.text,
    outcomeLimits: outcomeLimits,
    notDoing: notDoingLimits == null
        ? const []
        : projectNotDoingLines(notDoing.text.split('\n')),
    notDoingLimits: notDoingLimits,
    area: areaChoices == null || area.text.trim().isEmpty
        ? null
        : normalizeArea(area.text),
    firstAction: firstActionField ? action.text.trim() : '',
    actionFrom: firstActionField ? widget.actionFrom : null,
  );

  Future<void> submit() async {
    if (busy) return;
    if (memo.text.trim().isNotEmpty) {
      final checked = await checkSecretsBeforeSave(
        context,
        memo.text,
        secrets: widget.controller.repository?.secretPolicy,
      );
      if (checked == null || !mounted) return;
      if (checked != memo.text) memo.text = checked;
    }
    if (firstActionField && action.text.trim().isNotEmpty) {
      final checked = await checkSecretsBeforeSave(
        context,
        action.text.trim(),
        secrets: widget.controller.repository?.secretPolicy,
      );
      if (checked == null || !mounted) return;
      if (checked != action.text.trim()) action.text = checked;
    }
    final r = request, repo = widget.controller.repository;
    final problem =
        r.formatError ??
        (repo == null
            ? null
            : r.overlapError(
                repo.projects.values,
                repo.pendingProjectCreations,
              ));
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    setState(() {
      busy = true;
      locked = true;
      error = null;
    });
    try {
      final saved = await widget.controller.requestProjectCreate(r);
      if (saved.saved) widget.onSaved?.call();
      if (mounted) setState(() => result = saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = HubController.message(e);
          // 依頼の記録（journal）を作る前に止まった場合（重なり・形式・状態）だけ、直して送り直せるようにする。
          // 記録後に結果が不明になった場合は、同じ内容・同じ操作IDで確認する。
          final journaled = widget.controller.pending.any(
            (p) => p.operationId == operation,
          );
          if (result == null && !journaled) locked = false;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 保存できていない操作を破棄し、書いた内容を残したまま、新しい操作として依頼し直せるようにする。
  Future<void> discardUnsaved() async {
    setState(() => busy = true);
    try {
      await widget.controller.discardPending(operation);
      if (mounted) setState(_unlock);
    } catch (e) {
      if (mounted) setState(() => error = HubController.message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _unlock() {
    operation = const Uuid().v4();
    locked = false;
    result = null;
    error = null;
  }

  Widget field(
    String key,
    TextEditingController controller,
    String label, {
    String? hint,
    int lines = 1,
    int? max,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextField(
      key: Key(key),
      controller: controller,
      readOnly: locked,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 4,
      maxLength: max,
      // 書き方の手がかりは、入力を始める前から読めるよう欄の下に出す（欄の中の薄い文字は、名前に隠れて見えない）。
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        alignLabelWithHint: lines > 1,
      ),
    ),
  );

  /// 最初の次の一手の欄。行から開いたときは、その行を引き継ぐことを添える。
  Widget get actionField => field(
    'project-create-action',
    action,
    widget.actionFrom == null ? '最初の次の一手（任意）' : '最初の次の一手',
    hint: widget.actionFrom == null
        ? 'このプロジェクトの次の一手に、自分のやることとして載せます（1行・$actionTextChars文字まで）'
        : '元の行を、この文面でプロジェクトの次の一手に引き継ぎます。期日などの記録も移ります',
    max: actionTextChars,
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: HubAlertDialog(
      title: Text(widget.actionFrom == null ? '新しいプロジェクト' : '新しいプロジェクトにする'),
      onClose: busy ? null : () => Navigator.pop(context),
      content: SizedBox(
        width: 620,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              fieldNote(
                context,
                '保存先: ${widget.controller.location?.name ?? ''}',
                top: 0,
              ),
              const SizedBox(height: 16),
              if (widget.actionFrom case final from?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Text(
                    '元の行: ${from.text}',
                    key: const Key('project-create-from'),
                    style: noteStyle(context),
                  ),
                ),
              field('project-create-title', title, '名前', max: 200),
              if (firstActionField && widget.actionFrom != null) actionField,
              field(
                'project-create-aliases',
                aliases,
                '呼び名（任意）',
                hint: 'カンマ・読点区切り。AIがメモを結び付ける手がかりになります',
              ),
              field(
                'project-create-keywords',
                keywords,
                'キーワード（任意）',
                hint: 'カンマ・読点区切り',
              ),
              if (outcomeLimits case final limits?)
                field(
                  'project-create-outcome',
                  outcome,
                  'どうなったら終わりか（任意）',
                  // 上限は整えた後の文で数える（本体と同じ）。入力欄では切らず、送るときに確かめる。
                  hint:
                      'どうなればこのプロジェクトを完了にできるか（${limits.maxChars}文字・${limits.maxLines}行まで）',
                  lines: 2,
                ),
              if (notDoingLimits case final limits?)
                field(
                  'project-create-not-doing',
                  notDoing,
                  'やらないこと（任意・1行に1つ）',
                  hint:
                      '決めた範囲の外のこと（${limits.maxItems}件・1件${limits.maxChars}文字まで）。AIはこれに当たる次の一手を出しません',
                  lines: 2,
                ),
              if (areaChoices case final choices?) ...[
                field(
                  'project-create-area',
                  area,
                  '領域（任意）',
                  hint: '仕事・家・健康のような、責任を持つ範囲（$areaChars文字まで）',
                  max: areaChars,
                ),
                if (choices.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final a in choices)
                          ActionChip(
                            key: Key('project-create-area-$a'),
                            label: Text(a),
                            onPressed: locked
                                ? null
                                : () => setState(() => area.text = a),
                          ),
                      ],
                    ),
                  ),
              ],
              if (firstActionField && widget.actionFrom == null) actionField,
              field(
                'project-create-memo',
                memo,
                '最初のメモ（任意）',
                hint: 'このプロジェクトのメモとして保存します',
                lines: 4,
                max: 8000,
              ),
              Text(
                '作成の依頼を保存します。Mac miniで処理されるとプロジェクト一覧に表示されます。名前・呼び名が既存のプロジェクトと重なる場合は作成されません。${widget.actionFrom == null ? '' : '元の行は、作成が反映されると元の一覧から外れ、新しいプロジェクトの次の一手に載ります。'}',
                style: noteStyle(context),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: NoticeBox(error!, error: true),
                ),
              if (result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: NoticeBox(
                    result!.saved
                        ? 'この端末に作成の依頼を保存しました'
                        : uncertainSaveText(result!),
                  ),
                ),
              if (result != null && !result!.saved && result!.missing)
                DiscardUnsavedButton(onPressed: busy ? null : discardUnsaved),
              if (locked && result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: SelectableText(
                    '操作ID: $operation',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(result == null ? 'やめる' : '閉じる'),
        ),
        if (result == null)
          FilledButton(
            key: const Key('project-create-submit'),
            onPressed: busy ? null : submit,
            child: const Text('作成を依頼'),
          ),
        if (result != null && !result!.saved)
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    setState(() => busy = true);
                    try {
                      final r = await widget.controller.confirm(operation);
                      if (r.saved) widget.onSaved?.call();
                      if (mounted) setState(() => result = r);
                    } catch (e) {
                      // 「反映待ち」で破棄した操作は、確かめる相手がない。書いた内容を残したまま、依頼し直せるようにする。
                      final gone =
                          await widget.controller.operationState(operation) ==
                          null;
                      if (mounted) {
                        setState(() {
                          if (gone) _unlock();
                          error = HubController.message(e);
                        });
                      }
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
            child: const Text('同じ操作を確認'),
          ),
        if (busy)
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
      ],
    ),
  );
}
