part of '../review_view.dart';

/// 詳細画面からの依頼（採用・却下・適用停止の判断と、方針の「まだ有効」）。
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
      // ほぼ同じ内容としてまとめた方針の候補。代表の判断を保存した後、却下として記録する。
      // 代表の判断を本体が断っても、代表の候補は確認待ちに残る（まとめた候補は代表と同じ内容なので、内容は失われない）。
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
                ? 'この採用済み記録を適用停止しますか？'
                : ticket.covers.isNotEmpty
                ? 'まとめた${ticket.covers.length + 1}件の案を${action == 'approve' ? '採用' : '却下'}しますか？'
                : action == 'approve'
                ? 'この内容を採用しますか？'
                : 'この候補を却下しますか？',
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
                    // 採用の依頼はプロジェクトのIDに結び付くので、名前に添えて確かめられるようにする。
                    if (targetIdNote(c, target) case final id?)
                      Text(
                        'プロジェクトのID: $id',
                        key: const Key('review-target-id'),
                        style: noteStyle(context),
                      ),
                    const SizedBox(height: 12),
                  ],
                  if (action == 'retire')
                    const Text('自動適用を止めます。本文と採用履歴は保持します。'),
                  // 既にあるプロジェクトと似ている案を採用すると、別のプロジェクトがもう1つできる。
                  if (action == 'approve' && similar.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        '似たプロジェクトが既にあります: ${similar.map((t) => '「$t」').join()}。採用すると、別のプロジェクトとして作ります。',
                        key: const Key('review-similar-confirm'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  if (ticket.covers.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        action == 'approve'
                            ? '「${ticket.candidate.title}」の名前・別名・検索語でプロジェクトを作ります。同じ対象を指す案${ticket.covers.length}件にも、同じ採用を記録します。'
                            : '同じ対象を指す案${ticket.covers.length}件にも、同じ却下を記録します。',
                        key: const Key('review-covers-note'),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  if (folded.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        'まとめたほぼ同じ内容の候補${folded.length}件は、却下として記録します。',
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
                  const Text('これは依頼の保存です。Mac miniで判断が確定し反映されるまで、正式データは変わりません。'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('confirm-review'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                action == 'retire'
                    ? '適用停止を依頼'
                    : action == 'approve'
                    ? '採用を依頼'
                    : '却下を依頼',
              ),
            ),
          ],
        ),
      );
      if (yes != true) return;
      final saved = await c.submitReview(ticket, action);
      // 代表の判断を保存できたら、まとめた候補の却下を依頼する（1件ずつの却下と同じ依頼）。
      var foldNote = '';
      if (saved.saved && folded.isNotEmpty) {
        // 代表の依頼は保存済みなので、まとめた候補の却下に失敗しても、代表の結果は必ず示す。
        try {
          final rejected = await c.rejectReviewCandidates(folded);
          foldNote = rejected.saved == folded.length
              ? 'まとめた候補${folded.length}件の却下も保存しました。'
              : 'まとめた候補のうち${rejected.saved}件の却下を保存しました。残りは確認待ちに戻ったら、1件ずつ判断してください。';
        } catch (e) {
          foldNote =
              'まとめた候補の却下は保存できませんでした（${HubController.message(e)}）。確認待ちに戻ったら、1件ずつ判断してください。';
        }
      }
      if (mounted) {
        _update(() {
          savedId = saved.requestId;
          result = saved.saved
              ? '依頼をこの端末に保存しました。同期・Mac miniの判断待ちです。$foldNote'
              : '保存結果が不明です。再送せず、保存と反映から同じ操作の保存確認をしてください。';
        });
      }
    } catch (e) {
      if (mounted) _update(() => error = HubController.message(e));
    } finally {
      c.composing = false;
      if (mounted) _update(() => busy = false);
    }
  }

  /// ほぼ同じ内容として本体がまとめた方針の候補を分けて、確認待ちへ戻す依頼を送る。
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
              ? '「${member.title}」を分ける依頼を保存しました。Mac miniで処理されると確認待ちに戻ります。'
              : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) _update(() => error = HubController.message(e));
    } finally {
      c.composing = false;
      if (mounted) _update(() => busy = false);
    }
  }

  /// 採用した方針を「まだ有効」と確かめる。確かめた内容のhashに結び付けて依頼し、内容が変わっていれば本体が断る。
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
                    '変えたいときは適用停止するか、置き換える候補を作ってください。',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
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
              ? '「まだ有効」をこの端末に保存しました。同期・Mac miniの記録待ちです。'
              : '保存結果が不明です。再送せず、保存と反映から同じ操作の保存確認をしてください。';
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
