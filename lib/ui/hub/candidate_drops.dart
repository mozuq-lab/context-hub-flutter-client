import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart' show ConfirmGroup;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../undo.dart';
import 'confirm_bar.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_row.dart';
import 'session.dart';

/// 「やることの候補」を、いくつか選んでまとめて「やらない」にする操作と、「やらない」にした候補を元に戻す一覧。
///
/// 1件ずつの操作は、候補の行と右の欄にある（next_candidates.dart）。
extension HubCandidateDrops on HubViewState {
  /// 選んだ候補の数と操作を出す、下の帯の名前。
  static const dropBar = 'candidate-bar';

  /// 選び始める操作に、キーボードで止まるための名前。
  static const _start = 'candidate-pick';

  /// 「やらない」にした候補の欄の名前と、はじめに並べる件数、一覧の頭に置く入口の名前。
  static const droppedPart = 'candidate-dropped';
  static const _droppedShown = 20, _droppedOpen = '$droppedPart-open';

  static const _dropBody = '「やることの候補」から外すよう依頼します。原文とAIの読み取り結果は変わりません。';

  /// 候補[shown]を1件「やらない」にしたときの案内。
  static String droppedNotice(String shown) =>
      '「${clip(shown, 40)}」を候補から外しました。Mac miniで処理されると反映されます。';

  // ---- まとめて「やらない」にする ----

  /// まとめて「やらない」にするものを選んでいるか。
  bool get pickingCandidates =>
      confirmGroup == ConfirmGroup.candidate && confirming.dropping != null;

  List<NextRow> _droppable(NextList list) => [
    for (final row in list.candidates)
      if (row.dropTarget != null) row,
  ];

  /// 選び始める（[on]）・選ぶのをやめる。キーボードで止まっていた操作はなくなるので、一覧の先頭（やめたら、選び始める操作）へ移る。
  void pickCandidates(bool on, {String? first}) {
    if (!takePress()) return;
    final held = nextMiddle.currentState?.hasFocus ?? false;
    refresh(() {
      confirming.dropping = on ? {} : null;
      nextPicked = null;
      nextPaneOpen = null;
    });
    if (held) focusNext(on ? first : _start);
  }

  /// 選んでいる途中で一覧が変わったら、もう選べない行を外す（見えない行が選ばれたまま残り、また並んだときに一緒に送らないように）。
  /// 選べる行がなくなったら、選ぶのを終える。描く前に呼ぶ。
  void settlePicks() {
    if (widget.page != 'review' || !pickingCandidates || barSending(dropBar)) {
      return;
    }
    final list = nextListOf(repo, now: hubNow(), picked: c.today.keys),
        left = {for (final row in _droppable(list)) row.id};
    if (left.isEmpty) {
      confirming.dropping = null;
    } else {
      confirming.dropping!.retainWhere(left.contains);
    }
  }

  /// 選んでいる途中で「戻る」を押したとき。送っている間は、選んだものが残っているので、終わるまで受けない。
  void leavePicks() {
    if (!barSending(dropBar)) pickCandidates(false);
  }

  /// 選び始める操作。1件しかなければ、行の「やらない」で足りるので出さない。
  Widget? pickCandidatesLink(NextList list) {
    final rows = _droppable(list);
    if (rows.length < 2) return null;
    return HubLink(
      'まとめて「やらない」にする',
      key: const Key('candidate-pick-start'),
      focusNode: nextLine(_start),
      size: HubLook.of(context).small,
      onPressed: c.captureWarning != null
          ? null
          : () => pickCandidates(true, first: rows.first.id),
    );
  }

  /// 選んでいる間の、行の四角。選んでいないときはnull。
  RowPick? candidatePick(NextRow row) {
    final picks = confirming.dropping;
    if (picks == null) return null;
    final on = picks.contains(row.id);
    return (
      on: on,
      onTap: row.dropTarget == null
          ? null
          : () {
              if (nextShifting || barSending(dropBar)) return;
              refresh(() => on ? picks.remove(row.id) : picks.add(row.id));
            },
    );
  }

  /// 下に付けておく帯。選んだ候補を「やらない」にする。
  Widget candidateBar(NextList list) {
    final picks = confirming.dropping!,
        rows = _droppable(list),
        picked = [
          for (final row in rows)
            if (picks.contains(row.id)) row,
        ],
        all = picked.length == rows.length,
        sending = barSending(dropBar);
    return confirmBar(
      dropBar,
      barButtons([
        FilledButton(
          key: const Key('candidate-drop-picked'),
          focusNode: nextLine(dropBar),
          onPressed: sending || c.captureWarning != null || picked.isEmpty
              ? null
              : () => _dropPicked(picked),
          child: Text(
            picked.isEmpty ? '「やらない」にするものを選ぶ' : '${picked.length}件を「やらない」にする',
          ),
        ),
        // 狭い画面で折り返すときも、この2つは同じ行に並べる。
        barButtons([
          HubLink(
            all ? '選択を解除' : 'すべて選ぶ',
            key: const Key('candidate-pick-all'),
            onPressed: sending
                ? null
                : () => refresh(
                    () => all
                        ? picks.clear()
                        : picks.addAll([for (final row in rows) row.id]),
                  ),
          ),
          HubLink(
            'やめる',
            key: const Key('candidate-pick-cancel'),
            onPressed: sending ? null : () => pickCandidates(false),
          ),
        ]),
      ]),
    );
  }

  /// 選んだ候補を、まとめて「やらない」にする。全部送れたら、選ぶのを終えて、残りの候補を先頭から見せる。
  Future<void> _dropPicked(List<NextRow> rows) async {
    final visit = nextVisit;
    Future<bool> ask() => confirmAction(
      '${rows.length}件を「やらない」にする',
      '${rows.map((r) => '・${clip(r.shown, 80)}').join('\n')}\n\n$_dropBody',
      '「やらない」にする',
    );
    final chosen = {for (final row in rows) row.id};
    await sendFromBar(
      dropBar,
      ask: c.confirmComplete ? ask : null,
      next: () => pickingCandidates ? dropBar : _start,
      (session) async {
        final result = await c.requestCandidateDrop([
              for (final row in rows) row.dropTarget!,
            ]),
            dropped = [
              for (final row in rows)
                if (result.sent.containsKey(row.dropTarget)) row,
            ],
            ids = {for (final row in dropped) row.id},
            left = session.dropping?..removeAll(ids);
        if (left?.isEmpty ?? false) {
          session.dropping = null;
          if (mounted) confirmFromTop();
        }
        // 取り消したら、選んでいたものを選び直しておく（この画面を開いたままで、ほかのものを選び始めていないとき）。
        void again(String requestId) {
          if (mounted &&
              nextVisit == visit &&
              confirmGroup == ConfirmGroup.candidate &&
              (session.dropping ?? const {}).every(chosen.contains)) {
            refresh(
              () => (session.dropping ??= {}).addAll([
                for (final row in dropped)
                  if (result.sent[row.dropTarget]?.requestId == requestId)
                    row.id,
              ]),
            );
          }
        }

        if (dropped.isNotEmpty) {
          final first = dropped.first.shown, one = dropped.length == 1;
          session.answers.insert(
            0,
            ConfirmAnswer(
              one ? 'やらない' : '候補${dropped.length}件を「やらない」にした',
              one ? clip(first, 60) : '「${clip(first, 40)}」など',
              [for (final r in result.requests) r.requestId],
              sizes: requestSizes(c),
              undoneEach: again,
            ),
          );
        }
        return (
          result: result,
          done: dropped.length == 1
              ? droppedNotice(dropped.single.shown)
              : '${dropped.length}件を候補から外しました。Mac miniで処理されると反映されます。',
          undoneEach: again,
        );
      },
    );
  }

  // ---- 「やらない」にした候補 ----

  /// 一覧の頭に置く、「やらない」にした候補への入口（欄は、一覧のいちばん下にある）。
  Widget? droppedCandidatesLink() {
    final count = repo.droppedCandidates.length;
    if (count == 0) return null;
    final line = nextLine(_droppedOpen);
    return HubLink(
      '「やらない」にした候補 $count件',
      key: const Key(_droppedOpen),
      focusNode: line,
      size: HubLook.of(context).small,
      onPressed: () {
        final held = line.hasFocus;
        refresh(() => nextOpened.add(droppedPart));
        revealPart(droppedFold, () {
          if (held) focusNext(droppedPart);
        });
      },
    );
  }

  /// 「やらない」にした候補。候補の一覧の下に畳み、1件ずつ元に戻せる。
  Widget? droppedCandidates(String today) {
    final all = repo.droppedCandidates;
    if (all.isEmpty) return null;
    final look = HubLook.of(context),
        whole = nextOpened.contains('$droppedPart-all'),
        shown = whole ? all : all.take(_droppedShown).toList(),
        words = EdgeInsets.only(
          left: HubRow.textInset(look),
          right: HubRow.overhang(look),
        );
    return Padding(
      key: const ValueKey('part-$droppedPart'),
      padding: EdgeInsets.only(top: look.touch ? 20 : 24),
      child: FocusBlock(
        child: HubFold(
          '「やらない」にした候補 ${all.length}件',
          key: droppedFold,
          tapKey: const Key(droppedPart),
          focusNode: nextLine(droppedPart),
          open: nextOpened.contains(droppedPart),
          onChanged: (open) => refresh(
            () => open
                ? nextOpened.add(droppedPart)
                : nextOpened.removeAll({droppedPart, '$droppedPart-all'}),
          ),
          children: [
            Padding(
              padding: words.copyWith(bottom: 4),
              child: PhraseText(
                [
                  '元に戻すと、外す前にあった一覧に、また並びます。',
                  if (repo.droppedCut)
                    'ここには、置き場ごとに新しい${HubRepositoryCandidateDeclines.declinedListed}件までが並びます${repo.droppedHidden == 0 ? '' : '（ほかに、古いものが${repo.droppedHidden}件あります）'}。',
                ].join('\n'),
                key: const Key('candidate-dropped-note'),
                style: look.noteStyle,
              ),
            ),
            for (final (i, d) in shown.indexed)
              Padding(
                padding: words,
                child: droppedRow(d, today, first: i == 0),
              ),
            if (all.length > shown.length)
              Padding(
                padding: words.copyWith(top: 6),
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: HubLink(
                    'ほか${all.length - shown.length}件も見る',
                    key: const Key('candidate-dropped-more'),
                    size: look.small,
                    onPressed: () =>
                        refresh(() => nextOpened.add('$droppedPart-all')),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 「やらない」にした候補の1行。文・置き場・外した日と「元に戻す」。
  Widget droppedRow(DroppedCandidate d, String today, {required bool first}) {
    final look = HubLook.of(context),
        tag = d.key.substring(0, 12),
        // 反映を待っている依頼があるときの様子。
        waiting = switch (repo.returning(d)) {
          final back? => waitingWords(back: back),
          null => null,
        };
    return Container(
      key: Key('dropped-$tag'),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: EndsRow(
        labels: [waiting ?? '元に戻す'],
        ends: [
          waiting != null
              ? Text(waiting, style: look.noteStyle)
              : HubLink(
                  '元に戻す',
                  key: Key('candidate-back-$tag'),
                  focusNode: nextLine(_backId(d)),
                  size: look.small,
                  semanticLabel: '元に戻す: ${clip(d.shown, 60)}',
                  onPressed:
                      c.captureWarning != null ||
                          nextSending.contains(_backId(d))
                      ? null
                      : () => bringBack(d),
                ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhraseText(d.shown, style: look.bodyStyle),
            Text(
              [
                repo.projects[d.scope]?.title ?? 'プロジェクト未定',
                if (d.at case final at?) '${nextOn(hubToday(at), today)}「やらない」',
              ].join('・'),
              style: look.noteStyle,
            ),
          ],
        ),
      ),
    );
  }

  String _backId(DroppedCandidate d) => 'back:${d.scope}:${d.key}';

  /// 候補を1件「やらない」にして、結果を案内する。送れたかを返す。
  Future<bool> dropListed(CandidateTarget target, String shown) async {
    // 完了と同じく1回で送るので、確かめてから送る設定も同じに効かせる。
    if (c.confirmComplete &&
        (!await confirmAction('やらない', '$shown\n\n$_dropBody', 'やらない') ||
            !mounted)) {
      return false;
    }
    try {
      final result = await c.requestCandidateDrop([target]);
      told.show(
        (at) =>
            bulkNotice(at, c, result, droppedNotice(shown), reported: shown),
      );
      return result.saved > 0;
    } catch (e) {
      tellFailure(e);
      return false;
    }
  }

  /// 「やらない」にした候補を、元の一覧へ戻す。キーボードで押していたら、次の候補の「元に戻す」へ移る。
  Future<void> bringBack(DroppedCandidate d) async {
    final id = _backId(d);
    if (nextShifting || !nextSending.add(id)) return;
    final vault = c.location?.identity,
        ids = [for (final e in repo.droppedCandidates) _backId(e)],
        at = ids.indexOf(id);
    await keepingPlace(
      id,
      [
        ...ids.skip(at + 1),
        ...ids.take(at < 0 ? 0 : at).toList().reversed,
        droppedPart,
      ],
      () async {
        refresh(() {});
        await nextInTurn(
          () => sendReversals(
            context,
            c,
            [d.way],
            d.shown,
            vault: vault,
            inTurn: true,
          ),
          about: d.shown,
        );
        nextSending.remove(id);
        if (mounted) refresh(() {});
      },
    );
  }
}
