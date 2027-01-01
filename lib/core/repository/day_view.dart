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
///
/// 本体の`ctx day show`と同じく、完了・解決の報告の記録（item-resolutions）から集める。項目一覧から外れた項目
/// （完了にした後でメモを訂正した・プロジェクト未定の古い片付けた行など）も数え、そのときは[item]がnull。
class DayDone {
  const DayDone(
    this.scope,
    this.place,
    this.section,
    this.text,
    this.at,
    this.item, {
    required this.question,
  });

  /// 項目の置き場（プロジェクトのIDかプロジェクト未定）と、その名前。
  final String scope, place;

  /// 欄（next: 次の一手 / open: 未解決）と、報告した時点の本文。
  final String section, text;

  /// 報告した日時。
  final DateTime at;

  /// 今の項目一覧にある項目（詳細を開ける）。一覧にない・完了ではなくなっていればnull。
  final NowItemRef? item;

  /// 決める問いだったか（[DoneItem.question]）。
  final bool question;
}

/// 片付けた項目（今も完了・解決のまま。誤りとして外したもの・未解決へ戻したものは含めない）。
///
/// 完了・解決の報告の記録（item-resolutions）から集める。日付から振り返る画面と、検索の種類「片付けた項目」で使う。
class DoneItem {
  const DoneItem({
    required this.id,
    required this.scope,
    required this.place,
    required this.section,
    required this.text,
    required this.at,
    required this.item,
    required this.question,
    this.decision,
  });

  /// 決める問いだったか（画面では「決まった」と示す）。
  final bool question;

  /// 完了・解決の報告の記録ID（RES-…）。
  final String id;

  /// 項目の置き場（プロジェクトのIDかプロジェクト未定。統合したものは統合先）と、その名前。
  final String scope, place;

  /// 欄（next: 次の一手 / open: 未解決）と、報告した時点の本文。
  final String section, text;

  /// 報告した日時。
  final DateTime at;

  /// 今の項目一覧にある項目（詳細を開ける）。一覧にない・完了ではなくなっていればnull。
  final NowItemRef? item;

  /// 何に決めたかを残した未解決なら、決めたこと（選んだ案か自分で書いた文）と理由。
  final ResolvedDecision? decision;

  /// 欄と片付け方の見出し（本体の検索と同じ言い方）。
  String get heading => scope == unassignedScope
      ? '完了にした行動'
      : section == 'next'
      ? '完了にした次の一手'
      : '解決にした未解決';

  /// 画面に出す、片付け方。
  String get how => question ? '問いが決まった' : '次の一手を完了';

  /// 検索の対象にする本文（本体のdoneItemTextと同じく、見出し・項目の本文と、残した決めたこと・理由・見送った案）。
  String get searchText => decision == null
      ? '$heading: $text'
      : '$heading: $text\n${decisionLabel(decision!.chosen, decision!.reason, decision!.others)}';
}

/// その日に片付けた定例の回（本体が次の回の期日を付けた）。
///
/// アプリは回の記録（item-occurrences）を同期しないため、完了と見送りを見分けない。
/// 本体は回を片付けると、受付IDを付けずに同じ繰り返しの次の期日の記録を書く（本人の依頼で付けた期日には受付IDが付く）。
/// 受付IDのない日付の記録のうち、同じ項目の前の記録と繰り返しが同じで期日が先へ進んだものを、回を片付けたものとみなす。
class DayRoutine {
  const DayRoutine(
    this.scope,
    this.place,
    this.text,
    this.due,
    this.at,
    this.item,
  );
  final String scope, place, text;

  /// 次の回の期日。
  final String due;
  final DateTime at;

  /// 今の項目一覧にある項目（詳細を開ける）。見つからなければnull。
  final NowItemRef? item;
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

/// 日ごとに集めた記録（日付→その日の記録）。締めと週次レビューだけの日もここに入る。
class _DayBucket {
  final inputs = <DayInput>[];
  final done = <DayDone>[];
  final routines = <DayRoutine>[];
  DayClose? close;
  bool weeklyReview = false;
  int get count =>
      inputs.length +
      done.length +
      routines.length +
      (close == null ? 0 : 1) +
      (weeklyReview ? 1 : 0);
}

/// 日付から振り返る画面の読み取り。
extension HubRepositoryDayView on HubRepository {
  /// [date]（YYYY-MM-DD、1日の区切りで数えた日）の記録。記録のない日も空の内容で返す。
  DayView dayView(String date) {
    final r = _days[date];
    // 記録のある日は古い順に並んでいるので、前後の日は二分探索で探す。
    var lo = 0, hi = _dayDates.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_dayDates[mid].compareTo(date) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    final after = lo < _dayDates.length && _dayDates[lo] == date ? lo + 1 : lo;
    return DayView(
      date: date,
      inputs: r?.inputs ?? const [],
      done: r?.done ?? const [],
      routines: r?.routines ?? const [],
      close: r?.close,
      weeklyReview: r?.weeklyReview ?? false,
      previous: lo > 0 ? _dayDates[lo - 1] : null,
      next: after < _dayDates.length ? _dayDates[after] : null,
    );
  }

  /// 記録のある日（古い順）。
  List<String> get dayDates => _dayDates;

  /// 月（YYYY-MM）の、記録のある日ごとの件数（カレンダーの印）。
  Map<String, int> dayCounts(String month) => {
    for (final e in _days.entries)
      if (e.key.startsWith('$month-')) e.key: e.value.count,
  };

  /// プロジェクトの名前。プロジェクト未定と、見つからないプロジェクトはそれと分かる名前にする。
  String dayPlaceTitle(String scope) => scope == unassignedScope
      ? 'プロジェクト未定'
      : projects[resolveProject(scope)]?.title ?? scope;

  /// 今の項目一覧から、置き場[scope]のキー[key]の項目を探す（詳細を開くため）。
  NowItemRef? _dayItem(String scope, String key) {
    final items = scope == unassignedScope
        ? unassignedItems
        : projects[scope]?.nowItems ?? const <NowItemRef>[];
    return items.where((i) => i.key == key).firstOrNull;
  }

  /// 片付けた項目を集める。項目ごとに最後の報告を見て、完了・解決のままのものだけ（本体のactiveResolutionsと同じ。
  /// 後で戻した項目と、誤りとして外した項目は含めない）。定例の「今回を完了」は回の記録なので含まない。報告した日時の古い順。
  List<DoneItem> _collectDoneItems() {
    String place(String scope) =>
        scope == unassignedScope ? unassignedScope : resolveProject(scope);
    final latest = <String, _ItemRecord>{};
    // 統合元のプロジェクトで付けた報告は、統合先の項目の報告として比べる（統合の前に完了にし、後で戻した項目を数えない）。
    for (final r in _itemRecords) {
      if (r.kind == 'resolution') {
        latest['${place(r.j['project_id'] as String)}\n${_settledItemKey(r.j)}'] =
            r;
      }
    }
    final out = <DoneItem>[];
    for (final r in latest.values) {
      final j = r.j;
      if (j['action'] != 'resolve' ||
          j['section'] is! String ||
          j['text'] is! String ||
          j['id'] is! String) {
        continue;
      }
      final scope = place(j['project_id'] as String);
      final item = _dayItem(scope, _settledItemKey(j));
      out.add(
        DoneItem(
          id: j['id'] as String,
          scope: scope,
          place: dayPlaceTitle(scope),
          section: j['section'] as String,
          text: j['text'] as String,
          at: r.at,
          item: item != null && item.resolved && !item.excluded ? item : null,
          question: item == null
              ? j['section'] == 'open'
              : settledQuestion(item),
          decision: _resolutionDecisions[j['id']],
        ),
      );
    }
    // 同じ日時は記録IDの順（並びを毎回同じにする）。
    return out..sort((a, b) {
      final c = a.at.compareTo(b.at);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  }

  /// すべての日の記録を集める（読み込んだVaultごとに1回）。
  Map<String, _DayBucket> _collectDays() {
    final days = <String, _DayBucket>{};
    _DayBucket at(String date) => days.putIfAbsent(date, _DayBucket.new);
    String place(String scope) =>
        scope == unassignedScope ? unassignedScope : resolveProject(scope);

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

    // 完了・解決。今も完了・解決のままのものを報告した日に数える。
    for (final d in doneItems) {
      at(hubToday(d.at)).done
          .add(
            DayDone(
              d.scope,
              d.place,
              d.section,
              d.text,
              d.at,
              d.item,
              question: d.question,
            ),
          );
    }

    // 定例の回。片付けたのを取り消した回は数えない。同じ項目の前の日付の記録と比べる。行動の文面を直した・統合したなどでキーが変わった直後の回は、
    // 同じ置き場・同じ根拠の入力・同じ欄の、いちばん新しい記録と比べる（本体は前のキーの日付を引き継ぐ）。
    final byKey = <String, Map<String, dynamic>>{},
        byInput = <String, Map<String, dynamic>>{},
        rounds = <String, List<({String key, String from, DayRoutine round})>>{},
        // 行動にした・別の置き場へ移した項目の、写す前の項目。写した先は自分で足した行動で、文を直してもキーだけが変わるので、入力で引く。
        copied = <String, ({String key, String input})>{};
    for (final record in _itemRecords) {
      if (record.kind != 'schedule') continue;
      final j = record.j, scope = place(j['project_id'] as String);
      final keyId = '$scope\n${j['item_key']}',
          inputId = '$scope\n${j['input_id']}\n${j['section']}';
      final before = byKey[keyId] ?? byInput[inputId];
      byKey[keyId] = j;
      byInput[inputId] = j;
      final due = j['due'], repeat = j['repeat'];
      if (undoneAnswerOf(j['source_event_id']) != null) {
        // 取り消しで戻した期日から片付けた回のうち、いちばん新しいもの（新しいほうから順に取り消せる）。同じメモに、期日の同じ別の
        // 繰り返しがあることもあるので、同じ項目の回を先に探す。なければ、文面を直す前のキーで片付けた回（いまの一覧にはない）。
        // 別の置き場へ移した後に取り消したときは、移す前の項目で片付けた回まで探す。
        final seen = <String>{};
        ({String key, String input})? one = (key: keyId, input: inputId);
        while (one != null && seen.add(one.key)) {
          final (:key, :input) = one;
          final from = rounds[input]?.where((r) => r.from == due),
              done =
                  from?.where((r) => r.key == key).lastOrNull ??
                  from?.where((r) => r.round.item == null).lastOrNull;
          if (done != null) {
            rounds[input]!.remove(done);
            at(hubToday(done.round.at)).routines.remove(done.round);
            break;
          }
          one = copied[input];
        }
        continue;
      }
      if (_itemRecordById[HubRepositoryItemDetail._takeOverSource(j)]
          case final source?) {
        final was = place(source['project_id'] as String);
        copied[inputId] ??= (
          key: '$was\n${source['item_key']}',
          input: '$was\n${source['input_id']}\n${source['section']}',
        );
      }
      if (before == null ||
          j['source_event_id'] != null ||
          repeat == null ||
          j['review_after'] != null ||
          jsonEncode(before['repeat']) != jsonEncode(repeat) ||
          !validScheduleDate(due) ||
          !validScheduleDate(before['due']) ||
          (due as String).compareTo(before['due'] as String) <= 0 ||
          j['text'] is! String) {
        continue;
      }
      final round = DayRoutine(
        scope,
        dayPlaceTitle(scope),
        j['text'] as String,
        due,
        record.at,
        _dayItem(scope, j['item_key'] as String),
      );
      at(hubToday(record.at)).routines.add(round);
      (rounds[inputId] ??= []).add((
        key: keyId,
        from: before['due'] as String,
        round: round,
      ));
    }

    for (final c in dayCloses) {
      at(c.on).close = c;
    }
    for (final d in _weeklyReviewDays) {
      at(d).weeklyReview = true;
    }

    final epoch = DateTime.utc(0);
    for (final r in days.values) {
      r.inputs.sort((a, b) {
        final c = (a.root.at ?? epoch).compareTo(b.root.at ?? epoch);
        return c != 0 ? c : a.root.id.compareTo(b.root.id);
      });
      r.done.sort((a, b) => a.at.compareTo(b.at));
      r.routines.sort((a, b) => a.at.compareTo(b.at));
    }
    return days;
  }
}
