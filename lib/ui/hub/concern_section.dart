import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/concern_dialog.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// プロジェクトの画面の「懸念」の欄と、週次レビューに出す懸念の行。見直す日が来た懸念は「確認」のカードにも出る（confirm_card.dart）。
extension HubConcerns on HubViewState {
  /// 懸念1件の説明の行（重さ・見直す日・過ぎた日数・最後に見直した日）。本体のHOMEの「見直す懸念」と同じ言い方。
  String concernLine(Concern concern, String today) {
    final late = concern.reviewOn == null
        ? 0
        : waitingDays(concern.reviewOn!, today);
    return [
      '重さ${concernWeightLabels[concern.weight]}',
      if (concern.reviewOn != null) '見直す日 ${concern.reviewOn}',
      if (concern.due(today) && late > 0) '$late日過ぎています',
      '最後に見直した日 ${concern.lastLooked}',
    ].join('・');
  }

  /// 懸念1件の行。[projectTitle]を渡すと文の前にプロジェクトの名前を付ける（週次レビュー）。
  Widget concernTile(
    HubProject project,
    Concern concern, {
    String? projectTitle,
    String? note,
    required bool editable,
  }) {
    final today = hubToday(), id = concern.id!;
    final pending = repo.concernsRequestIdFor(project.id) != null;
    return ListTile(
      key: Key('concern-$id'),
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(
        projectTitle == null ? concern.text : '$projectTitle: ${concern.text}',
      ),
      subtitle: Text(
        [
          note ?? concernLine(concern, today),
          if (concern.sign != null) '兆し: ${concern.sign}',
          if (concern.prep != null) '備え: ${concern.prep}',
        ].join('\n'),
      ),
      onTap: projectTitle == null
          ? null
          : () => widget.onNavigate('project:${project.id}'),
      trailing: !editable || project.merged
          ? null
          : pending
          ? Text('依頼済み', style: noteStyle(context))
          : TextButton(
              key: Key('concern-review-$id'),
              onPressed: busy
                  ? null
                  : () => reviewProjectConcern(context, c, project, concern),
              child: const Text('見直す'),
            ),
    );
  }

  /// 「確認」・週次レビューから懸念を見直せるか（プロジェクトの画面で編集できるときと同じ条件）。
  bool concernsEditable(HubProject project) =>
      repo.intakeFeatures.concerns &&
      !c.loading &&
      !c.saving &&
      !project.merged &&
      c.captureWarning == null &&
      project.definitionHash != null &&
      repo.projectStatusRequestIdFor(project.id) == null &&
      repo.projectDefinitionRequestIdFor(project.id) == null &&
      repo.projectAreaRequestIdFor(project.id) == null &&
      repo.projectMergeRequestIdFor(project.id) == null;

  /// 「…」に並べる「懸念を置く」（懸念のない、対応した本体のプロジェクトだけ。統合済みは除く）。
  bool canAddConcerns(HubProject project) =>
      repo.intakeFeatures.concerns &&
      !project.merged &&
      (repo.concernsOf(project.id)?.concerns.isEmpty ?? true);

  /// プロジェクトの画面の懸念の欄。懸念がなければ（反映待ちの依頼があるときのほかは）出さない。
  Widget concernsPanel(HubProject project, bool editable) {
    final supported = repo.intakeFeatures.concerns;
    final concerns = repo.concernsOf(project.id)?.concerns ?? const <Concern>[];
    if (concerns.isEmpty && !supported) return const SizedBox.shrink();
    final pending = repo.concernsRequestIdFor(project.id) != null;
    // 懸念のないプロジェクトでは欄を出さず、「…」の「懸念を置く」から置く（ふだん使わないため）。
    if (concerns.isEmpty) {
      if (!pending) return const SizedBox.shrink();
      return Padding(
        key: const Key('project-concerns'),
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          '懸念: 依頼済み（反映待ち）',
          key: const Key('project-concerns-empty'),
          style: inlineLabelStyle(context),
        ),
      );
    }
    final edit = supported && !project.merged
        ? TextButton.icon(
            key: const Key('project-concerns-edit'),
            onPressed: editable && !pending && !busy
                ? () => editProjectConcerns(context, c, project)
                : null,
            icon: const Icon(Icons.report_outlined, size: 16),
            label: const Text('懸念を編集'),
          )
        : null;
    return Padding(
      key: const Key('project-concerns'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                concernCountLabel(concerns)!,
                key: const Key('project-concerns-count'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              for (final concern in concerns)
                concernTile(project, concern, editable: editable && supported),
              if (pending)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '懸念の変更を依頼済み（反映待ち）',
                    key: const Key('project-concerns-requested'),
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
}
