import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/tap.dart';
import '../notice.dart';
import '../undo.dart';
import 'hub_view.dart';
import 'session.dart';

/// 「確認」の種類の画面で、いくつか選んでからまとめて決める、下の帯（方針の候補・やることの候補）。
extension HubConfirmBar on HubViewState {
  /// 下に付けておく帯。[name]は、帯の鍵と、送っている間の印（[barSending]）に使う。
  Widget confirmBar(String name, Widget child) {
    final look = HubLook.of(context);
    return NoticeFloor(
      child: PressOnce(
        child: FocusBlock(
          child: Container(
            key: Key(name),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: look.line)),
            ),
            padding: EdgeInsets.fromLTRB(0, 14, 0, look.touch ? 12 : 26),
            child: child,
          ),
        ),
      ),
    );
  }

  /// 帯に並べるボタンと文字の操作。
  Widget barButtons(List<Widget> children) => Wrap(
    spacing: 24,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );

  /// 帯[name]の操作を送っているか。
  bool barSending(String name) => nextSending.contains(name);

  /// 帯[name]の操作を1回だけ送る。
  Future<void> sendFromBar(
    String name,
    Future<void> Function(ConfirmSession session) run,
  ) async {
    if (nextShifting || !nextSending.add(name)) return;
    final session = confirming;
    refresh(() {});
    await nextInTurn(() => run(session));
    nextSending.remove(name);
    if (mounted) refresh(() {});
  }

  /// まとめて送った結果を案内する。残りがなければ帯は次の描き直しでなくなるので、描き直してから出す（なくなった帯の分だけ、
  /// 案内が浮いたままにならないように）。
  void tellFromBar(BulkResult<Object?> result, String done) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) bulkNotice(context, c, result, done);
      });
}
