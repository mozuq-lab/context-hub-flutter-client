import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show SelectedContent;

import 'phrase_text.dart';

/// 選んで写せる[PhraseText]。文節で折り返すために入れた幅のない文字は、写す文に含めない。
class SelectablePhrase extends StatefulWidget {
  const SelectablePhrase(this.data, {super.key, this.style});
  final String data;
  final TextStyle? style;

  @override
  State<SelectablePhrase> createState() => _SelectablePhraseState();
}

class _SelectablePhraseState extends State<SelectablePhrase> {
  /// 写すのはマウスか長押しなので、Tabと矢印では止まらない。
  final _focus = FocusNode(
    debugLabel: 'selectable-phrase',
    skipTraversal: true,
  );
  final _plain = _PlainSelection();

  @override
  void dispose() {
    _focus.dispose();
    _plain.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SelectionArea(
    focusNode: _focus,
    child: SelectionContainer(
      delegate: _plain,
      child: PhraseText(widget.data, style: widget.style),
    ),
  );
}

class _PlainSelection extends StaticSelectionContainerDelegate {
  @override
  SelectedContent? getSelectedContent() => switch (super.getSelectedContent()) {
    final content? => SelectedContent(
      plainText: Phrases.plain(content.plainText),
    ),
    null => null,
  };
}
