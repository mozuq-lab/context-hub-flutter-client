import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/rebase.dart';
import '../../core/repository.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import '../send_written.dart';
import 'schedule_fields.dart';

/// 期間のある目標を1つ足す・書き直す画面。名前・達成の目安・期間（開始日と終了日）・結ぶプロジェクトを本人が決める（AIは作らない）。
/// 結果は書き直した目標（新しく足すときはIDなし）と、書いたときに見ていた目標[goal]。
class GoalDialog extends StatefulWidget {
  const GoalDialog({
    super.key,
    required this.projects,
    this.goal,
    this.initial,
    this.titleMaxChars = goalTitleChars,
    this.doneWhenMaxChars = goalDoneWhenChars,
    this.projectsMax = goalProjectsMax,
    this.spanDaysMax = goalSpanDaysMax,
  });

  /// 結べるプロジェクト（進行中で統合されていないものと、この目標に前から結んでいるもの）。
  final List<HubProject> projects;

  /// 書き直す目標。新しく足すときはnull。
  final Goal? goal;

  /// 最初に入れておく内容（前に書いたもの。[sendWritten]）。nullなら[goal]。
  final Goal? initial;
  final int titleMaxChars, doneWhenMaxChars, projectsMax, spanDaysMax;

  @override
  State<GoalDialog> createState() => _GoalDialogState();
}

class _GoalDialogState extends State<GoalDialog> {
  late final Goal? from = widget.initial ?? widget.goal;
  late final title = TextEditingController(text: from?.title ?? ''),
      doneWhen = TextEditingController(text: from?.doneWhen ?? ''),
      start = TextEditingController(text: from?.start ?? hubToday()),
      end = TextEditingController(
        text: from?.end ?? addScheduleDays(hubToday(), 90),
      );
  late final Set<String> linked = {...?from?.projectIds};

  @override
  void dispose() {
    title.dispose();
    doneWhen.dispose();
    start.dispose();
    end.dispose();
    super.dispose();
  }

  String? get titleProblem {
    final v = normalizeGoalText(title.text);
    if (v.isEmpty) return null;
    return validGoalText(v, widget.titleMaxChars)
        ? null
        : '${widget.titleMaxChars}文字以内の1行で書いてください。';
  }

  String? get doneWhenProblem {
    final v = normalizeGoalText(doneWhen.text);
    if (v.isEmpty) return null;
    return validGoalText(v, widget.doneWhenMaxChars)
        ? null
        : '${widget.doneWhenMaxChars}文字以内の1行で書いてください。';
  }

  String? get spanProblem {
    final s = start.text.trim(), e = end.text.trim();
    if (!validScheduleDate(s) || !validScheduleDate(e)) return null;
    return validGoalSpan(s, e, widget.spanDaysMax)
        ? null
        : '終了日は開始日以降にし、期間は${widget.spanDaysMax}日（6か月ほど）以内にしてください。';
  }

  @override
  Widget build(BuildContext context) {
    final name = normalizeGoalText(title.text),
        when = normalizeGoalText(doneWhen.text),
        s = start.text.trim(),
        e = end.text.trim();
    final ordered = [
      // 前から結んでいるプロジェクトを先に、ほかは一覧の順。
      for (final p in widget.projects)
        if (widget.goal?.projectIds.contains(p.id) ?? false) p,
      for (final p in widget.projects)
        if (!(widget.goal?.projectIds.contains(p.id) ?? false)) p,
    ];
    final valid =
        name.isNotEmpty &&
        titleProblem == null &&
        doneWhenProblem == null &&
        validScheduleDate(s) &&
        validScheduleDate(e) &&
        spanProblem == null &&
        linked.isNotEmpty &&
        linked.length <= widget.projectsMax;
    return HubAlertDialog(
      key: const Key('goal-dialog'),
      title: Text(widget.goal == null ? '目標を置く' : '目標を書き直す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 560,
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'この3か月ほどで何を進めたいかを置き、進行中のプロジェクトを結びます。目標は3件まで。「プロジェクト」の画面に、残りの日数と、結んだプロジェクトの動きが出ます。',
                style: noteStyle(context),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('goal-title'),
                controller: title,
                decoration: InputDecoration(
                  labelText: '目標の名前',
                  helperText: '${widget.titleMaxChars}文字以内の1行',
                  errorText: titleProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('goal-done-when'),
                controller: doneWhen,
                decoration: InputDecoration(
                  labelText: '達成の目安（任意）',
                  helperText: '何がそろえば達成か。${widget.doneWhenMaxChars}文字以内の1行',
                  errorText: doneWhenProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 14),
              ScheduleDateField(
                keyPrefix: 'goal-start',
                label: '開始日',
                help: '始まる前の目標は、「プロジェクト」の画面に「…から」と出します。',
                controller: start,
                onChanged: () => setState(() {}),
                offsets: const [('今日', 0), ('明日', 1), ('1週間後', 7)],
              ),
              const SizedBox(height: 10),
              ScheduleDateField(
                keyPrefix: 'goal-end',
                label: '終了日',
                help: '終了日を過ぎると、週次レビューで達成・持ち越す・やめるを選びます。',
                controller: end,
                onChanged: () => setState(() {}),
                offsets: const [('30日後', 30), ('3か月後', 90), ('半年後', 180)],
              ),
              if (spanProblem case final problem?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    problem,
                    key: const Key('goal-span-problem'),
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 14),
              fieldLabel(context, '結ぶプロジェクト（1つ以上・${widget.projectsMax}件まで）'),
              if (ordered.isEmpty)
                Text('結べる進行中のプロジェクトがありません。', style: noteStyle(context))
              else
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final p in ordered)
                      FilterChip(
                        key: Key('goal-project-${p.id}'),
                        showCheckmark: true,
                        label: Text(
                          p.lifecycle == 'active'
                              ? p.title
                              : '${p.title}（${p.lifecycleLabel}）',
                        ),
                        selected: linked.contains(p.id),
                        onSelected: (on) => setState(
                          () => on ? linked.add(p.id) : linked.remove(p.id),
                        ),
                      ),
                  ],
                ),
              ...overLimit(
                context,
                '結ぶプロジェクト',
                linked.length,
                widget.projectsMax,
                '件',
              ),
              const SizedBox(height: 10),
              Text(
                '休んでいるプロジェクトと終わったプロジェクトは結んだまま残せますが、新しく結べるのは進行中のものだけです。目標はMac miniが処理すると反映されます。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('goal-save'),
          onPressed: valid
              ? () => Navigator.pop<Edit<Goal?, Goal>>(context, (
                  seen: widget.goal,
                  next: Goal(
                    id: widget.goal?.id,
                    title: name,
                    doneWhen: when.isEmpty ? null : when,
                    start: s,
                    end: e,
                    // 結ぶ順は、画面に並べた順にそろえる（並びが変わっただけで別の変更にならないよう、前の順を保つ）。
                    projectIds: [
                      for (final id in widget.goal?.projectIds ?? const [])
                        if (linked.contains(id)) id,
                      for (final p in ordered)
                        if (linked.contains(p.id) &&
                            !(widget.goal?.projectIds.contains(p.id) ?? false))
                          p.id,
                    ],
                    since: widget.goal?.since,
                  ),
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 目標を閉じるときの選び方。achieved・droppedは記録に残して閉じる、extendは終了日を延ばす（持ち越す）、removeは誤りとして外す。
typedef GoalClose = ({String choice, String? note, String? end});

/// 目標を閉じる・持ち越す画面（期間が終わった目標を、週次レビューか「プロジェクト」から選ぶ）。
class GoalCloseDialog extends StatefulWidget {
  const GoalCloseDialog({
    super.key,
    required this.goal,
    this.initial,
    this.noteMaxChars = goalNoteChars,
    this.spanDaysMax = goalSpanDaysMax,
  });
  final Goal goal;

  /// 最初に入れておく、前に選んで書いた内容（[sendWritten]）。
  final GoalClose? initial;
  final int noteMaxChars, spanDaysMax;

  @override
  State<GoalCloseDialog> createState() => _GoalCloseDialogState();
}

class _GoalCloseDialogState extends State<GoalCloseDialog> {
  late String choice = widget.initial?.choice ?? 'achieved';
  late final note = TextEditingController(text: widget.initial?.note ?? ''),
      end = TextEditingController(
        text: () {
          if (widget.initial?.end case final end?) return end;
          // 持ち越す既定の終了日は、今日から30日後（期間の上限に収まらなければ上限の日）。
          final want = addScheduleDays(hubToday(), 30),
              cap = addScheduleDays(widget.goal.start, widget.spanDaysMax);
          return want.compareTo(cap) > 0 ? cap : want;
        }(),
      );

  @override
  void dispose() {
    note.dispose();
    end.dispose();
    super.dispose();
  }

  String? get noteProblem {
    final v = normalizeGoalText(note.text);
    if (v.isEmpty) return null;
    return validGoalText(v, widget.noteMaxChars)
        ? null
        : '${widget.noteMaxChars}文字以内の1行で書いてください。';
  }

  String? get endProblem {
    final e = end.text.trim();
    if (!validScheduleDate(e)) return 'YYYY-MM-DDの実在する日で入力してください（2000〜2099年）。';
    if (e.compareTo(widget.goal.end) <= 0) {
      return '今の終了日（${widget.goal.end}）より後の日にしてください。';
    }
    return validGoalSpan(widget.goal.start, e, widget.spanDaysMax)
        ? null
        : '期間は開始日（${widget.goal.start}）から${widget.spanDaysMax}日（6か月ほど）以内にしてください。';
  }

  @override
  Widget build(BuildContext context) {
    final g = widget.goal;
    final text = normalizeGoalText(note.text);
    final valid = switch (choice) {
      'extend' => endProblem == null,
      'remove' => true,
      _ => noteProblem == null,
    };
    // 期間の上限まで延ばしても今日より前で終わるなら、持ち越しても期間が終わったままなので選べなくする。
    final cap = addScheduleDays(g.start, widget.spanDaysMax),
        canExtend = cap.compareTo(hubToday()) >= 0 && cap.compareTo(g.end) > 0;
    Widget option(
      String value,
      String label,
      String help, {
      bool enabled = true,
    }) => RadioListTile(
      key: Key('goal-close-$value'),
      value: value,
      enabled: enabled,
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label),
      subtitle: Text(help),
    );
    return HubAlertDialog(
      key: const Key('goal-close-dialog'),
      title: const Text('目標を閉じる・持ち越す'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 520,
        child: DialogScroll(
          child: RadioGroup<String>(
            groupValue: choice,
            onChanged: (v) => setState(() => choice = v ?? choice),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  g.title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text('${g.start}〜${g.end}', style: noteStyle(context)),
                if (g.doneWhen != null) Text('達成の目安: ${g.doneWhen}'),
                const SizedBox(height: 10),
                option('achieved', '達成', '目標を閉じ、プロジェクトの経緯に「達成」と残します。'),
                option(
                  'extend',
                  '持ち越す',
                  canExtend
                      ? '終了日を延ばして続けます。'
                      : '期間は開始日から${widget.spanDaysMax}日（$capまで）なので、これ以上延ばせません。続けるなら新しい目標として置き直してください。',
                  enabled: canExtend,
                ),
                option('dropped', 'やめる', '目標を閉じ、経緯に「やめる」と残します。'),
                option('remove', '外す（置いたのが誤り）', '記録に残さずに外します。'),
                if (choice == 'extend') ...[
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('goal-close-end'),
                    controller: end,
                    decoration: InputDecoration(
                      labelText: '新しい終了日',
                      hintText: 'YYYY-MM-DD',
                      errorText: endProblem,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
                if (choice == 'achieved' || choice == 'dropped') ...[
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('goal-close-note'),
                    controller: note,
                    decoration: InputDecoration(
                      labelText: 'ひとこと（任意）',
                      helperText: '経緯に残します。${widget.noteMaxChars}文字以内の1行',
                      errorText: noteProblem,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        // 選ぶものに「やめる」があるので、閉じるほうは「戻る」にする。
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('戻る'),
        ),
        FilledButton(
          key: const Key('goal-close-save'),
          onPressed: valid
              ? () => Navigator.pop<GoalClose>(context, (
                  choice: choice,
                  note:
                      (choice == 'achieved' || choice == 'dropped') &&
                          text.isNotEmpty
                      ? text
                      : null,
                  end: choice == 'extend' ? end.text.trim() : null,
                ))
              : null,
          child: const Text('依頼する'),
        ),
      ],
    );
  }
}

/// 結べるプロジェクト（進行中で統合されていないものと、[goal]に前から結んでいるもの）。
List<HubProject> goalProjectChoices(HubRepository repo, Goal? goal) {
  final kept = goal == null
      ? const <String>[]
      : goalProjectIds(goal.projectIds, repo.projects);
  return [
    for (final p in repo.orderedProjects)
      if (kept.contains(p.id) || (!p.merged && p.lifecycle == 'active')) p,
  ];
}

/// 目標を1つ足す（[goal]がnull）か書き直す。目標の名前・達成の目安に秘密情報らしい文字列があれば保存の前に知らせる。
/// [withProject]は、新しく足す目標に最初から結んでおくプロジェクト（プロジェクトの画面から置くとき）。
Future<void> editGoal(
  BuildContext context,
  HubController c,
  Goal? goal, {
  String? withProject,
}) async {
  final limits = c.repository?.intakeFeatures.goalLimits;
  if (limits == null) return;
  if (goal == null && (c.repository?.goals?.goals.length ?? 0) >= limits.max) {
    notice(context, '目標は${limits.max}件までです。閉じるか外してから置いてください。');
    return;
  }
  // 開くたびに控える、いまの目標の記録と、書き直す目標（書いている間に閉じられていたら、新しい目標として置き直す）。
  HubGoals? seen;
  Goal? now;
  await sendWritten<Edit<Goal?, Goal>>(
    context,
    c,
    // 新しい目標は、置こうとしたプロジェクトごとに残す（別のプロジェクトから開いたときに、前のプロジェクトに結んだまま出さない）。
    name: 'goal/${goal?.id ?? 'new/${withProject ?? ''}'}',
    form: (written) {
      final repo = c.repository!;
      seen = repo.goals;
      now = _latest(repo, goal);
      // 結んだプロジェクトは統合先へ読み替えて示す（画面の札は今あるプロジェクトだけ）。
      Goal shown(Goal g) =>
          g.copyWith(projectIds: goalProjectIds(g.projectIds, repo.projects));
      final current = now == null ? null : shown(now!);
      return GoalDialog(
        projects: goalProjectChoices(repo, now),
        goal: current,
        initial: written != null
            ? rebaseGoal(
                written.seen == null ? null : shown(written.seen!),
                shown(written.next),
                current,
              )
            : goal == null && withProject != null
            ? Goal(
                id: null,
                title: '',
                start: hubToday(),
                end: addScheduleDays(hubToday(), 90),
                projectIds: [withProject],
              )
            : null,
        titleMaxChars: limits.titleMaxChars,
        doneWhenMaxChars: limits.doneWhenMaxChars,
        projectsMax: limits.projectsMax,
        spanDaysMax: limits.spanDaysMax,
      );
    },
    check: (context, edit) async {
      final edited = edit.next;
      final checked = await checkSecretLinesBeforeSave(context, [
        edited.title,
        ?edited.doneWhen,
      ], secrets: c.repository?.secretPolicy);
      if (checked == null) return (value: null, problem: null);
      final next = edited.copyWith(
        title: checked[0],
        doneWhen: edited.doneWhen == null ? null : checked[1],
      );
      if (!validGoalText(next.title, limits.titleMaxChars) ||
          (next.doneWhen != null &&
              !validGoalText(next.doneWhen, limits.doneWhenMaxChars))) {
        return (value: null, problem: '伏せ字にすると文字数を超えます。文を短くしてください。');
      }
      final from = now, repo = c.repository;
      return (
        value: (
          seen: edit.seen,
          // 画面では統合先へ読み替えて示したので、前から結んでいたものは記録のIDへ戻す。
          next: from == null || repo == null
              ? next
              : next.copyWith(
                  projectIds: restoreGoalProjectIds(
                    from.projectIds,
                    next.projectIds,
                    repo.projects,
                  ),
                ),
        ),
        problem: null,
      );
    },
    hasWords: (edit) =>
        edit.next.title != edit.seen?.title ||
        (edit.next.doneWhen ?? edit.seen?.doneWhen) != edit.seen?.doneWhen,
    send: (edit) {
      final list = seen?.goals ?? const <Goal>[], goal = edit.next;
      return c.requestGoals(
        seen?.recordId,
        goal.id == null
            ? [...list, goal]
            : [for (final g in list) g.id == goal.id ? goal : g],
      );
    },
    saved: (edit) => edit.next.id == null
        ? '目標を置く依頼を保存しました。Mac miniで処理されると反映されます。'
        : '目標を書き直す依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}

/// いまの記録にある、同じ目標（なければnull）。
Goal? _latest(HubRepository? repo, Goal? goal) => goal == null
    ? null
    : repo?.goals?.goals.where((g) => g.id == goal.id).firstOrNull;

/// 目標を閉じる（達成・やめる）・持ち越す（終了日を延ばす）・外す。
Future<void> closeGoal(BuildContext context, HubController c, Goal goal) async {
  final repo = c.repository, limits = repo?.intakeFeatures.goalLimits;
  if (repo == null || limits == null) return;
  if (_latest(repo, goal) == null) {
    notice(context, '選んだ目標がありません。表示を確認してから操作してください。');
    return;
  }
  HubGoals? seen;
  await sendWritten<GoalClose>(
    context,
    c,
    name: 'goal-close/${goal.id}',
    form: (written) {
      seen = c.repository?.goals;
      return GoalCloseDialog(
        goal: _latest(c.repository, goal) ?? goal,
        initial: written,
        noteMaxChars: limits.noteMaxChars,
        spanDaysMax: limits.spanDaysMax,
      );
    },
    hasWords: (picked) => picked.note != null,
    check: (context, picked) => checkWords(
      context,
      c,
      picked,
      picked.note,
      put: (note) => (choice: picked.choice, note: note, end: picked.end),
      fits: (note) => validGoalText(note, limits.noteMaxChars),
      over: '伏せ字にすると文字数を超えます。ひとことを短くしてください。',
    ),
    send: (picked) {
      final others = [
        for (final g in seen?.goals ?? const <Goal>[])
          if (g.id != goal.id) g,
      ];
      return switch (picked.choice) {
        'extend' => c.requestGoals(seen?.recordId, [
          for (final g in seen?.goals ?? const <Goal>[])
            g.id == goal.id ? g.copyWith(end: picked.end) : g,
        ]),
        'remove' => c.requestGoals(seen?.recordId, others),
        _ => c.requestGoals(
          seen?.recordId,
          others,
          closed: [(id: goal.id!, outcome: picked.choice, note: picked.note)],
        ),
      };
    },
    saved: (picked) =>
        '目標を${switch (picked.choice) {
          'extend' => '持ち越す',
          'remove' => '外す',
          final how => '「${goalOutcomeLabels[how]}」で閉じる',
        }}依頼を保存しました。Mac miniで処理されると反映されます。',
  );
}
