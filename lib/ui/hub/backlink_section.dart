import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../labels.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// プロジェクト・人の画面の「[[ ]] で指しているメモ」（本人がメモに `[[名前]]` と書いたもの。本体の
/// `90_system/record-links.json`から引く）。件数を見出しに出し、開くと新しい順に並べる。AIの推定した関連ではない。
extension HubBacklinks on HubViewState {
  List<Widget> backlinkSection(List<HubRecord> sources, {required String tag}) {
    if (repo.recordLinks == null || sources.isEmpty) return const [];
    return [
      Card(
        key: Key('backlinks-$tag'),
        child: ExpansionTile(
          leading: const Icon(Icons.link),
          title: Text('[[ ]] で指しているメモ（${sources.length}件）'),
          subtitle: const Text('本人がメモに書いたつながりです。AIの推定した関連ではありません。'),
          children: [
            for (final s in sources)
              ListTile(
                key: Key('backlink-$tag-${s.sourceId}'),
                dense: true,
                title: Text(
                  (repo.correctionChainOf(s.id)?.last ?? s).title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(timeLabel(s.at ?? s.receivedAt)),
                onTap: () => open((repo.correctionChainOf(s.id)?.last ?? s).id),
              ),
            if (repo.recordLinks!.truncated)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Text(
                  '本体の一覧が上限で切れているため、一部だけを並べています。',
                  style: TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
    ];
  }
}
