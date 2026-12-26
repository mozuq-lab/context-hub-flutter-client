import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/concern_dialog.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// プロジェクトの画面の「懸念」の欄、ホームの「見直す懸念」と「前の今ごろ」（本体のHOMEと同じ）。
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

  /// 懸念1件の行。[projectTitle]を渡すと文の前にプロジェクトの名前を付ける（ホーム・週次レビュー）。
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

  /// ホーム・週次レビューから懸念を見直せるか（プロジェクトの画面で編集できるときと同じ条件）。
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

  /// ホームの「見直す懸念」。見直す日が来た懸念（進行中・休止のプロジェクト）を、見直す日の古い順に並べる。
  List<Widget> concernHome() {
    final rows = repo.dueConcernsAll(hubToday());
    if (rows.isEmpty) return const [];
    return [
      sectionHeading(
        '見直す懸念（${rows.length}件）',
        key: const Key('home-concerns'),
        note: '見直す日が来た懸念です。まだあるなら次の見直す日を決め、起きたら備えを次の一手にします。',
      ),
      groupCard([
        for (final r in rows)
          concernTile(
            r.project,
            r.concern,
            projectTitle: r.project.title,
            editable: concernsEditable(r.project),
          ),
      ]),
      const SizedBox(height: 12),
    ];
  }

  /// ホームの「前の今ごろ」。1か月前・3か月前・半年前・1年前の同じ日に書いたメモ・作業要約を、日ごとに数件ずつ示す。
  List<Widget> lookingBackHome() {
    final days = repo.lookingBack(hubToday());
    if (days.isEmpty) return const [];
    return [
      sectionHeading(
        '前の今ごろ',
        key: const Key('home-looking-back'),
        note: '1か月前・3か月前・半年前・1年前の同じ日に書いたメモ・作業要約です。',
      ),
      groupCard([
        for (final d in days) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${d.label}（${d.date}）',
                    key: Key('home-looking-back-${d.months}-${d.date}'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                TextButton(
                  key: Key('home-looking-back-day-${d.date}'),
                  onPressed: () {
                    refresh(() {
                      daySpan = DaySpan.day;
                      dayDate = d.date;
                      dayMonth = d.date.substring(0, 7);
                    });
                    widget.onNavigate('days');
                  },
                  child: Text(
                    d.total > d.inputs.length
                        ? 'ほか${d.total - d.inputs.length}件・その日を開く'
                        : 'その日を開く',
                  ),
                ),
              ],
            ),
          ),
          for (final i in d.inputs)
            ListTile(
              key: Key('home-looking-back-input-${i.root.id}'),
              dense: true,
              leading: Icon(
                i.root.kind == 'work-summary'
                    ? Icons.summarize_outlined
                    : Icons.notes_outlined,
                size: 20,
              ),
              title: Text(
                clip(i.latest.body.trim().replaceAll(RegExp(r'\s+'), ' '), 60),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: i.projects.isEmpty && i.root.kind != 'work-summary'
                  ? null
                  : Text(
                      [
                        for (final p in i.projects) repo.dayPlaceTitle(p),
                        if (i.root.kind == 'work-summary') '作業要約',
                      ].join('・'),
                    ),
              onTap: () => openRecordFrom(context, i.root),
            ),
        ],
      ]),
      const SizedBox(height: 12),
    ];
  }
}
