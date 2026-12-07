part of '../review_view.dart';

/// 詳細画面の、方針の見直しの欄と、採用したときの使う場所の選択。
extension _ReviewDetailTargets on _ReviewDetailState {
  /// 採用した方針の見直しの状態と、「まだ有効」のボタン。古い本体は依頼を受け付けないので、対応を書き出している本体のときだけボタンを出す。
  Widget _policyReview(ReviewCandidate item) {
    final review = item.policyReview!,
        requested = c.review!.policyKeepRequestIdFor(item.id) != null,
        supported = c.repository?.intakeFeatures.policyKeep == true;
    final since = review.confirmedAt == null
        ? '採用から${review.days}日'
        : '前回「まだ有効」と確かめてから${review.days}日（${displayTime(review.confirmedAt!)}）';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NoticeBox(
            review.due
                ? '見直す時期です（$since）。今も同じ考えか確かめてください。続けるなら「まだ有効」、やめるなら適用停止します。'
                : '$since。${review.reviewDays}日を過ぎるとHOMEの「見直す方針」に出ます。',
            key: const Key('policy-review-state'),
          ),
          const SizedBox(height: 8),
          if (requested)
            const NoticeBox('「まだ有効」の依頼保存済み・Mac miniの記録待ちです。')
          else if (supported)
            OutlinedButton(
              key: const Key('policy-keep'),
              onPressed:
                  busy ||
                      c.captureWarning != null ||
                      c.review!.retirementRequestIdFor(item.id) != null
                  ? null
                  : () => keep(item),
              child: const Text('まだ有効'),
            ),
        ],
      ),
    );
  }

  /// 「使う場所」の選択肢にある採用先か。統合済みのプロジェクトと、定義が一覧と食い違うプロジェクトは選べない。
  bool _selectable(AdoptionTarget t) =>
      c.review?.targetAvailable(t) == true &&
      (t.scope != 'project' ||
          c.repository?.projects[t.projectId]?.merged != true);

  Widget _targetPicker(ReviewCandidate item) {
    // 統合済みのプロジェクトは採用先にできない（本体が受け付けない）ので、選択肢から外す。
    final projects =
        [
          for (final p in c.review!.projects)
            if (c.repository?.projects[p['id']]?.merged != true) p,
        ]..sort(
          (a, b) =>
              ((item.projectSuggestions.any((s) => s['projectId'] == a['id'])
                  ? 0
                  : 1) -
              (item.projectSuggestions.any((s) => s['projectId'] == b['id'])
                  ? 0
                  : 1)),
        );
    final targets = <String, AdoptionTarget>{
      for (final p in projects)
        'project:${p['id']}:${p['hash']}': AdoptionTarget.project(
          p['id'] as String,
          p['hash'] as String,
        ),
      'global': AdoptionTarget.global(),
    };
    String keyFor(AdoptionTarget t) => t.scope == 'global'
        ? 'global'
        : 'project:${t.projectId}:${t.projectHash}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.kind == 'knowledge'
              ? 'どこで使うか（必要なときにAIが参照します）'
              : 'どこで使うか（AIが作業で守ります）',
        ),
        const SizedBox(height: 8),
        // 選んだ使う場所が外れたとき（定義が変わった・統合された）に、欄に前の名前を残さないよう、
        // 選択が変わるたびに作り直す（DropdownMenuは、選択肢にない値へ変わっても欄の文字を消さない）。
        KeyedSubtree(
          key: ValueKey(
            selectedTarget == null ? 'none' : keyFor(selectedTarget!),
          ),
          child: DropdownMenu<String>(
          key: const Key('review-target'),
          width: MediaQuery.sizeOf(context).width < 700
              ? MediaQuery.sizeOf(context).width - 64
              : 620,
          initialSelection: selectedTarget == null
              ? null
              : keyFor(selectedTarget!),
          hintText: '使う場所を選んでください',
          enableFilter: true,
          enableSearch: true,
          enabled: !busy,
          onSelected: (value) => _update(
            () => selectedTarget = value == null ? null : targets[value],
          ),
          dropdownMenuEntries: targets.entries.map((e) {
            final t = e.value,
                p = projects.where((p) => p['id'] == t.projectId).firstOrNull,
                s = item.projectSuggestions
                    .where((s) => s['projectId'] == t.projectId)
                    .firstOrNull;
            return DropdownMenuEntry(
              value: e.key,
              label: t.scope == 'global'
                  ? 'すべての作業（共通）'
                  : '${p?['title'] ?? t.projectId}${s == null
                        ? ''
                        : s['source'] == 'explicit'
                        ? ' · 元のメモで指定'
                        : ' · AIの推定'}',
            );
          }).toList(),
        ),
        ),
        if (selectedTarget == null)
          const Text(
            '使う場所は未定です。新しいプロジェクトはここでは作れないので、必要なら先に作ってください。却下は選ばずにできます。',
          ),
      ],
    );
  }
}
