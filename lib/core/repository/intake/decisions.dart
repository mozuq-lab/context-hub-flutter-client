part of '../../repository.dart';

// 候補（プロジェクト案・知識・方針）の決めたこと（方針にする・外す、プロジェクトにする・作らない）と、
// 決めた方針を使うのをやめる・「まだ有効」の確認。

/// プロジェクト案・知識・方針の候補を決めたこと。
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
    final m = read.m,
        operation = m['operation'] as String,
        candidate = repo.review.byId(m['candidate_id'] as String);
    final said = switch (operation) {
      'project-approve' => 'プロジェクトにする',
      'project-reject' => 'プロジェクトを作らない',
      'knowledge-approve' => candidate?.kind == 'knowledge' ? '知識にする' : '方針にする',
      _ => candidate?.kind == 'knowledge' ? '知識の候補から外す' : '方針の候補から外す',
    };
    return '$said: ${candidate?.title ?? m['candidate_id']}${m['cover_ids'] is List ? '（同じ対象の案${(m['cover_ids'] as List).length}件も一緒に）' : ''}';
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
        ? 'Mac miniが受け取りました。反映の結果の同期を待っています。'
        : candidate.status == 'approved'
        ? (candidate.reflected ? '反映されました。' : 'Mac miniが受け取りました。反映を待っています。')
        : candidate.status == 'rejected'
        ? '候補から外しました。'
        : 'Mac miniが受け取りました。反映の結果を、同期して確かめてください。';
  },
  record: (operation, r) => switch (operation) {
    'project-reject' => _ackRecordId(r, 'decisionId', 'PAPR'),
    'knowledge-reject' => _ackRecordId(r, 'approvalId', 'APR'),
    _ => null,
  },
  reverse: (repo, read) => switch (read.m['operation']) {
    'project-reject' => repo._answerReversal(read, AnswerKind.project),
    'knowledge-reject' => repo._answerReversal(read, AnswerKind.policy),
    // 「方針にする」「プロジェクトにする」は、別の操作（使うのをやめる・終わりにする）で止める。
    _ => null,
  },
  words: _noWords,
);

/// 決めた方針の文（一覧の候補から引く。同期していなければ記録のID）。
String _policyName(HubRepository repo, Object? id) =>
    id is String && id.startsWith('KNW-')
    ? repo.review.byId('CAN-${id.substring(4)}')?.title ?? id
    : '$id';

/// 決めた方針を使うのをやめる。
final _knowledgeRetireKind = _IntakeKind(
  const ['knowledge-retire'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['target_id'] is String &&
        RegExp(r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['target_id']) &&
        _isSha256(m['target_hash']),
  ),
  title: (repo, read) => '使うのをやめる: ${_policyName(repo, read.m['target_id'])}',
  accept: (repo, read, r, ack, input) {
    final m = read.m;
    _require(
      r['knowledgeId'] == m['target_id'] &&
          r['retirementId'] ==
              'KRET-${(m['target_id'] as String).substring(4)}' &&
          r['deduped'] is bool,
    );
    read.item.detail = '使うのをやめたことを、Mac miniが受け取りました。本文と、決めたときの記録は残ります。';
  },
  words: _noWords,
);

/// 決めた方針を「まだ有効」と確かめた記録。
final _policyKeepKind = _IntakeKind(
  const ['policy-keep'],
  check: (repo, m, doc) => _require(
    _confirmedEmpty(m, doc) &&
        m['knowledge_id'] is String &&
        RegExp(r'^KNW-[0-9A-HJKMNP-TV-Z]{26}$').hasMatch(m['knowledge_id']) &&
        _isSha256(m['knowledge_hash']),
  ),
  title: (repo, read) =>
      '方針を「まだ有効」と確かめた: ${_policyName(repo, read.m['knowledge_id'])}',
  accept: (repo, read, r, ack, input) {
    _require(r['knowledgeId'] == read.m['knowledge_id']);
    _ackRecordId(r, 'reviewId', 'PREV');
    read.item.detail = '「まだ有効」をMac miniが記録しました。見直しの日数はここから数え直します。';
  },
  words: _noWords,
);
