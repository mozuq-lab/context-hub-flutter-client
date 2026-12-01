part of '../repository.dart';

/// 日付から振り返る画面の、その日に書いたメモ・作業要約・行動の1件。
class DayInput {
  const DayInput({
    required this.root,
    required this.latest,
    required this.recordedOn,
    required this.projects,
  });

  /// 元のメモ（開くときはこの記録）。日はこのメモの発生日時（出来事の日付があればその日）で決める。
  final HubRecord root;

  /// 最新の訂正（訂正がなければ[root]）。本文はこれを示す。
  final HubRecord latest;

  /// 出来事の日付で記録したメモの、実際に書いた日。出来事の日付がなければnull。
  final String? recordedOn;

  /// 帰属するプロジェクトのID（本人の指定とAIが関連付けたもの。統合したものは統合先）。
  final List<String> projects;
  bool get corrected => latest.id != root.id;
}

/// その日に完了・解決にした項目（今も完了・解決のまま。誤りとして外したものは含めない）。
class DayDone {
  const DayDone(this.scope, this.place, this.item);

  /// 項目の置き場（プロジェクトのIDかプロジェクト未定）と、その名前。
  final String scope, place;
  final NowItemRef item;
}

/// その日に片付けた定例の回（本体が次の回の期日を付けた）。
///
/// アプリは回の記録（item-occurrences）を同期しないため、完了と見送りを見分けない。
/// 項目の詳細の経緯と同じく、繰り返しが同じで期日だけが先へ進んだ日付の記録を回を片付けたものとみなす。
class DayRoutine {
  const DayRoutine(this.scope, this.place, this.text, this.due, this.at);
  final String scope, place, text;

  /// 次の回の期日。
  final String due;
  final DateTime at;
}

/// 1日分の記録（日付から振り返る）。本体の`ctx day show`と同じ規則で、記録からモデルを使わずに集める。
class DayView {
  const DayView({
    required this.date,
    required this.inputs,
    required this.done,
    required this.routines,
    required this.close,
    required this.weeklyReview,
    required this.previous,
    required this.next,
  });
  final String date;
  final List<DayInput> inputs;
  final List<DayDone> done;
  final List<DayRoutine> routines;

  /// その日の締め（締め直したときは最後の締め）。締めていなければnull。
  final DayClose? close;

  /// その日に週次レビューを見直したか。
  final bool weeklyReview;

  /// 記録のある前の日・次の日（なければnull）。
  final String? previous, next;
  bool get isEmpty =>
      inputs.isEmpty &&
      done.isEmpty &&
      routines.isEmpty &&
      close == null &&
      !weeklyReview;

  /// カレンダーの印に使う件数（メモ・完了・定例の回・締め・週次レビュー）。
  int get count =>
      inputs.length +
      done.length +
      routines.length +
      (close == null ? 0 : 1) +
      (weeklyReview ? 1 : 0);
}

/// 日ごとに集めた記録（日付→その日の記録）。
typedef _DayRecords = ({
  List<DayInput> inputs,
  List<DayDone> done,
  List<DayRoutine> routines,
});

/// 日付から振り返る画面の読み取り。
extension HubRepositoryDayView on HubRepository {
  /// [date]（YYYY-MM-DD、日本時間の暦日）の記録。記録のない日も空の内容で返す。
  DayView dayView(String date) {
    final r = _days[date];
    final dates = dayDates;
    return DayView(
      date: date,
      inputs: r?.inputs ?? const [],
      done: r?.done ?? const [],
      routines: r?.routines ?? const [],
      close: dayCloseOn(date),
      weeklyReview: _weeklyReviewDays.contains(date),
      previous: dates.where((d) => d.compareTo(date) < 0).lastOrNull,
      next: dates.where((d) => d.compareTo(date) > 0).firstOrNull,
    );
  }

  /// 記録のある日（古い順）。
  List<String> get dayDates =>
      {
        ..._days.keys,
        for (final c in dayCloses) c.on,
        ..._weeklyReviewDays,
      }.toList()
        ..sort();

  /// 月（YYYY-MM）の、記録のある日ごとの件数（カレンダーの印）。
  Map<String, int> dayCounts(String month) {
    int count(String d) {
      final r = _days[d];
      return (r == null
              ? 0
              : r.inputs.length + r.done.length + r.routines.length) +
          (dayCloseOn(d) == null ? 0 : 1) +
          (_weeklyReviewDays.contains(d) ? 1 : 0);
    }

    return {
      for (final d in dayDates)
        if (d.startsWith('$month-')) d: count(d),
    };
  }

  /// プロジェクトの名前。プロジェクト未定と、見つからないプロジェクトはそれと分かる名前にする。
  String dayPlaceTitle(String scope) => scope == unassignedScope
      ? 'プロジェクト未定'
      : projects[resolveProject(scope)]?.title ?? scope;

  /// すべての日の記録を集める（読み込んだVaultごとに1回）。
  Map<String, _DayRecords> _collectDays() {
    final days = <String, _DayRecords>{};
    _DayRecords at(String date) => days.putIfAbsent(
      date,
      () => (inputs: <DayInput>[], done: <DayDone>[], routines: <DayRoutine>[]),
    );

    // メモ・作業要約・行動。出来事の日付があれば、発生日時はその日の正午なので、その日に数える。
    for (final unit in _units) {
      final root = unit.root, when = root.at;
      if (when == null) continue;
      final happened = happenedOf(root);
      at(hubToday(when)).inputs.add(
        DayInput(
          root: root,
          latest: unit.chain.last,
          recordedOn: happened == null ? null : hubToday(happened.recordedAt),
          projects: {
            if (unit.owner != null) unit.owner!,
            ...unit.related.map(resolveProject),
          }.toList(),
        ),
      );
    }

    // 完了・解決。今の項目一覧で完了・解決のままの項目を、報告した日に数える（後で戻した項目は未解決なので入らない）。
    void addDone(String scope, String place, NowItemRef item) {
      final resolvedAt = item.resolvedAt;
      if (!item.resolved || item.excluded || resolvedAt == null) return;
      at(hubToday(resolvedAt)).done.add(DayDone(scope, place, item));
    }

    for (final p in projects.values) {
      if (p.merged) continue;
      for (final item in p.nowItems) {
        addDone(p.id, p.title, item);
      }
    }
    for (final item in unassignedItems) {
      addDone(unassignedScope, 'プロジェクト未定', item);
    }

    // 定例の回。同じ項目の日付の記録を作った順に比べ、繰り返しが同じで期日だけが先へ進んだものを回を片付けた記録とみなす。
    final previous = <String, Map<String, dynamic>>{};
    for (final record in _itemRecords) {
      if (record.kind != 'schedule') continue;
      final j = record.j, id = '${j['project_id']}\n${j['item_key']}';
      final before = previous[id];
      previous[id] = j;
      final due = j['due'], repeat = j['repeat'];
      if (before == null ||
          repeat == null ||
          j['review_after'] != null ||
          jsonEncode(before['repeat']) != jsonEncode(repeat) ||
          !validScheduleDate(due) ||
          !validScheduleDate(before['due']) ||
          (due as String).compareTo(before['due'] as String) <= 0 ||
          j['text'] is! String) {
        continue;
      }
      final scope = j['project_id'] as String;
      final place = scope == unassignedScope
          ? unassignedScope
          : resolveProject(scope);
      at(hubToday(record.at)).routines.add(
        DayRoutine(
          place,
          dayPlaceTitle(place),
          j['text'] as String,
          due,
          record.at,
        ),
      );
    }

    final epoch = DateTime.utc(0);
    for (final r in days.values) {
      r.inputs.sort(
        (a, b) =>
            (a.root.at ?? epoch).compareTo(b.root.at ?? epoch) != 0
            ? (a.root.at ?? epoch).compareTo(b.root.at ?? epoch)
            : a.root.id.compareTo(b.root.id),
      );
      r.done.sort(
        (a, b) => (a.item.resolvedAt ?? epoch).compareTo(
          b.item.resolvedAt ?? epoch,
        ),
      );
      r.routines.sort((a, b) => a.at.compareTo(b.at));
    }
    return days;
  }
}
