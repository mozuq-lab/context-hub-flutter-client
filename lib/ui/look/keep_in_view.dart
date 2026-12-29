import 'dart:async';

import 'package:flutter/widgets.dart';

/// [active]になったときに、見えるところまで送る部品（開いた操作や、選んだ画面の印が、隠れたままにならないように）。
class KeepInView extends StatefulWidget {
  const KeepInView({super.key, this.active = true, required this.child});
  final bool active;
  final Widget child;

  @override
  State<KeepInView> createState() => _KeepInViewState();
}

class _KeepInViewState extends State<KeepInView> {
  @override
  void initState() {
    super.initState();
    if (widget.active) _show();
  }

  @override
  void didUpdateWidget(KeepInView old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _show();
  }

  void _show() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    for (final policy in [
      ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    ]) {
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          alignmentPolicy: policy,
        ),
      );
    }
  });

  @override
  Widget build(BuildContext context) => widget.child;
}
