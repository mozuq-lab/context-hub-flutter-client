import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/project_resume_dialog.dart';
import '../look/look.dart';
import '../look/selectable_phrase.dart';
import '../parts.dart';
import 'hub_view.dart';
import 'next_row.dart' show nextWritten;
import 'someday_page.dart';

/// 休止したプロジェクトの「再開を考える日」（本体のHOMEの「再開を考えるプロジェクト」と同じ）。
/// 日が来たものを「確認」のカード（confirm_card.dart）に出し、再開する・まだ休む（次の日）・完了にするを本人が選ぶ。自動では再開しない。
extension HubProjectResume on HubViewState {
  /// 休みや終わりにしたときに、自分で残したひとこと（また始めるときの手がかりなど）。残していなければnull。
  Widget? closingNote(HubProject project, String today) {
    final closing = repo.statusNoteFor(project.id);
    if (closing == null) return null;
    final look = HubLook.of(context), at = DateTime.tryParse(closing.changedAt);
    return Column(
      key: const Key('project-status-note'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SelectablePhrase(closing.note, style: look.ownStyle(look.row)),
        Text(
          [
            statusNoteLabels[closing.status]!,
            if (at != null) nextWritten(hubToday(at), today),
          ].join('・'),
          style: look.noteStyle,
        ),
      ],
    );
  }

  /// 「まだ休む」（見直した日を今日にし、次に再開を考える日を決める・変える・外す）。
  Future<void> restProject(SomedayEntry e) async {
    final limits = repo.intakeFeatures.resumeLimits;
    if (limits == null) return;
    final choice = await showForm<({String? on})>(
      context,
      (_) => ProjectRestDialog(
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
      choice.on == null
          ? '見直した日を依頼しました。'
          : '次にまた始めるかを考える日（${choice.on}）を依頼しました。',
    );
  }
}
