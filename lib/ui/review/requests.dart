part of '../review_view.dart';

/// 詳細画面から送る答えと依頼（方針にする・外す・使うのをやめる・まだ有効・分ける）。
extension _ReviewDetailRequests on _ReviewDetailState {
  /// 候補[item]に答える。[take]なら方針・知識・プロジェクトにし、そうでなければ候補から外す（作らない）。
  /// 1回押すと送り、Mac miniが受け取るまでは取り消せる。完了などの前に確かめる設定のときだけ、先に聞く。
  Future<void> answer(
    ReviewCandidate item, {
    required bool take,
    AdoptionPlace? place,
  }) {
    // 見せている一覧。送る直前に、中身が変わっていないかを比べる。
    final seen = review,
        words = reviewWords(item.kind),
        project = item.kind == 'project',
        name = '「${clip(project ? item.title : item.claim, 40)}」',
        left = {...excluded},
        covers = [
          for (final m in seen.groupMembers(item))
            if (!left.contains(m.id)) m,
        ],
        // ほぼ同じ内容としてまとめていた候補。代表の候補を方針にしても外しても、一緒に外す。
        folded = seen.policyMembers(
          item,
        );
    final also = covers.isNotEmpty
            ? '同じ対象の案${covers.length}件も、一緒に決めます。'
            : folded.isNotEmpty
            ? 'ほぼ同じ内容の候補${folded.length}件は、外したものとして記録します。'
            : '',
        done = switch ((project, take)) {
          (true, true) => '$nameを、プロジェクトにします。',
          (true, _) => '$nameは、作らないことにしました。メモは残っています。',
          (_, true) => '$nameを、${item.kind == 'knowledge' ? '知識' : '方針'}にしました。',
          _ => '$nameを、候補から外しました。メモは残っています。',
        };
    return send((to) async {
      if (c.confirmComplete &&
          !await _ask(
            take ? words.take : words.drop,
            '${switch ((project, take)) {
              (true, true) => '$nameのプロジェクトを作ります。',
              (true, _) => '$nameのプロジェクトは作りません。メモは残ります。',
              (_, true) => '$nameを、${place!.key.isEmpty ? place.label : '「${placeName(c, place.target)}」'}で使います。合わなくなったら、いつでも使うのをやめられます。',
              _ => '$nameを、候補から外します。メモは残ります。',
            }}$also',
          )) {
        return false;
      }
      // 方針・知識は「確認」と同じ送り方にして、まとめていた候補も一緒に外す。古くなった候補は、1件だけを外す。
      if (project || !item.actionable) {
        final ticket = await c.prepareReview(
              item.id,
              seen: seen.shownAs(item.id),
              exclude: left,
            ),
            result = await c.submitReview(ticket, take ? 'approve' : 'reject');
        to.show((at) => requestNotice(at, c, result, done));
      } else {
        final result = take
            ? await c.approveReviewCandidates([
                (item, place!.target),
              ], seen: seen)
            : await c.rejectReviewCandidates([item, ...folded]);
        to.show((at) => bulkNotice(at, c, result, done));
      }
      return true;
    });
  }

  /// 方針・知識を使うのをやめる。反映された後は元に戻せないので、いつも先に聞く。
  Future<void> retire(ReviewCandidate item) {
    final seen = review.shownAs(item.id), name = '「${clip(item.claim, 40)}」';
    return send((to) async {
      if (!await _ask(
        '使うのをやめる',
        '$nameを、AIに添えるのをやめます。本文と、決めたときの記録は残ります。\n\nMac miniが受け取るまでは取り消せます。その後は、元に戻せません。',
      )) {
        return false;
      }
      final ticket = await c.prepareReview(item.id, retiring: true, seen: seen),
          result = await c.submitReview(ticket, 'retire');
      to.show((at) => requestNotice(at, c, result, '$nameを使うのをやめます。'));
      return true;
    });
  }

  /// 方針を「まだ有効」と確かめる。確かめた内容のhashに結び付けて依頼し、内容が変わっていれば本体が断る。
  Future<void> keep(ReviewCandidate item) {
    final hash = item.dependencies[item.targetPath] as String;
    return send((to) async {
      final result = await c.requestPolicyKeep(item.id, hash);
      to.show(
        (at) =>
            requestNotice(at, c, result, '「まだ有効」と記録します。見直しの日数を、ここから数え直します。'),
      );
      return true;
    });
  }

  /// ほぼ同じ内容として本体がまとめた方針の候補を分けて、別の候補として並べる。
  Future<void> unfold(ReviewCandidate member) => send((to) async {
    final result = await c.requestUnfold(policyFoldScope, member.id);
    to.show(
      (at) => requestNotice(
        at,
        c,
        result,
        '「${clip(member.claim, 40)}」を分けます。反映されると、別の候補として「確認」に並びます。',
      ),
    );
    return true;
  });

  /// 送る前に聞く。読み込みが終わるのを待つ間に「戻る」を押していたら、確かめる画面を、戻った先の上に出さずにやめる。
  Future<bool> _ask(String action, String text) async =>
      mounted &&
      ModalRoute.of(context)?.isActive != false &&
      await askBefore(context, action, text, action);
}
