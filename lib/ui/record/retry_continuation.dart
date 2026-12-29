part of '../record_view.dart';

/// 記録の画面の、整理のやり直しと続き（前のメモ・続き）の欄。
extension _RecordRetryContinuation on RecordView {
  /// 整理（AIの読み取り）に失敗したメモの、失敗の理由と「整理をやり直す」。
  /// 本人が頼んだ1件だけを、次の整理でもう一度試す（本体が1回だけ試し、原文は変えない）。
  Widget retryPanel(BuildContext context) {
    final repo = controller.repository;
    // 話ごとに分けたメモは整理しないので、やり直しも出さない。
    if (repo == null || repo.hiddenBySplit(record.sourceId)) {
      return const SizedBox.shrink();
    }
    final attempts = repo.failedAttemptsFor(record.sourceId);
    if (attempts == null) return const SizedBox.shrink();
    final retryable = repo.organizeRetryable(record.sourceId);
    final requested = repo.organizeRetryRequestIdFor(record.sourceId) != null,
        queued = repo.organizeRetryQueued(record.sourceId),
        supported = repo.intakeFeatures.organizeRetry,
        error = repo.organizeErrorFor(record.sourceId);
    return Padding(
      key: const Key('organize-retry-panel'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'AIが、このメモを読めませんでした（$attempts回試しました）。メモはそのまま残っています。',
            style: const TextStyle(fontSize: 12),
          ),
          if (error != null && error.isNotEmpty)
            Text(
              '理由: ${clip(error.replaceAll(RegExp(r'\s+'), ' '), 160)}',
              key: const Key('organize-error'),
              style: const TextStyle(fontSize: 12),
            ),
          if (requested || queued)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                queued
                    ? 'Mac miniが受け取りました。次に動いたときに、もう一度読みます。'
                    : 'もう一度読んでもらうよう頼みました（反映待ち）。',
                key: const Key('organize-retry-requested'),
                style: const TextStyle(fontSize: 12),
              ),
            )
          else if (supported && !retryable)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '編集した（または編集の反映を待っている）メモは、編集した後の文をAIが読みます。',
                key: Key('organize-retry-superseded'),
                style: TextStyle(fontSize: 12),
              ),
            )
          else if (supported)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: OutlinedButton.icon(
                key: const Key('organize-retry'),
                icon: const Icon(Icons.refresh),
                label: const Text('もう一度読んでもらう'),
                onPressed: controller.saving
                    ? null
                    : () async {
                        try {
                          final result = await controller.requestOrganizeRetry(
                            record.sourceId,
                          );
                          if (context.mounted) {
                            notice(
                              context,
                              result.saved
                                  ? 'もう一度読んでもらうよう頼みました。Mac miniが次に動いたときに読みます。'
                                  : '保存できたか確かめられません。「反映待ち」で確かめてください。',
                            );
                          }
                        } catch (e) {
                          if (context.mounted) {
                            notice(context, HubController.message(e));
                          }
                        }
                      },
              ),
            ),
        ],
      ),
    );
  }

  /// 続き。前のメモとこのメモの続きをたどり、このメモの続きを書ける（訂正とは別に、前のメモを残したまま追記する）。
  Widget continuationPanel(BuildContext context) {
    final repo = controller.repository;
    final chain = repo?.correctionChainOf(record.id);
    if (repo == null || chain == null) return const SizedBox.shrink();
    final root = chain.first;
    if (root.kind != 'memo' && root.kind != 'work-summary') {
      return const SizedBox.shrink();
    }
    final previous = repo.previousOf(root),
        missing = root.metadata['continues_input_id'],
        later = repo.continuationsOf(root.sourceId);
    // 続きを書く操作は訂正の欄に並べるので、ここには前のメモと続きがあるときだけ出す。
    if (previous == null && missing == null && later.isEmpty) {
      return const SizedBox.shrink();
    }
    Widget link(HubRecord r) => TextButton(
      key: Key('continuation-${r.sourceId}'),
      style: TextButton.styleFrom(
        padding: EdgeInsets.zero,
        alignment: Alignment.centerLeft,
      ),
      onPressed: () => open(context, r.id),
      child: Text(
        '${timeLabel(r.at)} ${clip(r.title.replaceAll(RegExp(r'\s+'), ' '), 60)}',
        textAlign: TextAlign.left,
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (previous != null) ...[
            const Text('前のメモ', style: TextStyle(fontSize: 12)),
            link(previous),
          ] else if (missing is String)
            Text(
              '前のメモ（$missing）はまだ届いていません。',
              style: const TextStyle(fontSize: 12),
            ),
          if (later.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('続き（${later.length}件）', style: const TextStyle(fontSize: 12)),
            for (final r in later) link(r),
          ],
        ],
      ),
    );
  }

  /// 項目についてのメモで選んだ項目。今の項目に結び付いていれば、その文を示し、押すと項目の詳細を開く。
  /// 結び付いていない（一覧から外れた）ときは、書いたときの項目の文を示す。
  Widget aboutItemPanel(BuildContext context) {
    final repo = controller.repository,
        root = repo?.correctionChainOf(record.id)?.first,
        about = root?.metadata['about_item'];
    if (repo == null || root == null || about is! Map) {
      return const SizedBox.shrink();
    }
    final found = repo.itemOfNote(root.sourceId);
    final text = found?.item.text ?? about['text'],
        section = found?.item.section ?? about['section'];
    if (text is! String) return const SizedBox.shrink();
    final label =
        '${section == 'open' ? 'まだ決めていないこと' : '次の一手'}「${clip(text.replaceAll(RegExp(r'\s+'), ' '), 80)}」';
    return Padding(
      key: const Key('record-about-item'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('この項目についてのメモ', style: TextStyle(fontSize: 12)),
          if (found != null && onItem != null)
            TextButton(
              key: const Key('record-about-item-open'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
              ),
              onPressed: () => onItem!(found.scope, found.item),
              child: Text(label, textAlign: TextAlign.left),
            )
          else
            Text(
              found == null ? '$label（今の項目の一覧では見つかりませんでした）' : label,
              style: const TextStyle(fontSize: 13),
            ),
        ],
      ),
    );
  }
}
