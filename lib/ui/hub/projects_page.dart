import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../parts.dart';
import 'goal_section.dart';
import 'home_page.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// メニューに並べるプロジェクトの数。残りは「すべて表示」から一覧の画面で開く。
const menuProjectLimit = 7;

/// メニューの「すべて表示」から開く、すべてのプロジェクトの一覧。
/// メニューには統合済みを除いた先頭の数件だけを並べるので、残りと統合済み（統合の取り消しはその画面から）をここで開く。
extension HubProjects on HubViewState {
  List<Widget> projectsView() {
    final now = DateTime.now();
    final listed = repo.orderedProjects.where((p) => !p.merged).toList();
    final pinned = [
          for (final p in listed)
            if (repo.isPinned(p.id)) p,
        ],
        active = [
          for (final p in listed)
            if (!repo.isPinned(p.id) && p.active) p,
        ],
        rest = [
          for (final p in listed)
            if (!repo.isPinned(p.id) && !p.active) p,
        ],
        merged = repo.projects.values.where((p) => p.merged).toList();
    Widget row(HubProject project) {
      final count = c.attentionCount('project:${project.id}');
      return ListTile(
        key: Key('all-project-${project.id}'),
        leading: Icon(
          project.merged
              ? Icons.call_merge
              : repo.isPinned(project.id)
              ? Icons.push_pin_outlined
              : project.active
              ? Icons.folder_outlined
              : Icons.folder_off_outlined,
          size: 20,
        ),
        title: Text(
          project.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(projectStatusLine(project, now)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 作業記録の下書きなど、そのプロジェクトの画面で判断できるもの。
            if (count > 0)
              Text(
                '判断待ち$count件',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 20),
          ],
        ),
        onTap: () => widget.onNavigate('project:${project.id}'),
      );
    }

    Iterable<Widget> group(
      String heading,
      String key,
      List<HubProject> projects, {
      String? note,
      List<Widget> extra = const [],
    }) => [
      if (projects.isNotEmpty || extra.isNotEmpty) ...[
        sectionHeading(
          '$heading（${projects.length + extra.length}件）',
          key: Key('all-projects-$key'),
          note: note,
        ),
        groupCard([for (final p in projects) row(p), ...extra]),
      ],
    ];

    return [
      title(
        'プロジェクト一覧',
        'メニューには、統合済みを除いた先頭の$menuProjectLimit件（ピン留め→進行中→休止・完了の順）を並べています。${pinned.isEmpty ? 'よく開くプロジェクトは、ピン留めするとメニューの先頭に出ます。' : 'ピン留めの順はホームの「並び替え」で変えられます。'}',
      ),
      // 作成を依頼して、定義がまだ届いていないプロジェクト。
      ...group(
        '作成を依頼中',
        'pending',
        const [],
        extra: [
          for (final pending in repo.pendingProjectCreations)
            ListTile(
              key: Key('all-pending-project-${pending.projectId}'),
              enabled: false,
              leading: const Icon(Icons.create_new_folder_outlined, size: 20),
              title: Text(pending.title),
              subtitle: Text(
                pending.state == 'accepted' ? '作成済み・同期待ち' : '作成依頼中',
              ),
            ),
        ],
      ),
      if (repo.projects.isEmpty && repo.pendingProjectCreations.isEmpty)
        Text('プロジェクトはまだありません。', style: Theme.of(context).textTheme.bodySmall),
      // 期間のある目標（複数のプロジェクトを束ねる）。目標を置く入口もここに置く。
      ...goalProjectsList(),
      ...group('ピン留め', 'pinned', pinned),
      ...group('進行中', 'active', active),
      ...group('休止・完了', 'rest', rest),
      ...group(
        '統合済み',
        'merged',
        merged,
        note: '入力は統合先のものとして読みます。統合の取り消しは、それぞれの画面から依頼できます。',
      ),
    ];
  }
}
