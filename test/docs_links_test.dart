import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// README・AGENTS.md・SECURITY.md・docsのMarkdownについて、相対リンクの先・見出しへのリンクと、
/// 文中に`lib/…`・`test/…`・`scripts/…`・`docs/…`の形で書いたファイルの場所が、今のリポジトリと合っているかを確かめる。
/// 見出しの名前を変えた・ファイルを分けた・移したときに、文書が黙って古くならないようにする（本体の`docs-links.test.ts`と同じ考え方）。
/// Markdownのパーサーは使わず、行単位で読む。意図して古い書き方を残す行は、行末に`<!-- docs-check: skip -->`を書けば除ける。
const skipMark = '<!-- docs-check: skip -->';

/// 確かめる文書（submoduleの本体・生成物は含めない）。Gitの対象外にした作業メモ（`docs/superpowers/`・`docs/reviews/`など）は、
/// 手元にだけあってCIには無いので含めない（Gitのリポジトリでないときは、すべてを含める）。
List<String> documents() {
  final listed = Process.runSync('git', [
    'ls-files',
    '-z',
    '--cached',
    '--others',
    '--exclude-standard',
  ]);
  final tracked = listed.exitCode == 0
      ? (listed.stdout as String)
            .split('\x00')
            .where((p) => p.isNotEmpty)
            .toSet()
      : null;
  bool keep(String path) => tracked == null || tracked.contains(path);
  return [
    for (final f in ['README.md', 'AGENTS.md', 'SECURITY.md'])
      if (File(f).existsSync() && keep(f)) f,
    ...Directory('docs')
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path.replaceAll(r'\', '/'))
        .where((p) => p.endsWith('.md') && keep(p))
        .toList()
      ..sort(),
  ];
}

typedef Line = ({String text, int line, bool fenced});

/// 行ごとに、コードブロックの中かどうかを添える。行頭（字下げ可）の```・~~~だけをフェンスとして数える。
List<Line> scanLines(String source) {
  final out = <Line>[];
  String? fence;
  final lines = source.split(RegExp(r'\r?\n'));
  for (var i = 0; i < lines.length; i++) {
    final text = lines[i];
    final m = RegExp(r'^\s*(`{3,}|~{3,})').firstMatch(text);
    if (m != null) {
      final mark = m.group(1)!;
      if (fence == null) {
        fence = mark;
        out.add((text: text, line: i + 1, fenced: true));
        continue;
      }
      if (mark[0] == fence[0] &&
          mark.length >= fence.length &&
          text.trim().substring(mark.length).trim().isEmpty) {
        fence = null;
        out.add((text: text, line: i + 1, fenced: true));
        continue;
      }
    }
    out.add((text: text, line: i + 1, fenced: fence != null));
  }
  return out;
}

/// 見出しの文から、GitHubと同じ規則でアンカーを作る（本体の`slugify`と同じ）。
String slugify(String heading) {
  final text = heading
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1)!)
      .replaceAll(RegExp(r'[`*~]'), '')
      .trim();
  return text
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\p{Pc} -]', unicode: true), '')
      .replaceAll(' ', '-');
}

/// 文書の見出しのアンカー。同じ名前の見出しには`-1`・`-2`の連番が付く。コードブロック内の`#`は見出しに数えない。
Set<String> anchors(String source) {
  final seen = <String, int>{}, out = <String>{};
  for (final l in scanLines(source)) {
    if (l.fenced) continue;
    final m = RegExp(r'^ {0,3}#{1,6}\s+(.*?)(?:\s+#+\s*)?$').firstMatch(l.text);
    if (m == null) continue;
    final base = slugify(m.group(1)!), n = seen[base] ?? 0;
    seen[base] = n + 1;
    out.add(n == 0 ? base : '$base-$n');
  }
  for (final m in RegExp(r'<a\s+(?:id|name)="([^"]+)"').allMatches(source)) {
    out.add(m.group(1)!);
  }
  return out;
}

/// 文中の`code`を空白にした行（コードの中の`[x](y)`をリンクとして読まない）。
String withoutCode(String text) => text.replaceAllMapped(
  RegExp(r'(`+)[\s\S]*?\1'),
  (m) => ' ' * m.group(0)!.length,
);

/// [from]の文書から見た相対パスを、リポジトリの根からのパスにする。外を指すならnull。
String? resolveFrom(String from, String path) {
  final parts = [...from.split('/')..removeLast()];
  for (final seg in path.split('/')) {
    if (seg == '' || seg == '.') continue;
    if (seg == '..') {
      if (parts.isEmpty) return null;
      parts.removeLast();
    } else {
      parts.add(seg);
    }
  }
  return parts.join('/');
}

/// `%XX`の並びだけを戻す（日本語の見出しはそのまま書くことが多く、そのままの文字はそのまま残す）。
String decode(String value) => value.replaceAllMapped(
  RegExp(r'(?:%[0-9A-Fa-f]{2})+'),
  (m) => Uri.decodeComponent(m[0]!),
);

bool exists(String path) =>
    File(path).existsSync() || Directory(path).existsSync();

/// 相対リンクの先と、見出しへのリンクを確かめる。
List<String> checkLinks(List<String> files) {
  final problems = <String>[], cache = <String, Set<String>>{};
  Set<String> anchorsOf(String path) =>
      cache[path] ??= anchors(File(path).readAsStringSync());
  final link = RegExp(
    r'!?\[(?:[^\]]|\\\])*\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)',
  );
  for (final file in files) {
    for (final l in scanLines(File(file).readAsStringSync())) {
      if (l.fenced || l.text.contains(skipMark)) continue;
      for (final m in link.allMatches(withoutCode(l.text))) {
        final href = m.group(1)!, at = '$file:${l.line}';
        // 外部のURL・mailtoは確かめない。
        if (RegExp(
              r'^[a-z][a-z0-9+.-]*:',
              caseSensitive: false,
            ).hasMatch(href) ||
            href.startsWith('//')) {
          continue;
        }
        final hashAt = href.indexOf('#');
        final rawPath = hashAt < 0 ? href : href.substring(0, hashAt);
        final rawHash = hashAt < 0 ? null : href.substring(hashAt + 1);
        final path = decode(rawPath);
        final target = path.isEmpty ? file : resolveFrom(file, path);
        if (target == null) {
          problems.add('$at: リンク $href がリポジトリの外を指しています');
          continue;
        }
        if (!exists(target)) {
          problems.add('$at: リンク $href の先（$target）がありません');
          continue;
        }
        if (rawHash == null || !target.endsWith('.md')) continue;
        final hash = decode(rawHash);
        if (!anchorsOf(target).contains(hash)) {
          problems.add('$at: リンク $href の見出し #$hash が $target にありません');
        }
      }
    }
  }
  return problems;
}

/// 文中に`lib/…`・`test/…`・`scripts/…`・`docs/…`・`integration_test/…`の形で書いたファイル・フォルダーの場所を確かめる。
/// `*`を含む書き方（`SCH-*.json`のような記録の形）と、`<…>`の置き換える値は除く。
List<String> checkPaths(List<String> files) {
  final problems = <String>[];
  final code = RegExp(r'`([^`\s]+)`');
  final repoPath = RegExp(
    r'^(?:lib|test|scripts|docs|integration_test|android|macos)/[A-Za-z0-9_./-]+$',
  );
  for (final file in files) {
    for (final l in scanLines(File(file).readAsStringSync())) {
      if (l.fenced || l.text.contains(skipMark)) continue;
      for (final m in code.allMatches(l.text)) {
        final path = m.group(1)!.replaceFirst(RegExp(r'/$'), '');
        if (!repoPath.hasMatch(path) || path.contains('..')) continue;
        if (!exists(path)) {
          problems.add('${'$file:${l.line}'}: `$path` がリポジトリにありません');
        }
      }
    }
  }
  return problems;
}

void main() {
  test('GitHubと同じ規則で見出しのアンカーを作る', () {
    expect(slugify('本体（submodule）とfixture'), '本体submoduleとfixture');
    expect(slugify('Hello, `World`! 2.0'), 'hello-world-20');
    expect(slugify('[リンク](x.md) の見出し'), 'リンク-の見出し');
    expect(anchors('# A\n\n```\n# 見出しではない\n```\n\n## A\n### B c\n'), {
      'a',
      'a-1',
      'b-c',
    });
  });

  test('壊れたリンク・見出し・ファイルの場所を見つける', () {
    final dir = Directory.systemTemp.createTempSync('docs-links');
    final prev = Directory.current;
    try {
      Directory.current = dir;
      Directory('docs').createSync();
      Directory('lib').createSync();
      File('lib/a.dart').writeAsStringSync('');
      File('README.md').writeAsStringSync(
        '# 使い方\n\n[ok](docs/x.md#節) [enc](docs/x.md#%E7%AF%80) [ng](docs/x.md#ない節) [none](docs/y.md) [ext](https://example.com)\n'
        '`lib/a.dart` `lib/b.dart` `lib/c-*.dart`\n'
        '[skip](docs/z.md) $skipMark\n',
      );
      File('docs/x.md').writeAsStringSync('# 節\n\n[top](../README.md#使い方)\n');
      final files = documents();
      expect(files, ['README.md', 'docs/x.md']);
      expect(checkLinks(files), [
        'README.md:3: リンク docs/x.md#ない節 の見出し #ない節 が docs/x.md にありません',
        'README.md:3: リンク docs/y.md の先（docs/y.md）がありません',
      ]);
      expect(checkPaths(files), ['README.md:4: `lib/b.dart` がリポジトリにありません']);
    } finally {
      Directory.current = prev;
      dir.deleteSync(recursive: true);
    }
  });

  test('文書のリンクと見出しが、今のリポジトリと合っている', () {
    final problems = checkLinks(documents());
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('文書に書いたファイルの場所が、今のリポジトリにある', () {
    final problems = checkPaths(documents());
    expect(problems, isEmpty, reason: problems.join('\n'));
  });
}
