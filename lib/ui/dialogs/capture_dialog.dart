import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../app/controller.dart';
import '../../core/happened.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/people.dart' show HubPerson;
import '../../core/related.dart';
import '../../core/repository.dart';
import '../../core/templates.dart';
import '../../storage/capture_service.dart';
import '../../storage/draft_store.dart';
import '../../storage/vault_access.dart' show PickedAttachment;
import '../hub/search_page.dart';
import '../labels.dart';
import '../parts.dart';
import '../record_view.dart';
import '../save_checks.dart';
import '../shortcuts.dart';
import '../template_view.dart';
import '../theme.dart';

part 'capture/attachments.dart';
part 'capture/drafts.dart';
part 'capture/happened.dart';
part 'capture/related.dart';
part 'capture/submit.dart';
part 'capture/templates.dart';

Future<void> showCapture(
  BuildContext context,
  HubController c, {
  GitDraft? draft,
  InsightAnswerTarget? answer,
  HubRecord? continues,
  void Function(String page)? onNavigate,
}) async {
  if (c.composing) {
    return;
  }
  c.composing = true;
  try {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CaptureDialog(
        controller: c,
        draft: draft,
        answer: answer,
        continues: continues,
        onNavigate: onNavigate,
      ),
    );
  } finally {
    c.composing = false;
  }
}

class CaptureDialog extends StatefulWidget {
  const CaptureDialog({
    super.key,
    required this.controller,
    this.draft,
    this.answer,
    this.continues,
    this.onNavigate,
  });
  final HubController controller;

  /// 保存後の案内から画面を開く（人の画面など）。nullなら開くボタンを出さない。
  final void Function(String page)? onNavigate;

  /// 続きとして書く前のメモ（訂正を除いた元の入力の記録）。前のメモで指定したプロジェクトを初期値にする。
  final HubRecord? continues;

  /// 作業記録の下書きから入力を作る場合の下書き。本文とプロジェクトを初期値にする。
  final GitDraft? draft;

  /// 今週の気づきの問いに答える場合の対象。答えはふつうのメモとして保存し、どの問いへの答えかをmetaで添える。
  final InsightAnswerTarget? answer;
  @override
  State<CaptureDialog> createState() => _CaptureDialogState();
}

/// メモ入力の状態。欄ごとの組み立てと操作は`capture/`の`part`ファイルの拡張に置く（setStateは拡張から呼べないので[_update]を通す）。
/// 入力の監視・アプリの状態の監視に渡すメソッド（`_schedulePersist`・`_scheduleRelated`・`_persistNow`）は、
/// 拡張のメソッドを切り取ると毎回別の関数になり外せないため、このクラスに置く。
class _CaptureDialogState extends State<CaptureDialog> {
  /// 拡張から描き直す。
  void _update(VoidCallback fn) => setState(fn);

  final text = TextEditingController();
  String operation = const Uuid().v4();
  String kind = 'memo';
  String? project, error;

  /// 保存したメモに名前が出てきた人のうち、「次に話すこと」がある人と件数。
  List<({HubPerson person, int count})> _agendaPeople = const [];

  /// 本人が選んだ出来事の日付（YYYY-MM-DD）。今日のことならnull。
  String? happenedOn;

  /// 資料として保存するか（AIの分類に関係なく資料棚に載せる）と、本人が付ける資料の名前。
  bool reference = false;
  final referenceTitle = TextEditingController();

  /// メモに添えるファイル（端末で選んだもの。名前は本体の規則で整えたもの）。ファイルを添えたメモは資料として保存する。
  PickedAttachment? attachment;

  /// 戻した書きかけで選んでいたファイルの名前（ファイルは戻せないため、選び直してもらう）。
  String? _lostAttachment;

  CaptureResult? result;
  bool busy = false, locked = false;

  // ---- 書きかけの保持（端末内のみ） ----
  String? _draftKey;
  bool _ready = false, _keepDrafts = true, _finished = false;

  /// 保存結果が不明な書きかけで、「同じ操作を確認」を一度でも行ったか。行うまでは書きかけを閉じられない。
  bool _confirmedOnce = false;

  /// 戻した書きかけの日時。戻していなければnull。
  DateTime? _restoredAt;
  int _formGeneration = 0;
  Timer? _debounce;
  AppLifecycleListener? _lifecycle;

  DraftStore get _drafts => widget.controller.drafts;

  // ---- 書いている途中の関係ありそうな記録（端末内の記録だけで探す） ----
  bool _showRelated = true;
  List<RelatedRecord> _related = const [];
  Timer? _relatedTimer;

  /// 入力が止まってから探す。比べるのは端末に読み込んだ記録だけで、ネットワークにもAIにも送らない。
  void _scheduleRelated() {
    _relatedTimer?.cancel();
    _relatedTimer = Timer(const Duration(milliseconds: 600), _findRelated);
  }

  // ---- ひな形（端末内のみ） ----
  static const _editTemplates = '\u0000edit';
  List<MemoTemplate> _templates = defaultTemplates;
  final _textFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _initial();
    final answer = widget.answer;
    _draftKey = widget.controller.draftKey(
      gitDraftId: widget.draft?.id,
      answerTo: answer == null ? null : '${answer.runId}/${answer.itemKey}',
      continues: widget.continues?.sourceId,
    );
    text.addListener(_schedulePersist);
    text.addListener(_scheduleRelated);
    referenceTitle.addListener(_schedulePersist);
    _lifecycle = AppLifecycleListener(
      onInactive: _persistNow,
      onHide: _persistNow,
      onPause: _persistNow,
    );
    _restore();
  }

  void _initial() {
    final draft = widget.draft;
    text.text = draft?.text ?? '';
    kind = 'memo';
    // 続きは、プロジェクトを指定しなければ本体が前のメモのプロジェクトを引き継ぐ（統合を戻したときも前のメモと一緒に動く）。
    project = draft?.projectId;
    happenedOn = null;
    reference = false;
    referenceTitle.text = '';
    attachment = null;
    _lostAttachment = null;
  }

  /// 続きでプロジェクトを指定しないときに引き継ぐ、前のメモのプロジェクトの名前（統合済みなら統合先）。続きでない・指定がなければnull。
  String? get _inheritedTitle {
    final repo = widget.controller.repository,
        id = widget.continues?.metadata['project'];
    if (repo == null || id is! String) return null;
    return repo.projects[repo.resolveProject(id)]?.title;
  }

  void _schedulePersist() {
    if (!_ready) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _persistNow);
  }

  void _persistNow() {
    _debounce?.cancel();
    _debounce = null;
    _persist();
  }

  @override
  void dispose() {
    if (_debounce?.isActive == true) _persistNow();
    _debounce?.cancel();
    _lifecycle?.dispose();
    text.removeListener(_schedulePersist);
    text.removeListener(_scheduleRelated);
    referenceTitle.removeListener(_schedulePersist);
    _relatedTimer?.cancel();
    text.dispose();
    referenceTitle.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  @override
  // ⌘Return（Ctrl+Enter）で「Inputへ保存」と同じ操作をする。
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      saveFormActivator: () {
        if (!busy && _ready && !locked) submit();
      },
      // Escは、本文が空（変換中でもない）ときだけ「フォームを閉じる」と同じ操作をする。書きかけを誤って捨てないため。
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!busy &&
            !text.value.composing.isValid &&
            text.text.trim().isEmpty) {
          Navigator.pop(context);
        }
      },
    },
    // Mac以外では入力欄が自動で選ばれないため、開いた直後からキーが届くよう受け口を置く（ソフトキーボードは開かない）。
    child: Focus(
      autofocus: !usesCommandKey,
      skipTraversal: true,
      child: PopScope(
        canPop: !busy,
        child: HubAlertDialog(
          title: Text(
            widget.answer != null
                ? '問いに答える'
                : widget.continues != null
                ? '続きを書く'
                : widget.draft == null
                ? '思いつきを、そのまま。'
                : '下書きから入力を作る',
          ),
          onClose: busy ? null : () => Navigator.pop(context),
          content: SizedBox(
            width: 620,
            child: !_ready
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : DialogScroll(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        fieldNote(
                          context,
                          '保存先: ${widget.controller.location?.name ?? ''}',
                          top: 0,
                        ),
                        if (_restoredAt != null && result?.saved != true) ...[
                          const SizedBox(height: 12),
                          NoticeBox(
                            locked
                                ? '前回、保存結果を確かめられないまま閉じた書きかけです（${timeLabel(_restoredAt)}）。同じ内容を送り直さず、「同じ操作を確認」を押してください。'
                                : '前回の書きかけを戻しました（${timeLabel(_restoredAt)}）。',
                            key: const Key('draft-restored'),
                          ),
                          // 保存結果が不明なまま閉じた書きかけは、同じ操作を確かめてからでないと閉じられない。
                          // 先に閉じると新しい操作IDで同じ内容を送り直しやすくなるため。
                          if (!locked || _confirmedOnce)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                key: const Key('draft-discard'),
                                onPressed: busy ? null : _discard,
                                child: Text(
                                  locked ? '書きかけを閉じて新しく書く' : '書きかけを破棄して新しく書く',
                                ),
                              ),
                            ),
                        ],
                        if (widget.continues case final previous?) ...[
                          const SizedBox(height: 12),
                          NoticeBox(
                            '前のメモの続きとして保存します。前のメモは変わりません。Mac miniのAI読み取りでは、前のメモを前提として読みます。\n前のメモ: ${clip(previous.title.replaceAll(RegExp(r'\s+'), ' '), 80)}',
                            key: const Key('continues-previous'),
                          ),
                        ],
                        if (widget.answer case final answer?) ...[
                          const SizedBox(height: 12),
                          Container(
                            key: const Key('answer-question'),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .secondaryContainer
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '今週の気づきの問い（AIの推定・未検証）',
                                  style: noteStyle(context),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  answer.question,
                                  style: const TextStyle(height: 1.6),
                                ),
                              ],
                            ),
                          ),
                          fieldNote(
                            context,
                            '答えはふつうのメモとして保存し、この問いへの答えだと分かるように記録します。次の週の読み直しで使われます。',
                            top: 8,
                          ),
                        ],
                        const SizedBox(height: 16),
                        // 種類は、本文の上に2つの切り替えで並べる（ほとんどはメモのまま）。ひな形は、収まれば同じ行の右に、狭い画面では次の行に置く。
                        if (widget.answer == null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 12,
                              runSpacing: 8,
                              children: [
                                _kindChooser(context),
                                if (!locked) _templateMenu(context),
                              ],
                            ),
                          ),
                        // 下書きから作る入力では、下の案内が同じことを伝えるので出さない。
                        if (widget.answer == null &&
                            widget.draft == null &&
                            kind == 'work-summary')
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: fieldNote(
                              context,
                              'AIが書いた作業の報告を貼るときの種類です。AIの自己報告（未検証）として読み取り、プロジェクトの現在地・次の一手の材料にします。',
                              key: const Key('memo-kind-note'),
                              top: 0,
                            ),
                          ),
                        TextField(
                          key: const Key('memo-text'),
                          controller: text,
                          focusNode: _textFocus,
                          // Macではキーボードで開いたまま書けるよう、本文へ移る。
                          autofocus: usesCommandKey,
                          readOnly: locked,
                          minLines: 5,
                          maxLines: 10,
                          maxLength: 8000,
                          decoration: InputDecoration(
                            hintText: widget.answer != null
                                ? '1行からで構いません'
                                : '断片的なメモ、疑問、あとで考えたいこと…',
                            alignLabelWithHint: true,
                          ),
                        ),
                        if (_related.isNotEmpty && _showRelated && !locked)
                          _relatedBox(),
                        fieldGap,
                        DropdownButtonFormField<String>(
                          key: ValueKey('memo-project-$_formGeneration'),
                          initialValue: project ?? '',
                          isExpanded: true,
                          style: fieldTextStyle(context),
                          decoration: const InputDecoration(
                            labelText: 'プロジェクト（任意）',
                          ),
                          items: [
                            // 続きでは、指定しなければ本体が前のメモのプロジェクトを引き継ぐので、そのとおりに示す。
                            DropdownMenuItem(
                              value: '',
                              child: Text(
                                _inheritedTitle == null
                                    ? '指定しない'
                                    : '前のメモと同じ（$_inheritedTitle）',
                              ),
                            ),
                            // 統合済みのプロジェクトは選ばせない（統合先を選ぶ）。
                            for (final p
                                in (widget
                                            .controller
                                            .repository
                                            ?.projects
                                            .values ??
                                        const <HubProject>[])
                                    .where((p) => !p.merged || p.id == project))
                              DropdownMenuItem(
                                value: p.id,
                                child: Text(
                                  p.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                          // 下書きは同じプロジェクトの入力でだけ使用済みになるため、プロジェクトを固定する。
                          onChanged: locked || widget.draft != null
                              ? null
                              : (v) {
                                  setState(() => project = v == '' ? null : v);
                                  _schedulePersist();
                                  _scheduleRelated();
                                },
                        ),
                        if (_canBackdate) ...[
                          fieldGap,
                          _happenedChooser(context),
                        ],
                        if (_canReference) ...[
                          const SizedBox(height: 12),
                          _referenceChooser(context),
                        ],
                        if (widget.draft != null && kind == 'work-summary')
                          const Padding(
                            padding: EdgeInsets.only(top: 12),
                            child: NoticeBox(
                              '作業要約として保存すると、プロジェクトの現在地・次の一手はこの本文から作られます。次の一手を書き足してください。',
                            ),
                          ),
                        fieldNote(
                          context,
                          '保存すると、同期の後にMac miniが受け取り、AIが読み取ります。進み具合は「保存と反映」で見られます。',
                          top: 16,
                        ),
                        // この端末だけの設定は、メモの中身の欄と見出しで分けて、控えめにまとめる。
                        if (_draftKey != null || widget.answer == null) ...[
                          fieldGap,
                          fieldLabel(context, 'この端末の設定'),
                        ],
                        if (_draftKey != null)
                          CheckboxListTile(
                            key: const Key('keep-drafts'),
                            contentPadding: EdgeInsets.zero,
                            visualDensity: formTileDensity,
                            horizontalTitleGap: formTileGap,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _keepDrafts,
                            onChanged: (v) => _setKeepDrafts(v ?? true),
                            title: Text(
                              '書きかけをこの端末に残す',
                              style: formTileTitle(context),
                            ),
                            subtitle: const Text(
                              'フォームを閉じたりアプリが終了したりしても、次に開いたときに続きから書けます。保存が確かめられたら消します。Vaultには書きません。',
                            ),
                          ),
                        if (widget.answer == null)
                          CheckboxListTile(
                            key: const Key('show-related'),
                            contentPadding: EdgeInsets.zero,
                            visualDensity: formTileDensity,
                            horizontalTitleGap: formTileGap,
                            controlAffinity: ListTileControlAffinity.leading,
                            value: _showRelated,
                            onChanged: (v) => _setShowRelated(v ?? true),
                            title: Text(
                              '書いている途中に、関係ありそうな過去の記録を出す',
                              style: formTileTitle(context),
                            ),
                            subtitle: const Text(
                              'この端末に読み込んだ記録だけを比べます。ネットワークにもAIにも送りません。',
                            ),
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
                                  ? 'この端末に保存しました'
                                  : '保存確認待ちです。再送せず同じ操作を確認してください。',
                            ),
                          ),
                        // メモに出てきた人と「次に話すこと」があれば、会う前・会った後に見返せるよう知らせる。
                        if (result?.saved == true)
                          for (final (:person, :count) in _agendaPeople)
                            Padding(
                              key: Key('capture-agenda-${person.id}'),
                              padding: const EdgeInsets.only(top: 8),
                              child: Row(
                                children: [
                                  const Icon(Icons.forum_outlined, size: 18),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${person.name}と次に話すことが$count件あります',
                                    ),
                                  ),
                                  if (widget.onNavigate case final go?)
                                    TextButton(
                                      key: Key(
                                        'capture-agenda-open-${person.id}',
                                      ),
                                      onPressed: () {
                                        Navigator.pop(context);
                                        go('person:${person.id}');
                                      },
                                      child: const Text('見る'),
                                    ),
                                ],
                              ),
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
            if (!locked)
              FilledButton(
                key: const Key('save-memo'),
                onPressed: busy || !_ready ? null : submit,
                child: const Text('メモとして保存'),
              ),
            if (locked && result?.saved != true)
              FilledButton(
                key: const Key('confirm-same'),
                onPressed: busy ? null : confirmSame,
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
