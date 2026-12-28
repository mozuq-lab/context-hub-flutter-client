part of '../record_view.dart';

/// 記録の画面の、メモに添えたファイルと資料棚の欄。
extension _RecordAttachmentsReferences on RecordView {
  /// メモに添えたファイル（PDF・画像など）。訂正を見ているときも元のメモのファイルを示す。
  Widget attachmentPanel(BuildContext context) {
    final root =
        controller.repository?.correctionChainOf(record.id)?.first ?? record;
    final file = root.attachment;
    if (file == null) return const SizedBox.shrink();
    final image = HubImageSource.file(controller, file);
    return Padding(
      key: const Key('record-attachment'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              const Icon(Icons.attach_file, size: 18),
              Text('添えたファイル: ${file.label}'),
              if (controller.access.attachmentsSupported)
                OutlinedButton(
                  key: const Key('record-attachment-open'),
                  style: compactOutlinedStyle(context),
                  onPressed: () => openHubFile(context, controller, file),
                  child: const Text('開く'),
                ),
            ],
          ),
          if (image != null) ...[
            const SizedBox(height: 8),
            HubImage(controller: controller, source: image),
          ],
        ],
      ),
    );
  }

  /// 資料棚に載っているか、と資料に加える・名前を変える・外す・戻す操作。資料の一覧を書く本体にだけ出す。
  Widget referencePanel(BuildContext context) {
    final repo = controller.repository;
    if (repo == null || repo.referenceIndex == null) {
      return const SizedBox.shrink();
    }
    // 訂正を見ているときも、資料の記録は元の入力に付ける。
    final root = repo.correctionChainOf(record.id)?.first ?? record;
    if (root.kind != 'memo' && root.kind != 'work-summary') {
      return const SizedBox.shrink();
    }
    final inputId = root.sourceId;
    final entry = repo.referenceEntryOf(inputId);
    // 話ごとに分けたメモは資料に足せない（載ったままなら、外せるように残す）。
    if (entry == null && repo.hiddenBySplit(inputId)) {
      return const SizedBox.shrink();
    }
    final removed = entry == null ? repo.removedReferenceOf(inputId) : null,
        pending = repo.referenceRequestIdFor(inputId) != null,
        editable = repo.intakeFeatures.references && !controller.saving;
    final status = entry != null
        ? '資料棚にあります: ${entry.label}${entry.addedByPerson ? '' : '（AIが参考資料と読み取り）'}'
        : removed != null
        ? '資料棚から外しています。'
        : '資料棚にはありません。';
    return Padding(
      key: const Key('reference-panel'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status,
            key: const Key('reference-status'),
            style: const TextStyle(fontSize: 12),
          ),
          if (pending)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '資料棚への依頼が反映待ちです。',
                key: Key('reference-requested'),
                style: TextStyle(fontSize: 12),
              ),
            )
          else if (repo.intakeFeatures.references)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (entry == null && removed == null)
                    OutlinedButton.icon(
                      key: const Key('reference-add'),
                      style: compactOutlinedStyle(context),
                      icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: const Text('資料に加える'),
                      onPressed: editable
                          ? () => renameReference(
                              context,
                              controller,
                              inputId,
                              adding: true,
                            )
                          : null,
                    ),
                  if (removed != null)
                    OutlinedButton.icon(
                      key: const Key('reference-restore'),
                      style: compactOutlinedStyle(context),
                      icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                      label: const Text('資料棚に戻す'),
                      onPressed: editable
                          ? () => sendReferenceMark(
                              context,
                              controller,
                              inputId,
                              'add',
                              title: removed.title,
                              done: '資料棚に戻す依頼をしました。',
                            )
                          : null,
                    ),
                  if (entry != null) ...[
                    OutlinedButton.icon(
                      key: const Key('reference-rename'),
                      style: compactOutlinedStyle(context),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('資料の名前を変える'),
                      onPressed: editable
                          ? () => renameReference(
                              context,
                              controller,
                              inputId,
                              current: entry.title,
                              aiSummary: entry.aiSummary,
                            )
                          : null,
                    ),
                    OutlinedButton.icon(
                      key: const Key('reference-remove'),
                      style: compactOutlinedStyle(context),
                      icon: const Icon(
                        Icons.bookmark_remove_outlined,
                        size: 18,
                      ),
                      label: const Text('資料棚から外す'),
                      onPressed: editable
                          ? () => removeReference(
                              context,
                              controller,
                              inputId,
                              entry.label,
                            )
                          : null,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
