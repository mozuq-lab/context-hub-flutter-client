import 'package:flutter/foundation.dart' show mergeSort;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../dialogs/project_definition_dialog.dart' show DefinitionPart;
import '../labels.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import '../look/text_width.dart';
import '../work_board.dart';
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
/// 切り替え後は本人の一覧と同じ本文にする。右の欄には最近のメモ・数字などを添える（狭い画面では、まん中の列の続きに並べる）。
/// ふだん使わない設定と読みものは、「…」の「このプロジェクトについて」にまとめる（project_about.dart）。
extension HubProjectPage on HubViewState {
  static const _shelved = 'project-shelved';

  /// 定義や状態を変える依頼を送れるか。統合・取り消しは旧項目を移すため、切り替え前だけ依頼できる。
  ({bool editable, bool mergeable}) projectGate(HubProject project) {
    final open =
        (!c.workSwitching || c.workActive) &&
        !c.loading &&
        !c.saving &&
        c.captureWarning == null &&
        project.definitionHash != null &&
        repo.projectStatusRequestIdFor(project.id) == null &&
        repo.projectDefinitionRequestIdFor(project.id) == null &&
        repo.projectAreaRequestIdFor(project.id) == null &&
        repo.projectMergeRequestIdFor(project.id) == null;
    return (
      editable: open && !project.merged,
      mergeable: open && !c.workSwitching,
    );
  }

  Widget projectScreen(HubProject project, List<Widget> notices) {
    final now = hubNow(),
        work = c.workSwitching,
        gate = projectGate(project),
        changes = work ? null : c.changesSince(project, visit: true);
    // 切り替え中は一式が未着でも旧項目に戻さない。従来の一覧は必要なときだけ組み立てる。
    late final groups = ConfirmGroups(
          repo,
          now: now,
          picked: c.today.keys,
          of: project,
        ),
        list = groups.next,
        rows = list.inHand.toList(),
        later = [...list.routines, ...list.resting],
        someday = _somedayRows(project),
        added = {
          project.id: {
            for (final i in changes?.added ?? const <SeenItem>[]) i.id,
          },
        };
    NextView viewOf(NextList list, ColumnFrame frame) => NextView(
      list: list,
      wide: frame.wide,
      shape: frame.shape,
      gutter: frame.gutter,
      added: added,
    );
    // 画面に並ぶ行（上から順）。
    final all = work
        ? const <NextRow>[]
        : [
            ...draftRows(project),
            ...currentRows(project),
            ...groups.readings,
            ...rows,
            ...later,
            ...someday,
            ...groups.openRows,
            ...groups.shelved,
            ...list.candidates,
          ];
    return columns(
      at: widget.page,
      rows: [for (final row in all) row.id],
      notices: notices,
      middle: (frame) {
        final next = work ? null : viewOf(list, frame);
        late final open = viewOf(groups.openList, frame);
        return [
          _head(project, frame),
          nextInset(_aims(project, editable: gate.editable)),
          for (final note in _notes(
            project,
            now,
            gate,
            changes,
            all,
            wide: frame.wide,
          ))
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
            if (next == null) ...[
              if (!c.workActive)
                nextInset(
                  Semantics(liveRegion: true, child: Text(c.workStatus)),
                ),
              if (c.work.view.screen != null)
                nextInset(
                  WorkBoard(
                    c,
                    key: ValueKey(project.id),
                    projectId: project.id,
                  ),
                ),
              ?concernsPart(project, editable: gate.editable),
            ] else ...[
              currentPart(project, open, groups.readings),
              _nextPart(project, rows, later, someday, next),
              _openPart(project, groups, open, editable: gate.editable),
              ?decisionsPart(project, next),
            ],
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
          if (!work)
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
        today: work ? hubToday(now) : list.today,
        roomy: roomy,
        idleLabel: work ? 'このプロジェクトの最近のメモと資料' : 'このプロジェクトの候補と最近のメモ',
        idle: () => nextStack(gap: 28, [
          if (project.merged)
            paneSay('統合済みのプロジェクトです。メモや候補は、統合先の画面に並びます。')
          else
            ...projectAside(
              project,
              work
                  ? null
                  : NextView(
                      list: list,
                      shape: HubRowShape.below,
                      added: added,
                      wide: true,
                    ),
              editable: gate.editable,
            ),
        ]),
      ),
    );
  }

  /// 「いつかやる」に置いた項目（最後に見直した日の古い順）。休んでいる・終わったプロジェクトの項目は「いつかやる」の画面には
  /// 並ばないので、ここから決める。
  List<NextRow> _somedayRows(HubProject project) {
    final items = [
      for (final i in project.nowItems)
        if (i.someday) i,
    ];
    String day(NowItemRef i) => i.somedayReviewed ?? i.somedaySince!;
    mergeSort(items, compare: (a, b) => day(a).compareTo(day(b)));
    return [for (final i in items) nextRowOf(repo, project.id, i)];
  }

  // ---- 頭 ----

  Widget _head(HubProject project, ColumnFrame frame) {
    final look = HubLook.of(context),
        size = look.touch ? 48.0 : look.iconBox + 0.0,
        more = IconButton(
          key: const Key('project-more'),
          tooltip: 'このプロジェクトについて',
          focusNode: nextLine(aboutId(project)),
          constraints: BoxConstraints.tightFor(width: size, height: size),
          padding: EdgeInsets.zero,
          onPressed: () => openPane(aboutId(project), wide: frame.wide),
          icon: const HubIcon(HubIcons.more, size: 20),
        );
    return pageHead(
      project.title,
      wide: frame.wide,
      place: 'プロジェクト',
      titleKey: const Key('project-title'),
      actions: (room) {
        final full = _copyWidth(look) + size, words = full <= room;
        return (
          // 印だけにするほど狭いときは、置き場の名前も出さない。
          width: words ? full : double.infinity,
          children: [
            _copyButton(project, words: words),
            more,
          ],
        );
      },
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
        edit = writes && editable
            ? () => changeDefinition(project, at: DefinitionPart.outcome)
            : null,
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
          Padding(
            padding: EdgeInsets.only(top: look.touch ? 0 : 6),
            child: HubLink(
              '＋ どうなったら終わりかを書く',
              key: const Key('project-outcome-empty'),
              onPressed: edit,
            ),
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
    List<NextRow> rows, {
    required bool wide,
  }) {
    final look = HubLook.of(context), today = hubToday(now);
    final task = c.workSwitching ? 'やること' : '次の一手';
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
          (w) =>
              w != HubProject.summaryWarning &&
              (w != HubProject.changedWarning || project.nowConflict == null),
        ),
        days = project.lastActivityAt == null
            ? 0
            : daysAgo(project.lastActivityAt!, now);
    return [
      if (project.nowConflict case final conflict? when !c.workSwitching)
        _conflict(project, conflict),
      for (final warning in problems)
        HubNote(late: warning != HubProject.notMade, children: [say(warning)]),
      // まとめが止まっている・同期の途中のときは、上の知らせだけにする。
      if (!c.workSwitching && project.beforeEdit && project.intact)
        HubNote(
          key: const Key('project-before-edit'),
          children: [say('編集したメモの内容は、まだここに出ていません。次の反映で変わります。')],
        ),
      if (into != null)
        HubNote(
          key: const Key('project-merged'),
          children: [
            say('「${into.title}」に統合済みです。'),
            small(
              'このプロジェクトを指定したメモ・完了・日付は、統合先のものとして読みます。現在地と$taskは、統合先で確認してください。',
            ),
            actions([
              FilledButton(
                key: const Key('project-merge-target'),
                onPressed: () => widget.onNavigate('project:${into.id}'),
                child: const Text('統合先を開く'),
              ),
              // 取り消せるのは直接の統合先からだけ（本体と同じ）。
              if (!c.workSwitching && project.mergedInto == into.id)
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
            small('続けるなら、$taskを1つ決めておくと動き出しやすくなります。'),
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
      if (changes != null && !changes.isEmpty)
        HubNote(
          key: const Key('project-changes'),
          children: [
            say(
              '前回見てから、${[if (changes.added.isNotEmpty) '新しい項目が${changes.added.length}件', if (changes.removed.isNotEmpty) '外れた項目が${changes.removed.length}件'].join('、')}あります。',
            ),
            if (changes.added.isNotEmpty)
              ..._added(changes.added, rows, wide: wide),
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

  /// 前回見てから増えた項目。画面に並んでいるもの（[rows]）は、押すと中身を出す。
  List<Widget> _added(
    List<SeenItem> added,
    List<NextRow> rows, {
    required bool wide,
  }) {
    final look = HubLook.of(context),
        found = {
          for (final row in rows)
            if (row.entry case final entry?)
              ?SeenItem.of(row.section, entry)?.id: row,
        };
    return cutList('project-added', '新しい項目', added, limit: 3, inset: false, (
      item,
      i,
    ) {
      final row = found[item.id],
          text = row?.line ?? item.shown,
          place = row != null && row.candidate
              ? 'やることの候補'
              : row != null && row.reading && row.section == 'open'
              ? 'AIの読み取り'
              : sectionLabels[item.section] ?? item.section;
      // 押せる範囲の分だけ左へ出して、文の頭を上の文とそろえる。
      return Transform.translate(
        offset: const Offset(-6, 0),
        child: HubTap(
          key: Key('project-added-$i'),
          radius: 6,
          label: '新しい項目: $text（$place）',
          onTap: row == null ? null : () => openPane(row.id, wide: wide),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                heightFactor: 1,
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: text),
                      TextSpan(text: '\u2002$place', style: look.noteStyle),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: look.bodyStyle,
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  /// 休んでいる・終わったプロジェクトの様子。そうしたときのひとこと・また始めるかを考える日と、また始める操作。
  Widget _resting(
    HubProject project,
    ({bool editable, bool mergeable}) gate,
    String today,
  ) {
    final look = HubLook.of(context),
        paused = project.lifecycle == 'paused',
        entry = repo.pausedEntryOf(project.id),
        on = entry?.resumeOn,
        waiting = repo.somedayReviewRequestIdFor('project', project.id) != null,
            // 日を決められるのは、対応した本体で休んでいるときだけ。
            dated =
            entry != null && (on != null || repo.intakeFeatures.projectResume);
    return HubNote(
      key: const Key('project-resting'),
      children: [
        PhraseText(paused ? '休んでいます。' : '終わったプロジェクトです。', style: look.bodyStyle),
        if (closingNote(project, today) case final said?)
          Padding(padding: const EdgeInsets.only(top: 4), child: said),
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
          '自動で作られる部分が手で書き換えられているため、${compactTime(project.generatedAt)}から更新されていません。'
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
          Text('・${manualLineLabel(line)}', style: look.noteStyle),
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

  Widget _nextPart(
    HubProject project,
    List<NextRow> rows,
    List<NextRow> later,
    List<NextRow> someday,
    NextView view,
  ) {
    const name = 'project-next', title = '次の一手';
    final look = HubLook.of(context),
        count = rows.where((r) => !nextLeaving(r)).length,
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
            project.generatedAt == null ? 'まだAIが読み取っていません。' : 'いまは、ありません。',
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
      if (adds) quickAddField(hint: '次の一手を足す', project: project),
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
      ?foldRows(
        view,
        'project-someday',
        'いつかやる',
        someday,
        note: '${someday.length}件',
        below: 'いまは取り組まないこととして置いたものです。押すと、始めるか、外すかを決められます。',
        project: false,
        inside: true,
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
        adds = !project.merged && repo.intakeFeatures.actionQuestions;
    final (:shown, :hidden) = splitRows(name, rows, limit: 3);
    return screenPart(name, [
      nextInset(
        HubSection(title, key: const Key(name), count: left == 0 ? null : left),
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
      if (hidden.isNotEmpty) moreRows(name, title, hidden),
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
