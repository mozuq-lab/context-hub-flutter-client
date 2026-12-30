part of '../weekly_page.dart';

/// 週次レビューの「期日」の段（期日と続いていない定例）。
extension HubWeeklyDates on HubViewState {
  /// 「期日」の段: 期日を過ぎたものと今日・7日以内のもの、続いていない定例。
  List<Widget> weeklyDatesStep(WeeklyFrame f) {
    final today = f.today, review = f.review;
    final body = <Widget>[];
    final rows = weeklyDated;
    body.add(
      const Text(
        '期日を過ぎたものと、今日・7日以内のものです。過ぎたものは日を付け直すか片付け、来週の期日を確かめてください。',
        style: TextStyle(fontSize: 12),
      ),
    );
    body.add(const SizedBox(height: 12));
    body.add(
      rows.isEmpty
          ? const Text(
              '期日を過ぎたものと、7日以内のものはありません。',
              key: Key('weekly-dates-empty'),
            )
          : weeklyCard([
              for (final r in rows)
                weeklyRow(
                  r,
                  // 一覧を作った日より後に開いても合うよう、区分は今日の日付から決め直す。
                  head:
                      '${r.$1.date.compareTo(today) < 0
                          ? '過ぎた'
                          : r.$1.date == today
                          ? '今日'
                          : '7日以内'} ${r.$1.date}${dueNotes(null, r.$4.firmness)}',
                ),
            ]),
    );
    if (review.datedTotal > review.dated.length) {
      body.add(
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'ほかに${review.datedTotal - review.dated.length}件あります。次の一手の画面で確かめてください。',
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
    }
    // 目安を過ぎたままの項目。自分で決めた日なので、付け直す・期日を外す・いつかやるへ移すのどれかを選ぶ。
    final late = weeklySoftLate;
    if (late.isNotEmpty) {
      body.add(
        weeklyHeading(
          '目安を過ぎたままの項目（${late.length}件）',
          key: const Key('weekly-soft-late'),
        ),
      );
      body.add(
        Text(
          '自分で決めた目安の日を${review.softLateDays}日以上過ぎています。付け直す・期日を外す（「…」の「期日を変える」）か、「いつかやる」へ移すかを選んでください。',
          style: const TextStyle(fontSize: 12),
        ),
      );
      body.add(const SizedBox(height: 8));
      body.add(
        weeklyCard([
          for (final r in late) weeklyRow(r, head: '目安 ${r.$1.date}'),
        ]),
      );
      if (review.softLateTotal > review.softLate.length) {
        body.add(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'ほかに${review.softLateTotal - review.softLate.length}件あります。次の一手の画面の「目安を過ぎた」で確かめてください。',
              style: const TextStyle(fontSize: 12),
            ),
          ),
        );
      }
    }
    // 期日が重なる日。来週以降の詰まった日を前もって見て、ずらせる項目の期日を付け直す。
    final load = dueLoadToday;
    if (load != null && load.crowded.isNotEmpty) {
      body.add(
        weeklyHeading(
          '期日が重なる日（${load.crowded.length}日）',
          key: const Key('weekly-due-load'),
        ),
      );
      body.add(Text(dueLoadNote(load), style: const TextStyle(fontSize: 12)));
      body.add(const SizedBox(height: 8));
      body.add(dueLoadStrip(load));
      body.add(const SizedBox(height: 8));
      for (final d in load.crowded) {
        body.add(dueLoadDayCard(d, keyPrefix: 'weekly-due-load'));
      }
    }
    // 続いていない定例。間隔を変える・やめる・そのままにするを決める。
    final lagging = weeklyLagging;
    if (lagging.isNotEmpty) {
      body.add(weeklyHeading('続いていない繰り返し', key: const Key('weekly-lagging')));
      body.add(
        const Text(
          '直近の回で見送りが続いている・完了が少ない繰り返しです。間隔を変えるか（「…」の「期日を変える」）、やめるか（「繰り返しをやめる」）、このまま続けるかを決めてください。',
          style: TextStyle(fontSize: 12),
        ),
      );
      body.add(const SizedBox(height: 8));
      body.add(
        weeklyCard([
          for (final r in lagging)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                weeklyRow(r, head: r.$4.rounds!.label),
                if (repo.intakeFeatures.roundKeep)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: OutlinedButton(
                      key: Key(
                        'weekly-round-keep-${r.$1.key.substring(0, 12)}',
                      ),
                      style: compactOutlinedStyle(context),
                      onPressed:
                          busy ||
                              c.composing ||
                              repo.roundKeepRequestIdFor(r.$1.key) != null
                          ? null
                          : () => keepRound(r.$1.scope, r.$4),
                      child: const Text('そのまま続ける'),
                    ),
                  ),
              ],
            ),
        ]),
      );
    }
    return body;
  }
}
