part of '../record_view.dart';

/// 記録の画面の「抜き書き」の欄（メモ・作業要約。訂正を見ているときは元の記録に付ける）。
extension _RecordExcerpts on RecordView {
  Widget excerptPanel(BuildContext context) {
    final repo = controller.repository;
    if (repo == null || !repo.intakeFeatures.excerpts) {
      return const SizedBox.shrink();
    }
    final root = repo.correctionChainOf(record.id)?.first ?? record;
    if (root.kind != 'memo' && root.kind != 'work-summary') {
      return const SizedBox.shrink();
    }
    final excerpts = repo.excerptsOf(root.sourceId),
        pending = repo.excerptAddRequestsFor(root.sourceId),
        busy = controller.saving || controller.loading;
    return Padding(
      key: const Key('excerpt-panel'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (excerpts.isNotEmpty)
            Text(
              '抜き書き（${excerpts.length}件）',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          for (final e in excerpts)
            excerptTile(
              context,
              e,
              removing: repo.excerptRemovalRequestIdFor(e.excerpt.id) != null,
              busy: busy,
            ),
          if (pending > 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '抜き書きの依頼が$pending件反映待ちです。',
                key: const Key('excerpt-requested'),
                style: const TextStyle(fontSize: 12),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              key: const Key('excerpt-add'),
              style: compactOutlinedStyle(context),
              icon: const Icon(Icons.format_quote_outlined, size: 18),
              label: const Text('抜き書きにする'),
              onPressed: busy
                  ? null
                  : () => pickRecordExcerpt(context, controller, root),
            ),
          ),
        ],
      ),
    );
  }

  /// 抜き書き1件（文・ひとこと・元の文が変わったか・外す）。
  Widget excerptTile(
    BuildContext context,
    ExcerptView e, {
    required bool removing,
    required bool busy,
  }) => Padding(
    key: Key('excerpt-${e.excerpt.id}'),
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(top: 2, right: 6),
          child: Icon(Icons.format_quote, size: 16),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(excerptLine(e.excerpt.quote!, 600)),
              if (e.excerpt.note != null)
                Text('— ${e.excerpt.note}', style: noteStyle(context)),
              if (e.changed)
                Text(
                  '元の記録が訂正され、この文は最新の本文にありません。',
                  key: const Key('excerpt-changed'),
                  style: noteStyle(context),
                ),
              if (removing) Text('外す依頼が反映待ちです。', style: noteStyle(context)),
            ],
          ),
        ),
        if (!removing)
          IconButton(
            key: Key('excerpt-remove-${e.excerpt.id}'),
            tooltip: '抜き書きから外す',
            icon: const Icon(Icons.close, size: 18),
            onPressed: busy
                ? null
                : () => removeExcerpt(context, controller, e.excerpt),
          ),
      ],
    ),
  );
}
