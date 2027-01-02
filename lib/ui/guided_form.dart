import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../app/guided_controller.dart';
import '../core/guided.dart';
import '../core/models.dart';
import '../storage/draft_store.dart' show WritingDraft;
import '../storage/guided_store.dart';
import 'ask_before.dart';
import 'dialogs/guided_settings_dialog.dart';
import 'labels.dart';
import 'look/buttons.dart';
import 'look/choices.dart';
import 'look/field_name.dart';
import 'look/icons.dart';
import 'look/keep_in_view.dart';
import 'look/look.dart';
import 'look/marks.dart';
import 'look/select.dart';
import 'look/tap.dart';
import 'look/text_width.dart';
import 'notice.dart';
import 'parts.dart';
import 'save_checks.dart';
import 'shortcuts.dart';
import 'undo.dart';
import 'write_end.dart';
import 'write_frame.dart';
import 'write_parts.dart';

part 'guided/setup.dart';
part 'guided/question.dart';
part 'guided/summary.dart';

/// 「AIと考える」の書き方。書く欄の一言をきっかけに、AIが1問ずつ聞き、最後のまとめをメモとして保存する。
///
/// 「書く」の面にも、これだけの面（`GuidedPage`）にも入れる。書く欄（[text]）と選んだプロジェクト（[place]）は、入れた面が持つ。
/// 始める前は、書く欄の上と下に[above]と[below]を出す。始めた後（[started]）は、書く欄の代わりに[body]を出す。段ごとの組み立てと操作は、
/// `guided/`の`part`ファイルの拡張に置く。
class GuidedForm extends ChangeNotifier {
  GuidedForm(
    this.hub, {
    required this.text,
    required this.focus,
    required this.place,
    required this.finish,
  }) {
    g.addListener(_sync);
    hub.addListener(_hubChanged);
    summary.addListener(_edited);
    other.addListener(_keepAnswer);
    _lifecycle = AppLifecycleListener(
      onInactive: g.flush,
      onHide: g.flush,
      onPause: g.flush,
    );
    g.load();
  }

  final HubController hub;
  final TextEditingController text;
  final FocusNode focus;

  /// 選んだプロジェクト（nullなら、指定しない）。
  final ValueNotifier<String?> place;

  /// まとめを保存できたので、面を閉じる。
  final void Function(WriteEnd end) finish;

  late final g = GuidedController(hub);
  late final AppLifecycleListener _lifecycle;
  final other = TextEditingController(), summary = TextEditingController();
  final _otherFocus = FocusNode(), _summaryFocus = FocusNode();
  GuidedPurpose purpose = GuidedPurpose.record;

  /// Vaultの資料を送るか。本人がオンにしたときだけ送り（既定はオフ）、送る全文を始める前に開いて見せる。
  bool _include = false;

  /// 送る全文・これまでの答え・問答の記録を、開いて見せているか。
  bool _preview = true, _past = false, _log = false;

  /// 「その他（一言）」を書いているか。
  bool _otherOpen = false;
  final _picked = <String>{};
  GuidedQuestion? _shown;
  GuidedContext? _material;
  String? _materialFor;

  /// 資料を作ったときの読込結果。Vaultを読み込み直したら（追加規則が変わった場合を含む）作り直す。
  Object? _materialRepo;

  /// 書く欄の文を、きっかけとして渡したか。
  bool _taken = false;

  /// 始められなかった訳と、下の知らせを出した回数。
  String? _failure;
  int _told = 0;
  bool _gone = false;

  /// もう始めているか（始めた後は、書く欄を出さない）。
  bool get started => g.ready && g.phase != GuidedPhase.setup;

  /// 書く欄の文を、いまの問答のきっかけにしたか。
  bool get seeded => _taken && started;

  /// [seeded]の文が、問答と一緒に端末か、保存したメモに残っているか（書きかけとしては残さない）。
  bool get taken => seeded && (!g.persistFailed || g.result?.saved == true);

  /// 保存している途中か（閉じられない）。
  bool get saving => g.saving;

  Map<String, HubProject> get _projects => hub.repository?.projects ?? const {};

  /// 始めるときに選んであるプロジェクト。いま選べないものなら、指定しない。
  String? get _project => switch (_projects[place.value]) {
    final project? when !project.merged => project.id,
    _ => null,
  };

  void _set(VoidCallback fn) {
    fn();
    if (!_gone) notifyListeners();
  }

  /// 問いが変わったら、選びかけ・書きかけの答えを、その問いのもの（続きから始めた・前の問いへ戻ったとき）に替え、新しいまとめを入力欄へ
  /// 入れる。
  void _sync() {
    if (_gone) return;
    final q = g.active?.current;
    if (!identical(q, _shown)) {
      final draft = g.active?.draft;
      _shown = q;
      _picked
        ..clear()
        ..addAll([
          for (final option in q?.options ?? const <GuidedOption>[])
            if (draft?.selected.contains(option.label) ?? false) option.label,
        ]);
      other.text = draft?.freeText ?? '';
      _otherOpen = draft?.freeText != null;
      if (_otherOpen && onDesktop) _otherFocus.requestFocus();
    }
    final words = g.active?.summary;
    if (words != null && words != summary.text) summary.text = words;
    notifyListeners();
  }

  void _edited() => g.editSummary(summary.text);

  /// いまの問いに答えかけていることを、端末に残す。書いた文があれば、選んだものより先にする。
  void _keepAnswer() => g.draftAnswer(
    other.text.trim().isNotEmpty
        ? GuidedAnswer.free(other.text)
        : _picked.isNotEmpty
        ? GuidedAnswer.selected([..._picked])
        : null,
  );

  /// Vaultを読み込み直したら、表示する資料を作り直す（送るのは表示したもの）。
  void _hubChanged() {
    if (!_gone && !identical(hub.repository, _materialRepo)) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _lifecycle.dispose();
    hub.removeListener(_hubChanged);
    g.removeListener(_sync);
    g.dispose();
    other.dispose();
    summary.dispose();
    _otherFocus.dispose();
    _summaryFocus.dispose();
    super.dispose();
  }

  Future<bool> _confirm(
    BuildContext context,
    String title,
    String body,
    String action,
  ) => askBefore(context, title, body, action, name: 'guided-confirm-action');

  // ---- 面に渡すもの ----

  /// 面の題。
  String get title => 'AIと考える';

  /// 書く欄の案内。
  String get hint => 'いま考えたいことを、ひとことで';

  /// 書く欄の上に出す知らせ（鍵がない・前回の問答がある、など）。
  List<Widget> above(BuildContext context) =>
      g.ready ? _setupNotes(context) : const [];

  /// 書く欄の下に出すもの（送り先・目的・一緒に送る資料）。
  Widget below(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WriteCount(text, max: guidedSeedChars, over: '短くしてください。'),
      if (g.ready) ..._setup(context) else _reading(context),
    ],
  );

  /// 始めた後の中身。
  Widget body(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (g.persistFailed)
        const WriteNote.boxed(
          '途中の状態をこの端末に残せませんでした。閉じると、続きから始められないことがあります。',
          key: Key('guided-not-kept'),
          late: true,
          top: 0,
        ),
      if (!g.busy && g.error != null && g.updatedMaterial != null)
        _checkMaterial(context, g.updatedMaterial!),
      ...g.phase == GuidedPhase.summary
          ? _summary(context)
          : _question(context),
    ],
  );

  /// 始めた後の中身の下に、送らずに残しておくもの（これまでの答え・メモの最後に付く問答の記録）。
  Widget? aside(BuildContext context) => switch (g.phase) {
    GuidedPhase.setup => null,
    GuidedPhase.question => _steps(context),
    GuidedPhase.summary => _logFold(context),
  };

  /// 下の帯の、プロジェクトの欄と「AIの設定」。
  List<WriteTool> tools(BuildContext context) => [
    if (g.phase != GuidedPhase.question)
      (width: null, build: (expand) => _projectSelect(expand)),
    (
      width: math.max(
        HubLook.of(context).touch ? 48 : 0,
        textWidth(context, 'AIの設定', HubLook.of(context).bodyStyle),
      ),
      build: (_) => HubLink(
        'AIの設定',
        key: const Key('guided-settings'),
        onPressed: g.ready ? () => showGuidedSettings(context, g) : null,
      ),
    ),
  ];

  Widget _projectSelect(bool expand) {
    final session = g.phase == GuidedPhase.summary ? g.active : null,
        id = session == null ? _project : session.project,
        fixed =
            !g.ready ||
            g.saving ||
            g.locked ||
            (session != null && session.summary == null);
    return HubSelect<String>(
      key: const Key('guided-project'),
      label: 'プロジェクト',
      icon: HubIcons.project,
      expand: expand,
      value: id ?? '',
      options: [
        (value: '', label: 'AIが選ぶ', key: null),
        // 統合済みのプロジェクトは選ばせない（統合先を選ぶ）。
        for (final p in _projects.values)
          if (!p.merged || p.id == id) (value: p.id, label: p.title, key: null),
        if (id != null && !_projects.containsKey(id))
          (value: id, label: '見つからないプロジェクト（$id）', key: null),
      ],
      onChanged: fixed
          ? null
          : (next) {
              final to = next.isEmpty ? null : next;
              if (session != null) return g.setProject(to);
              _set(() => place.value = to);
              if (onDesktop) focus.requestFocus();
            },
    );
  }

  /// 主なボタン。押すものが別にあるとき（1つだけ選ぶ問い・AIを待つ間）は、出さない。
  Widget? primary(BuildContext context) {
    Widget button(String key, String label, VoidCallback? onPressed) =>
        FilledButton(key: Key(key), onPressed: onPressed, child: Text(label));
    if (!g.ready || g.phase == GuidedPhase.setup) {
      return ListenableBuilder(
        listenable: text,
        builder: (context, _) => button(
          'guided-start',
          '始める',
          _canStart ? () => submit(context) : null,
        ),
      );
    }
    if (g.busy) return null;
    final s = g.active, q = s?.current;
    if (g.phase == GuidedPhase.summary) {
      return s?.summary == null
          ? button('guided-retry-summary', 'もう一度', g.summarize)
          : g.locked
          ? button('guided-confirm', '同じ操作を確認', g.saving ? null : _confirmSame)
          : button(
              'guided-save',
              '保存',
              g.saving || g.bodyProblem != null ? null : () => submit(context),
            );
    }
    if (q == null) return button('guided-retry', 'もう一度', g.ask);
    if (_otherOpen) {
      return ListenableBuilder(
        listenable: other,
        builder: (context, _) => button(
          'guided-other-send',
          'この答えで進む',
          other.text.trim().isEmpty ? null : _sendOther,
        ),
      );
    }
    return q.multiSelect
        ? button('guided-next', '次へ', _picked.isEmpty ? null : _sendPicked)
        : null;
  }

  /// 主なボタンと同じ操作をする（⌘Return）。
  void submit(BuildContext context) {
    if (!g.ready || g.busy || g.saving) return;
    switch (g.phase) {
      case GuidedPhase.setup:
        _start(context);
      case GuidedPhase.question:
        if (g.active?.current?.multiSelect != true && !_otherOpen) return;
        _otherOpen ? _sendOther() : _sendPicked();
      case GuidedPhase.summary:
        if (!g.locked) _save(context);
    }
  }

  /// 始めた後にEscを押したとき。一言を書いていれば選択肢へ戻し、閉じてよければtrue（まとめを直している間と、AIを待つ間は閉じない）。
  bool escape() {
    if (g.busy || g.saving || g.phase != GuidedPhase.question) return false;
    if (!_otherOpen) return true;
    if (!other.value.composing.isValid && other.text.trim().isEmpty) {
      _set(() => _otherOpen = false);
    }
    return false;
  }

  /// 始めた後に閉じるときの結果。問答は、この端末に残っている。
  WriteEnd? left() =>
      !started || g.active == null || g.locked || g.persistFailed
      ? null
      : WriteEnd(
          tell: (at) => notice(at, '問答は、残してあります。「AIと考える」を開くと、続きから答えられます。'),
        );

  Widget _reading(BuildContext context) => const Padding(
    padding: EdgeInsets.symmetric(vertical: 24),
    child: Center(
      child: SizedBox.square(
        dimension: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );

  /// AIを待つ間の1行と、取りやめる操作。
  Widget _working(BuildContext context, String words) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Row(
      children: [
        SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: HubLook.of(context).acc,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            liveRegion: true,
            child: Text(
              words,
              key: const Key('guided-working'),
              style: HubLook.of(context).bodyStyle,
            ),
          ),
        ),
        const SizedBox(width: 12),
        HubLink('中止', key: const Key('guided-cancel'), onPressed: g.cancel),
      ],
    ),
  );

  Widget _checkMaterial(BuildContext context, GuidedContext material) =>
      HubLink(
        '新しい資料を確認',
        key: const Key('guided-check-material'),
        onPressed: () async {
          if (await _confirm(
                context,
                'これまでの問答と一緒に送りますか？',
                material.text,
                'この資料で続ける',
              ) &&
              !_gone) {
            await g.useUpdatedMaterial(material);
          }
        },
      );

  /// AIを呼べなかった・保存できなかった訳。
  Widget _error(String words) => KeepInView(
    turn: _told,
    child: WriteNote.boxed(words, key: const Key('guided-error'), late: true),
  );

  /// 問答をやめて、始める前へ戻る。書く欄の文は、手元に残っている。
  Future<void> _discard(BuildContext context) async {
    if (!await _confirm(
      context,
      '問答を破棄しますか？',
      g.locked
          ? '保存結果がまだ分かりません。保存済みの可能性があるため、同じ内容を保存し直さないでください。保存されたかは「反映待ち」で確かめられます。回答とまとめはこの端末から消えます。'
          : '回答とまとめはこの端末から消えます。Vaultには何も書いていません。',
      '破棄する',
    )) {
      return;
    }
    if (_gone) return;
    await g.discard();
    if (!_gone && !started) _set(() => _taken = false);
  }
}

/// 保存を取り消した問答[session]を、続けられるように戻す（[Undone]の中身。文をどうしたかを返す）。
///
/// ほかの問答を始めているときと、書く画面を開いているときは、まとめをメモの書きかけ[key]へ戻す。
Future<String> putBackThinking(
  HubController c,
  GuidedSession session, {
  required String? key,
}) async {
  final back = GuidedSession.fromJson(session.toJson()..remove('operation'));
  if (back != null && !c.composing) {
    final store = GuidedStore(c.access),
        state = await store.read(c.guidedServices.clock());
    if (state.session == null && !c.composing) {
      state.session = back;
      if (await store.write(state)) return '問答は、「AIと考える」を開くと残っています。';
    }
  }
  return putBackWriting(
    c,
    vault: session.vault,
    key: key,
    draft: WritingDraft(
      text: guidedBody(session.summary ?? '', session),
      project: session.project,
      updatedAt: DateTime.now(),
    ),
  );
}
