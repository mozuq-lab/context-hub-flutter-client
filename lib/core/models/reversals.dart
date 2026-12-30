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

/// 反映された答えを取り消す（`answer-undo`）。答えの記録は消さず、取り消した記録を足す。
class UndoAnswer extends Reversal {
  const UndoAnswer(this.answerId);

  /// 答えの記録のID（[answerIdPattern]）。
  final String answerId;
  AnswerKind get kind => AnswerKind.of(answerId);
}

/// 答えの記録のID。頭文字で種類が決まる（[AnswerKind]）。
final answerIdPattern = RegExp(
  r'^(?:APR|PAPR|HDM|WREP|OCC|DCK)-[0-9A-HJKMNP-TV-Z]{26}$',
);

/// 反映された後に取り消せる答えの種類。[code]は本体の種類の名前（`answerUndoKinds`）、[prefix]は記録のIDの頭文字。
enum AnswerKind {
  /// 方針・知識の候補を外した。
  policy('policy', 'APR'),

  /// プロジェクト案を作らないことにした。
  project('project', 'PAPR'),

  /// 「片付いたかも」に「まだ」と答えた。
  hint('hint', 'HDM'),

  /// 「返事が来たかも」に「返事ではない」と答えた。
  waitReply('wait-reply', 'WREP'),

  /// 繰り返しの今回を、完了か見送りにした。
  round('occurrence', 'OCC'),

  /// 決めたことの答え合わせに答えた。
  check('decision-check', 'DCK');

  const AnswerKind(this.code, this.prefix);
  final String code, prefix;

  /// 答えの記録[answerId]の種類。
  static AnswerKind of(String answerId) =>
      values.firstWhere((k) => answerId.startsWith('${k.prefix}-'));

  /// 候補（方針の候補・プロジェクト案）を外した答えか。
  bool get dropped => this == policy || this == project;
}

/// 候補を外した答え[answerId]の、候補のID（候補とその判断の記録は、頭文字だけが違う）。
String answeredCandidateId(String answerId) => answerId.replaceFirstMapped(
  RegExp(r'^(P?)APR-'),
  (m) => '${m[1]}CAN-',
);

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

  /// 答えた後に変わったので、もう戻せない（日付を変えた回・もとのメモを直した候補など）。
  changed,
}

/// 送った答えを、受け取られた後に戻せるか。[way]は、いま戻せるとき（[ReversalState.ready]）の戻し方。
typedef AnswerReversal = ({ReversalState state, Reversal? way});

/// 1つの答えで送った依頼の、それぞれの戻し方[all]を合わせた様子。
///
/// 戻す方法のない依頼（nullのもの。「方針にする」など）が混ざる答えは、一部だけが元に戻るのを避けるため、戻せない（null）とする。
ReversalState? reversalStateOf(Iterable<AnswerReversal?> all) {
  final states = {for (final r in all) r?.state};
  if (states.contains(null)) return null;
  return const [
    ReversalState.waiting,
    ReversalState.ready,
    ReversalState.sent,
    ReversalState.back,
    ReversalState.changed,
  ].where(states.contains).firstOrNull;
}
