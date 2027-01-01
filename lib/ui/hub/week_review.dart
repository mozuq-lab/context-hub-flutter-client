import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/confirm_list.dart';
import '../../core/due_load.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/memo_splits.dart' show MixedMemo;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../core/week_checks.dart';
import '../dialogs/concern_dialog.dart';
import '../dialogs/memo_split_dialog.dart';
import '../look/buttons.dart';
import '../look/facts.dart';
import '../look/focus_block.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../undo.dart';
import 'columns.dart';
import 'concern_section.dart';
import 'confirm_groups.dart';
import 'due_load_section.dart';
import 'goal_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_actions.dart';
import 'screen_head.dart' show monthDay, weekdayName;
import 'session.dart';

/// 「見直す」に並べる行の、段の中のまとまり。
typedef _WeekRows = ({List<String> ids, List<Widget> Function() parts});

/// 「この7日間」の「見直す」（週次レビュー）。続けるものとやめるものを、段ごとに確かめる。
///
/// 段は畳んで件数だけを見せ、押すと中身を開く。1つずつ見終えると、次の段が開く。見終えた段は端末に残すので、途中でやめても
/// 続きから始められる。最後に「見直した」を残すのは本人だけで、AIは残さない。
extension HubWeekReview on HubViewState {
  static const _part = 'weekly', _done = 'weekly-done';

  static String _fold(WeekStep step) => '$_part-${step.name}';

  /// 「見直す」を出すか（本体が対応しているか、見直した記録があるとき）。
  bool get weekReviewed =>
      repo.intakeFeatures.weeklyReview || repo.weeklyReview != null;

  WeekChecks weekChecks(DateTime now) => WeekChecks(
    repo,
    now: now,
    cards: c.confirmCount,
    picked: c.today.keys.toSet(),
  );

  Set<String> get _seen => c.weeklyProgress?.seen ?? const {};

  /// 「見直す」を開いて始める。まだ見ていない、最初の段を開いておく。
  void startWeekReview() {
    if (c.repository == null || !weekReviewed) return;
    if (_next(weekChecks(hubNow()), _seen) case final step?) {
      nextOpened.add(_fold(step));
    }
  }

  /// 次に見る段。[after]の後ろから探し、なければ、飛ばした段へ戻る。
  WeekStep? _next(WeekChecks checks, Set<String> seen, {WeekStep? after}) {
    final left = [
      for (final s in checks.present)
        if (!seen.contains(s.name)) s,
    ];
    return left
            .where((s) => after == null || s.index > after.index)
            .firstOrNull ??
        left.firstOrNull;
  }

  /// 段に並ぶ行の名前（並びが変わったかを見る。開け閉めでは変わらないよう、閉じている段のものも入れる）。
  List<String> weekRows(WeekChecks checks) => !weekReviewed
      ? const []
      : [
          for (final step in WeekStep.values)
            for (final group in _groups(step, checks, null)) ...group.ids,
        ];

  /// 「見直す」の全体。[list]は、行の描き方を決める値。
  Widget? weekReview(WeekChecks checks, ColumnFrame frame) {
    if (!weekReviewed) return null;
    final look = HubLook.of(context),
        review = repo.weeklyReview,
        seen = _seen,
        steps = [
          for (final s in WeekStep.values)
            if (checks.present.contains(s) ||
                seen.contains(s.name) ||
                nextOpened.contains(_fold(s)))
              s,
        ],
        none = [
          for (final s in WeekStep.values)
            if (!steps.contains(s)) s,
        ];
    final view = listView(checks.next, frame);
    return KeepInView(
      key: const ValueKey('part-$_part'),
      active: nextReveal == _part,
      child: Padding(
        padding: EdgeInsets.only(top: look.touch ? 28 : 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            nextInset(
              const HubSection(
                '見直す',
                key: Key('weekly-review'),
                note: '週次レビュー',
              ),
            ),
            nextInset(
              Padding(
                padding: const EdgeInsets.only(top: 2, bottom: 8),
                child: PhraseText(
                  [
                    _lastLine(review, checks.today),
                    if (seen.isEmpty && review?.lastReviewOn != checks.today)
                      '上から順に、続けるものとやめるものを決めます。途中でやめても、続きから始められます。',
                  ].join(),
                  key: const Key('weekly-last'),
                  style: look.noteStyle,
                ),
              ),
            ),
            for (final step in steps) _step(step, checks, view, seen),
            if (none.isNotEmpty)
              nextInset(
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: PhraseText(
                    steps.isEmpty
                        ? 'いま見直すものは、ありません。'
                        : '${none.map(_name).join()}には、いま見直すものはありません。',
                    key: const Key('weekly-none'),
                    style: look.noteStyle,
                  ),
                ),
              ),
            _finish(checks, seen),
          ],
        ),
      ),
    );
  }

  static String _name(WeekStep step) =>
      step == WeekStep.inbox ? '「確認」' : '「${step.title}」';

  /// 最後に見直した日の1文。
  static String _lastLine(WeeklyReview? review, String today) {
    final days = review?.daysSinceReview(today);
    return days == null
        ? 'まだ見直した記録がありません。'
        : days == 0
        ? '今日、見直しました。'
        : '最後に見直したのは${monthDay(review!.lastReviewOn!)}（$days日前）です。';
  }

  // ---- 段 ----

  Widget _step(
    WeekStep step,
    WeekChecks checks,
    NextView view,
    Set<String> seen,
  ) {
    final name = _fold(step),
        look = HubLook.of(context),
        open = nextOpened.contains(name),
        done = seen.contains(step.name),
        count = checks.count(step),
        groups = open ? _groups(step, checks, view) : const <_WeekRows>[];
    return KeepInView(
      key: ValueKey('part-$name'),
      active: nextReveal == name,
      turn: weekTurn,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FocusBlock(
            child: HubFold(
              step.title,
              tapKey: Key('weekly-step-${step.name}'),
              focusNode: nextLine(name),
              seen: done,
              note: [
                if (done) '見終えた',
                if (count > 0)
                  done
                      ? '残り$count件'
                      // 段の名前だけでは、プロジェクトの数に見える。
                      : step == WeekStep.projects
                      ? '気になるところ$count件'
                      : '$count件',
              ].join('・').nullIfEmpty,
              open: open,
              onChanged: (open) => refresh(
                () => open ? nextOpened.add(name) : nextOpened.remove(name),
              ),
            ),
          ),
          if (open) ...[
            foldNote(step.note),
            if (!checks.present.contains(step) &&
                groups.every((g) => g.ids.isEmpty))
              foldNote('見直すものは、なくなりました。', key: Key('$name-empty')),
            for (final group in groups) ...group.parts(),
            Padding(
              padding: EdgeInsets.fromLTRB(
                HubRow.textInset(look),
                14,
                HubRow.overhang(look),
                26,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  key: Key('weekly-seen-${step.name}'),
                  focusNode: nextLine('$name-seen'),
                  onPressed: () => _see(step),
                  child: Text('見終えた', semanticsLabel: '見終えた: ${step.title}'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// [step]を見終えた。閉じて、次のまだ見ていない段を開き、見えるところまで送る。
  void _see(WeekStep step) {
    if (!takePress()) return;
    final seen = {..._seen, step.name},
        next = _next(weekChecks(hubNow()), seen, after: step),
        held = nextLine('${_fold(step)}-seen').hasFocus,
        name = next == null ? _done : _fold(next);
    unawaited(c.markWeekSeen(step.name));
    refresh(() {
      nextOpened.remove(_fold(step));
      if (next != null) nextOpened.add(name);
      nextReveal = name;
      weekTurn++;
    });
    if (held) focusNext(name);
  }

  // ---- 最後 ----

  /// 「見直した」を残すところ。
  Widget _finish(WeekChecks checks, Set<String> seen) {
    final look = HubLook.of(context),
        review = repo.weeklyReview,
        sent = repo.weeklyReviewRequestId;
    final left = [
      for (final s in checks.present)
        if (!seen.contains(s.name)) s,
    ];
    Widget part(List<Widget> children) => KeepInView(
      key: const ValueKey('part-$_done'),
      active: nextReveal == _done,
      turn: weekTurn,
      child: nextInset(
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ),
    );
    if (sent != null) {
      return part([
        waitingLine(
          repo.requestReceived(sent)
              ? '見直したことを、Mac miniが受け取りました。次の反映で、日付が変わります。'
              : '見直したことは、まだ反映されていません。',
          key: const Key('weekly-sent'),
          requestId: sent,
        ),
      ]);
    }
    if (review?.lastReviewOn == checks.today) return const SizedBox.shrink();
    if (!repo.intakeFeatures.weeklyReview) {
      return part([
        PhraseText(
          'Mac miniの本体が、見直した日を残すことに対応していません。本体を更新すると、残せます。',
          key: const Key('weekly-unsupported'),
          style: look.noteStyle,
        ),
      ]);
    }
    final send = busy || c.composing ? null : _finished,
        ready = left.isEmpty,
        label = const Text('見直した'),
        focus = nextLine(_done);
    return part([
      if (!ready && seen.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: PhraseText(
            'まだ見ていないもの: ${left.map(_name).join()}。ここまでと決めたら、押してかまいません。',
            key: const Key('weekly-finish-left'),
            style: look.bodyStyle,
          ),
        ),
      // ひととおり見終えるまでは、目立たせない。
      FocusBlock(
        child: ready
            ? FilledButton(
                key: const Key(_done),
                focusNode: focus,
                onPressed: send,
                child: label,
              )
            : OutlinedButton(
                key: const Key(_done),
                focusNode: focus,
                onPressed: send,
                child: label,
              ),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: PhraseText(
          '見直した日を残します。${review?.intervalDays ?? 7}日たつと、「記録」の「ふりかえり」に週次レビューが出ます。',
          style: look.noteStyle,
        ),
      ),
    ]);
  }

  Future<void> _finished() async {
    // 送っている間は押せなくなるので、キーで押したときは、すぐ上の段の見出しへ移しておく。
    if (nextLine(_done).hasFocus) {
      focusNext(
        null,
        others: [for (final step in WeekStep.values.reversed) _fold(step)],
      );
    }
    try {
      final result = await c.requestWeeklyReview();
      told.show(
        (at) => requestNotice(
          at,
          c,
          result,
          '見直したことを残しました。Mac miniで処理されると、日付が変わります。',
        ),
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  // ---- 段の中身 ----

  /// [step]に並べるまとまり。[view]がnullのときは、行の名前だけを使う。
  List<_WeekRows> _groups(
    WeekStep step,
    WeekChecks checks,
    NextView? view,
  ) => switch (step) {
    WeekStep.inbox => [?_kinds(checks), ?_mixed()],
    WeekStep.unassigned => [
      ?_rows('unassigned', null, null, checks.unassigned, view, here: true),
    ],
    WeekStep.projects => [
      ?_areas(checks),
      ?_goals(checks),
      ?_empty(checks),
      ?_aged(
        'lingering',
        '長く残っている次の一手',
        'もとのメモから${checks.nextStaleDays}日以上たって、日付も付けていないものです。続けるなら「期日」を付け、いまはやらないなら「いつかやる」へ移します。',
        checks.lingering,
        view,
        (days) => 'もとのメモから$days日',
      ),
      ?_aged(
        'progress-stale',
        '動きの止まった「取りかかり中」',
        '${checks.progressStaleDays}日以上、印もひとことも変わっていないものです。続けるなら「どこまで進んだか書く」、手を止めているなら「取りかかり中をやめる」か「いつかやる」を選びます。',
        checks.stalled,
        view,
        (days) => '$days日更新なし',
      ),
      ?_aged(
        'delegated-stale',
        'AIに任せたままのもの',
        '${checks.delegationStaleDays}日以上、AIの作業の記録に出てきていないものです。自分でやるなら「AIに任せるのをやめる」、任せ直すなら「AIへの任せ方を変える」を選びます。',
        checks.idle,
        view,
        (days) => '$days日動きなし',
      ),
      ?_worries(checks),
      ?_growing(checks),
    ],
    WeekStep.stale => [
      if (checks.groups.stalled.isNotEmpty)
        (
          ids: [for (final p in checks.groups.stalled) 'stall:${p.id}'],
          parts: () => stallRows(checks.groups),
        ),
    ],
    WeekStep.waiting => [
      ?_rows('waiting', null, null, checks.waiting, view),
      ?_aged(
        'promise-undated',
        '返す日を決めていない頼まれたこと',
        '頼まれてから${checks.promiseUndatedDays}日以上たったものです。「期日」で返す日を決めるか、返せないなら相手に伝えて「頼まれたことから外す」を選びます。',
        checks.undated,
        view,
        (days) => '頼まれてから$days日',
      ),
    ],
    WeekStep.dates => [
      ?_crowded(checks),
      ?_rows('dated', null, null, checks.dated, view),
      ?_aged(
        'soft-late',
        '目安を過ぎたままのもの',
        '自分で決めた目安の日を${checks.softLateDays}日以上過ぎたものです。日を付け直すか、期日を外すか、「いつかやる」へ移します。',
        checks.softLate,
        view,
        (days) => '目安から$days日',
      ),
      ?_lagging(checks, view),
    ],
    WeekStep.someday => [
      if (checks.groups.someday.isNotEmpty)
        (
          ids: [for (final e in checks.groups.someday) 'someday:${e.ref}'],
          parts: () => somedayRows(checks.groups),
        ),
      if (repo.somedayEntries.isNotEmpty)
        (
          ids: const [],
          parts: () => [
            _lines([
              HubLine(
                '「いつかやる」をすべて見る',
                key: const Key('weekly-someday-all'),
                note: '${repo.somedayEntries.length}件',
                onPressed: () => widget.onNavigate('someday'),
              ),
            ]),
          ],
        ),
    ],
  };

  /// 段の中の、小さな見出しと説明。
  Widget _heading(String name, String title, String? note, {int? count}) {
    final look = HubLook.of(context);
    return _indent(
      nextInset(
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HubSection(
                title,
                key: Key('$_part-$name'),
                size: look.row,
                count: count,
              ),
              if (note != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2, bottom: 4),
                  child: PhraseText(note, style: look.noteStyle),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 段の名前の頭にそろえて置くもの（見出しと、押すとほかのところを開く行）。
  Widget _indent(Widget child) {
    final look = HubLook.of(context);
    return Padding(
      padding: EdgeInsets.only(
        left: HubRow.textInset(look) - HubRow.overhang(look),
      ),
      child: child,
    );
  }

  /// 押すとほかのところを開く行の並び。
  Widget _lines(List<Widget> lines) => _indent(
    FocusBlock(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: lines,
      ),
    ),
  );

  /// やることの行のまとまり。[here]は、置き場の名前を出さないとき。
  _WeekRows? _rows(
    String name,
    String? title,
    String? note,
    List<NextRow> rows,
    NextView? view, {
    bool here = false,
    List<String> Function(NextRow row)? lead,
    Widget? Function(NextRow row)? below,
  }) => rows.isEmpty
      ? null
      : (
          ids: [for (final r in rows) r.id],
          parts: () => [
            if (title != null) _heading(name, title, note, count: rows.length),
            FocusBlock(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: limitedRows(
                  '$_part-$name-rows',
                  title ?? '',
                  rows,
                  limit: 10,
                  line: (row, i) => nextRow(
                    row,
                    view!,
                    project: !here,
                    lead: lead?.call(row) ?? const [],
                    below: below?.call(row),
                  ),
                ),
              ),
            ),
          ],
        );

  /// 日数を添えて並べる行のまとまり。
  _WeekRows? _aged(
    String name,
    String title,
    String note,
    List<AgedRow> rows,
    NextView? view,
    String Function(int days) say,
  ) {
    final days = {for (final r in rows) r.row.id: r.days};
    return _rows(
      name,
      title,
      note,
      [for (final r in rows) r.row],
      view,
      lead: (row) => [say(days[row.id]!)],
    );
  }

  // ---- 「確認」に出ているもの ----

  /// 1件ずつ答えるものと、まとめて決めるものの種類。押すと「確認」を開く。
  _WeekRows? _kinds(WeekChecks checks) {
    final lines = <({String key, String title, String note, HubPlace at})>[
      if (checks.cards > 0)
        (
          key: 'cards',
          title: '1件ずつ答えるもの',
          note: '${checks.cards}件',
          at: const HubPlace(direct: true),
        ),
      for (final kind in checks.kinds)
        (
          key: kind.name,
          title: kind.title,
          note: '${checks.groups.count(kind)}件',
          at: HubPlace(group: kind, direct: true),
        ),
    ];
    if (lines.isEmpty) return null;
    return (
      ids: [for (final line in lines) 'kind:${line.key}'],
      parts: () => [
        _lines([
          for (final (i, line) in lines.indexed)
            HubLine(
              line.title,
              key: Key('$_part-kind-${line.key}'),
              note: line.note,
              below: line.key == ConfirmGroup.open.name && checks.openOld > 0
                  ? 'うち${checks.openOld}件は、長く決めていません'
                  : null,
              ruled: i > 0,
              onPressed: () => widget.shell.open('review', line.at),
            ),
        ]),
      ],
    );
  }

  static const _mixedShown = 5;

  /// 複数の話が混ざっているかもしれないメモ（本体が選ぶ。2つ以上のプロジェクトに結び付いたもの）。
  _WeekRows? _mixed() {
    final mixed = repo.mixedMemos;
    if (mixed.memos.isEmpty) return null;
    final shown = [
      for (final m in mixed.memos.take(_mixedShown))
        if (repo.inputRecord(m.inputId) case final record?) (m, record.id),
    ];
    return (
      ids: [for (final (_, id) in shown) 'record:$id'],
      parts: () => [
        _heading(
          'mixed',
          '話が混ざっていそうなメモ',
          '2つ以上のプロジェクトに結び付いたメモです。分けると、AIが話ごとに読み取ります。',
          count: mixed.total,
        ),
        for (final (i, (m, id)) in shown.indexed) _mixedMemo(m, id, i == 0),
        if (mixed.total > shown.length)
          foldNote('新しい${shown.length}件を並べています。答えると、次のメモが出ます。'),
      ],
    );
  }

  Widget _mixedMemo(MixedMemo memo, String record, bool first) => decideEntry(
    'record:$record',
    first: first,
    title: memo.text,
    name: memo.inputId,
    note: memo.projects.map(repo.dayPlaceTitle).join('・'),
    onTap: () => openPane('record:$record', wide: wideWindow),
    answers: [
      (
        name: '$_part-mixed-split',
        label: '分ける',
        main: false,
        onPressed: busy || repo.splittableMemo(record) == null
            ? null
            : () => splitMemo(context, c, record),
      ),
      (
        name: '$_part-mixed-keep',
        label: 'このままでいい',
        main: false,
        // 答えたメモが消えて、次のメモの同じボタンが、同じ所に来る。
        onPressed: busy
            ? null
            : () => decideGroup(
                'record:$record',
                'このままでいい',
                clip(memo.text, 60),
                () => keepMixedMemo(context, c, memo.inputId),
              ),
      ),
    ],
  );

  // ---- 進行中のプロジェクト ----

  /// 領域ごとの数。進行中のものがない領域と、長く動いていない領域が分かるようにする。
  _WeekRows? _areas(WeekChecks checks) => !repo.usesAreas
      ? null
      : (
          ids: const [],
          parts: () => [
            _indent(
              nextInset(
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 4),
                  child: HubFacts(key: const Key('$_part-areas'), [
                    for (final a in repo.areaOverview(checks.now))
                      (
                        key: Key('$_part-area-${a.area ?? noAreaLabel}'),
                        label: a.area ?? noAreaLabel,
                        value: [
                          '進行中 ${a.active}件',
                          if (a.paused > 0) '休み ${a.paused}件',
                          if (a.done > 0) '終わり ${a.done}件',
                        ].join('・'),
                        note: a.noActive
                            ? '進行中のものがありません'
                            : a.quiet
                            ? '30日以上動いていません'
                            : null,
                        late: false,
                        onTap: null,
                      ),
                  ]),
                ),
              ),
            ),
          ],
        );

  _WeekRows? _goals(WeekChecks checks) => checks.goals.isEmpty
      ? null
      : (
          ids: [for (final s in checks.goals) 'goal-${s.goal.id}'],
          parts: () => [
            _heading(
              'goals',
              '見直す目標',
              '期間が終わったか、結んだプロジェクトがどれも終わったか、どれも${repo.intakeFeatures.goalLimits?.quietDays ?? goalQuietDays}日動いていない目標です。達成・持ち越す・やめるを選ぶか、結ぶプロジェクトを見直します。',
              count: checks.goals.length,
            ),
            _lines([
              for (final (i, s) in checks.goals.indexed)
                goalTile(s, first: i == 0),
            ]),
          ],
        );

  _WeekRows? _empty(WeekChecks checks) => checks.empty.isEmpty
      ? null
      : (
          ids: [for (final e in checks.empty) 'empty:${e.project.id}'],
          parts: () => [
            _heading(
              'empty-projects',
              '次の一手がないプロジェクト',
              '次の一手を足すか、休みにするか、終わりにします。',
              count: checks.empty.length,
            ),
            for (final (i, e) in checks.empty.indexed)
              _emptyProject(e.project, e.candidates, i == 0),
          ],
        );

  Widget _emptyProject(HubProject project, int candidates, bool first) {
    final look = HubLook.of(context),
        at = project.lastActivityAt,
        days = at == null ? null : daysAgo(at, hubNow());
    return decideEntry(
      'empty:${project.id}',
      first: first,
      title: project.title,
      name: project.id,
      note: [
        if (days != null) days == 0 ? '今日動いた' : '$days日前に動いた',
        if (candidates > 0) 'AIが拾った候補 $candidates件',
      ].join('・').nullIfEmpty,
      onTap: () => widget.onNavigate('project:${project.id}'),
      more: [
        if (project.outcomeLines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'どうなったら終わりか: ${project.outcomeLines.join(' / ')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: look.bodyStyle.copyWith(color: look.sub),
            ),
          ),
      ],
      answers: [
        (
          name: '$_part-add',
          label: '次の一手を足す',
          main: false,
          onPressed: busy || c.composing
              ? null
              : () => addAction(project: project),
        ),
      ],
      links: [
        if (project.definitionHash != null)
          HubLink(
            '休む・終わりにする',
            key: Key('$_part-status-${project.id}'),
            semanticLabel: '休む・終わりにする: ${project.title}',
            onPressed: busy ? null : () => changeStatus(project),
          ),
      ],
    );
  }

  _WeekRows? _worries(WeekChecks checks) => checks.worries.isEmpty
      ? null
      : (
          ids: [for (final w in checks.worries) 'worry:${w.concern.id}'],
          parts: () => [
            _heading(
              'concerns',
              'しばらく見直していない懸念',
              '重さが「大」で、${checks.concernQuietDays}日以上見直していないものです。',
              count: checks.worries.length,
            ),
            for (final (i, w) in checks.worries.indexed)
              decideEntry(
                'worry:${w.concern.id}',
                first: i == 0,
                title: w.concern.text,
                name: w.concern.id!,
                mark: DiamondState.own,
                note: '${w.project.title}・${w.days}日見直していない',
                answers: [
                  (
                    name: 'concern-review',
                    label: '見直す',
                    main: false,
                    onPressed: concernsEditable(w.project)
                        ? () => reviewProjectConcern(
                            context,
                            c,
                            w.project,
                            w.concern,
                          )
                        : null,
                  ),
                ],
              ),
          ],
        );

  /// 残りが続けて増えている置き場。
  _WeekRows? _growing(WeekChecks checks) => checks.growing.isEmpty
      ? null
      : (
          ids: [for (final g in checks.growing) 'growing:${g.scope}'],
          parts: () => [
            _heading(
              'growing',
              '残りが増えているところ',
              '${repo.itemFlow!.growingWeeks}週続けて、片付けるより多く増えています。絞るか、「いつかやる」へ移すかを考えます。',
            ),
            _lines([
              for (final (i, g) in checks.growing.indexed)
                HubLine(
                  g.scope == unassignedScope ? 'プロジェクト未定' : g.title,
                  key: Key('$_part-growing-${g.scope}'),
                  note:
                      '残り ${[for (final w in g.weeks)
                        if (w.open case final n?) '$n'].join(' → ')}件',
                  ruled: i > 0,
                  onPressed: g.scope == unassignedScope
                      ? null
                      : () => widget.onNavigate('project:${g.scope}'),
                ),
            ]),
          ],
        );

  // ---- 期日 ----

  /// 期日が重なる日。ずらせるものを、先に動かしておく。押すと「次の一手」で、その日のものを見る。
  _WeekRows? _crowded(WeekChecks checks) {
    final DueLoad? load = dueLoadToday;
    if (load == null || load.crowded.isEmpty) return null;
    return (
      ids: const [],
      parts: () => [
        _heading(
          'due-load',
          '期日が重なる日',
          dueLoadNote(load, fix: 'ずらせるものは、日を開いて付け直します。'),
          count: load.crowded.length,
        ),
        _lines([
          for (final (i, d) in load.crowded.indexed)
            HubLine(
              '${monthDay(d.date)}（${weekdayName(d.date).substring(0, 1)}）',
              key: Key('$_part-due-load-${d.date}'),
              below: d.label,
              ruled: i > 0,
              onPressed: () => widget.shell.open(
                'next',
                HubPlace(day: d.date, direct: true),
              ),
            ),
        ]),
        const SizedBox(height: 14),
      ],
    );
  }

  /// 続いていない繰り返し。間隔を変えるか、やめるか、そのまま続けるかを決める。
  _WeekRows? _lagging(WeekChecks checks, NextView? view) => _rows(
    'lagging',
    '続いていない繰り返し',
    '見送りが続いているか、あまり済ませていないものです。間隔を変えるなら「期日」、やめるなら「ほか」の「繰り返しをやめる」を選びます。',
    checks.lagging,
    view,
    lead: (row) => [?row.item!.rounds?.label],
    below: (row) => !repo.intakeFeatures.roundKeep
        ? null
        : Align(
            alignment: AlignmentDirectional.centerStart,
            child: HubLink(
              'そのまま続ける',
              key: Key('$_part-round-keep-${nextTag(row)}'),
              semanticLabel: 'そのまま続ける: ${row.shown}',
              onPressed:
                  busy ||
                      c.composing ||
                      repo.roundKeepRequestIdFor(row.item!.key) != null
                  ? null
                  : () => keepRound(row.scope, row.item!),
            ),
          ),
  );
}

extension on String {
  /// 空ならnull。
  String? get nullIfEmpty => isEmpty ? null : this;
}
