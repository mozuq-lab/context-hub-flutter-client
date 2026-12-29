part of '../../repository.dart';

// 候補（プロジェクト案・知識・方針）の採用・却下と、採用した方針の適用停止・「まだ有効」の確認。

/// プロジェクト案・知識の候補の採用・却下。
final _decisionKind = _IntakeKind(
  const [
    'project-approve',
    'project-reject',
    'knowledge-approve',
    'knowledge-reject',
  ],
  check: (repo, m, doc) {
    if (m['operation'] == 'knowledge-approve') {
      AdoptionTarget.fromJson({
        'scope': m['scope'],
        if (m['scope'] == 'project') 'projectId': m['project_id'],
        if (m['scope'] == 'project') 'projectHash': m['project_hash'],
      });
    }
    final project = (m['operation'] as String).startsWith('project-');
    _require(
      _confirmedEmpty(m, doc) &&
          m['candidate_id'] is String &&
          RegExp(
            project
                ? r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$'
                : r'^CAN-[0-9A-HJKMNP-TV-Z]{26}$',
          ).hasMatch(m['candidate_id']) &&
          _isSha256(m['candidate_hash']) &&
          (!project || _isSha256(m['confirmation_token'])),
    );
    // 同じ対象を指すプロジェクト案をまとめて判断する依頼は、案のIDと確認した内容のhashを同じ順で持つ。
    final covers = m['cover_ids'], coverHashes = m['cover_hashes'];
    if (covers != null || coverHashes != null) {
      _require(
        project &&
            covers is List &&
            coverHashes is List &&
            covers.isNotEmpty &&
            covers.length <= maxProposalCovers &&
            covers.length == coverHashes.length &&
            covers.toSet().length == covers.length &&
            !covers.contains(m['candidate_id']) &&
            covers.every(
              (c) =>
                  c is String &&
                  RegExp(r'^PCAN-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(c),
            ) &&
            coverHashes.every(_isSha256),
      );
    }
  },
  title: (repo, read) {
    final m = read.m;
    return '${(m['operation'] as String).endsWith('approve') ? '採用' : '却下'}依頼: ${m['candidate_id']}${m['cover_ids'] is List ? '（同じ対象の案${(m['cover_ids'] as List).length}件をまとめて判断）' : ''}';
  },
  accept: (repo, read, r, ack, input) {
    final m = read.m,
        project = (m['operation'] as String).startsWith('project-');
    _require(
      r['candidateId'] == m['candidate_id'] &&
          r['deduped'] is bool &&
          (project
                  ? RegExp(r'^PAPR-[0-9A-HJKMNP-TV-Z]{26}$')
                  : RegExp(r'^APR-[0-9A-HJKMNP-TV-Z]{26}$'))
              .hasMatch('${r[project ? 'decisionId' : 'approvalId']}'),
    );
    final candidate = repo.review.byId(m['candidate_id'] as String);
    read.item.detail = candidate == null
        ? 'Mac miniが受け取り済み。判断・反映結果の同期を待っています。'
        : candidate.status == 'approved'
        ? (candidate.reflected ? '承認済み・反映済み' : '承認済み・反映待ち')
        : candidate.status == 'rejected'
        ? '却下済み'
        : 'Mac miniが受け取り済み。判断・反映結果を再同期してください。';
  },
  words: _noWords,
);

/// 採用した方針の適用停止。
final _knowledgeRetireKind = _IntakeKind(
  const ['knowledge-retire'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['target_id'] is String &&
        RegExp(r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['target_id']) &&
        _isSha256(m['target_hash']),
  ),
  title: (repo, read) => '適用停止依頼: ${read.m['target_id']}',
  accept: (repo, read, r, ack, input) {
    final m = read.m;
    _require(
      r['knowledgeId'] == m['target_id'] &&
          r['retirementId'] ==
              'KRET-${(m['target_id'] as String).substring(4)}' &&
          r['deduped'] is bool,
    );
    read.item.detail = '適用停止をMac miniが受け取りました。本文と採用履歴は保持されます。';
  },
  words: _noWords,
);

/// 採用した方針を「まだ有効」と確かめた記録。
final _policyKeepKind = _IntakeKind(
  const ['policy-keep'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['knowledge_id'] is String &&
        RegExp(r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['knowledge_id']) &&
        _isSha256(m['knowledge_hash']),
  ),
  title: (repo, read) => '方針を「まだ有効」と確かめた: ${read.m['knowledge_id']}',
  accept: (repo, read, r, ack, input) {
    _require(r['knowledgeId'] == read.m['knowledge_id']);
    _ackRecordId(r, 'reviewId', 'PREV');
    read.item.detail = '「まだ有効」をMac miniが記録しました。見直しの日数はここから数え直します。';
  },
  words: _noWords,
);
