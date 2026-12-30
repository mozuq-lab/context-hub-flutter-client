import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/recent_store.dart';
import '../labels.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import '../notice.dart';
import 'item_detail_page.dart';

/// 最近開いたもの（プロジェクト・人・記録・項目の詳細・日付から振り返るの日）。端末内の履歴から並べる。
/// 開くときは今のVaultで引き直し、見つからないもの・統合されたもの・片付いたものはそのことを示す。
extension HubRecents on HubViewState {
  static const _kindLabels = {
    'project': 'プロジェクト',
    'person': '人',
    'record': '記録',
    'item': '項目',
    'day': '日付',
  };
  static const _kindIcons = {
    'project': Icons.folder_outlined,
    'person': Icons.person_outline,
    'record': Icons.description_outlined,
    'item': Icons.check_box_outline_blank,
    'day': Icons.calendar_today_outlined,
  };

  /// 検索欄が空のときに出す件数。
  static const searchShown = 5;

  List<Widget> recentsView() {
    final items = c.recents;
    return [
      title(
        '最近開いたもの',
        'この端末で開いたプロジェクト・人・記録・項目・日付を、新しい順に${RecentStore.maxItems}件まで残します。ほかの端末とはそろえません。',
      ),
      if (items.isEmpty)
        const Text('まだありません。開いた画面がここに並びます。', key: Key('recents-empty'))
      else ...[
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const Key('recents-clear'),
            onPressed: _clearRecents,
            icon: const Icon(Icons.delete_sweep_outlined, size: 18),
            label: const Text('すべて消す'),
          ),
        ),
        for (final e in items) recentRow(e, removable: true),
      ],
    ];
  }

  /// 検索欄が空のときに、検索の前に出す最近開いたもの。なければ何も出さない。
  List<Widget> recentsForSearch() {
    final items = c.recents;
    if (items.isEmpty) return const [];
    return [
      sectionHeading(
        '最近開いたもの',
        key: const Key('search-recents'),
        trailing: [
          // 件数が少なくても出す（履歴から外す・消すのは、その画面で行う）。
          TextButton(
            key: const Key('search-recents-all'),
            onPressed: () => widget.onNavigate('recents'),
            child: Text(
              items.length > searchShown
                  ? 'すべて表示（${items.length}件）'
                  : '一覧を開く・消す',
            ),
          ),
        ],
      ),
      for (final e in items.take(searchShown)) recentRow(e),
      const SizedBox(height: 16),
    ];
  }

  /// 今のVaultでの様子。開けないならnull（見つからない）。
  ({String? note, VoidCallback open})? _resolve(RecentEntry e) {
    switch (e.kind) {
      case 'project':
        final project = repo.projects[e.id];
        if (project == null) return null;
        final into = project.mergedInto == null
            ? null
            : repo.projects[project.mergedInto!];
        // 統合されたプロジェクトは統合先を開く（統合先が見つからなければ統合元の画面）。
        return (
          note: project.merged
              ? into == null
                    ? '統合済み'
                    : '統合済み（${into.title}へ）'
              : project.lifecycle != 'active'
              ? project.lifecycleLabel
              : null,
          open: () => widget.onNavigate('project:${into?.id ?? project.id}'),
        );
      case 'person':
        if (repo.people[e.id] == null) return null;
        return (note: null, open: () => widget.onNavigate('person:${e.id}'));
      case 'record':
        if (repo.records[e.id] == null) return null;
        return (note: null, open: () => open(e.id));
      case 'item':
        final split = RecentEntry.splitItem(e.id);
        final item = split == null
            ? null
            : (repo.itemsOf(split.scope) ?? const <NowItemRef>[])
                  .where((i) => i.key == split.key)
                  .firstOrNull;
        if (item == null) return null;
        return (
          note: item.resolved ? '片付けたこと' : null,
          open: () => openItemDetail(split!.scope, item),
        );
      case 'day':
        return (
          note: null,
          open: () {
            refresh(() {
              daySpan = DaySpan.day;
              dayDate = e.id;
              dayMonth = e.id.substring(0, 7);
            });
            widget.onNavigate('days');
          },
        );
    }
    return null;
  }

  /// 最近開いたもの1件の行。見つからないものは押せない行にして、外す操作だけを出す。
  Widget recentRow(RecentEntry e, {bool removable = false}) {
    final resolved = _resolve(e);
    final kind = _kindLabels[e.kind] ?? '';
    final subtitle = [
      kind,
      if (resolved == null) '見つかりません' else ?resolved.note,
      '${timeLabel(e.at)}に開いた',
    ].join('・');
    return ListTile(
      key: Key('recent-${e.kind}-${e.id}'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(_kindIcons[e.kind], size: 20),
      title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      enabled: resolved != null,
      onTap: resolved?.open,
      trailing: removable || resolved == null
          ? IconButton(
              key: Key('recent-forget-${e.kind}-${e.id}'),
              tooltip: '履歴から外す',
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => guarded(context, () => c.forgetRecent(e)),
            )
          : null,
    );
  }

  Future<void> _clearRecents() async {
    final ok = await confirmAction(
      'この端末の「最近開いたもの」を消しますか？',
      'Vaultの記録は変わりません。',
      '消す',
    );
    if (ok && mounted) await guarded(context, c.clearRecents);
  }
}
