part of '../repository.dart';

const AnswerReversal _reversalWaiting = (
      state: ReversalState.waiting,
      way: null,
    ),
    _reversalSent = (state: ReversalState.sent, way: null),
    _reversalBack = (state: ReversalState.back, way: null);
AnswerReversal _reversalReady(Reversal way) =>
    (state: ReversalState.ready, way: way);

/// 送った答えを、Mac miniが受け取った後に元へ戻す方法。種類ごとの戻し方は、受付の定義（`_IntakeKind.reverse`）に置く。
///
/// 受け取られる前の依頼は取り消せる（`HubController.withdrawRequest`）。受け取られた後は、逆の依頼を送って戻す。
extension HubRepositoryReversals on HubRepository {
  /// 依頼[requestId]の答えを、受け取られた後に戻せるか。戻す方法のない種類・対応前の本体・断られた依頼ではnull。
  AnswerReversal? reversalOf(String requestId) => _reversals[requestId]?.call();

  /// 置き場[scope]の、いまの名前。統合したプロジェクトは統合先。
  String _placeNow(String scope) =>
      scope == unassignedScope ? scope : resolveProject(scope);

  /// 片付けた・外した項目の戻し方。その後に戻したもの（もう一度片付けたものも）は、前の答えとしては戻っている。
  AnswerReversal? _reopenReversal(_IntakeRead read) {
    final m = read.m;
    if (m['action'] == 'reopen') return null;
    final key = m['item_key'] as String, outstanding = itemRequestIdFor(key);
    if (outstanding != null) {
      return outstanding != read.item.id &&
              _outstandingItemActions[key] == 'reopen'
          ? _reversalSent
          : _reversalWaiting;
    }
    final scope = _placeNow(m['project_id'] as String),
        item = itemsOf(scope)?.where((i) => i.key == key).firstOrNull,
        latest = _latestResolutions[key];
    if (item == null) return null;
    return !item.resolved ||
            latest != null && latest.compareTo(read.recordId!) > 0
        ? _reversalBack
        : _reversalReady(ReopenItem(scope, item));
  }

  /// 「やらない」にした候補の戻し方。まとめて送ったもののうち、いま戻せるものを戻す。
  AnswerReversal? _restoreReversal(_IntakeRead read) {
    if (read.m['action'] == 'restore') return null;
    final ready = <CandidateTarget>[];
    var sent = false, listed = false;
    for (final t in _candidateTargets(read.m['candidates'])) {
      if (read.skipped.contains(t)) continue;
      if (candidateRequestFor(t.scope, t.key) case final request?) {
        if (!request.restore) return _reversalWaiting;
        sent = true;
      } else if (declinedIn(t.scope).any((d) => d.key == t.key && !d.gone)) {
        ready.add(t);
      } else {
        listed |= _candidateListed(t);
      }
    }
    return ready.isNotEmpty
        ? _reversalReady(RestoreCandidates(ready))
        : sent
        ? _reversalSent
        : listed
        ? _reversalBack
        : null;
  }
}
