import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/project_resume_dialog.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'project_actions.dart';
import 'someday_page.dart';

/// 休止したプロジェクトの「再開を考える日」（本体のHOMEの「再開を考えるプロジェクト」と同じ）。
/// 日が来たものをホームと週次レビューに出し、再開する・まだ休む（次の日）・完了にするを本人が選ぶ。自動では再開しない。
extension HubProjectResume on HubViewState {
  /// 「まだ休む」（見直した日を今日にし、次に再開を考える日を決める・変える・外す）。
  Future<void> restProject(SomedayEntry e) async {
    final limits = repo.intakeFeatures.resumeLimits;
    if (limits == null) return;
    final choice = await showDialog<({String? on})>(
      context: context,
      builder: (_) => ProjectRestDialog(
        title: e.title,
        limits: limits,
        current: e.resumeOn,
        reviewedToday: e.reviewed == hubToday(),
      ),
    );
    if (choice == null || !mounted) return;
    await somedayRequest(
      () => c.requestSomedayReview(
        'project',
        e.id,
        'keep',
        // 日を決めていないまま見直すときは、日付のない「そのまま」と同じ依頼にする。
        resume: choice.on == null && e.resumeOn == null ? null : choice,
      ),
      choice.on == null ? '見直した日を依頼しました。' : '次に再開を考える日（${choice.on}）を依頼しました。',
    );
  }

  /// 再開を考える日が来たプロジェクトの1行。休止したときの手がかりと望む結果を添える（ホームと週次レビューで共有する）。
  Widget resumeRow(SomedayEntry e, String today) {
    final project = repo.projects[e.id]!,
        late = waitingDays(e.resumeOn!, today),
        closing = repo.statusNoteFor(e.id),
        pending =
            repo.somedayReviewRequestIdFor('project', e.id) != null ||
            repo.projectStatusRequestIdFor(e.id) != null,
        actionable = project.definitionHash != null;
    return KeyedSubtree(
      key: Key('resume-${e.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => widget.onNavigate('project:${e.id}'),
            child: Text(e.title, style: const TextStyle(fontSize: 15)),
          ),
          const SizedBox(height: 2),
          Text(
            [
              '再開を考える日 ${e.resumeOn}${late > 0 ? '（$late日過ぎています）' : ''}',
              if (e.since != null) '${e.since}から休止',
            ].join(' · '),
            style: const TextStyle(fontSize: 12),
          ),
          if (closing != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${statusNoteLabels[closing.status]}: ${closing.note.replaceAll('\n', ' / ')}',
                key: Key('resume-note-${e.id}'),
                style: const TextStyle(fontSize: 13),
              ),
            ),
          if (project.outcomeLines.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '望む結果: ${project.outcomeLines.join(' / ')}',
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13),
              ),
            ),
          if (pending)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('依頼済み（反映待ち）', style: noteStyle(context)),
            )
          else if (actionable)
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  key: Key('resume-start-${e.id}'),
                  onPressed: busy ? null : () => startSomeday(e, null, project),
                  icon: const Icon(Icons.play_arrow_outlined, size: 15),
                  label: const Text('再開する'),
                ),
                if (repo.intakeFeatures.projectResume)
                  TextButton.icon(
                    key: Key('resume-rest-${e.id}'),
                    onPressed: busy ? null : () => restProject(e),
                    icon: const Icon(Icons.schedule, size: 15),
                    label: const Text('まだ休む…'),
                  ),
                TextButton.icon(
                  key: Key('resume-done-${e.id}'),
                  // 締めのひとことと残っている項目の行き先を選べるよう、状態の変更の画面を完了を選んで開く。
                  onPressed: busy
                      ? null
                      : () => changeStatus(project, initial: 'done'),
                  icon: const Icon(Icons.check, size: 15),
                  label: const Text('完了にする…'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// 長く見直していないものが「いつかやる」にないときの文。再開を考える日を決めたプロジェクトは、見直した日を問わず数えないので、そう添える。
  String somedayReviewedLabel(int days) {
    final total = repo.somedayEntries.length,
        dated = repo.somedayEntries.where((e) => e.resumeOn != null).length;
    if (dated == 0) return '「いつかやる」の$total件は、すべて$days日以内に見直しています。';
    return '「いつかやる」の$total件に、$days日以上見直していないものはありません（再開を考える日を決めたプロジェクト$dated件は数えていません）。';
  }

  /// ホームの「再開を考えるプロジェクト」。日が来たものがなければ空。
  List<Widget> resumeHome() {
    final today = hubToday(), due = repo.dueResumes(today);
    if (due.isEmpty) return const [];
    return [
      sectionHeading(
        '再開を考えるプロジェクト（${due.length}件）',
        key: const Key('home-resumes'),
        note: '休止にしたときや見直したときに決めた日が来ました。自動では再開しません。',
      ),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 14, 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: dividedRows([for (final e in due) resumeRow(e, today)]),
          ),
        ),
      ),
      const SizedBox(height: 12),
    ];
  }

  /// 休止中のプロジェクトの画面に出す、再開を考える日と「決める・変える」。
  List<Widget> resumePanel(HubProject project, bool editable) {
    final entry = repo.pausedEntryOf(project.id);
    if (entry == null) return const [];
    final on = entry.resumeOn,
        supported = repo.intakeFeatures.projectResume,
        pending = repo.somedayReviewRequestIdFor('project', project.id) != null;
    if (on == null && !supported) return const [];
    return [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Wrap(
          key: const Key('project-resume'),
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('再開を考える日: ${on ?? '決めていません'}'),
            if (pending)
              Text('依頼済み（反映待ち）', style: noteStyle(context))
            else if (editable && supported)
              TextButton(
                key: const Key('project-resume-edit'),
                onPressed: busy ? null : () => restProject(entry),
                child: Text(on == null ? '決める' : '変える'),
              ),
          ],
        ),
      ),
    ];
  }
}
