part of '../weekly_page.dart';

/// 週次レビューの「停滞」「連絡待ち」の段。
extension HubWeeklyStaleWaiting on HubViewState {
  /// 「停滞」の段: 長く新しい入力のない進行中のプロジェクト。
  List<Widget> weeklyStaleStep(WeeklyFrame f) {
    final now = f.now, review = f.review;
    final body = <Widget>[];
    final stale = weeklyStaleProjects;
    body.add(
      Text(
        '最終根拠から${review.projectStaleDays}日を超えて新しい入力がなく、その間に定例の完了もない進行中のプロジェクトです。次の一手を足して再開するか、休止・完了にしてください。',
        style: const TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    body.add(
      stale.isEmpty
          ? const Text('停滞しているプロジェクトはありません。', key: Key('weekly-stale-empty'))
          : weeklyCard([for (final p in stale) weeklyProjectRow(p, now)]),
    );
    return body;
  }

  /// 「連絡待ち」の段: 人に頼んだこと・返事を待っていること。
  List<Widget> weeklyWaitingStep(WeeklyFrame f) {
    final today = f.today;
    final body = <Widget>[];
    final rows = weeklyWaiting;
    body.add(
      const Text(
        '人に頼んだこと・返事を待っていることです。返事が来ていれば印を外すか完了に、まだなら催促して見直す日を付け直してください。',
        style: TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    body.add(
      rows.isEmpty
          ? const Text('連絡待ちはありません。', key: Key('weekly-waiting-empty'))
          : weeklyCard([
              for (final r in rows)
                weeklyRow(
                  r,
                  head:
                      '${r.$1.check ? '見直す日が来た · ' : ''}頼んでから${waitingDays(r.$1.date, today)}日',
                ),
            ]),
    );
    return body;
  }
}
