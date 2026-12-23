import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/milestones_dialog.dart';
import '../notice.dart';
import '../parts.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

/// プロジェクトの節目（本人が置く区切り）と、次の一手・未解決の振り分け。
/// プロジェクトの画面の欄と、行の「…」の操作・行の下の表示。
extension HubMilestones on HubViewState {
  /// 節目に振り分けられる（または振り分けてある）項目か。統合済みのプロジェクトと片付いた項目には出さない。
  bool milestoneAvailable(HubProject project, NowItemRef item) =>
      repo.intakeFeatures.itemMilestones &&
      !project.merged &&
      !item.resolved &&
      (repo.milestonesOf(project.id)?.milestones.isNotEmpty ?? false);

  /// 「…」に並べる、節目への振り分けの操作。依頼が反映待ちの間は出さない。
  List<ItemAction> milestoneMenu(
    HubProject project,
    NowItemRef item,
    String tag,
  ) {
    if (!milestoneAvailable(project, item) ||
        repo.itemMilestoneRequestIdFor(item.key) != null ||
        repo.milestonesRequestIdFor(project.id) != null) {
      return const [];
    }
    final open = repo
        .milestonesOf(project.id)!
        .milestones
        .where((m) => !m.passed && m.id != item.milestoneId);
    // 今の並びにある節目に入っているときだけ、移す・外すを出す（外した節目を指す古い印には出さない）。
    final inMilestone = repo.milestoneOfItem(project.id, item) != null;
    return [
      if (open.isNotEmpty)
        ItemAction(
          ItemOp.milestone,
          key: Key('milestone-item-$tag'),
          run: () => milestoneItem(project, item),
          label: inMilestone ? '別の節目へ移す' : '節目に入れる',
        ),
      if (inMilestone)
        ItemAction(
          ItemOp.milestoneClear,
          key: Key('milestone-item-clear-$tag'),
          run: () => _sendItemMilestone(
            project.id,
            item,
            null,
            saved: '節目から外す依頼を保存しました。Mac miniで処理されると反映されます。',
          ),
          label: '節目から外す',
        ),
    ];
  }

  /// 行の下に添える、入れた節目（今の節目なら添える）。依頼が反映待ちならそのことを示す。
  Widget milestoneLine(HubProject project, NowItemRef item) {
    final tag = item.key.substring(0, 12);
    if (repo.itemMilestoneRequestIdFor(item.key) != null) {
      return Padding(
        key: Key('milestone-pending-$tag'),
        padding: const EdgeInsets.only(top: 2),
        child: Text('節目への振り分けを依頼済み（反映待ち）', style: noteStyle(context)),
      );
    }
    final m = repo.milestoneOfItem(project.id, item);
    if (m == null) return const SizedBox.shrink();
    final current = repo.milestonesOf(project.id)?.current?.id == m.id;
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      key: Key('milestone-label-$tag'),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.flag_outlined, size: 14, color: style?.color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              '節目: ${m.title}${current ? '（今の節目）' : ''}',
              style: style,
            ),
          ),
        ],
      ),
    );
  }

  /// プロジェクトの画面の節目の欄（今の節目までの残りと並び、編集の操作）。節目がなく、本体が対応していなければ出さない。
  Widget milestonesPanel(HubProject project, bool editable) {
    final supported = repo.intakeFeatures.milestones;
    final list = repo.milestonesOf(project.id);
    final milestones = list?.milestones ?? const <Milestone>[];
    if (milestones.isEmpty && !supported) return const SizedBox.shrink();
    final pending = repo.milestonesRequestIdFor(project.id) != null;
    final edit = supported && !project.merged
        ? TextButton.icon(
            key: const Key('project-milestones-edit'),
            onPressed: editable && !pending
                ? () => editMilestones(project)
                : null,
            icon: const Icon(Icons.flag_outlined, size: 16),
            label: Text(milestones.isEmpty ? '節目を置く' : '節目を編集'),
          )
        : null;
    if (milestones.isEmpty) {
      return Padding(
        key: const Key('project-milestones'),
        padding: const EdgeInsets.only(bottom: 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text(
              pending ? '節目: 依頼済み（反映待ち）' : '節目: なし',
              key: const Key('project-milestones-empty'),
              style: inlineLabelStyle(context),
            ),
            ?edit,
          ],
        ),
      );
    }
    final summary = repo.milestoneSummaryOf(project.id, hubToday())!;
    final current = list!.current;
    final late = (summary.daysLeft ?? 0) < 0;
    return Padding(
      key: const Key('project-milestones'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                summary.label,
                key: const Key('project-milestones-summary'),
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: late ? Theme.of(context).colorScheme.error : null,
                ),
              ),
              const SizedBox(height: 6),
              for (final m in milestones)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Text(
                    '${m.passed
                        ? '✓'
                        : m.id == current?.id
                        ? '▶'
                        : '・'} ${m.title}${m.passed
                        ? '（${m.passedOn}に越えた${m.note == null ? '' : '「${m.note}」'}）'
                        : m.target == null
                        ? ''
                        : '（目標日 ${m.target}）'}',
                    key: Key('project-milestone-${m.id}'),
                    style: m.passed ? noteStyle(context) : null,
                  ),
                ),
              if (pending)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '節目の変更を依頼済み（反映待ち）',
                    key: const Key('project-milestones-requested'),
                    style: noteStyle(context),
                  ),
                ),
              if (edit != null)
                Align(alignment: Alignment.centerRight, child: edit),
            ],
          ),
        ),
      ),
    );
  }

  /// 節目の並びを編集して依頼する。
  Future<void> editMilestones(HubProject project) async {
    final list = repo.milestonesOf(project.id);
    final limits = repo.intakeFeatures.milestoneLimits;
    if (limits == null) return;
    final assigned = <String, int>{};
    for (final i in project.nowItems) {
      final id = i.milestoneId;
      if (id != null && !i.resolved && i.exclusionReason == null) {
        assigned[id] = (assigned[id] ?? 0) + 1;
      }
    }
    final next = await showDialog<List<Milestone>>(
      context: context,
      builder: (_) => MilestonesDialog(
        projectTitle: project.title,
        milestones: list?.milestones ?? const [],
        max: limits.max,
        titleMaxChars: limits.titleMaxChars,
        noteMaxChars: limits.noteMaxChars,
        assigned: assigned,
      ),
    );
    if (next == null || !mounted) return;
    try {
      final result = await c.requestProjectMilestones(
        project.id,
        list?.recordId,
        next,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? '節目の依頼を保存しました。Mac miniで処理されると反映されます。'
              : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 項目を入れる節目を選んで依頼する。越えた節目と今入れている節目は選べない。
  Future<void> milestoneItem(HubProject project, NowItemRef item) async {
    final list = repo.milestonesOf(project.id);
    if (list == null) return;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        key: const Key('milestone-item-dialog'),
        titlePadding: closableTitlePadding,
        title: closableTitle(
          const Text('入れる節目'),
          () => Navigator.of(dialog).pop(),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              '${clip(item.display, 80)}\n\n節目の残りの件数に数えます。節目はNOW（別のAIへ渡す文脈）には載りません。',
              style: noteStyle(dialog),
            ),
          ),
          for (final m in list.milestones)
            SimpleDialogOption(
              key: Key('milestone-choice-${m.id}'),
              onPressed: m.passed || m.id == item.milestoneId
                  ? null
                  : () => Navigator.pop(dialog, m.id),
              child: Text(
                m.passed
                    ? '${m.title}（越えた節目）'
                    : m.id == item.milestoneId
                    ? '${m.title}（今入れている節目）'
                    : m.id == list.current?.id
                    ? '${m.title}（今の節目）'
                    : m.title,
              ),
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    final title = list.milestones.firstWhere((m) => m.id == chosen).title;
    await _sendItemMilestone(
      project.id,
      item,
      chosen,
      saved: '節目「$title」に入れる依頼を保存しました。Mac miniで処理されると反映されます。',
    );
  }

  Future<void> _sendItemMilestone(
    String projectId,
    NowItemRef item,
    String? milestone, {
    required String saved,
  }) async {
    try {
      final result = await c.requestItemMilestone(
        projectId,
        item.key,
        milestone,
      );
      if (mounted) {
        notice(
          context,
          result.saved ? saved : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
