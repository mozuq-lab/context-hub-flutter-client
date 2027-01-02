import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/attention.dart' show attentionComplete;
import '../../core/confirm_list.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../../core/review_candidates.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import '../undo.dart';
import '../withdraw.dart';
import '../work_board.dart';
import 'candidate_drops.dart';
import 'columns.dart';
import 'confirm_card.dart';
import 'confirm_groups.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'screen_head.dart';
import 'session.dart';

/// 「確認」の画面。AIからの質問や失敗に1件ずつ答え、急がないものは種類ごとにまとめて決める。
///
/// 何を並べるかは`confirm_list.dart`が決める。カードの中身と答え方は`confirm_card.dart`、種類ごとの画面は`confirm_groups.dart`。
/// 狭い画面では、カードを画面いっぱいに出し、まとめて見るものの一覧は、いちばん下の1行から開く。
extension HubConfirm on HubViewState {
  // ---- 移動 ----

  /// まとめて見るものの[group]を開く（ほかの画面からも）。
  void openConfirm(ConfirmGroup group) {
    if (!mounted || widget.page != 'review') {
      leaveNext(
        () => widget.shell.open('review', HubPlace(group: group, direct: true)),
      );
      return;
    }
    _show(group);
  }

  /// 開いているところから1つ前へ戻る。ほかの画面から種類の画面を直接開いていたときは、その画面へ戻る。
  /// キーボードで中に止まっていたときは、開いた行へ止まる場所を移す。
  void closeConfirmGroup() {
    if (direct) {
      widget.shell.back();
      return;
    }
    final inside = confirmGroup,
        held = nextMiddle.currentState?.hasFocus ?? false;
    _show(null, listing: inside != null && !wideWindow);
    if (held) focusNext(_opener(inside));
  }

  /// 種類の画面（nullなら、狭い画面の一覧）を開く行の、フォーカスの名前。
  String _opener(ConfirmGroup? group) => 'open-${group?.name ?? 'list'}';

  void _show(ConfirmGroup? group, {bool listing = false}) {
    refresh(() {
      confirmGroup = group;
      confirmListing = listing;
      direct = false;
      confirmChoosing = null;
      policyDropping = false;
      nextPicked = null;
      nextPaneOpen = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) liftConfirm();
    });
  }

  /// 「戻る」で閉じるところがあるか（[HubViewState.innerBack]）。狭い画面の一覧は、答えるカードがあるときだけ閉じられる。
  bool get confirmInside =>
      confirmGroup != null ||
      confirmListing && !wideWindow && confirmQueue().isNotEmpty;

  // ---- 1件ずつ答えるもの ----

  /// 1件ずつ答えるもの（「あとで」に回したものも含む）。答えを送っている間のカードは、一覧から消えても先頭に残す。
  List<ConfirmCard> confirmAll() {
    final cards = confirmCardsOf(
          repo,
          reflection: c.reflection,
          now: hubNow(),
          workSwitching: c.workSwitching,
        ),
        held = confirmHeld ?? _written(cards);
    return held == null || c.workSwitching && held is ItemCard
        ? cards
        : [
            held,
            for (final card in cards)
              if (card.id != held.id) card,
          ];
  }

  /// 自分の言葉で答えを書いている質問。その間に先に並ぶカードが届いても（受け付けられなかった依頼など）、書き終えるまで替えない。
  /// 失敗を見に来たときは、その失敗（[confirmFirst]）を先に出す。
  ConfirmCard? _written(List<ConfirmCard> cards) {
    if (cards.any(
      (card) =>
          confirmFirst.contains(card.id) && !confirming.later.contains(card.id),
    )) {
      return null;
    }
    final asked = [
      for (final card in cards.whereType<QuestionCard>())
        if (!confirming.later.contains(card.id)) card,
    ];
    return asked.where((card) => card.id == confirmWriting).firstOrNull ??
        asked
            .where((card) => confirmWords(card).text.trim().isNotEmpty)
            .firstOrNull;
  }

  /// [all]のうち、「あとで」に回していないもの。先頭の1件を、カードに出す。
  List<ConfirmCard> confirmQueue([List<ConfirmCard>? all]) => [
    for (final card in all ?? confirmAll())
      if (card.id == confirmHeld?.id || !confirming.later.contains(card.id))
        card,
  ];

  // ---- 画面 ----

  Widget confirmScreen(List<Widget> notices) {
    final groups = ConfirmGroups(
      repo,
      now: hubNow(),
      picked: c.today.keys,
      workSwitching: c.workSwitching,
    );
    // 項目を開いたまま切り替わったときや、以前の画面へ戻ったときも旧操作を復元しない。
    if (c.workSwitching) {
      if (confirmGroup?.oldItems ?? false) {
        confirmGroup = null;
        confirming.dropping = null;
        confirmChoosing = null;
      }
      if (nextPicked != null && nextPickedRow() != null) {
        nextPicked = null;
        nextPaneOpen = null;
        if (closeNextSheet case final close?) {
          WidgetsBinding.instance.addPostFrameCallback((_) => close());
        }
      }
    }
    if (confirmGroup case final group?) {
      return confirmGroupScreen(group, groups, notices);
    }
    final all = confirmAll(),
        queue = confirmQueue(all),
        card = queue.firstOrNull,
        wide = wideWindow;
    // 狭い画面で答えるカードがなくなったら、一覧にする。見ている間に新しいカードが届いても、カードへ勝手に移さない。
    if (!wide && card == null) confirmListing = true;
    final alone = !wide && !confirmListing && card != null,
        head = mainHead(
          '確認',
          count: all.isEmpty ? null : '残り${all.length}件',
          countKey: const Key('confirm-count'),
        );
    return columns(
      at: alone || wide ? 'review' : 'review-list',
      rows: [
        if (wide || alone) ?card?.id,
        for (final group in groups.present) 'group:${group.name}',
      ],
      notices: notices,
      top: alone
          ? (_) => screenHead(
              '確認',
              count: '残り${all.length}件',
              countKey: const Key('confirm-count'),
            )
          : null,
      fill: alone ? (_, notices) => confirmPage(card, notices) : null,
      bottom: alone ? (_) => _listEntry(groups) : null,
      middle: (frame) => [
        head,
        SizedBox(height: wide ? 26 : 18),
        if (card == null)
          nextInset(_nothing(all.length, groups))
        else if (wide)
          nextInset(confirmCard(card))
        else
          nextInset(_cardEntry(queue.length)),
        if (c.workActive) nextInset(WorkBoard(c, page: 'review')),
        if (groups.present.isNotEmpty) _groupList(groups, next: all.isEmpty),
        ?_missingRevisits(groups.today),
        ?_heldConcerns(groups.today),
        if (!wide && _answerLines().isNotEmpty)
          screenPart('answers', [nextInset(confirmAnswers())]),
        _historyPart(groups),
      ],
      side: ({required roomy}) => sidePane(
        nextPickedRow(),
        today: groups.today,
        roomy: roomy,
        idleLabel: 'この件のやることと、今回の答え',
        idle: () => _aside(card, groups),
      ),
    );
  }

  /// 狭い画面の一覧の先頭に置く、カードへ戻る枠付きの1行。
  Widget _cardEntry(int count) {
    final look = HubLook.of(context);
    return Material(
      color: look.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.r2),
        side: BorderSide(color: look.line2),
      ),
      clipBehavior: Clip.antiAlias,
      child: HubTap(
        key: const Key('confirm-back-to-card'),
        onTap: closeConfirmGroup,
        radius: look.r2,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
            child: Row(
              children: [
                Expanded(child: PhraseText('先に答えるもの', style: look.rowStyle)),
                const SizedBox(width: 12),
                Text('$count件', style: look.numberStyle),
                const SizedBox(width: 6),
                HubIcon(HubIcons.forward, size: 16, color: look.sub),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 答えるカードがないときの文。[later]は、「あとで」に回した件数。キーボードで答え終えたときは、次に押すところ
  /// （「もう一度見る」・「今日に戻る」・まとめて見るものの先頭）に止まる。読めていないものがある間は、ないとは言い切らない。
  Widget _nothing(int later, ConfirmGroups groups) {
    final look = HubLook.of(context),
        sub = look.bodyStyle.copyWith(color: look.sub),
        whole = attentionComplete(repo);
    if (later == 0 && (groups.present.isNotEmpty || c.workActive)) {
      return PhraseText(
        whole ? '先に答えるものは、ありません。' : '読めている分には、先に答えるものはありません。',
        key: const Key('confirm-none'),
        style: sub,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PhraseText(
          later > 0
              ? 'ひととおり見ました。'
              : whole
              ? '確認するものは、ありません。'
              : '読めている分には、確認するものはありません。',
          key: Key(later > 0 ? 'confirm-seen' : 'confirm-empty'),
          style: look.sectionStyle(),
        ),
        const SizedBox(height: 4),
        PhraseText(
          later > 0
              ? 'あとで答えるものが$later件あります。'
              : whole
              ? '新しく見つかったら、ここに並びます。'
              : '読めていない分が届くと、ここに並びます。',
          style: sub,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 18,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (later > 0)
              OutlinedButton(
                key: const Key('confirm-again'),
                focusNode: confirmFocus,
                onPressed: () {
                  final keyboard = confirmFocus.hasFocus;
                  confirming.later.clear();
                  _show(null);
                  if (keyboard) focusAnswer();
                },
                child: const Text('もう一度見る'),
              ),
            HubLink(
              '今日に戻る',
              key: const Key('confirm-home'),
              focusNode: later > 0 ? null : confirmFocus,
              onPressed: () => widget.onNavigate('home'),
            ),
          ],
        ),
      ],
    );
  }

  /// まとめて見るものの、種類の一覧。[next]は、先に答えるものがなく、キーボードで次に止まるのがここの先頭か。
  Widget _groupList(ConfirmGroups groups, {required bool next}) =>
      screenPart('groups', [
        nextInset(const HubSection('まとめて見るもの', key: Key('confirm-groups'))),
        const SizedBox(height: 2),
        for (final (i, group) in groups.present.indexed)
          HubLine(
            group.title,
            key: Key('confirm-group-${group.name}'),
            note: '${groups.count(group)}件',
            ruled: i > 0,
            focusNode: next && i == 0 ? confirmFocus : nextLine(_opener(group)),
            onPressed: () => _show(group),
          ),
      ]);

  /// 「また読む日」が来たのに、もとのメモがまだ届いていないものの件数。届けば、カードになる。
  Widget? _missingRevisits(String today) {
    final missing = repo.dueRevisits(today).missing;
    if (missing == 0) return null;
    return nextInset(
      Padding(
        padding: const EdgeInsets.only(top: 18),
        child: PhraseText(
          'また読む日が来たメモのうち$missing件は、もとのメモがまだこの端末に届いていません。同期されると、ここに並びます。',
          key: const Key('confirm-missing-revisits'),
          style: HubLook.of(context).noteStyle,
        ),
      ),
    );
  }

  /// 見直す日が来ていても、同じプロジェクトの前の答えが反映されるまで答えられない懸念。反映されれば、カードになる。
  Widget? _heldConcerns(String today) {
    final held = repo.heldConcerns(today);
    if (held.isEmpty) return null;
    final titles = {for (final r in held) '「${r.project.title}」'};
    return nextInset(
      Padding(
        padding: const EdgeInsets.only(top: 18),
        child: PhraseText(
          '見直す日が来た懸念が、ほかに${held.length}件あります（${titles.join()}）。前の答えが反映されると、ここに並びます。',
          key: const Key('confirm-held-concerns'),
          style: HubLook.of(context).noteStyle,
        ),
      ),
    );
  }

  /// 狭い画面のカードの下に置く、一覧への入口。
  Widget _listEntry(ConfirmGroups groups) {
    final kinds = groups.present.length, answers = _answerLines().length;
    return Padding(
      padding: EdgeInsets.only(top: confirmLift),
      child: Padding(
        key: confirmFoot,
        padding: const EdgeInsets.only(top: 8, bottom: 6),
        child: HubLine(
          c.workActive
              ? 'AIからの提案とまとめて見るもの'
              : kinds == 0 && answers > 0
              ? '今回の答え'
              : 'まとめて見るもの',
          key: const Key('confirm-list-open'),
          focusNode: nextLine(_opener(null)),
          ruled: true,
          note: c.workActive
              ? null
              : kinds > 0
              ? '$kinds種類'
              : answers > 0
              ? '$answers件'
              : 'ありません',
          below: kinds > 0 && answers > 0 ? '今回の答え $answers件も、ここにあります' : null,
          onPressed: () => _show(null, listing: true),
        ),
      ),
    );
  }

  /// 候補の判断の履歴と、いま有効な方針への入口。やることの候補がないときは、「やらない」にした候補への入口も置く
  /// （候補があるときは、その一覧の下にある）。
  Widget _historyPart(ConfirmGroups groups) {
    final old = repo.review.attention.length,
        dropped = !c.workSwitching && groups.candidates.isEmpty
            ? repo.droppedCandidates.length
            : 0;
    return Padding(
      padding: EdgeInsets.only(top: groups.present.isEmpty ? 28 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HubLine(
            '前に決めた候補と、いま有効な方針',
            key: const Key('confirm-history'),
            note: old == 0 ? null : '確かめが要るもの $old件',
            onPressed: () => widget.onNavigate('candidates'),
          ),
          if (dropped > 0)
            HubLine(
              '「やらない」にした候補',
              key: const Key('confirm-dropped'),
              note: '$dropped件',
              ruled: true,
              focusNode: nextLine(_opener(ConfirmGroup.candidate)),
              onPressed: () {
                nextOpened.add(HubCandidateDrops.droppedPart);
                _show(ConfirmGroup.candidate);
              },
            ),
        ],
      ),
    );
  }

  // ---- 右の欄 ----

  /// 何も選んでいないときの右の欄。カードの件のやることと、今回の答え。
  Widget _aside(ConfirmCard? card, ConfirmGroups groups) => nextStack([
    if (card is ItemCard) _itemPart(card, groups),
    nextInset(confirmAnswers(size: 15)),
  ], gap: 28);

  Widget _itemPart(ItemCard card, ConfirmGroups groups) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      nextInset(
        const HubSection('この件のやること', key: Key('confirm-item'), size: 15),
      ),
      nextRow(
        nextRowOf(
          repo,
          card.scope,
          currentItem(card.scope, card.item.key) ?? card.item,
        ),
        NextView(
          list: groups.next,
          shape: HubRowShape.below,
          added: const {},
          wide: true,
        ),
      ),
    ],
  );

  // ---- 今回の答え ----

  /// この端末から答えたもの。Mac miniが受け取るまでは、1件ずつ取り消せる。
  Widget confirmAnswers({double? size}) {
    final look = HubLook.of(context), lines = _answerLines();
    return FocusBlock(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          HubSection(
            '今回の答え',
            key: const Key('confirm-answers'),
            size: size,
            count: lines.isEmpty ? null : lines.length,
          ),
          if (lines.isEmpty)
            PhraseText(
              '答えると、ここに並びます。Mac miniが受け取るまでは、取り消せます。',
              style: look.noteStyle,
            )
          else
            for (final (i, line) in lines.indexed)
              Container(
                decoration: BoxDecoration(
                  border: i == 0
                      ? null
                      : Border(top: BorderSide(color: look.line)),
                ),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: line,
              ),
        ],
      ),
    );
  }

  /// 答えの行の操作に付ける、キーボードで止まるための名前。
  String _answerId(ConfirmAnswer answer) =>
      'answered:${answer.requests.firstOrNull ?? answer.about}';

  /// 答え[answer]の操作を行う。キーボードで押していたら、行がなくなった後に、次（なければ前）の答えの操作へ移る。
  Future<void> _onAnswer(ConfirmAnswer answer, Future<void> Function() run) {
    final all = confirming.answers, at = all.indexOf(answer);
    return keepingPlace(_answerId(answer), [
      for (final a in all.skip(at + 1)) _answerId(a),
      for (final a in all.take(at < 0 ? 0 : at).toList().reversed) _answerId(a),
    ], run);
  }

  /// 並べる答えの行。
  List<Widget> _answerLines() => [
    for (final answer in confirming.answers) ?_answerLine(answer),
  ];

  /// 切り替え中も方針とプロジェクト案の取り消しはできる。旧項目の操作は履歴だけ残す。
  AnswerReversal? _reversal(String id) {
    final result = repo.reversalOf(id);
    if (!c.workSwitching || result?.state != ReversalState.ready) return result;
    final way = result?.way;
    return way is UndoAnswer && way.kind.dropped ? result : null;
  }

  /// 答えの1行。取り消したものは出さない。複数の依頼を送った答えは、まだ受け取られていない分だけを取り消せる。
  Widget? _answerLine(ConfirmAnswer answer) {
    final all = answer.count(answer.requests),
        // 取り消すように頼んだもの（Mac miniが先に受け取っていて、間に合わなかったものを除く）。
        asked = {
          for (final w in c.withdrawnRequests)
            if (!c.withdrawnTooLate(w)) w.requestId,
        },
        // 取り消せなかった（取り消せたか分からない）ものは、一覧に残っている間は、取り消したものに数えない。
        gone = asked.difference({
          for (final s in repo.intake)
            if (s.state == 'waiting') s.id,
        }),
        cancelled = answer.count(answer.requests.where(gone.contains));
    if (all > 0 && cancelled == all) return null;
    final look = HubLook.of(context),
        sent = [
          for (final id in answer.requests)
            if (!gone.contains(id))
              ?repo.intake.where((s) => s.id == id).firstOrNull,
        ],
        refused = answer.count([
          for (final s in sent)
            if (const {'rejected', 'conflict', 'failed'}.contains(s.state))
              s.id,
        ]),
        waiting = [
          for (final s in sent)
            if (s.state == 'waiting' && c.canWithdraw(s)) s,
        ];
    // 受け取られた後に戻す方法。1つの答えで送った依頼のどれかに戻す方法がなければ、出さない（一部だけが戻るため）。
    final way = reversalStateOf([for (final s in sent) _reversal(s.id)]);
    final failed = refused == 0
            ? null
            : all > 1
            ? '$refused件が失敗'
            : '失敗',
        // 取り消すように頼んだが、まだ残っている（残っているかもしれない）。
        going = waiting.any((s) => asked.contains(s.id))
            ? '取り消し中'
            : null,
        // 右に置く操作か、いまの様子。
        end = waiting.isNotEmpty
            ? '取り消す'
            : all == 0 || refused > 0
            ? null
            : way == ReversalState.ready
            ? '元に戻す'
            : sent.isEmpty
            ? '送りました'
            : way == ReversalState.sent
            ? waitingWords(back: true)
            : way == ReversalState.back
            ? '元に戻した'
            : sent.every((s) => s.state == 'organized')
            ? '反映済み'
            : '受け取り済み';
    Future<void> cancel() async {
      // 取り消すと、下の答えが同じところへ上がってくる。
      if (await withdrawAll(
            context,
            c,
            waiting,
            answer.about,
            sent: answer.count([for (final s in sent) s.id]) - refused,
            undone: answer.undone,
            undoneEach: answer.undoneEach,
            // 続けて足した次の一手の文は、戻せない（消えることを、先に確かめる）。
            keeps: {answer.requests.first},
          ) &&
          mounted) {
        holdNext();
      }
    }

    Future<void> back() => reverseAnswer(
      context,
      c,
      [for (final s in sent) s.id],
      answer.about,
      vault: c.location?.identity,
    );
    return EndsRow(
      labels: [?failed, ?going, ?end],
      ends: [
        if (failed != null)
          Text(failed, style: look.noteStyle.copyWith(color: look.shu)),
        if (going != null) Text(going, style: look.noteStyle),
        if (waiting.isNotEmpty || way == ReversalState.ready && end != null)
          HubLink(
            end!,
            key: Key(
              waiting.isNotEmpty
                  ? 'answer-cancel-${waiting.first.id}'
                  : 'answer-back-${sent.first.id}',
            ),
            focusNode: nextLine(_answerId(answer)),
            size: look.small,
            semanticLabel: '$end: ${answer.about}',
            onPressed: busy
                ? null
                : () {
                    if (!takePress()) return;
                    _onAnswer(answer, waiting.isNotEmpty ? cancel : back);
                  },
          )
        else if (end != null)
          Text(end, style: look.noteStyle),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhraseText(answer.said, style: look.bodyStyle),
          Text(
            cancelled == 0
                ? answer.about
                : '$all件のうち$cancelled件は取り消した・${answer.about}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: look.noteStyle,
          ),
        ],
      ),
    );
  }
}
