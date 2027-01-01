import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../send_written.dart';

/// 書いた現在地の行[lines]（空なら下げる）と、書いたときに載っていた現在地の記録[seen]。
typedef CurrentEdit = ({List<String> lines, String? seen});

/// プロジェクトの現在地を、本人の言葉で書く・書き直す・下げる画面。結果は[CurrentEdit]。やめたらnull。
class ProjectCurrentDialog extends StatefulWidget {
  const ProjectCurrentDialog({
    super.key,
    required this.projectTitle,
    required this.current,
    required this.maxLines,
    required this.maxChars,
    this.initial,
  });
  final String projectTitle;

  /// 今載っている、本人が書いた現在地。
  final ProjectCurrent? current;
  final int maxLines, maxChars;

  /// 最初に入れておく文（前に書いた内容など）。nullなら、今載っている文。
  final List<String>? initial;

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
    if (ok && mounted) _close(const []);
  }

  void _close(List<String> lines) => Navigator.pop<CurrentEdit>(context, (
    lines: lines,
    seen: widget.current?.id,
  ));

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
              ? () => _close(lines)
              : null,
          child: const Text('載せる'),
        ),
      ],
    );
  }
}

/// 書いた現在地を残すときの名前（[sendWritten]・[keepUndone]。残すものは[CurrentEdit]）。
String projectCurrentName(String projectId) => 'project-current/$projectId';

/// 現在地を書く・書き直す・下げる依頼をする。秘密情報らしい文字列は、保存の前に確かめる。[add]は、今の現在地の後ろに足した状態で始める
/// 文（AIの読み取り）。
Future<void> editProjectCurrent(
  BuildContext context,
  HubController c,
  HubProject project, {
  List<String> add = const [],
}) async {
  final limits = c.repository?.intakeFeatures.projectCurrentLimits;
  if (limits == null) return;
  ProjectCurrent? now() => c.repository?.projects[project.id]?.ownCurrent;
  var more = add;
  // 開くたびに控える、いま載っている行。
  var shown = const <String>[];
  await sendWritten<CurrentEdit>(
    context,
    c,
    name: projectCurrentName(project.id),
    form: (written) {
      final current = now(),
          lines = <String>[
            ...written?.lines ?? current?.lines ?? const [],
            ...more,
          ];
      more = const [];
      shown = current?.lines ?? const [];
      return ProjectCurrentDialog(
        projectTitle: project.title,
        current: current,
        maxLines: limits.maxLines,
        maxChars: limits.lineMaxChars,
        initial: lines,
      );
    },
    hasWords: (edit) => newWords((seen: shown, next: edit.lines)),
    // 別の端末で書き直されていたら、その文を読んでから、書いた内容で書き直すかを決めてもらう。
    since: (edit) => switch (now()) {
      final now? when now.id != edit.seen => '今の現在地: ${now.lines.join(' / ')}',
      _ => '',
    },
    check: (context, edit) async {
      if (edit.lines.isEmpty) return (value: edit, problem: null);
      final checked = await checkSecretLinesBeforeSave(
        context,
        edit.lines,
        secrets: c.repository?.secretPolicy,
      );
      if (checked == null) return (value: null, problem: null);
      return validProjectCurrentLines(
            checked,
            maxLines: limits.maxLines,
            maxChars: limits.lineMaxChars,
          )
          ? (value: (lines: checked, seen: edit.seen), problem: null)
          : (value: null, problem: '伏せ字にすると文字数を超えます。文を短くしてください。');
    },
    send: (edit) => c.requestProjectCurrent(project.id, edit.seen, edit.lines),
    saved: (edit) => edit.lines.isEmpty
        ? '書いた現在地を下げる依頼を保存しました。Mac miniで処理されると反映されます。'
        : '現在地を保存しました。Mac miniで処理されると反映されます。',
  );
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
