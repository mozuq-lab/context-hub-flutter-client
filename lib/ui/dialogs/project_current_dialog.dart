import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../undo.dart';

/// プロジェクトの現在地を、本人の言葉で書く・書き直す・下げる画面。結果は分けた行（空なら下げる）。やめたらnull。
class ProjectCurrentDialog extends StatefulWidget {
  const ProjectCurrentDialog({
    super.key,
    required this.projectTitle,
    required this.current,
    required this.maxLines,
    required this.maxChars,
    this.initial,
    this.problem,
  });
  final String projectTitle;

  /// 今載っている、本人が書いた現在地。
  final ProjectCurrent? current;
  final int maxLines, maxChars;

  /// 最初に入れておく文（秘密情報の確認から戻ったとき・保存できなかったときの、前に書いた内容）。
  final List<String>? initial;

  /// 保存できなかった理由。
  final String? problem;

  @override
  State<ProjectCurrentDialog> createState() => _ProjectCurrentDialogState();
}

class _ProjectCurrentDialogState extends State<ProjectCurrentDialog> {
  late final text = TextEditingController(
    text: (widget.initial ?? widget.current?.lines ?? const []).join('\n'),
  );

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  String? _problem(List<String> lines) {
    if (lines.length > widget.maxLines) return '${widget.maxLines}行までにしてください。';
    if (lines.any((l) => l.runes.length > widget.maxChars)) {
      return '1行${widget.maxChars}文字以内にしてください。';
    }
    return validProjectCurrentLines(
          lines,
          maxLines: widget.maxLines,
          maxChars: widget.maxChars,
        )
        ? null
        : '使えない文字が含まれています。';
  }

  /// 下げるのを確かめる。「やめる」なら、書きかけの文のままこの画面に残る。
  Future<void> _clear() async {
    final ok = await _confirmClear(context);
    if (ok && mounted) Navigator.pop(context, const <String>[]);
  }

  @override
  Widget build(BuildContext context) {
    final lines = splitProjectCurrent(text.text), problem = _problem(lines);
    final longest = lines.fold(
      0,
      (n, l) => l.runes.length > n ? l.runes.length : n,
    );
    return HubAlertDialog(
      key: const Key('project-current-dialog'),
      title: Text(widget.current == null ? '現在地を書く' : '現在地を書き直す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.problem case final problem?) ...[
                NoticeBox(problem, key: const Key('project-current-problem')),
                const SizedBox(height: 12),
              ],
              Text(
                widget.projectTitle,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('project-current-text'),
                controller: text,
                autofocus: true,
                minLines: 2,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                decoration: InputDecoration(
                  labelText: '今どうなっているか（${widget.maxLines}行まで）',
                  hintText: '例: 原稿は半分まで。会場の返事を待っている',
                  counterText:
                      '${lines.length}/${widget.maxLines}行・1行 $longest/${widget.maxChars}文字',
                  errorText: problem,
                  errorMaxLines: 2,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              Text(
                '日付を付けて「現在地」に載せます。次の一手と「まだ決めていないこと」は変えません。AIは書き換えず、メモを読み取るAIにも渡しません。前に書いた現在地は経緯に残ります。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.current != null)
          TextButton(
            key: const Key('project-current-clear'),
            onPressed: _clear,
            child: const Text('下げる'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('project-current-submit'),
          onPressed: problem == null && lines.isNotEmpty
              ? () => Navigator.pop(context, lines)
              : null,
          child: const Text('載せる'),
        ),
      ],
    );
  }
}

/// 送れなかった・取り消した現在地の文。[seen]は、書いたときに載っていた現在地の記録。
typedef _KeptCurrent = ({List<String> lines, String? seen, bool undone});

/// 書いた現在地の文を残す（次に[editProjectCurrent]で開いたときに戻す）。[undone]は、送った依頼を取り消したか。
void keepCurrent(
  HubController c,
  String projectId,
  List<String> lines, {
  required String? seen,
  required bool undone,
  String? vault,
}) => c.keepWritten(
  vault ?? c.location?.identity,
  _currentName(projectId),
  (lines: lines, seen: seen, undone: undone),
);

String _currentName(String projectId) => 'project-current/$projectId';

/// 現在地を書く・書き直す・下げる依頼をする。秘密情報らしい文字列は保存の前に確かめ、保存できなければ書いた内容のまま開き直す
/// （保存している間に画面を移っていたら、次に開いたときに戻す）。[add]は、今の現在地の後ろに足した状態で始める文（AIの読み取り）。
Future<void> editProjectCurrent(
  BuildContext context,
  HubController c,
  HubProject project, {
  List<String> add = const [],
}) async {
  final repo = c.repository, limits = repo?.intakeFeatures.projectCurrentLimits;
  if (repo == null || limits == null) return;
  final vault = c.location?.identity,
      to = NoticeTarget(context);
  // 別の端末で書き直されていたら、その文を読んでから、書いた内容で書き直すかを決めてもらう。
  String changed(ProjectCurrent? now, String? seen) =>
      now == null || now.id == seen ? '' : ' 今の現在地: ${now.lines.join(' / ')}';
  // 画面を開いたときに見ていた現在地を書き直す。書いている間に別の端末で変わっていたら、保存の前に知らせる。
  var current = project.ownCurrent;
  final left = c.takeWritten<_KeptCurrent>(_currentName(project.id));
  var initial = add.isEmpty
      ? left?.lines
      : [...left?.lines ?? current?.lines ?? const <String>[], ...add];
  var problem = left == null
      ? null
      : '${left.undone ? '取り消した' : '送れなかった'}文を戻しました。${changed(current, left.seen)}';
  while (true) {
    if (!context.mounted) return;
    final shown = current, text = initial, why = problem;
    final value = await showDialog<List<String>>(
      context: context,
      // 書きかけの文を、枠の外のタップで失わない（閉じるのは「やめる」と×）。
      barrierDismissible: false,
      builder: (_) => ProjectCurrentDialog(
        projectTitle: project.title,
        current: shown,
        maxLines: limits.maxLines,
        maxChars: limits.lineMaxChars,
        initial: text,
        problem: why,
      ),
    );
    if (value == null || !context.mounted) return;
    var lines = value;
    if (lines.isNotEmpty) {
      final checked = await checkSecretLinesBeforeSave(
        context,
        lines,
        secrets: repo.secretPolicy,
      );
      if (!context.mounted) return;
      if (checked == null ||
          !validProjectCurrentLines(
            checked,
            maxLines: limits.maxLines,
            maxChars: limits.lineMaxChars,
          )) {
        initial = value;
        problem = checked == null ? null : '伏せ字にすると文字数を超えます。文を短くしてください。';
        continue;
      }
      lines = checked;
    }
    // 書いている間にVaultが切り替わっていたら、別のVaultの同じ名前のプロジェクトへ書かない。
    if (c.location?.identity != vault) {
      notice(context, 'Vaultが切り替わったため、現在地は保存していません。');
      return;
    }
    try {
      final result = await c.requestProjectCurrent(
        project.id,
        shown?.id,
        lines,
      );
      to.show(
        (at) => requestNotice(
          at,
          c,
          result,
          lines.isEmpty
              ? '書いた現在地を下げる依頼を保存しました。Mac miniで処理されると反映されます。'
              : '現在地を保存しました。Mac miniで処理されると反映されます。',
          // 書いた文ごと消えるので、次に開いたときに戻す。
          undone: lines.isEmpty
              ? null
              : () {
                  keepCurrent(
                    c,
                    project.id,
                    lines,
                    seen: shown?.id,
                    undone: true,
                    vault: vault,
                  );
                  return restoredNotice;
                },
        ),
      );
      return;
    } catch (e) {
      if (lines.isEmpty) return to.failure(e);
      if (!context.mounted) {
        keepCurrent(
          c,
          project.id,
          value,
          seen: shown?.id,
          undone: false,
          vault: vault,
        );
        return to.say('${HubController.message(e)}$keptNotice');
      }
      final now = c.repository?.projects[project.id]?.ownCurrent;
      initial = value;
      problem = '${HubController.message(e)}${changed(now, shown?.id)}';
      current = now;
    }
  }
}

Future<bool> _confirmClear(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => HubAlertDialog(
        title: const Text('書いた現在地を下げる'),
        onClose: () => Navigator.pop(dialog, false),
        content: const SizedBox(
          width: 520,
          child: DialogScroll(
            child: Text(
              '自分で書いた現在地を、プロジェクトの「現在地」から外します。AIの作業の記録から読み取った現在地はそのまま残り、書いた文は経緯に残ります。',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('やめる'),
          ),
          FilledButton(
            key: const Key('project-current-clear-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('下げる'),
          ),
        ],
      ),
    ) ??
    false;
