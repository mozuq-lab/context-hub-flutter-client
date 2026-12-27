import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart' show CaptureResult;
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart';
import '../../core/decision_checks.dart' show DecisionCheckLimits;
import '../hub/action_add.dart';
import 'decision_check_dialog.dart' show DecisionCheckDateField, FollowUpCheck;

/// 選択肢の数と各欄の文字数の上限（本体の`item_options`）。
typedef OptionsLimits = ({
  int min,
  int max,
  int labelMaxChars,
  int noteMaxChars,
});

/// 未解決に並べる選択肢を編集する（足す・名前や良い点・気になる点を変える・並べ替え・外す）。結果は変更後の並び全体。
/// 選択肢をすべて外すときは、ここではなく「選択肢を外す」を使う。
class OptionsDialog extends StatefulWidget {
  const OptionsDialog({
    super.key,
    required this.item,
    required this.limits,
    this.initial,
  });
  final NowItemRef item;
  final OptionsLimits limits;

  /// 最初に入れておく並び（秘密情報の確認から戻ったときの、前に書いた内容）。nullなら項目の今の並び。
  final List<ItemOption>? initial;

  @override
  State<OptionsDialog> createState() => _OptionsDialogState();
}

/// 編集中の1つの選択肢の欄。
class _OptionRow {
  _OptionRow(ItemOption? o)
    : label = TextEditingController(text: o?.label ?? ''),
      pros = TextEditingController(text: o?.pros ?? ''),
      cons = TextEditingController(text: o?.cons ?? '');
  final TextEditingController label, pros, cons;

  void dispose() {
    label.dispose();
    pros.dispose();
    cons.dispose();
  }
}

String? _value(TextEditingController c) {
  final v = c.text.trim();
  return v.isEmpty ? null : v;
}

class _OptionsDialogState extends State<OptionsDialog> {
  late final rows = [
    for (final o
        in widget.initial ??
            (widget.item.options.isEmpty
                ? const <ItemOption?>[null, null]
                : widget.item.options))
      _OptionRow(o),
  ];

  @override
  void dispose() {
    for (final r in rows) {
      r.dispose();
    }
    super.dispose();
  }

  String? labelProblem(_OptionRow r) {
    final v = _value(r.label);
    if (v == null) return '選択肢の名前を入れてください。';
    if (!validOptionText(v, widget.limits.labelMaxChars)) {
      return '1行・${widget.limits.labelMaxChars}文字以内で入力してください。';
    }
    return rows.where((o) => _value(o.label) == v).length > 1
        ? '同じ名前の選択肢があります。'
        : null;
  }

  String? noteProblem(TextEditingController c) {
    final v = _value(c);
    return v == null || validOptionText(v, widget.limits.noteMaxChars)
        ? null
        : '1行・${widget.limits.noteMaxChars}文字以内で入力してください。';
  }

  bool get valid =>
      rows.length >= widget.limits.min &&
      rows.length <= widget.limits.max &&
      rows.every(
        (r) =>
            labelProblem(r) == null &&
            noteProblem(r.pros) == null &&
            noteProblem(r.cons) == null,
      );

  List<ItemOption> get result => [
    for (final r in rows)
      ItemOption(_value(r.label)!, pros: _value(r.pros), cons: _value(r.cons)),
  ];

  bool get changed {
    final next = result, before = widget.item.options;
    if (next.length != before.length) return true;
    for (var i = 0; i < next.length; i++) {
      if (next[i] != before[i]) return true;
    }
    return false;
  }

  Widget _field(
    Key key,
    TextEditingController controller,
    String label,
    String hint,
    int max,
    String? problem,
  ) => TextField(
    key: key,
    controller: controller,
    decoration: InputDecoration(
      labelText: label,
      hintText: hint,
      // 本体と同じく、絵文字などはUTF-16の長さで数える（maxLengthは見た目の文字数で数えるため使わない）。
      counterText: '${controller.text.trim().length}/$max',
      errorText: problem,
      errorMaxLines: 2,
    ),
    onChanged: (_) => setState(() {}),
  );

  Widget _row(int index) {
    final r = rows[index];
    return Card(
      key: Key('option-row-$index'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _field(
                    Key('option-label-$index'),
                    r.label,
                    '選択肢${index + 1}',
                    '例: 直接渡す',
                    widget.limits.labelMaxChars,
                    labelProblem(r),
                  ),
                ),
                IconButton(
                  tooltip: '上へ',
                  icon: const Icon(Icons.arrow_upward, size: 18),
                  onPressed: index == 0
                      ? null
                      : () => setState(
                          () => rows.insert(index - 1, rows.removeAt(index)),
                        ),
                ),
                IconButton(
                  key: Key('option-remove-$index'),
                  tooltip: '外す',
                  icon: const Icon(Icons.close, size: 18),
                  onPressed: rows.length <= widget.limits.min
                      ? null
                      : () => setState(() => rows.removeAt(index).dispose()),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Column(
                children: [
                  _field(
                    Key('option-pros-$index'),
                    r.pros,
                    '良い点（任意）',
                    '例: 確実に届く',
                    widget.limits.noteMaxChars,
                    noteProblem(r.pros),
                  ),
                  _field(
                    Key('option-cons-$index'),
                    r.cons,
                    '気になる点（任意）',
                    '例: 往復で半日かかる',
                    widget.limits.noteMaxChars,
                    noteProblem(r.cons),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return HubAlertDialog(
      key: const Key('options-dialog'),
      title: Text(widget.item.options.isEmpty ? '選択肢を並べる' : '選択肢を直す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 600,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.display,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '比べたい案を${widget.limits.min}〜${widget.limits.max}個並べます。決めるときは項目の詳細で「これにする」を押すと、選んだ理由ごと解決にでき、見送った案も経緯に残ります。選択肢はNOW.mdとAIの整理には渡しません（NOWには個数だけ）。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < rows.length; i++) _row(i),
              if (rows.length < widget.limits.max)
                TextButton.icon(
                  key: const Key('option-add'),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('選択肢を足す'),
                  onPressed: () => setState(() => rows.add(_OptionRow(null))),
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
          key: const Key('options-submit'),
          onPressed: valid && changed
              ? () => Navigator.pop(context, result)
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 選択肢から1つを選んで決める（理由は任意）。結果は理由（なければnull）を包んだ記録。やめたらnull。
class DecisionDialog extends StatefulWidget {
  const DecisionDialog({
    super.key,
    required this.item,
    required this.chosen,
    required this.reasonMaxChars,
    this.initialReason,
    this.checkLimits,
    this.initialCheckOn,
    this.followUp = false,
    this.initialFollowUp = false,
  });
  final NowItemRef item;
  final ItemOption chosen;
  final int reasonMaxChars;

  /// 本体が答え合わせに対応していれば、その上限（答え合わせの日を選べる）。対応前の本体はnull。
  final DecisionCheckLimits? checkLimits;

  /// 最初に選んでおく答え合わせの日（秘密情報の確認から戻ったとき）。
  final String? initialCheckOn;

  /// 「決めたことを次の一手に足す」を選べるか・最初から選んでおくか。
  final bool followUp, initialFollowUp;

  /// 最初に入れておく理由（秘密情報の確認から戻ったときの、前に書いた内容）。
  final String? initialReason;

  @override
  State<DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<DecisionDialog> {
  late final reason = TextEditingController(text: widget.initialReason ?? '');
  late String? checkOn = widget.initialCheckOn;
  late bool followUp = widget.initialFollowUp;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  String? get problem {
    final v = _value(reason);
    return v == null || validOptionText(v, widget.reasonMaxChars)
        ? null
        : '1行・${widget.reasonMaxChars}文字以内で入力してください。';
  }

  @override
  Widget build(BuildContext context) {
    final others = [
      for (final o in widget.item.options)
        if (o.label != widget.chosen.label) o.label,
    ];
    return HubAlertDialog(
      key: const Key('decision-dialog'),
      title: Text('「${widget.chosen.label}」にする'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.item.display, style: noteStyle(context)),
              const SizedBox(height: 8),
              Text(
                'この未解決を解決にし、「${widget.chosen.label}」にしたことを経緯に残します。${others.isEmpty ? '' : '見送った案（${others.join('・')}）も一緒に残ります。'}',
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('decision-reason'),
                controller: reason,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: '決めた理由（任意）',
                  hintText: '例: 先方の都合に合わせやすいため',
                  counterText:
                      '${reason.text.trim().length}/${widget.reasonMaxChars}',
                  errorText: problem,
                  errorMaxLines: 2,
                ),
                onChanged: (_) => setState(() {}),
              ),
              if (widget.checkLimits case final limits?) ...[
                const SizedBox(height: 16),
                DecisionCheckDateField(
                  value: checkOn,
                  limits: limits,
                  onChanged: (v) => setState(() => checkOn = v),
                ),
              ],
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
          key: const Key('decision-submit'),
          onPressed: problem == null
              ? () => Navigator.pop(context, (
                  reason: _value(reason),
                  checkOn: checkOn,
                  followUp: followUp,
                ))
              : null,
          child: const Text('解決にする'),
        ),
      ],
    );
  }
}

Future<bool> _send(
  BuildContext context,
  HubController c,
  Future<CaptureResult> Function() send,
  String saved, {
  ReportedItem? reported,
}) async {
  try {
    final result = await send();
    if (context.mounted) {
      requestNotice(context, c, result, saved, reported: reported);
    }
    return result.saved;
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
    return false;
  }
}

/// 未解決に選択肢を並べる・直す依頼をする。名前・良い点・気になる点に秘密情報らしい文字列があれば、保存の前に知らせる。
Future<void> editItemOptions(
  BuildContext context,
  HubController c,
  String projectId,
  NowItemRef item,
) async {
  final repo = c.repository;
  final features = repo?.intakeFeatures.optionsLimits;
  if (repo == null || features == null) return;
  final limits = (
    min: features.min,
    max: features.max,
    labelMaxChars: features.labelMaxChars,
    noteMaxChars: features.noteMaxChars,
  );
  List<ItemOption>? initial;
  late List<ItemOption> next;
  // 秘密情報の確認で「戻って直す」を選んだ・伏せ字で文字数を超えたときは、書いた内容のまま開き直す。
  while (true) {
    final value = await showDialog<List<ItemOption>>(
      context: context,
      // 書きかけの選択肢を、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) =>
          OptionsDialog(item: item, limits: limits, initial: initial),
    );
    if (value == null || !context.mounted) return;
    final checked = await _checkOptionSecrets(context, repo, value, limits);
    if (!context.mounted) return;
    if (checked == null) {
      initial = value;
      continue;
    }
    next = checked;
    break;
  }
  await _send(
    context,
    c,
    () => c.requestItemOptions(projectId, item.key, next),
    '選択肢の依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

/// 名前・良い点・気になる点を確かめ、保存する並び（伏せ字にしたもの、またはそのまま）を返す。
/// 戻って直す・伏せ字で文字数を超えた・名前が重なったならnull。
Future<List<ItemOption>?> _checkOptionSecrets(
  BuildContext context,
  HubRepository repo,
  List<ItemOption> next,
  OptionsLimits limits,
) async {
  final lines = [
    for (final o in next) ...[o.label, ?o.pros, ?o.cons],
  ];
  final checked = await checkSecretLinesBeforeSave(
    context,
    lines,
    secrets: repo.secretPolicy,
  );
  if (checked == null || !context.mounted) return null;
  var i = 0;
  final result = [
    for (final o in next)
      ItemOption(
        checked[i++],
        pros: o.pros == null ? null : checked[i++],
        cons: o.cons == null ? null : checked[i++],
      ),
  ];
  if (!validOptionList(
    result,
    min: limits.min,
    max: limits.max,
    labelMax: limits.labelMaxChars,
    noteMax: limits.noteMaxChars,
  )) {
    notice(context, '伏せ字にすると文字数を超えるか、同じ名前の選択肢になります。直してください。');
    return null;
  }
  return result;
}

/// 選択肢から1つを選び、理由を添えて未解決を解決にする依頼をする。理由は保存の前に秘密情報らしい文字列を確かめる。
Future<void> decideItemOption(
  BuildContext context,
  HubController c,
  String projectId,
  NowItemRef item,
  ItemOption chosen,
) async {
  final repo = c.repository;
  final limit = repo?.intakeFeatures.optionsLimits?.reasonMaxChars;
  if (repo == null || limit == null) return;
  String? initial;
  String? reason;
  String? checkOn;
  var followUp = false;
  final project = repo.projects[projectId],
      canFollowUp =
          project != null && project.active && repo.intakeFeatures.actions;
  final checkLimits = repo.intakeFeatures.decisionChecks
      ? repo.intakeFeatures.decisionCheckLimits
      : null;
  while (true) {
    final value = await showDialog<
      ({String? reason, String? checkOn, bool followUp})
    >(
      context: context,
      // 書きかけの理由を、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => DecisionDialog(
        item: item,
        chosen: chosen,
        reasonMaxChars: limit,
        initialReason: initial,
        checkLimits: checkLimits,
        initialCheckOn: checkOn,
        followUp: canFollowUp,
        initialFollowUp: followUp,
      ),
    );
    if (value == null || !context.mounted) return;
    reason = value.reason;
    checkOn = value.checkOn;
    followUp = value.followUp;
    if (reason == null) break;
    final checked = await checkSecretsBeforeSave(
      context,
      reason,
      secrets: repo.secretPolicy,
    );
    if (!context.mounted) return;
    if (checked == null) {
      initial = reason;
      continue;
    }
    if (!validOptionText(checked, limit)) {
      notice(context, '伏せ字にすると$limit文字を超えます。理由を短くしてください。');
      initial = reason;
      continue;
    }
    reason = checked;
    break;
  }
  final saved = await _send(
    context,
    c,
    () => c.requestItemResolution(
      projectId,
      item.key,
      'resolve',
      chosen: chosen.label,
      decisionReason: reason,
      checkOn: checkOn,
    ),
    '「${chosen.label}」にして解決にする報告を保存しました。Mac miniで処理されると現状と経緯に反映されます。',
    reported: reportedItem(projectId, item),
  );
  // 決めた案の名前から書き始める（やることの形に、本人が直す）。
  if (saved && followUp && context.mounted) {
    await showActionAdd(
      context,
      c,
      project: project,
      initialTexts: [chosen.label],
    );
  }
}
