part of '../record_view.dart';

/// 記録の画面の、1つのメモに混ざった話を話ごとに分ける欄。
extension _RecordMemoSplit on RecordView {
  /// 見出しの「…」。話ごとに分けられるメモだけに出す。
  Widget memoMenu(BuildContext context) {
    if (controller.repository?.splittableMemo(record.id) == null) {
      return const SizedBox.shrink();
    }
    return PopupMenuButton<String>(
      key: const Key('record-menu'),
      tooltip: 'このメモの操作',
      enabled: !controller.saving && !controller.composing,
      onSelected: (_) => splitMemo(context, controller, record.id),
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'split', child: Text('話ごとに分ける')),
      ],
    );
  }

  /// 分けた・分けてできた・混ざっているかもしれないメモの案内と操作。
  Widget memoSplitPanel(BuildContext context) {
    final repo = controller.repository,
        root = repo?.correctionChainOf(record.id)?.first;
    if (repo == null || root == null || root.kind != 'memo') {
      return const SizedBox.shrink();
    }
    final id = root.sourceId,
        split = repo.memoSplits.splits[id],
        request = repo.memoSplitRequestFor(id),
        from = root.metadata['split_from'],
        original = from is Map ? from['input_id'] : null,
        mixed = repo.mixedMemos.memos.where((m) => m.inputId == id).firstOrNull,
        busy = controller.saving || controller.loading || controller.composing;
    if (split == null && request == null && original == null && mixed == null) {
      return const SizedBox.shrink();
    }
    final requested = switch (request?.action) {
      null => null,
      'split' => '話ごとに分ける依頼を保存済み（反映待ち）です。',
      'undo' => '分けるのをやめる依頼を保存済み（反映待ち）です。',
      _ => '「このままでいい」を保存済み（反映待ち）です。',
    };
    Widget link(String inputId, String? place) {
      final target = repo.inputRecord(inputId);
      return TextButton(
        key: Key('memo-split-link-$inputId'),
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          alignment: Alignment.centerLeft,
        ),
        onPressed: target == null ? null : () => open(context, target.id),
        child: Text(
          target == null
              ? '（まだ届いていません: $inputId）'
              : '${clip(target.title.replaceAll(RegExp(r'\s+'), ' '), 60)}${place == null ? '' : ' → $place'}',
          textAlign: TextAlign.left,
        ),
      );
    }

    return Padding(
      key: const Key('memo-split'),
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (split != null) ...[
            NoticeBox(
              'このメモは${split.parts.length}つに分けています。項目や件数は、分けたメモの方で数えます。直すときは分けたメモの方を直してください。',
            ),
            for (final p in split.parts)
              link(
                p.inputId,
                p.project == null ? 'プロジェクト未定' : repo.dayPlaceTitle(p.project!),
              ),
            if (request == null)
              OutlinedButton(
                key: const Key('memo-split-undo'),
                style: compactOutlinedStyle(context),
                onPressed: busy
                    ? null
                    : () => undoMemoSplit(context, controller, id),
                child: const Text('分けるのをやめる'),
              ),
          ],
          if (original is String) ...[
            Text(
              repo.hiddenBySplit(id)
                  ? '別のメモを分けてできたメモです。今は分けるのをやめているので、件数や一覧では数えません。元のメモ:'
                  : '別のメモを話ごとに分けてできたメモです。元のメモ:',
              style: const TextStyle(fontSize: 12),
            ),
            link(original, null),
          ],
          if (mixed != null && request == null) ...[
            const NoticeBox('複数の話が混ざっているかもしれません（2つ以上のプロジェクトに結び付いています）。'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  key: const Key('memo-mixed-split'),
                  style: compactOutlinedStyle(context),
                  onPressed: busy || repo.splittableMemo(record.id) == null
                      ? null
                      : () => splitMemo(context, controller, record.id),
                  child: const Text('話ごとに分ける'),
                ),
                TextButton(
                  key: const Key('memo-mixed-keep'),
                  onPressed: busy
                      ? null
                      : () => keepMixedMemo(context, controller, id),
                  child: const Text('このままでいい'),
                ),
              ],
            ),
          ],
          if (requested != null)
            fieldNote(context, requested, key: const Key('memo-split-waiting')),
        ],
      ),
    );
  }
}
