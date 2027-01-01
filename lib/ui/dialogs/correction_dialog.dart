import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../app/controller.dart';
import '../../core/memo_research.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../labels.dart' show uncertainSaveText;
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/select.dart';
import '../notice.dart';
import '../save_checks.dart';
import '../send_written.dart' show keepUndone, uncertainFirst;
import '../shortcuts.dart' show onDesktop;
import '../undo.dart';
import '../write_end.dart';
import '../write_frame.dart';
import '../write_parts.dart';

/// 直しかけの内容。[from]は、直し始めたときの、メモの文（その後に、ほかで直されていないかを比べる）。
typedef MemoEdit = ({String text, String? project, String from});

/// メモの文を直す面を開く。[latest]は、いまの文のある記録（編集の列の最新の記録か、まだ受け取られていないメモ）、[recordId]は、
/// もとのメモの記録のID（受け取られる前のメモでは要らない）。
///
/// 直しかけの文は、閉じても残し、次に開いたときに戻す（端末のメモリにだけ）。
Future<void> showCorrection(
  BuildContext context,
  HubController c,
  HubRecord latest, {
  String? recordId,
}) async {
  if (c.composing) return;
  if (c.unconfirmed.isNotEmpty) {
    notice(context, uncertainFirst);
    return;
  }
  c.composing = true;
  try {
    final kept = c.takeWritten<KeptForm<MemoEdit>>(
          _nameOf(c.repository, latest),
        ),
            // 保存を確かめられなかった依頼が、実は届いていたら、戻さない。
            sent =
            kept?.operation != null &&
            await c.operationState(kept!.operation!) != null;
    if (!context.mounted) return;
    await openWriting(
      context,
      (_) => CorrectionDialog(
        controller: c,
        recordId: recordId ?? latest.id,
        latest: latest,
        kept: sent ? null : kept,
      ),
    );
  } finally {
    c.composing = false;
  }
}

/// 直しかけの文を残す名前（[HubController.keepWritten]の`what`）。受け取られる前と後で変わらないよう、もとのメモを送った依頼で見分ける。
String _nameOf(HubRepository? repo, HubRecord memo) {
  final target = memo.pending
          ? repo?.inputRecord('${memo.metadata['target_id']}')
          : memo,
      root = target == null
          ? memo
          : repo?.correctionChainOf(target.id)?.first ?? target;
  return 'edit/${root.metadata['source_event_id'] ?? root.sourceId}';
}

/// メモの文を直す面。受け取られた後のメモは、元のメモを残したまま、直した全文を新しい入力（訂正）として送る。
/// 受け取られる前のメモ（[HubRecord.pending]）は、依頼を書き直す。その間に受け取られていたら、訂正として送る形に切り替える。
class CorrectionDialog extends StatefulWidget {
  const CorrectionDialog({
    super.key,
    required this.controller,
    required this.recordId,
    required this.latest,
    this.kept,
  });
  final HubController controller;
  final String recordId;

  /// 訂正チェーンの最新の記録か、反映待ちのメモ。この本文から直し始め、この入力ID（か依頼）を編集の対象にする。
  final HubRecord latest;

  /// 前に直しかけて、送れていない内容。
  final KeptForm<MemoEdit>? kept;
  @override
  State<CorrectionDialog> createState() => _CorrectionDialogState();
}

class _CorrectionDialogState extends State<CorrectionDialog> {
  HubController get c => widget.controller;
  HubRepository? get repo => c.repository;

  /// 編集の対象。反映待ちのメモが先に受け取られたら、届いた原文に切り替える。
  late HubRecord latest = widget.latest;
  late String recordId = widget.recordId;
  late final text = TextEditingController(
    text: widget.kept?.written.text ?? _body,
  );
  late String? project = widget.kept == null
      ? _project
      : widget.kept!.written.project;
  final _focus = FocusNode();

  /// 開いたときのVault。
  late final String? _vault;

  /// 直す前の、いまの文とプロジェクトの指定。
  String get _body => latest.body.trimRight();
  String? get _project => latest.metadata['project'] as String?;

  /// 直したところがあるか。
  bool get _edited => text.text != _body || (canMove && project != _project);

  /// 反映待ちのメモなら、プロジェクトの指定も選び直せる。行動・編集（訂正）・項目についてのメモ・続き・
  /// 作業記録の下書きは、保存先が決まっているか引き継がれるので変えない。
  bool get canMove =>
      latest.pending &&
      const ['memo', 'work-summary'].contains(latest.kind) &&
      !const ['about_item', 'continues'].any(latest.metadata.containsKey) &&
      !(latest.metadata['meta'] is Map &&
          (latest.metadata['meta'] as Map).containsKey('git_draft'));

  /// 先に受け取られたと分かり、原文が届くのを待っている依頼の受付ID。
  String? _taken;

  /// 編集の対象が替わったことの案内（先に受け取られた・先に保存されていた）。
  String? switched;
  String operation = const Uuid().v4();

  /// 本人が追加した行動の文面を直す。行動と同じく1行・200文字以内にする。
  late final bool action =
      (widget.latest.pending && widget.latest.kind != 'correction'
          ? widget.latest.kind
          : repo
                ?.correctionChainOf(_targetRecordId ?? widget.recordId)
                ?.first
                .kind) ==
      'action';

  /// 反映待ちの編集が直そうとしているメモの記録ID。
  String? get _targetRecordId => widget.latest.pending
      ? repo?.inputRecord('${widget.latest.metadata['target_id']}')?.id
      : null;
  String? error;

  /// 保存を確かめられていない結果。
  CaptureResult? result;
  bool busy = false;

  /// 直している間（か、書きかけを残した後）に、メモの文がほかで変わったか。
  late bool _elsewhere =
      widget.kept != null && widget.kept!.written.from != _body;

  /// 開いたとき（か、文を戻したとき）の文。書き始めたら、戻したことの知らせを引っ込める。
  late String _asLeft = text.text;

  /// いまの文に戻したときに、よけておいた直しかけ。
  ({String text, String? project})? _dropped;

  /// 下の知らせを替えた回数（替えるたびに、そこまで送る）。
  int _told = 0;

  @override
  void initState() {
    super.initState();
    _vault = c.location?.identity;
    // 指で押す端末では、直すところを押してもらう（先にキーボードを出すと、直すところが隠れる）。
    if (onDesktop) writeOn(text, _focus);
  }

  @override
  void dispose() {
    text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _tell(VoidCallback fn) => setState(() {
    fn();
    _told++;
  });

  /// 選べるプロジェクト。統合済みのものは選ばせない（今の指定だけは残す）。開いた後に消えた指定も、欄が壊れないよう残す。
  List<({String id, String title})> get _projects {
    final all = repo?.projects;
    return [
      for (final p in all?.values ?? const <HubProject>[])
        if (!p.merged || p.id == project) (id: p.id, title: p.title),
      if (project case final id? when all?.containsKey(id) != true)
        (id: id, title: id),
    ];
  }

  Future<void> submit() async {
    if (action) {
      final line = text.text.trim();
      if (line != text.text) text.text = line;
      if (!validActionText(line)) {
        return _tell(() => error = '文は1行・$actionTextChars文字以内で書いてください。');
      }
    } else if (text.text.trim().isEmpty || text.text.length > _memoChars) {
      return _tell(() => error = '本文は1〜$_memoChars文字で入力してください。');
    }
    final checked = await checkSecretsBeforeSave(
      context,
      text.text,
      secrets: repo?.secretPolicy,
    );
    if (checked == null || !mounted) return;
    if (checked != text.text) {
      if (checked.length > _memoChars) {
        return _tell(() => error = '伏せ字にすると$_memoChars文字を超えます。本文を短くしてください。');
      }
      if (action && !validActionText(checked)) {
        return _tell(
          () => error = '伏せ字にすると$actionTextChars文字を超えます。文を短くしてください。',
        );
      }
      text.text = checked;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // ほかの依頼の取り消しや、自動の読み込みと重なったら、終わるのを待ってから送る。
      await c.whenIdle();
      // 先に受け取られたと分かった後は、原文が届くまで書かずに待つ（書いては消す依頼を同期に載せない）。
      if (_taken case final taken?) {
        await c.reload();
        if (mounted) _tell(() => _switchToReceived(taken));
        return;
      }
      _settled(await _send());
    } on RequestTakenError {
      if (mounted) _tell(() => _switchToReceived(latest.sourceId));
    } on RewriteDropped catch (e) {
      if (mounted) _tell(() => _unlock(e.message));
    } on RewriteAlreadySaved catch (e) {
      if (mounted) _tell(() => _switchToSaved(e.requestId));
    } on CorrectionTargetChanged catch (e) {
      if (mounted) _tell(() => _switchToLatest(e));
    } catch (e) {
      // 保存前に止まった場合は、本文を直してもう一度保存できる。
      if (mounted) _tell(() => error = HubController.message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<CaptureResult> _send() => latest.pending
      ? c.rewritePending(
          operation,
          latest.sourceId,
          text.text,
          changeProject: canMove,
          project: project,
        )
      : c.requestCorrection(operation, recordId, latest.sourceId, text.text);

  /// 送った結果を受ける。保存できていれば、閉じて、下の画面で知らせる。
  void _settled(CaptureResult r) {
    if (!mounted) return;
    if (!r.saved) return _tell(() => result = r);
    final vault = _vault,
        name = _nameOf(repo, latest),
        sent = _written,
        rewritten = latest.pending,
        next = action ? '次の反映で入れ替わります。' : '次の反映で、AIが読みます。';
    leaveWriting(
      context,
      WriteEnd(
        saved: r,
        tell: (at) => rewritten
            // 前の依頼と入れ替えたので、取り消すと、メモごとなくなる。取り消すのは、メモの操作から選んでもらう。
            ? notice(at, '${action ? '文を直しました。' : 'メモを書き直しました。'}$next')
            : requestNotice(
                at,
                c,
                r,
                '${action ? '文を直しました。' : '編集を保存しました。'}$next',
                undone: () => keepUndone(c, vault, name, sent),
              ),
      ),
    );
  }

  MemoEdit get _written => (text: text.text, project: project, from: _body);

  /// 直している間に、ほかの編集が届いた。直した文はそのままにし、いまの文を編集の対象にする。
  void _switchToLatest(CorrectionTargetChanged e) {
    final chain = repo?.correctionChainOf(recordId);
    if (chain == null || chain.last.sourceId == latest.sourceId) {
      error = HubController.message(e);
      return;
    }
    latest = chain.last;
    operation = const Uuid().v4();
    switched = null;
    _elsewhere = true;
  }

  /// 前に保存した書き直しが残っていた。その依頼（受け取られていれば原文）を、続きの編集の対象にする。
  void _switchToSaved(String requestId) {
    final memo = repo?.pendingMemos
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
    final input = repo?.inputOfRequest(requestId),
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
    final moved = canMove && project != _project;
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
      _settled(latest.pending ? await _send() : await c.confirm(operation));
    } on RequestTakenError {
      if (mounted) _tell(() => _switchToReceived(latest.sourceId));
    } on RewriteDropped catch (e) {
      if (mounted) _tell(() => _unlock(e.message));
    } on RewriteAlreadySaved catch (e) {
      if (mounted) _tell(() => _switchToSaved(e.requestId));
    } catch (e) {
      // 「反映待ち」で破棄した操作は、確かめる相手がない。直した文を残したまま、保存し直せるようにする。
      final gone = await c.operationState(operation) == null,
          why = HubController.message(e);
      if (mounted) _tell(() => gone ? _unlock(why) : error = why);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 保存できていない操作を破棄し、直した文を残したまま、新しい操作として送り直せるようにする。
  Future<void> discardUnsaved() async {
    setState(() => busy = true);
    try {
      await c.discardPending(operation);
      if (mounted) setState(_unlock);
    } catch (e) {
      if (mounted) _tell(() => error = HubController.message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// もう一度保存できるようにする。[why]は、前の操作が済まなかった訳。
  void _unlock([String? why]) {
    operation = const Uuid().v4();
    result = null;
    error = why;
  }

  /// 閉じる。直したところがあれば、次に開いたときに戻せるよう残す。
  void _close() {
    if (busy) return;
    if (!_edited) return leaveWriting(context);
    final unsure = result != null;
    c.keepWritten(_vault, _nameOf(repo, latest), (
      written: _written,
      undone: false,
      operation: unsure ? operation : null,
    ));
    leaveWriting(
      context,
      unsure ? WriteEnd(tell: (at) => notice(at, unsavedNotice)) : writingKept,
    );
  }

  /// 直しかけをよけて、いまの文に戻す。
  void _toNow() => setState(() {
    _dropped = (text: text.text, project: project);
    text.text = _asLeft = _body;
    project = _project;
    error = switched = null;
  });

  /// よけておいた直しかけに戻す。
  void _toDraft() => setState(() {
    text.text = _asLeft = _dropped!.text;
    project = _dropped!.project;
    _dropped = null;
  });

  void _onSubmit() {
    if (_ready) submit();
  }

  /// 保存を押せるか。
  bool get _ready => !busy && result == null && _edited;

  /// 本文の長さの上限（本体と同じ）。
  static const _memoChars = 8000;

  @override
  Widget build(BuildContext context) {
    final locked = result != null, title = action ? '文を直す' : 'メモを編集';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: WriteFrame(
        key: const Key('correction-dialog'),
        name: title,
        title: title,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WriteNote(
              latest.pending
                  ? 'Mac miniが受け取る前なので、前の文と入れ替わります。前の文は、記録に残りません。'
                  : action
                  ? 'もとの文は記録に残ります。付けた期日などは、直した後も引き継がれます。'
                  : 'もとの文も記録に残ります。AIが読み直すまで、要約などは前のままです。',
              key: const Key('correction-about'),
            ),
            ..._notes(),
            const SizedBox(height: 10),
            WriteField(
              // 上の知らせが増えたり減ったりしても、書いているところを作り直さない。
              key: const ValueKey('write-field'),
              name: const Key('correction-text'),
              label: '直した後の文',
              controller: text,
              focusNode: _focus,
              hint: '直した後の文',
              own: !action && latest.origin == 'user-note',
              small: true,
              readOnly: locked || busy,
              // 本体と同じくUTF-16の長さで抑える。
              limit: action ? null : _memoChars,
              onDone: action ? _onSubmit : null,
            ),
            WriteCount(
              text,
              max: action ? actionTextChars : _memoChars,
              over: '短くしてください。',
            ),
            _researchNote(),
            KeepInView(
              active: result != null || error != null || switched != null,
              turn: _told,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: _outcome(context),
              ),
            ),
          ],
        ),
        tools: [if (canMove) (width: null, build: _projectSelect)],
        onClose: busy ? null : _close,
        busy: busy,
        primary: locked
            ? FilledButton(
                key: const Key('confirm-same'),
                onPressed: busy ? null : confirm,
                child: const Text('同じ操作を確認'),
              )
            : ListenableBuilder(
                listenable: text,
                builder: (context, _) => FilledButton(
                  key: const Key('save-correction'),
                  onPressed: _ready ? submit : null,
                  child: const Text('保存'),
                ),
              ),
        onBlank: locked || busy ? null : () => writeOn(text, _focus),
        onSubmit: _onSubmit,
        // Escは、直したところがない（変換中でもない）ときだけ閉じる（変換をやめるつもりのEscで閉じないように）。
        onEscape: () {
          if (!_edited && !text.value.composing.isValid) _close();
        },
      ),
    );
  }

  /// 本文の上の知らせ（直しかけを戻した・いまの文に戻した・ほかで直されている）。
  List<Widget> _notes() {
    final kept = widget.kept,
        toNow = (
          key: const Key('draft-discard'),
          label: 'いまの文に戻す',
          onPressed: busy || result != null ? null : _toNow,
        );
    return [
      if (_dropped != null)
        UntilWritten(
          text,
          as: _asLeft,
          child: WriteNote(
            'いまの文に戻しました。',
            top: 8,
            action: (
              key: const Key('draft-back'),
              label: '直しかけの文に戻す',
              onPressed: busy ? null : _toDraft,
            ),
          ),
        )
      else if (_elsewhere)
        // 長い文の終わりを直しているときも、気づけるところまで送る。
        KeepInView(
          child: WriteNote.boxed(
            '${action ? 'このやること' : 'このメモ'}の文が、ほかで直されています。見比べてから保存してください。',
            key: const Key('correction-elsewhere'),
            action: toNow,
          ),
        )
      else if (kept != null)
        UntilWritten(
          text,
          as: _asLeft,
          child: WriteNote(
            kept.undone ? '取り消した編集を戻しました。' : '書きかけの続きです。',
            key: const Key('draft-restored'),
            top: 8,
            action: toNow,
          ),
        ),
    ];
  }

  /// 最初に「調べて」の印があるメモの案内。受け取られる前のメモは、直した文の印で、本体が「調べてまとめる」にも頼む。
  /// 受け取られた後に印を付けても、本体は頼まない。
  Widget _researchNote() => ListenableBuilder(
    listenable: Listenable.merge([text, c]),
    builder: (context, _) {
      final note =
          action ||
              repo?.intakeFeatures.memoResearch != true ||
              memoResearchMarker(text.text) == null
          ? null
          : latest.pending && latest.kind != 'correction'
          ? _researchIfTaken()
          : _researchTooLate()
          ? '受け取られた後の編集で「調べて」の印を付けても、「調べてまとめる」には頼みません。調べてほしいときは、新しいメモとして書いてください。'
          : null;
      return note == null
          ? const SizedBox.shrink()
          : WriteNote(note, key: const Key('correction-research'), top: 10);
    },
  );

  /// 受け取られる前のメモを、この文に直したとき、調べてもらえるか。
  String? _researchIfTaken() {
    final m = latest.metadata;
    if (!memoResearchEligible(m)) return null;
    if (m['research'] == false) {
      return '「調べてまとめる」には頼まずに保存したメモなので、「調べて」の印があっても、頼みません。';
    }
    return memoResearchHasSubject(
          memoResearchQuestion(repo!.secretPolicy.redact(text.text)),
        )
        ? '最初に「調べて」の印があるので、AIがWebで調べて、下書きを書きます。Mac miniに届いてから15分ほどは調べないので、その間なら、「記録」の「AIに聞いたこと」から取り消せます。'
        : '「調べて」の印の後に、調べてほしいことを書くと、「調べてまとめる」にも頼めます。';
  }

  /// 受け取られた後のメモに、いま印を付けようとしているか。
  bool _researchTooLate() =>
      memoResearchMarker(latest.body) == null &&
      repo?.correctionChainOf(_targetRecordId ?? recordId)?.first.kind ==
          'memo';

  Widget _projectSelect(bool expand) => HubSelect<String>(
    key: const Key('correction-project'),
    label: 'プロジェクト',
    icon: HubIcons.project,
    expand: expand,
    value: project ?? '',
    options: [
      (value: '', label: 'AIが選ぶ', key: null),
      for (final p in _projects) (value: p.id, label: p.title, key: null),
    ],
    onChanged: busy || result != null
        ? null
        : (id) {
            setState(() => project = id.isEmpty ? null : id);
            if (onDesktop) _focus.requestFocus();
          },
  );

  /// 保存の結果・直してほしいことと、続けてできる操作。
  List<Widget> _outcome(BuildContext context) => [
    if (switched case final said? when result == null)
      WriteNote.boxed(said, key: const Key('correction-switched')),
    if (error case final said?)
      WriteNote.boxed(said, key: const Key('correction-error'), late: true),
    if (result case final unsure?) ...[
      WriteNote.boxed(
        uncertainSaveText(unsure),
        key: const Key('correction-unsure'),
        late: true,
      ),
      if (unsure.missing)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: HubLink(
            'この操作を破棄する（書いた内容は残ります）',
            key: const Key('discard-unsaved'),
            onPressed: busy ? null : discardUnsaved,
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: SelectableText(
          '操作ID: $operation',
          style: HubLook.of(context).noteStyle,
        ),
      ),
    ],
  ];
}
