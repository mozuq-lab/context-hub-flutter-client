import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart' show ConfirmGroup;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/capture_service.dart' show CaptureResult;
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import '../notice.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'candidate_drops.dart';
import 'confirm_bar.dart';
import 'confirm_card.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'confirm_page.dart';
import 'next_pane.dart';
import 'next_row.dart';

/// もう済んでいた候補を、完了にするボタンの名前。どの種類の候補でも同じにする。
const doneWord = 'もう済んでいる';
const _unconfirmedNotice = '保存できたか確かめていない操作があります。「反映待ち」で確かめてからやり直してください。';

/// 「やることの候補」（AIがメモから拾っただけの行）の一覧と、やることにする・「もう済んでいる」・「やらない」にする操作。
///
/// 本人のやることと混ぜず、1か所にまとめて出す。丸を押すと、自分のやることになる。
extension HubNextCandidates on HubViewState {
  /// 候補の一覧を、「確認」で開く。
  void showCandidates() {
    // 候補に分けたという知らせは、ここまで来たら役目を終える。
    unawaited(c.closeNote(HubController.nextIntro));
    openConfirm(ConfirmGroup.candidate);
  }

  /// 狭い画面で、候補の一覧への入口にする枠付きの1行。
  Widget nextCandidatesEntry(NextList list) {
    final look = HubLook.of(context), count = list.candidates.length;
    return Material(
      color: look.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(look.r2),
        side: BorderSide(color: look.line2),
      ),
      clipBehavior: Clip.antiAlias,
      child: HubTap(
        key: const Key('next-candidates'),
        onTap: showCandidates,
        radius: look.r2,
        label: 'やることの候補 $count件。AIがメモから拾いました',
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PhraseText('やることの候補', style: look.rowStyle),
                      PhraseText('AIがメモから拾いました', style: look.noteStyle),
                    ],
                  ),
                ),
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

  /// 候補の一覧（「確認」の「やることの候補」の中身）。
  List<Widget> candidateList(NextView view) {
    final look = HubLook.of(context),
        rows = view.list.candidates,
        picking = pickingCandidates,
        links = [
          if (!picking) ...[
            ?pickCandidatesLink(view.list),
            ?droppedCandidatesLink(),
          ],
        ];
    // 本体が一覧に載せきれなかったメモ・原文が届いていないメモの分。
    final rest = repo.unassignedTotal - repo.unassignedMemos.length;
    // 説明は、題と行の文に、左の端をそろえる。
    final words = EdgeInsets.only(
      left: HubRow.textInset(look),
      right: HubRow.overhang(look),
    );
    return [
      if (rows.isNotEmpty)
        Padding(
          padding: words.copyWith(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PhraseText(
                !picking
                    ? '$dropNote済んでいたものは、「もう済んでいる」を押すと、完了として残ります${rows.every((row) => row.source == null || settlesCandidate(row)) ? '' : '（出ていない行は、Mac miniの本体を更新すると使えます）'}。\nAIの読み違いは、行を押して理由を伝えると、AIがメモを読み直します。'
                    : rows.every((row) => row.dropTarget != null)
                    ? '「やらない」にするものを選んで、下のボタンを押してください。'
                    : '「やらない」にするものを選んで、下のボタンを押してください。\n${repo.intakeFeatures.candidateDeclines ? '四角のない行は、まだ外せません。Mac miniの次の反映の後に選べます。' : '四角のない行は、本体にまだ外す操作がないため、選べません。'}',
                key: const Key('next-candidates-note'),
                style: look.noteStyle,
              ),
              if (links.isNotEmpty) barButtons(links),
            ],
          ),
        ),
      for (final (i, row) in rows.indexed)
        FocusBlock(
          key: ValueKey('candidate-${row.id}'),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: nextRow(
              row,
              view,
              below: picking ? null : _rowLinks(row),
              above: i == 0 ? null : rows[i - 1],
              pick: picking ? candidatePick(row) : null,
            ),
          ),
        ),
      if (rest > 0)
        Padding(
          padding: words.copyWith(top: 14),
          child: Text(
            'プロジェクトの決まっていないメモのうち、ほか$rest件は、ここに載せていない古いメモか、原文がこの端末に届いていないメモ、訂正の反映を待っているメモです。',
            key: const Key('unassigned-rest'),
            style: look.noteStyle,
          ),
        ),
    ];
  }

  /// 「やらない」にするとどうなるか（本体が、断った候補を残せるか）。
  String get dropNote => repo.intakeFeatures.candidateDeclines
      ? '「やらない」にした候補は、あとから元に戻せます。AIにも、次に読むときに伝えます。'
      : '「やらない」は候補から外すだけです。';

  /// 候補[row]に「もう済んでいる」を出せるか。
  bool settlesCandidate(NextRow row) =>
      row.settles(doneSupported: repo.intakeFeatures.actionDone);

  /// 候補の行の下に置く「もう済んでいる」「やらない」。まだ選べない行では出さない。
  Widget? _rowLinks(NextRow row) {
    final target = row.dropTarget,
            // 「提案」の行のキーが分からないときは、行の名前で見分ける。
            tag =
            (row.item?.key ?? target?.key)?.substring(0, 12) ?? row.id;
    final look = HubLook.of(context), held = c.captureWarning != null;
    Widget link(String word, String key, VoidCallback run) => HubLink(
      word,
      key: Key('candidate-$key-$tag'),
      size: look.small,
      color: look.sub,
      semanticLabel: '$word: ${clip(row.shown, 60)}',
      onPressed: held ? null : run,
    );
    final links = [
      if (settlesCandidate(row))
        link(doneWord, 'done', () => finishCandidate(row)),
      if (target != null) link('やらない', 'drop', () => dropCandidate(row)),
    ];
    if (links.isEmpty) return null;
    return Padding(
      padding: EdgeInsets.only(left: look.touch ? 0 : 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(spacing: 20, children: links),
      ),
    );
  }

  /// 候補[row]を片付ける操作を1回だけ行う。[send]は、行が片付いたらtrueを返す。「確認」で答えたものは、[said]と答えたとして
  /// 「今回の答え」に残す。
  ///
  /// 送っている間の2回目と、一覧がずれた直後に押した分は受けない（ずれてきた別の候補まで片付けてしまうため。
  /// [HubViewState.nextShifting]）。[chosen]は、右の欄に出している行の操作（押す場所はずれない）。
  /// キーボードで行の中に止まっていたら、次の候補の文へ移る。片付かなければ、元の行へ戻す。
  Future<void> _settle(
    NextRow row,
    String said,
    Future<bool> Function() send, {
    required bool chosen,
  }) async {
    if (nextShifting && !chosen || !nextSending.add(row.id)) return;
    final rows = nextListOf(
          repo,
          now: DateTime.now(),
          picked: c.today.keys,
        ).candidates,
        at = rows.indexWhere((r) => r.id == row.id),
        next = at < 0
            ? null
            : rows.elementAtOrNull(at + 1) ?? (at > 0 ? rows[at - 1] : null),
        held = nextLine(row.id).parent?.hasFocus ?? false,
        aside = chosen && (nextSide.currentState?.hasFocus ?? false);
    if (held && next != null) {
      final line = nextLine(next.id);
      if (focusable(line)) line.requestFocus();
    }
    if (chosen) letGoOfPane();
    refresh(() {});
    final done =
        await nextInTurn(
          () => widget.page == 'review'
              ? sendAnswer(said, clip(row.shown, 60), send)
              : send(),
          about: row.shown,
        ) ??
        false;
    nextSending.remove(row.id);
    if (!mounted) return;
    refresh(() {});
    // 送っている間に、別の行や別の欄へ自分で移っていたら、そのままにする。
    final stayed = next == null || nextLine(next.id).hasFocus;
    if (!done) {
      if (held && stayed) focusNext(row.id);
      return;
    }
    final inside = aside && (nextSide.currentState?.hasFocus ?? false);
    // 確定した・外した行を右の欄に出していたら、欄を閉じる。
    if (nextPicked == row.id) closeNextPane();
    if (held && next == null || inside) focusNext(next?.id);
  }

  /// 候補を、自分のやることにする。12秒の間と、Mac miniが受け取るまでは取り消せる。
  ///
  /// 文はそのまま使う。[edit]のときと、そのままでは送れない文（長い・改行を含む）のときは、文と置き場を直せるダイアログを開く。
  Future<void> takeCandidate(
    NextRow row, {
    bool edit = false,
    bool chosen = false,
  }) => _settle(row, 'やることにした', chosen: chosen, () async {
    final source = row.source;
    if (source == null) return false;
    final text = source.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    Future<bool> inDialog() => addAction(
      project: row.project,
      from: source,
      unassigned: row.unassigned,
    );

    if (edit || !validActionText(text)) return inDialog();
    if (c.unconfirmed.isNotEmpty) {
      notice(context, _unconfirmedNotice);
      return false;
    }
    final texts = await checkSecretLinesBeforeSave(context, [
      text,
    ], secrets: repo.secretPolicy);
    if (!mounted || texts == null) return false;
    // 伏せ字にして長くなりすぎたときは、文を直してもらう。
    if (!validActionText(texts.single)) return inDialog();
    await c.whenIdle();
    if (!mounted) return false;
    final result = await c.requestActions(row.scope, texts, from: source);
    told.show(
      (at) => requestNotice(
        at,
        c,
        result.last,
        '「${clip(row.shown, 40)}」を、自分のやることにしました。Mac miniで処理されると一覧に反映されます。',
      ),
    );
    return result.last.saved;
  });

  /// もう済んでいた候補を、完了にする。
  Future<void> finishCandidate(NextRow row, {bool chosen = false}) => _settle(
    row,
    doneWord,
    chosen: chosen,
    () async =>
        settlesCandidate(row) &&
        await finishListed(
          row.scope,
          row.shown,
          item: row.item,
          source: row.source,
        ),
  );

  /// 候補を1件、1回で完了にして、結果を案内する。送れたかを返す。項目キーのある行（[item]）は、そのまま完了にする。「提案」の行
  /// （[source]）は、本体が引き取ると同時に完了にする。
  Future<bool> finishListed(
    String scope,
    String shown, {
    NowItemRef? item,
    ActionSource? source,
  }) async {
    // 完了と同じく1回で送るので、確かめてから送る設定も同じに効かせる。
    if (c.confirmComplete &&
        (!await confirmAction(
              doneWord,
              '$shown\n\nこの候補を完了にして、一覧から外します。元のメモは変わりません。',
              doneWord,
            ) ||
            !mounted)) {
      return false;
    }
    try {
      final CaptureResult result;
      if (item != null) {
        await c.whenIdle();
        if (!mounted) return false;
        result = await c.requestItemResolution(scope, item.key, 'resolve');
      } else {
        if (c.unconfirmed.isNotEmpty) {
          notice(context, _unconfirmedNotice);
          return false;
        }
        final texts = await checkSecretLinesBeforeSave(context, [
          actionTextOf(source!.text),
        ], secrets: repo.secretPolicy);
        if (!mounted || texts == null) return false;
        await c.whenIdle();
        if (!mounted) return false;
        final batch = await c.requestActions(
          scope,
          // 伏せ字にして長くなっていれば、もう一度縮める。
          [actionTextOf(texts.single)],
          from: source,
          done: true,
        );
        result = batch.last;
      }
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '「${clip(shown, 40)}」を完了にしました。',
          reported: shown,
        ),
      );
      return result.saved;
    } catch (e) {
      tellFailure(e);
      return false;
    }
  }

  /// 候補を「やらない」にする。AIには読み直させない。
  Future<void> dropCandidate(NextRow row, {bool chosen = false}) =>
      _settle(row, 'やらない', chosen: chosen, () async {
        final target = row.dropTarget;
        if (target == null) return false;
        await c.whenIdle();
        return mounted && await dropListed(target, row.shown);
      });

  /// 理由（読み違い・別のプロジェクトの話）を選んだ状態で、外すダイアログを開く。
  Future<void> excludeCandidate(NextRow row, String reason) =>
      _settle(row, '候補から外した', chosen: true, () async {
        final item = row.item, project = row.project;
        if (item == null || project == null) return false;
        await excludeItem(project, item, reason: reason);
        return mounted && repo.itemRequestIdFor(item.key) != null;
      });
}
