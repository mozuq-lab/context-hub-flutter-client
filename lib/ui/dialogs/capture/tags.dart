part of '../capture_dialog.dart';

/// 本文に #タグ を書いている途中に、使ったことのあるタグを候補として出す（表記ゆれを防ぐ）。
/// 候補は本体のタグの一覧と、この端末に読み込んだ記録のタグから選び、ネットワークにもAIにも送らない。
extension _CaptureTags on _CaptureDialogState {
  /// 候補の数の上限。
  static const _shownMax = 8;

  /// カーソルの直前の書きかけのタグに当たる候補。書きかけのタグがない・範囲を選んでいる・候補がなければ空。
  List<({String tag, String key, int count})> _tagCandidates(
    TextEditingValue value,
  ) {
    final repo = widget.controller.repository;
    final selection = value.selection;
    if (repo == null ||
        locked ||
        !selection.isValid ||
        !selection.isCollapsed) {
      return const [];
    }
    final partial = partialTagAt(value.text, selection.baseOffset);
    if (partial == null) return const [];
    // 変換中（下線のある未確定の文字）は、未確定の部分が書きかけのタグの中だけなら候補を出す
    // （Androidの入力方式は英数字の語にも未確定の範囲を付けるため）。タグの外まで及ぶときは出さない。
    final composing = value.composing;
    if (composing.isValid &&
        !composing.isCollapsed &&
        (composing.start <= partial.start ||
            composing.end > selection.baseOffset)) {
      return const [];
    }
    final prefix = tagKey(partial.prefix);
    return repo.tagChoices
        .where((t) => t.key.startsWith(prefix) && t.key != prefix)
        .take(_shownMax)
        .toList();
  }

  /// 候補を選んだら、書きかけのタグを置き換え、後ろに空白を足してカーソルを進める。
  void _insertTag(String tag) {
    final value = text.value;
    final partial = partialTagAt(value.text, value.selection.baseOffset);
    if (partial == null) return;
    final cursor = value.selection.baseOffset;
    final after = value.text.substring(cursor);
    final insert = '#$tag${after.startsWith(RegExp(r'\s')) ? '' : ' '}';
    final next = value.text.replaceRange(partial.start, cursor, insert);
    // 未確定の範囲は外す（置き換えた後の本文に古い範囲が残らないように）。
    text.value = TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: partial.start + insert.length),
      composing: TextRange.empty,
    );
    _textFocus.requestFocus();
  }

  /// 本文の欄の下に出す候補。本文が変わるたびに描き直す（面全体は描き直さない）。
  Widget _tagSuggestions() => ValueListenableBuilder<TextEditingValue>(
    valueListenable: text,
    builder: (context, value, _) {
      final candidates = _tagCandidates(value);
      if (candidates.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(
          key: const Key('memo-tag-suggestions'),
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('使ったタグ', style: HubLook.of(context).noteStyle),
            for (final t in candidates)
              ActionChip(
                key: Key('memo-tag-${t.key}'),
                label: Text('#${t.tag}'),
                tooltip: '${t.count}件の記録で使ったタグ',
                onPressed: () => _insertTag(t.tag),
              ),
          ],
        ),
      );
    },
  );
}
