import 'dart:convert';

import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'json_record.dart';
import 'parser.dart' show inputIdPattern;
import 'tags.dart' show visibleText;

/// メモの [[ ]] リンク（本体の`packages/core/src/record-links.ts`）。
/// メモ・作業要約の本文に本人が書いた`[[先]]`・`[[先|表示名]]`・`[[先#見出し]]`を、本体がモデルを使わずに拾い、
/// 記録・アイデア・プロジェクト・人へ解決して`90_system/record-links.json`に書く。アプリはその一覧を読み、
/// 記録の画面の「この記録を指しているメモ」（逆リンク）と、プロジェクト・人の画面の「[[ ]] で指しているメモ」を出す。
/// 本文の表示では、[[ ]] を取得済みの記録・アイデア・プロジェクト・人への内部リンクに置き換える（解決は一覧の結果に従う）。
/// 拾い方と名前の比べ方は本体と同じ規則で、本体の規則の例（`rule-cases.json`の`record-link-*`）で突き合わせる。

/// 本体が書く一覧の置き場。
const recordLinksPath = '90_system/record-links.json';

/// 1つのリンクの先の文字数の上限（これより長いものは拾わない）。
const linkTargetChars = 200;

/// リンクの先の種類（記録・アイデア・プロジェクト・人）。
const recordLinkKinds = ['input', 'idea', 'project', 'person'];

/// 本文から拾った1つのリンク。
typedef ParsedLink = ({String target, String? heading, String? alias});

final _link = RegExp(r'(!?)\[\[([^\[\]\n\r]+?)\]\]');

/// 本文から [[ ]] リンクを出てきた順に拾う（同じ書き方は1つ）。本体の`parseLinks`と同じ。
List<ParsedLink> parseLinks(String text) {
  if (!text.contains('[[')) return const [];
  final result = <ParsedLink>[], seen = <String>{};
  for (final m in _link.allMatches(visibleText(text))) {
    if (m.group(1)!.isNotEmpty) continue;
    final inner = m.group(2)!, bar = inner.indexOf('|');
    final body = bar < 0 ? inner : inner.substring(0, bar);
    final aliasText = bar < 0 ? null : inner.substring(bar + 1).trim();
    final hash = body.indexOf('#');
    final target = (hash < 0 ? body : body.substring(0, hash)).trim();
    final headingText = hash < 0 ? null : body.substring(hash + 1).trim();
    if (target.isEmpty || target.runes.length > linkTargetChars) continue;
    final ParsedLink link = (
      target: target,
      heading: headingText == null || headingText.isEmpty ? null : headingText,
      alias: aliasText == null || aliasText.isEmpty ? null : aliasText,
    );
    if (!seen.add(jsonEncode([link.target, link.heading, link.alias]))) {
      continue;
    }
    result.add(link);
  }
  return result;
}

final _spaces = RegExp(r'\s+', unicode: true);

/// 名前を比べる形（NFKC・小文字・前後の空白を除き、続く空白を1つに）。本体の`linkKey`と同じ。
String linkKey(String name) => unicode
    .nfkc(name)
    .replaceAll('İ', 'i')
    .toLowerCase()
    .replaceAll('ς', 'σ')
    .replaceAll(_spaces, ' ')
    .trim();

final _inputName = RegExp(
  r'^(?:\d{4}-\d{2}-\d{2}_)?(IN-[0-9A-HJKMNP-TV-Z]{26})$',
);
final _ideaName = RegExp(r'^(IDEA-[0-9A-HJKMNP-TV-Z]{26})$');

/// 先の文字列がIDの形なら種類とID（IN-…・日付_IN-…・IDEA-…。末尾の .md と前のフォルダーは除く）。本体の`linkIdOf`と同じ。
({String kind, String id})? linkIdOf(String target) {
  final name = target
      .substring(target.lastIndexOf('/') + 1)
      .replaceFirst(RegExp(r'\.md$', caseSensitive: false), '');
  final input = _inputName.firstMatch(name);
  if (input != null) return (kind: 'input', id: input.group(1)!);
  final idea = _ideaName.firstMatch(name);
  return idea == null ? null : (kind: 'idea', id: idea.group(1)!);
}

/// 解決したリンク1件。[from]はリンクを書いたメモ（訂正があっても元の記録の入力ID）、[text]は書いた先。
class RecordLink {
  const RecordLink({
    required this.from,
    required this.kind,
    required this.id,
    required this.text,
    this.heading,
  });
  final String from, kind, id, text;
  final String? heading;
}

/// 本体が書く一覧。[links]は解決したリンク（記録の古い順）、[unresolvedTotal]は解決できなかったリンクの数。
class RecordLinks {
  const RecordLinks({
    required this.links,
    required this.linksTotal,
    required this.unresolvedTotal,
  });
  final List<RecordLink> links;
  final int linksTotal, unresolvedTotal;

  /// 一覧が上限で切れているか（逆リンクが一部だけのことがある）。
  bool get truncated => linksTotal > links.length;

  /// [from]（元の記録の入力ID）のメモが指している先。
  List<RecordLink> outgoing(String from) => [
    for (final l in links)
      if (l.from == from) l,
  ];

  /// [kind]・[id]の先を指しているメモ（逆リンク。記録の古い順）。
  List<RecordLink> backlinks(String kind, String id) => [
    for (final l in links)
      if (l.kind == kind && l.id == id) l,
  ];

  /// [from]のメモで[text]と書いた先の解決（見つからなければnull）。本文の [[ ]] を内部リンクに置き換えるときに使う。
  RecordLink? resolved(String from, String text) {
    for (final l in links) {
      if (l.from == from && l.text == text) return l;
    }
    // IDの形の先は、IDで比べる（本体は記録IDを大文字小文字で区別するので、名前としては比べない）。
    if (linkIdOf(text) case final id?) {
      for (final l in links) {
        if (l.from == from && l.kind == id.kind && l.id == id.id) return l;
      }
      return null;
    }
    // 同じ先へのリンクは本体が1つにまとめる（書き方が違っても同じ名前なら同じ先）。名前はプロジェクト・人だけ。
    final key = linkKey(text);
    for (final l in links) {
      if (l.from == from &&
          (l.kind == 'project' || l.kind == 'person') &&
          linkKey(l.text) == key) {
        return l;
      }
    }
    return null;
  }

  /// 一覧を読む。形が違えば[RecordFormatException]。
  factory RecordLinks.read(JsonRecord r) {
    r.requireVersion(1);
    final links = [
      for (final l in r.records('links'))
        RecordLink(
          from: l.str('from', pattern: inputIdPattern),
          kind: l.oneOf('kind', recordLinkKinds),
          id: l.str('id', nonEmpty: true),
          text: l.str('text', nonEmpty: true),
          heading: l.optStr('heading'),
        ),
    ];
    final unresolved = r.records('unresolved');
    for (final u in unresolved) {
      u.str('from', pattern: inputIdPattern);
      u.str('text', nonEmpty: true);
      u.oneOf('reason', const ['missing', 'ambiguous']);
    }
    final total = r.integer('links_total', min: links.length);
    final unresolvedTotal = r.integer(
      'unresolved_total',
      min: unresolved.length,
    );
    return RecordLinks(
      links: links,
      linksTotal: total,
      unresolvedTotal: unresolvedTotal,
    );
  }
}

final _fenceLine = RegExp(r'^(?: {0,3})(`{3,}|~{3,})');
final _urlSpan = RegExp(r'\b[a-z][a-z0-9+.-]*://\S+', caseSensitive: false);

/// インラインコード（同じ長さのバッククォートの並びで閉じる範囲。CommonMarkと同じ）を、同じ長さの置き換えの文字で隠す。
String _maskCodeSpans(String line) {
  final out = StringBuffer();
  var i = 0;
  while (i < line.length) {
    if (line[i] != '`') {
      out.write(line[i]);
      i++;
      continue;
    }
    var n = i;
    while (n < line.length && line[n] == '`') {
      n++;
    }
    final run = n - i;
    // 同じ長さのバッククォートの並び（前後に別のバッククォートが続かない）で閉じる。
    var close = -1;
    for (var j = n; j < line.length;) {
      if (line[j] != '`') {
        j++;
        continue;
      }
      var k = j;
      while (k < line.length && line[k] == '`') {
        k++;
      }
      if (k - j == run) {
        close = k;
        break;
      }
      j = k;
    }
    if (close < 0) {
      out.write(line.substring(i, n));
      i = n;
    } else {
      out.write('\uFFFC' * (close - i));
      i = close;
    }
  }
  return out.toString();
}

final _indented = RegExp(r'^(?: {4}|\t)');
final _listItem = RegExp(r'^\s*(?:[-*+]|\d+[.)])\s');

/// 表示のために、コードとして描かれる範囲（コードブロック・字下げのコード・インラインコード）とURLを、同じ長さの置き換えの文字で隠す。
/// [visibleText]の範囲に加え、Markdownがコードとして描く範囲も隠す（位置は元の本文と同じ）。
String _maskCode(String text) {
  String hide(Match m) => '\uFFFC' * (m.end - m.start);
  final out = StringBuffer();
  String? fence;
  // 直前の行が空行か字下げのコードの行で、リストの中でなければ、4つ以上の字下げはコードの行（CommonMarkと同じ）。
  var blankBefore = true, inList = false, indentedCode = false;
  final lines = text.split('\n');
  for (final (i, raw) in lines.indexed) {
    // 行末のCRは本文の位置を保つため残し、判定にだけ使わない。
    final cr = raw.endsWith('\r');
    final line = cr ? raw.substring(0, raw.length - 1) : raw;
    final m = _fenceLine.firstMatch(line);
    String masked;
    if (fence != null) {
      final close = m?.group(1);
      if (close != null &&
          close[0] == fence[0] &&
          close.length >= fence.length &&
          line.trim() == close) {
        fence = null;
      }
      masked = '\uFFFC' * line.length;
    } else if (m != null &&
        !(m.group(1)![0] == '`' && line.substring(m.end).contains('`'))) {
      fence = m.group(1);
      masked = '\uFFFC' * line.length;
    } else if (_indented.hasMatch(line) &&
        line.trim().isNotEmpty &&
        !inList &&
        (blankBefore || indentedCode)) {
      indentedCode = true;
      masked = '\uFFFC' * line.length;
    } else {
      masked = _maskCodeSpans(line).replaceAllMapped(_urlSpan, hide);
    }
    final blank = line.trim().isEmpty;
    if (!blank && !(_indented.hasMatch(line) && indentedCode)) {
      indentedCode = false;
      inList = _listItem.hasMatch(line) || (inList && _indented.hasMatch(line));
    }
    blankBefore = blank;
    out.write(masked);
    if (cr) out.write('\r');
    if (i < lines.length - 1) out.write('\n');
  }
  return out.toString();
}

/// 本文の [[ ]] リンクを、解決できたものだけMarkdownの内部リンク（`ctx-link:種類/ID`）に置き換える。
/// 表示する文字は表示名、なければ書いた先（見出しは「先#見出し」）。解決できないリンク・コードの中・埋め込み（`![[…]]`）はそのまま。
/// [resolve]は書いた先から解決したリンクを返す（本体の一覧の結果）。
String linkedMarkdown(String text, RecordLink? Function(String target) resolve) {
  if (!text.contains('[[')) return text;
  final masked = _maskCode(text);
  final out = StringBuffer();
  var at = 0;
  for (final m in _link.allMatches(masked)) {
    if (m.group(1)!.isNotEmpty) continue;
    final inner = text.substring(m.start + 2, m.end - 2);
    final bar = inner.indexOf('|');
    final body = bar < 0 ? inner : inner.substring(0, bar);
    final hash = body.indexOf('#');
    final target = (hash < 0 ? body : body.substring(0, hash)).trim();
    if (target.isEmpty || target.runes.length > linkTargetChars) continue;
    final found = resolve(target);
    if (found == null) continue;
    final alias = bar < 0 ? '' : inner.substring(bar + 1).trim();
    final shown = alias.isNotEmpty ? alias : body.trim();
    // Markdownで意味を持つ記号は無効にする（表示名に書いた * や _ で強調にならないように）。
    final label = shown.replaceAllMapped(
      RegExp(r'[\\`*_<>{}()#+!|~&-]'),
      (x) => '\\${x[0]}',
    );
    out
      ..write(text.substring(at, m.start))
      ..write(
        '[$label](ctx-link:${found.kind}/${Uri.encodeComponent(found.id)})',
      );
    at = m.end;
  }
  if (at == 0) return text;
  out.write(text.substring(at));
  return out.toString();
}

/// 内部リンク（`ctx-link:種類/ID`）を読む。違う形ならnull。
({String kind, String id})? parseLinkHref(String href) {
  if (!href.startsWith('ctx-link:')) return null;
  final rest = href.substring('ctx-link:'.length), slash = rest.indexOf('/');
  if (slash < 0) return null;
  final kind = rest.substring(0, slash);
  if (!recordLinkKinds.contains(kind)) return null;
  try {
    final id = Uri.decodeComponent(rest.substring(slash + 1));
    return id.isEmpty ? null : (kind: kind, id: id);
  } on ArgumentError {
    return null;
  }
}
