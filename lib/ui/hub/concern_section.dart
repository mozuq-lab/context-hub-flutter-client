import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/concern_dialog.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../parts.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart';

/// プロジェクトの画面の「懸念」の欄と、週次レビューに出す懸念の行。見直す日が来た懸念は「確認」のカードにも出る（confirm_card.dart）。
extension HubConcerns on HubViewState {
  /// 懸念1件の説明の行（重さ・見直す日・過ぎた日数・最後に見直した日）。
  String concernLine(Concern concern, String today) {
    final late = concern.reviewOn == null
        ? 0
        : waitingDays(concern.reviewOn!, today);
    return [
      '重さ${concernWeightLabels[concern.weight]}',
      if (concern.reviewOn case final on?)
        '見直す日 ${nextDate(on, today, weekday: false)}',
      if (concern.due(today) && late > 0) '$late日過ぎています',
      '最後に見直した日 ${nextWritten(concern.lastLooked, today)}',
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

  /// 「まだ決めていないこと」の下に続ける、懸念の欄。懸念がなければ（反映待ちの依頼があるときのほかは）出さない
  /// （置くのは「このプロジェクトについて」から）。
  Widget? concernsPart(HubProject project, {required bool editable}) {
    final concerns = repo.concernsOf(project.id)?.concerns ?? const <Concern>[],
        requested = repo.concernsRequestIdFor(project.id);
    if (concerns.isEmpty && requested == null) return null;
    final look = HubLook.of(context),
        edits =
            repo.intakeFeatures.concerns &&
            !project.merged &&
            editable &&
            requested == null;
    return Padding(
      padding: EdgeInsets.only(top: look.touch ? 18 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          nextInset(
            HubSection(
              '懸念',
              key: const Key('project-concerns'),
              size: look.row,
              count: concerns.isEmpty ? null : concerns.length,
              trailing: concerns.isEmpty
                  ? null
                  : HubLink(
                      '懸念を編集',
                      key: const Key('project-concerns-edit'),
                      size: look.small,
                      onPressed: edits && !busy
                          ? () => editProjectConcerns(context, c, project)
                          : null,
                    ),
            ),
          ),
          for (final (i, concern) in concerns.indexed)
            nextInset(
              _concernRow(project, concern, edits: edits, first: i == 0),
            ),
          if (requested != null)
            nextInset(
              waitingLine(
                '懸念の変更は、まだ反映されていません。',
                key: const Key('project-concerns-requested'),
                requestId: requested,
              ),
            ),
        ],
      ),
    );
  }

  Widget _concernRow(
    HubProject project,
    Concern concern, {
    required bool edits,
    required bool first,
  }) {
    final look = HubLook.of(context),
        today = hubToday(),
        id = concern.id!,
        due = concern.due(today);
    return Container(
      key: Key('concern-$id'),
      decoration: first
          ? null
          : BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: EndsRow(
        labels: [if (edits) '見直す'],
        ends: [
          if (edits)
            HubLink(
              '見直す',
              key: Key('concern-review-$id'),
              size: look.small,
              semanticLabel: '見直す: ${concern.text}',
              onPressed: busy
                  ? null
                  : () => reviewProjectConcern(context, c, project, concern),
            ),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhraseText(concern.text, style: look.bodyStyle),
            Text(
              concernLine(concern, today),
              style: look.noteStyle.copyWith(color: due ? look.shu : null),
            ),
            for (final (label, text) in [
              ('兆し', concern.sign),
              ('備え', concern.prep),
            ])
              if (text != null)
                PhraseText('$label: $text', style: look.noteStyle),
          ],
        ),
      ),
    );
  }
}
