import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../notice.dart';
import '../save_checks.dart';
import '../undo.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';

/// 「やることの候補」（AIがメモから拾っただけの行）の一覧と、確定する・外す操作。
///
/// 本人のやることと混ぜず、1か所にまとめて出す。丸を押すと、自分のやることになる。
extension HubNextCandidates on HubViewState {
  /// 候補の一覧を、まん中に開く。
  void showCandidates() => refresh(() {
    nextSection = 'next';
    nextCandidatesShown = true;
    nextPicked = null;
    nextPaneOpen = null;
  });

  /// 候補の一覧から、「次の一手」へ戻る。
  void hideCandidates() => refresh(() {
    nextCandidatesShown = false;
    nextPicked = null;
    nextPaneOpen = null;
  });

  /// 狭い画面で、候補の一覧への入口にする枠付きの1行。
  Widget nextCandidatesEntry(NextList list) {
    final look = HubLook.of(context), radius = BorderRadius.circular(look.r2);
    return Semantics(
      button: true,
      label: 'やることの候補 ${list.candidates.length}件を見る',
      excludeSemantics: true,
      onTap: showCandidates,
      child: Material(
        color: look.card,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: look.line2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const Key('next-candidates'),
          onTap: showCandidates,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 14, 10),
              child: Row(
                children: [
                  Expanded(child: PhraseText('やることの候補', style: look.rowStyle)),
                  const SizedBox(width: 12),
                  Text('${list.candidates.length}件', style: look.numberStyle),
                  const SizedBox(width: 6),
                  HubIcon(HubIcons.forward, size: 16, color: look.sub),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 候補の一覧の画面。
  List<Widget> nextCandidatesPage(NextView view) {
    final look = HubLook.of(context),
        rows = view.list.candidates,
            // 本体が一覧に載せきれなかったメモ・原文が届いていないメモの分。
            rest =
            repo.unassignedTotal - repo.unassignedMemos.length;
    return [
      // 「戻る」を行の丸に、見出しを行の文の頭にそろえる。
      Row(
        children: [
          SizedBox(
            width: HubRow.textInset(look),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: EdgeInsets.only(left: look.touch ? 0 : 4),
                child: IconButton(
                  key: const Key('next-candidates-back'),
                  tooltip: '次の一手へ戻る',
                  onPressed: hideCandidates,
                  icon: const HubIcon(HubIcons.back, size: 20),
                ),
              ),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  header: true,
                  child: Text('やることの候補', style: look.sectionStyle(look.title)),
                ),
                Text('${rows.length}件', style: look.numberStyle),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      nextInset(
        PhraseText(
          rows.isEmpty
              ? 'メモを書くと、AIがやることの候補を拾って、ここに並べます。'
              : 'AIがメモから拾いました。丸を押すと、自分のやることになります。',
          key: const Key('next-candidates-note'),
          style: look.bodyStyle.copyWith(color: look.sub),
        ),
      ),
      const SizedBox(height: 10),
      for (final (i, row) in rows.indexed)
        FocusBlock(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: nextRow(
              row,
              view,
              below: _dropLink(row),
              above: i == 0 ? null : rows[i - 1],
            ),
          ),
        ),
      if (rest > 0)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Text(
              'プロジェクトの決まっていないメモのうち、ほか$rest件は、ここに載せていない古いメモか、原文がこの端末に届いていないメモ、訂正の反映を待っているメモです。',
              key: const Key('unassigned-rest'),
              style: look.noteStyle,
            ),
          ),
        ),
    ];
  }

  /// 候補の行の下に置く「やらない」。外せない行（AIの提案）では出さない。
  Widget? _dropLink(NextRow row) {
    if (row.item == null || row.source == null) return null;
    final look = HubLook.of(context);
    return Padding(
      padding: EdgeInsets.only(left: look.touch ? 0 : 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: HubLink(
          'やらない',
          key: Key('candidate-drop-${nextTag(row)}'),
          size: look.small,
          color: look.sub,
          semanticLabel: 'やらない: ${clip(row.shown, 60)}',
          onPressed: busy ? null : () => dropCandidate(row),
        ),
      ),
    );
  }

  /// 候補を、自分のやることにする。12秒の間と、Mac miniが受け取るまでは取り消せる。
  ///
  /// 文はそのまま使う。[edit]のときと、そのままでは送れない文（長い・改行を含む）のときは、文と置き場を直せるダイアログを開く。
  Future<void> takeCandidate(NextRow row, {bool edit = false}) async {
    final source = row.source;
    if (source == null) return;
    final text = source.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    Future<void> inDialog() async {
      final taken = await addAction(
        project: row.project,
        from: source,
        unassigned: row.unassigned,
      );
      if (mounted && taken) _settled(row);
    }

    if (edit || !validActionText(text)) return inDialog();
    if (c.pending.isNotEmpty) {
      notice(context, '保存確認待ちの操作があります。保存と反映で確認してから追加してください。');
      return;
    }
    try {
      final texts = await checkSecretLinesBeforeSave(context, [
        text,
      ], secrets: repo.secretPolicy);
      if (!mounted || texts == null) return;
      // 伏せ字にして長くなりすぎたときは、文を直してもらう。
      if (!validActionText(texts.single)) {
        await inDialog();
        return;
      }
      await c.whenIdle();
      if (!mounted) return;
      final result = await c.requestActions(row.scope, texts, from: source);
      if (!mounted) return;
      if (result.last.saved) _settled(row);
      requestNotice(
        context,
        c,
        result.last,
        '「${clip(row.shown, 40)}」を、自分のやることにしました。Mac miniで処理されると一覧に反映されます。',
      );
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 候補を「やらない」として外す（理由は「もう古い」）。AIには読み直させない。
  Future<void> dropCandidate(NextRow row) async {
    final item = row.item;
    if (item == null) return;
    try {
      await c.whenIdle();
      if (!mounted) return;
      final result = await c.requestItemResolution(
        row.scope,
        item.key,
        'exclude',
        reason: 'outdated',
      );
      if (!mounted) return;
      if (result.saved) _settled(row);
      requestNotice(
        context,
        c,
        result,
        '「${clip(row.shown, 40)}」を候補から外しました。Mac miniで処理されると反映されます。',
        reported: reportedItem(row.scope, item),
      );
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 理由（読み違い・別のプロジェクトの話）を選んだ状態で、外すダイアログを開く。
  Future<void> excludeCandidate(NextRow row, String reason) async {
    final item = row.item, project = row.project;
    if (item == null || project == null) return;
    await excludeItem(project, item, reason: reason);
    if (mounted && repo.itemRequestIdFor(item.key) != null) _settled(row);
  }

  /// 確定した・外した行を右の欄に出していたら、欄を閉じる。
  void _settled(NextRow row) {
    if (nextPicked == row.id) closeNextPane();
  }
}
