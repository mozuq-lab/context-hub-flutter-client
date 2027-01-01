import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/memo_splits.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../core/secrets.dart' show SecretPolicy;
import '../../storage/capture_service.dart' show CaptureResult;
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart' show NoticeBox;
import '../undo.dart' show unsavedNotice;

/// 本文をまとまりで並べ、話ごとの行き先を選ぶ。結果は分ける話（本文に出てくる順。「分けない」話は含まない）。
///
/// 保存したメモを分けるとき（[compose]がfalse）は、「分けない」で元のメモだけに残せて、最後に分け方と引き継げない印を確かめる。
/// 書いている途中のメモを分けて送るときは、すべての話を別々のメモにする。
class MemoSplitDialog extends StatefulWidget {
  const MemoSplitDialog({
    super.key,
    required this.text,
    required this.projects,
    required this.max,
    this.project,
    this.secrets,
    this.compose = false,
    this.notices,
    this.composeNote,
  });
  final String text;

  /// 行き先に選べるプロジェクト（統合済みは除いて渡す）と、初めに選んでおくもの（nullなら未定）。
  final List<HubProject> projects;
  final String? project;

  /// 一度に分けられる数。
  final int max;
  final SecretPolicy? secrets;
  final bool compose;

  /// 書いている途中で分けて送るときに、いまの分け方で保存する本文ごとに確かめること。
  final Widget Function(List<String> texts)? composeNote;

  /// 分ける話の本文から、引き継げない印のある項目を求める。
  final List<({String text, List<String> marks})> Function(List<String> texts)?
  notices;

  @override
  State<MemoSplitDialog> createState() => _MemoSplitDialogState();
}

class _MemoSplitDialogState extends State<MemoSplitDialog> {
  static const _undecided = '', _keep = '-';
  late final blocks = memoBlocks(widget.text);

  /// まとまりごとの、前のまとまりと同じ話か（先頭は常にfalse）と、話の行き先（話の先頭のまとまりのものを使う）。
  late final joined = [for (final (i, b) in blocks.indexed) i > 0 && b.joined];
  late final target = List.filled(blocks.length, widget.project ?? _undecided);
  String? problem;
  bool confirming = false;

  /// 話ごとの範囲と行き先（「分けない」はnullのprojectと区別するため、選んだ値のまま持つ）。
  List<({int start, int end, String to})> get _topics {
    final out = <({int start, int end, String to})>[];
    for (final (i, b) in blocks.indexed) {
      if (joined[i]) {
        final last = out.removeLast();
        out.add((start: last.start, end: b.end, to: last.to));
      } else {
        out.add((start: b.start, end: b.end, to: target[i]));
      }
    }
    return out;
  }

  List<MemoSplitPart> get _parts => [
    for (final t in _topics)
      if (t.to != _keep)
        (start: t.start, end: t.end, project: t.to == _undecided ? null : t.to),
  ];

  String _slice(({int start, int end}) r) =>
      widget.text.substring(r.start, r.end);
  String _title(String? project) => project == null
      ? 'プロジェクト未定'
      : widget.projects.where((p) => p.id == project).firstOrNull?.title ??
            project;

  void _next() {
    final parts = _parts,
        found = memoSplitProblem(
          widget.text,
          parts,
          max: widget.max,
          secrets: widget.secrets,
          compose: widget.compose,
        );
    if (found != null) {
      setState(() => problem = found);
    } else if (widget.compose || confirming) {
      Navigator.pop(context, parts);
    } else {
      setState(() {
        problem = null;
        confirming = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('memo-split-dialog'),
    title: Text(
      confirming
          ? 'この分け方で分ける？'
          : widget.compose
          ? '話ごとに分けて送る'
          : '話ごとに分ける',
    ),
    onClose: () => Navigator.pop(context),
    step: confirming,
    content: SizedBox(
      width: 620,
      child: DialogScroll(
        key: ValueKey(confirming),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: confirming ? _confirmation() : _choices(),
        ),
      ),
    ),
    actions: [
      if (confirming)
        TextButton(
          key: const Key('memo-split-back'),
          onPressed: () => setState(() => confirming = false),
          child: const Text('戻って選び直す'),
        )
      else
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
      FilledButton(
        key: const Key('memo-split-submit'),
        onPressed: _next,
        child: Text(
          confirming
              ? '分ける'
              : widget.compose
              ? '${_parts.length}件のメモとして保存'
              : '確認へ',
        ),
      ),
    ],
  );

  List<Widget> _choices() => [
    fieldNote(
      context,
      widget.compose ? '話ごとに別々のメモとして保存します。続いている話は「前のまとまりと一緒にする」でまとめてください。' : '分けた話は、それぞれ新しいメモとしてAIが読み取ります。元のメモは原文のまま残ります。「分けない」にした話は元のメモだけに残り、次の一手や「まだ決めていないこと」には載りません。',
      top: 0,
    ),
    if (widget.composeNote case final note?)
      note([for (final p in _parts) widget.text.substring(p.start, p.end)]),
    for (final (i, b) in blocks.indexed) ...[
      if (!joined[i]) ...[
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          key: Key('memo-split-target-$i'),
          initialValue: target[i],
          isExpanded: true,
          style: fieldTextStyle(context),
          decoration: const InputDecoration(labelText: 'この話の行き先'),
          items: [
            const DropdownMenuItem(
              value: _undecided,
              child: Text('プロジェクト未定（AIが関連を推定）'),
            ),
            for (final p in widget.projects)
              DropdownMenuItem(
                value: p.id,
                child: Text(p.title, overflow: TextOverflow.ellipsis),
              ),
            if (!widget.compose)
              const DropdownMenuItem(
                value: _keep,
                child: Text('分けない（元のメモだけに残す）'),
              ),
          ],
          onChanged: (v) => setState(() {
            target[i] = v!;
            problem = null;
          }),
        ),
      ],
      if (i > 0)
        CheckboxListTile(
          key: Key('memo-split-join-$i'),
          contentPadding: EdgeInsets.zero,
          visualDensity: formTileDensity,
          horizontalTitleGap: formTileGap,
          controlAffinity: ListTileControlAffinity.leading,
          value: joined[i],
          title: Text('前のまとまりと一緒にする', style: formTileTitle(context)),
          onChanged: (v) => setState(() {
            joined[i] = v ?? false;
            problem = null;
          }),
        ),
      Container(
        key: Key('memo-split-block-$i'),
        margin: const EdgeInsets.only(top: 4),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              width: 3,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Text(
          _slice((start: b.start, end: b.end)),
          maxLines: 8,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ],
    if (problem case final text?)
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: NoticeBox(
          text,
          key: const Key('memo-split-problem'),
          error: true,
        ),
      ),
  ];

  List<Widget> _confirmation() {
    final parts = _parts,
        texts = [for (final p in parts) _slice((start: p.start, end: p.end))],
        rest = _topics.length - parts.length,
        notices = widget.notices?.call(texts) ?? const [];
    return [
      Text('${parts.length}つのメモに分けます。'),
      for (final (i, p) in parts.indexed)
        ListTile(
          key: Key('memo-split-part-$i'),
          contentPadding: EdgeInsets.zero,
          title: Text(clip(texts[i].replaceAll(RegExp(r'\s+'), ' '), 80)),
          subtitle: Text(_title(p.project)),
        ),
      if (rest > 0) fieldNote(context, '残りの$restつの話は、元のメモだけに残ります。'),
      if (notices.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: NoticeBox(
            key: const Key('memo-split-marks'),
            '次の項目に付けた印は、分けたメモに引き継げません（項目の文が、分ける話のどこにも出てこないため）。\n'
            '${notices.map((n) => '・${clip(n.text, 60)}: ${n.marks.join('・')}').join('\n')}',
          ),
        ),
      fieldNote(
        context,
        '同じ文の項目の期日や完了などの印は、分けたメモに引き継ぎます。後から「分けるのをやめる」で元に戻せます。',
        top: 12,
      ),
    ];
  }
}

/// 保存したメモを話ごとに分ける。[recordId]は元のメモか訂正の記録。
Future<void> splitMemo(
  BuildContext context,
  HubController c,
  String recordId,
) async {
  final repo = c.repository,
      latest = repo?.splittableMemo(recordId),
      root = repo?.correctionChainOf(recordId)?.first;
  if (repo == null || latest == null || root == null) return;
  final given = root.metadata['project'],
      owner = given is String ? repo.resolveProject(given) : null,
      projects = [
        for (final p in repo.orderedProjects)
          if (!p.merged) p,
      ];
  final parts = await showDialog<List<MemoSplitPart>>(
    context: context,
    // 選びかけの行き先を、枠の外のタップで失わない（閉じるのは「やめる」と×）。
    barrierDismissible: false,
    builder: (_) => MemoSplitDialog(
      text: latest.body,
      projects: projects,
      project: projects.any((p) => p.id == owner) ? owner : null,
      max: repo.intakeFeatures.memoSplitPartsMax!,
      secrets: repo.secretPolicy,
      notices: (texts) => repo.splitMarkNotices(root.sourceId, texts),
    ),
  );
  if (parts == null || !context.mounted) return;
  await sendMemoSplit(
    context,
    () =>
        c.requestMemoSplit(root.sourceId, latest.sourceId, latest.body, parts),
    'メモを${parts.length}つに分ける依頼を保存しました。Mac miniで処理されると、分けたメモが並びます。',
  );
}

/// 分けるのをやめて、元のメモに戻す。
Future<void> undoMemoSplit(
  BuildContext context,
  HubController c,
  String inputId,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialog) => HubAlertDialog(
      title: const Text('分けるのをやめる？'),
      onClose: () => Navigator.pop(dialog),
      content: const DialogScroll(
        child: Text(
          '元のメモが一覧や件数に戻り、分けたメモは数えなくなります。どちらの原文も消えません。分けた後に付けた期日や完了などは、同じ文の項目が元のメモにあれば引き継ぎます。',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: const Text('戻る'),
        ),
        FilledButton(
          key: const Key('memo-split-undo-confirm'),
          onPressed: () => Navigator.pop(dialog, true),
          child: const Text('分けるのをやめる'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await sendMemoSplit(
    context,
    () => c.requestMemoSplitUndo(inputId),
    '分けるのをやめる依頼を保存しました。Mac miniで処理されると元のメモに戻ります。',
  );
}

/// 「混ざっているかも」に「このままでいい」と答える。
Future<void> keepMixedMemo(
  BuildContext context,
  HubController c,
  String inputId,
) => sendMemoSplit(
  context,
  () => c.requestMemoKeep(inputId),
  '「このままでいい」を保存しました。',
);

Future<void> sendMemoSplit(
  BuildContext context,
  Future<CaptureResult> Function() send,
  String done,
) async {
  final to = NoticeTarget(context);
  try {
    final result = await send();
    to.say(result.saved ? done : unsavedNotice);
  } catch (e) {
    to.failure(e);
  }
}
