part of '../record_view.dart';

/// 記録の画面の [[ ]] リンクの欄: この記録（アイデア）を [[ ]] で指しているメモ（逆リンク）。
/// 本人がメモに書いたつながりで、AIの推定した関連ではない。本体が書く一覧（`90_system/record-links.json`）から引く。
extension _RecordBacklinks on RecordView {
  /// 本文が最新のメモ・作業要約なら、その元の記録の入力ID（本文の [[ ]] を内部リンクにするため）。
  String? get linkFrom {
    final repo = controller.repository;
    if (repo?.recordLinks == null) return null;
    final chain = repo!.correctionChainOf(record.id);
    if (chain == null ||
        chain.last.id != record.id ||
        !const ['memo', 'work-summary'].contains(chain.first.kind)) {
      return null;
    }
    return chain.first.sourceId;
  }

  Widget backlinkPanel(BuildContext context) {
    final repo = controller.repository;
    if (repo?.recordLinks == null) return const SizedBox.shrink();
    final List<HubRecord> sources;
    if (record.kind == 'idea') {
      // アイデアのIDはファイル名（20_ideas/IDEA-….md）。
      final name = record.path.split('/').last;
      sources = repo!.ideaBacklinks(
        name.endsWith('.md') ? name.substring(0, name.length - 3) : name,
      );
    } else {
      final root = repo!.correctionChainOf(record.id)?.first ?? record;
      if (root.kind != 'memo' && root.kind != 'work-summary') {
        return const SizedBox.shrink();
      }
      sources = repo.recordBacklinks(root.sourceId);
    }
    if (sources.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('record-backlinks'),
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'この${record.kind == 'idea' ? 'アイデア' : '記録'}を [[ ]] で指しているメモ（${sources.length}件）',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          for (final s in sources)
            ListTile(
              key: Key('record-backlink-${s.sourceId}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.link, size: 18),
              title: Text(
                (repo.correctionChainOf(s.id)?.last ?? s).title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(timeLabel(s.at ?? s.receivedAt)),
              onTap: () =>
                  open(context, (repo.correctionChainOf(s.id)?.last ?? s).id),
            ),
          if (repo.recordLinks!.truncated)
            Text(
              '本体の一覧が上限で切れているため、一部だけを並べています。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Text(
            '本人がメモに書いたつながりです。AIの推定した関連ではありません。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
