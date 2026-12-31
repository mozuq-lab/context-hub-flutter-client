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
import '../send_written.dart';
import '../undo.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'next_pane.dart';
import 'next_row.dart';

/// プロジェクトの節目（本人が置く区切り）と、次の一手・未解決の振り分け。
/// プロジェクトの画面の欄と、項目の「ほか」の操作。
extension HubMilestones on HubViewState {
  /// 節目に振り分けられる（または振り分けてある）項目か。統合済みのプロジェクトと片付いた項目には出さない。
  bool milestoneAvailable(HubProject project, NowItemRef item) =>
      repo.intakeFeatures.itemMilestones &&
      !project.merged &&
      !item.resolved &&
      (repo.milestonesOf(project.id)?.milestones.isNotEmpty ?? false);

  /// 「ほか」に並べる、節目への振り分けの操作。依頼が反映待ちの間は出さない。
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
              style: look.noteStyle,
            ),
          ),
        if (waiting != null)
          Padding(padding: const EdgeInsets.only(top: 6), child: waiting),
      ],
    );
  }

  /// 次の節目までの残り。目標日とその過ぎた日数は節目の横に出ているので、項目を1つも入れていなければ出さない。
  String? _milestoneNote(MilestoneSummary s) {
    final title = s.current!.title;
    return s.ready
        ? '「$title」に入れた項目は、すべて片付きました。越えたら、節目を押して報告してください。'
        : s.remaining == 0
        ? null
        : '「$title」まで、残り${s.remaining}件です。';
  }

  /// 節目を置く・直せるか。
  bool canEditMilestones(HubProject project, {required bool editable}) =>
      repo.intakeFeatures.milestones &&
      !project.merged &&
      editable &&
      repo.milestonesRequestIdFor(project.id) == null;

  /// 節目の並びを編集して依頼する。
  Future<void> editMilestones(HubProject project) async {
    final limits = repo.intakeFeatures.milestoneLimits;
    if (limits == null) return;
    // 開くたびに控える、いまの並び（書いている間に、別の端末などで変わっていたら、書いた内容をその並びに合わせる）。
    ProjectMilestones? seen;
    await sendWritten<MilestonesEdit>(
      context,
      c,
      name: 'milestones/${project.id}',
      form: (written) {
        seen = repo.milestonesOf(project.id);
        final now = seen?.milestones ?? const <Milestone>[],
            assigned = <String, int>{};
        for (final i in (repo.projects[project.id] ?? project).nowItems) {
          final id = i.milestoneId;
          if (id != null && !i.resolved && i.exclusionReason == null) {
            assigned[id] = (assigned[id] ?? 0) + 1;
          }
        }
        return MilestonesDialog(
          projectTitle: project.title,
          milestones: now,
          initial: written == null
              ? null
              : rebaseMilestones(written.seen, written.next, now),
          max: limits.max,
          titleMaxChars: limits.titleMaxChars,
          noteMaxChars: limits.noteMaxChars,
          assigned: assigned,
        );
      },
      hasWords: (list) => milestoneWords(list.seen, list.next),
      send: (list) =>
          c.requestProjectMilestones(project.id, seen?.recordId, list.next),
      saved: (_) => '節目の依頼を保存しました。Mac miniで処理されると反映されます。',
    );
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
