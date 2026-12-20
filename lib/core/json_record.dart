import 'dart:convert';

import 'models.dart';
import 'parser.dart';

/// 記録ファイルの形が違ったときの例外。[field]は形の違った欄の道筋（`latest.items[2].key`のように書く。
/// 記録そのものが読めないときは空）。
class RecordFormatException extends FormatException {
  const RecordFormatException(this.field, String message) : super(message);

  final String field;

  @override
  String toString() =>
      field.isEmpty ? '記録の形が違います: $message' : '記録の形が違います: $field（$message）';
}

/// 本体が書く記録・一覧（JSON）の形を確かめながら読む小さな読み手。
///
/// 読み取りの関数（[str]・[integer]・[date]など）は、欄の形が違えば、どの欄かを添えた
/// [RecordFormatException]を投げる。壊れた記録をどう扱うか（その記録だけ飛ばす・一覧全体を捨てる・
/// 注意を出す）は呼び出し元が決める。読み手は投げるだけで、注意も記録も残さない。
///
/// 欄が`null`のときは「ない」として扱う（本体は書かない欄を省くことも`null`で書くこともあるため）。
/// `opt`で始まる関数は、ないときに`null`を返し、あるときは同じ確かめをする。
/// このアプリの知らない欄は確かめない（本体が後から足した欄で読めなくならないようにする）。
class JsonRecord {
  JsonRecord(this.raw, [this.path = '']);

  /// JSONの本文を読み、オブジェクトでなければ投げる。
  factory JsonRecord.decode(String source) {
    final Object? value;
    try {
      value = jsonDecode(source);
    } on FormatException {
      throw const RecordFormatException('', 'JSONとして読めません');
    }
    if (value is! Map) {
      throw const RecordFormatException('', 'オブジェクトではありません');
    }
    return JsonRecord(value);
  }

  /// JSONの本文を読み、`schema_version`が[version]であることも確かめる。
  /// 新しい形式（このアプリより新しい本体）を区別したいときは、[JsonRecord.decode]の後に
  /// `newerSchema(record.raw)`を確かめてから[requireVersion]を呼ぶ。
  factory JsonRecord.versioned(String source, [int version = 1]) =>
      JsonRecord.decode(source)..requireVersion(version);

  /// 読んでいるオブジェクト。読み手で表せない確かめ（欄があるかどうかなど）に使う。
  final Map<dynamic, dynamic> raw;

  /// この記録の道筋（入れ子の記録なら`latest.items[2]`。いちばん外側なら空）。
  final String path;

  String _at(String key) => path.isEmpty ? key : '$path.$key';

  /// [key]の欄の形が違うとして投げる。
  Never fail(String key, [String why = '値が違います']) =>
      throw RecordFormatException(_at(key), why);

  /// [ok]でなければ、[key]の欄の形が違うとして投げる（読み手の関数で表せない確かめに使う）。
  void check(String key, bool ok, [String why = '値が違います']) {
    if (!ok) fail(key, why);
  }

  /// 欄の値をそのまま返す（確かめない）。
  Object? operator [](String key) => raw[key];

  /// 欄があるか（`null`はないとみなす）。
  bool has(String key) => raw[key] != null;

  /// `schema_version`が[version]であることを確かめる。
  void requireVersion(int version) {
    if (raw['schema_version'] != version) {
      fail('schema_version', '$versionではありません');
    }
  }

  /// 文字列の欄。[nonEmpty]は空文字を、[nonBlank]は空白だけの文字列も認めない。[pattern]は全体の形。
  String str(
    String key, {
    RegExp? pattern,
    bool nonEmpty = false,
    bool nonBlank = false,
  }) {
    final v = raw[key];
    if (v is! String) fail(key, '文字列ではありません');
    if ((nonEmpty || nonBlank) && v.isEmpty) fail(key, '空です');
    if (nonBlank && v.trim().isEmpty) fail(key, '空白だけです');
    if (pattern != null && !pattern.hasMatch(v)) fail(key, '形が違います');
    return v;
  }

  /// [str]と同じだが、ないときは`null`。
  String? optStr(
    String key, {
    RegExp? pattern,
    bool nonEmpty = false,
    bool nonBlank = false,
  }) => has(key)
      ? str(key, pattern: pattern, nonEmpty: nonEmpty, nonBlank: nonBlank)
      : null;

  /// [values]のどれかである文字列の欄。
  String oneOf(String key, Iterable<String> values) {
    final v = raw[key];
    if (v is! String || !values.contains(v)) fail(key, '決まった値ではありません');
    return v;
  }

  /// 真偽値の欄。
  bool boolean(String key) {
    final v = raw[key];
    if (v is! bool) fail(key, '真偽値ではありません');
    return v;
  }

  /// 整数の欄（[min]・[max]を含む範囲）。
  int integer(String key, {int? min, int? max}) {
    final v = raw[key];
    if (v is! int) fail(key, '整数ではありません');
    if ((min != null && v < min) || (max != null && v > max)) {
      fail(key, '範囲の外です');
    }
    return v;
  }

  /// [integer]と同じだが、ないときは`null`。
  int? optInt(String key, {int? min, int? max}) =>
      has(key) ? integer(key, min: min, max: max) : null;

  /// 時差付きのISO 8601の日時の欄（`timestamp`と同じ規則）。
  DateTime time(String key) {
    final v = timestamp(raw[key]);
    if (v == null) fail(key, '日時ではありません');
    return v;
  }

  /// [time]と同じだが、ないときは`null`。
  DateTime? optTime(String key) => has(key) ? time(key) : null;

  /// `YYYY-MM-DD`の日付の欄（`validScheduleDate`と同じ規則）。
  String date(String key) {
    final v = raw[key];
    if (!validScheduleDate(v)) fail(key, '日付ではありません');
    return v as String;
  }

  /// [date]と同じだが、ないときは`null`。
  String? optDate(String key) => has(key) ? date(key) : null;

  /// 配列の欄（[max]件まで。[nonEmpty]は空を認めない）。中身は確かめない。
  List<Object?> list(String key, {int? max, bool nonEmpty = false}) {
    final v = raw[key];
    if (v is! List) fail(key, '配列ではありません');
    if (nonEmpty && v.isEmpty) fail(key, '空です');
    if (max != null && v.length > max) fail(key, '$max件を超えています');
    return v;
  }

  /// オブジェクトの配列の欄。どれかがオブジェクトでなければ投げる。
  List<JsonRecord> records(String key, {int? max, bool nonEmpty = false}) {
    final rows = list(key, max: max, nonEmpty: nonEmpty);
    return [
      for (var i = 0; i < rows.length; i++)
        if (rows[i] case final Map row)
          JsonRecord(row, '${_at(key)}[$i]')
        else
          fail('$key[$i]', 'オブジェクトではありません'),
    ];
  }

  /// オブジェクトの欄。
  JsonRecord record(String key) {
    final v = raw[key];
    if (v is! Map) fail(key, 'オブジェクトではありません');
    return JsonRecord(v, _at(key));
  }

  /// [record]と同じだが、ないときは`null`。
  JsonRecord? optRecord(String key) => has(key) ? record(key) : null;
}
