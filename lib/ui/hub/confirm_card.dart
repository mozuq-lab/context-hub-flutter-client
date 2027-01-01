import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/decision_checks.dart' show addMonthsClamped;
import '../../core/models.dart';
import '../../core/next_list.dart' show nextItemId;
import '../../core/parser.dart' show clip, sourceExcerpt;
import '../../core/repository.dart';
import '../../storage/capture_service.dart'
    show CaptureResult, CaptureServiceCapture, WithdrawUnsureError;
import '../dialogs/capture_dialog.dart' show showCapture;
import '../dialogs/concern_dialog.dart';
import '../dialogs/revisit_dialog.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/field_name.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/tap.dart';
import '../notice.dart';
import '../save_checks.dart';
import '../undo.dart';
import '../withdraw.dart';
import 'concern_section.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_actions.dart';
import 'resume_section.dart';
import 'session.dart';
import 'someday_page.dart';
import 'unassigned_section.dart';
import 'wait_reply_section.dart';

/// 答えのボタン。[main]は主な答え（藍で塗る）。
typedef ConfirmButton = ({
  String name,
  String label,
  bool main,
  VoidCallback? onPressed,
});

/// カードに出すもの。
class _Ask {
  const _Ask({
    required this.kind,
    required this.title,
    this.detail,
    this.mark = DiamondState.own,
    this.sources = const [],
    this.body = const [],
    this.answers = const [],
    this.field,
    this.links = const [],
  });

  /// 種類（題の上の小さな文字）・題・説明。
  final String kind, title;
  final String? detail;
  final DiamondState mark;

  /// 根拠のメモ。印から線でつなぐ。
  final List<Widget> sources;

  /// 説明の下に添えるもの（書き換えた行・休んだときのひとことなど）。
  final List<Widget> body;
  final List<ConfirmButton> answers;

  /// 自分の言葉で答える欄。
  final Widget? field;

  /// 答えのほかの操作（関係する画面を開く・答えなくてよいとする）。「あとで」の前に並べる。
  final List<Widget> links;
}

/// 「確認」の、1件ずつ答えるカードと、答え方。「今日」の「ひとつだけ確認」にも同じカードを出す。
///
/// 答えは1回押せば送る。送れたら印を藍に変えて少し見せてから、次のカードに替える。Mac miniが受け取るまでは、
/// 画面下の「取り消す」と「今回の答え」から取り消せる。
extension HubConfirmCard on HubViewState {
  /// 答えて送れたことを見せておく時間。
  static const sentShown = Duration(milliseconds: 460);

  /// 答えを1件送り、送れたら「今回の答え」に残す。送れたかを返す。順番に送る列（[HubViewState.nextInTurn]）の中で呼ぶ
  /// （1件も送れなかった理由は、そこで知らせる）。
  ///
  /// [send]は、答えを送る操作（途中でやめることもある）。送れたことは、trueが返るか、その間に依頼を保存したことで分かる。文字を返すと、
  /// [said]の代わりに残す（聞いた画面で選んだことで、答えの言葉が変わるとき）。メモを書く画面で答えたときは、[MemoSent]を返す。
  /// 複数の依頼を送る答えが途中で失敗しても、保存できた分は「今回の答え」から取り消せる。[undone]は、取り消せた後に行うこと。
  Future<bool> sendAnswer(
    String said,
    String about,
    Future<Object?> Function() send, {
    Undone? undone,
  }) async {
    final vault = c.location?.identity,
        session = confirming,
        saved = <CaptureResult>[];
    Object? done;
    try {
      done = await c.collectSaved(saved, send);
    } catch (e) {
      if (saved.isEmpty) rethrow;
      tellFailure(e, partly: '一部だけ送りました。');
    }
    final memo = done is MemoSent ? done : null;
    if (memo != null) {
      saved
        ..clear()
        ..addAll([?memo.memo]);
    }
    final words = done is AnswerSent ? done : null;
    if (done != true && words == null && saved.isEmpty) return false;
    session.answers.insert(
      0,
      ConfirmAnswer(
        done is String ? done : words?.said ?? said,
        about,
        [for (final r in saved) r.requestId],
        sizes: requestSizes(c),
        undone: words?.undone ?? memo?.undone ?? undone,
      ),
    );
    return c.location?.identity == vault;
  }

  /// 残っているやることの行き先と、また始めるかを考える日（終わりにするときは、締めのひとこと）を聞いてから、[status]にする。
  /// 「今回の答え」に残す言葉を返す。
  Future<String?> restOrFinish(HubProject project, String status) async =>
      switch (await changeStatus(project, initial: status)) {
        null => null,
        '' => '残っているものの一部を片付けた',
        'done' => '終わりにした',
        _ => '休みにした',
      };

  /// 依頼を1件送り、[said]と案内する（「取り消す」を付ける）。保存できたかを返す。
  Future<bool> _request(
    Future<CaptureResult> Function() send,
    String said, {
    Undone? undone,
  }) async {
    final result = await send();
    told.show((at) => requestNotice(at, c, result, said, undone: undone));
    return result.saved;
  }

  /// カードに答える。[said]は「今回の答え」に残す言葉、[about]は何についての答えか。
  Future<void> _answer(
    ConfirmCard card,
    String said,
    String about,
    Future<Object?> Function() send, {
    required bool today,
    Undone? undone,
  }) async {
    if (confirmHeld != null || nextShifting) return;
    final session = confirming,
        keyboard = confirmBox.hasFocus,
        still = MediaQuery.disableAnimationsOf(context);
    refresh(() {
      confirmHeld = card;
      confirmSent = false;
    });
    final sent =
        await nextInTurn(
          () => sendAnswer(said, about, send, undone: undone),
          about: about,
        ) ??
        false;
    if (sent) {
      session.later.remove(card.id);
      if (today) {
        session
          ..askedOn = hubToday()
          ..askedLater = false
          ..askedSent = session.answers.first.requests;
      }
    }
    if (!mounted) return;
    if (sent) {
      refresh(() {
        confirmChoosing = null;
        confirmSent = true;
        // 欄ごとカードが消えるので、止まったことを忘れる（同じ質問が戻ってきたときに、先頭へ出し続けない）。
        confirmWriting = null;
      });
    }
    releaseConfirm(sent && !still ? sentShown : Duration.zero, focus: keyboard);
  }

  /// 「あとで」。列のうしろへ回す（この端末でアプリを開いている間だけ覚える）。
  void _later(ConfirmCard card, {required bool today}) {
    if (confirmHeld != null || nextShifting) return;
    final session = confirming,
        first = session.later.isEmpty,
        keyboard = confirmBox.hasFocus;
    confirmChoosing = confirmWriting = null;
    session.later
      ..remove(card.id)
      ..add(card.id);
    if (today) {
      session
        ..askedOn = hubToday()
        ..askedLater = true
        ..askedSent = const [];
    }
    releaseConfirm(Duration.zero, focus: keyboard);
    // 続けてうしろへ回す間は出し直さない（狭い画面では、案内が一覧への入口に重なる）。
    if (today || first) notice(context, 'あとで、もう一度出します。');
  }

  /// 同じカードの中で、答えを入れ替える（[id]のカードで、いつもう一度聞くかを選ばせる。nullなら元の答えへ戻す）。
  /// 続けて押した2回目が、替わって出た別の答えに当たらないよう、少しの間は受けない。
  void _choose(String? id) {
    if (confirmHeld != null || !takePress()) return;
    final keyboard = confirmBox.hasFocus;
    refresh(() => confirmChoosing = id);
    if (keyboard) focusAnswer();
  }

  // ---- 見た目 ----

  /// 枠の付いたカード。[today]は、「今日」の「ひとつだけ確認」に出すとき。
  Widget confirmCard(ConfirmCard card, {bool today = false}) {
    final look = HubLook.of(context), ask = _askOf(card, today: today);
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '確認のカード',
      child: DecoratedBox(
        key: const Key('confirm-card'),
        decoration: BoxDecoration(
          color: look.card,
          borderRadius: BorderRadius.circular(look.r2),
          border: Border.all(color: look.line2),
          boxShadow: [
            BoxShadow(
              color: HubLook.shade.withValues(alpha: .05),
              blurRadius: 2,
              offset: const Offset(0, 1),
            ),
            BoxShadow(
              color: HubLook.shade.withValues(alpha: .22),
              blurRadius: 32,
              spreadRadius: -18,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        // 押したときの印（波紋）を、カードの地の上に描く。
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: look.touch
                ? const EdgeInsets.fromLTRB(16, 14, 16, 12)
                : today
                ? const EdgeInsets.fromLTRB(20, 16, 24, 20)
                : const EdgeInsets.fromLTRB(22, 18, 26, 22),
            child: _box(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _question(card, ask, look),
                  SizedBox(height: look.touch ? 14 : 16),
                  if (look.touch)
                    _phoneAnswers(card, ask, look, today: today, inline: true)
                  else
                    Padding(
                      padding: const EdgeInsets.only(left: 32),
                      child: _wideAnswers(card, ask, look, today: today),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// カードの中身の入れ物。Tabでは1回だけ止まり、中のどこかに止まっているかを[confirmBox]で見る。
  Widget _box(Widget child, {Key? key}) => FocusBlock(
    key: key,
    child: Focus(focusNode: confirmBox, includeSemantics: false, child: child),
  );

  /// 狭い画面の「確認」で、画面いっぱいに出す1件。問いをまん中に、答えを親指の届く下に置く。[notices]は、いちばん上に出す知らせ。
  /// 縦に長い画面では、問いと答えが離れすぎないよう、上から760までに収める。
  Widget confirmPage(ConfirmCard card, List<Widget> notices) {
    final look = HubLook.of(context), ask = _askOf(card, today: false);
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.min(box.minHeight, 760)),
          child: _box(
            key: const Key('confirm-card'),
            Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [const SizedBox(height: 8), ...notices],
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: _question(card, ask, look, size: 24),
                ),
                _phoneAnswers(card, ask, look, today: false, inline: false),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 種類・題・説明と、根拠のメモ。
  Widget _question(ConfirmCard card, _Ask ask, HubLook look, {double? size}) {
    final sent = confirmSent && confirmHeld?.id == card.id,
        title = look.sectionStyle(size ?? look.title);
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // カードが替わったら、次の問いを読み上げる。
        Semantics(
          header: true,
          liveRegion: true,
          child: PhraseText(
            ask.title,
            key: const Key('confirm-title'),
            style: title,
          ),
        ),
        if (ask.detail case final detail?) ...[
          SizedBox(height: size == null ? 6 : 10),
          PhraseText(
            detail,
            key: const Key('confirm-detail'),
            style: look.bodyStyle.copyWith(color: look.sub),
          ),
        ],
        ...ask.body,
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 32),
          child: Text(
            ask.kind,
            key: const Key('confirm-kind'),
            style: look.noteStyle,
          ),
        ),
        SourceThread(
          mark: DiamondMark(sent ? DiamondState.sent : ask.mark),
          markHeight:
              MediaQuery.textScalerOf(context).scale(title.fontSize!) *
              title.height!,
          head: head,
          sources: ask.sources,
        ),
      ],
    );
  }

  /// 答えのボタン。[first]は、キーボードで答えた後に止まるところ。
  Widget _button(
    ConfirmButton answer,
    HubLook look, {
    required bool first,
    bool tall = false,
  }) {
    final child = Text(answer.label, textAlign: TextAlign.center),
        key = Key('confirm-${answer.name}'),
        focus = first ? confirmFocus : null,
        style = tall
            ? const ButtonStyle(
                minimumSize: WidgetStatePropertyAll(Size(48, 50)),
              )
            : null;
    return answer.main
        ? FilledButton(
            key: key,
            focusNode: focus,
            style: style,
            onPressed: answer.onPressed,
            child: child,
          )
        : OutlinedButton(
            key: key,
            focusNode: focus,
            style: style,
            onPressed: answer.onPressed,
            child: child,
          );
  }

  /// 「あとで」。答えのないカード（バックアップなど）では、キーボードで答えた後にここへ止まる。
  Widget _laterLink(ConfirmCard card, _Ask ask, {required bool today}) =>
      HubLink(
        'あとで',
        key: const Key('confirm-later'),
        semanticLabel: 'あとで（この件を、うしろへ回す）',
        focusNode: ask.answers.isEmpty && ask.field == null
            ? confirmFocus
            : null,
        onPressed: () => _later(card, today: today),
      );

  /// 答えを送っている間は、押しても受けない（送れるまでは薄くしない。すぐ終わるため）。
  Widget _heldOff(ConfirmCard card, Widget child) => IgnorePointer(
    ignoring: confirmHeld != null,
    child: AnimatedOpacity(
      duration: const Duration(milliseconds: 120),
      opacity: confirmSent && confirmHeld?.id == card.id ? .45 : 1,
      child: child,
    ),
  );

  /// 広い画面の答え。ボタンは左から、「あとで」は右端に置く。
  Widget _wideAnswers(
    ConfirmCard card,
    _Ask ask,
    HubLook look, {
    required bool today,
  }) {
    final links = Wrap(
      spacing: 18,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.end,
      children: [
        ...ask.links,
        _laterLink(card, ask, today: today),
      ],
    );
    return _heldOff(
      card,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PressOnce(
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (i, a) in ask.answers.indexed)
                        _button(a, look, first: i == 0),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                links,
              ],
            ),
          ),
          if (ask.field case final field?) ...[
            const SizedBox(height: 10),
            field,
          ],
        ],
      ),
    );
  }

  /// 指で押す画面の答え。幅いっぱいのボタンを、短いものは2つずつ並べる。[inline]は、枠の付いたカードの中か。
  Widget _phoneAnswers(
    ConfirmCard card,
    _Ask ask,
    HubLook look, {
    required bool today,
    required bool inline,
  }) {
    final later = _laterLink(card, ask, today: today),
        large = MediaQuery.textScalerOf(context).scale(10) / 10 > 1.3,
            // 2つ並べて、文字が折り返さない長さか。
            short =
            !large && ask.answers.every((a) => a.label.length <= 9),
        cells = [
          for (final (i, a) in ask.answers.indexed)
            _button(a, look, first: i == 0, tall: !inline),
        ];
    Widget line(List<Widget> cells) => Row(
      children: [
        for (final (i, cell) in cells.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: cell),
        ],
      ],
    );
    final rows = <Widget>[];
    // 「あとで」をボタンの並びの空いたところに入れるか（カードの高さを抑える）。
    var placed = false;
    if (!short) {
      rows.addAll([
        for (final cell in cells) line([cell]),
      ]);
    } else if (inline &&
        ask.links.isEmpty &&
        cells.length == 2 &&
        ask.answers.every((a) => a.label.length <= 4)) {
      rows.add(line([...cells, Center(child: later)]));
      placed = true;
    } else {
      final alone = cells.length.isOdd && !inline ? 1 : 0;
      if (alone == 1) rows.add(line([cells.first]));
      for (var i = alone; i < cells.length; i += 2) {
        if (i + 1 < cells.length) {
          rows.add(line([cells[i], cells[i + 1]]));
        } else if (ask.links.isEmpty) {
          rows.add(line([cells[i], Center(child: later)]));
          placed = true;
        } else {
          rows.add(line([cells[i]]));
        }
      }
    }
    final field = ask.field;
    return _heldOff(
      card,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (field != null && !inline) ...[field, const SizedBox(height: 8)],
          for (final (i, row) in rows.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
              child: PressOnce(child: row),
            ),
          if (field != null && inline) ...[const SizedBox(height: 8), field],
          if (!placed || ask.links.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: inline ? 0 : 8),
              child: PressOnce(
                child: Center(
                  child: Wrap(
                    spacing: 24,
                    alignment: WrapAlignment.center,
                    children: [...ask.links, if (!placed) later],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ---- 種類ごとの中身 ----

  _Ask _askOf(ConfirmCard card, {required bool today}) => switch (card) {
    RefusedCard() => _refused(card, today),
    UnreadCard() => _unread(card, today),
    BackupCard() => _backup(card),
    ConflictCard() => _conflict(card, today),
    QuestionCard() => _asked(card, today),
    ReplyCard() => _reply(card, today),
    WaitCheckCard() => _waitCheck(card, today),
    ResumeCard() => _resume(card, today),
    RevisitCard() => _revisit(card, today),
    ConcernCard() => _concern(card, today),
  };

  /// 答えのボタンを作る。
  ConfirmButton _to(
    ConfirmCard card,
    String name,
    String label,
    String about,
    Future<Object?> Function() send, {
    required bool today,
    bool main = false,
    String? said,
    Undone? undone,
  }) => (
    name: name,
    label: label,
    main: main,
    onPressed: c.captureWarning != null
        ? null
        : () => _answer(
            card,
            said ?? label,
            about,
            send,
            today: today,
            undone: undone,
          ),
  );

  _Ask _refused(RefusedCard card, bool today) {
    final look = HubLook.of(context), status = card.status;
    final (:text, :kind) = intakeParts(status);
    final memo = repo.refusedMemo(status),
        words = repo.sentWords(status),
        about = clip(text, 60);
    return _Ask(
      kind: [status.retrying ? '途中で止まっています' : '失敗', ?kind].join('・'),
      mark: DiamondState.late,
      title: status.retrying
          ? '「$about」は、まだ受け付けられていません。'
          : '「$about」は、受け付けられませんでした。',
      detail: status.detail.isEmpty
          ? 'Mac miniが、この依頼を読めませんでした。必要なら、もう一度操作してください。'
          : status.detail,
      body: [
        // 題に入り切らない文は、全部を読んで写せるように出す（片付けると消える）。
        if (words.isNotEmpty && words != about)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: SelectableText(
              words,
              key: const Key('confirm-refused-text'),
              style: look.ownStyle(look.row),
            ),
          ),
      ],
      // 途中で止まっている依頼は、Mac miniがもう一度試す。ここで書き直すと、同じ依頼が2件になる。
      answers: [
        if (memo != null && !status.retrying)
          _to(
            card,
            'rewrite',
            '書き直す',
            about,
            () => _rewrite(status),
            today: today,
            main: true,
            said: '書き直して送った',
          ),
        if (!status.retrying)
          _to(
            card,
            'clear',
            '片付ける',
            about,
            () => _clear(status),
            today: today,
            main: memo == null,
          ),
      ],
    );
  }

  static const MemoSent _unsent = (memo: null, undone: null);
  static const _rewriteLater = 'Vaultを読み直せていないので、前の依頼は、読み直せたときに片付けます。',
      _rewriteUnsure = '書き直して送った依頼を、保存できたかまだ確かめられません。「反映待ち」で確かめてください。';

  /// 受け付けられなかった依頼[status]が、いまの一覧からなくなったか。
  bool _gone(IntakeStatus status) =>
      c.repository?.intake.any((s) => s.id == status.id) == false;

  /// 書き直した方を送ってある、前の依頼[status]を片付ける。片付けられなければ、そう伝える文を返す。
  Future<String?> _retire(IntakeStatus status) async {
    try {
      // 秘密情報を消すための書き直しもあるので、取り消した依頼の一覧に、前の文を残さない。
      await c.withdrawRequest(status.id, title: '書き直す前のメモ');
    } catch (e) {
      // 片付いた後の読み直しだけに失敗していたときは、いま読み直して、もうないと分かる。
      if (!_gone(status)) {
        final how = e is WithdrawUnsureError
            ? '片付けられたか、まだ確かめられません'
            : '片付けられませんでした';
        return '前の依頼を$how。${HubController.message(e)}';
      }
    }
    return null;
  }

  /// 受け付けられなかったメモを書き直す。書き直した方を保存できたら、前の依頼は、保存した後の読み直しで片付く（その前にアプリが
  /// 終わっても、次に開いたときに片付く）。もう書き直してあるなら、同じメモを2度送らないよう、書かせずにそのようすを示す。
  ///
  /// 前の依頼に添えたファイルは、片付けると一緒に消える。選び直さずに送ったときは、前の依頼を残す。
  Future<MemoSent> _rewrite(IntakeStatus status) async {
    final before = await c.rewriteOf(status.id);
    switch (before) {
      case (:final operationId, state: RewriteState.sent, drafted: _):
        return await _alreadySent(status, operationId);
      case (operationId: _, state: RewriteState.withdrawing, drafted: _):
        told.say('書き直して送った依頼の取り消しが、まだ終わっていません。「反映待ち」で、もう一度取り消してください。');
        return _unsent;
      case (operationId: _, state: RewriteState.unsure, drafted: false):
        told.say(_rewriteUnsure);
        return _unsent;
      case _:
    }
    if (c.error != null && !c.loading) await c.reload();
    if (c.loading || c.error != null) {
      told.say('Vaultを読み直せていないので、いまは書き直せません。読み直してから、もう一度押してください。');
      return _unsent;
    }
    // カードを出したまま日をまたいでも、書いた日を取り違えないよう、押したときに読む。
    final memo = c.repository?.refusedMemo(status);
    // 片付けた直後の読み直しに失敗すると、カードは古い一覧のまま残る。書き直させると、同じメモを2度送る。
    final cleared = memo != null && await c.requestGone(status.id);
    if (memo == null || cleared) {
      told.say('この依頼は、もう片付いています。');
      if (cleared) await c.reload();
      return _unsent;
    }
    if (!mounted) return _unsent;
    final end = await showCapture(
      context,
      c,
      refused: memo,
      rewritten: before?.state == RewriteState.left,
      onNavigate: widget.onNavigate,
    );
    if (end?.saved == null) return _unsent;
    final sent = (memo: end!.saved, undone: end.undone);
    await c.whenIdle();
    if (_gone(status)) return sent;
    if (memo.fileName case final file?
        when (await c.rewriteOf(status.id))?.state == RewriteState.left) {
      told.say(
        '書き直したメモを保存しました。添えていたファイル（${clip(file, 40)}）を選び直していないので、前の依頼は残しています。要らなければ「確認」の「片付ける」で消せます。',
      );
    } else if (c.error != null) {
      told.say('書き直したメモを保存しました。$_rewriteLater');
    } else if (await _retire(status) case final left?) {
      told.say('書き直したメモを保存しました。$left');
    }
    return sent;
  }

  /// 前の依頼[status]を、もう書き直して[operation]で送ってある。前の依頼を片付けて、そう示す。
  Future<MemoSent> _alreadySent(IntakeStatus status, String operation) async {
    String? left;
    if (c.loading || c.error != null) {
      left = _rewriteLater;
    } else {
      if (!c.rewriteArrived(operation)) {
        // 一覧にないだけでは、届いていないとは限らない。送った依頼のファイルを確かめる。
        CaptureResult? sent;
        try {
          sent = await c.confirm(operation);
        } catch (_) {
          // 確かめられなければ、前の依頼を残す。
        }
        if (sent?.missing ?? false) {
          told.say(_rewriteUnsure);
          return _unsent;
        }
        if (sent?.saved != true) {
          left = '送った方が、いまの一覧に見当たらないので、前の依頼は残しています。';
        }
      }
      if (left == null && !_gone(status)) left = await _retire(status);
    }
    told.say('このメモは、もう書き直して送ってあります。${left ?? '前の依頼を片付けました。'}');
    final sent = CaptureServiceCapture.requestOf(operation);
    // 「今回の答え」に、同じ答えを重ねない。
    final listed = confirming.answers.any((a) => a.requests.contains(sent));
    return (
      memo: left == null && !listed
          ? CaptureResult(operation, sent, 'saved')
          : null,
      undone: null,
    );
  }

  /// 受け付けられなかった依頼を片付ける。
  Future<bool> _clear(IntakeStatus status) => withdrawOne(context, c, status);

  _Ask _unread(UnreadCard card, bool today) {
    final memo = card.memo,
        id = memo.sourceId,
        attempts = repo.failedAttemptsFor(id) ?? 1;
    final canSkip =
        repo.intakeFeatures.organizeSkip && repo.organizeSkippable(id);
    return _Ask(
      kind: 'AIが読めなかったメモ',
      mark: DiamondState.late,
      title: attempts > 1
          ? 'このメモを、AIが$attempts回続けて読めませんでした。'
          : 'このメモを、AIが読めませんでした。',
      detail: canSkip
          ? '自動読み取りから外しても、メモは残り、「AIに聞く」や「今週の気づき」には引き続き使われます。'
          : 'メモはそのまま残っています。やることの候補には、まだ入っていません。',
      sources: [
        if (nextSource(id) case final source?)
          sourceView(source, key: const Key('confirm-source')),
      ],
      answers: [
        if (repo.intakeFeatures.organizeRetry)
          _to(
            card,
            'retry',
            'もう一度読んでもらう',
            clip(memo.title, 60),
            () => _request(
              () => c.requestOrganizeRetry(id),
              '次に動いたときに、もう一度読みます。',
            ),
            today: today,
            main: true,
          ),
        if (canSkip)
          _to(
            card,
            'skip',
            '自動読み取りから外す',
            clip(memo.title, 60),
            () => _request(
              () => c.requestOrganizeSkip(id, skip: true),
              '自動読み取りから外すよう頼みました。「AIに聞く」や「今週の気づき」には引き続き使われます。',
            ),
            today: today,
          ),
      ],
    );
  }

  _Ask _backup(BackupCard card) {
    final look = HubLook.of(context);
    return _Ask(
      kind: 'バックアップ',
      mark: DiamondState.late,
      title: card.warnings.first,
      detail: 'Mac miniで確かめてください。直ると、ここから消えます。',
      body: [
        for (final more in card.warnings.skip(1))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PhraseText(more, style: look.bodyStyle),
          ),
      ],
    );
  }

  _Ask _conflict(ConflictCard card, bool today) {
    final look = HubLook.of(context),
        project = card.project,
        lines = card.conflict.manualLines,
        at = project.generatedAt,
        days = at == null ? 0 : daysAgo(at, hubNow());
    return _Ask(
      kind: 'まとめの更新が止まっています',
      mark: DiamondState.late,
      title: days > 0
          ? '「${project.title}」のまとめが、$days日前から新しくなっていません。'
          : '「${project.title}」のまとめの更新が、止まっています。',
      detail: lines.isEmpty
          ? '手で書き換えたところがあるので、上書きしないように止めています。戻すと、最新のメモから作り直します。'
          : '手で書き換えた行があるので、上書きしないように止めています。戻すと、書き換えた${lines.length}行をこのプロジェクトのメモに残してから、最新のメモで作り直します。',
      body: [
        if (lines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: SelectableText(
              [
                ...lines.take(4).map((l) => clip(manualLineLabel(l), 120)),
                if (lines.length > 4) 'ほか${lines.length - 4}行',
              ].join('\n'),
              key: const Key('confirm-lines'),
              style: look.ownStyle(look.body),
            ),
          ),
      ],
      answers: [
        _to(
          card,
          'restore',
          'AIの版に戻す',
          project.title,
          () => _request(
            () => c.requestConflictResolve(project.id, card.conflict.nowHash),
            '「${clip(project.title, 40)}」のまとめを、作り直すよう頼みました。',
          ),
          today: today,
          main: true,
        ),
      ],
      links: [_openProject(project)],
    );
  }

  Widget _openProject(HubProject project) => HubLink(
    'プロジェクトを開く',
    key: const Key('confirm-open-project'),
    onPressed: () => widget.onNavigate('project:${project.id}'),
  );

  // ---- 任せたAIからの質問 ----

  _Ask _asked(QuestionCard card, bool today) {
    final item = card.item,
        question = item.question!,
        by = question.asker ?? item.delegationTo,
        about = clip(question.text, 60);
    Future<bool> send(String? answer, {Undone? undone}) => _request(
      () => c.requestItemAnswer(
        card.scope,
        item.key,
        question.askId,
        answer,
        seen: question.answer,
      ),
      answer == null ? '質問を取り消しました。' : '「${clip(answer, 40)}」と答えました。',
      undone: undone,
    );
    // 選んで答えたら、欄の書きかけは下げる（同じ項目の次の質問に、前の質問への文を出さない）。答えを取り消したら、欄に戻す。
    final field = confirmWords(card);
    var kept = '';
    String? back() => _wordsBack(field, kept);
    Future<bool> pick(String? answer) async {
      kept = field.text;
      if (!await send(answer, undone: back)) return false;
      if (field.text == kept) field.clear();
      return true;
    }

    return _Ask(
      kind: '${by ?? 'AI'}からの質問',
      mark: DiamondState.candidate,
      title: question.text,
      detail:
          '「${clip(item.shown, 60)}」を任せています。答えは、${by ?? 'AI'}が次に一覧を読んだときに伝わります。',
      answers: [
        for (final (i, choice) in question.choices.indexed)
          _to(
            card,
            'choice-$i',
            choice,
            about,
            () => pick(choice),
            today: today,
            said: '「${clip(choice, 40)}」と答えた',
            undone: back,
          ),
      ],
      field: _heldWhileWriting(
        card,
        _WordsField(
          key: confirming.field(card.id),
          controller: field,
          // 選ぶ答えがないときは、欄に最初に止まる。
          focusNode: question.choices.isEmpty ? confirmFocus : null,
          maxChars:
              repo.intakeFeatures.questionLimits?.answerMaxChars ??
              questionAnswerChars,
          maxLines:
              repo.intakeFeatures.questionLimits?.answerMaxLines ??
              questionAnswerLines,
          enabled: c.captureWarning == null,
          sending: confirmHeld != null,
          onSend: (text) {
            String? back() => _wordsBack(field, text);
            _answer(
              card,
              _saidWords(text),
              about,
              () => _sendWords(
                field,
                text,
                (answer) => send(answer, undone: back),
              ),
              today: today,
              undone: back,
            );
          },
        ),
      ),
      links: [
        HubLink(
          '答えなくてよい',
          key: const Key('confirm-dismiss'),
          semanticLabel: '答えなくてよい（質問を取り消す）',
          onPressed: c.captureWarning != null
              ? null
              : () => _answer(
                  card,
                  '答えなくてよいことにした',
                  about,
                  () => pick(null),
                  today: today,
                  undone: back,
                ),
        ),
      ],
    );
  }

  /// 欄に止まっている間は、[card]を先頭に出し続ける（[HubConfirm.confirmAll]）。
  Widget _heldWhileWriting(QuestionCard card, Widget field) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    includeSemantics: false,
    onFocusChange: (on) {
      if (on) {
        confirmWriting = card.id;
      } else if (confirmWriting == card.id) {
        confirmWriting = null;
      }
    },
    child: field,
  );

  /// 自分の言葉の答えの書きかけ。書いている間に質問が替わっても失わないよう、項目ごとに残す。
  TextEditingController confirmWords(QuestionCard card) =>
      confirming.words(nextItemId(card.scope, card.item.key));

  /// 自分の言葉で答えたときに、「今回の答え」に残す言葉。
  String _saidWords(String answer) =>
      '「${clip(answer.replaceAll(RegExp(r'\s+'), ' '), 40)}」と答えた';

  /// 答えを取り消したので、書いた文を欄に戻す。その間に別の文を書き始めていたら、そちらを残す。
  String? _wordsBack(TextEditingController field, String text) {
    if (text.trim().isEmpty) return null;
    final now = field.text.trim();
    if (now.isNotEmpty && now != text.trim()) {
      return '欄に次の文があるので、「${clip(text, 100)}」は戻していません。';
    }
    field.text = text;
    return '書いた文は、欄に戻しました。';
  }

  /// 自分の言葉の答えを、秘密情報らしい文字列を確かめてから送る。送れたら[field]を空にし、実際に送った文を「今回の答え」に残す
  /// （伏せ字にして送ったのに、元の文を出さない）。
  Future<Object> _sendWords(
    TextEditingController field,
    String text,
    Future<bool> Function(String answer) send,
  ) async {
    final limits = repo.intakeFeatures.questionLimits,
        maxChars = limits?.answerMaxChars ?? questionAnswerChars;
    final checked = await checkSecretsBeforeSave(
      context,
      text,
      secrets: repo.secretPolicy,
    );
    if (!mounted || checked == null) return false;
    final answer = parseQuestionAnswer(
      checked,
      maxChars: maxChars,
      maxLines: limits?.answerMaxLines ?? questionAnswerLines,
    );
    if (answer == null) {
      notice(context, '伏せ字にすると$maxChars文字を超えます。答えを短くしてください。');
      return false;
    }
    if (!await send(answer)) return false;
    field.clear();
    return _saidWords(answer);
  }

  // ---- 返事待ち ----

  String _from(NowItemRef item) =>
      item.waitingWho == null ? '' : '${item.waitingWho}から、';

  /// 項目を「片付いた」とする操作（繰り返しは今回の分だけ）。できない項目ではnull。
  Future<void> Function()? settling(String scope, NowItemRef item) {
    final project = repo.projects[scope];
    if (item.repeating) {
      return canCompleteRound(item, unassigned: project == null)
          ? () => completeRound(scope, item, 'done')
          : null;
    }
    return () => project == null
        ? reportUnassigned(item, 'resolve')
        : reportItem(project, item);
  }

  _Ask _reply(ReplyCard card, bool today) {
    final item = card.item,
        reply = card.reply,
        about = clip(item.shown, 60),
        record = repo.inputRecord(reply.inputId),
        look = HubLook.of(context);
    return _Ask(
      kind: '返事が来たかも',
      mark: DiamondState.candidate,
      title: '${_from(item)}返事が来ましたか？',
      detail:
          '「${clip(item.shown, 80)}」の返事を、${nextSince(item.waitingSince!, hubToday())}待っています。来ていれば、返事待ちを外します。',
      sources: [
        record == null
            ? SelectableText(
                '${reply.excerpt}\u3000${nextWritten(reply.on, hubToday())}',
                key: const Key('confirm-source'),
                style: look.bodyStyle,
              )
            : sourceView(
                (
                  text: reply.excerpt,
                  own: record.origin == 'user-note',
                  when: nextWritten(reply.on, hubToday()),
                  recordId: record.id,
                ),
                key: const Key('confirm-source'),
                name: '返事かもしれないメモ',
              ),
      ],
      answers: [
        _to(
          card,
          'came',
          '返事が来た',
          about,
          () => unwaitItem(card.scope, item),
          today: today,
          main: true,
        ),
        if (settling(card.scope, item) case final settle?)
          _to(card, 'done', '片付いた', about, settle, today: today),
        if (repo.intakeFeatures.waitReplies)
          _to(
            card,
            'not-reply',
            '返事ではない',
            about,
            () => dismissWaitReply(card.scope, item, reply),
            today: today,
          ),
      ],
    );
  }

  _Ask _waitCheck(WaitCheckCard card, bool today) {
    final item = card.item, about = clip(item.shown, 60), day = hubToday();
    // 「もう少し待つ」を押したら、いつもう一度聞くかを、同じカードの中で選ぶ。
    if (confirmChoosing == card.id) {
      return _Ask(
        kind: '見直す日が来た返事待ち',
        title: 'いつ、もう一度聞きますか？',
        detail: '「${clip(item.shown, 80)}」は、それまで待っているものに並びます。',
        answers: [
          for (final (name, label, on) in [
            ('days-3', '3日後', addScheduleDays(day, 3)),
            ('days-7', '1週間後', addScheduleDays(day, 7)),
            ('days-14', '2週間後', addScheduleDays(day, 14)),
            ('month', '1か月後', addMonthsClamped(day, 1)),
          ])
            _to(
              card,
              name,
              label,
              about,
              () => _request(
                () => c.requestItemSchedule(
                  card.scope,
                  item.key,
                  item.due,
                  on,
                  seen: (due: item.due, reviewAfter: item.reviewAfter),
                ),
                'もう少し待ちます。${nextDate(on, day, weekday: true)}に、もう一度聞きます。',
              ),
              today: today,
              said: 'もう少し待つ（${nextDate(on, day, weekday: true)}にもう一度）',
            ),
        ],
        links: [
          HubLink(
            '戻る',
            key: const Key('confirm-back'),
            onPressed: () => _choose(null),
          ),
        ],
      );
    }
    return _Ask(
      kind: '見直す日が来た返事待ち',
      title: '${_from(item)}返事は来ましたか？',
      detail:
          '「${clip(item.shown, 80)}」の返事を、${nextSince(item.waitingSince!, day)}待っています。',
      answers: [
        _to(
          card,
          'came',
          '返事が来た',
          about,
          () => unwaitItem(card.scope, item),
          today: today,
          main: true,
        ),
        if (settling(card.scope, item) case final settle?)
          _to(card, 'done', '片付いた', about, settle, today: today),
        (
          name: 'wait',
          label: 'もう少し待つ',
          main: false,
          onPressed: c.captureWarning != null ? null : () => _choose(card.id),
        ),
      ],
    );
  }

  // ---- 日が来たもの ----

  _Ask _resume(ResumeCard card, bool today) {
    final look = HubLook.of(context),
        e = card.entry,
        project = card.project,
        hash = project.definitionHash,
        note = repo.statusNoteFor(project.id),
        about = project.title,
        supported = repo.intakeFeatures.someday;
    return _Ask(
      kind: 'また始めるかを考える日',
      title: '「${project.title}」を、また始めますか？',
      detail: e.since == null
          ? null
          : '${nextDate(e.since!, hubToday(), weekday: false)}から休んでいます。',
      body: [
        if (note != null) ...[
          const SizedBox(height: 10),
          Text(statusNoteLabels[note.status]!, style: look.noteStyle),
          Text(
            note.note,
            key: const Key('confirm-resume-note'),
            style: look.ownStyle(look.row),
          ),
        ],
        if (project.outcomeLines.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text('どうなったら終わりか', style: look.noteStyle),
          Text(
            project.outcomeLines.join('\n'),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: look.ownStyle(look.row),
          ),
        ],
      ],
      answers: [
        if (hash != null) ...[
          _to(
            card,
            'resume',
            'また始める',
            about,
            () => _request(
              () => c.requestProjectStatus(project.id, hash, 'active'),
              '「${clip(project.title, 40)}」を、また始めます。',
            ),
            today: today,
            main: true,
          ),
          if (repo.intakeFeatures.projectResume)
            _to(card, 'rest', 'まだ休む', about, () => restProject(e), today: today)
          else if (supported)
            _to(
              card,
              'rest',
              'まだ休む',
              about,
              () => keepSomeday(e),
              today: today,
            ),
          _to(
            card,
            'finish',
            '終わりにする',
            about,
            () => restOrFinish(project, 'done'),
            today: today,
          ),
        ],
      ],
      links: [_openProject(project)],
    );
  }

  /// 予約した日・ひとこと・過ぎた日数（本体のrevisitSectionと同じ言い方）。
  String _revisitLine(DueRevisit d) {
    final overdue =
            repo.intakeFeatures.revisitLimits?.overdueDays ??
            revisitOverdueDays,
        late = d.overdueDays >= overdue
            ? '・${d.overdueDays}日過ぎています'
            : d.overdueDays > 0
            ? '・${d.overdueDays}日前の予約日'
            : '',
        note = d.revisit.note == null ? '' : '「${d.revisit.note}」';
    return '${d.reservedOn}に予約$note$late';
  }

  _Ask _revisit(RevisitCard card, bool today) {
    final d = card.revisit,
        id = d.revisit.inputId,
        latest = d.latest,
        about = clip(latest.title, 60),
        at = d.record.at ?? d.record.receivedAt,
        text = sourceExcerpt(latest.body, '', size: 200);
    return _Ask(
      kind: 'また読む日',
      title: 'このメモを、読み返す日です。',
      detail: _revisitLine(d),
      sources: [
        sourceView(
          (
            text: text.isEmpty ? latest.title : text,
            own: d.record.origin == 'user-note',
            when: at == null ? '' : nextWritten(hubToday(at), hubToday()),
            recordId: d.record.id,
          ),
          key: const Key('confirm-source'),
          name: '読み返すメモ',
        ),
      ],
      answers: [
        _to(
          card,
          'read',
          '読んだ',
          about,
          () => clearRecordRevisit(
            context,
            c,
            id,
            reason: 'read',
            saved: '読み返しました。',
          ),
          today: today,
          main: true,
        ),
        _to(
          card,
          'later-day',
          '日を変える',
          about,
          () => pickRecordRevisit(context, c, id, latest.title),
          today: today,
          said: 'また読む日を変えた',
        ),
      ],
    );
  }

  _Ask _concern(ConcernCard card, bool today) {
    final project = card.project, concern = card.concern;
    return _Ask(
      kind: '見直す日が来た懸念',
      title: concern.text,
      detail: [
        '${project.title}・${concernLine(concern, hubToday())}',
        if (concern.sign != null) '兆し: ${concern.sign}',
        if (concern.prep != null) '備え: ${concern.prep}',
      ].join('\n'),
      answers: [
        if (concernsEditable(project))
          _to(
            card,
            'review',
            '見直す',
            clip(concern.text, 60),
            () => reviewProjectConcern(context, c, project, concern),
            today: today,
            main: true,
            said: '見直した',
          ),
      ],
      links: [_openProject(project)],
    );
  }
}

/// 自分の言葉で答える欄と「送る」。確定（Enter）でも送る。
class _WordsField extends StatelessWidget {
  const _WordsField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.maxChars,
    required this.maxLines,
    required this.enabled,
    required this.sending,
    required this.onSend,
  });
  final TextEditingController controller;
  final FocusNode? focusNode;
  final int maxChars, maxLines;
  final bool enabled;

  /// 答えを送っている間か。送れたら欄を空にするので、その間は書き足せないようにする（書き足した文が、送られずに消えないように）。
  final bool sending;
  final ValueChanged<String> onSend;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        String? parse(String text) =>
            parseQuestionAnswer(text, maxChars: maxChars, maxLines: maxLines);
        final text = controller.text,
            can = parse(text) != null,
            long = !can && text.trim().isNotEmpty;
        // 送るときの文で確かめる（変換の確定では、描き直す前に、最後の文字と「送る」が続けて届く）。
        void send(String text) {
          if (parse(text) case final answer? when enabled) onSend(answer);
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: ArrowsLeaveField(
                controller: controller,
                child: FieldName(
                  '自分の言葉の答え',
                  controller: controller,
                  child: TextField(
                    key: const Key('confirm-words'),
                    controller: controller,
                    focusNode: focusNode,
                    readOnly: sending,
                    minLines: 1,
                    maxLines: 5,
                    // 折り返して書けるようにしながら、確定で送る。
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.send,
                    style: look.rowStyle,
                    decoration: InputDecoration(
                      hintText: '自分の言葉で答える',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: look.touch ? 11 : 6,
                      ),
                      errorText: long
                          ? '$maxChars文字・$maxLines行までで書いてください（いま${text.trim().runes.length}文字）。'
                          : null,
                    ),
                    onEditingComplete: () {},
                    onSubmitted: send,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              key: const Key('confirm-send'),
              onPressed: can && enabled ? () => send(controller.text) : null,
              child: const Text('送る'),
            ),
          ],
        );
      },
    );
  }
}
