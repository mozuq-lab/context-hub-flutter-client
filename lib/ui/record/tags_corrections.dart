part of '../record_view.dart';

/// 記録の画面の、本文に書いた #タグ と原文の訂正の欄。
extension _RecordTagsCorrections on RecordView {
  /// 本文に書いた #タグ。押すと、そのタグで絞り込んだ検索を開く。タグを拾わない種類の記録やタグのない本文では出さない。
  Widget tagPanel(BuildContext context) {
    final tags = controller.repository?.tagsOf(record) ?? const <String>[];
    if (tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        key: const Key('record-tags'),
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final tag in tags)
            ActionChip(
              key: Key('record-tag-${tagKey(tag)}'),
              avatar: const Icon(Icons.tag, size: 16),
              label: Text(tag),
              tooltip: '#$tag の記録を探す',
              // メモの入力の途中（入力画面から開いた記録）は、入力を閉じずに検索へ移れないので押せなくする。
              onPressed: controller.composing
                  ? null
                  : () => controller.searchByTag(tagKey(tag)),
            ),
        ],
      ),
    );
  }

  /// 原文の訂正。最新の訂正に対して書き、反映待ちの間は重ねて訂正しない。
  Widget correctionPanel(BuildContext context) {
    final repo = controller.repository;
    final chain = repo?.correctionChainOf(record.id);
    if (repo == null || chain == null) return const SizedBox.shrink();
    // 話ごとに分けている元のメモと、分けるのをやめたメモは直せない（本体が断る。数えている方のメモを直す）。
    // 訂正があるときの案内と、最新の訂正を開く操作は残す（分けたのは最新の訂正の本文なので）。
    final latest = chain.last,
        hidden = repo.hiddenBySplit(chain.first.sourceId);
    if (hidden && latest.id == record.id) return const SizedBox.shrink();
    final requestId = repo.correctionRequestIdFor(record.id),
        waiting = repo.pendingEditOf(record.id),
        editable = waiting != null && controller.canEditPending(waiting);
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (latest.id != record.id)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBox(
                hidden
                    ? 'このメモは編集されています（最新の文: ${latest.sourceId}）。'
                    : 'このメモは編集されています（最新の文: ${latest.sourceId}）。編集は最新の文に対して行います。',
              ),
            ),
          if (requestId != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBox(
                chain.first.kind == 'action'
                    ? '次の一手の文面の直しを送りました。Mac miniに届くまで、現状の次の一手は直す前の文面のままです（$requestId）。'
                    : '編集を送りました。Mac miniに届いてAIが読み取るまで、要約は編集する前の内容のままです（$requestId）。',
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!hidden)
                OutlinedButton.icon(
                  key: const Key('write-correction'),
                  style: compactOutlinedStyle(context),
                  icon: const Icon(Icons.edit_note, size: 18),
                  label: const Text('編集'),
                  onPressed:
                      controller.saving ||
                          controller.composing ||
                          (requestId != null && !editable)
                      ? null
                      // 反映待ちの編集は、受け取られる前なら、その文から書き直せる。
                      : editable
                      ? () => showPendingEdit(context, controller, waiting)
                      : () => showCorrection(
                          context,
                          controller,
                          record.id,
                          latest,
                        ),
                ),
              // 続きを書く操作も、訂正と同じ行に並べる（前のメモ・続きのリンクは下の続きの欄に出す）。
              if (!hidden &&
                  repo.intakeFeatures.continues &&
                  (chain.first.kind == 'memo' ||
                      chain.first.kind == 'work-summary'))
                OutlinedButton.icon(
                  key: const Key('write-continuation'),
                  style: compactOutlinedStyle(context),
                  icon: const Icon(Icons.subdirectory_arrow_right, size: 18),
                  label: const Text('続きを書く'),
                  onPressed: controller.saving || controller.composing
                      ? null
                      : () => showCapture(
                          context,
                          controller,
                          continues: chain.first,
                        ),
                ),
              if (latest.id != record.id)
                TextButton(
                  onPressed: () => open(context, latest.id),
                  child: const Text('最新の文を開く'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
