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
    final requestId = repo.correctionRequestIdFor(record.id);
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
                    ? 'この記録には新しい訂正があります（${latest.sourceId}）。'
                    : 'この記録には新しい訂正があります（${latest.sourceId}）。訂正は最新の本文に対して書きます。',
              ),
            ),
          if (requestId != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: NoticeBox(
                chain.first.kind == 'action'
                    ? '行動の文面の訂正を送りました。Mac miniに届くまで、現状の次の一手は直す前の文面のままです（$requestId）。'
                    : '訂正を送りました。Mac miniに届いてAIが読み取るまで、要約は訂正前の内容のままです（$requestId）。',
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
                  label: Text(
                    chain.first.kind == 'action' ? '行動の文面を直す' : '訂正を書く',
                  ),
                  onPressed:
                      requestId != null ||
                          controller.saving ||
                          controller.composing
                      ? null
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
                  child: const Text('最新の訂正を開く'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
