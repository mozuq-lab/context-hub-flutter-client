part of '../weekly_page.dart';

/// 週次レビューの「いつかやる」と最後の「見直した」の段。
extension HubWeeklySomedayFinish on HubViewState {
  /// 「いつかやる」の段: 長く見直していない「いつかやる」。
  List<Widget> weeklySomedayStep(WeeklyFrame f) {
    final today = f.today, features = f.features;
    final body = <Widget>[];
    final days = features.somedayReviewDays,
        stale = repo.staleSomedayEntries(today),
        resumes = repo.dueResumes(today);
    if (resumes.isNotEmpty) {
      body.addAll([
        Text(
          'また始めるかを考えるプロジェクト（${resumes.length}件）',
          key: const Key('weekly-resumes'),
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 4),
        const Text(
          '休みにしたときや見直したときに決めた日が来ました。また始める・まだ休む・終わりにするのどれかを選んでください。',
          style: TextStyle(fontSize: 12),
        ),
        const SizedBox(height: 8),
        weeklyCard([for (final e in resumes) resumeRow(e, today)]),
        const SizedBox(height: 16),
      ]);
    }
    body.add(
      Text(
        '今は取り組まないことを、置いておくところです。$days日以上見直していないものについて、いまやる・このまま置く・もうやらない（プロジェクトは、また始める・まだ休む・終わりにする）を選んでください。',
        style: const TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    if (stale.isEmpty) {
      body.add(
        Text(
          repo.somedayEntries.isEmpty
              ? '「いつかやる」は空です。'
              : somedayReviewedLabel(days),
          key: const Key('weekly-someday-empty'),
        ),
      );
    } else {
      body.add(weeklyCard([for (final e in stale) somedayRow(e, today, days)]));
    }
    if (repo.somedayEntries.isNotEmpty) {
      body.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('weekly-someday-all'),
            onPressed: () => widget.onNavigate('someday'),
            child: Text('「いつかやる」をすべて見る（${repo.somedayEntries.length}件）'),
          ),
        ),
      );
    }
    return body;
  }

  /// 「見直した」の段: 残っている段の件数と、本人が見直したと報告するボタン。
  List<Widget> weeklyFinishStep(WeeklyFrame f) {
    final now = f.now,
        today = f.today,
        review = f.review,
        features = f.features,
        steps = f.steps;
    final body = <Widget>[];
    final left = [
      for (final s in steps)
        if (weeklyRemaining(s, now) case final n? when n > 0)
          '${weeklyStepLabels[s]} $n件',
    ];
    final requested = repo.weeklyReviewRequestId != null,
        doneToday = review.lastReviewOn == today;
    body.add(
      Text(
        left.isEmpty
            ? 'すべての段を確かめました。'
            : '残っているもの: ${left.join('・')}。残っていても、今週はここまでと決めたなら見直したと報告できます。',
        key: const Key('weekly-finish-left'),
      ),
    );
    body.add(const SizedBox(height: 16));
    body.add(
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          key: const Key('weekly-done'),
          onPressed:
              busy ||
                  c.composing ||
                  requested ||
                  doneToday ||
                  !features.weeklyReview
              ? null
              : () async {
                  try {
                    // 段は残し、反映待ちの表示をこの段で見せる。反映されると最後の見直しが変わり、進み具合は使わなくなる。
                    final result = await c.requestWeeklyReview();
                    if (!mounted) return;
                    notice(
                      context,
                      result.saved
                          ? '見直したことを報告しました。Mac miniで処理されると、「この7日間」に日付が出ます。'
                          : '保存できたか確かめられません。「反映待ち」で確かめてください。',
                    );
                  } catch (e) {
                    if (mounted) notice(context, HubController.message(e));
                  }
                },
          icon: const Icon(Icons.check, size: 18),
          label: Text(
            requested
                ? '見直したことを報告済み（反映待ち）'
                : doneToday
                ? '今日の見直しは記録済み'
                : '見直した',
          ),
        ),
      ),
    );
    body.add(const SizedBox(height: 8));
    body.add(
      const Text(
        '見直した日はVaultに記録され、「この7日間」に最後の見直しからの日数が出ます。報告するのは自分だけで、AIは報告しません。',
        style: TextStyle(fontSize: 12),
      ),
    );
    return body;
  }
}
