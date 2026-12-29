import 'package:flutter/widgets.dart';

/// 「次の一手」の、1行で足す欄の書きかけ。
///
/// 設定を開いたり、Vaultを切り替えたりすると、「次の一手」の画面は作り直される。書いた文を失わないよう、画面の外（アプリの枠）で持つ。
/// 書いたVaultごとに分けて、別のVaultの欄には出さない。端末のメモリにだけ持つ。
class QuickAddDrafts extends ChangeNotifier {
  final Map<String?, TextEditingController> _fields = {};
  final Set<String?> _saving = {};

  /// [vault]の欄の文。
  TextEditingController of(String? vault) =>
      _fields.putIfAbsent(vault, TextEditingController.new);

  /// [vault]の欄の文を保存している途中か（2回押しても1件だけ足す）。
  bool saving(String? vault) => _saving.contains(vault);

  void setSaving(String? vault, bool value) {
    if (value ? _saving.add(vault) : _saving.remove(vault)) notifyListeners();
  }

  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }
}
