part of '../repository.dart';

/// 期間のある目標（本体のgoals）の読み取り。
extension HubRepositoryGoals on HubRepository {
  static final _goalsPath = RegExp(
    r'^90_system/goals/(GLS-[0-9A-HJKMNP-TV-Z]{26})\.json$',
  );
  static const _goalsKeys = {
    'schema_version',
    'id',
    'goals',
    'closed',
    'base',
    'source',
    'source_event_id',
    'changed_at',
  };

  /// 目標の記録を読む。最後の記録（IDの新しいもの）を残す。
  void _readGoals() {
    for (final e in _files.entries) {
      final match = _goalsPath.firstMatch(e.key);
      if (match == null) continue;
      try {
        final j = jsonDecode(e.value) as Map<String, dynamic>;
        if (newerSchema(j)) {
          _noteNewer(e.key);
          continue;
        }
        final at = timestamp(j['changed_at']),
            list = j['goals'],
            closedList = j['closed'];
        if (j['schema_version'] != 1 ||
            j.keys.any((k) => !_goalsKeys.contains(k)) ||
            !j.containsKey('base') ||
            !HubRepositoryExcerptsMetrics._sourceOk(j, 200) ||
            j['id'] != match.group(1) ||
            (j['base'] != null &&
                (j['base'] is! String ||
                    !goalsRecordIdPattern.hasMatch(j['base']))) ||
            list is! List ||
            list.length > goalsMax ||
            closedList is! List ||
            closedList.length > goalsMax ||
            at == null) {
          throw const FormatException();
        }
        final goals = list.map(Goal.tryParse).toList();
        final closed = closedList.map(tryParseClosedGoal).toList();
        final ids = [...goals.map((g) => g?.id), ...closed.map((g) => g?.id)];
        if (goals.contains(null) ||
            closed.contains(null) ||
            ids.toSet().length != ids.length) {
          throw const FormatException();
        }
        final id = j['id'] as String;
        _goalRecordIds.add(id);
        if (_goals == null || id.compareTo(_goals!.recordId) > 0) {
          _goals = HubGoals(
            recordId: id,
            goals: goals.cast<Goal>(),
            closed: closed.cast<ClosedGoal>(),
            changedAt: at,
          );
        }
      } catch (_) {
        _problem(e.key);
      }
    }
  }

  /// 今効いている目標の並び。記録がない・対応前の本体ではnull。
  HubGoals? get goals => _goals;

  /// 目標ごとのまとめ（目標の並びの順）。
  List<GoalSummary> goalSummariesAt(DateTime now) => goalSummaries(
    _goals?.goals ?? const [],
    projects,
    now,
    quietDays: intakeFeatures.goalLimits?.quietDays ?? goalQuietDays,
  );

  /// このプロジェクト（統合先への読み替えを含む）を結んだ目標。
  List<Goal> goalsOf(String projectId) => [
    for (final g in _goals?.goals ?? const <Goal>[])
      if (goalProjectIds(g.projectIds, projects).contains(projectId)) g,
  ];

  /// どの目標にも結んでいない進行中のプロジェクト（本体のHOMEと同じ）。目標が1つもなければ空（目標を使っていない人に数を出さない）。
  List<HubProject> unlinkedToGoals() {
    final list = _goals?.goals ?? const <Goal>[];
    return list.isEmpty ? const [] : unlinkedProjects(list, projects);
  }

  /// 反映を待っている目標の依頼。
  String? get goalsRequestId => _outstandingGoals;

  /// 目標の依頼の反映状況。受け付けた記録が同期されたら反映済みとする。
  void _goalsRequest(IntakeStatus item, String? recordId) {
    if (item.state == 'waiting') {
      _outstandingGoals = item.id;
      return;
    }
    if (item.state != 'accepted') return;
    if (recordId == null || !_goalRecordIds.contains(recordId)) {
      _outstandingGoals = item.id;
      item.detail = 'Mac miniが受け取り済み。目標の記録の同期を待っています。';
      return;
    }
    item.detail = _goals?.recordId == recordId
        ? '目標をMac miniが反映しました。'
        : '目標をMac miniが反映しました（その後に別の変更があります）。';
  }
}
