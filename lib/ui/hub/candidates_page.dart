import 'package:flutter/material.dart';

import '../../core/models.dart' show hubToday;
import '../../core/review_candidates.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../review_view.dart' show candidateNotes;
import 'columns.dart';
import 'confirm_groups.dart';
import 'confirm_policies.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'records_page.dart';
import 'screen_head.dart';

/// 「候補の一覧」。AIがメモから拾ったプロジェクト案と方針の候補を、まだ決めていないもの・確かめが要るもの・前に決めたものに分けて、
/// すべて並べる。右の欄（狭い画面では一覧の途中）には、いま有効な方針を出す。決めるのは、行を押した先の詳細。
extension HubCandidates on HubViewState {
  String _rowId(ReviewCandidate item) => 'candidate:${item.id}';

  Widget candidatesScreen(List<Widget> notices) {
    final review = repo.review;
    final open = (
          name: 'candidates-open',
          title: 'まだ決めていないもの',
          list: review.pendingRows,
          first: HubViewState.pageSize,
        ),
        attention = (
          name: 'candidates-attention',
          title: '確かめが要るもの',
          list: review.attention,
          first: HubViewState.pageSize,
        ),
        history = (
          name: 'candidates-history',
          title: '前に決めたもの',
          list: review.history,
          first: 20,
        ),
        groups = [open, attention, history],
        empty = groups.every((g) => g.list.isEmpty);
    return columns(
      at: 'candidates',
      rows: [
        for (final g in groups)
          for (final item in g.list.take(listLimit(g.name, g.first)))
            _rowId(item),
      ],
      notices: notices,
      middle: (frame) => [
        pageHead(
          '候補の一覧',
          wide: frame.wide,
          place: '確認',
          titleKey: const Key('candidates-title'),
        ),
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: PhraseText(
              empty
                  ? 'まだ候補はありません。AIがメモから拾った、プロジェクト案と方針の候補が、ここに並びます。'
                  : 'AIがメモから拾った、プロジェクト案と方針の候補です。行を押すと、もとのメモを確かめて決められます。',
              key: Key(empty ? 'candidates-empty' : 'candidates-about'),
              style: HubLook.of(context).noteStyle,
            ),
          ),
        ),
        ?_part(open),
        ?_part(attention),
        if (!frame.wide)
          screenPart('candidates-policies', [nextInset(activePolicyList())]),
        ?_part(history),
      ],
      side: ({required roomy}) => sidePane(
        null,
        today: hubToday(),
        roomy: roomy,
        idleLabel: 'いま有効な方針',
        idle: () => nextInset(activePolicyList(size: 15)),
      ),
    );
  }

  Widget? _part(
    ({String name, String title, List<ReviewCandidate> list, int first}) group,
  ) {
    final (:name, :title, :list, :first) = group;
    if (list.isEmpty) return null;
    return screenPart(name, [
      nextInset(HubSection(title, key: Key(name), count: list.length)),
      const SizedBox(height: 4),
      for (final item in list.take(listLimit(name, first))) _candidateRow(item),
      ?moreLine(
        name,
        list.length,
        (i) => _rowId(list[i]),
        key: Key('$name-more'),
        title: title,
        first: first,
      ),
    ]);
  }

  Widget _candidateRow(ReviewCandidate item) {
    final look = HubLook.of(context),
        id = _rowId(item),
        note = candidateNotes(repo.review, item).join('・');
    return HubRow(
      key: Key('review-${item.id}'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: _candidateMark(look, item)),
      ),
      text: item.title,
      lines: 3,
      note: note,
      shape: HubRowShape.below,
      focusNode: nextLine(id),
      semanticLabel: '${item.title}、$note',
      onTap: () => openReview(item.id),
    );
  }

  /// 左の印。決めることはひし形（答えが反映待ちなら✓）、決めたものは✓か×、手当ての要るものは朱の「！」。
  Widget _candidateMark(HubLook look, ReviewCandidate item) {
    final review = repo.review;
    return switch (item.status) {
      _ when item.rejectable && review.requestIdFor(item.id) != null =>
        const DiamondMark(DiamondState.sent),
      _ when item.rejectable && review.failedRequestIdFor(item.id) != null =>
        const AlertMark(),
      'pending' => DiamondMark(
        item.inputIds.isEmpty ? DiamondState.own : DiamondState.candidate,
      ),
      'stale' => const DiamondMark(DiamondState.candidate),
      'approved' when !item.retired => HubIcon(
        HubIcons.check,
        size: 18,
        color: look.mute,
      ),
      'approved' ||
      'rejected' => HubIcon(HubIcons.close, size: 16, color: look.mute),
      _ => const AlertMark(),
    };
  }
}
