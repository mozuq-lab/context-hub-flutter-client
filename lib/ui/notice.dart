import 'dart:async';

import 'package:flutter/material.dart';

import '../app/controller.dart';
import 'look/look.dart';
import 'look/phrase_text.dart';

/// 案内に付ける操作。
typedef NoticeAction = ({String label, VoidCallback onPressed});

/// 案内を出したときに、同じ文と操作を受け取る面（下から出る操作の一覧など、画面下の案内を隠す面が、開いている間だけ登録する）。
/// [duration]は出しておく時間（nullなら、閉じるか次の案内が出るまで残す）。
typedef NoticeListener = void Function(
  String text,
  NoticeAction? action,
  Duration? duration,
);
final noticeMirrors = <NoticeListener>{};

/// 本人の操作の結果の案内が出ているか。出ている間は自動の知らせで置き換えず、閉じてから待たせていた知らせを出す
/// （「取り消す」が、読む前に別の知らせに変わらないように）。
final noticeHeld = ValueNotifier(false);
Object? _held;

/// 案内を出す画面を作り直したときに、前の画面の案内を待たない。
void resetNotices() {
  _held = null;
  noticeHeld.value = false;
}

/// 画面下に案内を出す。
///
/// 前の案内が表示中・順番待ちでも待たせず、新しい案内に置き換える。
/// SnackBarの既定では前の案内が消えるまで（約4秒）次が出ないため、続けて操作したときの結果が遅れて見えていた。
///
/// [action]を渡すと、案内の右に押せる操作を出す。操作の付いた案内は、押すか閉じるか次の案内が出るまで残る。
/// [duration]を渡すと、操作が付いていてもその時間で消える（読み上げなどを使っていて急げないときは残す）。
/// [automatic]は、本人の操作の結果ではない知らせ（同期で届いた変更など）。[noticeHeld]の間は出さない。
/// 知らせの操作は画面を移すもので、下から出る面の中では使えないため、面には文だけを渡す。
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> notice(
  BuildContext context,
  String text, {
  NoticeAction? action,
  Duration? duration,
  bool automatic = false,
}) {
  final shownFor = duration ?? noticeDuration(text),
      persist =
          action != null &&
          (duration == null || MediaQuery.accessibleNavigationOf(context));
  for (final mirror in noticeMirrors.toList()) {
    mirror(text, automatic ? null : action, persist ? null : shownFor);
  }
  final wide = MediaQuery.sizeOf(context).width >= hubWideWindow;
  // 前の案内は、消える動きを待たずに外す。順番待ちにすると、続けて操作したときに、
  // まだ出ていない案内の「取り消す」を下げられず、押しても何も起きないまま残るため。
  final messenger = ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..removeCurrentSnackBar();
  final shown = messenger.showSnackBar(
    SnackBar(
      content: PhraseText(text),
      duration: shownFor,
      persist: persist,
      behavior: SnackBarBehavior.floating,
      // 広い画面では読みやすい幅にとどめ、狭い画面では左右の余白だけ空ける。
      width: wide ? 560 : null,
      showCloseIcon: true,
      action: action == null
          ? null
          : SnackBarAction(label: action.label, onPressed: action.onPressed),
    ),
  );
  // 前の案内が閉じたときの後始末で、後から出した案内の印を外さない。
  final token = automatic ? null : Object();
  _held = token;
  noticeHeld.value = !automatic;
  if (token != null) {
    unawaited(
      shown.closed.then((_) {
        if (_held != token) return;
        _held = null;
        noticeHeld.value = false;
      }),
    );
  }
  return shown;
}

/// 案内を出しておく時間。長い文ほど長く出す（4〜10秒）。
Duration noticeDuration(String text) =>
    Duration(milliseconds: (2000 + text.length * 80).clamp(4000, 10000));

/// 操作を行い、失敗したら理由を案内に出す（押しても何も起きないように見せない）。
Future<void> guarded(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
}
