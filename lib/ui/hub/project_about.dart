import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/concern_dialog.dart';
import '../dialogs/goal_dialog.dart';
import '../dialogs/project_definition_dialog.dart' show DefinitionPart;
import '../guided_view.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../markdown_view.dart';
import 'columns.dart';
import 'concern_section.dart';
import 'goal_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'metric_excerpt_section.dart';
import 'milestone_section.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_actions.dart';
import 'project_page.dart';
import 'projects_page.dart';
import 'shelf_page.dart';

/// 「このプロジェクトについて」。ふだんは使わない設定と読みもの（状態・領域・節目・手がかり・経緯・統合など）を、
/// 右の欄（狭い画面では下から出る面）にまとめる。
extension HubProjectAbout on HubViewState {
  /// 右の欄に出しているものを覚えるための名前。
  String aboutId(HubProject project) => 'about:${project.id}';

  PaneDetail aboutProject(HubProject project, {FocusNode? close}) {
    final look = HubLook.of(context),
        features = repo.intakeFeatures,
        gate = projectGate(project),
        editable = gate.editable,
        merged = project.merged,
        metrics = repo.metricsOf(project.id)?.metrics.length ?? 0,
        milestones = repo.milestonesOf(project.id)?.milestones ?? const [],
        passed = [
          for (final m in milestones)
            if (m.passed) m,
        ],
        hints = repo.keywordHintsFor(project);
    return (
      id: aboutId(project),
      label: 'このプロジェクトについて',
      parts: [
        nextInset(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(height: paneHeadInset),
                    Semantics(
                      header: true,
                      liveRegion: closeNextSheet == null,
                      child: PhraseText(
                        'このプロジェクトについて',
                        style: look.sectionStyle(),
                      ),
                    ),
                    Text(project.title, style: look.noteStyle),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              paneCloseButton(focus: close),
            ],
          ),
        ),
        _group(null, [
          _line(
            'status',
            '状態を変える',
            note: project.writtenStatusLabel,
            editable ? () => changeStatus(project) : null,
          ),
          HubLine(
            repo.isPinned(project.id) ? 'ピン留めを外す' : 'ピン留めする',
            key: const Key('project-pin'),
            ruled: true,
            below: repo.isPinned(project.id) ? null : '一覧と左の並びの、先頭に置きます。',
            onPressed: () => togglePin(project),
          ),
        ]),
        if (!merged)
          _group('自分で決めておくこと', [
            _line(
              'definition',
              features.projectOutcome == null
                  ? '呼び名とキーワード'
                  : 'どうなったら終わりか・呼び名・キーワード',
              below: features.notDoing ? 'やらないことも、ここで書きます。' : null,
              editable ? () => changeDefinition(project) : null,
            ),
            if (features.areas || project.area != null)
              _line(
                'area-edit',
                '領域',
                note: project.area ?? 'なし',
                ruled: true,
                features.areas && editable ? () => changeArea(project) : null,
              ),
            if (features.milestones || milestones.isNotEmpty)
              _line(
                'milestones-edit',
                '節目',
                note: milestones.isEmpty
                    ? 'なし'
                    : passed.isEmpty
                    ? '${milestones.length}件'
                    : '${milestones.length}件のうち${passed.length}件を越えた',
                ruled: true,
                canEditMilestones(project, editable: editable)
                    ? () => editMilestones(project)
                    : null,
              ),
            if (features.metrics || metrics > 0)
              _line(
                'metrics-edit',
                '追っている数字',
                note: metrics == 0 ? 'なし' : '$metrics件',
                ruled: true,
                canEditMetrics(project, editable: editable)
                    ? () => editMetrics(project)
                    : null,
              ),
            if (canAddConcerns(project))
              _line(
                'concerns-add',
                '懸念を置く',
                below: '起きたら困ることと、その兆し・備えです。',
                ruled: true,
                editable && repo.concernsRequestIdFor(project.id) == null
                    ? () => editProjectConcerns(context, c, project)
                    : null,
              ),
            if (features.goals && project.lifecycle == 'active')
              _line(
                'goal-add',
                '目標を置いて、このプロジェクトを結ぶ',
                ruled: true,
                (!c.workSwitching || c.workActive) &&
                        goalsEditable &&
                        !busy &&
                        (repo.goals?.goals.length ?? 0) <
                            features.goalLimits!.max
                    ? () => editGoal(context, c, null, withProject: project.id)
                    : null,
              ),
          ]),
        if (passed.isNotEmpty)
          _group('越えた節目', [
            nextInset(
              Column(
                key: const Key('project-milestones-passed'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final m in passed)
                    PhraseText(
                      '${m.title}（${nextWritten(m.passedOn!, hubToday())}${m.note == null ? '' : '「${m.note}」'}）',
                      style: look.bodyStyle,
                    ),
                ],
              ),
            ),
          ]),
        if (project.notDoing.isNotEmpty)
          _group('やらないこと', [
            nextInset(
              Column(
                key: const Key('project-not-doing'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    project.notDoing.map((l) => '・$l').join('\n'),
                    key: const Key('project-not-doing-text'),
                    style: look.ownStyle(look.row),
                  ),
                  PhraseText(
                    '自分で決めた、範囲の外です。AIは、これに当たる次の一手を出しません。',
                    style: look.noteStyle,
                  ),
                ],
              ),
            ),
          ]),
        _group('AIがメモを見分ける手がかり', [
          nextInset(
            SelectableText(
              '呼び名: ${project.aliases.isEmpty ? 'なし' : project.aliases.join('・')}\nキーワード: ${project.keywords.isEmpty ? 'なし' : project.keywords.join('・')}',
              key: const Key('project-terms'),
              style: look.bodyStyle,
            ),
          ),
          if (hints.isNotEmpty)
            _line(
              'keyword-hints',
              'キーワードの候補が${hints.length}件あります',
              below:
                  '${hints.take(3).map((h) => h.term).join('・')}${hints.length > 3 ? ' ほか${hints.length - 3}件' : ''}',
              editable
                  ? () => changeDefinition(project, at: DefinitionPart.hints)
                  : null,
            ),
        ]),
        _group('読む・考える', [
          _line(
            'history',
            '経緯',
            below: project.history == null ? 'まだ作られていません。' : null,
            project.history == null ? null : () => showHistory(project),
          ),
          if (_shelf(project) case final target?)
            _line(
              'shelf',
              merged ? '資料（統合先）' : '資料',
              ruled: true,
              () => showShelf(target),
            ),
          if (!merged)
            _line(
              'guided',
              'AIと考える',
              ruled: true,
              c.loading || c.captureWarning != null
                  ? null
                  : () => showGuided(context, c, project: project.id),
            ),
          if (project.nowRecordId case final id?)
            _line('now', 'まとめの本文と、もとの記録', ruled: true, () => open(id)),
          if (project.notes.trim().isNotEmpty) _notes(project),
        ]),
        // 手で書いた統合先が見つからない・循環している定義は、直すまで統合を依頼できない（本体が断る）。
        if (!c.workSwitching && !merged && project.mergedInto == null)
          _group(null, [
            _line(
              'merge',
              'ほかのプロジェクトへ統合する',
              // ほかのプロジェクトの統合先になっているプロジェクトは、統合元にできない（本体と同じ）。
              below: repo.mergedSources(project.id).isEmpty
                  ? null
                  : 'ほかのプロジェクトの統合先になっているので、統合できません。',
              gate.mergeable && repo.mergedSources(project.id).isEmpty
                  ? () => mergeProject(project)
                  : null,
            ),
          ]),
        nextInset(
          Text(
            '最後の記録: ${timeLabel(project.lastEvidenceAt)}\nAIがまとめた日時: ${timeLabel(project.generatedAt)}',
            key: const Key('project-times'),
            style: look.numberStyle,
          ),
        ),
      ],
    );
  }

  /// 開ける資料。統合済みのプロジェクトの資料は統合先にまとまるので、統合先のものを開く。
  /// 資料のページは、資料のあるプロジェクトにだけ本体が作る。資料の一覧を書く本体なら、資料がまだなくても画面を開ける。
  HubProject? _shelf(HubProject project) {
    final target = repo.projects[project.mergeTarget] ?? project;
    return target.shelf != null || repo.referenceIndex != null ? target : null;
  }

  /// 手で書いたメモ（NOWの、自動で作られる部分の外）。
  Widget _notes(HubProject project) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: HubFold(
      '手で書いたメモ',
      tapKey: const Key('project-notes'),
      open: nextOpened.contains('project-notes'),
      onChanged: (open) => refresh(
        () => open
            ? nextOpened.add('project-notes')
            : nextOpened.remove('project-notes'),
      ),
      children: [
        nextInset(
          SafeMarkdown(
            text: project.notes,
            sourcePath: repo.records[project.nowRecordId]?.path ?? '',
            controller: c,
            onRecord: (id) => leaveNext(() => open(id)),
          ),
        ),
      ],
    ),
  );

  /// 見出しと、その下に並べる行。
  Widget _group(String? title, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (title != null)
        nextInset(HubSection(title, size: HubLook.of(context).row)),
      ...children,
    ],
  );

  /// ほかの画面を開く1行。狭い画面では、下から出る面を閉じてから開く。鍵は`project-<name>`。
  Widget _line(
    String name,
    String title,
    VoidCallback? go, {
    String? note,
    String? below,
    bool ruled = false,
  }) => HubLine(
    title,
    key: Key('project-$name'),
    note: note,
    below: below,
    ruled: ruled,
    onPressed: go == null ? null : () => leaveNext(go),
  );
}
