import 'package:flutter/material.dart';

import 'look/buttons.dart';
import 'look/look.dart';
import 'notice.dart';

/// 下から出る面の中に、操作の結果（「取り消す」も）を出す部品。
/// 画面下の案内は面に隠れて見えないので、面が開いている間だけ同じ文を受け取る。
class NoticeMirror extends StatefulWidget {
  const NoticeMirror({
    super.key,
    required this.name,
    this.padding = EdgeInsets.zero,
  });

  /// 鍵の頭に付ける名前（`<名前>-result`・`<名前>-undo`）。
  final String name;

  /// 案内のまわりの余白（案内がない間は空けない）。
  final EdgeInsets padding;

  @override
  State<NoticeMirror> createState() => _NoticeMirrorState();
}

class _NoticeMirrorState extends State<NoticeMirror> {
  String? _text;
  NoticeAction? _action;

  @override
  void initState() {
    super.initState();
    noticeMirrors.add(_noticed);
  }

  @override
  void dispose() {
    noticeMirrors.remove(_noticed);
    super.dispose();
  }

  void _noticed(String text, NoticeAction? action) {
    if (!mounted) return;
    setState(() {
      _text = text;
      _action = action;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = _text, action = _action, look = HubLook.of(context);
    if (text == null) return const SizedBox.shrink();
    return Padding(
      padding: widget.padding,
      child: Semantics(
        liveRegion: true,
        child: HubNote(
          children: [
            Text(
              text,
              key: Key('${widget.name}-result'),
              style: look.noteStyle.copyWith(color: look.ink),
            ),
            if (action != null)
              HubLink(
                action.label,
                key: Key('${widget.name}-undo'),
                onPressed: () {
                  setState(() => _action = null);
                  action.onPressed();
                },
              ),
          ],
        ),
      ),
    );
  }
}
