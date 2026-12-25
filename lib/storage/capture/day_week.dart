part of '../capture_service.dart';

/// 「いつかやる」の見直し、週次レビュー、1日の締め。
extension CaptureServiceDayWeek on CaptureService {
  static const _maxPeriodNote = 4000;

  /// アイデアを「いつかやる」に置く（add）・見直した（keep）・始めた（start）・やめた（drop）、
  /// 休止中のプロジェクトを見直した（keep）ことを記録する依頼。[on]は判断した日（YYYY-MM-DD）。
  /// [resume]は休止中のプロジェクトの次に再開を考える日（`on`がnullなら日を外す）。省くと日を決めない見直し。
  /// 対応する本体にだけ送る（呼び出し側が`project_resume`を確かめる）。
  Future<CaptureResult> saveSomedayReview(
    String operationId,
    String target,
    String targetId,
    String action,
    String on, {
    ({String? on})? resume,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !const ['idea', 'project'].contains(target) ||
        !(target == 'idea'
                ? RegExp(r'^IDEA-[0-9A-HJKMNP-TV-Z]{26}$')
                : projectIdPattern)
            .hasMatch(targetId) ||
        !somedayReviewActions.contains(action) ||
        (target == 'project' && action != 'keep') ||
        (resume != null &&
            (target != 'project' ||
                (resume.on != null && !validScheduleDate(resume.on)))) ||
        !validScheduleDate(on)) {
      throw const FormatException('「いつかやる」の見直しを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'someday-review',
      'target': target,
      'target_id': targetId,
      'action': action,
      'on': on,
      if (resume != null) 'resume_on': resume.on,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 週次レビューを終えた（見直した）と報告する依頼。[on]は見直した日（YYYY-MM-DD）。本人の操作だけで送る。
  Future<CaptureResult> saveWeeklyReview(String operationId, String on) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId) || !validScheduleDate(on)) {
          throw const FormatException('見直した日を確認してください。');
        }
        final fields = <String, dynamic>{
          'operation': 'weekly-review',
          'on': on,
          'confirmed': true,
        };
        return _saveRequest(
          operationId,
          digest(jsonEncode(fields)),
          fields,
          '',
        );
      });

  /// [on]の日を締める依頼。[note]は明日へのひとこと（なければnull）で、依頼の本文にする。
  Future<CaptureResult> saveDayClose(
    String operationId,
    String on,
    String? note,
  ) => _serial(() async {
    final text = note == null ? null : normalizeDayNote(note);
    if (!_uuid.hasMatch(operationId) ||
        !validScheduleDate(on) ||
        (text != null && !validDayNote(text))) {
      throw const FormatException(
        '明日へのひとことは$dayNoteLines行・$dayNoteChars文字以内で入力してください。',
      );
    }
    final fields = <String, dynamic>{
      'operation': 'day-close',
      'action': 'close',
      'on': on,
      'confirmed': true,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['day-close', on, text])),
      fields,
      text ?? '',
    );
  });

  /// 月・年（[period]）のひとことを残す依頼。[note]がなければ、前に書いたひとことを消す。
  Future<CaptureResult> savePeriodNote(
    String operationId,
    String period,
    String? note,
  ) => _serial(() async {
    final text = note == null ? null : normalizeDayNote(note);
    if (!_uuid.hasMatch(operationId) ||
        !validPeriod(period) ||
        // 上限（文字数・行数）は、本体が知らせる値で呼び出し側が確かめる。
        (text != null && !validShortNote(text, _maxPeriodNote, 100))) {
      throw const FormatException('ひとことに使えない文字が含まれているか、長すぎます。');
    }
    final fields = <String, dynamic>{
      'operation': 'period-note',
      'period': period,
      'confirmed': true,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['period-note', period, text])),
      fields,
      text ?? '',
    );
  });

  /// 表示中の明日へのひとこと（[closeId]の締め）を消す依頼。締めの記録は残る。
  Future<CaptureResult> saveDayDismiss(String operationId, String closeId) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId) ||
            !RegExp(r'^DAY-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(closeId)) {
          throw const FormatException('消すひとことを確認してください。');
        }
        final fields = <String, dynamic>{
          'operation': 'day-close',
          'action': 'dismiss',
          'close_id': closeId,
          'confirmed': true,
        };
        return _saveRequest(
          operationId,
          digest(jsonEncode(fields)),
          fields,
          '',
        );
      });
}
