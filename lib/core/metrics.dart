import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'models.dart';
import 'rebase.dart';

/// プロジェクトで追っている数字（本体のproject-metrics）。本人がプロジェクトに3つまで置き、値を本人が記録する。
/// 定義はそのときの並びの全体を1件に書き、プロジェクトごとに最後の記録が効く（節目と同じ）。値は追記だけで、同じ数字・同じ日の値は後の記録が効く。
/// AIはメモから値を拾わない。到達の見込みは直近の値の増え方を延ばした計算だけで、モデルは使わない（本体のmetricSummaryと同じ）。

/// 数・名前・単位・ひとことの文字数・値の上限と、比べる日数（本体と同じ。本体の`intake-features.json`の`project_metrics`で上書きする）。
const metricsMax = 3;
const metricNameChars = 20;
const metricUnitChars = 10;
const metricNoteChars = 80;
const metricValueMax = 1e12;
const metricChangeDays = 7;
const metricTrendDays = 28;
const metricStaleDays = 28;

/// 到達の見込みとして示す最後の日（本体のMETRIC_LAST_DAY）。
const metricLastDay = '2099-12-31';

final metricIdPattern = RegExp(r'^MT-[0-9A-HJKMNP-TV-Z]{26}$');
final metricsRecordIdPattern = RegExp(r'^PMT-[0-9A-HJKMNP-TV-Z]{26}$');
final metricValueIdPattern = RegExp(r'^MVAL-[0-9A-HJKMNP-TV-Z]{26}$');

/// 本体のlineTextと同じ1行の文字の規則。
bool _lineText(Object? value, int max) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= max &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value) &&
    value.trim() == value;

bool validMetricName(Object? value, [int max = metricNameChars]) =>
    _lineText(value, max);
bool validMetricUnit(Object? value, [int max = metricUnitChars]) =>
    _lineText(value, max);
bool validMetricNote(Object? value, [int max = metricNoteChars]) =>
    _lineText(value, max);

/// 値として送れるか（有限で、絶対値が上限まで）。
bool validMetricNumber(Object? value, [num max = metricValueMax]) =>
    value is num && value.isFinite && value.abs() <= max;

/// 入力した名前・単位・ひとことを送る形に整える。
String normalizeMetricText(String value) => unicode.nfc(value.trim());

/// 名前の重なりの比べ方（本体のnameKeyと同じ。NFKC・前後の空白・小文字）。
String metricNameKey(String name) => unicode.nfkc(name).trim().toLowerCase();

/// 入力した値を数にする（全角の数字・カンマ・前後の空白を許す）。読めなければnull。
num? parseMetricInput(String text) {
  var t = unicode.nfkc(text).trim().replaceAll('−', '-').replaceAll('ー', '-');
  // カンマは3桁ごとの区切りだけを認める（「1,5」を15と読まない）。
  if (t.contains(',')) {
    if (!RegExp(r'^[+-]?\d{1,3}(,\d{3})+(\.\d*)?$').hasMatch(t)) return null;
    t = t.replaceAll(',', '');
  }
  if (!RegExp(r'^[+-]?(\d+(\.\d*)?|\.\d+)$').hasMatch(t)) return null;
  final v = num.parse(t);
  return v is double && v == v.truncateToDouble() && v.abs() < 1e15
      ? v.toInt()
      : v;
}

/// 1つの数字。[direction]は増やしたい（up）か減らしたい（down）か。[target]は目標値、[targetOn]は目標日（目標日には目標値が要る）。
class Metric {
  const Metric({
    required this.id,
    required this.name,
    required this.direction,
    this.unit,
    this.target,
    this.targetOn,
  });

  /// 数字のID。新しく足す数字（まだ本体が記録していない）ではnull。
  final String? id;
  final String name, direction;
  final String? unit, targetOn;
  final num? target;

  bool get up => direction == 'up';

  /// 依頼で送る形（本体のproject-metricsの`metrics`の1件）。
  Map<String, dynamic> toRequest() => {
    'id': ?id,
    'name': name,
    'unit': unit,
    'direction': direction,
    'target': target,
    'target_on': targetOn,
  };

  @override
  bool operator ==(Object other) =>
      other is Metric &&
      other.id == id &&
      other.name == name &&
      other.unit == unit &&
      other.direction == direction &&
      other.target == target &&
      other.targetOn == targetOn;

  @override
  int get hashCode => Object.hash(id, name, unit, direction, target, targetOn);

  /// 記録の1件。形が合わなければnull（本体のmetricSchemaと同じ。単位・目標値・目標日は、ないときは欄ごと書かない）。
  static Metric? tryParse(Object? raw) {
    if (raw is! Map ||
        raw.keys.any(
          (k) => !const [
            'id',
            'name',
            'unit',
            'direction',
            'target',
            'target_on',
          ].contains(k),
        ) ||
        raw['id'] is! String ||
        !metricIdPattern.hasMatch(raw['id']) ||
        !validMetricName(raw['name']) ||
        (raw.containsKey('unit') && !validMetricUnit(raw['unit'])) ||
        !const ['up', 'down'].contains(raw['direction']) ||
        (raw.containsKey('target') && !validMetricNumber(raw['target'])) ||
        (raw.containsKey('target_on') &&
            (!validScheduleDate(raw['target_on']) ||
                !raw.containsKey('target')))) {
      return null;
    }
    return Metric(
      id: raw['id'] as String,
      name: raw['name'] as String,
      unit: raw['unit'] as String?,
      direction: raw['direction'] as String,
      target: raw['target'] as num?,
      targetOn: raw['target_on'] as String?,
    );
  }
}

/// プロジェクトに今効いている数字の並び（本体の`90_system/project-metrics/PMT-*.json`の最後の記録）。
class ProjectMetrics {
  const ProjectMetrics({
    required this.recordId,
    required this.projectId,
    required this.metrics,
    required this.changedAt,
  });

  /// 記録のID。並びを変える依頼は、このIDを確かめた並び（`base`）として送る。
  final String recordId;
  final String projectId;
  final List<Metric> metrics;
  final DateTime changedAt;
}

/// [seen]の並びを見て書いた[next]を、その後に別の端末などで変わった今の並び[now]に合わせる（[rebaseRows]）。
List<Metric> rebaseMetrics(
  List<Metric> seen,
  List<Metric> next,
  List<Metric> now,
) => rebaseRows(
  seen,
  next,
  now,
  idOf: (m) => m.id,
  same: (a, b) => a == b,
  merge: (m, before, latest) {
    final target = rebaseValue(before.target, m.target, latest.target),
        on = rebaseValue(before.targetOn, m.targetOn, latest.targetOn);
    // 目標日だけは残せないので、目標値がなくなっていたら、手元で書いた組にする。
    final lost = target == null && on != null;
    return Metric(
      id: m.id,
      name: rebaseValue(before.name, m.name, latest.name),
      unit: rebaseValue(before.unit, m.unit, latest.unit),
      direction: rebaseValue(before.direction, m.direction, latest.direction),
      target: lost ? m.target : target,
      targetOn: lost ? m.targetOn : on,
    );
  },
  fresh: (m) => Metric(
    id: null,
    name: m.name,
    unit: m.unit,
    direction: m.direction,
    target: m.target,
    targetOn: m.targetOn,
  ),
);

/// 値の記録1件（本体の`90_system/metric-values/MVAL-*.json`）。[value]がnullならその日の値を取り消した記録。
class MetricValue {
  const MetricValue({
    required this.id,
    required this.projectId,
    required this.metric,
    required this.on,
    required this.value,
    this.note,
  });

  final String id, projectId, metric, on;
  final num? value;
  final String? note;
}

/// 1つの値。
typedef MetricPoint = ({String on, num value, String? note});

/// 数字の値を日付の古い順に返す（同じ日は後の記録が効き、取り消した日は除く。本体のmetricSeriesと同じ）。[values]はIDの順。
List<MetricPoint> metricSeries(Iterable<MetricValue> values, String metricId) {
  final days = <String, MetricValue>{};
  for (final v in values) {
    if (v.metric == metricId) days[v.on] = v;
  }
  final points = [
    for (final v in days.values)
      if (v.value != null) (on: v.on, value: v.value!, note: v.note),
  ]..sort((a, b) => a.on.compareTo(b.on));
  return points;
}

int _dayNumber(String date) =>
    DateTime.parse('${date}T00:00:00Z').millisecondsSinceEpoch ~/ 86400000;

/// 数字のまとめ（本体のMetricSummaryと同じ）。
class MetricSummary {
  const MetricSummary({
    required this.metric,
    required this.current,
    required this.change,
    required this.remaining,
    required this.reached,
    required this.projectedOn,
    required this.onTrack,
    required this.daysSince,
    required this.stale,
    required this.series,
    this.changeDays = metricChangeDays,
  });

  final Metric metric;

  /// 最後に記録した値。まだなければnull。
  final MetricPoint? current;

  /// [changeDays]日前（その日以前の最後の値。その2倍の日数まで）からの変化。比べる値がなければnull。
  final num? change;

  /// 目標値までの残り（届いていれば0）。目標値がなければnull。
  final num? remaining;
  final bool reached;

  /// 今の進み方のまま進んだときに目標値に届く日。
  final String? projectedOn;

  /// 目標日に届く見込みか（目標日がない・進み方が分からなければnull。進み方が逆向きか止まっていればfalse）。
  final bool? onTrack;

  /// 最後の値から今日までの日数。まだ記録していなければnull。
  final int? daysSince;

  /// 長く記録していない。
  final bool stale;

  /// 値の推移（古い順）。
  final List<MetricPoint> series;
  final int changeDays;

  /// 最近の変化（「7日で+3」）。比べる値がなければnull。
  String? get changeText => switch (change) {
    null => null,
    final ch =>
      '$changeDays日で${ch > 0
          ? '+'
          : ch < 0
          ? '−'
          : '±'}${metricNumber(ch.abs())}',
  };

  /// 目標に届いたか、目標日に届きそうか。分からなければnull。
  String? get outlook => outlookText((date) => date);

  /// [outlook]の文。[day]は、届きそうな日の書き方。
  String? outlookText(String Function(String date) day) => reached
      ? '目標に届きました'
      : onTrack == true
      ? '目標日に届く見込み'
      : onTrack == false
      ? '今の進み方では目標日に届かない見込み${projectedOn == null ? '' : '（${day(projectedOn!)}ごろ）'}'
      : null;

  /// 目標までの進み具合（0〜1）。増やしたい数字は目標に対する今の値、減らしたい数字は初めの値から目標までのうち進んだ分。
  /// 目標がない・割合で表せないときはnull。
  double? get progress {
    final c = current?.value, t = metric.target;
    if (c == null || t == null) return null;
    if (reached) return 1;
    final double ratio;
    if (metric.up) {
      if (t <= 0) return null;
      ratio = c / t;
    } else {
      final first = series.first.value;
      if (first <= t) return null;
      ratio = (first - c) / (first - t);
    }
    return ratio.clamp(0, 1).toDouble();
  }

  /// まとめの1行（本体のmetricSummaryLabelと同じ）。
  String get label {
    final c = current, unit = metric.unit ?? '', name = metric.name;
    if (c == null) return '$name: まだ記録なし';
    final t = metric.target;
    return [
      '$name ${metricNumber(c.value)}${t != null ? '/${metricNumber(t)}' : ''}$unit',
      if (changeText case final text?) '（$text）',
      if (outlook case final text?) '・$text',
    ].join();
  }
}

/// 数字のまとめ。[today]はYYYY-MM-DD、[definedOn]は数字を置いた日（まだ記録のない数字の古さに使う）。本体のmetricSummaryと同じ計算。
MetricSummary metricSummary(
  Metric metric,
  List<MetricPoint> series,
  String today, {
  String? definedOn,
  int changeDays = metricChangeDays,
  int trendDays = metricTrendDays,
  int staleDays = metricStaleDays,
}) {
  final current = series.isEmpty ? null : series.last;
  final sign = metric.up ? 1 : -1, target = metric.target;
  final before = current == null
      ? null
      // 比べる値は[changeDays]日前（その日以前の最後の値）。その2倍より前の値しかなければ示さない（本体と同じ）。
      : series
            .where(
              (p) =>
                  p.on.compareTo(addScheduleDays(today, -changeDays)) <= 0 &&
                  p.on.compareTo(addScheduleDays(today, -2 * changeDays)) >= 0,
            )
            .lastOrNull;
  final change = current != null && before != null && before.on != current.on
      ? current.value - before.value
      : null;
  final reached =
      current != null && target != null && sign * (current.value - target) >= 0;
  final remaining = target == null || current == null
      ? null
      : reached
      ? 0
      : (target - current.value).abs();
  String? projectedOn;
  var trend = false;
  if (current != null && target != null && !reached) {
    final from = addScheduleDays(current.on, -trendDays);
    final first = series.where((p) => p.on.compareTo(from) >= 0).firstOrNull;
    final days = first == null
        ? 0
        : _dayNumber(current.on) - _dayNumber(first.on);
    // 直近の値が1つだけなら進み方が分からないので、見込みを示さない。
    trend = days > 0;
    final rate = first != null && days > 0
        ? (current.value - first.value) / days
        : 0;
    // 2099年より先になる見込みは示さない（届かない見込みとして扱う。日付として書けないため。本体と同じ）。
    final ahead = sign * rate > 0
        ? (target - current.value).abs() / rate.abs()
        : double.infinity;
    if (ahead.isFinite &&
        ahead < 1e7 &&
        _dayNumber(current.on) + ahead.ceil() <= _dayNumber(metricLastDay)) {
      projectedOn = addScheduleDays(current.on, ahead.ceil());
    }
  }
  // 進み方が目標と逆向き・止まっているなら届かない見込み。進み方が分からなければnull。
  final bool? onTrack = metric.targetOn == null
      ? null
      : reached
      ? true
      : projectedOn != null
      ? projectedOn.compareTo(metric.targetOn!) <= 0
      : trend
      ? false
      : null;
  final daysSince = current == null
      ? null
      : _dayNumber(today) - _dayNumber(current.on);
  final stale = daysSince == null
      ? definedOn != null &&
            _dayNumber(today) - _dayNumber(definedOn) >= staleDays
      : daysSince >= staleDays;
  return MetricSummary(
    metric: metric,
    current: current,
    change: change,
    remaining: remaining,
    reached: reached,
    projectedOn: projectedOn,
    onTrack: onTrack,
    daysSince: daysSince,
    stale: stale,
    series: series,
    changeDays: changeDays,
  );
}

/// 本人が打った値を、書く欄へ戻す形（丸めない。そのまま打てない形になる値だけ[metricNumber]）。
String metricInput(num value) {
  final text = '$value';
  return parseMetricInput(text) == value ? text : metricNumber(value);
}

/// 値を示す形（整数はそのまま、小数は2桁まで。本体のmetricNumberと同じ）。
String metricNumber(num value) {
  // JavaScriptのMath.roundと同じく、ちょうど半分は大きいほうへ丸める。
  final rounded = (value * 100 + 0.5).floor() / 100;
  if (rounded == rounded.truncateToDouble()) {
    return rounded.toInt().toString();
  }
  return rounded
      .toStringAsFixed(2)
      .replaceAll(RegExp(r'0+$'), '')
      .replaceAll(RegExp(r'\.$'), '');
}
