import 'package:flutter/material.dart';

import '../../core/tags.dart';
import '../parts.dart';

/// タグを1つ選ぶ。やめたらnull。[indexed]は、本体の一覧（すべての記録の件数）を読めているか。
Future<String?> chooseTag(
  BuildContext context, {
  required List<({String tag, String key, int count})> choices,
  required bool indexed,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TagChooser(choices: choices, indexed: indexed),
);

/// タグを選ぶダイアログ。名前の一部で絞り込める。
class _TagChooser extends StatefulWidget {
  const _TagChooser({required this.choices, required this.indexed});
  final List<({String tag, String key, int count})> choices;

  /// 本体の一覧（すべての記録の件数）を読めたか。読めなければ、読み込んだ記録で数えた件数だと示す。
  final bool indexed;
  @override
  State<_TagChooser> createState() => _TagChooserState();
}

class _TagChooserState extends State<_TagChooser> {
  String filter = '';
  @override
  Widget build(BuildContext context) {
    final words = tagKey(filter.trim().replaceFirst(RegExp(r'^[#＃]'), ''));
    final shown = widget.choices
        .where((t) => words.isEmpty || t.key.contains(words))
        .toList();
    return HubAlertDialog(
      key: const Key('tag-chooser'),
      title: const Text('タグで絞り込む'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 420,
        // 絞り込んで数が変わっても、面の大きさと欄の場所を変えない。題も本文と一緒に送る低い画面では、中身の高さのままにする
        // （中に別の送る面があると、指を置いたところで、送れるものが変わる）。
        child: LayoutBuilder(
          builder: (context, box) => SizedBox(
            height: box.hasBoundedHeight ? 420 : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  key: const Key('tag-chooser-filter'),
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'タグの名前で絞り込む',
                    prefixIcon: Icon(Icons.tag),
                  ),
                  onChanged: (v) => setState(() => filter = v),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: DialogScroll(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 書き始めたら、当てはまるタグを、欄のすぐ下に出す。
                        if (words.isEmpty) ...[
                          Text(
                            widget.indexed
                                ? 'メモ・AIの作業の記録の本文に書いた #タグ です。件数はすべての記録の数で、絞り込みはこの端末に読み込んだ記録から探します。'
                                : 'この端末に読み込んだメモ・AIの作業の記録の本文に書いた #タグ です（件数も読み込んだ記録の数）。',
                            style: noteStyle(context),
                          ),
                          const SizedBox(height: 8),
                        ],
                        if (shown.isEmpty) const Text('当てはまるタグはありません。'),
                        for (final t in shown)
                          ListTile(
                            key: Key('tag-choice-${t.key}'),
                            dense: true,
                            title: Text('#${t.tag}'),
                            trailing: Text('${t.count}件'),
                            onTap: () => Navigator.pop(context, t.key),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('閉じる'),
        ),
      ],
    );
  }
}
