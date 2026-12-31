import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show IntakeFeatures, unassignedScope;
import '../../core/memo_splits.dart' show MixedMemo;
import '../../core/models.dart';
import '../../core/decision_checks.dart' show DecisionCheckView;
import '../../core/repository.dart';
import '../labels.dart';
import '../dialogs/memo_split_dialog.dart';
import '../parts.dart';
import '../review_view.dart';
import '../undo.dart' show unsavedNotice;
import 'projects_page.dart';
import 'concern_section.dart';
import 'decision_check_section.dart';
import 'due_load_section.dart';
import 'goal_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'insights_section.dart';
import 'item_actions.dart';
import 'resume_section.dart';
import 'item_rows.dart';
import 'progress_section.dart';
import 'project_actions.dart';
import 'promise_delegation_section.dart';
import 'someday_page.dart';
import 'unassigned_section.dart';

part 'weekly/rows.dart';
part 'weekly/insights_inbox.dart';
part 'weekly/projects.dart';
part 'weekly/stale_waiting.dart';
part 'weekly/dates.dart';
part 'weekly/someday_finish.dart';

/// 週次レビューの段の中身を作るときに渡す値（今の時刻・今日・点検の一覧・本体の機能一覧・この画面で使う段）。
typedef WeeklyFrame = ({
  DateTime now,
  String today,
  WeeklyReview review,
  IntakeFeatures features,
  List<String> steps,
});

/// 段の中身と、段ごとの残りの件数（点検の対象が数えられない段はnull）。
typedef WeeklyStep = ({
  List<Widget> Function(WeeklyFrame f) body,
  int? Function(DateTime now) remaining,
});

/// 週次レビューの画面。
extension HubWeekly on HubViewState {
  /// 週次レビューで使う段（今週の気づきがあるときだけ先頭に「今週の気づき」を置く）。
  List<String> get weeklyStepIds => [
    for (final s in weeklySteps)
      if (s != 'insights' || (repo.insights?.items.isNotEmpty ?? false)) s,
  ];

  /// 段ごとの中身と残りの件数（[weeklySteps]の段をすべて持つ）。段を足すときは、ここに1行と`weekly/`のpartファイルにメソッドを足す。
  Map<String, WeeklyStep> get weeklyStepTable => {
    'insights': (body: weeklyInsightsStep, remaining: (_) => null),
    'inbox': (
      body: weeklyInboxStep,
      remaining: (_) =>
          (c.review?.pendingRows.length ?? 0) +
          repo.projects.values.fold<int>(
            0,
            (n, p) => n + (p.merged ? 0 : p.drafts.length),
          ),
    ),
    'unassigned': (
      body: weeklyUnassignedStep,
      remaining: (_) =>
          repo.unassignedActionCount +
          repo.unassignedItems.where((i) => !i.action && !i.resolved).length,
    ),
    'projects': (
      body: weeklyProjectsStep,
      remaining: (_) =>
          weeklyEmptyProjects.length +
          weeklyLingering.length +
          weeklyStalledProgress.length +
          weeklyDelegatedStale.length +
          weeklyConcerns.length +
          weeklyGoals.length +
          (repo.intakeFeatures.decisionChecks
              ? repo.dueDecisionChecks(hubToday()).length
              : 0),
    ),
    'stale': (
      body: weeklyStaleStep,
      remaining: (_) => weeklyStaleProjects.length,
    ),
    'waiting': (
      body: weeklyWaitingStep,
      remaining: (_) => weeklyWaiting.length + weeklyPromiseUndated.length,
    ),
    'dates': (
      body: weeklyDatesStep,
      // 期限の来た続いていない定例は、期日の行と定例の行の両方に出るので、項目ごとに1つと数える。
      remaining: (_) => {
        for (final r in [...weeklyDated, ...weeklyLagging, ...weeklySoftLate])
          r.$1.key,
      }.length,
    ),
    'someday': (
      body: weeklySomedayStep,
      // 再開を考える日が来た休止中のプロジェクトも、この段で決める（見直していない件数には数えない）。
      remaining: (now) =>
          repo.staleSomedayEntries(hubToday(now)).length +
          repo.dueResumes(hubToday(now)).length,
    ),
    'finish': (body: weeklyFinishStep, remaining: (_) => null),
  };

  /// 段ごとの残りの件数（点検の対象が数えられない段はnull）。
  int? weeklyRemaining(String step, DateTime now) =>
      weeklyStepTable[step]?.remaining(now);

  /// 最後に見直した日の1行。
  String weeklyLastLine(WeeklyReview? review, String today) {
    final days = review?.daysSinceReview(today);
    if (review == null) return '本体がまだ点検の一覧を作っていません。';
    if (days == null) return '週次レビューを見直した記録はまだありません。';
    return '最後に見直したのは${review.lastReviewOn}（${days == 0 ? '今日' : '$days日前'}）です。${review.due(today) ? '${review.intervalDays}日以上空いています。' : ''}';
  }

  /// 週次レビューの画面。本体が作った点検の一覧を、決まった順に1段ずつ進める。
  /// 各段の行は次の一手・いつかやる・確認待ちの画面と同じ操作がその場でできる。進み具合は端末だけに残し、
  /// 最後の段で本人が「見直した」と報告する（AIは報告しない）。
  List<Widget> weeklyView() {
    final now = DateTime.now(),
        today = hubToday(now),
        review = repo.weeklyReview,
        features = repo.intakeFeatures;
    if (!features.weeklyReview && review == null) {
      return [
        title('週次レビュー', '週に1回、決まった順に一覧を点検します。'),
        const Text('Mac miniの本体が週次レビューに対応していません。本体を更新すると使えます。'),
      ];
    }
    if (review == null) {
      return [
        title('週次レビュー', '週に1回、決まった順に一覧を点検します。'),
        const Text(
          '本体がまだ点検の一覧を作っていません。Mac miniで処理されると表示されます。',
          key: Key('weekly-missing'),
        ),
      ];
    }
    final steps = weeklyStepIds,
        stored = c.weeklyProgress?.step,
        step = stored != null && steps.contains(stored) ? stored : steps.first,
        index = steps.indexOf(step);
    void go(String next) {
      c.setWeeklyStep(next);
    }

    final table = weeklyStepTable,
        body = (table[step] ?? table['finish']!).body((
          now: now,
          today: today,
          review: review,
          features: features,
          steps: steps,
        ));
    return [
      title(
        '週次レビュー',
        '${weeklyLastLine(review, today)}\n上から順に確かめ、その場で判断します。途中でやめても、この端末では7日のあいだ続きから始められます。\n点検の一覧の作成: ${timeLabel(review.generatedAt)} · 読み込み: ${timeLabel(repo.snapshot.loadedAt)}',
      ),
      Wrap(
        key: const Key('weekly-steps'),
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, s) in steps.indexed)
            ChoiceChip(
              key: Key('weekly-step-$s'),
              label: Text(
                '${i + (steps.first == 'insights' ? 0 : 1)}. ${weeklyStepLabels[s]}${switch (weeklyRemaining(s, now)) {
                  final n? when n > 0 => ' $n',
                  _ => '',
                }}',
              ),
              selected: s == step,
              onSelected: (_) => go(s),
            ),
        ],
      ),
      const SizedBox(height: 20),
      Text(
        weeklyStepLabels[step]!,
        key: const Key('weekly-step-title'),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      ...body,
      const SizedBox(height: 24),
      // 2つのボタンが1行に入らない幅・文字の大きさでは、次の段を下の行に置く。
      Wrap(
        alignment: index > 0 ? WrapAlignment.spaceBetween : WrapAlignment.end,
        spacing: 12,
        runSpacing: 8,
        children: [
          if (index > 0)
            OutlinedButton.icon(
              key: const Key('weekly-back'),
              onPressed: () => go(steps[index - 1]),
              icon: const Icon(Icons.arrow_back, size: 18),
              label: const Text('前の段'),
            ),
          if (index < steps.length - 1)
            FilledButton.icon(
              key: const Key('weekly-next'),
              onPressed: () => go(steps[index + 1]),
              icon: const Icon(Icons.arrow_forward, size: 18),
              label: Text('次へ: ${weeklyStepLabels[steps[index + 1]]}'),
            ),
        ],
      ),
    ];
  }
}
