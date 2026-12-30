part of '../review_view.dart';

/// 詳細画面からの依頼（方針にする・外すなどの判断と、使うのをやめる、方針の「まだ有効」）。
extension _ReviewDetailRequests on _ReviewDetailState {
  Future<void> decide(String action) async {
    if (busy || c.composing) return;
    _update(() {
      busy = true;
      error = null;
    });
    c.composing = true;
    try {
      if (c.location?.identity != widget.identity) {
        throw StateError('Vaultが切り替わりました。一覧へ戻ってください。');
      }
      final ticket = await c.prepareReview(
        widget.id,
        target: action == 'approve' ? selectedTarget : null,
        retiring: action == 'retire',
        exclude: {...excluded},
      );
      if (!mounted) return;
      final words = reviewWords(ticket.candidate.kind);
      // ほぼ同じ内容としてまとめた方針の候補。代表の判断を保存した後、外したものとして記録する。
      // 代表の判断を本体が断っても、代表の候補は「確認」に残る（まとめた候補は代表と同じ内容なので、内容は失われない）。
      final folded = action == 'retire'
          ? const <ReviewCandidate>[]
          : c.review!.policyMembers(ticket.candidate);
      final similar = similarProjectTitles(c.review!, [
        ticket.candidate,
        ...ticket.covers,
      ]);
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => HubAlertDialog(
          title: Text(
            action == 'retire'
                ? '使うのをやめますか？'
                : ticket.covers.isNotEmpty
                ? action == 'approve'
                      ? 'まとめた${ticket.covers.length + 1}件の案を、1つのプロジェクトにしますか？'
                      : 'まとめた${ticket.covers.length + 1}件の案を、作らないことにしますか？'
                : action == 'approve'
                ? words.take
                : words.drop,
          ),
          onClose: () => Navigator.pop(context, false),
          content: SizedBox(
            width: 650,
            child: DialogScroll(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ticket.target case final target?) ...[
                    Text(
                      '使う場所: ${targetLabel(c, target)}',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    // 依頼はプロジェクトのIDに結び付くので、名前に添えて確かめられるようにする。
                    if (targetIdNote(c, target) case final id?)
                      Text(
                        'プロジェクトのID: $id',
                        key: const Key('review-target-id'),
                        style: noteStyle(context),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (action == 'retire')
                    const Text('AIに添えるのをやめます。本文と、決めたときの記録は残ります。'),
                  // 既にあるプロジェクトと似ている案は、別のプロジェクトとしてもう1つできる。
                  if (action == 'approve' && similar.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        '似たプロジェクトが既にあります: ${similar.map((t) => '「$t」').join()}。プロジェクトにすると、別のものとして作ります。',
                        key: const Key('review-similar-confirm'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  if (ticket.covers.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        action == 'approve'
                            ? '「${ticket.candidate.title}」の名前・別名・検索語でプロジェクトを作ります。同じ対象を指す案${ticket.covers.length}件も、同じプロジェクトになったものとして記録します。'
                            : '同じ対象を指す案${ticket.covers.length}件も、作らないことにします。',
                        key: const Key('review-covers-note'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  if (folded.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'まとめたほぼ同じ内容の候補${folded.length}件は、外したものとして記録します。',
                        key: const Key('review-policy-folds-note'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ReviewContent(
                    controller: c,
                    item: ticket.candidate,
                    links: false,
                  ),
                  for (final cover in ticket.covers) ...[
                    const Divider(height: 40),
                    Text(
                      '同じ判断にまとめる案: ${cover.title}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    ReviewContent(controller: c, item: cover, links: false),
                  ],
                  const SizedBox(height: 20),
                  const Text('Mac miniが受け取るまでは、「反映待ち」から取り消せます。'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              // 「使うのをやめる」と並ぶときは、「やめる」では紛れる。
              child: Text(action == 'retire' ? '戻る' : 'やめる'),
            ),
            FilledButton(
              key: const Key('confirm-review'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                action == 'retire'
                    ? '使うのをやめる'
                    : action == 'approve'
                    ? words.take
                    : words.drop,
              ),
            ),
          ],
        ),
      );
      if (yes != true) return;
      final saved = await c.submitReview(ticket, action);
      // 代表の判断を保存できたら、まとめた候補を外す依頼も送る（1件ずつ外すときと同じ依頼）。
      var foldNote = '';
      if (saved.saved && folded.isNotEmpty) {
        // 代表の依頼は保存済みなので、まとめた候補を外せなくても、代表の結果は必ず示す。
        try {
          final rejected = await c.rejectReviewCandidates(folded);
          foldNote = rejected.saved == folded.length
              ? 'まとめた候補${folded.length}件も外しました。'
              : 'まとめた候補のうち${rejected.saved}件を外しました。残りは「確認」に戻ったら、1件ずつ決めてください。';
        } catch (e) {
          foldNote =
              'まとめた候補は外せませんでした（${HubController.message(e)}）。「確認」に戻ったら、1件ずつ決めてください。';
        }
      }
      if (mounted) {
        _update(() {
          savedId = saved.requestId;
          result = saved.saved
              ? '${action == 'retire'
                    ? '使うのをやめます'
                    : action == 'approve'
                    ? words.taken
                    : words.dropped}（反映待ち）。Mac miniが受け取るまでは、「反映待ち」から取り消せます。$foldNote'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。';
        });
      }
    } catch (e) {
      if (mounted) _update(() => error = HubController.message(e));
    } finally {
      c.composing = false;
      if (mounted) _update(() => busy = false);
    }
  }

  /// 外した候補[item]を、もう一度「確認」に並べる操作と、いまの様子。対応前の本体では空。
  List<Widget> droppedAnswer(ReviewCandidate item) {
    final id = item.decisionId;
    if (id == null || !answerIdPattern.hasMatch(id)) return const [];
    return switch (c.repository?.answerReversal(id)?.state) {
      ReversalState.ready => [
        OutlinedButton(
          key: const Key('review-undo'),
          onPressed: busy || c.saving || c.loading || c.captureWarning != null
              ? null
              : () => sendReversals(
                  context,
                  c,
                  [UndoAnswer(id)],
                  item.title,
                  vault: widget.identity,
                ),
          child: const Text('元に戻す'),
        ),
        const SizedBox(height: 8),
        Text('もう一度「確認」に並べて、選び直せます。', style: noteStyle(context)),
      ],
      ReversalState.sent => const [
        NoticeBox(
          '元に戻す依頼を送りました（反映待ち）。反映されると、もう一度「確認」に並びます。',
          key: Key('review-undo-sent'),
        ),
      ],
      ReversalState.back => [
        NoticeBox(
          // まとめて外したプロジェクト案のうち、もとのメモが変わったものなどは、並べ直されない。
          item.undone && item.undoneAs == null
              ? '元に戻しましたが、この案はもう選べないため、並べ直していません。'
              : '元に戻しました。同じ中身の候補が、もう一度「確認」に並びます。',
          key: const Key('review-undone'),
        ),
        if (c.review?.byId(item.undoneAs ?? '') case final now?)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: const Key('review-undone-open'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ReviewDetail(
                    controller: c,
                    id: now.id,
                    identity: widget.identity,
                  ),
                ),
              ),
              child: const Text('並び直した候補を開く'),
            ),
          ),
      ],
      _ => const [],
    };
  }

  /// ほぼ同じ内容として本体がまとめた方針の候補を分けて、「確認」へ戻す依頼を送る。
  Future<void> unfoldPolicy(ReviewCandidate member) async {
    if (busy || c.composing) return;
    _update(() {
      busy = true;
      error = null;
    });
    c.composing = true;
    try {
      if (c.location?.identity != widget.identity) {
        throw StateError('Vaultが切り替わりました。一覧へ戻ってください。');
      }
      final saved = await c.requestUnfold(policyFoldScope, member.id);
      if (mounted) {
        _update(
          () => result = saved.saved
              ? '「${member.title}」を分ける依頼を保存しました。Mac miniで処理されると「確認」に戻ります。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。',
        );
      }
    } catch (e) {
      if (mounted) _update(() => error = HubController.message(e));
    } finally {
      c.composing = false;
      if (mounted) _update(() => busy = false);
    }
  }

  /// 方針を「まだ有効」と確かめる。確かめた内容のhashに結び付けて依頼し、内容が変わっていれば本体が断る。
  Future<void> keep(ReviewCandidate item) async {
    if (busy || c.composing) return;
    final hash = item.dependencies[item.targetPath];
    if (hash is! String) return;
    _update(() {
      busy = true;
      error = null;
    });
    c.composing = true;
    try {
      if (c.location?.identity != widget.identity) {
        throw StateError('Vaultが切り替わりました。一覧へ戻ってください。');
      }
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => HubAlertDialog(
          title: const Text('この方針はまだ有効ですか？'),
          onClose: () => Navigator.pop(context, false),
          content: SizedBox(
            width: 650,
            child: DialogScroll(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    item.claim,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    '今の内容のまま続けることを記録し、見直しの日数をここから数え直します。方針の本文は変わりません。'
                    '変えたいときは使うのをやめるか、置き換える候補を作ってください。',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('やめる'),
            ),
            FilledButton(
              key: const Key('confirm-policy-keep'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('まだ有効と記録'),
            ),
          ],
        ),
      );
      if (yes != true) return;
      final saved = await c.requestPolicyKeep(item.id, hash);
      if (mounted) {
        _update(() {
          savedId = saved.requestId;
          result = saved.saved
              ? '「まだ有効」と記録しました（反映待ち）。'
              : '保存できたか確かめられません。「反映待ち」で確かめてください。';
        });
      }
    } catch (e) {
      if (mounted) _update(() => error = HubController.message(e));
    } finally {
      c.composing = false;
      if (mounted) _update(() => busy = false);
    }
  }
}
