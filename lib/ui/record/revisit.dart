part of '../record_view.dart';

/// 記録の画面の「また読む日」の欄（メモ・作業要約。訂正を見ているときは元の記録に付ける）。
extension _RecordRevisit on RecordView {
  Widget revisitPanel(BuildContext context) {
    final repo = controller.repository;
    if (repo == null || !repo.intakeFeatures.revisits) {
      return const SizedBox.shrink();
    }
    final root = repo.correctionChainOf(record.id)?.first ?? record;
    if (root.kind != 'memo' && root.kind != 'work-summary') {
      return const SizedBox.shrink();
    }
    final inputId = root.sourceId,
        current = repo.revisitOf(inputId),
        pending = repo.revisitRequestIdFor(inputId) != null,
        busy = controller.saving || controller.loading,
        today = hubToday();
    final status = current == null
        ? 'また読む日は付いていません。'
        : '${current.on!.compareTo(today) <= 0 ? '読み返す日が来ています' : 'また読む日'}: ${current.on}${current.note == null ? '' : '「${current.note}」'}';
    return Padding(
      key: const Key('revisit-panel'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            status,
            key: const Key('revisit-status'),
            style: const TextStyle(fontSize: 12),
          ),
          if (pending)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                '読み返しの依頼が反映待ちです。',
                key: Key('revisit-requested'),
                style: TextStyle(fontSize: 12),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    key: const Key('revisit-set'),
                    style: compactOutlinedStyle(context),
                    icon: const Icon(Icons.event_repeat_outlined, size: 18),
                    label: Text(current == null ? 'また読む日を付ける' : '日を変える'),
                    onPressed: busy
                        ? null
                        : () => pickRecordRevisit(
                            context,
                            controller,
                            inputId,
                            root.title,
                          ),
                  ),
                  if (current != null && current.on!.compareTo(today) <= 0)
                    OutlinedButton.icon(
                      key: const Key('revisit-read'),
                      style: compactOutlinedStyle(context),
                      icon: const Icon(Icons.done, size: 18),
                      label: const Text('読んだ'),
                      onPressed: busy
                          ? null
                          : () => sendRecordRevisit(
                              context,
                              controller,
                              inputId,
                              on: null,
                              reason: 'read',
                              saved:
                                  '読んだことを保存しました。Mac miniで処理されると「今日読み返す」から外れます。',
                            ),
                    ),
                  if (current != null)
                    TextButton(
                      key: const Key('revisit-cancel'),
                      onPressed: busy
                          ? null
                          : () => sendRecordRevisit(
                              context,
                              controller,
                              inputId,
                              on: null,
                              reason: 'cancelled',
                              saved:
                                  '読み返しの予約を外す依頼を保存しました。Mac miniで処理されると反映されます。',
                            ),
                      child: const Text('予約を外す'),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
