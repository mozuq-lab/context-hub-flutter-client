import 'package:flutter/material.dart';

/// 見出しのない書く欄[child]に付ける、読み上げの名前[name]。
///
/// 欄が空の間は、欄の中の案内（`hintText`）が読まれる。書き始めると案内は消えるので、そのときだけ名前を付ける（空の間にも付けると、
/// 同じことを2回読む）。
class FieldName extends StatelessWidget {
  const FieldName(
    this.name, {
    super.key,
    required this.controller,
    required this.child,
  });
  final String name;
  final TextEditingController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    // 書き始めたときに読み上げの項目が入れ替わると、止まっていたところから外れるので、いつも1つの項目にしておく。
    builder: (context, child) => Semantics(
      container: true,
      label: controller.text.isEmpty ? null : name,
      child: child,
    ),
    child: child,
  );
}
