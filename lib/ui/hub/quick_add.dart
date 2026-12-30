import 'package:flutter/widgets.dart';

import '../../core/intake_features.dart' show unassignedScope;

/// 次の一手を1行で足す欄の書きかけ。
///
/// 設定を開いたり、Vaultを切り替えたりすると、画面は作り直される。書いた文を失わないよう、画面の外（アプリの枠）で持つ。
/// 書いたVaultと足す先（プロジェクトのID。「今日」と「次の一手」の欄では、プロジェクト未定）ごとに分けて、別のVaultや別の
/// プロジェクトの欄には出さない。端末のメモリにだけ持つ。
class QuickAddDrafts extends ChangeNotifier {
  final Map<(String?, String), TextEditingController> _fields = {};
  final Set<(String?, String)> _saving = {};

  /// [vault]の、[scope]へ足す欄の文。
  TextEditingController of(String? vault, [String scope = unassignedScope]) =>
      _fields.putIfAbsent((vault, scope), TextEditingController.new);

  /// [vault]の、[scope]へ足す欄の文を保存している途中か（2回押しても1件だけ足す）。
  bool saving(String? vault, [String scope = unassignedScope]) =>
      _saving.contains((vault, scope));

  void setSaving(
    String? vault,
    bool value, [
    String scope = unassignedScope,
  ]) {
    final at = (vault, scope);
    if (value ? _saving.add(at) : _saving.remove(at)) notifyListeners();
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }
}
