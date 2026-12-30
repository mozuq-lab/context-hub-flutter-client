part of '../review_view.dart';

/// ほぼ同じ内容として本体がまとめた方針の候補の欄（本体のitem-folds.ts）。
/// 代表の候補には、まとめた候補と「分ける」を並べる（代表を決めると、まとめた候補は外したものとして記録する）。
/// まとめた候補には、代表の候補を示す。
extension _ReviewPolicyFolds on _ReviewDetailState {
  List<Widget> policyFoldPanels(ReviewCandidate item) {
    final review = c.review!, similar = review.policyMembers(item);
    return [
      if (similar.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NoticeBox(
                'ほぼ同じ内容の候補${similar.length}件をまとめています。この候補を決めると、まとめた候補は外したものとして記録します（同じ内容を二重に方針にしないため）。違う内容なら「分ける」で「確認」へ戻せます。',
                key: const Key('review-policy-folds'),
              ),
              for (final m in similar) _policyFoldRow(item, m),
            ],
          ),
        ),
      if (review.policyLead(item) case final policy?)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: NoticeBox(
            '「${policy.title}」とほぼ同じ内容の候補として、まとめて表示しています。ここで決めたことは、この候補だけに記録します。',
            key: const Key('review-policy-folded'),
          ),
        ),
    ];
  }

  Widget _policyFoldRow(ReviewCandidate lead, ReviewCandidate m) {
    final repo = c.repository;
    return Padding(
      key: Key('review-policy-fold-${m.id}'),
      padding: const EdgeInsets.only(top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SelectableText('「${m.claim}」'),
          Text(
            lead.folded.any((f) => f.id == m.id && f.ai) ? 'AIが同じことと判定' : '同じ文面',
            style: noteStyle(context),
          ),
          if (repo?.unfoldRequestIdFor(policyFoldScope, m.id) != null)
            Text('分ける依頼をしました（反映待ち）', style: noteStyle(context))
          else if (repo?.intakeFeatures.unfold ?? false)
            TextButton.icon(
              key: Key('review-unfold-${m.id}'),
              onPressed: busy ? null : () => unfoldPolicy(m),
              icon: const Icon(Icons.call_split, size: 15),
              label: const Text('分ける'),
            ),
        ],
      ),
    );
  }
}
