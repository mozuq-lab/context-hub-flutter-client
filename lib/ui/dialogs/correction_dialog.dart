import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../app/controller.dart';
import '../../core/memo_research.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../labels.dart' show uncertainSaveText;
import '../parts.dart';
import '../save_checks.dart';
import '../shortcuts.dart';

Future<void> showCorrection(
  BuildContext context,
  HubController c,
  String recordId,
  HubRecord latest,
) async {
  if (c.composing) return;
  c.composing = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          CorrectionDialog(controller: c, recordId: recordId, latest: latest),
    );
  } finally {
    c.composing = false;
  }
}

/// 反映待ちのメモ（まだ受け取られていない依頼）を書き直す。
Future<void> showPendingEdit(
  BuildContext context,
  HubController c,
  HubRecord memo,
) async {
  if (c.composing) return;
  c.composing = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CorrectionDialog(
        controller: c,
        recordId: memo.id,
        latest: memo,
      ),
    );
  } finally {
    c.composing = false;
  }
}

/// メモの編集のフォーム。受け取られた後のメモは、元のメモを残したまま、直した全文を新しい入力（訂正）として送る。
/// 受け取られる前のメモ（[HubRecord.pending]）は、依頼を書き直す。その間に受け取られていたら、訂正として送る形に切り替える。
class CorrectionDialog extends StatefulWidget {
  const CorrectionDialog({
    super.key,
    required this.controller,
    required this.recordId,
    required this.latest,
  });
  final HubController controller;
  final String recordId;

  /// 訂正チェーンの最新の記録か、反映待ちのメモ。本文を下書きにし、この入力ID（か依頼）を編集の対象にする。
  final HubRecord latest;
  @override
  State<CorrectionDialog> createState() => _CorrectionDialogState();
}

class _CorrectionDialogState extends State<CorrectionDialog> {
  /// 編集の対象。反映待ちのメモが先に受け取られたら、届いた原文に切り替える。
  late HubRecord latest = widget.latest;
  late String recordId = widget.recordId;
  late final text = TextEditingController(text: widget.latest.body.trimRight());
  late String? project = widget.latest.metadata['project'] as String?;

  /// 反映待ちのメモなら、プロジェクトの指定も選び直せる。行動・編集（訂正）・項目についてのメモ・続き・
  /// 作業記録の下書きは、保存先が決まっているか引き継がれるので変えない。
  bool get canMove =>
      latest.pending &&
      const ['memo', 'work-summary'].contains(latest.kind) &&
      !const [
        'about_item',
        'continues',
      ].any(latest.metadata.containsKey) &&
      !(latest.metadata['meta'] is Map &&
          (latest.metadata['meta'] as Map).containsKey('git_draft'));

  /// 先に受け取られたと分かり、原文が届くのを待っている依頼の受付ID。
  String? _taken;

  /// 先に受け取られたため、受け取り後の編集に切り替えたことの案内。
  String? switched;
  String operation = const Uuid().v4();

  /// 本人が追加した行動の文面を直す。行動と同じく1行・200文字以内にする。
  late final bool action =
      (widget.latest.pending && widget.latest.kind != 'correction'
          ? widget.latest.kind
          : widget.controller.repository
                ?.correctionChainOf(_targetRecordId ?? widget.recordId)
                ?.first
                .kind) ==
      'action';

  /// 反映待ちの編集が直そうとしているメモの記録ID。
  String? get _targetRecordId => widget.latest.pending
      ? widget.controller.repository
            ?.inputRecord('${widget.latest.metadata['target_id']}')
            ?.id
      : null;
  String? error;
  CaptureResult? result;
  bool busy = false;

  /// 新しい訂正が届いて、この下書きの訂正対象が古くなった。保存は出さず、閉じて開き直してもらう。
  bool targetChanged = false;
  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  /// 最初に「調べて」の印があるメモの案内。受け取られる前のメモは、書き直した文の印で本体が依頼にもする。
  /// 受け取られた後の編集で印を付けても、本体は依頼にしない。
  Widget _researchNote(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([text, widget.controller]),
    builder: (context, _) {
      final repo = widget.controller.repository;
      if (action ||
          !(repo?.intakeFeatures.memoResearch ?? false) ||
          memoResearchMarker(text.text) == null) {
        return const SizedBox.shrink();
      }
      final String? note;
      if (latest.pending && latest.kind != 'correction') {
        final m = latest.metadata;
        final redacted = repo!.secretPolicy.redact(text.text);
        note = !memoResearchEligible(m)
            ? null
            : m['research'] == false
            ? '「調べてまとめる」に頼まないで保存したメモなので、印があっても頼みません。'
            : !memoResearchHasSubject(memoResearchQuestion(redacted))
            ? '「調べて」の印の後に調べることが書かれていないため、「調べてまとめる」には頼みません。'
            : '最初に「調べて」の印があるので、Mac miniが受け取ると、AIがWebで調べて下書きにします。'
                  '受け取ってから15分ほどは調べないので、その間なら「調べてまとめる」から取り消せます。';
      } else {
        final root = repo!
            .correctionChainOf(_targetRecordId ?? recordId)
            ?.first;
        note = root?.kind != 'memo' || memoResearchMarker(latest.body) != null
            ? null
            : '受け取られた後の編集で「調べて」の印を付けても、「調べてまとめる」には頼みません。'
                  '調べてほしいときは、新しいメモとして書いてください。';
      }
      return note == null
          ? const SizedBox.shrink()
          : fieldNote(context, note, key: const Key('correction-research'));
    },
  );

  /// 選べるプロジェクト。統合済みのものは選ばせない（今の指定だけは残す）。開いた後に消えた指定も、欄が壊れないよう残す。
  List<({String id, String title})> get _projects {
    final all = widget.controller.repository?.projects;
    return [
      for (final p in all?.values ?? const <HubProject>[])
        if (!p.merged || p.id == project) (id: p.id, title: p.title),
      if (project case final id? when all?.containsKey(id) != true)
        (id: id, title: id),
    ];
  }

  Future<void> submit() async {
    if (action && !validActionText(text.text)) {
      setState(
        () => error = '次の一手の文面は1行・$actionTextChars文字以内で、前後に空白を付けずに入力してください。',
      );
      return;
    }
    if (text.text.trim().isEmpty || text.text.length > 8000) {
      setState(() => error = '本文は1〜8000文字で入力してください。');
      return;
    }
    final checked = await checkSecretsBeforeSave(
      context,
      text.text,
      secrets: widget.controller.repository?.secretPolicy,
    );
    if (checked == null || !mounted) return;
    if (checked != text.text) {
      if (checked.length > 8000) {
        setState(() => error = '伏せ字にすると8000文字を超えます。本文を短くしてください。');
        return;
      }
      if (action && !validActionText(checked)) {
        setState(() => error = '伏せ字にすると$actionTextChars文字を超えます。文面を短くしてください。');
        return;
      }
      text.text = checked;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // 先に受け取られたと分かった後は、原文が届くまで書かずに待つ（書いては消す依頼を同期に載せない）。
      if (_taken case final taken?) {
        await widget.controller.reload();
        if (mounted) setState(() => _switchToReceived(taken));
        return;
      }
      final r = await _send();
      if (mounted) setState(() => result = r);
    } on RequestTakenError {
      if (mounted) setState(() => _switchToReceived(latest.sourceId));
    } on RewriteDropped catch (e) {
      if (mounted) {
        setState(() {
          _unlock();
          error = e.message;
        });
      }
    } on RewriteAlreadySaved catch (e) {
      if (mounted) setState(() => _switchToSaved(e.requestId));
    } catch (e) {
      // 保存前に止まった場合は、本文を直してもう一度保存できる。
      if (mounted) {
        setState(() {
          error = HubController.message(e);
          targetChanged = e is CorrectionTargetChanged;
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<CaptureResult> _send() => latest.pending
      ? widget.controller.rewritePending(
          operation,
          latest.sourceId,
          text.text,
          changeProject: canMove,
          project: project,
        )
      : widget.controller.requestCorrection(
          operation,
          recordId,
          latest.sourceId,
          text.text,
        );

  /// 前に保存した書き直しが残っていた。その依頼（受け取られていれば原文）を、続きの編集の対象にする。
  void _switchToSaved(String requestId) {
    final memo = widget.controller.repository?.pendingMemos
        .where((r) => r.sourceId == requestId)
        .firstOrNull;
    if (memo == null) return _switchToReceived(requestId);
    _unlock();
    latest = memo;
    recordId = memo.id;
    switched = '途中まで書いた文が、先に保存されていました。もう一度「保存」を押すと、いまの文と入れ替わります。';
  }

  /// 書き直す前に受け取られていた。届いた原文を、受け取り後の編集の対象にする。
  void _switchToReceived(String requestId) {
    operation = const Uuid().v4();
    result = null;
    _taken = requestId;
    final repo = widget.controller.repository,
        input = repo?.inputOfRequest(requestId),
        chain = input == null ? null : repo!.correctionChainOf(input.id);
    if (chain == null) {
      final refused = repo?.intake.any(
        (s) =>
            s.id == requestId &&
            const ['rejected', 'conflict'].contains(s.state),
      );
      error = refused == true
          ? '編集する前のメモは、Mac miniに受け付けられませんでした。理由は「送ったものの一覧」で確かめられます。書いた文をコピーして、新しいメモとして書いてください。'
          : 'Mac miniが先に受け取り、原文の同期を待っています。書いた文はこのまま残るので、少し待ってからもう一度「保存」を押してください。';
      return;
    }
    // 受け取り後の編集では、プロジェクトの指定は変えられない。
    final moved = canMove && project != latest.metadata['project'];
    _taken = null;
    recordId = input!.id;
    latest = chain.last;
    error = null;
    switched =
        'Mac miniが先に受け取っていました。もう一度「保存」を押すと、受け取り後のメモの編集として送ります。'
        '${moved ? 'プロジェクトの指定は、受け取られたときのままです。' : ''}';
  }

  Future<void> confirm() async {
    setState(() => busy = true);
    try {
      // 反映待ちのメモの書き直しは、保存を確かめた後に前の依頼を取り下げるところまで続ける。
      final r = latest.pending
          ? await _send()
          : await widget.controller.confirm(operation);
      if (mounted) setState(() => result = r);
    } on RequestTakenError {
      if (mounted) setState(() => _switchToReceived(latest.sourceId));
    } on RewriteDropped catch (e) {
      if (mounted) {
        setState(() {
          _unlock();
          error = e.message;
        });
      }
    } on RewriteAlreadySaved catch (e) {
      if (mounted) setState(() => _switchToSaved(e.requestId));
    } catch (e) {
      // 「反映待ち」で破棄した操作は、確かめる相手がない。訂正文を残したまま、保存し直せるようにする。
      final gone = await widget.controller.operationState(operation) == null;
      if (mounted) {
        setState(() {
          if (gone) _unlock();
          error = HubController.message(e);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 保存できていない操作を破棄し、訂正文を残したまま、新しい操作として送り直せるようにする。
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
    result = null;
    error = null;
  }

  @override
  Widget build(BuildContext context) {
    final locked = result != null;
    // ⌘Return（Ctrl+Enter）で「保存」と同じ操作をする。
    return CallbackShortcuts(
      bindings: {
        saveFormActivator: () {
          if (!busy && !locked && !targetChanged) submit();
        },
        // Escは、本文を書き換えていない（変換中でもない）ときだけ「フォームを閉じる」と同じ操作をする。
        // 書きかけの編集を誤って捨てないため。
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!busy &&
              !text.value.composing.isValid &&
              text.text == widget.latest.body.trimRight() &&
              project == widget.latest.metadata['project']) {
            Navigator.pop(context);
          }
        },
      },
      // Mac以外では入力欄が自動で選ばれないため、開いた直後からキーが届くよう受け口を置く（ソフトキーボードは開かない）。
      child: Focus(
        autofocus: !onDesktop,
        skipTraversal: true,
        child: PopScope(
          canPop: !busy,
          child: HubAlertDialog(
            title: Text(action ? '次の一手の文面を編集' : 'メモを編集'),
            onClose: busy ? null : () => Navigator.pop(context),
            content: SizedBox(
              width: 620,
              child: DialogScroll(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!latest.pending) ...[
                      Text(
                        '編集の対象: ${latest.sourceId}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      latest.pending
                          ? 'Mac miniが受け取る前なので、保存すると前の文と入れ替わります。前の文は、メモの記録には残りません。'
                          : action
                          ? '直した後の文面を1行で書いてください。元の文面は原文に残ります。Mac miniで処理されると現状の次の一手が直した文面になります。付けた日付は、直した後の項目に引き継がれます。'
                          : '直した後の全文を書いてください。一覧には最新の文が出ます。元の文も記録として残ります。Mac miniのAIが読み取るまで、要約や現状は編集する前の内容のままです。',
                      style: noteStyle(context),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      key: const Key('correction-text'),
                      controller: text,
                      // Macではキーボードで開いたまま書けるよう、本文へ移る。
                      autofocus: onDesktop,
                      readOnly: locked || busy,
                      minLines: action ? 1 : 5,
                      maxLines: action ? 1 : 12,
                      // 行動の文面は本体と同じ数え方（UTF-16の単位）で示し、保存の前に確かめる。
                      // 訂正文も本体と同じくUTF-16の長さで抑える。
                      inputFormatters: action ? null : [Utf16LengthLimit(8000)],
                      buildCounter: action ? null : utf16Counter(text, 8000),
                      decoration: InputDecoration(
                        alignLabelWithHint: true,
                        counterText: action
                            ? '${text.text.length} / $actionTextChars'
                            : null,
                      ),
                      onChanged: action ? (_) => setState(() {}) : null,
                    ),
                    _researchNote(context),
                    if (canMove) ...[
                      fieldGap,
                      DropdownButtonFormField<String>(
                        key: const Key('correction-project'),
                        initialValue: project ?? '',
                        isExpanded: true,
                        style: fieldTextStyle(context),
                        decoration: const InputDecoration(
                          labelText: 'プロジェクト（任意）',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('指定しない'),
                          ),
                          for (final p in _projects)
                            DropdownMenuItem(
                              value: p.id,
                              child: Text(
                                p.title,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: locked || busy
                            ? null
                            : (v) => setState(
                                () => project = v == '' ? null : v,
                              ),
                      ),
                    ],
                    if (switched != null && result == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: NoticeBox(switched!),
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
                              ? 'この端末に編集を保存しました'
                              : uncertainSaveText(result!),
                        ),
                      ),
                    if (result != null && !result!.saved && result!.missing)
                      DiscardUnsavedButton(
                        onPressed: busy ? null : discardUnsaved,
                      ),
                    if (locked)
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
                child: Text(result?.saved == true ? '閉じる' : 'フォームを閉じる'),
              ),
              if (!locked && !targetChanged)
                FilledButton(
                  key: const Key('save-correction'),
                  onPressed: busy ? null : submit,
                  child: const Text('保存'),
                ),
              if (locked && result?.saved != true)
                FilledButton(
                  onPressed: busy ? null : confirm,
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
        ),
      ),
    );
  }
}
