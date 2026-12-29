import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../labels.dart';
import '../markdown_view.dart';
import '../save_checks.dart';
import 'flow_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'weekly_page.dart';

/// 「この7日間」の画面。週次レビューの入口、増えた項目と片付けた項目、本体が作ったふりかえり（REVIEW.md）を並べる。
extension HubDigest on HubViewState {
  /// 先頭に置く、週次レビューを始める（続きから再開する）入口。本体が対応していなければ出さない。
  Widget? weeklyEntry() {
    final review = repo.weeklyReview;
    if (review == null && !repo.intakeFeatures.weeklyReview) return null;
    final today = hubToday(),
        progress = c.weeklyProgress,
        due = review?.due(today) ?? true;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Card(
        child: ListTile(
          key: const Key('digest-weekly'),
          leading: Icon(
            Icons.fact_check_outlined,
            color: due ? Theme.of(context).colorScheme.primary : null,
          ),
          title: Text(
            progress != null
                ? '週次レビューを続きから再開（${weeklyStepLabels[progress.step]}）'
                : '週次レビューを始める',
          ),
          subtitle: Text(
            '${weeklyLastLine(review, today)}確認する候補・プロジェクト未定の行動・進行中のプロジェクト・止まっているもの・返事待ち・期日・いつかやるを、順に点検します。',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => widget.onNavigate('weekly'),
        ),
      ),
    );
  }

  List<Widget> digestView() {
    final digest = repo.digestDocument, weekly = weeklyEntry();
    if (digest == null) {
      return [
        title('この7日間', 'Mac miniがふりかえりを作ると、ここに表示されます。'),
        ?weekly,
        const Text('ふりかえりはまだ生成されていません。'),
      ];
    }
    return [
      title(
        'この${digest.periodDays ?? 7}日間',
        '生成: ${timeLabel(digest.generatedAt)} · 読み込み: ${timeLabel(repo.snapshot.loadedAt)}',
      ),
      ?weekly,
      ...flowSection(),
      for (final warning in digest.warnings)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NoticeBox(warning),
        ),
      const SizedBox(height: 4),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: SafeMarkdown(
            key: const Key('digest-body'),
            text: digest.body,
            sourcePath: 'REVIEW.md',
            controller: c,
            onRecord: open,
          ),
        ),
      ),
    ];
  }
}
