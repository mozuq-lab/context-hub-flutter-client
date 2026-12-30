import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart' show nextMarked;
import '../../core/repository.dart';
import '../dialogs/pin_order_dialog.dart';
import '../dialogs/project_create_dialog.dart';
import '../labels.dart';
import '../look/look.dart';
import '../notice.dart';
import '../parts.dart';
import 'columns.dart';
import 'goal_section.dart';
import 'hub_view.dart';
import 'next_add.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'screen_head.dart';

/// 「プロジェクト」の画面。すべてのプロジェクトの一覧と、期間のある目標。
///
/// 並びは、領域を付けていれば本人の語彙の順に領域ごと（本体のHOMEと同じ）、付けていなければ、ピン留め・進行中・休んでいるもの。
/// 統合済みは最後にまとめる（統合の取り消しは、それぞれの画面から）。
extension HubProjects on HubViewState {
  Widget projectsScreen(List<Widget> notices) {
    final look = HubLook.of(context), today = hubToday();
    List<Widget> goals({required bool pane}) => [
      for (final part in goalList(pane: pane)) nextInset(part),
    ];
    return columns(
      at: 'projects',
      rows: const [],
      notices: notices,
      middle: (frame) {
        final aims = frame.wide ? const <Widget>[] : goals(pane: false);
        return [
          nextInset(
            screenHead(
              'プロジェクト',
              count: '${repo.projects.values.where((p) => !p.merged).length}件',
            ),
          ),
          if (aims.isNotEmpty) screenPart('goals', aims, gap: 20),
          for (final part in _projectParts()) nextInset(part),
        ];
      },
      side: ({required roomy}) => sidePane(
        null,
        today: today,
        roomy: roomy,
        idleLabel: '目標',
        idle: () => nextStack([
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: goals(pane: true),
          ),
          nextInset(
            Text(
              // 窓の幅が狭いときは、左の並びにプロジェクトの名前を出さない。
              'ピン留めしたプロジェクトは、${roomy ? 'この一覧と左の並び' : 'この一覧'}の先頭に並びます'
              '${c.preferenceSyncEnabled ? '。好みをそろえている、ほかの端末でも同じです。' : '（この端末だけの並びです）。'}',
              style: look.noteStyle,
            ),
          ),
        ], gap: 28),
      ),
    );
  }

  List<Widget> _projectParts() {
    final now = DateTime.now(),
        small = Theme.of(context).textTheme.bodySmall,
        // 進行中のものは、左の並びと同じ順（ピン留め、最近動いた順）に並べる。
        listed = [
          ...repo.actionableProjects.where((p) => !p.merged),
          ...repo.orderedProjects.where((p) => !p.active && !p.merged),
        ],
        merged = repo.projects.values.where((p) => p.merged).toList(),
        pending = repo.pendingProjectCreations,
        // 件数と行の両方に使うので、1回だけ求める。統合済みのプロジェクトは変化の印を出さないので、件数にも数えない。
        changes = {
          for (final p in listed) p.id: c.changesSince(p),
        },
        changed = changes.values.where((v) => v?.isEmpty == false).length,
        pinned = listed.where((p) => repo.isPinned(p.id)).length;
    Iterable<Widget> group(
      String key,
      String heading,
      Iterable<HubProject> projects, {
      String? note,
      List<Widget> extra = const [],
      List<Widget> trailing = const [],
    }) => projects.isEmpty && extra.isEmpty
        ? const []
        : [
            sectionTitle(
              context,
              '$heading（${projects.length + extra.length}件）',
              key: Key(key),
              note: note,
              trailing: trailing,
            ),
            groupCard([
              for (final p in projects) _projectRow(p, now, changes[p.id]),
              ...extra,
            ]),
          ];
    final reorder = TextButton(
      key: const Key('reorder-pins'),
      onPressed: _reorderPins,
      child: const Text('並び替え'),
    );
    final areas = !repo.usesAreas
        ? const <String?>[]
        : orderAreas(listed.map((p) => p.area), repo.areaVocabulary);
    final filter =
        areas.contains(areaFilter) ||
            (areaFilter == noAreaLabel && areas.contains(null))
        ? areaFilter
        : null;
    return [
      if (changed > 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '前回見てから変化のあったプロジェクト $changed件',
                key: const Key('projects-changes'),
                style: small?.copyWith(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              TextButton(
                key: const Key('mark-all-seen'),
                onPressed: _markAllSeen,
                child: const Text('すべて見たことにする'),
              ),
            ],
          ),
        ),
      // 作成を依頼して、定義がまだ届いていないプロジェクト。
      ...group(
        'all-projects-pending',
        '作成を依頼中',
        const [],
        extra: [
          for (final p in pending)
            ListTile(
              key: Key('all-pending-project-${p.projectId}'),
              enabled: false,
              leading: const Icon(Icons.create_new_folder_outlined, size: 20),
              title: Text(p.title),
              subtitle: Text(p.state == 'accepted' ? '作成済み・同期待ち' : '作成依頼中'),
            ),
        ],
      ),
      if (repo.projects.isEmpty && pending.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            'プロジェクトはまだありません。メモは、プロジェクトを決めずに書けます。',
            key: const Key('projects-empty'),
            style: small,
          ),
        ),
      if (areas.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      key: const Key('area-filter-all'),
                      label: const Text('すべての領域'),
                      selected: filter == null,
                      onSelected: (_) => refresh(() => areaFilter = null),
                    ),
                    for (final a in areas)
                      ChoiceChip(
                        key: Key('area-filter-${a ?? noAreaLabel}'),
                        label: Text(a ?? noAreaLabel),
                        selected: filter == (a ?? noAreaLabel),
                        onSelected: (_) =>
                            refresh(() => areaFilter = a ?? noAreaLabel),
                      ),
                  ],
                ),
              ),
              if (pinned > 1) reorder,
            ],
          ),
        ),
        for (final a in areas)
          if (filter == null || filter == (a ?? noAreaLabel))
            ...group(
              'area-heading-${a ?? noAreaLabel}',
              a ?? noAreaLabel,
              listed.where((p) => p.area == a),
            ),
      ] else ...[
        ...group(
          'all-projects-pinned',
          'ピン留め',
          listed.where((p) => repo.isPinned(p.id)),
          trailing: [if (pinned > 1) reorder],
        ),
        ...group(
          'all-projects-active',
          '進行中',
          listed.where((p) => !repo.isPinned(p.id) && p.active),
        ),
        ...group(
          'all-projects-rest',
          '休んでいるもの・終わったもの',
          listed.where((p) => !repo.isPinned(p.id) && !p.active),
        ),
      ],
      const SizedBox(height: 8),
      plusLine(
        '新しいプロジェクトを作る',
        key: const Key('new-project'),
        onPressed:
            !c.loading &&
                !c.saving &&
                c.error == null &&
                c.captureWarning == null
            ? () => showProjectCreate(context, c)
            : null,
      ),
      ...group(
        'all-projects-merged',
        '統合済み',
        merged,
        note: '入力は統合先のものとして読みます。統合の取り消しは、それぞれの画面から依頼できます。',
      ),
    ];
  }

  /// プロジェクトの1行。先頭の次の一手、状態、前回見てからの変化を添える。
  Widget _projectRow(
    HubProject project,
    DateTime now,
    ProjectChanges? changes,
  ) {
    final theme = Theme.of(context),
        pinned = repo.isPinned(project.id),
        change = changeLabel(changes);
    final next = project.merged ? null : _leadingAction(project, hubToday(now));
    return ListTile(
      key: Key('all-project-${project.id}'),
      contentPadding: const EdgeInsets.fromLTRB(16, 2, 6, 2),
      title: Text(project.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (next != null)
            Text(next, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(
            [
              projectStatusLine(project, now),
              if (project.drafts.isNotEmpty)
                'コミット履歴の下書き ${project.drafts.length}件',
            ].join(' · '),
            key: Key('project-status-${project.id}'),
            style: theme.textTheme.bodySmall,
          ),
          if (change != null)
            Text(
              change,
              key: Key('project-changes-${project.id}'),
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.primary,
              ),
            ),
        ],
      ),
      trailing: project.merged
          ? const Icon(Icons.call_merge, size: 20)
          : IconButton(
              key: Key('pin-${project.id}'),
              tooltip: pinned ? 'ピン留めを外す' : 'ピン留めして先頭に並べる',
              isSelected: pinned,
              onPressed: () => togglePin(project),
              icon: Icon(
                Icons.push_pin_outlined,
                size: 18,
                semanticLabel: project.title,
              ),
              selectedIcon: Icon(
                Icons.push_pin,
                size: 18,
                semanticLabel: project.title,
              ),
            ),
      onTap: () => widget.onNavigate('project:${project.id}'),
    );
  }

  /// プロジェクトの行に添える、先頭の次の一手。自分のやること（足したばかりのものが先）がなければ、AIが拾った候補を、
  /// 候補と分かるように出す（見分け方は「次の一手」と同じ[nextMarked]）。返事待ちの行は、自分では進められないので出さない。
  String? _leadingAction(HubProject project, String today) {
    if (project.pendingActions.firstOrNull case final added?) {
      return '${added.text}（反映待ち）';
    }
    final picked = c.today.keys;
    bool own(NowItemRef? item) => item != null && nextMarked(item, picked);
    final rows = project.activeEntries('next'),
        entry =
            rows.where((e) => own(project.itemOf(e))).firstOrNull ??
            rows.firstOrNull,
        item = entry == null ? null : project.itemOf(entry);
    // 項目の一覧を書かない前の本体では、NOWの行をそのまま出す。
    if (item == null) return entry?.text;
    return [
      own(item) ? item.shown : '候補: ${item.shown}',
      if (item.due case final due?) '期日 ${nextDate(due, today)}',
    ].join(' · ');
  }

  /// 状態と、最後に動いてからの日数を1行で示す。
  String projectStatusLine(HubProject project, DateTime now) {
    final target = project.mergeTarget;
    if (target != null) {
      return '統合済み（統合先: ${repo.projects[target]?.title ?? target}）';
    }
    final days = project.daysSinceEvidence(now),
        routine = project.daysSinceRoutine(now);
    return [
      project.lifecycleLabel +
          (project.lifecycle == project.status ? '' : '（${project.status}）'),
      days == null ? 'メモはまだありません' : '最後のメモから$days日',
      // 定例の回を完了しているプロジェクトは、止まっている日数をそこから数える。
      if (routine != null) '繰り返しの完了から$routine日',
      if (project.stale(now)) '止まっている（$projectStaleDays日超）',
    ].join(' · ');
  }

  /// プロジェクトをピン留めする、または外す（この端末の並びだけ。Vaultには書かない）。
  Future<void> togglePin(HubProject project) async {
    try {
      await c.setPinned(project.id, !repo.isPinned(project.id));
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  Future<void> _reorderPins() => showDialog<void>(
    context: context,
    builder: (_) => PinOrderDialog(controller: c),
  );

  Future<void> _markAllSeen() async {
    try {
      await c.markAllSeen();
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
