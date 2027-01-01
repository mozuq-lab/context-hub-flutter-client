part of '../repository.dart';

/// 本体がNOWの行に載せるときの、無害化した本文（改行を空白に、HTMLコメントの開始を無効に）。
String _nowText(String text) =>
    text.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll('<!--', '&lt;!--');

/// AIの候補を「やらない」と断る・断った候補を戻す（本体のcandidate-declines.ts）。
///
/// 断れるのは、本人がまだ確かめていない候補だけ（「提案」の行・未確認の読み取り・プロジェクト未定のメモの行）。本体は、断った候補を
/// 一覧の`items`・`proposals`から外し、`declined`に残す。言い換えて挙げ直さないよう、次の読み取りでAIにも伝える。
extension HubRepositoryCandidateDeclines on HubRepository {
  /// 「提案」の行の項目キー。項目一覧に載っていなければnull（対応前の本体・一覧の同期待ち）。
  String? proposalKey(HubProject project, NowEntry entry) {
    final row = HubRepository._proposalRow.firstMatch(entry.raw);
    if (row == null || !intakeFeatures.candidateDeclines) return null;
    final found = project.proposals
        .where((p) => p.inputId == row[2] && _nowText(p.text) == row[1])
        .toList();
    return found.length == 1 ? found.single.key : null;
  }

  /// 項目の行を「やらない」と断れるか。自分で足した行動と、AIの作業の記録で確認済みの次の一手は断れない（外す報告を使う）。
  bool declinable(String scope, NowItemRef item) =>
      intakeFeatures.candidateDeclines &&
      !item.action &&
      !item.resolved &&
      (scope == unassignedScope || item.section == 'open');

  /// 置き場で断った候補（新しい順）。
  List<DeclinedCandidate> declinedIn(String scope) => scope == unassignedScope
      ? unassignedDeclined
      : projects[scope]?.declined ?? const [];

  /// 断った候補が多く、置き場[scope]の一覧に載りきっていないか。一覧には、置き場ごとに新しい[declinedListed]件までが載る。
  /// 載っていない候補も、項目キーで指せば戻せる（もう戻してあったものは、本体が飛ばす）。
  /// 全部の件数を書く本体では、その件数で決める。
  bool declinedCut(String scope) =>
      (_declinedTotalIn(scope) ?? 0) > declinedIn(scope).length ||
      declinedIn(scope).length >= declinedListed;
  static const declinedListed = 100;
  int? _declinedTotalIn(String scope) => scope == unassignedScope
      ? _unassignedDeclinedTotal
      : projects[scope]?.declinedTotal;

  /// 置き場[scope]で「やらない」にした候補のうち、戻すと一覧に現れるもの。
  ///
  /// 本体が断れる候補（[declinedIn]）のほかに、断れなかった候補（確認済みの次の一手と、断る依頼に対応する前の本体の候補）を
  /// 「もう古い」として外したものも含める。
  List<DroppedCandidate> droppedIn(String scope) => [
    for (final d in declinedIn(scope))
      if (!d.gone)
        DroppedCandidate(
          scope: scope,
          key: d.key,
          shown: d.shown,
          at: d.at,
          way: RestoreCandidates([(scope: scope, key: d.key)]),
        ),
    for (final i in itemsOf(scope) ?? const <NowItemRef>[])
      if (i.excluded &&
          i.exclusionReason == 'outdated' &&
          _candidateItem(scope, i))
        DroppedCandidate(
          scope: scope,
          key: i.key,
          shown: i.shown,
          at: i.resolvedAt,
          way: ReopenItem(scope, i),
        ),
  ];

  /// やることの候補として出している項目か（自分で足した行動と、決める問いは含まない）。
  bool _candidateItem(String scope, NowItemRef i) =>
      !i.action &&
      (scope == unassignedScope || i.section == 'next' || unverifiedNext(i));

  /// 進行中のプロジェクトとプロジェクト未定の、「やらない」にした候補（新しい順）。
  List<DroppedCandidate> get droppedCandidates =>
      [for (final scope in _droppedScopes) ...droppedIn(scope)]..sort((a, b) {
        final at = (b.at ?? _epoch).compareTo(a.at ?? _epoch);
        return at != 0 ? at : a.key.compareTo(b.key);
      });
  Iterable<String> get _droppedScopes => [
    unassignedScope,
    for (final p in actionableProjects) p.id,
  ];

  /// [droppedCandidates]に、本体の一覧に載りきらなかったものがあるか。
  bool get droppedCut => _droppedScopes.any(declinedCut);

  /// [droppedCandidates]に載りきらなかった、古い候補の件数。全部の件数を書かない本体では0。
  int get droppedHidden => [
    for (final scope in _droppedScopes)
      if (_declinedTotalIn(scope) case final total?)
        math.max(0, total - declinedIn(scope).length),
  ].fold(0, (a, b) => a + b);

  /// 「やらない」にした候補への依頼で、反映を待っているもの。trueは戻す依頼、falseは外した依頼（一覧が、受け取りの知らせより
  /// 先に届いたとき）。なければnull。
  bool? returning(DroppedCandidate d) => switch (d.way) {
    ReopenItem() => returningItem(d.key),
    RestoreCandidates() => candidateRequestFor(d.scope, d.key)?.restore,
    UndoAnswer(:final answerId) =>
      _outstandingUndos.containsKey(answerId) ? true : null,
  };

  /// 項目一覧では「やらない」にした候補になっているのに、まだ残っている「提案」の行か（NOW.mdやメモの一覧が、後から同期されるとき。
  /// 「次の一手」「未解決」の行は、読み込んだときに外してある）。[inputId]はもとのメモ、[text]はNOWに載った文。
  bool alreadyDeclined(
    String scope, {
    required String? inputId,
    required String text,
  }) => declinedIn(scope)
      .any((d) => d.inputId == inputId && _nowText(d.text) == _nowText(text));

  /// 候補を断る・戻す依頼で、まだ反映されていないもの（同じ候補には、最後の1件）。
  ({String requestId, bool restore})? candidateRequestFor(
    String scope,
    String key,
  ) => _candidateRequests[(scope: scope, key: key)];

  /// 「やることにする」で引き取る元の行[from]に、「やらない」を送って、反映を待っているか。
  bool decliningSource(ActionSource from) => _candidateRequests.entries.any(
    (e) =>
        !e.value.restore &&
        (e.key.key == from.key ||
            (projects[e.key.scope]?.proposals.any(
                  (p) =>
                      p.key == e.key.key &&
                      p.inputId == from.inputId &&
                      p.text == from.text,
                ) ??
                false)),
  );

  /// 候補が、いまの一覧（「提案」の行か、まだ片付けていない項目の行）にあるか。
  bool _candidateListed(CandidateTarget t) =>
      (projects[t.scope]?.proposals.any((p) => p.key == t.key) ?? false) ||
      (itemsOf(t.scope)?.any((i) => i.key == t.key && !i.resolved) ?? false);

  /// 断る・戻す依頼が指す候補の文（依頼の見出しに使う）。いまの一覧になければnull。
  String? _candidateText(String scope, String key) {
    final place = _placeNow(scope);
    for (final p in projects[place]?.proposals ?? const <ListedProposal>[]) {
      if (p.key == key) return plainInline(p.text);
    }
    return _itemOf(place, key)?.shown ??
        declinedIn(place).where((d) => d.key == key).firstOrNull?.shown;
  }

  /// 候補を断る・戻す依頼の見出し。まとめて送ったものは、件数と先頭の文を示す。
  String _candidateDeclineTitle(Map<String, dynamic> m) {
    final all = _candidateTargets(m['candidates']),
        first = all
            .map((t) => _candidateText(t.scope, t.key))
            .nonNulls
            .firstOrNull,
        what = all.length == 1 ? '候補' : '候補${all.length}件';
    return '${m['action'] == 'restore' ? '「やらない」にした$whatを元に戻す' : '$whatに「やらない」'}: '
        '${first == null ? 'いまの一覧にない候補' : clip(first, 80)}'
        '${first != null && all.length > 1 ? ' など' : ''}';
  }

  /// 候補を断る・戻す依頼の反映状況。記録の作成後に置き場の項目一覧が作り直され、同期されていれば反映済みとする。
  /// 同じ候補への依頼は、最後のものだけが有効（断ったものを戻し、また断ることがある）。
  void _candidateDeclineRequests(List<_IntakeRead> reads) {
    reads.sort((a, b) {
      final at = (a.item.at ?? _epoch).compareTo(b.item.at ?? _epoch);
      return at != 0 ? at : a.item.id.compareTo(b.item.id);
    });
    for (final read in reads) {
      final item = read.item;
      if (item.state != 'waiting' && item.state != 'accepted') continue;
      final restore = read.m['action'] == 'restore';
      var waiting = false;
      for (final target in _candidateTargets(read.m['candidates'])) {
        if (read.skipped.containsKey(target)) continue;
        if (item.state == 'accepted' &&
            _listedSince(target.scope, ulidTime(read.recordId!.substring(4)))) {
          _candidateRequests.remove(target);
        } else {
          waiting = true;
          _candidateRequests[target] = (requestId: item.id, restore: restore);
        }
      }
      if (item.state != 'accepted') continue;
      item.detail = waiting
          ? 'Mac miniが受け取り済み。現状の同期を待っています。'
          : [
              restore ? '候補を、元の一覧に戻しました。' : '候補を「やらない」にしました。',
              for (final MapEntry(key: cause, value: n) in _skippedCauses(
                read.skipped.values,
              ).entries)
                '$n件は、$cause、そのままです。',
            ].join();
    }
    // 断った行も、片付ける報告を送った行と同じく、反映されるまでほかの操作を止める。
    for (final MapEntry(key: target, value: request)
        in _candidateRequests.entries) {
      if (request.restore) continue;
      _outstandingItems[target.key] = request.requestId;
      _outstandingItemActions[target.key] = 'decline';
    }
  }

  /// 本体が飛ばした候補の理由ごとの件数。
  static Map<String, int> _skippedCauses(Iterable<String> causes) {
    final out = <String, int>{};
    for (final cause in causes) {
      final why = switch (cause) {
        'in-use' => 'ほかの項目の「先に済ませること」に選んであるため',
        'not-declined' => 'もう元に戻してあったため',
        'not-candidate' => '自分のやることになっているため',
        _ => 'もう片付いているか、一覧にないため',
      };
      out[why] = (out[why] ?? 0) + 1;
    }
    return out;
  }

  /// 置き場の項目一覧が、[at]より後に作られているか。統合したプロジェクトは、統合先の一覧で確かめる。
  bool _listedSince(String scope, DateTime at) {
    final listed = scope == unassignedScope
        ? unassignedItemsGeneratedAt
        : projects[resolveProject(scope)]?.nowItemsGeneratedAt;
    return listed != null && !listed.isBefore(at);
  }
}
