part of '../controller.dart';

/// 最近開いたもの（プロジェクト・人・記録・項目の詳細・日付から振り返るの日）。端末内だけに残し、Vaultには書かない。
extension HubControllerRecent on HubController {
  Future<void> _ensureRecents(VaultLocation target) async {
    if (_recentsFor == target.identity) return;
    final loaded = await recentStore.read(target.identity);
    if (location?.identity != target.identity) return;
    // 読めなかったときは空として示し、読めたことにはしない（次の操作で読み直す）。
    recents = loaded ?? const [];
    if (loaded != null) _recentsFor = target.identity;
  }

  Future<void> _setRecents(
    List<RecentEntry> Function(List<RecentEntry> current) change,
  ) async {
    final target = location;
    if (target == null) return;
    await _ensureRecents(target);
    // 画面にはすぐ示し、保存は読み直した最新の履歴に同じ変更を当てる（読めなかった間の写しで上書きしない）。
    recents = List<RecentEntry>.unmodifiable(change(recents));
    _changed();
    final saved = await recentStore.update(target.identity, change);
    if (saved == null || location?.identity != target.identity) return;
    recents = saved;
    _recentsFor = target.identity;
    _changed();
  }

  /// 開いたものを先頭に置く（同じものは先頭へ移し、見出しを今のものにする）。
  /// 既に先頭にあって見出しも同じなら何もしない（画面を描き直すたびに書かない）。
  /// 履歴は補助なので、残せなくても画面の操作は止めない。
  Future<void> rememberRecent(String kind, String id, String title) async {
    if (!RecentEntry.valid(kind, id) || location == null) return;
    final entry = RecentEntry(kind, id, title);
    final first = recents.firstOrNull;
    if (_recentsFor == location!.identity &&
        first != null &&
        first.same(entry) &&
        first.title == entry.title) {
      return;
    }
    try {
      await _setRecents(
        (current) => [
          entry,
          for (final e in current)
            if (!e.same(entry)) e,
        ].take(RecentStore.maxItems).toList(),
      );
    } catch (_) {
      // 残せなくても閲覧は続ける。
    }
  }

  /// 1件を履歴から外す。
  Future<void> forgetRecent(RecentEntry entry) => _setRecents(
    (current) => [
      for (final e in current)
        if (!e.same(entry)) e,
    ],
  );

  /// このVaultの履歴を全部消す。
  Future<void> clearRecents() => _setRecents((_) => const []);
}
