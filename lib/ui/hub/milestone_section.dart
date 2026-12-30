import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/milestones_dialog.dart';
import '../look/look.dart';
import '../look/milestone_track.dart';
import '../look/phrase_text.dart';
import '../look/tap.dart';
import '../parts.dart';
import '../undo.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'next_pane.dart';
import 'next_row.dart';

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

  /// プロジェクトの画面の、これから越える節目と、次の節目までの残り。押すと、節目を編集する画面を開く。越えていない節目がなければ
  /// 出さない（越えた節目は「このプロジェクトについて」に並べる）。
  Widget? milestonesAhead(HubProject project, {required bool editable}) {
    final list = repo.milestonesOf(project.id),
        requested = repo.milestonesRequestIdFor(project.id),
        today = hubToday(),
        look = HubLook.of(context),
        ahead = [
          for (final m in list?.milestones ?? const <Milestone>[])
            if (!m.passed) m,
        ];
    final waiting = requested == null
        ? null
        : waitingLine(
            '節目の変更は、まだ反映されていません。',
            key: const Key('project-milestones-requested'),
            requestId: requested,
          );
    if (ahead.isEmpty) return waiting;
    final summary = repo.milestoneSummaryOf(project.id, today)!,
        note = _milestoneNote(summary),
        edit = canEditMilestones(project, editable: editable)
            ? () => editMilestones(project)
            : null;
    String when(Milestone m) => nextDueLabel(m.target!, today);
    String spoken(Milestone m) => [
      '節目: ${m.title}',
      if (m.target != null) '目標日 ${when(m)}',
      if (m.id == ahead.first.id) '次に越える節目',
    ].join('、');
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in ahead)
          HubTap(
            key: Key('project-milestone-${m.id}'),
            radius: 6,
            label: spoken(m),
            onTap: edit,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: look.touch ? 12 : 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      top:
                          MediaQuery.textScalerOf(context).scale(look.body) *
                              look.bodyStyle.height! /
                              2 -
                          5,
                    ),
                    child: MilestoneDot(next: m.id == ahead.first.id),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: PhraseText(m.title, style: look.bodyStyle)),
                  if (m.target != null) ...[
                    const SizedBox(width: 12),
                    Text(
                      when(m),
                      style: look.numberStyle.copyWith(
                        color: m.target!.compareTo(today) < 0 ? look.shu : null,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
    return Column(
      key: const Key('project-milestones'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ahead.every((m) => m.target != null))
          MilestoneTrack(
            onTap: edit,
            list: rows,
            points: [
              for (final m in ahead)
                (
                  key: Key('project-milestone-${m.id}'),
                  title: m.title,
                  when: when(m),
                  days: DateTime.parse('${m.target}T00:00:00Z')
                      .difference(DateTime.parse('${today}T00:00:00Z'))
                      .inDays,
                  next: m.id == ahead.first.id,
                  spoken: spoken(m),
                ),
            ],
          )
        else
          rows,
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: PhraseText(
              note,
              key: const Key('project-milestones-summary'),
              style: look.noteStyle.copyWith(
                color: (summary.daysLeft ?? 0) < 0 ? look.shu : null,
              ),
            ),
          ),
        if (waiting != null)
          Padding(padding: const EdgeInsets.only(top: 6), child: waiting),
      ],
    );
  }

  /// 次の節目までの残り。項目を1つも入れていなければ、日付だけで足りるので出さない（過ぎているときだけ出す）。
  String? _milestoneNote(MilestoneSummary s) {
    final title = s.current!.title, days = s.daysLeft;
    if (s.ready) return '「$title」に入れた項目は、すべて片付きました。越えたら、節目を押して報告してください。';
    final late = days != null && days < 0 ? '目標日を${-days}日過ぎています' : null;
    if (s.remaining == 0) return late == null ? null : '「$title」の$late。';
    return '「$title」まで、残り${s.remaining}件です${late == null ? '' : '（$late）'}。';
  }

  /// 節目を置く・直せるか。
  bool canEditMilestones(HubProject project, {required bool editable}) =>
      repo.intakeFeatures.milestones &&
      !project.merged &&
      editable &&
      repo.milestonesRequestIdFor(project.id) == null;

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
      told.show(
        (at) =>
            requestNotice(at, c, result, '節目の依頼を保存しました。Mac miniで処理されると反映されます。'),
      );
    } catch (e) {
      tellFailure(e);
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
              '${clip(item.shown, 80)}\n\n節目の残りの件数に数えます。節目は、AIに渡す文章には載りません。',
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
      told.show((at) => requestNotice(at, c, result, saved));
    } catch (e) {
      tellFailure(e);
    }
  }
}
