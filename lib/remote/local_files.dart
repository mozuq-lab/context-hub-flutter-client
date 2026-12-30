import 'dart:convert';
import 'dart:io';

/// アプリ専用領域のファイル。ファイル同期を使わない端末（iPad）で、設定・操作journal・記録の写し・未送信の依頼を置く。
///
/// 一時ファイルへ書いてfsyncし、名前を変えて公開する（途中で止まっても、前の内容か新しい内容のどちらかになる）。
/// 読み書きは1つのアプリの中だけで行い、同じ名前への書き込みは呼び出し元が直列にする。
class LocalFiles {
  LocalFiles(this.root);
  final Directory root;
  static var _temp = 0;

  File _file(String path) {
    if (path
        .split('/')
        .any((p) => !RegExp(r'^[A-Za-z0-9_-][A-Za-z0-9_.-]{0,120}$').hasMatch(p))) {
      throw const FormatException('保存先の名前が正しくありません。');
    }
    return File('${root.path}/$path');
  }

  Future<String?> read(String path) async {
    final file = _file(path);
    try {
      return await file.readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  /// [exclusive]なら、既にあるときに書かずに失敗する。
  Future<void> write(String path, String raw, {bool exclusive = false}) async {
    final file = _file(path);
    await file.parent.create(recursive: true);
    final temp = File('${file.parent.path}/.ctx-$pid-${_temp++}.tmp');
    try {
      await temp.writeAsString(raw, encoding: utf8, flush: true);
      // 確かめてから公開するまでの間に、同じ名前のほかの書き込みを挟まないよう、待たずに続ける。
      if (exclusive && file.existsSync()) {
        throw FileSystemException('既にあります', path);
      }
      temp.renameSync(file.path);
    } catch (_) {
      try {
        await temp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<void> delete(String path) async {
    try {
      await _file(path).delete();
    } on PathNotFoundException {
      // もうない。
    }
  }

  /// フォルダーのすぐ下の、ファイルとフォルダーの名前。書きかけの一時ファイルは除く。
  Future<List<String>> list(String path) async {
    final dir = Directory(_file(path).path);
    if (!await dir.exists()) return const [];
    return [
      await for (final entry in dir.list(followLinks: false))
        if (entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty) case final name
            when !name.startsWith('.'))
          name,
    ]..sort();
  }
}
