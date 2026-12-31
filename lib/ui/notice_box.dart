import 'package:flutter/material.dart';

import 'look/buttons.dart';
import 'look/look.dart';
import 'look/marks.dart';

/// 画面やダイアログの中に置く、囲んだ知らせ。[error]は、失敗や遅れのように手当てが要るもの（朱）。
class NoticeBox extends StatelessWidget {
  const NoticeBox(
    this.text, {
    super.key,
    this.error = false,
    this.live = false,
    this.action,
  });
  final String text;
  final bool error;

  /// 操作の途中で出る知らせか（出たときに、読み上げる）。[error]は、いつも読み上げる。
  final bool live;

  /// 知らせの下に置く、手当てをする画面への入口。
  final ({Key key, String label, VoidCallback? onPressed})? action;

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Semantics(
      container: true,
      liveRegion: error || live,
      child: HubNote(
        late: error,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (error) ...[
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: AlertMark(),
                ),
                const SizedBox(width: 9),
              ],
              Expanded(
                child: Text(text, style: look.bodyStyle.copyWith(height: 1.55)),
              ),
            ],
          ),
          if (action case final action?)
            HubLink(
              action.label,
              key: action.key,
              size: look.small,
              onPressed: action.onPressed,
            ),
        ],
      ),
    );
  }
}
