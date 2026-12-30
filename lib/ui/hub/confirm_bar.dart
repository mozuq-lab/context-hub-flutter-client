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

  /// 帯[name]の操作を1回だけ送り、結果を案内する。
  ///
  /// [ask]は、送る前に確かめる画面（「はい」でtrue）。押した分を受けるかは、確かめる前に決める（答えた後では捨てない）。
  /// キーボードで押していたら、送った後に、[next]の名前（[nextLine]）のところ、なければ一覧の先頭へ、止まる場所を移す。
  Future<void> sendFromBar(
    String name,
    Future<BarSent> Function(ConfirmSession session) run, {
    Future<bool> Function()? ask,
    String Function()? next,
  }) async {
    if (nextShifting || barSending(name)) return;
    final session = confirming,
        held = nextMiddle.currentState?.hasFocus ?? false,
        // 送っている間に設定を開いたときなど、この画面がなくなっても、結果を案内する。
        root = Navigator.of(
          context,
          rootNavigator: true,
        ).context;
    if (ask != null && (!await ask() || !mounted)) return;
    if (!nextSending.add(name)) return;
    refresh(() {});
    final sent = await nextInTurn(() => run(session));
    nextSending.remove(name);
    if (mounted) {
      refresh(() {});
      if (held) focusNext(next?.call());
    }
    if (sent == null) return;
    // 残りがなければ帯は次の描き直しでなくなるので、描き直してから出す（なくなった帯の分だけ、案内が浮いたままにならないように）。
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        final at = mounted ? context : root;
        if (at.mounted) {
          bulkNotice(
            at,
            c,
            sent.result,
            sent.done,
            undoneEach: sent.undoneEach,
          );
        }
      })
      ..ensureVisualUpdate();
  }
}

/// 帯から送った結果。[done]は、全部送れたときの案内。[undoneEach]は、取り消せた依頼ごとに行うこと（[bulkNotice]と同じ）。
typedef BarSent = ({
  BulkResult<Object?> result,
  String done,
  void Function(String requestId)? undoneEach,
});
