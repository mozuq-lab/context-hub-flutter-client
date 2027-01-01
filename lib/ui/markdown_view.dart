import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import '../app/controller.dart';
import '../core/record_links.dart' show linkedMarkdown, parseLinkHref;
import '../core/repository.dart';
import 'mermaid_block.dart';
import 'notice.dart';

class SafeMarkdown extends StatelessWidget {
  const SafeMarkdown({
    super.key,
    required this.text,
    required this.sourcePath,
    required this.controller,
    required this.onRecord,
    this.links = true,
    this.linkFrom,
    this.style,
  });
  final String text, sourcePath;

  /// 本文の字（大きさ・行の高さ・書体・色）。見出しは、この字を基に少しずつ大きくする。渡さなければ、読み物としての既定の字。
  final TextStyle? style;

  /// 本文が最新のメモ・作業要約なら、その元の記録の入力ID。本文の [[ ]] を、本体が解決した先への内部リンクにする。
  final String? linkFrom;
  final HubController controller;
  final void Function(String) onRecord;

  /// falseなら、本文の中のリンクを押しても何も開かない（確認のダイアログの中など、画面を移したくない場所）。
  final bool links;
  @override
  Widget build(BuildContext context) => MarkdownBody(
    data: _data,
    selectable: true,
    // 段落の中の改行は、空白につなげずに改行のまま出す。メモは1行ずつ書くことが多く、
    // 本体が作る文書も「出典: …」「承認: …」のように1行に1項目で書いている。
    softLineBreak: true,
    // 「```mermaid」のコードブロックは図にする。
    blockSyntaxes: const [MermaidBlockSyntax()],
    builders: {mermaidTag: MermaidElementBuilder()},
    imageBuilder: (uri, title, alt) => Text(
      '［画像は表示しません${alt == null ? '' : ': $alt'}］',
      style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
    onTapLink: (label, href, title) async {
      if (!links || href == null) {
        return;
      }
      if (parseLinkHref(href) case final target?) {
        _openLinkTarget(context, target.kind, target.id);
        return;
      }
      final id = controller.resolveLink(sourcePath, href);
      if (id != null) {
        onRecord(id);
        return;
      }
      final uri = Uri.tryParse(href);
      if (uri != null &&
          ['http', 'https'].contains(uri.scheme) &&
          uri.host.isNotEmpty) {
        try {
          await controller.access.openExternal(href);
        } catch (_) {
          if (context.mounted) {
            _message(context, 'リンクを開けませんでした。');
          }
        }
      } else {
        if (context.mounted) {
          _message(context, 'このリンクは未取得、または対応していない形式です。');
        }
      }
    },
    styleSheet: _styleSheet(Theme.of(context), links: links, style: style),
  );

  /// 本文の文字の大きさと見出しの段差。見出しは画面の見出しより小さくし、本文の中で目立ちすぎないようにする。
  /// 押しても開かないリンク（[links]がfalse）は、まわりの文字と同じ見た目にする。
  static MarkdownStyleSheet _styleSheet(
    ThemeData theme, {
    bool links = true,
    TextStyle? style,
  }) {
    final scheme = theme.colorScheme,
        body = style ?? const TextStyle(fontSize: 15, height: 1.8),
        size = body.fontSize ?? 15;
    TextStyle head(double scale) => body.copyWith(
      fontSize: (size * scale).roundToDouble(),
      fontWeight: FontWeight.w700,
      height: 1.5,
    );
    return MarkdownStyleSheet.fromTheme(theme).copyWith(
      p: body,
      listBullet: body,
      h1: head(1.4),
      h2: head(1.2),
      h3: head(1.07),
      h4: head(1),
      h1Padding: const EdgeInsets.only(top: 8, bottom: 4),
      h2Padding: const EdgeInsets.only(top: 12, bottom: 2),
      h3Padding: const EdgeInsets.only(top: 8),
      blockSpacing: 10,
      code: TextStyle(
        fontSize: size * .9,
        color: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerHigh,
      ),
      codeblockDecoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(left: BorderSide(color: scheme.outlineVariant, width: 3)),
      ),
      blockquotePadding: const EdgeInsets.only(left: 14, top: 2, bottom: 2),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      // 色を指定しないと、部品の既定の青が残る。
      a: links
          ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w500)
          : TextStyle(
              color: theme.textTheme.bodyMedium?.color ?? scheme.onSurface,
            ),
    );
  }
  void _message(BuildContext context, String text) => notice(context, text);

  /// 表示する本文。[linkFrom]があれば、本体が解決した [[ ]] を内部リンクに置き換える（解決できないものはそのまま）。
  String get _data {
    final from = linkFrom, list = controller.repository?.recordLinks;
    if (from == null || list == null || !links) return text;
    return linkedMarkdown(text, (target) => list.resolved(from, target));
  }

  /// [[ ]] の先を開く。記録・アイデアは記録の画面、プロジェクト・人はその画面。取得していなければ知らせる。
  void _openLinkTarget(BuildContext context, String kind, String id) {
    final repo = controller.repository;
    final record = switch (kind) {
      'input' => repo?.inputRecord(id),
      'idea' => repo?.ideaRecord(id),
      _ => null,
    };
    if (record != null) {
      // 訂正のある記録は、最新の訂正を開く（本文の [[ ]] もそこで押せる）。
      onRecord((repo!.correctionChainOf(record.id)?.last ?? record).id);
      return;
    }
    // メモの入力の途中（入力画面から開いた記録）は、入力を閉じずにプロジェクト・人の画面へ移れない。
    if ((kind == 'project' || kind == 'person') && controller.composing) {
      _message(context, 'メモの入力を閉じてから開いてください。');
      return;
    }
    if (kind == 'project' && repo?.projects[id] != null) {
      controller.openPage('project:$id');
      return;
    }
    if (kind == 'person' && repo?.people[id] != null) {
      controller.openPage('person:$id');
      return;
    }
    _message(context, 'リンクの先はまだ取得していません。同期を待ってください。');
  }
}
