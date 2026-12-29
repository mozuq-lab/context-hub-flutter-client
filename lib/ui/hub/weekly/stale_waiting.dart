part of '../weekly_page.dart';

/// 週次レビューの「止まっている」「返事待ち」の段。
extension HubWeeklyStaleWaiting on HubViewState {
  /// 「止まっている」の段: 長く新しい入力のない進行中のプロジェクト。
  List<Widget> weeklyStaleStep(WeeklyFrame f) {
    final now = f.now, review = f.review;
    final body = <Widget>[];
    final stale = weeklyStaleProjects;
    body.add(
      Text(
        '${review.projectStaleDays}日を超えて新しいメモがなく、その間に繰り返しの完了もない進行中のプロジェクトです。次の一手を足して続けるか、休みにするか、終わりにしてください。',
        style: const TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    body.add(
      stale.isEmpty
          ? const Text('止まっているプロジェクトは、ありません。', key: Key('weekly-stale-empty'))
          : weeklyCard([for (final p in stale) weeklyProjectRow(p, now)]),
    );
    return body;
  }

  /// 「返事待ち」の段: 人に頼んだこと・返事を待っていること。
  List<Widget> weeklyWaitingStep(WeeklyFrame f) {
    final today = f.today;
    final body = <Widget>[];
    final rows = weeklyWaiting, undated = weeklyPromiseUndated;
    body.add(
      const Text(
        '人に頼んだこと・返事を待っていることです。返事が来ていれば印を外すか完了に、まだなら催促して見直す日を付け直してください。',
        style: TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    body.add(
      rows.isEmpty
          ? const Text('返事待ちはありません。', key: Key('weekly-waiting-empty'))
          : weeklyCard([
              for (final r in rows)
                weeklyRow(
                  r,
                  head:
                      '${r.$1.check ? '見直す日が来た · ' : ''}頼んでから${waitingDays(r.$1.date, today)}日',
                ),
            ]),
    );
    // 人から頼まれて期日のないもの（連絡待ちの逆向き）。返す日を決めるか、返せないなら相手に伝えて外す。
    if (undated.isNotEmpty) {
      final review = f.review;
      body.add(
        weeklyHeading(
          '期日のない頼まれたこと（${undated.length}件）',
          key: const Key('weekly-promise-undated'),
        ),
      );
      body.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            '人から頼まれて$promiseUndatedDays日以上たち、返す日を決めていない項目です。返す日を「期日を付ける」で決めるか、返せないなら相手に伝えて「頼まれたことから外す」を選んでください。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
      body.add(
        weeklyCard([
          for (final r in undated)
            weeklyRow(
              r,
              head:
                  '${promiseFrom(r.$4)}に頼まれてから${waitingDays(r.$4.promiseSince!, today)}日',
            ),
        ]),
      );
      if (review.promiseUndatedTotal > review.promiseUndated.length) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'ほかに${review.promiseUndatedTotal - review.promiseUndated.length}件あります（頼まれた日の古い${review.promiseUndated.length}件だけを並べています）。',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        );
      }
    }
    return body;
  }
}
