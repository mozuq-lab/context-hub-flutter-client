part of '../review_candidates.dart';

/// 保存済みの依頼（Input）と候補の照合: 採用・却下の依頼、適用停止・「まだ有効」の依頼、本体が受け付けられなかった依頼。
extension ReviewRepositoryRequests on ReviewRepository {
  static ({String path, String raw, Map<String, dynamic> meta})? _policyRequest(
    String path,
    String raw,
  ) {
    try {
      final m = parseMarkdown(raw).meta, id = m['request_id'];
      if (!const ['knowledge-retire', 'policy-keep'].contains(m['operation']) ||
          m['confirmed'] != true ||
          id is! String ||
          !requestIdPattern.hasMatch(id) ||
          path != 'Input/$id.md') {
        return null;
      }
      return (path: path, raw: raw, meta: m);
    } catch (_) {
      return null;
    }
  }

  /// 表示中の内容で適用停止を依頼した、反映を待っている依頼のREQ ID。
  /// 本体が受け付けられなかった依頼は数えない（数えると「依頼済み」のまま、もう一度依頼できなくなる）。
  String? retirementRequestIdFor(String candidateId) {
    final c = byId(candidateId);
    if (c == null) return null;
    for (final r in _policyRequests) {
      final m = r.meta, id = m['request_id'] as String;
      if (m['operation'] == 'knowledge-retire' &&
          m['target_id'] == 'KNW-${candidateId.substring(4)}' &&
          m['target_hash'] == c.dependencies[c.targetPath] &&
          !_DecisionRequest._refused(r.path, r.raw, id, snapshot)) {
        return id;
      }
    }
    return null;
  }

  /// 表示中の内容で「まだ有効」と確かめた、本体の記録を待っている依頼のREQ ID。
  /// 依頼のファイルは受け付けた後もInputに残るので、受領記録のある依頼と断られた依頼は数えない
  /// （数えると、次に見直す時期が来ても同じ方針を確かめられなくなる）。
  String? policyKeepRequestIdFor(String candidateId) {
    final c = byId(candidateId);
    if (c == null) return null;
    for (final r in _policyRequests) {
      final m = r.meta, id = m['request_id'] as String;
      if (m['operation'] == 'policy-keep' &&
          m['knowledge_id'] == 'KNW-${candidateId.substring(4)}' &&
          m['knowledge_hash'] == c.dependencies[c.targetPath] &&
          !snapshot.files.containsKey('90_system/intake/$id.json') &&
          !_DecisionRequest._refused(r.path, r.raw, id, snapshot)) {
        return id;
      }
    }
    return null;
  }

  /// この候補の、いまの内容を確認して保存した依頼。候補そのものを対象にした依頼を先に、
  /// 代表の案とまとめて判断する依頼を後に返す。
  Iterable<_DecisionRequest> _requestsFor(ReviewCandidate c) => [
    ...?_own[c.id]?.where((r) => r.candidateHash == c.candidateHash),
    ...?_covering[c.id]?.where((r) => r.covers[c.id] == c.candidateHash),
  ];

  /// この候補そのものを対象にした、判断を待っている依頼。まとめて判断する依頼に含まれているだけの案は対象外。
  _DecisionRequest? _ownRequest(ReviewCandidate c) => _own[c.id]
      ?.where((r) => !r.failed && r.candidateHash == c.candidateHash)
      .firstOrNull;

  /// この候補の、判断を待っている依頼。本体が受け付けられなかった依頼は含めない。
  _DecisionRequest? _request(ReviewCandidate c) =>
      _requestsFor(c).where((r) => !r.failed).firstOrNull;

  /// この候補の採用・却下の依頼が保存済みで、判断を待っているなら、そのREQ ID。
  /// 代表の案とまとめて判断する依頼（cover_ids）に含まれている案も、依頼済みとして扱う。
  /// 本体が受け付けられなかった依頼は、依頼済みとして扱わない（もう一度判断できる）。
  String? requestIdFor(String candidateId) {
    final c = byId(candidateId);
    return c == null ? null : _request(c)?.id;
  }

  /// 本体が受け付けられなかった、この候補の採用・却下の依頼のREQ ID（ID順）。
  /// 判断を待っている依頼があるとき（依頼し直した後）は示さない。
  List<String> failedRequestIdsFor(String candidateId) {
    final c = byId(candidateId);
    if (c == null || _request(c) != null) return const [];
    return {
      for (final r in _requestsFor(c))
        if (r.failed) r.id,
    }.toList()..sort();
  }

  /// 本体が受け付けられなかった、この候補の採用・却下の依頼のREQ ID。なければnull。
  String? failedRequestIdFor(String candidateId) =>
      failedRequestIdsFor(candidateId).firstOrNull;

  /// まだ決めていない方針・好み・知識の候補（判断の依頼を保存していないもの）。「確認」の「方針の候補」に並べ、まとめて決められる。
  /// プロジェクト案は、同じ対象の案をまとめる判断があるので、別に並べて1件ずつ決める。
  /// ほぼ同じ内容として代表の候補へまとめた候補は並べない（代表と一緒に決める）。
  List<ReviewCandidate> get undecidedPolicies => [
    for (final i in pending)
      if (i.kind != 'project' &&
          requestIdFor(i.id) == null &&
          policyLead(i) == null)
        i,
  ];
}

/// 保存済みの採用・却下の依頼（Input/REQ-*.md）の、候補との照合に使う部分。
class _DecisionRequest {
  _DecisionRequest(
    this.id,
    this.candidateId,
    this.candidateHash,
    this.covers, {
    required this.approves,
    required this.failed,
  });
  final String id;
  final Object? candidateId, candidateHash;

  /// 代表の案とまとめて判断する案のID → 確認した内容のhash。
  final Map<Object?, Object?> covers;

  /// 採用の依頼か（却下の依頼ならfalse）。
  final bool approves;

  /// 本体が受け付けられなかった依頼か。受け付けた記録がなく、この内容の依頼への失敗の記録がある。
  /// 本体は実行のたびに受け付け直すので、後で受け付けられれば、受け付けた記録ができて依頼済みに戻る。
  final bool failed;

  /// 採用・却下の依頼でなければnull。不正な受付は既存の受付画面で報告する。
  static _DecisionRequest? read(
    String path,
    String raw,
    VaultSnapshot snapshot,
  ) {
    try {
      final m = parseMarkdown(raw).meta, id = m['request_id'];
      if (id is! String ||
          !requestIdPattern.hasMatch(id) ||
          path != 'Input/$id.md' ||
          m['confirmed'] != true ||
          ![
            'knowledge-approve',
            'knowledge-reject',
            'project-approve',
            'project-reject',
          ].contains(m['operation'])) {
        return null;
      }
      final ids = m['cover_ids'], hashes = m['cover_hashes'];
      return _DecisionRequest(
        id,
        m['candidate_id'],
        m['candidate_hash'],
        {
          if (ids is List && hashes is List && ids.length == hashes.length)
            for (final (i, cover) in ids.indexed) cover: hashes[i],
        },
        approves: (m['operation'] as String).endsWith('-approve'),
        failed: _refused(path, raw, id, snapshot),
      );
    } catch (_) {
      return null;
    }
  }

  /// 本体がこの内容の依頼を受け付けられなかった記録（90_system/intake-errors）があり、受け付けた記録がない。
  static bool _refused(
    String path,
    String raw,
    String id,
    VaultSnapshot snapshot,
  ) {
    if (snapshot.files.containsKey('90_system/intake/$id.json')) return false;
    final record =
        snapshot.files['90_system/intake-errors/${digest(path)}.json'];
    if (record == null) return false;
    try {
      final error = jsonDecode(record) as Map;
      return error['schema_version'] == 1 &&
          error['path'] == path &&
          ['error', 'conflict'].contains(error['status']) &&
          error['file_hash'] == digest(raw);
    } catch (_) {
      return false;
    }
  }
}
