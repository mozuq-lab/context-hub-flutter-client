import 'dart:async' show scheduleMicrotask;

import 'package:flutter/widgets.dart';

import 'focus_block.dart';

/// 画面や面を重ねて開いたら、キーボードの止まるところを、いちばん手前へ移す。閉じたら、開いたときに押したところへ戻す。
///
/// 押したのと同じ描き直しで、押したボタンが押せなくなると（書く面を開いている間は、ほかの書く操作を止める）、Flutterは、後ろの画面で
/// その前に止まっていたところへ戻す。そのままでは、打った字がどこにも入らず、Enterで後ろの画面のボタンを押してしまう。
class FocusOnTop extends NavigatorObserver {
  final _pressed = Expando<({FocusNode node, FocusColumnState? column})>();

  static FocusScopeNode? _scopeOf(ModalRoute<dynamic> route) {
    final inside = route.subtreeContext;
    return inside == null || !inside.mounted || !route.isCurrent
        ? null
        : FocusScope.of(inside, createDependency: false);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null || route is! ModalRoute) return;
    final node = FocusManager.instance.primaryFocus;
    if (node != null && node is! FocusScopeNode) {
      _pressed[route] = (
        node: node,
        column: node.context?.findAncestorStateOfType<FocusColumnState>(),
      );
    }
    // 開いた面が自分で決めた欄（なければ面そのもの）へ。もう止まっていれば、変わらない。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scopeOf(route)?.requestFocus(),
    );
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final from = _pressed[route];
    if (from == null || previousRoute is! ModalRoute) return;
    // Flutterが戻すところ（中の画面が持つ、最後に止まっていたところ）。
    FocusNode? given = _scopeOf(previousRoute);
    while (given is FocusScopeNode && given.focusedChild != null) {
      given = given.focusedChild;
    }
    // 押したところは、閉じた後の描き直しで、また押せるようになる。行き先が決まるのは、その後。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => scheduleMicrotask(() {
        final now = FocusManager.instance.primaryFocus,
            lost = now is FocusScopeNode;
        // 閉じた画面が、別のところへ移していれば、そのままにする。
        if (_scopeOf(previousRoute)?.hasFocus != true ||
            !lost && now != given) {
          return;
        }
        if (from.node.context != null && from.node.canRequestFocus) {
          from.node.requestFocus();
        } else if (lost && from.column?.mounted == true) {
          from.column!.stay();
        }
      }),
    );
  }
}
