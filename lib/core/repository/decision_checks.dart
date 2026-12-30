part of '../repository.dart';

/// 決めたことの答え合わせ（`90_system/decision-checks/DCK-*.json`）の読み取りと、答えの依頼の反映。
/// 本体の`decisionCheckViews`と同じく、解決の記録IDごとに最後の記録を見て、今も解決のままのもの（未解決に戻していない）を
/// 答えを待つ答え合わせに、よかった・まずかったで答えたものを答えた答え合わせにする。
extension HubRepositoryDecisionChecks on HubRepository {
  /// 記録を読む。読めない記録は注意に出し、ほかの記録は読む。
  void _readDecisionChecks() {
    final out = <DecisionCheck>[];
    for (final e in _files.entries) {
      final match = decisionCheckPathPattern.firstMatch(e.key);
      if (match == null) continue;
      try {
        final record = JsonRecord.decode(e.value);
        if (newerSchema(record.raw)) {
          _noteNewer(e.key);
          continue;
        }
        out.add(DecisionCheck.read(record, match[1]!));
      } catch (error) {
        _problem(e.key, error);
      }
    }
    out.sort((a, b) => a.id.compareTo(b.id));
    decisionChecks = out;
  }

  /// 解決の記録IDごとの最後の記録を、今の置き場（統合先）と項目キーに読み替えた答え合わせ。
  /// 解決の記録がまだ届いていない（解決の記録を書く前に止まった）記録は出さない。
  ({List<DecisionCheckView> pending, List<DecisionCheckView> answered})
  _collectDecisionChecks() {
    final latest = <String, DecisionCheck>{};
    for (final r in decisionChecks) {
      latest[r.resolution] = r;
    }
    final excluded = {for (final e in _exclusions.values) e.id};
    final pending = <DecisionCheckView>[], answered = <DecisionCheckView>[];
    for (final r in latest.values) {
      final at = _resolutionTimes[r.resolution];
      if (at == null ||
          _reopenIds.contains(r.resolution) ||
          excluded.contains(r.resolution)) {
        continue;
      }
      final key = _checkedItemKey(r);
      final view = DecisionCheckView(
        record: r,
        scope: resolveProject(r.projectId),
        itemKey: key,
        resolvedOn: hubToday(at),
        chosen: _resolutionDecisions[r.resolution]?.chosen,
        answeredOn: r.answered ? hubToday(r.createdAt) : null,
      );
      if (r.answered) {
        answered.add(view);
      } else if (_checkStands(r)) {
        pending.add(view);
      }
    }
    int order(DecisionCheckView a, DecisionCheckView b) {
      final on = a.record.checkOn.compareTo(b.record.checkOn);
      return on != 0
          ? on
          : a.record.resolution.compareTo(b.record.resolution);
    }

    return (pending: pending..sort(order), answered: answered..sort(order));
  }

  /// 答え合わせの対象の項目の、いまの置き場（統合先）でのキー。
  String _checkedItemKey(DecisionCheck r) => _settledItemKey({
    'project_id': r.projectId,
    'item_key': r.itemKey,
    'section': 'open',
    'input_id': r.inputId,
    'text': r.text,
  });

  /// 答え合わせの対象の決めごとが、いまも生きているか（元に戻した・外した・決め直したものは、もう聞かない）。
  bool _checkStands(DecisionCheck r) =>
      !_reopenIds.contains(r.resolution) &&
      _latestResolutions[_checkedItemKey(r)] == r.resolution;

  /// 答え合わせの日が来た（[today]以前の）、まだ答えていない答え合わせ（答え合わせの日の古い順）。
  /// 答えを依頼して反映を待っているものも含める（行に「反映待ち」と出す）。
  List<DecisionCheckView> dueDecisionChecks([String? today]) {
    final day = today ?? hubToday();
    return [
      for (final v in _decisionChecks.pending)
        if (v.record.checkOn.compareTo(day) <= 0) v,
    ];
  }

  /// この項目の、答えを待つ答え合わせ（解決の記録が今も生きているもの）。日が来ていなくても返す。
  DecisionCheckView? pendingDecisionCheckFor(String scope, String itemKey) =>
      _decisionChecks.pending
          .where(
            (v) => v.scope == resolveProject(scope) && v.itemKey == itemKey,
          )
          .firstOrNull;

  /// 同じプロジェクトの、最近答えた答え合わせ（答えた日の新しい順に[limit]件。選択肢を並べた未解決の詳細に添える）。
  List<DecisionCheckView> pastDecisionChecks(String scope, {int limit = 3}) {
    final project = resolveProject(scope);
    final list = [
      for (final v in _decisionChecks.answered)
        if (v.scope == project && v.answeredOn != null) v,
    ];
    list.sort((a, b) {
      final on = b.answeredOn!.compareTo(a.answeredOn!);
      return on != 0 ? on : b.record.id.compareTo(a.record.id);
    });
    return list.take(limit).toList();
  }

  /// 反映を待っている答えの依頼（解決の記録IDごと）。
  String? decisionCheckRequestIdFor(String resolutionId) =>
      _outstandingDecisionChecks[resolutionId];

  /// 答えの依頼の反映状況。受領結果の記録が届いていれば反映済みとする（答え合わせの一覧は記録から作るため）。
  void _decisionCheckRequest(
    IntakeStatus item,
    Map<String, dynamic> m,
    String? recordId,
  ) {
    final resolution = m['resolution_id'] as String;
    final written =
        recordId != null && decisionChecks.any((r) => r.id == recordId);
    if (item.state == 'waiting' || (item.state == 'accepted' && !written)) {
      _outstandingDecisionChecks[resolution] = item.id;
      if (item.state == 'accepted') {
        item.detail = 'Mac miniが受け取り済み。答え合わせの記録の同期を待っています。';
      }
    } else if (item.state == 'accepted') {
      item.detail = '答え合わせをMac miniが記録しました。';
    }
  }
}
