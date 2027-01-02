import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../../core/today_view.dart';
import '../../core/work_history.dart';
import '../dialogs/pin_order_dialog.dart';
import '../dialogs/project_create_dialog.dart';
import '../look/buttons.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import 'columns.dart';
import 'goal_section.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'screen_head.dart';

/// 「プロジェクト」の画面。すべてのプロジェクトの一覧と、期間のある目標。
///
/// 1件には、名前と最後に動いた日、いちばん新しく書いてあること、開いた先と同じ数え方の件数を出す。
/// 並びは、領域を付けていれば本人の語彙の順に領域ごと（本体のHOMEと同じ）、付けていなければ、ピン留め・進行中・止まっているもの・
/// 休んでいるもの。統合済みは最後に畳む（統合の取り消しは、それぞれの画面から）。
extension HubProjects on HubViewState {
  static const _merged = 'all-projects-merged';

  Widget projectsScreen(List<Widget> notices) {
    final look = HubLook.of(context), today = hubToday();
    return columns(
      at: 'projects',
      rows: const [],
      notices: notices,
      middle: (frame) {
        final aims = frame.wide ? const <Widget>[] : goalList(pane: false),
                // 目標を置いていなければ、入口だけなので、いちばん下に回す。
                placed =
                repo.goals?.goals.isNotEmpty ?? false,
            part = aims.isEmpty ? null : screenPart('goals', aims);
        return [
          nextInset(
            screenHead(
              'プロジェクト',
              count: '${repo.projects.values.where((p) => !p.merged).length}件',
            ),
          ),
          if (placed) ?part,
          ..._projectParts(frame),
          if (!placed) ?part,
        ];
      },
      side: ({required roomy}) => sidePane(
        null,
        today: today,
        roomy: roomy,
        idleLabel: '目標',
        idle: () => nextStack([
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: goalList(pane: true),
          ),
          if (repo.pinnedProjects.isNotEmpty)
            nextInset(
              PhraseText(
                // 窓の幅が狭いときは、左の並びにプロジェクトの名前を出さない。
                'ピン留めしたプロジェクトは、${roomy ? 'この一覧と左の並び' : 'この一覧'}の先頭に並びます'
                '${c.preferenceSyncEnabled ? '。好みをそろえている、ほかの端末でも同じです。' : '（この端末だけの並びです）。'}',
                style: look.noteStyle,
              ),
            ),
        ], gap: 28),
      ),
    );
  }

  List<Widget> _projectParts(ColumnFrame frame) {
    final now = hubNow(),
        look = HubLook.of(context),
        // 進行中のものは、左の並びと同じ順（ピン留め、最近動いた順）に並べる。
        listed = [
          ...repo.actionableProjects.where((p) => !p.merged),
          ...repo.orderedProjects.where((p) => !p.active && !p.merged),
        ],
        merged = repo.projects.values.where((p) => p.merged).toList(),
        pending = repo.pendingProjectCreations,
        memos = latestMemos(repo, listed);
    // 同期途中も旧項目の件数や変化の印には戻さない。一覧全体で一度だけ分類する。
    final switching = c.workSwitching;
    final screen = switching ? c.work.view.screen : null;
    final work = screen == null ? null : WorkHistoryIndex(screen);
    final changes = {
      if (!switching)
        for (final p in listed) p.id: c.changesSince(p),
    };
    final changed = changes.values.where((v) => v?.isEmpty == false).length;
    final rows = <String, List<NextRow>>{}, candidates = <String, int>{};
    if (!switching) {
      final next = nextListOf(repo, now: now, picked: c.today.keys);
      for (final row in next.inHand) {
        if (!nextLeaving(row)) (rows[row.scope] ??= []).add(row);
      }
      for (final row in next.candidates) {
        candidates.update(row.scope, (n) => n + 1, ifAbsent: () => 1);
      }
    }

    /// 見出しと、その下に並べるプロジェクト。進行中のものは3行で、休んでいるものと終わったものは1行で出す。
    Widget? group(String key, String? heading, Iterable<HubProject> projects) =>
        projects.isEmpty
        ? null
        : screenPart(key, [
            if (heading != null)
              nextInset(
                HubSection(heading, key: Key(key), count: projects.length),
              ),
            for (final (i, p) in projects.indexed)
              p.active || repo.isPinned(p.id)
                  ? _projectRow(
                      p,
                      frame,
                      now: now,
                      said: continueRowOf(repo, p, now: now, memo: memos[p.id]),
                      work: work,
                      next: rows[p.id] ?? const [],
                      candidates: candidates[p.id] ?? 0,
                      changes: changes[p.id],
                      first: i == 0,
                    )
                  : _restingRow(p, now, changes: changes[p.id], first: i == 0),
          ], gap: heading == null ? 12 : null);
    final areas = !repo.usesAreas
        ? const <String?>[]
        : orderAreas(listed.map((p) => p.area), repo.areaVocabulary);
    final filter =
        areas.contains(areaFilter) ||
            (areaFilter == noAreaLabel && areas.contains(null))
        ? areaFilter
        : null;
    bool pinned(HubProject p) => repo.isPinned(p.id);
    final pins = listed.where(pinned),
        moving = listed.where((p) => !pinned(p) && p.active && !p.stale(now)),
        still = listed.where((p) => !pinned(p) && p.active && p.stale(now)),
        resting = listed.where((p) => !pinned(p) && !p.active);
    return [
      if (changed > 0)
        nextInset(
          Padding(
            key: const ValueKey('projects-changed'),
            padding: const EdgeInsets.only(top: 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PhraseText(
                  '前回見てから、$changed件に変化があります。',
                  key: const Key('projects-changes'),
                  style: look.bodyStyle,
                ),
                HubLink(
                  'すべて見たことにする',
                  key: const Key('mark-all-seen'),
                  onPressed: _markAllSeen,
                ),
              ],
            ),
          ),
        ),
      // 作成を依頼して、定義がまだ届いていないプロジェクト。
      if (pending.isNotEmpty)
        screenPart('projects-pending', [
          for (final p in pending)
            nextInset(
              KeyedSubtree(
                key: Key('all-pending-project-${p.projectId}'),
                child: waitingLine(
                  p.state == 'accepted'
                      ? '「${p.title}」は、Mac miniが作りました。次の反映で、一覧に載ります。'
                      : '「${p.title}」は、まだ反映されていません。',
                  requestId: p.requestId,
                ),
              ),
            ),
        ], gap: 12),
      if (repo.projects.isEmpty && pending.isEmpty)
        nextInset(
          Padding(
            key: const ValueKey('projects-none'),
            padding: const EdgeInsets.only(top: 16),
            child: PhraseText(
              'まだありません。メモが集まると、AIがプロジェクト案を出します。先に自分で作ることもできます。',
              key: const Key('projects-empty'),
              style: look.bodyStyle,
            ),
          ),
        ),
      if (areas.isNotEmpty) ...[
        if (areas.length > 1) _areaFilters(areas, filter),
        for (final a in areas)
          if (filter == null || filter == (a ?? noAreaLabel))
            ?group(
              'area-heading-${a ?? noAreaLabel}',
              a ?? noAreaLabel,
              listed.where((p) => p.area == a),
            ),
      ] else ...[
        ?group('all-projects-pinned', 'ピン留め', pins),
        // ピン留めがなければ、進行中のものから始まることは見れば分かるので、見出しを出さない。
        ?group('all-projects-active', pins.isEmpty ? null : '進行中', moving),
        ?group('all-projects-still', '止まっているもの', still),
      ],
      nextInset(
        Padding(
          key: const ValueKey('projects-manage'),
          padding: EdgeInsets.only(top: look.touch ? 10 : 14),
          child: Wrap(
            spacing: 24,
            runSpacing: 2,
            children: [
              HubLink(
                '＋ 新しく作る',
                key: const Key('new-project'),
                semanticLabel: '新しいプロジェクトを作る',
                onPressed:
                    !c.loading &&
                        !c.saving &&
                        c.error == null &&
                        c.captureWarning == null
                    ? () => showProjectCreate(context, c)
                    : null,
              ),
              if (listed.isNotEmpty)
                HubLink(
                  pins.isEmpty ? 'ピン留めする' : 'ピン留めと並び替え',
                  key: const Key('reorder-pins'),
                  color: look.sub,
                  onPressed: _arrangePins,
                ),
            ],
          ),
        ),
      ),
      if (areas.isEmpty) ?group('all-projects-rest', '休んでいるもの・終わったもの', resting),
      if (merged.isNotEmpty)
        screenPart('projects-merged', [
          HubFold(
            '統合済み',
            tapKey: const Key(_merged),
            note: '${merged.length}件',
            open: nextOpened.contains(_merged),
            onChanged: (open) => refresh(
              () => open ? nextOpened.add(_merged) : nextOpened.remove(_merged),
            ),
            children: [
              nextInset(
                PhraseText(
                  'メモは、統合先のものとして読みます。取り消すときは、それぞれの画面を開いてください。',
                  style: look.noteStyle,
                ),
              ),
              for (final (i, p) in merged.indexed)
                HubLine(
                  p.title,
                  key: Key('all-project-${p.id}'),
                  note:
                      '統合先: ${repo.projects[p.mergeTarget]?.title ?? p.mergeTarget}',
                  ruled: i > 0,
                  onPressed: () => widget.onNavigate('project:${p.id}'),
                ),
            ],
          ),
        ], gap: 20),
    ];
  }

  /// 領域で絞り込む札。
  Widget _areaFilters(List<String?> areas, String? filter) {
    Widget chip(String key, String label, bool selected, String? value) =>
        ChoiceChip(
          key: Key('area-filter-$key'),
          label: Text(label),
          selected: selected,
          onSelected: (_) => refresh(() => areaFilter = value),
        );
    return screenPart('area-filters', [
      nextInset(
        Wrap(
          spacing: 7,
          runSpacing: 6,
          children: [
            chip('all', 'すべて', filter == null, null),
            for (final a in areas)
              chip(
                a ?? noAreaLabel,
                a ?? noAreaLabel,
                filter == (a ?? noAreaLabel),
                a ?? noAreaLabel,
              ),
          ],
        ),
      ),
    ], gap: 14);
  }

  /// 最後に動いてからの日数の言い方。
  String _movedAt(HubProject project, DateTime now) =>
      switch (project.lastActivityAt) {
        null => '',
        final at => switch (daysAgo(at, now)) {
          0 => '今日',
          1 => '昨日',
          final days => '$days日前',
        },
      };

  /// 前回見てからの変化の言い方。変わっていなければ空。
  static String _changeWords(ProjectChanges? changes) => [
    if (changes != null && changes.added.isNotEmpty)
      '新しい項目 ${changes.added.length}件',
    if (changes != null && changes.removed.isNotEmpty)
      '外れた項目 ${changes.removed.length}件',
  ].join('・');

  /// まだ答えていない、コミット履歴の下書きの件数。なければnull。
  String? _draftWords(HubProject project) {
    final left = project.drafts
        .where((d) => repo.draftRequestIdFor(d.id) == null)
        .length;
    return left == 0 ? null : 'コミット履歴の下書き $left件';
  }

  /// 本人の一覧では未完了のやることと検討中の問いから、従来画面では次の一手から、いちばん近い期日を選ぶ。
  ({String text, bool late})? _nearestDue(
    List<NextRow> rows,
    String today, {
    List<String>? workDates,
  }) {
    final dated =
        workDates ??
        [
          for (final row in rows)
            if (row.due case final due?
                when due.compareTo(today) >= 0 || nextLate(row, today))
              due,
        ];
    if (dated.isEmpty) return null;
    final due = dated.reduce((a, b) => a.compareTo(b) <= 0 ? a : b);
    return (
      text: '期日 ${nextDueLabel(due, today)}',
      late: due.compareTo(today) < 0,
    );
  }

  /// プロジェクトの1件。名前・最後に動いた日、いちばん新しく書いてあること、次の一手の件数と近い期日、前回見てからの変化。
  Widget _projectRow(
    HubProject project,
    ColumnFrame frame, {
    required DateTime now,
    required ContinueRow said,
    required WorkHistoryIndex? work,
    required List<NextRow> next,
    required int candidates,
    required ProjectChanges? changes,
    required bool first,
  }) {
    final look = HubLook.of(context),
        over = HubRow.overhang(look),
        when = _movedAt(project, now),
        own = said.kind == ContinueKind.own || said.kind == ContinueKind.memo,
        text = said.kind == ContinueKind.none ? 'まだ何も書いていません' : said.text,
        by = switch (said.kind) {
          ContinueKind.summary => 'AIのまとめ',
          ContinueKind.record => 'AIの作業の記録',
          _ => null,
        },
        tasks = work?.openItems(project.id, 'task') ?? const [],
        questions = work?.openItems(project.id, 'question') ?? const [],
        counts = [
          if (!project.active)
            project.lifecycleLabel
          else if (work != null) ...[
            'やること ${tasks.length}件',
            '検討中 ${questions.length}件',
            '決めたこと ${work.active(project.id).length}件',
          ] else if (c.workSwitching)
            '一覧を確認中'
          else if (next.isNotEmpty)
            '次の一手 ${next.length}件'
          else
            '次の一手はありません',
          if (project.active && next.isEmpty && candidates > 0)
            '候補 $candidates件',
          ?_draftWords(project),
        ].join('・'),
        due = _nearestDue(
          next,
          hubToday(now),
          workDates: work == null
              ? null
              : [
                  for (final item in tasks.followedBy(questions))
                    if (item['due'] case final String day) day,
                ],
        ),
        change = _changeWords(changes);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: frame.wide || first
            ? null
            : Border(top: BorderSide(color: look.line)),
      ),
      child: HubTap(
        key: Key('all-project-${project.id}'),
        radius: look.r1,
        label: [
          project.title,
          if (repo.isPinned(project.id)) 'ピン留め中',
          if (when.isNotEmpty) '最後に動いたのは$when',
          if (by == null) text else '$by: $text',
          counts,
          ?due?.text,
          if (change.isNotEmpty) '前回見てから、$change',
        ].join('、'),
        onTap: () => widget.onNavigate('project:${project.id}'),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            over,
            look.touch ? 14 : 10,
            over,
            look.touch ? 12 : 9,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(text: project.title),
                          if (repo.isPinned(project.id))
                            WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: HubIcon(
                                  HubIcons.pin,
                                  key: Key('pinned-${project.id}'),
                                  size: 15,
                                  color: look.mute,
                                ),
                              ),
                            ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: look.rowStyle.copyWith(
                        fontSize: look.large,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (when.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(left: 12, top: 3),
                      child: Text(when, style: look.numberStyle),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (said.kind == ContinueKind.summary)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, top: 1),
                      child: SizedBox(
                        height: look.rowStyle.fontSize! * look.rowStyle.height!,
                        child: const Center(child: AiMark.dot()),
                      ),
                    ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          if (said.kind == ContinueKind.record)
                            TextSpan(text: '$by\u2002', style: look.noteStyle),
                          TextSpan(
                            text: text,
                            style: own
                                ? look.ownStyle(look.row)
                                : look.rowStyle.copyWith(
                                    color: said.kind == ContinueKind.none
                                        ? look.mute
                                        : null,
                                  ),
                          ),
                        ],
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Wrap(
                spacing: 14,
                children: [
                  Text(
                    counts,
                    key: Key('project-status-${project.id}'),
                    style: look.numberStyle,
                  ),
                  if (due != null)
                    Text(
                      due.text,
                      key: Key('project-due-${project.id}'),
                      style: look.numberStyle.copyWith(
                        color: due.late ? look.shu : null,
                      ),
                    ),
                  if (change.isNotEmpty)
                    Text(
                      change,
                      key: Key('project-changes-${project.id}'),
                      style: look.numberStyle.copyWith(
                        color: look.acc,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 休んでいるもの・終わったものの1行。前回見てからの変化と、まだ答えていない下書きがあれば、名前の下に添える。
  Widget _restingRow(
    HubProject project,
    DateTime now, {
    required ProjectChanges? changes,
    required bool first,
  }) {
    final change = _changeWords(changes),
        below = [
          if (change.isNotEmpty) change,
          ?_draftWords(project),
        ].join('・');
    return HubLine(
      project.title,
      key: Key('all-project-${project.id}'),
      note: [
        project.lifecycleLabel,
        // 日数だけでは、休みにした日からの長さに見える。
        if (project.lastActivityAt != null) '動いたのは${_movedAt(project, now)}',
      ].join('・'),
      below: below.isEmpty ? null : below,
      ruled: !first,
      onPressed: () => widget.onNavigate('project:${project.id}'),
    );
  }

  /// プロジェクトをピン留めする、または外す（この端末の並びだけ。Vaultには書かない）。
  Future<void> togglePin(HubProject project) async {
    try {
      await c.setPinned(project.id, !repo.isPinned(project.id));
    } catch (e) {
      tellFailure(e);
    }
  }

  Future<void> _arrangePins() => showDialog<void>(
    context: context,
    builder: (_) => PinOrderDialog(controller: c),
  );

  Future<void> _markAllSeen() async {
    try {
      await c.markAllSeen();
    } catch (e) {
      tellFailure(e);
    }
  }
}
