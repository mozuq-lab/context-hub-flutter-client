/// アプリで起きた想定外のエラー1件（同じ場所で続けて起きたものは1件にまとめる）。
///
/// エラーの文には、読み取りに失敗したメモの本文の一部が入ることがあるため、文は持たない。
/// 持つのは、エラーの種類（Dartの型の名前）・コードの場所・画面の種類・版・OS・日時・回数だけ。
class ErrorEntry {
  ErrorEntry({
    required this.type,
    required this.places,
    required this.screen,
    required this.version,
    required this.os,
    required this.first,
    required this.last,
    this.count = 1,
  });

  /// [error]と[stack]から作る。文（`toString()`）は読まない。
  factory ErrorEntry.of(
    Object error,
    StackTrace? stack, {
    required String page,
    required String version,
    required String os,
    required DateTime at,
  }) => ErrorEntry(
    type: errorType(error),
    places: errorPlaces(stack),
    screen: errorScreen(page),
    version: version,
    os: _line(os, osChars),
    first: at.toUtc(),
    last: at.toUtc(),
  );

  /// エラーの種類。
  final String type;

  /// 起きた場所（`lib/ui/app.dart:120 _HubShellState.build`の形。内側から）。
  final List<String> places;

  /// 開いていた画面の種類（`home`・`project`など。プロジェクトや人のIDは含めない）。
  final String screen;
  final String version, os;
  final DateTime first, last;
  final int count;

  static const osChars = 80;

  /// 同じ版で、同じ種類のエラーが同じ場所で起きたか。
  bool same(ErrorEntry other) =>
      type == other.type &&
      version == other.version &&
      places.length == other.places.length &&
      places.indexed.every((e) => e.$2 == other.places[e.$1]);

  /// 続けて起きた分[next]を足す。画面とOSは新しい方にする。
  ErrorEntry merge(ErrorEntry next) => ErrorEntry(
    type: type,
    places: places,
    screen: next.screen,
    version: version,
    os: next.os,
    first: first.isBefore(next.first) ? first : next.first,
    last: last.isAfter(next.last) ? last : next.last,
    count: (count + next.count).clamp(1, maxCount),
  );

  static const maxCount = 999999;

  Map<String, Object> toJson() => {
    'type': type,
    'places': places,
    'screen': screen,
    'version': version,
    'os': os,
    'first': first.toIso8601String(),
    'last': last.toIso8601String(),
    'count': count,
  };

  /// 端末に残した形を読む。形が違えばnull。
  static ErrorEntry? fromJson(Object? value) {
    if (value
        case {
          'type': final String type,
          'places': final List<Object?> places,
          'screen': final String screen,
          'version': final String version,
          'os': final String os,
          'first': final String first,
          'last': final String last,
          'count': final int count,
        }
        when count > 0 && places.every((p) => p is String)) {
      final a = DateTime.tryParse(first), b = DateTime.tryParse(last);
      if (a == null || b == null) return null;
      return ErrorEntry(
        type: type,
        places: places.cast<String>(),
        screen: screen,
        version: version,
        os: os,
        first: a.toUtc(),
        last: b.toUtc(),
        count: count,
      );
    }
    return null;
  }
}

/// 1行・[max]文字までにする。
String _line(String value, int max) {
  final line = value.replaceAll(RegExp(r'\s+'), ' ').trim();
  return line.runes.length > max
      ? String.fromCharCodes(line.runes.take(max))
      : line;
}

/// エラーの種類（Dartの型の名前）。
String errorType(Object error) => _line('${error.runtimeType}', 80);

/// 画面の種類。`project:ID`・`person:ID`・`shelf:ID`は、IDを落として種類だけにする。
String errorScreen(String page) {
  final kind = page.split(':').first;
  return RegExp(r'^[a-z]{1,20}$').hasMatch(kind) ? kind : 'unknown';
}

/// 1件に残す場所の数。
const errorPlaceLimit = 6;

const _package = 'context_hub_client';

/// 呼び出しの1行（`#1      _Foo.bar (package:…/foo.dart:12:3)`）。
final _frame = RegExp(
  r'^#\d+\s+(.+?) \((?:package:([a-z0-9_]+)/([A-Za-z0-9_./-]+\.dart)|(dart:[a-z_./-]+))(?::(\d+))?(?::\d+)?\)$',
);

/// 呼び出しの記録から、コードの場所だけを取り出す。
///
/// パッケージとDartの標準の場所だけを使い、端末のファイルのパスやほかの行は捨てる。アプリのコードを先に選び、
/// なければ（Flutterの中だけで起きたとき）全体の内側から選ぶ。
List<String> errorPlaces(StackTrace? stack) {
  if (stack == null) return const [];
  final own = <String>[], all = <String>[];
  for (final line in '$stack'.split('\n')) {
    final m = _frame.firstMatch(line.trimRight());
    if (m == null) continue;
    final package = m[2],
        file = package == null
            ? m[4]!
            : package == _package
            ? 'lib/${m[3]}'
            : '$package/${m[3]}',
        place = _line('$file${m[5] == null ? '' : ':${m[5]}'} ${m[1]}', 160);
    if (package == _package && own.length < errorPlaceLimit) own.add(place);
    if (all.length < errorPlaceLimit) all.add(place);
  }
  return List.unmodifiable(own.isEmpty ? all : own);
}

/// Issueなどに貼れる報告の文面。[screenLabel]は画面の種類を画面の題名にする。[time]は日時の表示。
String errorReport(
  List<ErrorEntry> entries, {
  required String version,
  required String os,
  required String Function(String screen) screenLabel,
  required String Function(DateTime at) time,
  List<String> notes = const [],
}) => [
  '## 起きたこと',
  '',
  '（何をしたときに、どうなったかを書いてください）',
  '',
  '## 環境',
  '',
  '- アプリ: $version',
  '- OS: ${_line(os, ErrorEntry.osChars)}',
  for (final n in notes) '- $n',
  '',
  '## 不具合の記録',
  '',
  if (entries.isEmpty) '記録はありません。',
  for (final e in entries) ...[
    '- ${time(e.last)} `${e.type}`（${screenLabel(e.screen)}・${e.count}回'
        '${e.version == version ? '' : '・アプリ ${e.version}'}）',
    for (final p in e.places) '  - `$p`',
  ],
  '',
].join('\n');
