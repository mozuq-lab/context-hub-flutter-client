import 'json_record.dart';
import 'parser.dart' show inputIdPattern, timestamp;

/// 整理（AIの読み取り）の対象から外す・戻す本人の判断1件（本体の`organize-skips.ts`）。
class OrganizeSkip {
  const OrganizeSkip({
    required this.id,
    required this.inputId,
    required this.skip,
    required this.attempts,
    required this.decidedAt,
  });
  final String id, inputId;

  /// trueは「読まなくてよい」、falseはやめた記録。
  final bool skip;
  final int attempts;
  final DateTime decidedAt;

  factory OrganizeSkip.decode(String source, {required String id}) {
    final j = JsonRecord.versioned(source);
    j.check('id', j['id'] == id);
    return OrganizeSkip(
      id: id,
      inputId: j.str('input_id', pattern: inputIdPattern),
      skip: j.oneOf('action', const ['skip', 'unskip']) == 'skip',
      attempts: j.integer('attempts', min: 0),
      decidedAt: j.time('decided_at'),
    );
  }
}

/// もう一度読んでもらう依頼の記録1件。
class OrganizeRetry {
  const OrganizeRetry({
    required this.id,
    required this.inputId,
    required this.attempts,
    required this.decidedAt,
  });
  final String id, inputId;
  final int attempts;

  /// 本人が頼んだ日時（書かない版の本体では、記録した日時）。
  final DateTime? decidedAt;

  static OrganizeRetry? from(Map<String, dynamic> j) {
    final attempts = j['attempts'];
    return j['schema_version'] == 1 &&
            j['id'] is String &&
            j['input_id'] is String &&
            inputIdPattern.hasMatch(j['input_id'] as String) &&
            attempts is int &&
            attempts >= 1
        ? OrganizeRetry(
            id: j['id'] as String,
            inputId: j['input_id'] as String,
            attempts: attempts,
            decidedAt: timestamp(j['decided_at']) ?? timestamp(j['created_at']),
          )
        : null;
  }
}

/// 印の付いているメモ（[skipped]）と、印を外したので次の整理で読み取る失敗したメモ（[reopened]）の入力ID。
typedef OrganizeSkipState = ({Set<String> skipped, Set<String> reopened});

/// いまの印を求める（本体の`organizeSkipState`と同じ決め方）。同じメモでは、本人が判断した日時の順で最後のものが効き、
/// その後に「もう一度読んでもらう」を頼んでいれば外れたものとする。読み終えたメモの印は効かない。
/// [receipt]は、入力IDの整理の結果（まだ整理していなければnull）。
OrganizeSkipState organizeSkipState(
  Iterable<OrganizeSkip> records,
  Iterable<OrganizeRetry> retries,
  ({Object? status, Object? attempts})? Function(String inputId) receipt,
) {
  final latest = <String, OrganizeSkip>{}, tried = <String, int>{};
  for (final r
      in [...records]..sort((a, b) {
        final at = a.decidedAt.compareTo(b.decidedAt);
        return at != 0 ? at : a.id.compareTo(b.id);
      })) {
    final last = latest[r.inputId];
    latest[r.inputId] = r;
    if (r.skip) continue;
    // 続けて外したときは1回の判断とみなし、試行回数は最も少ないものを使う。
    final before = last != null && !last.skip ? tried[r.inputId]! : r.attempts;
    tried[r.inputId] = before < r.attempts ? before : r.attempts;
  }
  final skipped = <String>{}, reopened = <String>{};
  for (final MapEntry(key: id, value: r) in latest.entries) {
    final now = receipt(id);
    if (now?.status == 'organized') continue;
    if (r.skip) {
      if (!retries.any(
        (t) => t.inputId == id && (t.decidedAt?.isAfter(r.decidedAt) ?? false),
      )) {
        skipped.add(id);
      }
    } else if (now != null && now.attempts == tried[id]) {
      reopened.add(id);
    }
  }
  return (skipped: skipped, reopened: reopened);
}
