part of '../review_candidates.dart';

/// 同じ対象を指すプロジェクト案の組と、名前か別名が同じ案による採用・まとめた判断の待ち。
extension ReviewRepositoryGroups on ReviewRepository {
  /// 代表の案にまとめる、同じ対象を指す確認待ちの案（本体の一覧の順）。
  ///
  /// 代表の案もまとめる案も、この端末で確認待ちとして読めているものだけをまとめる。
  /// 判断を依頼済みの案（その案だけの依頼も、ほかの案とまとめた依頼も）はまとめない。
  /// 代表の案の判断を依頼済みのときは、その依頼に含めた案だけをまとめる（含めなかった案は、1件ずつ判断を待つ）。
  /// 代表の案がほかの案の依頼に含まれているときは、残りの案を依頼済みの行に隠さないよう、まとめない。
  /// 1回の判断でまとめられる上限（[maxProposalCovers]）を超える分も、1件ずつ示す。
  List<ReviewCandidate> groupMembers(ReviewCandidate lead) =>
      identical(_byId[lead.id], lead)
      ? _groups[lead.id] ??= _groupMembers(lead)
      : _groupMembers(lead);

  List<ReviewCandidate> _groupMembers(ReviewCandidate lead) {
    if (lead.status != 'pending' || lead.duplicates.isEmpty) return const [];
    final request = _ownRequest(lead), members = <ReviewCandidate>[];
    if (request == null && _request(lead) != null) return const [];
    for (final id in lead.duplicates) {
      final member = byId(id);
      if (member != null &&
          member.status == 'pending' &&
          member.duplicateOf == lead.id &&
          (request == null
              ? _request(member) == null
              : _ownRequest(member) == null &&
                    request.covers[member.id] == member.candidateHash)) {
        members.add(member);
        if (members.length == maxProposalCovers) break;
      }
    }
    return List.unmodifiable(members);
  }

  /// 本体がほぼ同じ内容として代表の方針の候補へまとめた、確認待ちの候補（本体の一覧の順）。
  /// 代表の候補が確認待ちで判断を依頼していないときだけまとめる。判断を依頼済みの候補はまとめない。
  List<ReviewCandidate> policyMembers(ReviewCandidate lead) {
    if (lead.kind == 'project' ||
        lead.status != 'pending' ||
        lead.folded.isEmpty ||
        _request(lead) != null) {
      return const [];
    }
    return [
      for (final f in lead.folded)
        if (byId(f.id) case final member?
            when member.status == 'pending' &&
                member.foldedInto == lead.id &&
                _request(member) == null)
          member,
    ];
  }

  /// この方針の候補をまとめている、確認待ちの代表の候補。まとめられていなければnull。
  ReviewCandidate? policyLead(ReviewCandidate member) {
    final id = member.foldedInto;
    if (id == null) return null;
    final lead = byId(id);
    return lead != null && policyMembers(lead).any((m) => m.id == member.id)
        ? lead
        : null;
  }

  /// この案をまとめている、確認待ちの代表の案。まとめられていなければnull。
  ReviewCandidate? groupLead(ReviewCandidate member) {
    final id = member.duplicateOf;
    if (id == null) return null;
    final lead = byId(id);
    return lead != null && groupMembers(lead).any((m) => m.id == member.id)
        ? lead
        : null;
  }

  /// 名前と別名を、本体が名前の重なりを比べるときと同じ規則（NFKC・前後の空白の除去・小文字化）で正規化したもの。
  Set<String> _namesOf(ReviewCandidate c) => identical(_byId[c.id], c)
      ? _names[c.id] ??= _normalized(c)
      : _normalized(c);

  static Set<String> _normalized(ReviewCandidate c) => {
    for (final name in [c.title, ...c.aliases]) normalizeProjectName(name),
  }..remove('');

  /// 名前か別名が一致するか。本体は、採用でできたプロジェクトと名前か別名が一致する残りの案を、古い案として扱う。
  bool _sameName(ReviewCandidate a, ReviewCandidate b) =>
      _namesOf(a).any(_namesOf(b).contains);

  /// 一覧では確認待ちで、依頼が確認したときの内容のままの案。そうでなければnull。
  /// この端末では操作できない案（判断記録だけが先に届いた、根拠が未同期）も、一覧が作り直されるまでは含める。
  ReviewCandidate? _unchanged(Object? id, Object? hash) {
    final c = _byId[id];
    return c != null && c.data['status'] == 'pending' && c.candidateHash == hash
        ? c
        : null;
  }

  /// まとめた判断を待つ理由になっている案。なければnull。
  ///
  /// 採用の依頼が反映を待っている案のうち、名前か別名が、代表の案かまとめる案（[covers]）のどれかと一致する案を返す。
  /// 採用でプロジェクトができると、名前か別名が一致する残りの案は古い案になり、古い案を含むまとめた依頼は
  /// 全体が受け付けられなくなる。反映を待ってから判断するか、一致する案を外して判断する（1件ずつの判断は止めない）。
  ReviewCandidate? groupBlocker(
    ReviewCandidate lead,
    List<ReviewCandidate> covers,
  ) {
    // まとめる案がない判断は止めない。判断を依頼済みの代表の案は、もう判断しないので待つ理由がない。
    if (covers.isEmpty || _request(lead) != null) return null;
    final deciding = [lead, ...covers];
    for (final other in _approving) {
      if (deciding.any((c) => _sameName(other, c))) return other;
    }
    return null;
  }

  /// 画面に見せている[id]の候補の中身（まとめている案・候補を含む）。答える前と送る直前で比べ、違えば送らずに見直してもらう。
  /// 関係のないメモが届いただけでは変わらない。候補がなければnull。
  String? shownAs(String id) {
    final item = byId(id);
    if (item == null) return null;
    return jsonEncode([
      for (final i in [item, ...groupMembers(item), ...policyMembers(item)])
        [
          i.id,
          i.candidateHash,
          i.status,
          i.similarProjects,
          for (final path in i.dependencies.keys.toList()..sort())
            [path, i.dependencies[path]],
        ],
    ]);
  }

  /// [among]のうち、[other]と名前か別名が同じ案。
  List<ReviewCandidate> sameNamed(
    ReviewCandidate other,
    Iterable<ReviewCandidate> among,
  ) => [
    for (final c in among)
      if (_sameName(other, c)) c,
  ];

  /// この案の採用を待つ理由になっている、まとめた判断の代表の案。なければnull。
  ///
  /// 反映を待っているまとめた判断に含まれる案のどれかと、この案の名前か別名が一致するとき、その判断の代表の案を返す。
  /// この案の採用が先に反映されると、名前か別名が一致する案が古い案になり、まとめた依頼の全体が受け付けられなくなる。
  /// 本体は、同じ実行に届いた依頼をIDの順に受け付けるので、後から依頼しても先に反映されることがある（却下は止めない）。
  ReviewCandidate? approveBlocker(ReviewCandidate candidate) {
    // 採用でプロジェクトができるのは、プロジェクト案だけ。判断できない案と、判断を依頼済みの案
    // （まとめた判断に含まれている案を含む）は、もう判断しないので待つ理由がない。
    if (candidate.kind != 'project' ||
        !candidate.actionable ||
        _request(candidate) != null) {
      return null;
    }
    for (final group in _grouped) {
      if (group.any((c) => _sameName(candidate, c))) return group.first;
    }
    return null;
  }
}
