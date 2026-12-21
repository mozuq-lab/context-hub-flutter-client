import 'package:unorm_dart/unorm_dart.dart' as unicode;

/// メモに本人が書いた #タグ。本体の`packages/core/src/tags.ts`と同じ規則で、モデルを使わずに本文から拾う。
/// 規則を変えるときは、本体と同じ試験データ（`vendor/context-hub/packages/core/test/fixtures/tag-cases.json`）で確かめる。
///
/// - 本文をNFKCにそろえてから探す（全角の＃・英数字も拾う）。
/// - 行頭か空白の直後の # に続く、文字・数字・結合文字・_・-・/ の並び。文字を含まない並び（#1、#2026 など）は拾わない。
/// - 見出し（# の後に空白）、## のように # が続くもの、コードブロック（``` と ~~~）・インラインコード・URLの中は拾わない。
/// - 前後の / は除き、// は / にそろえる。[tagMaxChars]文字を超えるものは拾わない。
/// - 比べるときはさらに小文字にそろえる（[tagKey]）。#仕事/会議 は #仕事 で引いたときにも含める（[tagMatches]）。
const tagMaxChars = 50;

final _fence = RegExp(r'^(?: {0,3})(`{3,}|~{3,})');
final _tag = RegExp(r'(^|\s)#([\p{L}\p{N}\p{M}_\-/]+)', unicode: true);
final _tagChar = RegExp(r'^[\p{L}\p{N}\p{M}_\-/]$', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);
final _inlineCode = RegExp(r'`+[^`]*`+');

/// インラインコード・URLの置き換え先。タグに使わず空白でもない文字にし、置き換えた直後の # を拾わない（本体と同じ）。
const _hidden = '\uFFFC';

/// NFKCで # になる文字（＃・﹟）。どれもなければタグはないので、そろえる前に飛ばす。
final _hashes = RegExp('[#＃﹟]');
final _url = RegExp(r'\b[a-z][a-z0-9+.-]*://\S+', caseSensitive: false);

/// コードブロックの行を空にし、インラインコード・URLを空白に置き換える（タグと [[ ]] リンクを拾う本文。本体の`visibleText`と同じ）。
String visibleText(String text) {
  final result = <String>[];
  String? fence;
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final m = _fence.firstMatch(line);
    if (fence != null) {
      // 開いたときと同じ文字で、同じ長さ以上の並びだけで閉じる。
      final close = m?.group(1);
      if (close != null &&
          close[0] == fence[0] &&
          close.length >= fence.length &&
          line.trim() == close) {
        fence = null;
      }
      result.add('');
      continue;
    }
    // バッククォートのフェンスは、後ろの説明にバッククォートがあればフェンスにしない（```js``` のような行内のコード）。
    if (m != null &&
        !(m.group(1)![0] == '`' && line.substring(m.end).contains('`'))) {
      fence = m.group(1);
      result.add('');
      continue;
    }
    result.add(line.replaceAll(_inlineCode, _hidden).replaceAll(_url, _hidden));
  }
  return result.join('\n');
}

/// 拾ったタグの表記をそろえる。タグにならなければnull。
String? _cleanTag(String raw) {
  final tag = raw
      .replaceAll(RegExp(r'/{2,}'), '/')
      .replaceAll(RegExp(r'^/+|/+$'), '');
  if (tag.isEmpty || tag.runes.length > tagMaxChars) return null;
  if (!_letter.hasMatch(tag)) return null;
  return tag;
}

/// 比べるためのタグの形（NFKCと小文字。# は付けない）。本体（JavaScriptのtoLowerCase）と同じ結果になるよう、
/// 違いの出る2つ（İ は i に、語末のシグマ ς は σ に）をそろえる。
String tagKey(String tag) =>
    unicode.nfkc(tag).replaceAll('İ', 'i').toLowerCase().replaceAll('ς', 'σ');

/// 本文から #タグ を、出てきた順に拾う（同じタグは最初の書き方を1つだけ。# は付けない）。
List<String> extractTags(String text) {
  if (!_hashes.hasMatch(text)) return const [];
  final visible = visibleText(unicode.nfkc(text));
  final seen = <String>{}, result = <String>[];
  for (final m in _tag.allMatches(visible)) {
    final tag = _cleanTag(m.group(2)!);
    if (tag == null || !seen.add(tagKey(tag))) continue;
    result.add(tag);
  }
  return result;
}

/// 本人が入力したタグ（# は付けても付けなくてもよい）を比べる形にする。タグにならなければnull。
String? parseTagQuery(String value) {
  final trimmed = unicode.nfkc(value).trim().replaceFirst(RegExp(r'^#'), '');
  if (trimmed.isEmpty ||
      !trimmed.runes.every((r) => _tagChar.hasMatch(String.fromCharCode(r)))) {
    return null;
  }
  final tag = _cleanTag(trimmed);
  return tag == null ? null : tagKey(tag);
}

/// タグ（[tagKey]の形）が、引いたタグ（同じ形）か、その下の入れ子（#仕事 に対する #仕事/会議）に当たるか。
bool tagMatches(String key, String query) =>
    key == query || key.startsWith('$query/');

/// 本文に[query]（[tagKey]の形）に当たるタグがあるか。
bool hasTag(String text, String query) =>
    extractTags(text).any((t) => tagMatches(tagKey(t), query));

/// 書いている途中の本文で、カーソルの直前にある書きかけのタグ。[start]は # の位置、[prefix]は # の後に書いた部分。
/// 書きかけのタグがなければnull（# の前が行頭か空白でない、コードの中かは問わない）。
({int start, String prefix})? partialTagAt(String text, int cursor) {
  if (cursor < 0 || cursor > text.length) return null;
  var i = cursor;
  while (i > 0) {
    // 拡張平面の文字（サロゲートペア）は2単位まとめて確かめる。
    final pair =
        i > 1 &&
        (text.codeUnitAt(i - 1) & 0xFC00) == 0xDC00 &&
        (text.codeUnitAt(i - 2) & 0xFC00) == 0xD800;
    final from = pair ? i - 2 : i - 1;
    if (!_tagChar.hasMatch(text.substring(from, i))) break;
    i = from;
  }
  if (i == 0 || text[i - 1] != '#' && text[i - 1] != '＃') return null;
  final hash = i - 1;
  if (hash > 0 && !RegExp(r'\s').hasMatch(text[hash - 1])) return null;
  return (start: hash, prefix: text.substring(i, cursor));
}

/// 本体が書くタグの一覧（`90_system/tags.json`）の1行。
class TagRow {
  const TagRow({
    required this.tag,
    required this.key,
    required this.count,
    required this.lastAt,
  });

  /// 書き方（# は付けない）と比べる形。
  final String tag, key;

  /// このタグを本文に含む記録の数（すべての記録。アプリが読み込んだ分とは限らない）。
  final int count;
  final DateTime lastAt;
}

/// 本体が書くタグの一覧（`90_system/tags.json`）。[tags]は最後に使った日の新しい順。
class TagIndex {
  const TagIndex({
    required this.generatedAt,
    required this.records,
    required this.omitted,
    required this.tags,
  });
  final DateTime generatedAt;

  /// タグを含む記録の数と、一覧に載せなかったタグの数。
  final int records, omitted;
  final List<TagRow> tags;
}
