import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'models.dart';

/// プロジェクトの懸念（本体のproject-concerns）。まだ起きていないが起きたら困ることを、本人がプロジェクトに5件まで置き、決めた日に見直す。
/// 記録はそのときの見張っている並びの全体を1件に書き、プロジェクトごとに最後の記録が効く（節目・数字と同じ）。
/// 見直しで「起きた」「もう心配ない」を選んだ懸念は並びから外れ、その記録の`closed`に残る。AIは懸念を作らない・閉じない。

/// 数・文字数の上限と、重さ「大」を週次レビューに出す日数（本体と同じ。本体の`intake-features.json`の`project_concerns`で上書きする）。
const concernsMax = 5;
const concernTextChars = 60;
const concernSignChars = 80;
const concernPrepChars = 80;
const concernQuietDays = 30;

final concernIdPattern = RegExp(r'^CN-[0-9A-HJKMNP-TV-Z]{26}$');
final concernsRecordIdPattern = RegExp(r'^PCN-[0-9A-HJKMNP-TV-Z]{26}$');

/// 重さ（本体のconcernWeights・concernWeightLabelsと同じ）。重い順。
const concernWeights = ['high', 'medium', 'low'];
const concernWeightLabels = {'high': '大', 'medium': '中', 'low': '小'};

/// 閉じたときの結果（本体のconcernOutcomeLabelsと同じ）。
const concernOutcomeLabels = {'occurred': '起きた', 'cleared': 'もう心配ない'};

/// 本体のlineTextと同じ1行の文字の規則。文字数は本体（zod 4の文字列の上限）と同じくコードポイントで数える（絵文字1つは1文字）。
bool validConcernText(Object? value, int max) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= max &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value) &&
    value.trim() == value;

/// 入力した文を送る形に整える。
String normalizeConcernText(String value) => unicode.nfc(value.trim());

/// 文の重なりの比べ方（本体のtextKeyと同じ。NFKC・前後の空白・小文字）。
String concernTextKey(String text) => unicode.nfkc(text).trim().toLowerCase();

/// 1つの懸念。[sign]は何が見えたら危ないか、[prep]は起きたらどうするか、[reviewOn]は次に見直す日（どれも任意）。
/// [since]は置いた日、[reviewedOn]は最後に「まだある」と見直した日（本体が依頼の日時から決める。新しく足す懸念ではnull）。
class Concern {
  const Concern({
    required this.id,
    required this.text,
    required this.weight,
    this.sign,
    this.prep,
    this.reviewOn,
    this.since,
    this.reviewedOn,
  });

  /// 懸念のID。新しく足す懸念（まだ本体が記録していない）ではnull。
  final String? id;
  final String text, weight;
  final String? sign, prep, reviewOn, since, reviewedOn;

  /// 依頼で送る形（本体のproject-concernsの`concerns`の1件）。[reviewed]は「まだある」と見直したこと。
  Map<String, dynamic> toRequest({bool reviewed = false}) => {
    'id': ?id,
    'text': text,
    'sign': sign,
    'prep': prep,
    'weight': weight,
    'review_on': reviewOn,
    if (reviewed) 'reviewed': true,
  };

  /// 本人が変えられる欄が同じか（置いた日・見直した日は本体が決めるので比べない）。
  bool sameDraft(Concern other) =>
      other.id == id &&
      other.text == text &&
      other.sign == sign &&
      other.prep == prep &&
      other.weight == weight &&
      other.reviewOn == reviewOn;

  Concern copyWith({String? reviewOn, bool clearReviewOn = false}) => Concern(
    id: id,
    text: text,
    weight: weight,
    sign: sign,
    prep: prep,
    reviewOn: clearReviewOn ? null : reviewOn ?? this.reviewOn,
    since: since,
    reviewedOn: reviewedOn,
  );

  /// 記録の1件。形が合わなければnull（本体のconcernSchemaと同じ。任意の欄は、ないときは欄ごと書かない）。
  static Concern? tryParse(Object? raw) {
    if (raw is! Map ||
        raw.keys.any(
          (k) => !const [
            'id',
            'text',
            'sign',
            'prep',
            'weight',
            'review_on',
            'since',
            'reviewed_on',
          ].contains(k),
        ) ||
        raw['id'] is! String ||
        !concernIdPattern.hasMatch(raw['id']) ||
        !validConcernText(raw['text'], concernTextChars) ||
        (raw.containsKey('sign') &&
            !validConcernText(raw['sign'], concernSignChars)) ||
        (raw.containsKey('prep') &&
            !validConcernText(raw['prep'], concernPrepChars)) ||
        !concernWeights.contains(raw['weight']) ||
        (raw.containsKey('review_on') &&
            !validScheduleDate(raw['review_on'])) ||
        !validScheduleDate(raw['since']) ||
        (raw.containsKey('reviewed_on') &&
            !validScheduleDate(raw['reviewed_on']))) {
      return null;
    }
    return Concern(
      id: raw['id'] as String,
      text: raw['text'] as String,
      weight: raw['weight'] as String,
      sign: raw['sign'] as String?,
      prep: raw['prep'] as String?,
      reviewOn: raw['review_on'] as String?,
      since: raw['since'] as String,
      reviewedOn: raw['reviewed_on'] as String?,
    );
  }

  /// 見直す日が来たか（本体のconcernDueと同じ。見直す日の後に「まだある」と見直していれば来ていない）。
  bool due(String today) =>
      reviewOn != null &&
      reviewOn!.compareTo(today) <= 0 &&
      !(reviewedOn != null && reviewedOn!.compareTo(reviewOn!) >= 0);

  /// 最後に見直した日（見直していなければ置いた日）。
  String get lastLooked => reviewedOn ?? since!;

  /// 重さ「大」で[quietDays]日以上見直していないか（本体のconcernQuietと同じ。見直す日が来たものは除く）。
  bool quiet(String today, [int quietDays = concernQuietDays]) =>
      weight == 'high' &&
      !due(today) &&
      // 暦日の差（夏時間で1時間ずれても日数が変わらないよう、本体と同じくUTCの日で数える）。
      waitingDays(lastLooked, today) >= quietDays;
}

/// 閉じた懸念（その記録で「起きた」「もう心配ない」を選んだもの）。
typedef ClosedConcern = ({
  String id,
  String text,
  String? prep,
  String weight,
  String outcome,
  String on,
});

/// プロジェクトに今効いている懸念の並び（最後の記録）。
class ProjectConcerns {
  const ProjectConcerns({
    required this.recordId,
    required this.projectId,
    required this.concerns,
    required this.closed,
    required this.changedAt,
  });
  final String recordId, projectId;
  final List<Concern> concerns;
  final List<ClosedConcern> closed;
  final DateTime changedAt;
}

/// [seen]の並びを見て書いた[next]を、その後に別の端末などで変わった今の並び[now]に合わせる（送れなくて、開き直すとき）。
///
/// 手を付けていない懸念は今の内容に替え、今はもうないもの（閉じた・外した）は外す。書き直していた懸念がなくなっていたら、文を失わない
/// よう、新しい懸念として残す。増えていた懸念は、後ろに足す。
List<Concern> rebaseConcerns(
  List<Concern> seen,
  List<Concern> next,
  List<Concern> now,
) {
  Concern? among(List<Concern> list, String? id) =>
      id == null ? null : list.where((c) => c.id == id).firstOrNull;
  final result = <Concern>[];
  for (final c in next) {
    final before = among(seen, c.id), latest = among(now, c.id);
    if (before != null && c.sameDraft(before)) {
      if (latest != null) result.add(latest);
      continue;
    }
    result.add(
      Concern(
        id: latest?.id,
        text: c.text,
        weight: c.weight,
        sign: c.sign,
        prep: c.prep,
        reviewOn: c.reviewOn,
        since: latest?.since,
        reviewedOn: latest?.reviewedOn,
      ),
    );
  }
  return [
    ...result,
    for (final c in now)
      if (among(seen, c.id) == null && among(next, c.id) == null) c,
  ];
}

/// 件数のまとめ（本体のconcernCountLabelと同じ。「懸念2件（大1）」）。懸念がなければnull。
String? concernCountLabel(List<Concern> concerns) {
  if (concerns.isEmpty) return null;
  final high = concerns.where((c) => c.weight == 'high').length;
  return '懸念${concerns.length}件${high > 0 ? '（大$high）' : ''}';
}

/// 見直す日が来た懸念を、見直す日の古い順（同じ日は重い順、並びの順）に並べる（本体のdueConcernsと同じ）。
List<Concern> dueConcerns(List<Concern> concerns, String today) {
  final due = [
    for (final (i, c) in concerns.indexed)
      if (c.due(today)) (i: i, c: c),
  ];
  due.sort(
    (a, b) => switch (a.c.reviewOn!.compareTo(b.c.reviewOn!)) {
      0 => switch (concernWeights
          .indexOf(a.c.weight)
          .compareTo(concernWeights.indexOf(b.c.weight))) {
        0 => a.i.compareTo(b.i),
        final n => n,
      },
      final n => n,
    },
  );
  return [for (final x in due) x.c];
}
