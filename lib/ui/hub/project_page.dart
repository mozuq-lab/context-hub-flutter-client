import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../labels.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/selectable_phrase.dart';
import '../look/tap.dart';
import '../look/text_width.dart';
import '../shell/sync_panel.dart';
import 'columns.dart';
import 'concern_section.dart';
import 'confirm_groups.dart';
import 'decisions_section.dart';
import 'goal_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'milestone_section.dart';
import 'next_add.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_about.dart';
import 'project_actions.dart';
import 'project_closed.dart';
import 'project_current.dart';
import 'project_pane.dart';
import 'resume_section.dart';
import 'screen_head.dart';
import 'someday_page.dart';

/// プロジェクトの画面。
///
/// まん中に、いまどうなっているか（現在地）・やること（次の一手）・決めることを上から並べ、決めたことと片付けたことを続ける。
/// 右の欄には、AIが拾った候補・最近のメモ・数字などを添える（狭い画面では、まん中の列の続きに並べる）。
/// ふだん使わない設定と読みものは、「…」の「このプロジェクトについて」にまとめる（project_about.dart）。
extension HubProjectPage on HubViewState {
  static const _shelved = 'project-shelved';

  /// 定義や状態を変える依頼を送れるか。[mergeable]は、統合と取り消しを依頼できるか（統合済みのプロジェクトでも、取り消しのために
  /// 依頼できる）。
  ({bool editable, bool mergeable}) projectGate(HubProject project) {
    final open =
        !c.loading &&
        !c.saving &&
        c.captureWarning == null &&
        project.definitionHash != null &&
        repo.projectStatusRequestIdFor(project.id) == null &&
        repo.projectDefinitionRequestIdFor(project.id) == null &&
        repo.projectAreaRequestIdFor(project.id) == null &&
        repo.projectMergeRequestIdFor(project.id) == null;
    return (editable: open && !project.merged, mergeable: open);
  }

  Widget projectScreen(HubProject project, List<Widget> notices) {
    final now = DateTime.now(),
        changes = c.changesSince(project, visit: true),
        groups = ConfirmGroups(
          repo,
          now: now,
          picked: c.today.keys,
          of: project,
        ),
        list = groups.next,
        rows = _nextRows(list),
        gate = projectGate(project);
    NextView viewOf(NextList list, ColumnFrame frame) => NextView(
      list: list,
      wide: frame.wide,
      shape: frame.shape,
      gutter: frame.gutter,
      added: {
        project.id: {
          for (final i in changes?.added ?? const <SeenItem>[]) i.id,
        },
      },
    );
    return columns(
      at: widget.page,
      rows: [
        for (final row in [...rows, ...groups.openRows, ...list.candidates])
          row.id,
      ],
      notices: notices,
      middle: (frame) {
        final next = viewOf(list, frame), open = viewOf(groups.openList, frame);
        return [
          _head(project, frame),
          nextInset(_aims(project, editable: gate.editable)),
          for (final note in _notes(project, now, gate, changes))
            Padding(
              key: note.key == null ? null : ValueKey(('note', note.key)),
              padding: const EdgeInsets.only(top: 16),
              child: nextInset(note),
            ),
          if (!project.merged) ...[
            if (milestonesAhead(project, editable: gate.editable)
                case final line?)
              Padding(
                key: const ValueKey('part-project-milestones'),
                padding: const EdgeInsets.only(top: 22),
                child: nextInset(line),
              ),
            currentPart(project, open, groups.readings),
            _nextPart(project, list, rows, next),
            _openPart(project, groups, open, editable: gate.editable),
            ?decisionsPart(project, next),
            // 狭い画面では、右の欄の代わりに、ここへ続ける。
            if (!frame.wide)
              for (final part in projectAside(
                project,
                next,
                editable: gate.editable,
              ))
                Padding(
                  key: part.key == null ? null : ValueKey(('aside', part.key)),
                  padding: EdgeInsets.only(
                    top: HubLook.of(context).touch ? 28 : 32,
                  ),
                  child: part,
                ),
          ],
          for (final (i, part) in closedParts(project).indexed)
            Padding(
              key: ValueKey(('closed', part.key)),
              padding: EdgeInsets.only(top: i == 0 ? 24 : 0),
              child: part,
            ),
        ];
      },
      side: ({required roomy}) => sidePane(
        nextPickedRow(),
        today: list.today,
        roomy: roomy,
        idleLabel: 'このプロジェクトの候補と最近のメモ',
        idle: () => nextStack(gap: 28, [
          if (project.merged)
            paneSay('統合済みのプロジェクトです。メモや候補は、統合先の画面に並びます。')
          else
            ...projectAside(
              project,
              NextView(
                list: list,
                shape: HubRowShape.below,
                added: const {},
                wide: true,
              ),
              editable: gate.editable,
            ),
        ]),
      ),
    );
  }

  // ---- 頭 ----

  Widget _head(HubProject project, ColumnFrame frame) {
    final look = HubLook.of(context),
        wide = frame.wide,
        size = look.touch ? 48.0 : look.iconBox + 0.0,
        style = wide
            ? look.headingStyle
            : look.sectionStyle(look.title + 2),
        line =
            MediaQuery.textScalerOf(context).scale(style.fontSize!) *
            style.height!,
        height = math.max(line, look.touch ? 48.0 : 40.0);
    // 長い題が折り返しても、印とボタンは題の1行目にそろえる。
    Widget level(Widget child) => SizedBox(
      height: height,
      child: Center(widthFactor: 1, child: child),
    );
    final back = IconButton(
          key: const Key('page-back'),
          tooltip: '戻る',
          constraints: BoxConstraints.tightFor(width: size, height: size),
          padding: EdgeInsets.zero,
          onPressed: widget.shell.back,
          icon: const HubIcon(HubIcons.back, size: 20),
        ),
        more = IconButton(
          key: const Key('project-more'),
          tooltip: 'このプロジェクトについて',
          focusNode: nextLine(aboutId(project)),
          constraints: BoxConstraints.tightFor(width: size, height: size),
          padding: EdgeInsets.zero,
          onPressed: () => openPane(aboutId(project), wide: wide),
          icon: const HubIcon(HubIcons.more, size: 20),
        ),
        title = Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: Padding(
                padding: EdgeInsets.only(top: (height - line) / 2),
                child: Semantics(
                  header: true,
                  child: PhraseText(
                    project.title,
                    key: const Key('project-title'),
                    style: style,
                  ),
                ),
              ),
            ),
            level(guideMark),
          ],
        );
    if (wide) {
      // マウスで使うときは、戻るの印を行の印に、題を行の文にそろえる。
      final edge = look.touch ? 0.0 : HubRow.overhang(look) + 10 - size / 2;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: edge),
          level(back),
          SizedBox(width: look.touch ? 0 : 32 - 10 - size / 2),
          Expanded(child: title),
          const SizedBox(width: 12),
          level(_copyButton(project, words: true)),
          const SizedBox(width: 4),
          level(more),
          SizedBox(width: look.touch ? 0 : HubRow.overhang(look)),
        ],
      );
    }
    final sync = syncMark(iconOnly: true);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            const place = 'プロジェクト';
            final left =
                    box.maxWidth -
                    size * 2 -
                    (sync == null ? 0 : SyncButton.iconWidth(look)),
                copy = _copyWidth(look),
                words = copy <= left,
                named =
                    words &&
                    copy + textWidth(context, place, look.noteStyle) + 12 <=
                        left;
            return Row(
              children: [
                back,
                Expanded(
                  child: named
                      ? ExcludeSemantics(
                          child: Text(place, style: look.noteStyle),
                        )
                      : const SizedBox.shrink(),
                ),
                _copyButton(project, words: words),
                more,
                ?sync,
              ],
            );
          },
        ),
        nextInset(title),
      ],
    );
  }

  static const _copyLabel = 'AIに渡す文章';

  /// 文字も出したときの、「AIに渡す文章」のボタンの幅。
  double _copyWidth(HubLook look) =>
      textWidth(
        context,
        _copyLabel,
        look.bodyStyle.copyWith(fontWeight: FontWeight.w600),
      ) +
      16 +
      8 +
      32;

  /// AIに渡す文章をコピーする。狭くて文字が入らなければ、印だけにする（[words]がfalse）。
  Widget _copyButton(HubProject project, {required bool words}) {
    const icon = HubIcon(HubIcons.copy, size: 16);
    final look = HubLook.of(context),
        copy = c.loading ? null : () => _copyContext(project);
    if (!words) {
      return IconButton(
        key: const Key('copy-context'),
        tooltip: '$_copyLabelをコピー',
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        padding: EdgeInsets.zero,
        onPressed: copy,
        icon: const HubIcon(HubIcons.copy, size: 20),
      );
    }
    return Tooltip(
      message: 'このプロジェクトのことを、ほかのAIに伝える文章をコピーします',
      excludeFromSemantics: true,
      child: Semantics(
        hint: 'コピーします',
        child: OutlinedButton(
          key: const Key('copy-context'),
          style: OutlinedButton.styleFrom(
            padding: EdgeInsets.symmetric(horizontal: look.touch ? 14 : 12),
          ),
          onPressed: copy,
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [icon, SizedBox(width: 8), Text(_copyLabel)],
          ),
        ),
      ),
    );
  }

  Future<void> _copyContext(HubProject project) async {
    try {
      final text = await c.context(project.id);
      await Clipboard.setData(ClipboardData(text: text));
      told.say('AIに渡す文章をコピーしました');
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 名前のすぐ下に置く、「どうなったら終わりか」と、結んだ目標。
  Widget _aims(HubProject project, {required bool editable}) {
    final look = HubLook.of(context),
        lines = project.outcomeLines,
        writes = repo.intakeFeatures.projectOutcome != null && !project.merged,
        edit = writes && editable ? () => changeDefinition(project) : null,
        goals = projectGoals(project);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (lines.isNotEmpty)
          Padding(
            key: const Key('project-outcome'),
            padding: EdgeInsets.only(top: look.touch ? 0 : 6),
            child: Transform.translate(
              offset: const Offset(-6, 0),
              child: HubTap(
                key: const Key('project-outcome-edit'),
                radius: 6,
                label: 'どうなったら終わりか: ${lines.join('、')}',
                onTap: edit,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: look.touch ? 10 : 3,
                  ),
                  child: PhraseText(
                    lines.join('\n'),
                    key: const Key('project-outcome-text'),
                    style: look.ownStyle(look.large).copyWith(height: 1.6),
                  ),
                ),
              ),
            ),
          )
        else if (writes)
          HubLink(
            '＋ どうなったら終わりかを書く',
            key: const Key('project-outcome-empty'),
            onPressed: edit,
          ),
        if (goals != null)
          Padding(padding: const EdgeInsets.only(top: 4), child: goals),
      ],
    );
  }

  // ---- 知らせ ----

  /// 頭の下に並べる知らせ（休んでいる・止まっている・統合済み・反映待ちなど）。
  List<Widget> _notes(
    HubProject project,
    DateTime now,
    ({bool editable, bool mergeable}) gate,
    ProjectChanges? changes,
  ) {
    final look = HubLook.of(context), today = hubToday(now);
    Widget say(String text, {Key? key, Color? color}) => PhraseText(
      text,
      key: key,
      style: look.bodyStyle.copyWith(color: color),
    );
    Widget small(String text, {Key? key}) =>
        PhraseText(text, key: key, style: look.noteStyle);
    Widget actions(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 18,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      ),
    );
    final into = repo.projects[project.mergeTarget],
        sources = repo.mergedSources(project.id),
        status = repo.projectStatusRequestIdFor(project.id),
        merging = repo.projectMergeRequestIdFor(project.id),
        defining =
            repo.projectDefinitionRequestIdFor(project.id) ??
            repo.projectAreaRequestIdFor(project.id),
        problems = project.warnings.where(
          (w) => w != HubProject.summaryWarning,
        ),
        days = project.lastActivityAt == null
            ? 0
            : now.difference(project.lastActivityAt!).inDays;
    return [
      if (project.nowConflict case final conflict?) _conflict(project, conflict),
      if (into != null)
        HubNote(
          key: const Key('project-merged'),
          children: [
            say('「${into.title}」に統合済みです。'),
            small('このプロジェクトを指定したメモ・完了・日付は、統合先のものとして読みます。現在地と次の一手は、統合先で確認してください。'),
            actions([
              FilledButton(
                key: const Key('project-merge-target'),
                onPressed: () => widget.onNavigate('project:${into.id}'),
                child: const Text('統合先を開く'),
              ),
              // 取り消せるのは直接の統合先からだけ（本体と同じ）。
              if (project.mergedInto == into.id)
                HubLink(
                  '統合を取り消す',
                  key: const Key('project-unmerge'),
                  onPressed: gate.mergeable
                      ? () => unmergeProject(project)
                      : null,
                ),
            ]),
          ],
        ),
      if (!project.merged && project.lifecycle != 'active')
        _resting(project, gate, today)
      else if (project.stale(now))
        HubNote(
          key: const Key('project-stale'),
          children: [
            say('$days日、動きがありません。'),
            small('続けるなら、次の一手を1つ決めておくと動き出しやすくなります。'),
            actions([
              OutlinedButton(
                key: const Key('project-stale-rest'),
                onPressed: gate.editable
                    ? () => changeStatus(project, initial: 'paused')
                    : null,
                child: const Text('しばらく休む'),
              ),
              HubLink(
                '終わりにする',
                key: const Key('project-stale-finish'),
                onPressed: gate.editable
                    ? () => changeStatus(project, initial: 'done')
                    : null,
              ),
            ]),
          ],
        ),
      for (final (id, key, text) in [
        (status, 'project-status-requested', '状態の変更は、まだ反映されていません。'),
        (merging, 'project-merge-requested', '統合（または取り消し）の依頼は、まだ反映されていません。'),
        (
          defining,
          'project-definition-requested',
          '呼び名・キーワード・「どうなったら終わりか」・領域の変更は、まだ反映されていません。',
        ),
      ])
        if (id != null) waitingLine(text, key: Key(key), requestId: id),
      if (sources.isNotEmpty)
        HubNote(
          key: const Key('project-merge-sources'),
          children: [
            say('統合したプロジェクト: ${sources.map((p) => p.title).join('、')}'),
            small('これらを指定したメモ・完了・日付も、このプロジェクトのものとして読んでいます。'),
            // 統合済みのプロジェクトは左の並びに出さないので、取り消しのためにここから開けるようにする。
            actions([
              for (final source in sources)
                HubLink(
                  '「${source.title}」を開く',
                  key: Key('project-merge-source-${source.id}'),
                  onPressed: () => widget.onNavigate('project:${source.id}'),
                ),
            ]),
          ],
        ),
      for (final warning in problems)
        HubNote(late: true, children: [say(warning)]),
      if (changes != null && !changes.isEmpty)
        HubNote(
          key: const Key('project-changes'),
          children: [
            say(
              '前回見てから、${[
                if (changes.added.isNotEmpty) '新しい項目が${changes.added.length}件',
                if (changes.removed.isNotEmpty) '外れた項目が${changes.removed.length}件',
              ].join('、')}あります。',
            ),
            for (final item in changes.removed.take(5))
              small(
                '外れた（${sectionLabels[item.section] ?? item.section}）: ${item.text.isEmpty ? '（本文は記録していません）' : item.shown}',
              ),
            if (changes.removed.length > 5)
              small('ほか${changes.removed.length - 5}件'),
          ],
        ),
    ];
  }

  /// 休んでいる・終わったプロジェクトの様子。そうしたときのひとこと・また始めるかを考える日と、また始める操作。
  Widget _resting(
    HubProject project,
    ({bool editable, bool mergeable}) gate,
    String today,
  ) {
    final look = HubLook.of(context),
        paused = project.lifecycle == 'paused',
        closing = repo.statusNoteFor(project.id),
        entry = repo.pausedEntryOf(project.id),
        on = entry?.resumeOn,
        at = DateTime.tryParse(closing?.changedAt ?? ''),
        waiting =
            repo.somedayReviewRequestIdFor('project', project.id) != null,
        // 日を決められるのは、対応した本体で休んでいるときだけ。
        dated =
            entry != null && (on != null || repo.intakeFeatures.projectResume);
    return HubNote(
      key: const Key('project-resting'),
      children: [
        PhraseText(
          paused ? '休んでいます。' : '終わったプロジェクトです。',
          style: look.bodyStyle,
        ),
        // 休みや終わりにしたときに、自分で残したひとこと（また始めるときの手がかりなど）。
        if (closing != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Column(
              key: const Key('project-status-note'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectablePhrase(
                  closing.note,
                  style: look.ownStyle(look.row),
                ),
                Text(
                  [
                    statusNoteLabels[closing.status]!,
                    if (at != null) nextWritten(hubToday(at), today),
                  ].join('・'),
                  style: look.noteStyle,
                ),
              ],
            ),
          ),
        if (dated)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              key: const Key('project-resume'),
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'また始めるかを考える日: ${on == null ? '決めていません' : nextDate(on, today)}',
                  style: look.noteStyle.copyWith(
                    color: on != null && on.compareTo(today) <= 0
                        ? look.shu
                        : null,
                  ),
                ),
                if (waiting)
                  Text('反映待ち', style: look.noteStyle)
                else if (repo.intakeFeatures.projectResume)
                  HubLink(
                    on == null ? '決める' : '変える',
                    key: const Key('project-resume-edit'),
                    size: look.small,
                    semanticLabel: 'また始めるかを考える日を${on == null ? '決める' : '変える'}',
                    onPressed: gate.editable && !busy
                        ? () => restProject(entry)
                        : null,
                  ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: OutlinedButton(
            key: const Key('project-resume-start'),
            onPressed: gate.editable && !waiting
                ? () => entry != null
                      ? startSomeday(entry, null, project)
                      : changeStatus(project, initial: 'active')
                : null,
            child: const Text('また始める'),
          ),
        ),
      ],
    );
  }

  /// 手で書き換えたため更新が止まったまとめ（NOW.md）の説明と、AIの版に戻す操作。
  Widget _conflict(HubProject project, NowConflict conflict) {
    const shown = 8;
    final look = HubLook.of(context),
        lines = conflict.manualLines,
        requested = repo.conflictRequestIdFor(project.id);
    return HubNote(
      key: const Key('now-conflict'),
      late: true,
      children: [
        PhraseText(
          'まとめの更新が止まっています。',
          style: look.bodyStyle.copyWith(fontWeight: FontWeight.w600),
        ),
        PhraseText(
          '自動で作られる部分が手で書き換えられているため、${timeLabel(project.generatedAt)}から更新されていません。'
          '下の内容は、止まったときのものです${conflict.count > 1 ? '（作り直した版が${conflict.count}件、別に残してあります）' : ''}。',
          style: look.noteStyle,
        ),
        const SizedBox(height: 8),
        PhraseText(
          lines.isEmpty
              ? '手で変えた行は見つかりませんでした（行の削除や並べ替えだけの可能性があります）。'
              : '手で変えた行${conflict.comparedWithGenerated ? '' : '（最新のAIの版との違いです。AIの側で変わったところも含みます）'}:',
          style: look.noteStyle.copyWith(color: look.ink),
        ),
        for (final line in lines.take(shown))
          Text(line, style: look.noteStyle),
        if (lines.length > shown)
          Text('ほか${lines.length - shown}行', style: look.noteStyle),
        const SizedBox(height: 10),
        if (requested != null)
          waitingLine('AIの版に戻す依頼は、まだ反映されていません。', requestId: requested)
        else
          OutlinedButton(
            key: const Key('conflict-resolve'),
            onPressed: c.loading || c.saving || c.captureWarning != null
                ? null
                : () => resolveConflict(project, conflict),
            child: const Text('AIの版に戻す'),
          ),
      ],
    );
  }

  // ---- 次の一手 ----

  /// 「次の一手」に並べる行。取りかかっているもの・先に済ませることが片付いたもの・期日の近いもの・約束・ふつうのもの・
  /// 目安の過ぎたもの・返事待ちの順。
  List<NextRow> _nextRows(NextList list) => [
    ...list.progress,
    ...list.ready,
    ...list.due,
    ...list.promised,
    for (final group in [...list.projects, ...list.stale]) ...group.rows,
    ...list.softLate,
    ...list.replies,
    ...list.checks,
    ...list.waiting,
  ];

  Widget _nextPart(
    HubProject project,
    NextList list,
    List<NextRow> rows,
    NextView view,
  ) {
    const name = 'project-next', title = '次の一手';
    final look = HubLook.of(context),
        count = rows.where((r) => !nextLeaving(r)).length,
        later = [...list.routines, ...list.resting],
        adds = !project.merged && repo.intakeFeatures.actions;
    return screenPart(name, [
      nextInset(
        HubSection(
          title,
          key: const Key(name),
          count: count == 0 ? null : count,
        ),
      ),
      if (rows.isEmpty)
        nextInset(
          PhraseText(
            project.generatedAt == null
                ? 'まだAIが読み取っていません。'
                : 'いまは、ありません。',
            style: look.bodyStyle.copyWith(color: look.sub),
          ),
        ),
      ...limitedRows(
        name,
        title,
        rows,
        limit: rows.length > 7 ? 5 : null,
        line: (row, _) => nextRow(row, view, project: false),
      ),
      if (adds)
        quickAddField(hint: '次の一手を足す', project: project),
      ?foldRows(
        view,
        'project-later',
        'いまは手を付けないもの',
        later,
        note: '${later.length}件',
        below: '次の回を待っている繰り返しと、見直す日まで休ませているものです。',
        project: false,
        inside: true,
      ),
      if (list.someday > 0)
        nextInset(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HubLink(
              '「いつかやる」に${list.someday}件',
              key: const Key('project-someday'),
              size: look.small,
              onPressed: () => widget.onNavigate('someday'),
            ),
          ),
        ),
    ]);
  }

  // ---- まだ決めていないこと ----

  Widget _openPart(
    HubProject project,
    ConfirmGroups groups,
    NextView view, {
    required bool editable,
  }) {
    const name = 'project-open', title = 'まだ決めていないこと';
    final look = HubLook.of(context),
        rows = groups.openRows,
        left = groups.open.length,
        whole =
            nextOpened.contains(name) ||
            rows.length <= 4 ||
            rows.skip(3).any((r) => r.id == nextPicked),
        shown = whole ? rows : rows.take(3).toList(),
        adds = !project.merged && repo.intakeFeatures.actionQuestions;
    return screenPart(name, [
      nextInset(
        HubSection(
          title,
          key: const Key(name),
          count: left == 0 ? null : left,
        ),
      ),
      if (rows.isEmpty)
        nextInset(
          PhraseText(
            'いまは、ありません。',
            style: look.bodyStyle.copyWith(color: look.sub),
          ),
        ),
      for (final (i, row) in shown.indexed)
        // 答えて反映を待っている問いは、同じところに線を引いて残す。
        if (nextLeaving(row))
          nextRow(row, view, project: false)
        else
          openRow(row, view, first: i == 0, project: false),
      if (!whole) moreRows(name, title, rows, shown: shown.length),
      if (adds)
        nextInset(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: HubLink(
                '＋ 決めたいことを足す',
                key: const Key('project-add-question'),
                onPressed: busy || c.composing
                    ? null
                    : () => addAction(project: project, question: true),
              ),
            ),
          ),
        ),
      ?foldedRows(
        _shelved,
        'いまは決めないもの',
        '見直す日まで休ませているものと、先に済ませることが残っているものなどです。件数には入れていません。',
        groups.shelved,
        view,
        project: false,
      ),
      ?concernsPart(project, editable: editable),
    ]);
  }
}
