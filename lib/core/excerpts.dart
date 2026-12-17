import 'package:unorm_dart/unorm_dart.dart' as unicode;

/// 記録の抜き書き（本体のrecord-excerpts）。本人がメモ・作業要約の本文から選んだ数文を、元の記録の場所とひとこと付きで残す。
/// 抜き書きは元の記録の本文（最新の訂正か元の入力）にそのまま含まれる文だけを本体が受け付ける（空白と改行の違いは同じとみなす）。
/// 後から訂正されて最新の本文に見つからなくなった抜き書きは、消さずに「元の文が変わった」と示す。

/// 抜き書き・ひとことの文字数の上限と、抜き書きに要る字・数字の数（本体と同じ。本体の`intake-features.json`の`record_excerpts`で上書きする）。
const excerptQuoteChars = 600;
const excerptNoteChars = 80;
const excerptMinLetters = 2;

final excerptIdPattern = RegExp(r'^EXC-[0-9A-HJKMNP-TV-Z]{26}$');

/// 本体のcollapseSpacesと同じ。空白の違い（改行のつなぎ方）を同じとみなす形。
String collapseSpaces(String text) =>
    text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// 抜き書きが本文にそのまま含まれるか（本体のquoteInと同じ。空白と改行の違いは同じとみなし、Unicodeの合成をそろえる）。
bool quoteIn(String text, String quote) {
  final q = collapseSpaces(unicode.nfc(quote));
  return q.isNotEmpty && collapseSpaces(unicode.nfc(text)).contains(q);
}

/// 抜き書きとして送れるか（本体のexcerptQuoteSchemaと同じ規則。前後の空白なし・上限まで・字か数字を[minLetters]文字以上・制御文字なし）。
bool validExcerptQuote(
  Object? value, {
  int max = excerptQuoteChars,
  int minLetters = excerptMinLetters,
}) =>
    value is String &&
    value.isNotEmpty &&
    value.trim() == value &&
    value.runes.length <= max &&
    RegExp(r'[\p{L}\p{N}]', unicode: true).allMatches(value).length >=
        minLetters &&
    !RegExp(r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]').hasMatch(value);

/// ひとことして送れるか（本体のexcerptNoteSchemaと同じ1行の規則）。
bool validExcerptNote(Object? value, [int max = excerptNoteChars]) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= max &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value) &&
    value.trim() == value;

/// 入力した抜き書き・ひとことを送る形に整える（前後の空白を除き、NFCにする）。
String normalizeExcerptText(String value) => unicode.nfc(value).trim();

/// 抜き書きの記録1件。[action]がaddなら抜き書きを足した記録、removeなら[removes]の抜き書きを外した記録。
class RecordExcerpt {
  const RecordExcerpt({
    required this.id,
    required this.action,
    required this.inputId,
    required this.createdAt,
    this.quote,
    this.note,
    this.project,
    this.removes,
  });

  final String id, action, inputId;
  final String? quote, note, project, removes;
  final DateTime createdAt;
}

/// 外していない抜き書き（ID → 足した記録）。本体のactiveExcerptsと同じ。
Map<String, RecordExcerpt> activeExcerpts(Iterable<RecordExcerpt> records) {
  final removed = {
    for (final r in records)
      if (r.action == 'remove') r.removes,
  };
  final sorted = records.toList()..sort((a, b) => a.id.compareTo(b.id));
  return {
    for (final r in sorted)
      if (r.action == 'add' && !removed.contains(r.id)) r.id: r,
  };
}

/// 抜き書きを1行にした形（一覧に使う）。
String excerptLine(String quote, [int max = 200]) {
  final line = collapseSpaces(quote), runes = line.runes.toList();
  return runes.length > max
      ? '${String.fromCharCodes(runes.take(max - 1))}…'
      : line;
}
