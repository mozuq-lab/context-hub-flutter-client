import 'dart:async';
import 'dart:convert';

import '../core/error_report.dart';
import 'vault_access.dart';

/// 想定外のエラーをこの端末に残す。Vaultには書かず、アプリ専用領域の`errors.json`に保存する。外へは送らない。
///
/// 補助なので、読めない・書けないときもアプリの動きを変えない。[record]は何も投げない。
/// 画面の組み立ての途中からも呼ばれるため、記録したことを画面へ知らせない（描き直しの途中の描き直しを起こさない）。
class ErrorLog {
  ErrorLog(
    this.access, {
    this.version = '',
    this.os = '',
    DateTime Function()? now,
    this.writeEvery = const Duration(seconds: 10),
  }) : _now = now ?? DateTime.now;
  final VaultAccess access;
  final String version, os;
  final DateTime Function() _now;

  /// 続けて起きている間に書く間隔（描画のたびに起きるエラーで、書き込みを続けないため）。最初の1回はすぐ書く。
  final Duration writeEvery;

  static const fileName = 'errors.json';
  static const maxItems = 20;
  static const keepDays = 30;

  /// 状態ファイル（64KiBまで）に書く大きさの上限。
  static const budget = 60 * 1024;

  /// 開いている画面（`HubController`が知らせる。`project:ID`の形も受け取り、種類だけを残す）。
  String page = 'home';

  /// 記録（新しい順）。端末の記録を読むまでは、この起動中に起きた分だけを持つ。
  List<ErrorEntry> _items = [];
  bool _loaded = false;

  /// 端末にまだ書いていない変更があるか。
  bool _dirty = false;
  Timer? _timer;
  DateTime? _wrote;
  Future<void> _tail = Future.value();

  /// 想定外のエラーを残す。エラーの文は読まない。
  void record(Object error, StackTrace? stack) {
    try {
      _items = _merge([
        ErrorEntry.of(
          error,
          stack,
          page: page,
          version: version,
          os: os,
          at: _now(),
        ),
        ..._items,
      ]);
      _dirty = true;
      _writeSoon();
    } catch (_) {
      // 記録に失敗しても、元のエラーの扱いは変えない。
    }
  }

  void _writeSoon() {
    if (_timer != null) return;
    final wrote = _wrote;
    final wait = wrote == null
        ? Duration.zero
        : writeEvery - _now().difference(wrote);
    if (wait <= Duration.zero || wait > writeEvery) {
      unawaited(_save());
    } else {
      _timer = Timer(wait, () {
        _timer = null;
        unawaited(_save());
      });
    }
  }

  /// 日数の過ぎた記録を落とし、同じものをまとめ、新しい順に件数までにする。
  List<ErrorEntry> _merge(List<ErrorEntry> items) {
    final since = _now().toUtc().subtract(const Duration(days: keepDays));
    final merged = <ErrorEntry>[];
    for (final e in items) {
      if (e.last.isBefore(since)) continue;
      final i = merged.indexWhere(e.same);
      if (i < 0) {
        merged.add(e);
      } else {
        merged[i] = merged[i].last.isBefore(e.last)
            ? merged[i].merge(e)
            : e.merge(merged[i]);
      }
    }
    merged.sort((a, b) => b.last.compareTo(a.last));
    return merged.take(maxItems).toList();
  }

  /// 端末の記録を読み、読む前に起きた分と合わせる。読み出しそのものに失敗したときはfalse（書かずに次の機会に読み直す）。
  Future<bool> _load() async {
    if (_loaded) return true;
    final String? raw;
    try {
      raw = await access.readState(fileName);
    } catch (_) {
      return false;
    }
    final kept = <ErrorEntry>[];
    try {
      final value = raw == null ? null : jsonDecode(raw);
      if (value is Map && value['version'] == 1 && value['errors'] is List) {
        for (final v in value['errors'] as List) {
          final entry = ErrorEntry.fromJson(v);
          if (entry != null) kept.add(entry);
        }
      }
    } catch (_) {
      // 壊れた記録は空として扱う。
    }
    final merged = _merge([..._items, ...kept]);
    // 日数の過ぎた記録は、読んだときに端末からも消す。
    if (kept.length != _merge(kept).length) _dirty = true;
    _items = merged;
    _loaded = true;
    return true;
  }

  Future<void> _save() => _tail = _tail.then((_) async {
    try {
      // 端末の記録を読めないときも、描画のたびに読み直さないよう、間を空ける。
      if (_dirty) _wrote = _now();
      if (!await _load() || !_dirty) return;
      _dirty = false;
      var items = _items;
      String encode() => jsonEncode({
        'version': 1,
        'errors': [for (final e in items) e.toJson()],
      });
      var raw = encode();
      while (items.length > 1 && utf8.encode(raw).length > budget) {
        items = items.sublist(0, items.length - 1);
        raw = encode();
      }
      try {
        await access.writeState(fileName, raw);
      } catch (_) {
        // 書けなくても、この起動中の記録は見られる。次に起きたときにもう一度書く。
        _dirty = true;
      }
    } catch (_) {
      // 記録のための失敗で、アプリの動きを変えない。
    }
  });

  /// 起動時に、日数の過ぎた記録を端末から消す。
  Future<void> prune() => _save();

  /// 残っている記録（新しい順）。端末の記録を読めなければ、この起動中に起きた分だけ。
  Future<List<ErrorEntry>> read() async {
    await _save();
    return List.unmodifiable(_items = _merge(_items));
  }

  /// 記録をすべて消す。消せなければfalse。
  Future<bool> clear() async {
    _timer?.cancel();
    _timer = null;
    final done = Completer<bool>();
    _tail = _tail.then((_) async {
      try {
        await access.writeState(
          fileName,
          jsonEncode({'version': 1, 'errors': const []}),
        );
        _items = [];
        _loaded = true;
        _dirty = false;
        done.complete(true);
      } catch (_) {
        done.complete(false);
      }
    });
    return done.future;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
