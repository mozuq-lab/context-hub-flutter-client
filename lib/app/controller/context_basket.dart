part of '../controller.dart';

/// 別のAIへ渡す文脈（context）のコピーと、文脈かご。記録のタグから検索を開く。
extension HubControllerContextBasket on HubController {
  /// [key]（比べる形のタグ）で絞り込んだ検索を開くよう、画面に知らせる。
  void searchByTag(String key) {
    tagSearch = key;
    tagSearches++;
    _notifyListeners();
  }

  /// プロジェクト・人の画面（`project:ID`・`person:ID`）を開くよう、画面に知らせる（記録の本文の [[ ]] リンクから）。
  void openPage(String page) {
    pageRequest = page;
    pageRequests++;
    _notifyListeners();
  }

  Future<String> context(String project) async =>
      aiContext(await _verifiedRepository(), project);

  /// コピーと「AIと考える」の資料は同じ範囲に限る。宣言の未着や端末未確認時に旧まとめに戻らない。
  String aiContext(HubRepository repo, String? project, {int maxChars = 6000}) {
    final current = _forAI(repo);
    return project == null
        ? repo.vaultContext(maxChars: maxChars, work: current)
        : repo.context(project, maxChars: maxChars, work: current);
  }

  WorkView? _forAI(HubRepository repo) {
    if (!identical(repo, repository) || workSwitching && !workActive) {
      throw const FormatException(
        '本人の一覧を確認できません。同期とこの端末での利用開始を確認し、表示を更新してください。',
      );
    }
    return workActive ? work.view : null;
  }

  /// 問いについてAIに案を頼む直前にも、コピーと同じく確認中の変更を検出する。
  Future<HubRepository> verifiedForIdeas() async {
    try {
      return await _verifiedRepository();
    } catch (_) {
      throw const FormatException('最新の記録との一致を確かめられませんでした。表示を更新して開き直してください。');
    }
  }

  Future<void> _ensureBasket(VaultLocation target) async {
    if (_basketFor == target.identity) return;
    final loaded = await baskets.read(target.identity);
    if (location?.identity != target.identity) return;
    basket = loaded;
    _basketFor = target.identity;
  }

  /// この記録（訂正の前後は同じ1件）がかごに入っているか。
  bool inBasket(String recordId) {
    final repo = repository;
    if (repo == null) return basket.ids.contains(recordId);
    final key = repo.bundleKeyOf(recordId);
    return basket.ids.any((id) => repo.bundleKeyOf(id) == key);
  }

  /// かごに入っている記録のうち、今のVaultで見つからない記録。
  List<String> get missingInBasket {
    final repo = repository;
    if (repo == null) return const [];
    return basket.ids
        .where(
          (id) =>
              !HubRepository.bundleKinds.contains(repo.records[id]?.kind ?? ''),
        )
        .toList();
  }

  Future<void> _setBasket(Basket Function(Basket current) change) async {
    final target = location;
    if (target == null) return;
    await _ensureBasket(target);
    if (_basketFor != target.identity) {
      throw StateError('Vaultが切り替わりました。');
    }
    final next = change(basket);
    basket = next;
    _changed();
    await baskets.write(target.identity, next);
  }

  /// かごに入れる。入っていれば外す（訂正の前後も同じ1件として外す）。入れたらtrue。
  Future<bool> toggleBasket(String recordId) async {
    final repo = repository;
    if (repo == null) throw StateError('先にVaultを読み直してください。');
    final key = repo.bundleKeyOf(recordId);
    var added = false;
    await _setBasket((current) {
      if (current.ids.any((id) => repo.bundleKeyOf(id) == key)) {
        return Basket(
          ids: current.ids.where((id) => repo.bundleKeyOf(id) != key).toList(),
          maxChars: current.maxChars,
        );
      }
      if (!HubRepository.bundleKinds.contains(repo.records[recordId]?.kind)) {
        throw StateError('この記録はかごに入れられません。');
      }
      if (current.ids.length >= BasketStore.maxItems) {
        throw StateError('かごには${BasketStore.maxItems}件まで入れられます。');
      }
      added = true;
      return Basket(
        ids: [...current.ids, recordId],
        maxChars: current.maxChars,
      );
    });
    return added;
  }

  /// [recordIds]をかごから外す。
  Future<void> dropFromBasket(Set<String> recordIds) => _setBasket(
    (current) => Basket(
      ids: [
        for (final id in current.ids)
          if (!recordIds.contains(id)) id,
      ],
      maxChars: current.maxChars,
    ),
  );

  /// かごを、外す前の並び[ids]に戻す。その後に入れたものは、後ろに残す。
  Future<void> restoreBasket(List<String> ids) => _setBasket((current) {
    String key(String id) => repository?.bundleKeyOf(id) ?? id;
    final back = ids.map(key).toSet();
    return Basket(
      ids: [
        ...ids,
        for (final id in current.ids)
          if (!back.contains(key(id))) id,
      ].take(BasketStore.maxItems).toList(),
      maxChars: current.maxChars,
    );
  });

  /// かごの並びを変える。[newIndex]は移動後の位置。
  Future<void> moveInBasket(int oldIndex, int newIndex) =>
      _setBasket((current) {
        final ids = [...current.ids];
        if (oldIndex < 0 || oldIndex >= ids.length) return current;
        final id = ids.removeAt(oldIndex);
        ids.insert(newIndex.clamp(0, ids.length), id);
        return Basket(ids: ids, maxChars: current.maxChars);
      });

  Future<void> setBasketLimit(int maxChars) {
    if (!Basket.limits.contains(maxChars)) {
      throw StateError('文字数上限を選び直してください。');
    }
    final syncing = _markPreference('basket');
    return _setBasket((current) => Basket(ids: current.ids, maxChars: maxChars))
        .then((_) {
          if (syncing) _preferenceChangedSaved();
        });
  }

  /// かごの記録を、コピーの直前に読み直したVaultから1つの文章にまとめる。
  Future<({String text, List<String> included, List<String> omitted})>
  bundleContext() async {
    if (basket.ids.isEmpty) throw StateError('かごに記録がありません。');
    final parsed = await _verifiedRepository();
    // 読み直しの間にかごを変えた場合も、押した後のかごを使う。
    final ids = [...basket.ids], maxChars = basket.maxChars;
    if (ids.isEmpty) throw StateError('かごに記録がありません。');
    if (ids.any(
      (id) => !HubRepository.bundleKinds.contains(parsed.records[id]?.kind),
    )) {
      throw StateError('かごに見つからない記録があります。かごから外してください。');
    }
    return parsed.bundleContext(ids, maxChars: maxChars, work: _forAI(parsed));
  }
}
