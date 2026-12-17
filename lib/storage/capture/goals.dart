part of '../capture_service.dart';

/// 期間のある目標（goals）の依頼。
extension CaptureServiceGoals on CaptureService {
  /// 目標の並びの全体を、確かめた並び（[base]）に結び付けて置き換える依頼。[goals]は変更後の並び、
  /// [closed]は閉じる目標（IDと結果とひとこと。[goals]には含めない）。
  Future<CaptureResult> saveGoals(
    String operationId,
    String? base,
    List<Goal> goals, {
    List<({String id, String outcome, String? note})> closed = const [],
    int max = goalsMax,
    int titleMaxChars = goalTitleChars,
    int doneWhenMaxChars = goalDoneWhenChars,
    int noteMaxChars = goalNoteChars,
    int projectsMax = goalProjectsMax,
    int spanDaysMax = goalSpanDaysMax,
  }) => _serial(() async {
    final ids = [
      for (final g in goals)
        if (g.id != null) g.id!,
      for (final x in closed) x.id,
    ];
    if (!_uuid.hasMatch(operationId) ||
        (base != null && !goalsRecordIdPattern.hasMatch(base)) ||
        goals.length > max ||
        closed.length > max ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !goalIdPattern.hasMatch(id)) ||
        closed.any(
          (x) =>
              !goalOutcomeLabels.containsKey(x.outcome) ||
              (x.note != null && !validGoalText(x.note, noteMaxChars)),
        ) ||
        goals.map((g) => goalTitleKey(g.title)).toSet().length !=
            goals.length ||
        goals.any(
          (g) =>
              !validGoalText(g.title, titleMaxChars) ||
              (g.doneWhen != null &&
                  !validGoalText(g.doneWhen, doneWhenMaxChars)) ||
              !validGoalSpan(g.start, g.end, spanDaysMax) ||
              g.projectIds.isEmpty ||
              g.projectIds.length > projectsMax ||
              g.projectIds.toSet().length != g.projectIds.length ||
              g.projectIds.any((p) => !projectIdPattern.hasMatch(p)),
        )) {
      throw const FormatException('目標の名前・達成の目安・期間・結ぶプロジェクトを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'goals',
      'base': base,
      'goals': [for (final g in goals) g.toRequest()],
      if (closed.isNotEmpty)
        'closed': [
          for (final x in closed)
            {'id': x.id, 'outcome': x.outcome, 'note': ?x.note},
        ],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
