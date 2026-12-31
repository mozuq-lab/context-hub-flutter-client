part of '../capture_service.dart';

/// NOWの項目の完了・解決・誤りとして外す報告と、「片付いたかも」・連絡待ちの「返事が来たかも」の見送り。
extension CaptureServiceItemRequests on CaptureService {
  /// NOWの項目を完了・解決（resolve）、誤りとして外す（exclude）、または未解決へ戻す（reopen）報告。
  /// 誤りとして外すときは理由（[exclusionReasons]）が要り、一言は任意。
  /// 並べた選択肢から決めて解決にするときは選んだ選択肢の名前[chosen]、自分の言葉で決めたことを書くときは[decided]のどちらか1つと、
  /// 理由[decisionReason]（任意）を添える。文字数の上限（[decidedChars]など）を本体が変えていても送れるよう、[decided]の長さは呼ぶ側で確かめる。
  Future<CaptureResult> saveItemResolution(
    String operationId,
    String projectId,
    NowItemRef item,
    String action, {
    String? reason,
    String? note,
    String? notDoingLine,
    String? chosen,
    String? decided,
    String? decisionReason,
    int reasonMaxChars = decisionReasonChars,
    String? checkOn,
  }) => _serial(() async {
    final exclude = action == 'exclude';
    if (!_uuid.hasMatch(operationId) ||
        (projectId != unassignedScope &&
            !projectIdPattern.hasMatch(projectId)) ||
        // プロジェクト未定の行は、「もう古い」としてだけ外せる（本体と同じ）。
        (projectId == unassignedScope && exclude && reason != 'outdated') ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !['resolve', 'reopen', 'exclude'].contains(action) ||
        (action != 'reopen') == item.resolved ||
        (exclude
            ? !exclusionReasons.contains(reason) ||
                  (note != null && !validExclusionNote(note)) ||
                  !validExclusionLine(reason, notDoingLine)
            : reason != null || note != null || notDoingLine != null) ||
        (chosen == null && decided == null
            ? decisionReason != null
            : action != 'resolve' ||
                  chosen != null && decided != null ||
                  (chosen != null &&
                      !item.options.any((o) => o.label == chosen)) ||
                  // 決めたことを書けるのは、プロジェクトの未解決だけ（本体と同じ）。
                  (decided != null &&
                      (projectId == unassignedScope ||
                          item.section != 'open' ||
                          !validDecidedText(decided, 1000))) ||
                  (decisionReason != null &&
                      !validOptionText(decisionReason, reasonMaxChars))) ||
        // 答え合わせの日は、プロジェクトの未解決を解決にするときだけ（本体と同じ）。
        (checkOn != null &&
            (action != 'resolve' ||
                projectId == unassignedScope ||
                item.section != 'open' ||
                !validScheduleDate(checkOn)))) {
      throw const FormatException('項目と操作を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-resolution',
      'project_id': projectId,
      'item_key': item.key,
      'action': action,
      'reason': ?reason,
      'note': ?note,
      'not_doing_line': ?notDoingLine,
      'chosen': ?chosen,
      'decided': ?decided,
      'decision_reason': ?decisionReason,
      'check_on': ?checkOn,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 決めたことの答え合わせに答える依頼。[outcome]は`good`・`bad`・`unsure`で、`unsure`のときだけ次に確かめる日[checkOn]を付ける。
  /// [note]はひとこと（任意。保存の前に秘密情報らしい文字列を確かめたもの）。
  Future<CaptureResult> saveDecisionCheck(
    String operationId,
    String projectId,
    String itemKey,
    String resolutionId,
    String outcome, {
    String? note,
    String? checkOn,
    int noteMaxChars = 200,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(itemKey) ||
        !RegExp(r'^RES-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(resolutionId) ||
        !decisionCheckOutcomes.contains(outcome) ||
        (outcome == 'unsure') != (checkOn != null) ||
        (checkOn != null && !validScheduleDate(checkOn)) ||
        (note != null && !validDecisionCheckNote(note, noteMaxChars))) {
      throw const FormatException('答え合わせの答えを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-decision-check',
      'project_id': projectId,
      'item_key': itemKey,
      'resolution_id': resolutionId,
      'outcome': outcome,
      'note': ?note,
      'check_on': ?checkOn,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 決めたことの一覧へ入れる・外す依頼か、前に決めた問いと似ている未解決[itemKey]への返事（[decisionReplyActions]のときだけ付ける）。
  Future<CaptureResult> saveDecisionMark(
    String operationId,
    String projectId,
    String resolutionId,
    String action, {
    String? itemKey,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !resolutionIdPattern.hasMatch(resolutionId) ||
        !decisionMarkActions.contains(action) ||
        decisionReplyActions.contains(action) != (itemKey != null) ||
        (itemKey != null && !RegExp(r'^[a-f0-9]{64}$').hasMatch(itemKey))) {
      throw const FormatException('決めたことの操作を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-decision-mark',
      'project_id': projectId,
      'resolution_id': resolutionId,
      'action': action,
      'item_key': ?itemKey,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 「片付いたかも」が違うとき、そのメモからの候補を見送る依頼。項目は未解決のまま。
  Future<CaptureResult> saveHintDismiss(
    String operationId,
    String projectId,
    NowItemRef item,
    String inputId,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !projectIdPattern.hasMatch(projectId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !inputIdPattern.hasMatch(inputId) ||
        item.resolved ||
        !item.hints.any((h) => h.inputId == inputId)) {
      throw const FormatException('項目と候補を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-hint-dismiss',
      'project_id': projectId,
      'item_key': item.key,
      'input_id': inputId,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// ほぼ同じ行として本体がまとめた行を分けて、元の欄へ戻す依頼。[scope]はプロジェクトID・`_unassigned`・`_policies`、
  /// [key]はまとめた行のキー（方針の候補は候補ID）。
  Future<CaptureResult> saveUnfold(
    String operationId,
    String scope,
    String key,
  ) => _serial(() async {
    final policy = scope == '_policies';
    if (!_uuid.hasMatch(operationId) ||
        !(policy || scope == '_unassigned' || projectIdPattern.hasMatch(scope)) ||
        !RegExp(
          policy ? r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$' : r'^[a-f0-9]{64}$',
        ).hasMatch(key)) {
      throw const FormatException('分ける行を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-unfold',
      'project_id': scope,
      'item_key': key,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// AIの候補を「やらない」と断る（[restore]なら、断った候補を戻す）依頼。まとめて送るときも、1件の依頼にする。
  /// [max]は、本体が1回に受け付ける数（`candidate_declines`）。
  Future<CaptureResult> saveCandidateDecline(
    String operationId,
    List<CandidateTarget> candidates, {
    required int max,
    bool restore = false,
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        candidates.isEmpty ||
        candidates.length > max ||
        candidates.toSet().length != candidates.length ||
        candidates.any(
          (t) =>
              (t.scope != unassignedScope &&
                  !projectIdPattern.hasMatch(t.scope)) ||
              !RegExp(r'^[a-f0-9]{64}$').hasMatch(t.key),
        )) {
      throw const FormatException('候補を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'candidate-decline',
      'action': restore ? 'restore' : 'decline',
      'candidates': [
        for (final t in candidates) {'project_id': t.scope, 'item_key': t.key},
      ],
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 反映された答え[answerId]（[answerIdPattern]）を取り消す依頼。
  Future<CaptureResult> saveAnswerUndo(String operationId, String answerId) =>
      _serial(() async {
        if (!_uuid.hasMatch(operationId) ||
            !answerIdPattern.hasMatch(answerId)) {
          throw const FormatException('元に戻す答えを確認してください。');
        }
        final fields = <String, dynamic>{
          'operation': 'answer-undo',
          'answer_id': answerId,
          'confirmed': true,
        };
        return _saveRequest(
          operationId,
          digest(jsonEncode(fields)),
          fields,
          '',
        );
      });

  /// 連絡待ちの「返事が来たかも」が違うとき、そのメモからの候補を見送る依頼。項目は連絡待ちのまま。
  /// [scope]はプロジェクトIDか、プロジェクト未定の[unassignedScope]。
  Future<CaptureResult> saveWaitReplyDismiss(
    String operationId,
    String scope,
    NowItemRef item,
    String inputId,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        (scope != unassignedScope && !projectIdPattern.hasMatch(scope)) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(item.key) ||
        !inputIdPattern.hasMatch(inputId) ||
        item.resolved ||
        !item.waiting) {
      throw const FormatException('項目と候補を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'item-wait-reply',
      'action': 'dismiss',
      'project_id': scope,
      'item_key': item.key,
      'input_id': inputId,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
