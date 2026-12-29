part of '../models.dart';

/// Mac miniが受け取った答えを、元に戻す方法。送った依頼から求める（`HubRepositoryReversals.reversalOf`）。
sealed class Reversal {
  const Reversal();
}

/// 片付けた・外した項目を、元の欄へ戻す（`item-resolution`の`reopen`）。
class ReopenItem extends Reversal {
  const ReopenItem(this.scope, this.item);
  final String scope;
  final NowItemRef item;
}

/// 「やらない」にした候補を、元の一覧へ戻す（`candidate-decline`の`restore`）。
class RestoreCandidates extends Reversal {
  const RestoreCandidates(this.candidates);
  final List<CandidateTarget> candidates;
}

/// 受け取られた答えの、いまの様子。
enum ReversalState {
  /// 反映を待っている（反映されたら、戻せる）。
  waiting,

  /// 戻せる。
  ready,

  /// 戻す依頼を送って、反映を待っている。
  sent,

  /// もう元に戻っている。
  back,
}

/// 送った答えを、受け取られた後に戻せるか。[way]は、いま戻せるとき（[ReversalState.ready]）の戻し方。
typedef AnswerReversal = ({ReversalState state, Reversal? way});
