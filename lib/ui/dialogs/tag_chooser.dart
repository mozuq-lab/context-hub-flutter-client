import 'package:flutter/material.dart';

import '../../core/tags.dart';
import '../look/field_name.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/tap.dart';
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
  final _filter = TextEditingController();

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    final words = tagKey(
      _filter.text.trim().replaceFirst(RegExp(r'^[#＃]'), ''),
    );
    final shown = widget.choices
        .where((t) => words.isEmpty || t.key.contains(words))
        .toList();
    return HubAlertDialog(
      key: const Key('tag-chooser'),
      title: const Text('タグで絞り込む'),
      // 書くのは、探す言葉だけ。
      asks: false,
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
                FieldName(
                  'タグの名前で絞り込む',
                  controller: _filter,
                  child: TextField(
                    key: const Key('tag-chooser-filter'),
                    controller: _filter,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: 'タグの名前で絞り込む',
                      prefixIcon: Icon(Icons.tag, size: 20),
                    ),
                    // 確定しても欄から外れない（続けて直せるように）。
                    onEditingComplete: () {},
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: DialogScroll(
                    words: words,
                    // Tabでは1回だけ止まり、中は矢印で動く。
                    child: FocusBlock(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 書き始めたら、当てはまるタグを、欄のすぐ下に出す。
                          if (words.isEmpty) ...[
                            Text(
                              widget.indexed
                                  ? 'メモ・AIの作業の記録の本文に書いた #タグ です。件数はすべての記録の数で、絞り込みはこの端末に読み込んだ記録から探します。'
                                  : 'この端末に読み込んだメモ・AIの作業の記録の本文に書いた #タグ です（件数も読み込んだ記録の数）。',
                              style: look.noteStyle,
                            ),
                            const SizedBox(height: 6),
                          ],
                          if (shown.isEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                '当てはまるタグはありません。',
                                style: look.bodyStyle,
                              ),
                            ),
                          for (final t in shown) _row(t, look),
                        ],
                      ),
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

  Widget _row(({String tag, String key, int count}) t, HubLook look) => HubTap(
    key: Key('tag-choice-${t.key}'),
    onTap: () => Navigator.pop(context, t.key),
    radius: look.r1,
    label: '#${t.tag}、${t.count}件',
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: look.touch ? 48 : 36),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: look.touch ? 16 : 12,
          vertical: 5,
        ),
        child: Row(
          children: [
            Expanded(child: Text('#${t.tag}', style: look.rowStyle)),
            const SizedBox(width: 12),
            Text('${t.count}件', style: look.numberStyle),
          ],
        ),
      ),
    ),
  );
}
