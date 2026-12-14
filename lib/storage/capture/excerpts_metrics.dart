part of '../capture_service.dart';

/// 記録の抜き書き（record-excerpt）と、プロジェクトの数字（project-metrics・metric-value）の依頼。
extension CaptureServiceExcerptsMetrics on CaptureService {
  /// 記録の本文から抜き書きを足す依頼。[quote]は本文にそのまま含まれる文（本文として送る）、[project]は載せるプロジェクト（省くと元の記録のプロジェクト）。
  Future<CaptureResult> saveRecordExcerpt(
    String operationId,
    String inputId,
    String quote, {
    String? note,
    String? project,
    int quoteMaxChars = excerptQuoteChars,
    int noteMaxChars = excerptNoteChars,
    int minLetters = excerptMinLetters,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        !validExcerptQuote(quote, max: quoteMaxChars, minLetters: minLetters) ||
        (note != null && !validExcerptNote(note, noteMaxChars)) ||
        (project != null && !projectIdPattern.hasMatch(project))) {
      throw const FormatException('抜き書きの文・ひとこと・プロジェクトを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'record-excerpt',
      'action': 'add',
      'input_id': inputId,
      'note': ?note,
      'project': ?project,
      'confirmed': true,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode({...fields, 'quote': quote})),
      fields,
      quote,
    );
  });

  /// 抜き書きを外す依頼。
  Future<CaptureResult> saveRecordExcerptRemoval(
    String operationId,
    String excerptId,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) || !excerptIdPattern.hasMatch(excerptId)) {
      throw const FormatException('外す抜き書きを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'record-excerpt',
      'action': 'remove',
      'excerpt_id': excerptId,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// プロジェクトの数字の並びを、確かめた並び（[base]）に結び付けて置き換える依頼（変更後の並び全体。空ならすべて外す）。
  Future<CaptureResult> saveProjectMetrics(
    String operationId,
    String projectId,
    String? base,
    List<Metric> metrics, {
    int max = metricsMax,
    int nameMaxChars = metricNameChars,
    int unitMaxChars = metricUnitChars,
    num valueMax = metricValueMax,
  }) => _serial(() async {
    final ids = [
      for (final m in metrics)
        if (m.id != null) m.id!,
    ];
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        (base != null && !metricsRecordIdPattern.hasMatch(base)) ||
        metrics.length > max ||
        ids.toSet().length != ids.length ||
        ids.any((id) => !metricIdPattern.hasMatch(id)) ||
        metrics.map((m) => metricNameKey(m.name)).toSet().length !=
            metrics.length ||
        metrics.any(
          (m) =>
              !validMetricName(m.name, nameMaxChars) ||
              (m.unit != null && !validMetricUnit(m.unit, unitMaxChars)) ||
              !const ['up', 'down'].contains(m.direction) ||
              (m.target != null && !validMetricNumber(m.target, valueMax)) ||
              (m.targetOn != null &&
                  (!validScheduleDate(m.targetOn) || m.target == null)),
        )) {
      throw const FormatException('数字の名前・単位・目標を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'project-metrics',
      'project_id': projectId,
      'base': base,
      'metrics': [for (final m in metrics) m.toRequest()],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 数字に値を記録する（同じ日の値の書き直しも同じ）か、[value]がnullならその日の値を取り消す依頼。
  Future<CaptureResult> saveMetricValue(
    String operationId,
    String projectId,
    String metricId,
    String on,
    num? value, {
    String? note,
    int noteMaxChars = metricNoteChars,
    num valueMax = metricValueMax,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !metricIdPattern.hasMatch(metricId) ||
        !validScheduleDate(on) ||
        (value != null && !validMetricNumber(value, valueMax)) ||
        (note != null &&
            (value == null || !validMetricNote(note, noteMaxChars)))) {
      throw const FormatException('数字の値・日付・ひとことを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'metric-value',
      'project_id': projectId,
      'metric': metricId,
      'on': on,
      'value': value,
      'note': ?note,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
