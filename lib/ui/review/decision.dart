part of '../review_view.dart';

/// 詳細画面の、決めるところ（一緒に決める案・使う場所・答えのボタン・見直し・元に戻す）。
extension _ReviewDecision on _ReviewDetailState {
  /// 同じ対象を指す案。チェックを付けた案は、[item]と同じ答えにする。答えを送った後（[requested]）は、選び直せない。
  Widget together(
    ReviewCandidate item,
    List<ReviewCandidate> members,
    bool requested,
  ) {
    final look = HubLook.of(context);
    return section('一緒に決める案', count: members.length, [
      say(
        requested ? '同じ対象を指す案として、一緒に答えを送りました。' : '同じ対象を指す案です。チェックを付けた案も、同じ答えにします。別の取り組みの案は、チェックを外すと「確認」に残り、後から決められます。',
        key: const Key('review-group'),
      ),
      for (final m in members)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HubCheck(
                m.title,
                key: Key('review-include-${m.id}'),
                value: requested || !excluded.contains(m.id),
                onChanged: requested || !ready
                    ? null
                    : (on) => update(
                        () => on ? excluded.remove(m.id) : excluded.add(m.id),
                      ),
              ),
              Padding(
                // チェックの印の右の、名前の頭にそろえる。
                padding: const EdgeInsets.only(left: 28),
                child: _stacked([
                  if (review.failedRequestIdFor(m.id) != null)
                    NoticeBox(
                      'この案の前の答えは、Mac miniが受け付けませんでした。',
                      key: Key('review-member-failed-${m.id}'),
                      error: true,
                    ),
                  ReviewContent(controller: c, item: m, together: true),
                  if (!requested)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: HubLink(
                        'この案だけを決める',
                        key: Key('review-member-${m.id}'),
                        size: look.small,
                        semanticLabel: 'この案だけを決める: ${m.title}',
                        onPressed: busy ? null : () => openOther(m.id),
                      ),
                    ),
                ]),
              ),
            ],
          ),
        ),
    ]);
  }

  /// 決めるところ。[included]は一緒に決める案、[requested]は反映を待っている答えの依頼。決めることがなければnull。
  Widget? decision(
    ReviewCandidate item,
    List<ReviewCandidate> included,
    String? requested,
  ) {
    if (requested != null) {
      final lead = review.groupLead(item);
      return waiting(
        // まとめて送った答えは、取り消すと、一緒に決めた案の分も取り消す。
        lead != null && review.requestIdFor(lead.id) == requested
            ? '「${lead.title}」とまとめて送った答え'
            : included.isEmpty
            ? '答え'
            : 'まとめて決めた${included.length + 1}件の答え',
        requested,
        key: const Key('review-requested'),
      );
    }
    return switch (item.status) {
      'pending' => _undecided(item, included),
      'stale' => _stale(item),
      'approved' => _approved(item),
      'rejected' => _dropped(item),
      _ => null,
    };
  }

  /// まだ決めていない候補。
  Widget _undecided(ReviewCandidate item, List<ReviewCandidate> included) {
    final look = HubLook.of(context),
        words = reviewWords(item.kind),
        project = item.kind == 'project',
        options = project
            ? const <AdoptionPlace>[]
            : adoptionPlaces(c.repository!, item),
        place = adoptionPlaceOf(item, options, places),
        // 名前か別名が同じ案をプロジェクトにする答えが反映されるまでは、まとめた答えを送れない。
        blocker = review.groupBlocker(
          item,
          included,
        ),
        // 名前か別名が同じ案をまとめて決めた答えが反映されるまでは、プロジェクトにできない。
        held = review.approveBlocker(
          item,
        ),
        count = included.length + 1;
    return section(project ? 'プロジェクトにするか' : '方針にするか', [
      const SizedBox(height: 2),
      if (!project) ...[
        _placePicker(item, options, place),
        const SizedBox(height: 8),
      ],
      Text(
        adoptMeaning(item.kind),
        key: const Key('review-meaning'),
        style: look.noteStyle.copyWith(height: 1.6),
      ),
      if (blocker != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: NoticeBox(
            groupBlockedNote(
              blocker,
              item,
              review.sameNamed(blocker, [item, ...included]),
            ),
            key: const Key('review-group-blocked'),
          ),
        ),
      if (held != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: NoticeBox(
            '「${held.title}」をまとめて決めた答えが反映待ちです。この案を先にプロジェクトにすると、名前か呼び名が同じ案が古い案になり、まとめた答えの全体が受け付けられなくなります。反映されるまで、この案はプロジェクトにできません。「作らない」は選べます。',
            key: const Key('review-approve-blocked'),
          ),
        ),
      const SizedBox(height: 12),
      _buttons([
        FilledButton(
          key: const Key('review-approve'),
          onPressed:
              ready &&
                  blocker == null &&
                  held == null &&
                  (project || place != null)
              ? () => answer(item, take: true, place: place)
              : null,
          child: Text(included.isEmpty ? words.take : '$count件を1つのプロジェクトにする'),
        ),
        OutlinedButton(
          key: const Key('review-reject'),
          onPressed: ready && blocker == null
              ? () => answer(item, take: false)
              : null,
          child: Text(included.isEmpty ? words.drop : '$count件とも作らない'),
        ),
        HubLink(
          '今は決めない',
          key: const Key('review-later'),
          color: look.sub,
          onPressed: () => Navigator.maybePop(context),
        ),
      ]),
    ]);
  }

  /// 使う場所を選ぶ欄。
  Widget _placePicker(
    ReviewCandidate item,
    List<AdoptionPlace> options,
    AdoptionPlace? place,
  ) {
    final look = HubLook.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: hubLabelWidth(context),
              child: ExcludeSemantics(
                child: Text('使う場所', style: look.noteStyle),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: HubSelect<String?>(
                key: const Key('review-target'),
                label: '使う場所',
                value: place?.key,
                shown: place == null ? '選んでください' : null,
                expand: true,
                options: [
                  for (final p in options)
                    (
                      value: p.key,
                      label: p.label,
                      key: Key('review-place-${p.key}'),
                    ),
                ],
                onChanged: busy
                    ? null
                    : (key) => update(() {
                        if (key != null) places[item.id] = key;
                      }),
              ),
            ),
          ],
        ),
        if (place == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: say(
              '使う場所を選ぶと、決められます。新しいプロジェクトはここでは作れないので、必要なら先に作ってください。外すだけなら、選ばなくて構いません。',
              key: const Key('review-place-first'),
            ),
          ),
      ],
    );
  }

  /// 古くなった候補。決められないので、要らなければ外して、一覧から片付ける。
  Widget _stale(ReviewCandidate item) => _stacked(gap: 12, [
    NoticeBox(
      item.rejectable
          ? 'この候補は古くなったため、もう決められません。要らなければ、外すと「前に決めたもの」へ移ります。'
          : item.staleReject
          ? 'この候補は古くなったため、もう決められません。確かめるための情報が同期されると、ここから外せます。'
          : 'この候補は古くなったため、もう決められません。Mac miniの本体を更新すると、ここから外せます。',
      key: const Key('review-stale'),
    ),
    if (item.rejectable)
      _buttons([
        OutlinedButton(
          key: const Key('review-reject-stale'),
          onPressed: ready ? () => answer(item, take: false) : null,
          child: Text(reviewWords(item.kind).drop),
        ),
      ]),
  ]);

  /// 方針・知識・プロジェクトにしたもの。方針は、見直す（まだ有効）か、使うのをやめられる。
  Widget? _approved(ReviewCandidate item) {
    final repo = c.repository!,
        retiring = item.retired ? null : review.retirementRequestIdFor(item.id),
        keeping = item.keepable ? review.policyKeepRequestIdFor(item.id) : null,
        due = item.policyReview?.due == true;
    // 本体がAIへ渡している一覧にあるときだけ示す（置き換えられた方針や、一覧を確かめられないときは示さない）。
    final active =
        item.retirable &&
        item.kind != 'knowledge' &&
        repo.activePolicies?.candidateIds.contains(item.id) == true;
    final parts = [
      if (active)
        say('いま有効な方針です。$policyUseNote', key: const Key('review-active-policy')),
      if (item.keepable) _policyReview(item.policyReview!),
      if (keeping != null)
        waiting('「まだ有効」', keeping, key: const Key('policy-keep-requested')),
      if (retiring != null)
        waiting('使うのをやめる依頼', retiring, key: const Key('review-retiring'))
      else if (item.retirable)
        _buttons([
          // 古い本体は依頼を受け付けないので、対応を書き出している本体のときだけ出す。
          if (item.keepable &&
              keeping == null &&
              repo.intakeFeatures.policyKeep)
            if (due)
              FilledButton(
                key: const Key('policy-keep'),
                onPressed: ready ? () => keep(item) : null,
                child: const Text('まだ有効'),
              )
            else
              OutlinedButton(
                key: const Key('policy-keep'),
                onPressed: ready ? () => keep(item) : null,
                child: const Text('まだ有効'),
              ),
          OutlinedButton(
            key: const Key('review-retire'),
            onPressed: ready ? () => retire(item) : null,
            child: const Text('使うのをやめる'),
          ),
        ]),
    ];
    return parts.isEmpty ? null : _stacked(gap: 12, parts);
  }

  /// 方針の見直しの様子。
  Widget _policyReview(PolicyReviewState review) {
    const key = Key('policy-review-state');
    final since = review.confirmedAt == null
        ? '決めてから${review.days}日'
        : '前回「まだ有効」と確かめてから${review.days}日（${compactTime(review.confirmedAt)}）';
    return review.due
        ? NoticeBox(
            '見直す時期です（$since）。今も同じ考えか確かめてください。続けるなら「まだ有効」、やめるなら「使うのをやめる」を押してください。',
            key: key,
          )
        : say('$since。${review.reviewDays}日を過ぎると、一覧に「見直す時期」と出ます。', key: key);
  }

  /// 外した候補。もう一度「確認」に並べられる（対応前の本体・もう選べない候補ではnull）。
  Widget? _dropped(ReviewCandidate item) {
    final id = item.decisionId;
    if (id == null || !answerIdPattern.hasMatch(id)) return null;
    final now = review.byId(item.undoneAs ?? '');
    return switch (c.repository!.answerReversal(id)?.state) {
      ReversalState.ready => _stacked([
        _buttons([
          OutlinedButton(
            key: const Key('review-undo'),
            onPressed: ready && !c.saving && !c.loading
                ? () => sendReversals(
                    context,
                    c,
                    [UndoAnswer(id)],
                    item.title,
                    vault: widget.identity,
                  )
                : null,
            child: const Text('元に戻す'),
          ),
        ]),
        say('もう一度「確認」に並べて、選び直せます。'),
      ]),
      ReversalState.sent => const NoticeBox(
        '元に戻す依頼を送りました（反映待ち）。反映されると、もう一度「確認」に並びます。',
        key: Key('review-undo-sent'),
      ),
      ReversalState.back => _stacked([
        NoticeBox(
          // まとめて外したプロジェクト案のうち、もとのメモが変わったものなどは、並べ直されない。
          item.undone && item.undoneAs == null
              ? '元に戻しましたが、この案はもう選べないため、並べ直していません。'
              : '元に戻しました。同じ中身の候補が、もう一度「確認」に並びます。',
          key: const Key('review-undone'),
          action: now == null
              ? null
              : (
                  key: const Key('review-undone-open'),
                  label: '並び直した候補を開く',
                  onPressed: () => openOther(now.id),
                ),
        ),
      ]),
      _ => null,
    };
  }

  /// 決めるボタンの並び。
  Widget _buttons(List<Widget> children) => Wrap(
    spacing: 12,
    runSpacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );
}
