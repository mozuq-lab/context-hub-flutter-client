import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../app/controller.dart';
import '../../core/happened.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/memo_research.dart';
import '../../core/memo_splits.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/people.dart' show HubPerson;
import '../../core/related.dart';
import '../../core/repository.dart';
import '../../core/secrets.dart' show SecretPolicy;
import '../../core/tags.dart';
import '../../core/templates.dart';
import '../../storage/capture_service.dart';
import '../../storage/draft_store.dart';
import '../../storage/vault_access.dart' show PickedAttachment;
import '../hub/search_page.dart';
import '../hub_image.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../parts.dart';
import '../record_view.dart';
import '../save_checks.dart';
import '../shortcuts.dart';
import '../template_view.dart';
import '../theme.dart';
import 'memo_split_dialog.dart';

part 'capture/attachments.dart';
part 'capture/drafts.dart';
part 'capture/form.dart';
part 'capture/happened.dart';
part 'capture/related.dart';
part 'capture/research_note.dart';
part 'capture/split.dart';
part 'capture/submit.dart';
part 'capture/tags.dart';
part 'capture/templates.dart';

/// メモを書く画面を開く。書いたものを残らず保存できたら、その結果を返す（話ごとに分けて送ったときは、最後の1件）。
/// [onGuided]（AIと考える）と[onAction]（次の一手を足す）を渡すと、そちらへ移る入口も出す。
/// 移ったときは、この画面を閉じてから開く（書きかけは、いつもの閉じ方と同じく端末に残る）。
Future<CaptureResult?> showCapture(
  BuildContext context,
  HubController c, {
  GitDraft? draft,
  InsightAnswerTarget? answer,
  HubRecord? continues,
  ResearchResult? research,
  AboutItemTarget? about,
  RefusedMemo? refused,
  bool rewritten = false,
  void Function(String page)? onNavigate,
  VoidCallback? onGuided,
  VoidCallback? onAction,
}) async {
  if (c.composing) {
    return null;
  }
  c.composing = true;
  VoidCallback? next;
  CaptureResult? saved;
  try {
    next = await showDialog<VoidCallback>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CaptureDialog(
        controller: c,
        draft: draft,
        answer: answer,
        continues: continues,
        research: research,
        about: about,
        refused: refused,
        rewritten: rewritten,
        onNavigate: onNavigate,
        onGuided: onGuided,
        onAction: onAction,
        onSaved: (result) => saved = result,
      ),
    );
  } finally {
    c.composing = false;
  }
  next?.call();
  return saved;
}

/// 項目についてのメモを書く対象の項目。[scope]は置き場（プロジェクトIDかプロジェクト未定）。
class AboutItemTarget {
  const AboutItemTarget({required this.scope, required this.item});
  final String scope;
  final NowItemRef item;

  /// 保存先のプロジェクト。プロジェクト未定ならnull。
  String? get project => scope == unassignedScope ? null : scope;

  /// 書きかけのキー。本人が足した行動は元の入力が変わらないので、その入力から作る（文面を直しても同じ書きかけを使う）。
  /// AIの行は作業要約が届くと入力も項目のキーも変わるので、置き場・欄・本文から作る。
  String get draftId => digest(
    item.action
        ? 'action\n${item.inputId}'
        : '$scope\n${item.section}\n${item.text}',
  );
}

class CaptureDialog extends StatefulWidget {
  const CaptureDialog({
    super.key,
    required this.controller,
    this.draft,
    this.answer,
    this.continues,
    this.research,
    this.about,
    this.refused,
    this.rewritten = false,
    this.onNavigate,
    this.onGuided,
    this.onAction,
    this.onSaved,
  });
  final HubController controller;

  /// 書いたものを残らず保存できたときに、その結果を渡す。
  final ValueChanged<CaptureResult>? onSaved;

  /// ほかの書き方へ移る操作。nullなら入口を出さない。
  final VoidCallback? onGuided, onAction;

  /// 保存後の案内から画面を開く（人の画面など）。nullなら開くボタンを出さない。
  final void Function(String page)? onNavigate;

  /// 続きとして書く前のメモ（訂正を除いた元の入力の記録）。前のメモで指定したプロジェクトを初期値にする。
  final HubRecord? continues;

  /// 作業記録の下書きから入力を作る場合の下書き。本文とプロジェクトを初期値にする。
  final GitDraft? draft;

  /// 今週の気づきの問いに答える場合の対象。答えはふつうのメモとして保存し、どの問いへの答えかをmetaで添える。
  final InsightAnswerTarget? answer;

  /// 「調べてまとめる」の下書きから資料を作る場合の結果。本文・題・プロジェクトを初期値にし、資料として保存する。
  final ResearchResult? research;

  /// 項目についてのメモを書くときの、選んだ項目。種類はメモ、保存先のプロジェクトは項目の置き場に固定する。
  final AboutItemTarget? about;

  /// 書き直す、受け付けられなかったメモ。本文・プロジェクト・日付・資料の名前を初期値にする。前の依頼は、保存を確かめた後に片付く
  /// （[CaptureDraft.replaces]）。添えていたファイルを選び直さずに送ったときは残る。[rewritten]は、もうそうして送ってあるもの。
  final RefusedMemo? refused;
  final bool rewritten;
  @override
  State<CaptureDialog> createState() => _CaptureDialogState();
}

/// メモ入力の状態。欄ごとの組み立てと操作は`capture/`の`part`ファイルの拡張に置く（setStateは拡張から呼べないので[_update]を通す）。
/// 入力の監視・アプリの状態の監視に渡すメソッド（`_schedulePersist`・`_scheduleRelated`・`_persistNow`）は、
/// 拡張のメソッドを切り取ると毎回別の関数になり外せないため、このクラスに置く。
class _CaptureDialogState extends State<CaptureDialog> {
  /// 拡張から描き直す。
  void _update(VoidCallback fn) => setState(fn);

  /// 下に出す知らせ（保存の結果や、直してほしいこと）を替えて、そこまで送る。押しても何も変わらないように見えると、同じメモをもう一度送らせる。
  void _tell(VoidCallback fn) => _update(() {
    fn();
    _told++;
  });

  /// この画面を開いてから、下の知らせを替えた回数。
  int _told = 0;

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

  /// 最初に「調べて:」などの印を付けたメモを、本人が「調べてまとめる」に頼まないと選んだか（メモとしてだけ保存する）。
  bool _researchOff = false;

  /// メモに添えるファイル（端末で選んだもの。名前は本体の規則で整えたもの）。ファイルを添えたメモは資料として保存する。
  PickedAttachment? attachment;

  /// 戻した書きかけで選んでいたファイルの名前（ファイルは戻せないため、選び直してもらう）。
  String? _lostAttachment;

  /// 書き直すメモか、戻した書きかけで選んでいた、いまは選べない日付。
  String? _lostDate;

  /// 書きかけで選んでいたプロジェクトが、なくなった。
  bool _lostProject = false;

  /// 書きかけを残さない設定で書いたものを、「反映待ち」で破棄した後に開いたか。
  bool _lostWords = false;

  /// 話ごとに分けて保存している途中の、まだ保存していない残りの話と、保存した件数。
  String? _rest;
  int _splitSaved = 0;

  /// 分けて保存している途中で止まったときの、残りの話の案内。
  String? _info;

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
      research: widget.research?.id,
      aboutItem: widget.about?.draftId,
      refused: widget.refused?.requestId,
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

  /// 初めに入れる本文（下書き・調べた結果から作るとき）。書きかけを戻すのは、本文がこのままのときだけ。
  String get _seedText {
    final research = widget.research;
    if (research != null) return researchMemo(research).text;
    return widget.draft?.text ?? widget.refused?.text ?? '';
  }

  void _initial() {
    final draft = widget.draft, research = widget.research;
    text.text = _seedText;
    kind = 'memo';
    // 続きは、プロジェクトを指定しなければ本体が前のメモのプロジェクトを引き継ぐ（統合を戻したときも前のメモと一緒に動く）。
    project = widget.about?.project ?? draft?.projectId;
    final repo = widget.controller.repository;
    // 統合済みのプロジェクトは統合先にする（統合済みのプロジェクトは選ばせない）。
    if (research?.project ?? widget.refused?.project case final id?
        when repo != null && repo.projects.containsKey(id)) {
      final resolved = repo.resolveProject(id);
      if (repo.projects[resolved]?.merged == false) project = resolved;
    }
    _lostProject = _lostWords = false;
    happenedOn = _lostDate = null;
    reference = research != null && _canReference;
    referenceTitle.text = research != null && reference
        ? clip(
            research.title.replaceAll(RegExp(r'\s+'), ' ').trim(),
            _referenceTitleMax,
          )
        : '';
    attachment = null;
    _lostAttachment = null;
    _researchOff = widget.refused?.noResearch ?? false;
    if (widget.refused case final refused?) {
      if (_canBackdate) {
        validHappenedOn(refused.happenedOn, maxDays: _maxBackdateDays)
            ? happenedOn = refused.happenedOn
            : _lostDate = refused.happenedOn;
      }
      reference = _canReference && refused.reference;
      referenceTitle.text = reference ? refused.referenceTitle ?? '' : '';
      // 添えていたファイルは戻せないので、選び直してもらう。
      _lostAttachment = reference ? refused.fileName : null;
    }
  }

  /// 続きでプロジェクトを指定しないときに引き継ぐ、前のメモのプロジェクトの名前（統合済みなら統合先）。続きでない・指定がなければnull。
  String? get _inheritedTitle {
    final repo = widget.controller.repository,
        id = widget.continues?.metadata['project'];
    if (repo == null || id is! String) return null;
    return repo.projects[repo.resolveProject(id)]?.title;
  }

  /// ほかの書き方（AIと考える・次の一手を足す）への入口。書きかけを端末に残せないときは、書いた後は押せない。
  Widget? _otherWays() {
    final ways = [
      if (widget.onGuided case final open?)
        (key: const Key('open-guided'), label: 'AIと考える', open: open),
      if (widget.onAction case final open?)
        (key: const Key('new-action'), label: '次の一手を足す', open: open),
    ];
    if (ways.isEmpty) return null;
    return ListenableBuilder(
      listenable: text,
      builder: (context, _) {
        final blocked =
            busy || locked || !_keepDrafts && text.text.trim().isNotEmpty;
        return Wrap(
          spacing: 18,
          children: [
            for (final way in ways)
              HubLink(
                way.label,
                key: way.key,
                size: HubLook.of(context).small,
                onPressed: blocked
                    ? null
                    : () => Navigator.pop(context, way.open),
              ),
          ],
        );
      },
    );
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
      // Escは、本文が空（変換中でもない）で添付も選んでいないときだけ「フォームを閉じる」と同じ操作をする。書きかけを誤って捨てないため。
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!busy &&
            !text.value.composing.isValid &&
            text.text.trim().isEmpty &&
            attachment == null) {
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
          title: Text(
            widget.answer != null
                ? '問いに答える'
                : widget.research != null
                ? '調べた結果を資料として保存'
                : widget.continues != null
                ? '続きを書く'
                : widget.about != null
                ? 'この項目についてメモを書く'
                : widget.refused != null
                ? '書き直す'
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
                        ?_otherWays(),
                        ..._noticeFields(context),
                        ..._bodyFields(context),
                        ..._deviceFields(context),
                        KeepInView(
                          active: _told > 0,
                          turn: _told,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: _resultFields(context),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
          // 閉じるボタンと同じ処理のボタンを、同じダイアログの中に並べる（dialog_close_testで確かめる）。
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
