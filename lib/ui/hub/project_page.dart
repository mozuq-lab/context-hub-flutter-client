import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/capture_dialog.dart';
import '../dialogs/concern_dialog.dart';
import '../dialogs/goal_dialog.dart';
import '../dialogs/project_current_dialog.dart';
import '../guided_view.dart';
import '../labels.dart';
import '../markdown_view.dart';
import '../notice.dart';
import '../parts.dart';
import '../policy_views.dart';
import '../save_checks.dart';
import 'candidate_drops.dart';
import 'concern_section.dart';
import 'decisions_section.dart';
import 'flow_section.dart';
import 'goal_section.dart';
import 'projects_page.dart';
import 'backlink_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'resume_section.dart';
import 'item_rows.dart';
import 'metric_excerpt_section.dart';
import 'milestone_section.dart';
import 'own_current_rows.dart';
import 'project_actions.dart';

/// プロジェクトの画面と、状態・定義・統合・領域・経緯・資料の操作。
extension HubProjectPage on HubViewState {
  /// 手で書き換えたため更新が止まったNOWの説明と、生成版に戻す操作。
  Widget conflictPanel(HubProject project, NowConflict conflict) {
    final requested = repo.conflictRequestIdFor(project.id) != null;
    const shown = 8;
    final lines = conflict.manualLines;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        key: const Key('now-conflict'),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'まとめの更新が止まっています',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                '自動で作られる部分が手で書き換えられているため、${timeLabel(project.generatedAt)}から更新されていません。'
                '下の内容は、止まったときのものです${conflict.count > 1 ? '（作り直した版が${conflict.count}件、別に残してあります）' : ''}。',
                style: const TextStyle(fontSize: 13, height: 1.6),
              ),
              const SizedBox(height: 10),
              Text(
                lines.isEmpty
                    ? '手で変えた行は見つかりませんでした（行の削除や並べ替えだけの可能性があります）。'
                    : '手で変えた行${conflict.comparedWithGenerated ? '' : '（最新のAIの版との違いです。AIの側で変わったところも含みます）'}:',
                style: Theme.of(context).textTheme.labelLarge
                    ?.copyWith(fontSize: 13),
              ),
              for (final line in lines.take(shown))
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(line, style: noteStyle(context)),
                ),
              if (lines.length > shown)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'ほか${lines.length - shown}行',
                    style: noteStyle(context),
                  ),
                ),
              const SizedBox(height: 12),
              if (requested)
                const NoticeBox('AIの版に戻す依頼を送りました。Mac miniで処理されると、最新のまとめに替わります。')
              else
                OutlinedButton.icon(
                  key: const Key('conflict-resolve'),
                  onPressed: c.loading || c.saving || c.captureWarning != null
                      ? null
                      : () => resolveConflict(project, conflict),
                  icon: const Icon(Icons.restore, size: 18),
                  label: const Text('AIの版に戻す'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 望む結果の下に置くやらないこと（本人が決めた範囲の外）。書いてあるときだけ、たたんで出す。
  /// 書く・直すのは「呼び名とキーワード」の画面（本体が対応しているときだけ欄がある）。
  Widget projectNotDoing(HubProject project, bool editable) {
    final lines = project.notDoing;
    if (lines.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const Key('project-not-doing'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: ExpansionTile(
          title: Text(
            'やらないこと（${lines.length}件）',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          subtitle: Text(
            '自分で決めた、範囲の外です。AIはこれに当たる次の一手を出しません。',
            style: noteStyle(context),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              lines.map((l) => '・$l').join('\n'),
              key: const Key('project-not-doing-text'),
              style: const TextStyle(height: 1.6),
            ),
            if (repo.intakeFeatures.notDoing)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('project-not-doing-edit'),
                  onPressed: editable ? () => changeDefinition(project) : null,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('やらないことを直す'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// プロジェクトの画面の先頭に置く望む結果。書いていなければ、対応した本体のときだけ書く操作を出す。
  Widget projectOutcome(HubProject project, bool editable) {
    final lines = project.outcomeLines,
        supported = repo.intakeFeatures.projectOutcome != null;
    if (lines.isEmpty && !supported) return const SizedBox.shrink();
    final edit = supported
        ? TextButton.icon(
            key: const Key('project-outcome-edit'),
            onPressed: editable ? () => changeDefinition(project) : null,
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: Text(lines.isEmpty ? '「どうなったら終わりか」を書く' : '「どうなったら終わりか」を直す'),
          )
        : null;
    // 書いていないときは1行だけにし、画面の先頭を大きく押し下げない。
    if (lines.isEmpty) {
      return Padding(
        key: const Key('project-outcome'),
        padding: const EdgeInsets.only(bottom: 6),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 4,
          children: [
            Text(
              'どうなったら終わりか: 未記入',
              key: const Key('project-outcome-empty'),
              style: inlineLabelStyle(context),
            ),
            ?edit,
          ],
        ),
      );
    }
    return Padding(
      key: const Key('project-outcome'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'どうなったら終わりか',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              SelectableText(
                lines.join('\n'),
                key: const Key('project-outcome-text'),
                style: const TextStyle(height: 1.6),
              ),
              if (edit != null)
                Align(alignment: Alignment.centerRight, child: edit),
            ],
          ),
        ),
      ),
    );
  }

  /// プロジェクトの領域（本人が付けた責任の範囲）と、付ける・変える操作。領域に対応していない本体では、付いていても示すだけ。
  Widget projectArea(HubProject project, bool editable) {
    final supported = repo.intakeFeatures.areas;
    if (project.area == null && !supported) return const SizedBox.shrink();
    return Padding(
      key: const Key('project-area'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 4,
        children: [
          Text(
            '領域: ${project.area ?? '未設定'}',
            key: const Key('project-area-label'),
            style: inlineLabelStyle(context),
          ),
          if (supported)
            TextButton.icon(
              key: const Key('project-area-edit'),
              onPressed: editable ? () => changeArea(project) : null,
              icon: const Icon(Icons.folder_outlined, size: 16),
              label: Text(project.area == null ? '領域を付ける' : '領域を変える'),
            ),
        ],
      ),
    );
  }

  List<Widget> projectView(HubProject project) {
    final now = DateTime.now(),
        requested = repo.projectStatusRequestIdFor(project.id) != null,
        defining =
            repo.projectDefinitionRequestIdFor(project.id) != null ||
            repo.projectAreaRequestIdFor(project.id) != null,
        merging = repo.projectMergeRequestIdFor(project.id) != null,
        mergeTarget = repo.projects[project.mergeTarget],
        sources = repo.mergedSources(project.id),
            // 統合と取り消しは、統合済みのプロジェクトでも依頼できる（取り消しのため）。
            mergeable =
            !c.loading &&
            !c.saving &&
            !requested &&
            !defining &&
            !merging &&
            c.captureWarning == null &&
            project.definitionHash != null,
        editable =
            !c.loading &&
            !c.saving &&
            !requested &&
            !defining &&
            !merging &&
            !project.merged &&
            c.captureWarning == null &&
            project.definitionHash != null,
        changes = c.changesSince(project, visit: true),
        added = changes?.added.map((i) => i.id).toSet() ?? const <String>{};
    final theme = Theme.of(context);
    // 見出しの下の操作は、行の操作より一回り大きいが、本文より目立たない大きさにそろえる。
    final actionStyle = compactOutlinedStyle(context);
    // 本体がいつも付ける「未検証の要約」の注意は、欄の見出しの下に小さく添える（毎回の大きな注意にしない）。
    // 「やらない」にした候補のうち、項目一覧の項目（[HubProject.excludedItems]）には載っていないもの。
    final declined = [
      for (final d in repo.droppedIn(project.id))
        if (d.way is RestoreCandidates) d,
    ];
    final summaryNote = project.warnings.where(
          (w) => w == HubProject.summaryWarning,
        ),
        problems = project.warnings.where(
          (w) => w != HubProject.summaryWarning,
        );
    return [
      title(
        label: 'プロジェクト · ${project.lifecycleLabel}',
        project.title,
        '${projectStatusLine(project, now)}\n最新の根拠: ${timeLabel(project.lastEvidenceAt)} · 要約の生成: ${timeLabel(project.generatedAt)}',
      ),
      // 休止・完了にしたときに本人が残した締めのひとこと（再開するときの手がかりなど）。
      if (repo.statusNoteFor(project.id) case final closing?)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NoticeBox(
            '${statusNoteLabels[closing.status]}（${projectLifecycleLabels[closing.status]}にしたとき${DateTime.tryParse(closing.changedAt) == null ? '' : '・${timeLabel(DateTime.tryParse(closing.changedAt))}'}）:\n${closing.note}',
            key: const Key('project-status-note'),
          ),
        ),
      ...resumePanel(project, editable),
      projectOutcome(project, editable),
      projectNotDoing(project, editable),
      projectArea(project, editable),
      projectGoals(project),
      milestonesPanel(project, editable),
      metricsPanel(project, editable),
      concernsPanel(project, editable),
      if (project.stale(now))
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NoticeBox(
            '$projectStaleDays日を超えて新しいメモがなく、その間に繰り返しの完了もありません。続けるか、休みにするか、終わりにするかを決めてください。${project.outcomeLines.isEmpty ? '' : '\nどうなったら終わりか: ${project.outcomeLines.join(' / ')}'}',
            key: const Key('project-stale'),
          ),
        ),
      if (requested)
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: NoticeBox('状態の変更を依頼済みです。Mac miniで処理されると反映されます。'),
        ),
      if (project.nowConflict case final conflict?)
        conflictPanel(project, conflict),
      if (mergeTarget != null)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NoticeBox(
                'このプロジェクトは「${mergeTarget.title}」に統合済みです。このプロジェクトを指定したメモ・完了報告・日付は、統合先のものとして読みます。現在地と次の一手は統合先で確認してください。',
                key: const Key('project-merged'),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('project-merge-target'),
                    onPressed: () =>
                        widget.onNavigate('project:${mergeTarget.id}'),
                    icon: const Icon(Icons.arrow_forward, size: 18),
                    label: Text('統合先「${mergeTarget.title}」を開く'),
                  ),
                  // 取り消せるのは直接の統合先からだけ（本体と同じ）。
                  if (project.mergedInto == mergeTarget.id)
                    OutlinedButton.icon(
                      key: const Key('project-unmerge'),
                      onPressed: mergeable
                          ? () => unmergeProject(project)
                          : null,
                      icon: const Icon(Icons.call_split, size: 18),
                      label: const Text('統合を取り消す'),
                    ),
                ],
              ),
            ],
          ),
        ),
      if (sources.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NoticeBox(
                '統合されたプロジェクト: ${sources.map((p) => p.title).join('、')}\nこれらを指定したメモ・完了報告・日付も、このプロジェクトのものとして読んでいます。',
                key: const Key('project-merge-sources'),
              ),
              // 統合済みのプロジェクトはメニューに出さないので、取り消しのためにここから開けるようにする。
              Wrap(
                spacing: 4,
                children: [
                  for (final source in sources)
                    TextButton(
                      key: Key('project-merge-source-${source.id}'),
                      onPressed: () =>
                          widget.onNavigate('project:${source.id}'),
                      child: Text('「${source.title}」を開く'),
                    ),
                ],
              ),
            ],
          ),
        ),
      if (merging)
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: NoticeBox(
            '統合（または取り消し）を依頼済みです。Mac miniで処理されると反映されます。',
            key: Key('project-merge-requested'),
          ),
        ),
      if (defining)
        const Padding(
          padding: EdgeInsets.only(bottom: 10),
          child: NoticeBox(
            '呼び名とキーワード（または「どうなったら終わりか」・領域）の変更を依頼済みです。Mac miniで処理されると反映されます。',
            key: Key('project-definition-requested'),
          ),
        ),
      // メモがどのプロジェクトのものかを見分ける手がかり。
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: SelectableText(
          '呼び名: ${project.aliases.isEmpty ? 'なし' : project.aliases.join('・')} · キーワード: ${project.keywords.isEmpty ? 'なし' : project.keywords.join('・')}（メモを見分ける手がかり）',
          key: const Key('project-terms'),
          style: theme.textTheme.bodySmall,
        ),
      ),
      // 手がかりのないメモに繰り返し出る語（本体が拾ったキーワードの候補）。開くと「呼び名とキーワード」で加える・候補にしないを選べる。
      if (repo.keywordHintsFor(project) case final hints when hints.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TextButton.icon(
              key: const Key('project-keyword-hints'),
              style: actionStyle,
              onPressed: editable ? () => changeDefinition(project) : null,
              icon: const Icon(Icons.lightbulb_outline, size: 16),
              label: Text(
                'キーワードの候補: ${hints.take(3).map((h) => h.term).join('・')}${hints.length > 3 ? ' ほか${hints.length - 3}件' : ''}',
              ),
            ),
          ),
        ),
      for (final warning in problems)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NoticeBox(warning),
        ),
      if (changes != null && !changes.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: NoticeBox(
            [
              '前回見てから: 新しい項目${changes.added.length}件・外れた項目${changes.removed.length}件',
              for (final item in changes.removed.take(5))
                '外れた（${sectionLabels[item.section] ?? item.section}）: ${item.text.isEmpty ? '（本文は記録していません）' : item.shown}',
              if (changes.removed.length > 5)
                'ほか${changes.removed.length - 5}件',
            ].join('\n'),
            key: const Key('project-changes'),
          ),
        ),
      const SizedBox(height: 6),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            key: const Key('project-pin'),
            style: actionStyle,
            onPressed: () => togglePin(project),
            icon: Icon(
              repo.isPinned(project.id)
                  ? Icons.push_pin
                  : Icons.push_pin_outlined,
              size: 18,
            ),
            label: Text(repo.isPinned(project.id) ? 'ピン留めを外す' : 'ピン留め'),
          ),
          OutlinedButton.icon(
            key: const Key('project-history'),
            style: actionStyle,
            onPressed: project.history == null
                ? null
                : () => showHistory(project),
            icon: const Icon(Icons.timeline, size: 18),
            label: Text(project.history == null ? '経緯（未生成）' : '経緯'),
          ),
          // 資料のページは、資料のあるプロジェクトにだけ本体が作る。資料の一覧を書く本体なら、空の資料棚も開ける。
          // 統合済みのプロジェクトの資料は統合先にまとまるので、統合先の資料を開く。
          if ((mergeTarget ?? project).shelf != null ||
              repo.referenceIndex != null)
            OutlinedButton.icon(
              key: const Key('project-shelf'),
              style: actionStyle,
              onPressed: () => showShelf(mergeTarget ?? project),
              icon: const Icon(Icons.bookmarks_outlined, size: 18),
              label: Text(mergeTarget == null ? '資料' : '資料（統合先）'),
            ),
          OutlinedButton.icon(
            key: const Key('project-guided'),
            style: actionStyle,
            onPressed: c.loading || c.captureWarning != null
                ? null
                : () => showGuided(context, c, project: project.id),
            icon: const Icon(Icons.checklist, size: 18),
            label: const Text('AIと考える'),
          ),
          OutlinedButton.icon(
            key: const Key('copy-context'),
            style: actionStyle,
            onPressed: c.loading
                ? null
                : () async {
                    try {
                      final text = await c.context(project.id);
                      await Clipboard.setData(ClipboardData(text: text));
                      if (mounted) {
                        notice(context, 'AIに渡す文章をコピーしました');
                      }
                    } catch (e) {
                      if (mounted) {
                        notice(context, HubController.message(e));
                      }
                    }
                  },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('AIに渡す文章をコピー'),
          ),
          // ふだん使わない変更は「…」にまとめる。
          PopupMenuButton<VoidCallback>(
            key: const Key('project-more'),
            tooltip: 'ほかの操作',
            icon: const Icon(Icons.more_horiz),
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(
                key: const Key('project-status'),
                enabled: editable,
                value: () => changeStatus(project),
                child: const Text('状態を変える（休み・完了など）'),
              ),
              PopupMenuItem(
                key: const Key('project-definition'),
                enabled: editable,
                value: () => changeDefinition(project),
                child: Text(
                  repo.intakeFeatures.projectOutcome == null
                      ? '呼び名とキーワードを変える'
                      : '呼び名・キーワード・「どうなったら終わりか」を変える',
                ),
              ),
              // 手で書いた統合先が見つからない・循環している定義は、直すまで統合を依頼できない（本体が断る）。
              if (!project.merged && project.mergedInto == null)
                PopupMenuItem(
                  key: const Key('project-merge'),
                  // ほかのプロジェクトの統合先になっているプロジェクトは、統合元にできない（本体と同じ）。
                  enabled: mergeable && sources.isEmpty,
                  value: () => mergeProject(project),
                  child: const Text('ほかのプロジェクトへ統合'),
                ),
              // 期間のある目標を置き、このプロジェクトを結ぶ（ほかの目標に結ぶのは、「プロジェクト」の目標の「…」から）。
              if (repo.intakeFeatures.goals &&
                  !project.merged &&
                  project.lifecycle == 'active')
                PopupMenuItem(
                  key: const Key('project-goal-add'),
                  enabled:
                      goalsEditable &&
                      !busy &&
                      (repo.goals?.goals.length ?? 0) <
                          repo.intakeFeatures.goalLimits!.max,
                  value: () =>
                      editGoal(context, c, null, withProject: project.id),
                  child: const Text('目標を置いてこのプロジェクトを結ぶ'),
                ),
              if (canAddConcerns(project))
                PopupMenuItem(
                  key: const Key('project-concerns-add'),
                  enabled:
                      editable && repo.concernsRequestIdFor(project.id) == null,
                  value: () => editProjectConcerns(context, c, project),
                  child: const Text('懸念を置く（起きたら困ること）'),
                ),
            ],
          ),
        ],
      ),
      for (final section in [
        ('current', '現在地'),
        ('next', '次の一手'),
        ('open', 'まだ決めていないこと'),
        ('proposals', 'やることの候補'),
      ]) ...[
        sectionHeading(
          section.$2,
          note: section.$1 == 'current' && summaryNote.isNotEmpty
              ? summaryNote.first
              : null,
          trailing: [
            // 本人が決めた行動を、AIの整理を待たずに次の一手へ載せる。統合済みのプロジェクトには追加しない。
            if (section.$1 == 'next' &&
                !project.merged &&
                c.repository?.intakeFeatures.actions == true)
              TextButton.icon(
                key: const Key('project-add-action'),
                onPressed: busy || c.composing
                    ? null
                    : () => addAction(project: project),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('次の一手を足す'),
              ),
            // 作業要約を待たずに、今どうなっているかを自分の言葉で書く。
            if (section.$1 == 'current' &&
                !project.merged &&
                c.repository?.intakeFeatures.projectCurrent == true)
              TextButton.icon(
                key: const Key('project-current-edit'),
                onPressed:
                    busy ||
                        c.composing ||
                        repo.pendingCurrentOf(project.id) != null
                    ? null
                    : () => editProjectCurrent(context, c, project),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(
                  project.ownCurrent == null ? '現在地を書く' : '現在地を書き直す',
                ),
              ),
            // 決めたい問いを、AIの整理を待たずに未解決へ載せる。
            if (section.$1 == 'open' &&
                !project.merged &&
                c.repository?.intakeFeatures.actionQuestions == true)
              TextButton.icon(
                key: const Key('project-add-question'),
                onPressed: busy || c.composing
                    ? null
                    : () => addAction(project: project, question: true),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('決めたいことを足す'),
              ),
          ],
        ),
        entryCard([
          if (section.$1 == 'current' &&
              (project.ownCurrent == null ||
                  !project.sections['current']!.any((e) => e.own)))
            ...ownCurrentRows(project),
          if (section.$1 == 'next')
            for (final action in project.pendingActions)
              pendingActionRow(action),
          if (section.$1 == 'open')
            for (final question in project.pendingQuestions)
              pendingActionRow(question),
          if (project.sections[section.$1]!.isEmpty &&
              (section.$1 != 'current' ||
                  project.ownCurrent == null &&
                      repo.pendingCurrentOf(project.id) == null) &&
              (section.$1 != 'next' || project.pendingActions.isEmpty) &&
              (section.$1 != 'open' || project.pendingQuestions.isEmpty))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                project.generatedAt == null ? 'まだAIが読み取っていません。' : 'いまは、ありません。',
                style: theme.textTheme.bodySmall,
              ),
            ),
          // 本人が書いた現在地は、NOWと同じ位置（書いた日と作業要約の日の新しいほうが上）に1つにまとめて示す。
          for (final (i, entry) in project.sections[section.$1]!.indexed)
            // 項目一覧だけが届いていない間は、NOWの行のまま示す。
            if (!entry.own || project.ownCurrent == null)
              nowEntry(project, section.$1, entry, added)
            else if (!project.sections[section.$1]!
                .take(i)
                .any((e) => e.own))
              ...ownCurrentRows(project),
        ]),
      ],
      // このプロジェクトで決めたこと（選んだ案・理由・答え合わせ）。
      ...decisionsSection(project),
      // このプロジェクトで採用した方針（AIへ渡している内容）。
      ...projectPolicySection(context, c, project.id),
      // このプロジェクトの増えた・片付けたの週ごとの推移。
      ...flowSection(scope: project.id),
      // 本人が記録から残した抜き書き。
      ...excerptsSection(project),
      if (project.resolvedItems.isNotEmpty) ...[
        sectionHeading('片付けたこと'),
        Card(
          key: const Key('resolved-items'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in project.resolvedItems)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item.section == 'next' ? '完了' : '決まった'}: ${item.shown}（${timeLabel(item.resolvedAt)}）',
                        ),
                      ),
                      repo.itemRequestIdFor(item.key) != null
                          ? const Text(
                              '報告済み（反映待ち）',
                              style: TextStyle(fontSize: 12),
                            )
                          : TextButton(
                              key: Key('reopen-${item.key.substring(0, 12)}'),
                              onPressed: busy
                                  ? null
                                  : () => reportItem(project, item, 'reopen'),
                              child: const Text('元に戻す'),
                            ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
      if (project.excludedItems.isNotEmpty || declined.isNotEmpty) ...[
        sectionHeading(
          '外したこと',
          note: '「もうやらない」「決めなくてよい」や、AIの読み違いで外したものです。「片付けたこと」とは分けて並べます。理由と一言は、次からの読み取りでAIへ渡します。',
        ),
        Card(
          key: const Key('excluded-items'),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final item in project.excludedItems)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${item.section == 'next' ? '次の一手' : 'まだ決めていないこと'}: ${item.shown}\n理由: ${exclusionReasonText(item.exclusionReason, item.exclusionLine)}${item.exclusionNote == null ? '' : '（${item.exclusionNote}）'}（${timeLabel(item.resolvedAt)}）',
                        ),
                      ),
                      repo.itemRequestIdFor(item.key) != null
                          ? const Text(
                              '報告済み（反映待ち）',
                              style: TextStyle(fontSize: 12),
                            )
                          : TextButton(
                              key: Key('reopen-${item.key.substring(0, 12)}'),
                              onPressed: busy
                                  ? null
                                  : () => reportItem(project, item, 'reopen'),
                              child: const Text('元に戻す'),
                            ),
                    ],
                  ),
                // 「やらない」にした候補（項目一覧の項目には、もう載っていない）。
                for (final d in declined)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'やることの候補: ${d.shown}\n理由: やらない（${timeLabel(d.at)}）',
                        ),
                      ),
                      repo.returning(d)
                          ? const Text(
                              '報告済み（反映待ち）',
                              style: TextStyle(fontSize: 12),
                            )
                          : TextButton(
                              key: Key('reopen-${d.key.substring(0, 12)}'),
                              onPressed: busy ? null : () => bringBack(d),
                              child: const Text('元に戻す'),
                            ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
      if (project.drafts.isNotEmpty) ...[
        sectionHeading(
          'コミット履歴の下書き',
          note: '設定したリポジトリのコミット件名から作った下書きです。文を直してメモとして保存するか、「送らない」で片付けてください。',
        ),
        for (final draft in project.drafts)
          Card(
            key: Key('draft-${draft.id}'),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 14, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${draft.repo} · コミット${draft.commitCount}件 · 作成 ${timeLabel(draft.createdAt)}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(draft.text),
                  const SizedBox(height: 8),
                  if (repo.draftRequestIdFor(draft.id) != null)
                    Text('操作済み（反映待ち）', style: noteStyle(context))
                  else
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton(
                          key: Key('draft-use-${draft.id}'),
                          onPressed: busy || c.composing
                              ? null
                              : () => showCapture(
                                  context,
                                  c,
                                  draft: draft,
                                  onNavigate: widget.onNavigate,
                                ),
                          child: const Text('メモとして保存'),
                        ),
                        TextButton(
                          key: Key('draft-dismiss-${draft.id}'),
                          onPressed: busy ? null : () => dismissDraft(draft),
                          child: const Text('送らない'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
      ],
      // 本人がメモに [[プロジェクト名]] と書いたメモ（統合したプロジェクトは統合先に集まる）。
      ...backlinkSection(repo.projectBacklinks(project.id), tag: 'project'),
      if (project.notes.trim().isNotEmpty) ...[
        sectionHeading('手動メモ'),
        SafeMarkdown(
          text: project.notes,
          sourcePath: repo.records[project.nowRecordId]?.path ?? '',
          controller: c,
          onRecord: open,
        ),
        const SizedBox(height: 24),
      ],
      if (project.nowRecordId != null)
        TextButton(
          onPressed: () => open(project.nowRecordId!),
          child: const Text('現状の本文と出典・日時を開く'),
        ),
    ];
  }
}
