part of '../models.dart';

// 期日・見直す日・定例の繰り返しと、日本時間の暦日の計算。

/// 期日・見直す日に使う暦日（YYYY-MM-DD）。本体と同じく2000〜2099年の実在する日だけ。
final scheduleDatePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
bool validScheduleDate(Object? value) {
  if (value is! String) return false;
  final m = scheduleDatePattern.firstMatch(value);
  if (m == null) return false;
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  if (y < 2000 || y > 2099) return false;
  final date = DateTime.utc(y, mo, d);
  return date.year == y && date.month == mo && date.day == d;
}

/// 定例の繰り返し（本体の`repeat`）。期日をunitのevery個分ずつ進める。
class RepeatRule {
  const RepeatRule(this.unit, this.every, [this.weekdays, this.monthDay]);
  final String unit;
  final int every;

  /// 毎月の繰り返しで本人が付けた日（本体の記録のrepeat.day。1〜31）。短い月では月末に丸めて次の回を求める。
  /// 依頼には送らない（本体が期日から決める）。記録にない・毎月でない繰り返しではnull。
  final int? monthDay;

  /// 曜日の指定（1=月 … 7=日。小さい順で重ならない）。毎週（week・1）にだけ付く。指定のない繰り返しではnull。
  /// 次の回は、期日より後の、指定した曜日の最初の日になる（平日は1〜5）。
  final List<int>? weekdays;
  static const units = ['day', 'week', 'month'];

  /// 繰り返しの間隔の上限（本体のREPEAT_EVERY_MAXと同じ）。
  static const maxEvery = 12;

  /// 日付の画面で選べる繰り返し。
  static const choices = [
    RepeatRule('day', 1),
    RepeatRule('week', 1),
    RepeatRule('week', 2),
    RepeatRule('month', 1),
    RepeatRule('month', 3),
  ];

  /// 平日（月〜金）。曜日の指定に対応した本体でだけ選べる。
  static const workdays = RepeatRule('week', 1, [1, 2, 3, 4, 5]);

  /// 曜日の名前（1=月 … 7=日の順）。
  static const weekdayNames = ['月', '火', '水', '木', '金', '土', '日'];

  /// 曜日を指定した繰り返し。[days]は順不同でよく、小さい順にそろえる。
  factory RepeatRule.onWeekdays(Iterable<int> days) =>
      RepeatRule('week', 1, List.unmodifiable(days.toSet().toList()..sort()));

  /// 本体のrepeatLabelと同じ表示（毎日・毎週・毎月・N日ごと・N週ごと・Nか月ごと。曜日の指定は平日・土日・毎週 月・水・金）。
  String get label {
    final days = weekdays;
    if (days != null && days.isNotEmpty) {
      final key = days.join();
      return key == '12345'
          ? '平日'
          : key == '67'
          ? '土日'
          : key == '1234567'
          ? '毎日'
          : '毎週 ${days.map((d) => weekdayNames[d - 1]).join('・')}';
    }
    return every == 1
        ? const {'day': '毎日', 'week': '毎週', 'month': '毎月'}[unit]!
        : '$every${const {'day': '日', 'week': '週', 'month': 'か月'}[unit]}ごと';
  }

  Map<String, Object> toJson() => {
    'unit': unit,
    'every': every,
    'weekdays': ?weekdays,
  };

  /// 間隔が7日以内の繰り返し（毎日・N日ごと（7日まで）・毎週・曜日の指定）。本体のshortRepeatと同じ。
  /// 次の回がいつも「7日以内」に入るので、待っている回を「定例」の欄にたたむ。
  bool get shortInterval =>
      unit == 'day' ? every <= 7 : unit == 'week' && every == 1;

  /// 本体が受け付ける形か（単位・間隔の範囲と、曜日は毎週にだけ小さい順で付くこと）。依頼を書く前に確かめる。
  bool get wellFormed =>
      units.contains(unit) &&
      every >= 1 &&
      every <= maxEvery &&
      (weekdays == null ||
          (validWeekdays(weekdays) && unit == 'week' && every == 1));

  /// 曜日の指定の形（1〜7の整数を小さい順に、重ならないように1〜7個）。
  static bool validWeekdays(Object? value) {
    if (value is! List || value.isEmpty || value.length > 7) return false;
    var last = 0;
    for (final d in value) {
      if (d is! int || d <= last || d > 7) return false;
      last = d;
    }
    return true;
  }

  /// 本体の記録のrepeat（{unit, every, day?, weekdays?}）。形式が合わなければFormatException。
  /// 項目一覧では、曜日はrepeatの外（scheduleのweekdays）にある。それを[listedWeekdays]で渡す。
  static RepeatRule parse(Object? value, {Object? listedWeekdays}) {
    if (value is! Map ||
        !units.contains(value['unit']) ||
        value['every'] is! int ||
        (value['every'] as int) < 1 ||
        (value['every'] as int) > maxEvery ||
        value.keys.any(
          (k) => !const ['unit', 'every', 'day', 'weekdays'].contains(k),
        ) ||
        (value['day'] != null &&
            (value['day'] is! int ||
                (value['day'] as int) < 1 ||
                (value['day'] as int) > 31))) {
      throw const FormatException();
    }
    final days = value['weekdays'] ?? listedWeekdays;
    if (days != null &&
        (!validWeekdays(days) ||
            value['unit'] != 'week' ||
            value['every'] != 1)) {
      throw const FormatException();
    }
    return RepeatRule(
      value['unit'] as String,
      value['every'] as int,
      days == null ? null : List.unmodifiable((days as List).cast<int>()),
      value['unit'] == 'month' ? value['day'] as int? : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is RepeatRule &&
      other.unit == unit &&
      other.every == every &&
      (other.weekdays ?? const []).join() == (weekdays ?? const []).join();
  @override
  int get hashCode => Object.hash(unit, every, (weekdays ?? const []).join());
}

/// 日付（YYYY-MM-DD）の曜日（1=月 … 7=日）。
int scheduleWeekday(String date) => DateTime.parse(date).weekday;

/// 日付に曜日を添えた表示（例: 2026-11-23（月））。
String dateWithWeekday(String date) =>
    '$date（${RepeatRule.weekdayNames[scheduleWeekday(date) - 1]}）';

/// [date]以降で、[weekdays]のどれかに当たる最初の日（[date]が当たっていればそのまま）。曜日を選んだときに、期日をその曜日に合わせるために使う。
String alignToWeekdays(String date, List<int> weekdays) {
  var day = date;
  for (var i = 0; i < 6 && !weekdays.contains(scheduleWeekday(day)); i++) {
    day = addScheduleDays(day, 1);
  }
  return day;
}

/// 期日の重み（本体のdueFirmnesses・dueFirmnessLabelsと同じ）。firmは人や外部と約束した締め切り、softは自分で決めた目安の日。
const dueFirmnesses = ['firm', 'soft'];
const dueFirmnessLabels = {'firm': '必ず', 'soft': '目安'};

/// 「必ず」の期日が1日にこの件数以上重なる日は、件数・手間を問わず重なる日とする（本体のFIRM_CROWDEDと同じ。本体の`due_load.firm_crowded`で上書きする）。
const firmCrowdedDefault = 2;

/// 「目安」の期日を過ぎてこの日数以上たった項目を、週次レビューで付け直しを促す（本体のSOFT_LATE_REVIEW_DAYSと同じ）。
const softLateReviewDays = 7;

/// 期日の欄での置き場（本体のDuePlacementと同じ）。「必ず」の期限切れ・今日は先頭の「必ず」へ、「目安」の期限切れは1行の「目安を過ぎた」へまとめる。
enum DuePlacement { firm, overdue, today, week, softLate }

/// 本体のduePlacementと同じ。[bucket]は期限切れ・今日・7日以内のどれか。
DuePlacement duePlacement(ScheduleBucket bucket, String? firmness) {
  if (firmness == 'firm' &&
      (bucket == ScheduleBucket.overdue || bucket == ScheduleBucket.today)) {
    return DuePlacement.firm;
  }
  if (firmness == 'soft' && bucket == ScheduleBucket.overdue) {
    return DuePlacement.softLate;
  }
  return switch (bucket) {
    ScheduleBucket.overdue => DuePlacement.overdue,
    ScheduleBucket.today => DuePlacement.today,
    _ => DuePlacement.week,
  };
}

/// 本体のdueNotesと同じ、期日の後ろに付ける繰り返しと重みの表示（「（毎週・必ず）」。どちらもなければ空）。
String dueNotes(RepeatRule? repeat, String? firmness) {
  final notes = [?repeat?.label, ?dueFirmnessLabels[firmness]].join('・');
  return notes.isEmpty ? '' : '（$notes）';
}

/// 定例の今の回を片付ける操作。done: 今回を完了 / skip: 今回を見送る。
const occurrenceActions = ['done', 'skip'];
const occurrenceActionLabels = {'done': '今回を完了', 'skip': '今回を見送る'};

/// 日時の年月日をそのまま暦日（YYYY-MM-DD）にする。
String scheduleDate(DateTime t) =>
    '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

/// 1日の区切りの時刻の上限と、本体の既定（午前4時）。0にすると暦のとおりに変わる。
const dayStartMax = 6, dayStartDefault = 4;

/// いま開いているVaultの1日の区切り（0〜[dayStartMax]時）。この時刻までは前の日の続きとして数える。
/// Vaultを読むたびに、`HubRepository`が本体の設定（[HubRepositoryDayStart.dayStartHour]）に合わせる。
/// 値はisolateごとに持つので、別のisolateで日付を数えるときは、そこで`HubRepository`を作ってから数える。
int hubDayStart = 0;

/// 日時を、本体と同じく日本時間で数えた日（YYYY-MM-DD）。[startHour]時までは前の日の続き（本体の`localDate`と同じ）。
/// 本体の設定はタイムゾーンをAsia/Tokyo（UTC+9、夏時間なし）に固定しているため、端末のタイムゾーンに関わらず同じ日になる。
String dayOf(DateTime at, int startHour) =>
    scheduleDate(at.toUtc().add(Duration(hours: 9 - startHour)));

/// 本体と同じ「今日」（1日の区切りで数える）。記録の日時を渡すと、その記録の日。
String hubToday([DateTime? now]) => dayOf(now ?? hubNow(), hubDayStart);

/// 「今日」を数えるときの、いまの日時。テストで、0時すぎの画面を確かめるときだけ替える。
DateTime Function() hubNow = DateTime.now;

/// [day]（YYYY-MM-DD）が始まる日時（日本時間の1日の区切りの時刻）。[hubToday]に渡すと[day]に戻る。
DateTime dayBegins(String day) =>
    DateTime.parse('${day}T${'$hubDayStart'.padLeft(2, '0')}:00:00+09:00');

/// 日本時間の暦の日付（0時に変わる）。時刻と並べて出すときだけに使い、どの日の分かは[hubToday]で決める。
String calendarDay([DateTime? at]) => dayOf(at ?? hubNow(), 0);

/// 区切りの時刻の言い方。
String dayStartLabel(int hour) => hour == 0 ? '0時（暦のとおり）' : '午前$hour時';
String addScheduleDays(String date, int days) {
  final m = scheduleDatePattern.firstMatch(date)!;
  return scheduleDate(
    DateTime.utc(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
    ).add(Duration(days: days)),
  );
}

/// 本体のHOMEと同じ区分。期日が今日〜6日後までなら「7日以内」。見直す日が先の項目は、期日が近くなければたたむ。
enum ScheduleBucket { overdue, today, week, later, none }

const scheduleBucketLabels = {
  ScheduleBucket.overdue: '過ぎたもの',
  ScheduleBucket.today: '今日',
  ScheduleBucket.week: '7日以内',
};
({ScheduleBucket bucket, bool hidden}) scheduleBucket(
  String? due,
  String? reviewAfter,
  String today,
) {
  final weekEnd = addScheduleDays(today, 6);
  final bucket = due == null
      ? ScheduleBucket.none
      : due.compareTo(today) < 0
      ? ScheduleBucket.overdue
      : due == today
      ? ScheduleBucket.today
      : due.compareTo(weekEnd) <= 0
      ? ScheduleBucket.week
      : ScheduleBucket.later;
  final hidden =
      reviewAfter != null &&
      reviewAfter.compareTo(today) > 0 &&
      (bucket == ScheduleBucket.none || bucket == ScheduleBucket.later);
  return (bucket: bucket, hidden: hidden);
}

/// 次の回を待っている定例か（間隔の短い繰り返しがあり、期日が今日より後）。本体のawaitingRoundと同じ。
/// 期日が来た回（今日・期限切れ）だけを期日の欄に出し、待っている回は「定例」の欄にたたむ
/// （毎日・毎週の定例が「7日以内」に出続けないように）。見直す日まで休ませている項目は呼ぶ側で先に除く。
/// 2週ごと・毎月などの間隔の長い定例は、ふつうの期日と同じく7日前から「7日以内」に出す。
bool awaitingRound(NowItemRef item, String today) =>
    item.repeat?.shortInterval == true &&
    item.due != null &&
    item.due!.compareTo(today) > 0;
