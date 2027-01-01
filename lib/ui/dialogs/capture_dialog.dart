import 'dart:async';
import 'dart:convert' show jsonEncode;

import 'package:flutter/material.dart';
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
import '../guided_form.dart';
import '../hit_text.dart';
import '../hub/action_add.dart' show canAddAction;
import '../hub/next_row.dart' show nextWritten;
import '../hub_image.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/choices.dart';
import '../look/field_name.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/select.dart';
import '../look/tap.dart';
import '../parts.dart' show askToLoseWriting, showForm;
import '../pick_day.dart';
import '../record_view.dart';
import '../save_checks.dart';
import '../shortcuts.dart';
import '../template_view.dart';
import '../undo.dart';
import '../write_end.dart';
import '../write_frame.dart';
import '../write_parts.dart';
import 'action_form.dart';
import 'memo_split_dialog.dart';

part 'capture/attachments.dart';
part 'capture/drafts.dart';
part 'capture/form.dart';
part 'capture/happened.dart';
part 'capture/more.dart';
part 'capture/related.dart';
part 'capture/research_note.dart';
part 'capture/split.dart';
part 'capture/submit.dart';
part 'capture/tags.dart';
part 'capture/templates.dart';
part 'capture/ways.dart';

/// メモを書く面を開き、閉じたら、その結果を返す（書いたものを残らず保存できたかは、[WriteEnd.saved]）。
/// [ways]なら、メモのほかに、やること・AIと考えるへも切り替えられる（「書く」）。
///
/// 保存できたら、面を閉じて、下の画面で知らせる（「取り消す」を付ける。取り消した文は、書きかけに戻る）。
///
/// [project]は、はじめに選んでおくプロジェクト。[openProject]は、いま画面に開いているプロジェクトで、やることに切り替えたときにだけ選んでおく
/// （メモでは、書いたことからAIに選ばせる）。
Future<WriteEnd?> showCapture(
  BuildContext context,
  HubController c, {
  GitDraft? draft,
  InsightAnswerTarget? answer,
  HubRecord? continues,
  ResearchResult? research,
  AboutItemTarget? about,
  RefusedMemo? refused,
  bool rewritten = false,
  String? project,
  String? openProject,
  void Function(String page)? onNavigate,
  bool ways = false,
}) async {
  if (c.composing) return null;
  c.composing = true;
  try {
    return await openWriting(
      context,
      (_) => CaptureDialog(
        controller: c,
        draft: draft,
        answer: answer,
        continues: continues,
        research: research,
        about: about,
        refused: refused,
        rewritten: rewritten,
        project: project,
        openProject: openProject,
        onNavigate: onNavigate,
        ways: ways,
      ),
    );
  } finally {
    c.composing = false;
  }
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
    this.project,
    this.openProject,
    this.onNavigate,
    this.ways = false,
  });
  final HubController controller;

  /// 書き方（メモ・やること・AIと考える）を切り替えられるか。
  final bool ways;

  /// 保存後の案内から画面を開く（人の画面など）。nullなら開く操作を付けない。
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

  /// 初めに選んでおくプロジェクト（プロジェクトの画面から書くとき）。書きかけに選んだものがあれば、そちらを使う。
  final String? project;

  /// いま画面に開いているプロジェクト。やることに切り替えたときにだけ選んでおく。
  final String? openProject;
  @override
  State<CaptureDialog> createState() => _CaptureDialogState();
}

/// メモを書く面の状態。欄ごとの組み立てと操作は`capture/`の`part`ファイルの拡張に置く（setStateは拡張から呼べないので[_update]を
/// 通す）。入力の監視・アプリの状態の監視に渡すメソッド（`_schedulePersist`・`_scheduleRelated`・`_persistNow`）は、
/// 拡張のメソッドを切り取ると毎回別の関数になり外せないため、このクラスに置く。
class _CaptureDialogState extends State<CaptureDialog> {
  /// 拡張から描き直す。
  void _update(VoidCallback fn) => setState(fn);

  /// 下に出す知らせ（保存の結果や、直してほしいこと）を替えて、そこまで送る。押しても何も変わらないように見えると、同じメモをもう一度送らせる。
  void _tell(VoidCallback fn) => _update(() {
    fn();
    _told++;
  });

  /// この面を開いてから、下の知らせを替えた回数。
  int _told = 0;

  final text = TextEditingController();
  String operation = const Uuid().v4();
  String kind = 'memo';
  String? error;

  /// 選んだプロジェクト。書き方を切り替えても、同じものを使う。
  final _place = ValueNotifier<String?>(null);
  String? get project => _place.value;
  set project(String? value) => _place.value = value;

  /// やることには、開いているプロジェクトを選んでおくか（本人が選び直した後は、それを使う）。
  late bool _takesOpen = widget.openProject != null;

  /// いまの書き方と、メモでない書き方の中身（はじめて選んだときに作り、面を閉じるまで持つ）。
  WriteWay way = WriteWay.memo;
  ActionForm? _action;
  GuidedForm? _thinking;

  /// 本人が選んだ出来事の日付（YYYY-MM-DD）。今日のことならnull。
  String? happenedOn;

  /// 資料として保存するか（AIの分類に関係なく、資料に並べる）と、本人が付ける資料の名前。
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

  /// 保存できた分と、そのときに書いてあったもの。話ごとに分けて送ったときは、話ごとに1件。
  final _sent = <({CaptureResult result, WritingDraft draft})>[];

  /// 話ごとに分けて保存している途中の、まだ保存していない残りの話。
  String? _rest;

  /// 分けて保存している途中で止まったときの、残りの話の案内。
  String? _info;

  CaptureResult? result;
  bool busy = false, locked = false;

  /// 「ほか」を開いているか。
  bool _more = false;

  /// はじめから長い文が入っているので、ひと回り小さい文字で出すか（書いている間は変えない）。
  bool _small = false;

  // ---- 書きかけの保持（端末内のみ） ----
  /// 書きかけの鍵と、書いているVault。
  String? _draftKey, _vault;
  bool _ready = false, _keepDrafts = true, _finished = false;

  /// 前の書きかけを読めなかったので、それを消さないように、別に残しているか（[DraftStore.sideKey]）。
  bool _aside = false;

  /// いま書いているものを残す鍵。
  String? get _slot => _aside ? DraftStore.sideKey(_draftKey!) : _draftKey;

  /// 前の書きかけを、いまは読めないか。いま書いているものを、端末のファイルに残せていないか。
  bool _unread = false, _unkept = false;

  /// いま出しているもののほかにも、前の書きかけがあるか。
  bool _another = false;

  /// 保存結果が不明な書きかけで、「同じ操作を確認」を一度でも行ったか。行うまでは書きかけを閉じられない。
  bool _confirmedOnce = false;

  /// 戻した書きかけの日時。戻していなければnull。
  DateTime? _restoredAt;

  /// 戻した書きかけが、保存できたか確かめられないまま閉じたものか。
  bool _leftUnsure = false;

  /// 前に足せずに残した行を、欄に戻したか。
  bool _leftLines = false;

  /// 前に「やること」として送ったが、保存できたか確かめられていない行。
  List<SentLine> _unsureLines = const [];

  /// 前に足せずに残した行のうち、書きかけがほかにあるので、まだ欄に戻していない件数。
  int _heldLines = 0;

  /// 「消して書く」で消した書きかけ（書き始めるまでは戻せる）。
  WritingDraft? _dropped;

  /// 戻した・消した直後の文。書き始めたら（文が変わったら）、上の知らせを引っ込める。
  String? _asLeft;
  Timer? _debounce;
  AppLifecycleListener? _lifecycle;

  DraftStore get _drafts => widget.controller.drafts;

  // ---- 書いている途中の関係ありそうなメモ（端末内の記録だけで探す） ----
  bool _showRelated = true, _relatedOpen = false;
  List<RelatedRecord> _related = const [];
  Timer? _relatedTimer;

  /// 入力が止まってから探す。比べるのは端末に読み込んだ記録だけで、ネットワークにもAIにも送らない。
  void _scheduleRelated() {
    _relatedTimer?.cancel();
    _relatedTimer = Timer(const Duration(milliseconds: 600), _findRelated);
  }

  // ---- ひな形（端末内のみ） ----
  List<MemoTemplate> _templates = defaultTemplates;
  final _textFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _initial();
    _vault = widget.controller.location?.identity;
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
    project = widget.about?.project ?? draft?.projectId ?? widget.project;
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

  void _schedulePersist() {
    if (!_ready) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), _persistNow);
  }

  /// ほかの書き方で、選んだものか、段が変わった。
  void _formChanged() {
    if (!mounted) return;
    setState(() {});
    _schedulePersist();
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
    _action?.dispose();
    _thinking?.dispose();
    _place.dispose();
    text.dispose();
    referenceTitle.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  /// 保存を頼めるか。
  bool get _canSubmit =>
      _ready &&
      !busy &&
      !_finished &&
      !locked &&
      (text.text.trim().isNotEmpty || attachment != null);

  @override
  Widget build(BuildContext context) {
    final held = _held;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _close();
      },
      child: WriteFrame(
        name: widget.ways ? '書く' : _title,
        title: _turns
            ? null
            : _thinks
            ? _thinking!.title
            : _title,
        ways: _turns ? _wayTurns : null,
        body: _ready ? _body(context) : const SizedBox(height: 160),
        aside: !_ready
            ? null
            : _thinks
            ? _thinking!.aside(context)
            : _relatedFold(context),
        tools: [if (_ready) ..._tools(context)],
        onClose: held ? null : _close,
        busy: held,
        primary: _primary(context),
        onBlank: _onBlank,
        onSubmit: _onSubmit,
        onEscape: _onEscape,
      ),
    );
  }
}
