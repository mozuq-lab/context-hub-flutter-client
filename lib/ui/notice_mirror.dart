import 'dart:async';

import 'package:flutter/material.dart';

import 'look/buttons.dart';
import 'look/icons.dart';
import 'look/keep_in_view.dart';
import 'look/look.dart';
import 'look/phrase_text.dart';
import 'notice.dart';

/// 下から出る面の、流れる部分。操作の結果（「取り消す」も）を、その下に出す。
///
/// 画面下の案内は面に隠れて見えないので、面が開いている間だけ同じ文を受け取り、同じ時間だけ出す。
/// 低い画面（横向きのスマートフォン）では、中身を覆わないよう、流れる部分の終わりに置く。
class NoticeMirror extends StatefulWidget {
  const NoticeMirror({
    super.key,
    required this.name,
    required this.padding,
    required this.child,
  });

  /// 鍵の頭に付ける名前（`<名前>-result`・`<名前>-undo`・`<名前>-close`）。
  final String name;

  /// 流れる部分の余白。左右は、操作の結果にも使う。
  final EdgeInsets padding;
  final Widget child;

  @override
  State<NoticeMirror> createState() => _NoticeMirrorState();
}

class _NoticeMirrorState extends State<NoticeMirror> {
  /// 受け取った知らせの数（知らせが替わるたびに、見えるところまで送る）。
  int _count = 0;
  String? _text;
  NoticeAction? _action;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    noticeMirrors.add(_noticed);
  }

  @override
  void dispose() {
    noticeMirrors.remove(_noticed);
    _timer?.cancel();
    super.dispose();
  }

  void _noticed(
    String text,
    NoticeAction? action,
    Duration? duration,
    Future<void> closed,
  ) {
    if (!mounted) return;
    _timer?.cancel();
    _timer = duration == null ? null : Timer(duration, _clear);
    setState(() {
      _count++;
      _text = text;
      _action = action;
    });
    // 次の操作を始めて画面下の案内が下がったら、ここの「取り消す」も下げる（押しても効かないまま残さない）。
    final count = _count;
    unawaited(
      closed.then((_) {
        if (_count == count) _clear();
      }),
    );
  }

  void _clear() {
    _timer?.cancel();
    if (mounted) setState(() => _text = _action = null);
  }

  Widget? _result(HubLook look) {
    final text = _text, action = _action;
    if (text == null) return null;
    return KeepInView(
      key: ValueKey(_count),
      child: HubNote(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                // 「取り消す」と閉じる印まで1つに読まれないよう、文だけを知らせとして読み上げる。
                child: Semantics(
                  container: true,
                  liveRegion: true,
                  child: PhraseText(
                    text,
                    key: Key('${widget.name}-result'),
                    style: look.noteStyle.copyWith(color: look.ink),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                key: Key('${widget.name}-close'),
                tooltip: 'この知らせを閉じる',
                constraints: BoxConstraints.tightFor(
                  width: look.iconBox,
                  height: look.iconBox,
                ),
                padding: EdgeInsets.zero,
                onPressed: _clear,
                icon: const HubIcon(HubIcons.close, size: 16),
              ),
            ],
          ),
          if (action != null)
            HubLink(
              action.label,
              key: Key('${widget.name}-undo'),
              onPressed: () {
                _clear();
                action.onPressed();
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final low = MediaQuery.sizeOf(context).height < 480,
        pad = widget.padding,
        result = _result(HubLook.of(context));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: pad,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                widget.child,
                if (low && result != null) ...[
                  const SizedBox(height: 16),
                  result,
                ],
              ],
            ),
          ),
        ),
        if (!low && result != null)
          Padding(
            padding: EdgeInsets.fromLTRB(pad.left, 0, pad.right, 12),
            child: result,
          ),
      ],
    );
  }
}
