part of '../review_view.dart';

/// ほぼ同じ内容として本体がまとめた方針の候補の欄（本体のitem-folds.ts）。
/// 代表の候補に、まとめた候補と「分ける」を並べる（代表に答えると、まとめた候補は外したものとして記録する）。
extension _ReviewPolicyFolds on _ReviewDetailState {
  Widget policyFolds(
    ReviewCandidate item,
    List<ReviewCandidate> similar,
  ) => section('ほぼ同じ内容の候補', count: similar.length, [
    say(
      'この候補に答えると、下の候補は外したものとして記録します（同じ内容を二重に方針にしないため）。違う内容なら「分ける」で、別の候補に戻せます。',
      key: const Key('review-policy-folds'),
    ),
    for (final m in similar) _foldRow(item, m),
  ]);

  Widget _foldRow(ReviewCandidate lead, ReviewCandidate m) {
    final look = HubLook.of(context),
        repo = c.repository!,
        sent = repo.unfoldRequestIdFor(policyFoldScope, m.id),
        same = lead.folded.any((f) => f.id == m.id && f.ai)
            ? 'AIが同じことと判定'
            : '同じ文面';
    return Padding(
      key: Key('review-policy-fold-${m.id}'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SelectableText(m.claim, style: look.bodyStyle),
          if (sent != null) ...[
            Text(same, style: look.noteStyle),
            waiting('分ける依頼', sent),
          ] else
            Wrap(
              spacing: 14,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(same, style: look.noteStyle),
                if (repo.intakeFeatures.unfold)
                  HubLink(
                    '分ける',
                    key: Key('review-unfold-${m.id}'),
                    size: look.small,
                    semanticLabel: '分ける: ${clip(m.claim, 60)}',
                    onPressed: ready ? () => unfold(m) : null,
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
