part of '../repository.dart';

/// 確認待ちの方針の候補の置き場（本体のitem-folds.tsの`_policies`）。キーは候補ID。
const policyFoldScope = '_policies';

/// ほぼ同じ行として本体が代表の行へまとめた行と、「分ける」依頼の反映待ち。
/// 本体はまとめた行を欄・件数・項目一覧の`items`から外し、`folds`に残す。アプリは代表の行に「似た行N件をまとめています」と添え、分けられるようにする。
extension HubRepositoryFolds on HubRepository {
  /// 置き場のまとめた行（プロジェクトか`_unassigned`）。
  List<FoldedRow> foldsIn(String scope) => scope == unassignedScope
      ? unassignedFolds
      : projects[scope]?.folds ?? const [];

  /// 代表の行（項目キー）へまとめた行。分ける依頼の反映を待っている行も含める（行に「反映待ち」と示す）。
  List<FoldedRow> foldsInto(String scope, String key) =>
      [for (final f in foldsIn(scope)) if (f.intoKey == key) f];

  /// 提案の行（項目キーのない行）へまとめた行。代表の提案は、根拠の入力IDと本文で探す。
  List<FoldedRow> foldsIntoProposal(
    String projectId,
    String inputId,
    String text,
  ) => [
    for (final f in foldsIn(projectId))
      if (f.intoSection == 'proposal' &&
          f.intoInputId == inputId &&
          f.intoText == text)
        f,
  ];

  /// 項目一覧の`folds`。形の合わない記録は飛ばし（ほかの行と項目は読む）、飛ばしたことを読取の注意に残す。
  List<FoldedRow> _readFolds(String path, Object? raw) {
    final rows = FoldedRow.parseAll(raw);
    if (raw is List && rows.length < raw.take(2000).length) {
      warnings.add('$path: まとめた似た行の記録のうち${raw.take(2000).length - rows.length}件を読めませんでした。同期の後に読み直してください。');
    }
    return rows;
  }

  /// 反映を待っている、この行を分ける依頼のREQ ID。
  String? unfoldRequestIdFor(String scope, String key) =>
      _outstandingUnfolds['$scope/$key'];

  /// 分ける依頼の反映状況。行がまとめから外れていれば反映済みとする。
  /// 方針の候補は確認待ち一覧（別のファイル）で示すので、受け取った後も反映待ちとして残す。確認待ちの画面は、候補がまだまとめられている間だけこれを見る。
  void _unfoldRequest(IntakeStatus item, Map<String, dynamic> m) {
    final scope = m['project_id'] as String, key = m['item_key'] as String;
    if (scope == policyFoldScope) {
      if (item.state == 'waiting' || item.state == 'accepted') {
        _outstandingUnfolds['$scope/$key'] = item.id;
      }
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取りました。「確認」の一覧が更新されると、候補が「確認」へ戻ります。';
      }
      return;
    }
    final still = foldsIn(scope).any((f) => f.key == key);
    if (item.state == 'waiting' || (item.state == 'accepted' && still)) {
      _outstandingUnfolds['$scope/$key'] = item.id;
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。現状の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '分けた行をMac miniが元の欄へ戻しました。';
    }
  }

  /// 受付の一覧に出す、分ける依頼の見出しの本文。まとめた行が見つからなければ空文字。
  String _unfoldTitle(String scope, String key) =>
      foldsIn(scope).where((f) => f.key == key).firstOrNull?.text ?? '';
}
