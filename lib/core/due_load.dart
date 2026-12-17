import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'repository.dart';

/// 期日が重なる日の数え方（本体の`due_load`と設定`dueLoad`）。今日から[days]日の日ごとに、期日の件数と手間の目安の合計を数え、
/// 1日[maxItems]件を超えるか、手間の合計が[maxHours]時間を超える日を「重なる日」とする。[effortHours]は手間の目安を時間に直した値。
class DueLoadSettings {
  const DueLoadSettings({
    required this.days,
    required this.maxItems,
    required this.maxHours,
    required this.effortHours,
    this.firmCrowded = firmCrowdedDefault,
  });
  final int days, maxItems;

  /// 「必ず」の期日がこの件数以上重なる日は、件数・手間を問わず重なる日とする（本体の`due_load.firm_crowded`。古い本体では既定の2）。
  final int firmCrowded;
  final double maxHours;
  final Map<String, double> effortHours;

  /// 本体の`due_load`（{days, max_items, max_hours, effort_hours}）。形が合わなければnull（重なる日を示さない）。
  static DueLoadSettings? tryParse(Object? raw) {
    if (raw
        case {
          'days': final int days,
          'max_items': final int maxItems,
          'max_hours': final num maxHours,
          'effort_hours': final Map hours,
        }
        when days >= 1 && days <= 60 && maxItems >= 1 && maxHours > 0) {
      final firm = raw['firm_crowded'];
      final effortHours = <String, double>{
        for (final e in hours.entries)
          if (e.key is String && e.value is num && (e.value as num) >= 0)
            e.key as String: (e.value as num).toDouble(),
      };
      // 知らない目安があっても、知っている3段階がそろっていれば使う。
      if (!itemEfforts.every(effortHours.containsKey)) return null;
      return DueLoadSettings(
        days: days,
        maxItems: maxItems,
        maxHours: maxHours.toDouble(),
        effortHours: effortHours,
        firmCrowded: firm is int && firm >= 1 ? firm : firmCrowdedDefault,
      );
    }
    return null;
  }
}

/// 1日に数えた項目。[round]は定例の今の回より後の回（完了すると来る回の推定）。[scope]はプロジェクトIDかプロジェクト未定。
typedef DueLoadItem = ({String scope, NowItemRef item, bool round});

/// 1日の件数・手間の合計（時間）・目安のない件数と、重なる日か。
class DueLoadDay {
  const DueLoadDay(this.date, this.items, this.hours, this.crowded);
  final String date;
  final List<DueLoadItem> items;
  final double hours;
  final bool crowded;
  int get count => items.length;
  int get unestimated => items.where((x) => x.item.effort == null).length;

  /// その日の「必ず」の期日の件数。
  int get firm => items.where((x) => x.item.firm).length;

  /// 本体のdayLoadLabelと同じ表示（6件・うち必ず2件・手間 約5時間（目安なし2件））。
  String get label => dayLoadLabel(count, hours, unestimated, firm);
}

/// 本体のdayLoadLabelと同じ、1日の件数と手間の表示。
String dayLoadLabel(int count, double hours, int unestimated, int firm) {
  final f = firm > 0 ? '・うち必ず$firm件' : '';
  final h = hours > 0 ? '・手間 約${hoursLabel(hours)}' : '';
  final unknown = unestimated > 0 && unestimated < count
      ? '（目安なし$unestimated件）'
      : unestimated > 0 && hours == 0
      ? '（手間の目安なし）'
      : '';
  return '$count件$f$h$unknown';
}

/// 今日から日数分の日ごとの重なりと、日ごとの判定から外した毎日・平日の定例。
class DueLoad {
  const DueLoad(this.today, this.settings, this.days, this.everyDay);
  final String today;
  final DueLoadSettings settings;
  final List<DueLoadDay> days;
  final List<DueLoadItem> everyDay;
  List<DueLoadDay> get crowded => [
    for (final d in days)
      if (d.crowded) d,
  ];

  /// [date]の日（期間の外ならnull）。
  DueLoadDay? on(String date) {
    for (final d in days) {
      if (d.date == date) return d;
    }
    return null;
  }

  /// 本体のdueLoadRuleと同じ、判定の目安の説明。
  String get rule =>
      '今後${settings.days}日のうち、期日が1日${settings.maxItems}件を超えるか、手間の目安の合計が${hoursLabel(settings.maxHours)}を超えるか、「必ず」の期日が${settings.firmCrowded}件以上ある日';
}

/// 本体のhoursLabelと同じ時間の表示（0.25→15分、1.5→1.5時間）。
String hoursLabel(double hours) {
  if (hours < 1) return '${(hours * 60).round()}分';
  final rounded = (hours * 10).round() / 10;
  return '${rounded == rounded.roundToDouble() ? rounded.toInt() : rounded}時間';
}

/// 毎日・平日のように毎日（ほぼ毎日）来る定例（本体のeveryDayRepeatと同じ）。日ごとの重なりの判定からは外す。
bool everyDayRepeat(RepeatRule? repeat) =>
    repeat != null &&
    ((repeat.unit == 'day' && repeat.every == 1) ||
        (repeat.weekdays?.length ?? 0) >= 5);

/// 期日から繰り返しの間隔を1回分進めた日（本体のadvanceDueと同じ）。毎月は本人が付けた日（[RepeatRule.monthDay]）を短い月では月末に丸める。
String advanceDue(String due, RepeatRule repeat) {
  final days = repeat.weekdays;
  if (days != null && days.isNotEmpty) {
    var next = addScheduleDays(due, 1);
    for (var i = 0; i < 6 && !days.contains(scheduleWeekday(next)); i++) {
      next = addScheduleDays(next, 1);
    }
    return next;
  }
  if (repeat.unit == 'day') return addScheduleDays(due, repeat.every);
  if (repeat.unit == 'week') return addScheduleDays(due, repeat.every * 7);
  final y = int.parse(due.substring(0, 4)), m = int.parse(due.substring(5, 7));
  final index = y * 12 + (m - 1) + repeat.every,
      year = index ~/ 12,
      month = index % 12 + 1;
  final last = DateTime.utc(year, month + 1, 0).day;
  final want = repeat.monthDay ?? int.parse(due.substring(8));
  final day = want < last ? want : last;
  return '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
}

/// 今回を片付けたときの次の期日（本体のnextOccurrenceDueと同じ）。期日から間隔ずつ進め、今日より後になった最初の日にする。
String nextOccurrenceDue(String due, RepeatRule repeat, String today) {
  var next = advanceDue(due, repeat);
  for (var guard = 0; next.compareTo(today) <= 0 && guard < 40000; guard++) {
    next = advanceDue(next, repeat);
  }
  return next;
}

/// [today]〜[end]に来る期日（本体のdueRoundsと同じ）。繰り返しのない項目は期日だけ（期限切れは数えない）。
/// 定例は今の回とその後の回。今の回が期限切れなら、今日完了したときの次の回から数える。
List<({String date, bool round})> dueRounds(
  String due,
  RepeatRule? repeat,
  String today,
  String end,
) {
  if (repeat == null) {
    return due.compareTo(today) >= 0 && due.compareTo(end) <= 0
        ? [(date: due, round: false)]
        : const [];
  }
  final overdue = due.compareTo(today) < 0;
  var next = overdue ? nextOccurrenceDue(due, repeat, today) : due,
      round = overdue;
  final out = <({String date, bool round})>[];
  for (var guard = 0; next.compareTo(end) <= 0 && guard < 400; guard++) {
    out.add((date: next, round: round));
    next = advanceDue(next, repeat);
    round = true;
  }
  return out;
}

/// 数える項目（本体のcollectNextItemsと同じ範囲）: 進行中のプロジェクトとプロジェクト未定の本人が追加した行動のうち、
/// 片付いていない・期日のある項目。連絡待ち・「いつかやる」は数えない（取りかかり中・先待ちは数える）。
List<({String scope, NowItemRef item})> dueLoadEntries(HubRepository repo) => [
  for (final p in repo.projects.values)
    if (p.active)
      for (final i in repo.itemsOf(p.id) ?? const <NowItemRef>[])
        if (!i.resolved && !i.someday && !i.waiting && i.due != null)
          (scope: p.id, item: i),
  for (final i in repo.itemsOf(unassignedScope) ?? const <NowItemRef>[])
    if (i.action && !i.resolved && !i.someday && !i.waiting && i.due != null)
      (scope: unassignedScope, item: i),
];

/// 日ごとの件数と手間の合計（本体のdueLoadと同じ規則）。同じ日の中は置き場とキーの順。
DueLoad dueLoad(
  List<({String scope, NowItemRef item})> entries,
  String today,
  DueLoadSettings settings,
) {
  final end = addScheduleDays(today, settings.days - 1),
      byDate = <String, List<DueLoadItem>>{},
      everyDay = <DueLoadItem>[];
  final sorted = [...entries]
    ..sort((a, b) {
      final s = a.scope.compareTo(b.scope);
      return s != 0 ? s : a.item.key.compareTo(b.item.key);
    });
  for (final e in sorted) {
    if (everyDayRepeat(e.item.repeat)) {
      everyDay.add((scope: e.scope, item: e.item, round: false));
      continue;
    }
    for (final r in dueRounds(e.item.due!, e.item.repeat, today, end)) {
      (byDate[r.date] ??= []).add((
        scope: e.scope,
        item: e.item,
        round: r.round,
      ));
    }
  }
  final days = <DueLoadDay>[];
  for (var i = 0; i < settings.days; i++) {
    final date = addScheduleDays(today, i), items = byDate[date] ?? const [];
    final hours = items.fold<double>(
      0,
      (n, x) => n + (settings.effortHours[x.item.effort] ?? 0),
    );
    days.add(
      DueLoadDay(
        date,
        items,
        hours,
        items.length > settings.maxItems ||
            hours > settings.maxHours ||
            items.where((x) => x.item.firm).length >= settings.firmCrowded,
      ),
    );
  }
  return DueLoad(today, settings, days, everyDay);
}

/// 読み込んだVaultの期日が重なる日。本体が数え方を書いていなければnull。
DueLoad? dueLoadOf(HubRepository repo, String today) {
  final settings = repo.intakeFeatures.dueLoad;
  return settings == null
      ? null
      : dueLoad(dueLoadEntries(repo), today, settings);
}

/// 期日を付ける画面の見通し: [date]にこの項目を置いたときの、その日の件数と手間の合計、重なる日になるか、
/// 重なるなら前後の近い空いている日（今日より前は選ばない。近い順・同じ近さなら後の日を先に、[maxFree]件まで）。
/// [date]が数える期間の外ならnull。この項目自身（今の期日と定例の後の回）はどの日からも除いてから置くので、二重に数えない。
/// [repeat]は画面で選んでいる繰り返し。毎日・平日の定例は日ごとの判定に数えない（本体と同じ）ので、nullを返す。
/// firmはこの項目を入れたときの、その日の「必ず」の件数。
({
  int count,
  double hours,
  bool crowded,
  int others,
  List<String> free,
  int firm,
})?
dueLoadPlacement(
  DueLoad load,
  String date,
  String scope,
  NowItemRef item, {
  RepeatRule? repeat,
  bool firm = false,
  int maxFree = 2,
}) {
  // [firm]は画面で選んでいる重みが「必ず」か（必ずが重なる日も重なる日として数える）。
  if (everyDayRepeat(repeat)) return null;
  final s = load.settings, mine = s.effortHours[item.effort] ?? 0;
  ({int count, double hours, int firm}) placed(DueLoadDay d) {
    final others = [
      for (final x in d.items)
        if (x.scope != scope || x.item.key != item.key) x,
    ];
    return (
      firm: others.where((x) => x.item.firm).length + (firm ? 1 : 0),
      count: others.length + 1,
      hours:
          others.fold<double>(
            0,
            (n, x) => n + (s.effortHours[x.item.effort] ?? 0),
          ) +
          mine,
    );
  }

  bool fits(({int count, double hours, int firm}) p) =>
      p.count <= s.maxItems && p.hours <= s.maxHours && p.firm < s.firmCrowded;
  final day = load.on(date);
  if (day == null) return null;
  final here = placed(day), crowded = !fits(here);
  final free = <String>[];
  if (crowded) {
    final index = load.days.indexOf(day);
    for (var d = 1; d < load.days.length && free.length < maxFree; d++) {
      for (final i in [index + d, index - d]) {
        if (i < 0 || i >= load.days.length || free.length >= maxFree) continue;
        if (fits(placed(load.days[i]))) free.add(load.days[i].date);
      }
    }
  }
  return (
    count: here.count,
    hours: here.hours,
    crowded: crowded,
    others: here.count - 1,
    free: free,
    firm: here.firm,
  );
}
