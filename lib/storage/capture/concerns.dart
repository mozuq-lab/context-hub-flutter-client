part of '../capture_service.dart';

/// プロジェクトの懸念（project-concerns）の依頼。
extension CaptureServiceConcerns on CaptureService {
  /// 懸念の並びの全体を、確かめた並び（[base]）に結び付けて置き換える依頼。[concerns]は変更後の見張っている並び、
  /// [reviewed]は「まだある」と見直した懸念のID、[closed]は見直しで閉じる懸念（IDと結果。[concerns]には含めない）。
  Future<CaptureResult> saveProjectConcerns(
    String operationId,
    String projectId,
    String? base,
    List<Concern> concerns, {
    Set<String> reviewed = const {},
    List<({String id, String outcome})> closed = const [],
    int max = concernsMax,
    int textMaxChars = concernTextChars,
    int signMaxChars = concernSignChars,
    int prepMaxChars = concernPrepChars,
  }) => _serial(() async {
    final ids = [
      for (final c in concerns)
        if (c.id != null) c.id!,
      for (final x in closed) x.id,
    ];
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        (base != null && !concernsRecordIdPattern.hasMatch(base)) ||
        concerns.length > max ||
        closed.length > max ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !concernIdPattern.hasMatch(id)) ||
        reviewed.any((id) => !concerns.any((c) => c.id == id)) ||
        closed.any((x) => !concernOutcomeLabels.containsKey(x.outcome)) ||
        concerns.map((c) => concernTextKey(c.text)).toSet().length !=
            concerns.length ||
        concerns.any(
          (c) =>
              !validConcernText(c.text, textMaxChars) ||
              (c.sign != null && !validConcernText(c.sign, signMaxChars)) ||
              (c.prep != null && !validConcernText(c.prep, prepMaxChars)) ||
              !concernWeights.contains(c.weight) ||
              (c.reviewOn != null && !validScheduleDate(c.reviewOn)),
        )) {
      throw const FormatException('懸念の文・兆し・備え・見直す日を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-concerns',
      'project_id': projectId,
      'base': base,
      'concerns': [
        for (final c in concerns)
          c.toRequest(reviewed: reviewed.contains(c.id)),
      ],
      if (closed.isNotEmpty)
        'closed': [
          for (final x in closed) {'id': x.id, 'outcome': x.outcome},
        ],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
