import 'package:flutter/widgets.dart';

/// Androidの「戻る」で、アプリを閉じる代わりに[onBack]を行う。[onBack]がnullなら、ふつうに閉じる。
///
/// 1つの画面に1つだけ置く（重ねて置くと、1回の「戻る」で全部が動く）。
class BackTo extends StatelessWidget {
  const BackTo(this.onBack, {super.key, required this.child});
  final VoidCallback? onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: onBack == null,
    onPopInvokedWithResult: (popped, _) {
      if (!popped) onBack?.call();
    },
    child: child,
  );
}
