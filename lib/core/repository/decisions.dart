part of '../repository.dart';

/// 決めたことの一覧（本体が`90_system/decisions.json`に書く派生物）の読み取りと、一覧への依頼（item-decision-mark）の反映。
extension HubRepositoryDecisions on HubRepository {
  /// 一覧を読む。対応前の本体（`intake-features.json`の`item_decisions`がない）では読まない。
  void _readDecisions() {
    if (!intakeFeatures.decisions) return;
    final raw = _files[decisionsPath];
    if (raw == null) return;
    try {
      final record = JsonRecord.decode(raw);
      if (newerSchema(record.raw)) {
        _noteNewer(decisionsPath);
        return;
      }
      decisions = Decisions.read(record);
    } catch (error) {
      _problem(decisionsPath, error);
    }
  }

  /// プロジェクトの決めたこと。一覧がなければnull（統合したプロジェクトの分は、本体が統合先にまとめる）。
  ProjectDecisions? decisionsFor(String projectId) =>
      decisions?.projects[projectId];

  /// この未解決に今出す「前に決めています」。片付けた・一覧を書いた後に置き場が変わった項目と、
  /// 返事（考え直す・別の問い）を依頼済みの組には出さない（依頼済みは[decisionReplyRequestIdFor]で示す）。
  DecisionRepeat? decisionRepeatFor(String projectId, NowItemRef item) {
    if (item.section != 'open' || item.resolved || item.someday) {
      return null;
    }
    return decisions?.repeats
        .where((r) => r.projectId == projectId && r.itemKey == item.key)
        .firstOrNull;
  }

  /// 反映を待っている、似た未解決への返事の依頼（操作つき）。
  ({String id, String action})? decisionReplyRequestFor(String itemKey) =>
      _outstandingDecisionReplies[itemKey];

  /// 反映を待っている、一覧へ入れる・外す依頼（解決の記録IDごと）。
  String? decisionListRequestIdFor(String resolutionId) =>
      _outstandingDecisionLists[resolutionId];

  /// 依頼の反映状況。本体が書き直した一覧に結果が出ていれば反映済みとする。
  /// 受け付けた後に作り直した一覧があるのに結果と違うなら、その後の別の操作で変わったもの（外してから入れ直したなど）なので、待たない。
  void _decisionMarkRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    DateTime? received,
  ) {
    final project = m['project_id'] as String,
        resolution = m['resolution_id'] as String,
        action = m['action'] as String,
        key = m['item_key'] as String?;
    final list = decisionsFor(resolveProject(project)),
        repeat = decisions?.repeats.where((r) => r.itemKey == key).firstOrNull;
    final shown = switch (action) {
      // 載せる件数には上限があるので、入れたものは「ふつうに解決にした」から消えたことで見分ける。
      'include' => list?.plain.any((d) => d.resolution == resolution) ?? false,
      'exclude' =>
        list?.decisions.any((d) => d.resolution == resolution) ?? false,
      'revisit' => repeat != null && !repeat.revisiting,
      'keep' => repeat != null && repeat.revisiting,
      _ => repeat != null && repeat.decision.resolution == resolution,
    };
    final listedAt = timestamp(decisions?.generatedAt),
        newer =
            listedAt != null && received != null && listedAt.isAfter(received);
    if (item.state == 'waiting' ||
        (item.state == 'accepted' && shown && !newer)) {
      if (key == null) {
        _outstandingDecisionLists[resolution] = item.id;
      } else {
        _outstandingDecisionReplies[key] = (id: item.id, action: action);
      }
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。決めたことの一覧の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '「${decisionMarkActionLabels[action]}」をMac miniが反映しました。';
    }
  }
}
