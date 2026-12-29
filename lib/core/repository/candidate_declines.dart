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
    if (row == null) return null;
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

  /// 「やらない」にした候補のうち、戻すと一覧に現れるもの（新しい順）。進行中のプロジェクトと、プロジェクト未定から集める。
  List<({String scope, DeclinedCandidate candidate})> get declinedCandidates =>
      [
        for (final scope in [
          unassignedScope,
          for (final p in actionableProjects) p.id,
        ])
          for (final d in declinedIn(scope))
            if (!d.gone) (scope: scope, candidate: d),
      ]..sort((a, b) {
        final at = b.candidate.at.compareTo(a.candidate.at);
        return at != 0 ? at : a.candidate.key.compareTo(b.candidate.key);
      });

  /// 候補を断る・戻す依頼で、まだ反映されていないもの（同じ候補には、最後の1件）。
  ({String requestId, bool restore})? candidateRequestFor(
    String scope,
    String key,
  ) => _candidateRequests[(scope: scope, key: key)];

  /// 「やらない」を送って、反映を待っている候補か。
  bool declining(String scope, String? key) =>
      key != null && candidateRequestFor(scope, key)?.restore == false;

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
        if (read.skipped.contains(target)) continue;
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
              if (read.skipped.length case final n when n > 0)
                '$n件は、もう片付いているか、一覧にないため、そのままです。',
            ].join();
    }
  }

  /// 置き場の項目一覧が、[at]より後に作られているか。統合したプロジェクトは、統合先の一覧で確かめる。
  bool _listedSince(String scope, DateTime at) {
    final listed = scope == unassignedScope
        ? unassignedItemsGeneratedAt
        : projects[resolveProject(scope)]?.nowItemsGeneratedAt;
    return listed != null && !listed.isBefore(at);
  }
}
