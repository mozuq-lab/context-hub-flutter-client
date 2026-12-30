part of '../capture_service.dart';

/// 候補を決めたこと（方針にする・外すなど）、方針を使うのをやめる・「まだ有効」、今週の気づきへの反応、アイデアを束ねる・別の話にする、作業記録の下書きの見送り。
extension CaptureServiceReviews on CaptureService {
  /// 候補の採用・却下を依頼する。[covers]は、同じ対象を指す案として同じ判断にまとめるプロジェクト案
  /// （本人が確認の画面で内容を見たもの）。本体が同じ組の確認待ちの案かを検証する。
  Future<CaptureResult> saveReview(
    String operationId,
    ReviewCandidate candidate,
    String action, {
    AdoptionTarget? target,
    List<ReviewCandidate> covers = const [],
  }) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        // 古くなった候補は却下だけ。まとめた判断にはできない（本体と同じ）。
        !(action == 'reject' && covers.isEmpty
            ? candidate.rejectable
            : candidate.actionable) ||
        !['approve', 'reject'].contains(action) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(candidate.candidateHash)) {
      throw const FormatException('候補と操作内容を確認してください。');
    }
    final project = candidate.kind == 'project';
    if (covers.isNotEmpty &&
        (!project ||
            covers.length > maxProposalCovers ||
            {candidate.id, for (final c in covers) c.id}.length !=
                covers.length + 1 ||
            covers.any(
              (c) =>
                  !c.actionable ||
                  c.kind != 'project' ||
                  !RegExp(r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(c.id) ||
                  !RegExp(r'^[a-f0-9]{64}$').hasMatch(c.candidateHash),
            ))) {
      throw const FormatException('まとめて判断する案を確認してください。');
    }
    if (!project && action == 'approve' && target == null) {
      throw const FormatException('使う場所を選んでください。');
    }
    if (!RegExp(
          project
              ? r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$'
              : r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$',
        ).hasMatch(candidate.id) ||
        (!project &&
            ![
              'knowledge',
              'decision',
              'preference',
            ].contains(candidate.kind)) ||
        (project &&
            (candidate.confirmationToken == null ||
                !RegExp(
                  r'^[a-f0-9]{64}$',
                ).hasMatch(candidate.confirmationToken!)))) {
      throw const FormatException('候補のID・種別・確認情報が不正です。');
    }
    final fields = <String, dynamic>{
      'operation': '${project ? 'project' : 'knowledge'}-$action',
      'candidate_id': candidate.id,
      'candidate_hash': candidate.candidateHash,
      'confirmed': true,
      if (project) 'confirmation_token': candidate.confirmationToken,
      if (covers.isNotEmpty) 'cover_ids': [for (final c in covers) c.id],
      if (covers.isNotEmpty)
        'cover_hashes': [for (final c in covers) c.candidateHash],
      if (!project && action == 'approve') ...target!.fields,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  Future<CaptureResult> saveRetirement(
    String operationId,
    ReviewCandidate candidate,
  ) => _serial(() async {
    final targetHash = candidate.dependencies[candidate.targetPath];
    if (!_uuid.hasMatch(operationId) ||
        !candidate.retirable ||
        !RegExp(r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(candidate.id) ||
        targetHash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(targetHash)) {
      throw const FormatException('使うのをやめる方針を確かめてください。');
    }
    final fields = <String, dynamic>{
      'operation': 'knowledge-retire',
      'target_id': 'KNW-${candidate.id.substring(4)}',
      'target_hash': targetHash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 採用した方針を「まだ有効」と確かめた依頼。確かめた内容のhashに結び付け、内容が変わっていれば本体が断る。
  Future<CaptureResult> savePolicyKeep(
    String operationId,
    ReviewCandidate candidate,
  ) => _serial(() async {
    final targetHash = candidate.dependencies[candidate.targetPath];
    if (!_uuid.hasMatch(operationId) ||
        !candidate.keepable ||
        !RegExp(r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(candidate.id) ||
        targetHash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(targetHash)) {
      throw const FormatException('確かめる方針を再確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'policy-keep',
      'knowledge_id': 'KNW-${candidate.id.substring(4)}',
      'knowledge_hash': targetHash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 今週の気づきの項目への反応（役に立った・的外れ。noneは反応を外す）の依頼。
  /// 本体は実行の記録にその項目があるときだけ記録し、本人が押した日時（occurred_at）が最後の反応を有効にする。
  Future<CaptureResult> saveInsightReaction(
    String operationId,
    String runId,
    String itemKey,
    String reaction,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !RegExp(r'^SYN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(runId) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(itemKey) ||
        !insightReactions.contains(reaction)) {
      throw const FormatException('気づきと反応を確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'insight-reaction',
      'run_id': runId,
      'item_key': itemKey,
      'reaction': reaction,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 似ているアイデアの組を束ねる（link）か、別の話とする（separate）依頼。
  /// 本体が索引を作ったときのIDEAファイルのhashに結び付け、束ねるときは本体が一致を確かめる。
  Future<CaptureResult> saveIdeaLink(
    String operationId,
    String ideaA,
    String hashA,
    String ideaB,
    String hashB,
    String action,
  ) => _serial(() async {
    final hash = RegExp(r'^[a-f0-9]{64}$');
    if (!_uuid.hasMatch(operationId) ||
        !ideaIdPattern.hasMatch(ideaA) ||
        !ideaIdPattern.hasMatch(ideaB) ||
        ideaA == ideaB ||
        !hash.hasMatch(hashA) ||
        !hash.hasMatch(hashB) ||
        !ideaLinkActions.contains(action)) {
      throw const FormatException('アイデアと操作を確認してください。');
    }
    final first = ideaA.compareTo(ideaB) < 0;
    final fields = <String, dynamic>{
      'operation': 'idea-link',
      'idea_ids': first ? [ideaA, ideaB] : [ideaB, ideaA],
      'idea_hashes': first ? [hashA, hashB] : [hashB, hashA],
      'action': action,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });

  /// 作業記録の下書きを見送る依頼。
  Future<CaptureResult> saveGitDraftDismiss(
    String operationId,
    GitDraft draft,
  ) => _serial(() async {
    if (!_uuid.hasMatch(operationId) ||
        !RegExp(r'^GDR-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(draft.id) ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(draft.hash)) {
      throw const FormatException('下書きを確認してください。');
    }
    final fields = <String, dynamic>{
      'operation': 'git-draft-dismiss',
      'draft_id': draft.id,
      'draft_hash': draft.hash,
      'confirmed': true,
    };
    return _saveRequest(operationId, digest(jsonEncode(fields)), fields, '');
  });
}
