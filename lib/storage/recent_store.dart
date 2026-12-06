import 'dart:async';
import 'dart:convert';

import '../core/parser.dart' show projectIdPattern;
import '../core/people.dart' show personIdPattern;
import 'vault_access.dart';

/// 最近開いたものの種類。プロジェクト・人・記録（メモなど）・項目の詳細・日付から振り返るの日。
const recentKinds = ['project', 'person', 'record', 'item', 'day'];

/// 最近開いたもの1件。[id]は種類ごとの鍵（項目は`置き場:項目キー`、日はYYYY-MM-DD）。
/// [title]は開いたときの見出しで、開くときは今のVaultで引き直す。
class RecentEntry {
  RecentEntry(this.kind, this.id, String title, {DateTime? at})
    : title = clipTitle(title),
      at = (at ?? DateTime.now()).toUtc();
  final String kind, id, title;
  final DateTime at;

  /// 項目の鍵。[scope]はプロジェクトIDかプロジェクト未定の置き場。
  static String itemId(String scope, String key) => '$scope:$key';

  /// 項目の鍵を置き場と項目キーに分ける。形が違えばnull。
  static ({String scope, String key})? splitItem(String id) {
    final i = id.lastIndexOf(':');
    if (i < 1) return null;
    return (scope: id.substring(0, i), key: id.substring(i + 1));
  }

  static final _record = RegExp(r'^record-[a-f0-9]{24}$'),
      _itemKey = RegExp(r'^[a-f0-9]{64}$'),
      _scope = RegExp(r'^(_unassigned|[a-z0-9][a-z0-9-]{1,40})$'),
      _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// 種類と鍵が読める形か（壊れた・古い形の記録は読み飛ばす）。
  static bool valid(String kind, String id) => switch (kind) {
    'project' => projectIdPattern.hasMatch(id),
    'person' => personIdPattern.hasMatch(id),
    'record' => _record.hasMatch(id),
    'item' => switch (splitItem(id)) {
      final s? => _scope.hasMatch(s.scope) && _itemKey.hasMatch(s.key),
      null => false,
    },
    'day' =>
      _day.hasMatch(id) &&
          DateTime.tryParse(id) != null &&
          DateTime.parse(id).toIso8601String().startsWith(id),
    _ => false,
  };

  /// 見出しは1行・[titleChars]文字まで（サロゲートペアを分けない）。
  static const titleChars = 120;
  static String clipTitle(String title) {
    final line = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    return line.runes.length > titleChars
        ? '${String.fromCharCodes(line.runes.take(titleChars - 1))}…'
        : line;
  }

  bool same(RecentEntry other) => kind == other.kind && id == other.id;

  Map<String, String> toJson() => {
    'kind': kind,
    'id': id,
    'title': title,
    'at': at.toIso8601String(),
  };

  static RecentEntry? fromJson(Object? value) {
    if (value
        case {
          'kind': final String kind,
          'id': final String id,
          'title': final String title,
          'at': final String at,
        }
        when valid(kind, id) && DateTime.tryParse(at) != null) {
      return RecentEntry(kind, id, title, at: DateTime.parse(at));
    }
    return null;
  }
}

/// 最近開いたものを端末に残す。Vaultには書かず、アプリ専用領域の`recent.json`にVaultのidentityごとに保存する。
/// 端末の間ではそろえない（どこで何を開いたかは端末ごとのもの）。
///
/// 補助なので、読めない・書けないときも閲覧を止めない。書き込みは直列にする。
class RecentStore {
  RecentStore(this.access);
  final VaultAccess access;
  static const fileName = 'recent.json';

  /// 1つのVaultに残す件数。
  static const maxItems = 30;

  /// 残すVaultの数。超えたら最後に開いたのが古いVaultの履歴から捨てる。
  static const maxVaults = 10;

  /// 状態ファイル（64KiBまで）に書く履歴の大きさの上限。
  static const budget = 60 * 1024;

  Map<String, List<RecentEntry>>? _vaults;
  Future<void>? _loading;

  /// 状態ファイルを読めなかった（壊れた内容ではなく、読み出しそのものの失敗）。
  /// ほかのVaultの履歴を消さないよう、読めるまで書かずに次の操作で読み直す。
  bool _unreadable = false;
  Future<void> _tail = Future.value();

  Future<void> _load() => _loading ??= _read();

  Future<void> _read() async {
    final vaults = <String, List<RecentEntry>>{};
    _unreadable = false;
    String? raw;
    try {
      raw = await access.readState(fileName);
    } catch (_) {
      _unreadable = true;
    }
    try {
      final value = raw == null ? null : jsonDecode(raw);
      if (value is Map && value['version'] == 1 && value['vaults'] is Map) {
        for (final e in (value['vaults'] as Map).entries) {
          if (e.key is! String || e.value is! List) continue;
          final items = <RecentEntry>[];
          for (final v in e.value as List) {
            final entry = RecentEntry.fromJson(v);
            if (entry == null || items.any(entry.same)) continue;
            items.add(entry);
            if (items.length == maxItems) break;
          }
          if (items.isNotEmpty) vaults[e.key as String] = items;
        }
      }
    } catch (_) {
      // 読めない記録は空の履歴として扱う。
    }
    _vaults = vaults;
  }

  /// [identity]のVaultで最近開いたもの（新しい順）。状態ファイルを読めなかったときはnull（空の履歴とは分ける）。
  /// 先に頼んだ書き込みが済んでから読む（Vaultを切り替えて戻ったときに、書く前の履歴を読まないように）。
  Future<List<RecentEntry>?> read(String identity) async {
    await _tail;
    if (_unreadable) _loading = null;
    await _load();
    if (_unreadable) return null;
    return List.unmodifiable(_vaults![identity] ?? const <RecentEntry>[]);
  }

  /// [identity]のVaultの履歴を[items]（新しい順）に置き換える。空なら消す。
  Future<List<RecentEntry>?> write(String identity, List<RecentEntry> items) =>
      update(identity, (_) => items);

  /// [identity]のVaultの履歴を、保存されている最新の履歴に[change]を当てたものにする（空なら消す）。
  /// 画面が持っている写しではなく読み直した履歴に当てるので、読めなかった間の写しで保存済みの履歴を消さない。
  /// 書いた後の履歴を返す。状態ファイルを読めないときは書かずにnullを返す。
  Future<List<RecentEntry>?> update(
    String identity,
    List<RecentEntry> Function(List<RecentEntry> current) change,
  ) {
    final next = _tail.then((_) async {
      if (_unreadable) _loading = null;
      await _load();
      if (_unreadable) return null;
      final vaults = _vaults!;
      final items = change(
        List.unmodifiable(vaults[identity] ?? const <RecentEntry>[]),
      ).take(maxItems).toList();
      if (items.isEmpty) {
        vaults.remove(identity);
      } else {
        vaults[identity] = items;
      }
      while (vaults.length > maxVaults) {
        final oldest = vaults.entries.reduce(
          (a, b) => a.value.first.at.isBefore(b.value.first.at) ? a : b,
        );
        vaults.remove(oldest.key);
      }
      String encode() => jsonEncode({
        'version': 1,
        'vaults': {
          for (final e in vaults.entries)
            e.key: [for (final i in e.value) i.toJson()],
        },
      });
      // 状態ファイルは64KiBまで。超えるときは、ほかのVaultの古い履歴から、次に今のVaultの古い履歴から捨てる
      // （上限を超えて保存できないまま、以後の履歴を黙って失わないように）。
      var raw = encode();
      while (utf8.encode(raw).length > budget) {
        final others = vaults.entries.where((e) => e.key != identity).toList();
        if (others.isNotEmpty) {
          final oldest = others.reduce(
            (a, b) => a.value.first.at.isBefore(b.value.first.at) ? a : b,
          );
          vaults.remove(oldest.key);
        } else if (items.length > 1) {
          items.removeLast();
          vaults[identity] = items;
        } else {
          break;
        }
        raw = encode();
      }
      try {
        await access.writeState(fileName, raw);
      } catch (_) {
        // 保存に失敗しても、この起動中の履歴はそのまま使える。
      }
      return List<RecentEntry>.unmodifiable(items);
    });
    _tail = next.then((_) {}, onError: (Object _) {});
    return next;
  }
}
