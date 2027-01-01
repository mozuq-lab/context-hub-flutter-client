part of '../capture_service.dart';

/// 整理のやり直し・資料・人・記録に聞く・端末間でそろえる好み。
extension CaptureServiceOtherRequests on CaptureService {
  /// 整理（AIの読み取り）に失敗したメモ1件のやり直しの依頼。[attempts]は本人が確かめた時点の試行回数。
  Future<CaptureResult> saveOrganizeRetry(
    String operationId,
    String inputId,
    int attempts,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        // 本体の受付と同じ範囲（1〜1000回）。範囲外の依頼は本体が形式の誤りとして断るため、書く前に止める。
        attempts < 1 ||
        attempts > 1000) {
      throw const FormatException('やり直すメモを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'organize-retry',
      'input_id': inputId,
      'attempts': attempts,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// メモ1件を、自動読み取りから外す（[skip]）・それをやめる依頼。[inputId]は、いちばん新しい編集の入力ID。
  Future<CaptureResult> saveOrganizeSkip(
    String operationId,
    String inputId, {
    required bool skip,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) || !inputIdPattern.hasMatch(inputId)) {
      throw const FormatException('メモを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'organize-skip',
      'input_id': inputId,
      'action': skip ? 'skip' : 'unskip',
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 保存済みのメモを資料に加える（[action]が`add`）か、資料から外す（`remove`）依頼。
  /// 名前を変えるのも外した資料を戻すのも`add`で、変更後の名前（[title]、nullならAIの要約のまま）を送る。
  Future<CaptureResult> saveReferenceMark(
    String operationId,
    String inputId,
    String action, {
    String? title,
    int titleMax = referenceTitleChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        !const ['add', 'remove'].contains(action) ||
        (title != null &&
            (action != 'add' || !validReferenceTitle(title, max: titleMax)))) {
      throw FormatException(
        '資料の名前は1行・$titleMax文字以内で、前後に空白を付けずに書いてください。',
      );
    }
    final fields = <String, dynamic>{
      'operation': 'reference-mark',
      'input_id': inputId,
      'action': action,
      'title': ?title,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 人の登録（add）・名前と呼び名の変更（edit）・外す（remove）の依頼。
  /// 変更と外すは、表示中のperson.mdのhashに結び付けて送る。
  Future<CaptureResult> savePersonDefinition(
    String operationId, {
    required String personId,
    required String action,
    String? expectedHash,
    PersonDraft? draft,
  }) => _serial(() async {
    final problem = draft?.problem;
    if (!_uuid.hasMatch(operationId) ||
        !personIdPattern.hasMatch(personId) ||
        !const ['add', 'edit', 'remove'].contains(action) ||
        (action == 'add') != (expectedHash == null) ||
        (expectedHash != null &&
            !RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedHash)) ||
        (action == 'remove') != (draft == null) ||
        problem != null) {
      throw FormatException(problem ?? '人の登録・変更の内容を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'person-definition',
      'person_id': personId,
      'action': action,
      'person_hash': ?expectedHash,
      if (draft != null) 'name': draft.name,
      if (draft != null) 'aliases': draft.aliases,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 「記録に聞く」の問い。本文が問いで、[project]は任意（そのプロジェクトの記録だけから答える）。
  Future<CaptureResult> saveAsk(
    String operationId,
    String question,
    String? project,
  ) => _serial(() async {
    final text = question.trim();
    if (!_uuid.hasMatch(operationId) ||
        text.isEmpty ||
        text.length > askQuestionChars ||
        (project != null && !projectIdPattern.hasMatch(project))) {
      throw const FormatException('問いは1〜$askQuestionChars文字で入力してください。');
    }
    final fields = <String, dynamic>{'operation': 'ask', 'project': ?project};
    return _saveRequest(
      operationId,
      digest(jsonEncode(['ask', text, project])),
      fields,
      text,
    );
  });

  /// 「調べてまとめる」の依頼。本文が調べることで、[project]は任意（そのプロジェクトの記録を渡す）。
  /// [useRecords]がfalseなら、記録を渡さずWebだけで調べる（`records: false`）。
  Future<CaptureResult> saveResearch(
    String operationId,
    String question,
    String? project,
    bool useRecords,
  ) => _serial(() async {
    final text = question.trim();
    if (!_uuid.hasMatch(operationId) ||
        text.isEmpty ||
        text.length > researchQuestionChars ||
        (project != null && !projectIdPattern.hasMatch(project))) {
      throw const FormatException('調べることは1〜$researchQuestionChars文字で入力してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'research',
      'project': ?project,
      if (!useRecords) 'records': false,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['research', text, project, useRecords])),
      fields,
      text,
    );
  });

  /// 調べ待ちの「調べてまとめる」[researchId]（`RSR-…`）を取り消す依頼。調べ始めていれば、本体が理由付きで断る。
  Future<CaptureResult> saveResearchCancel(
    String operationId,
    String researchId,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !RegExp(r'^RSR-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(researchId)) {
      throw const FormatException('取り消す依頼を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'research-cancel',
      'research_id': researchId,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 端末間でそろえる好み。本文は[encodePreferencesPayload]で作ったJSON。
  ///
  /// [automatic]は、端末ごとの好みを、アプリが自動で送るとき（書けなければ、アプリが自分で片付けて送り直す）。本人が変えた札や領域の一覧は、
  /// 変えた中身が端末に残っていないので、ほかの依頼と同じく、本人が確かめるか破棄するまで残す。
  Future<CaptureResult> savePreferences(
    String operationId,
    String payload, {
    bool automatic = false,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) || preferenceGroupsOf(payload) == null) {
      throw const FormatException('そろえる好みを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'client-preferences',
      'confirmed': true,
    };
    return _saveRequest(
      operationId,
      digest(jsonEncode(['client-preferences', payload])),
      fields,
      payload,
      automatic: automatic,
    );
  });

  /// 記録に「また読む日」を付ける（[on]がYYYY-MM-DD）・外す（[on]がnullで、[reason]は読んだ`read`か取りやめた`cancelled`）依頼。
  /// [inputId]は元の記録の入力ID（訂正のIDでもよい。本体が元の記録に直す）。
  Future<CaptureResult> saveRecordRevisit(
    String operationId,
    String inputId, {
    required String? on,
    String? note,
    String? reason,
    int noteMaxChars = revisitNoteChars,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !inputIdPattern.hasMatch(inputId) ||
        (on == null
            ? !const ['read', 'cancelled'].contains(reason) || note != null
            : !validScheduleDate(on) ||
                  reason != null ||
                  (note != null && !validRevisitNote(note, noteMaxChars)))) {
      throw const FormatException('記録と読み返す日を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'record-revisit',
      'input_id': inputId,
      'on': on,
      'note': ?note,
      'reason': ?reason,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
