import 'json_record.dart';

/// 本体の動作状況（本体の`packages/core/src/run-status.ts`が、定期実行の終わりに書く派生物）。
/// 最後にいつ終わり、どこで失敗したかと、受付の見張りが動いているか、動いている本体の版。
const runStatusPath = '90_system/run-status.json';

/// 最後の回で、うまくいかなかったこと1つ。[part]は本体の部分の名前、[message]は本体が書いた利用者向けの文。
typedef RunFailure = ({String part, int? count, String? message});

/// 定期実行の最後の回。
class RunCycle {
  const RunCycle({
    required this.failed,
    required this.startedAt,
    this.finishedAt,
    this.okAt,
    this.streak = 0,
    this.failures = const [],
  });
  final bool failed;
  final DateTime startedAt;

  /// 最後に終わった時刻（失敗した回も含む。途中で止められた回は含まない）と、最後に失敗なく終わった時刻。
  final DateTime? finishedAt, okAt;

  /// 続けて失敗した回数。
  final int streak;
  final List<RunFailure> failures;

  /// 反映が途中で止まった回か（ほかの失敗は、その部分だけができていない）。終わる前に止められた回（再起動など）は、次の回で
  /// 取り戻すことが多いので、しばらく1回も終わっていないときだけ数える（[streak]は、ほかの失敗も一緒に数えている）。
  static const _halts = {'stopped', 'interrupted'};
  bool get halted =>
      failed && (_has('stopped') || _has('interrupted') && _long);
  bool get _long {
    final end = finishedAt;
    return streak > 1 &&
        (end == null || startedAt.difference(end) > const Duration(hours: 3));
  }

  /// 送ったものを、続けて受け取れていない回か（ほかの処理が終わらず、受け取りに入れない）。
  bool get blocked => failed && streak > 1 && _has('intake-blocked');
  bool _has(String part) => failures.any((f) => f.part == part);

  /// 止まったときの理由（本体が書いた文）。
  String? get haltReason =>
      failures.where((f) => f.part == 'stopped').firstOrNull?.message ??
      (blocked ? '前の処理が終わっていないため、送ったものを受け取れていません。' : null);

  /// 途中で止まったのではなく、できなかった部分（画面の言い方）。知らない部分は「そのほかの処理」にまとめる。
  /// AIが読めなかったメモは、1件ずつ別に知らせるので入れない。
  List<String> get missed => {
    for (final f in failures)
      if (!_halts.contains(f.part) && f.part != 'organize')
        '${_parts[f.part] ?? 'そのほかの処理'}'
            '${(f.count ?? 0) > 1 ? '${f.count}件' : ''}',
  }.toList();
  static const _parts = {
    'intake': '送ったものの受け取り',
    'intake-blocked': '送ったものの受け取り',
    'dedupe': '似た行をまとめること',
    'current-draft': '現在地のAIのまとめ',
    'synthesis': '今週の気づき',
    'ask': 'AIに聞くへの答え',
    'research': '調べてまとめる',
    'git': 'コミット履歴の下書き',
    'history': '経緯',
    'references': '資料の一覧',
    'people': '人ごとの一覧',
    'archive': '古い依頼の片付け',
  };
}

/// 保存したらすぐ受け取る見張り。[checkedAt]は、本体が確かめた時刻。
class RunWatch {
  const RunWatch({
    required this.running,
    required this.checkedAt,
    required this.answers,
  });
  final bool running;
  final DateTime checkedAt;

  /// 受け取った問いに、続けて答えるか。
  final bool answers;
}

class RunStatus {
  const RunStatus({required this.version, this.commit, this.cycle, this.watch});

  /// 本体の版と、更新ツールで入れたときの取得元の変更の名前。
  final String version;
  final String? commit;
  final RunCycle? cycle;
  final RunWatch? watch;

  /// 画面に出す版（「0.1.0（9d83bd1）」）。
  String get label =>
      commit == null ? version : '$version（${commit!.substring(0, 7)}）';

  /// 形が合わなければ[RecordFormatException]。知らない部分の名前は、そのまま残す。
  factory RunStatus.decode(String source) {
    final j = JsonRecord.versioned(source), core = j.record('core');
    final cycle = j.optRecord('cycle'), watch = j.optRecord('watch');
    return RunStatus(
      version: core.str('version', nonBlank: true),
      commit: core.optStr('commit', pattern: RegExp(r'^[a-f0-9]{40,64}$')),
      cycle: cycle == null
          ? null
          : RunCycle(
              failed: cycle.oneOf('status', const ['ok', 'failed']) == 'failed',
              startedAt: cycle.time('started_at'),
              finishedAt: cycle.optTime('finished_at'),
              okAt: cycle.optTime('ok_at'),
              streak: cycle.integer('failed_streak', min: 0),
              failures: [
                for (final f in cycle.records('failures', max: 100))
                  (
                    part: f.str('part', nonEmpty: true),
                    count: f.optInt('count', min: 0),
                    message: f.optStr('message'),
                  ),
              ],
            ),
      watch: watch == null
          ? null
          : RunWatch(
              running: watch.boolean('running'),
              checkedAt: watch.time('checked_at'),
              answers: watch.boolean('answers'),
            ),
    );
  }

  /// Mac miniが最後に反映した時刻。[listed]は、一覧（HOME・REVIEW）を作った時刻で、新しいほうを使う
  /// （この記録を書かない前の版へ戻した本体では、記録が古いまま残る）。途中で止まった回の終わりは数えない。
  DateTime? reflectedAt(DateTime? listed) => [
    ?listed,
    ?cycle?.okAt,
    if (cycle case RunCycle(halted: false, :final finishedAt?)) finishedAt,
  ].fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);

  /// 最後の回の様子が、いまも当てはまるか。[now]（最後に確かめた時刻）までに[within]を超えて新しい回の記録がないときと、
  /// 一覧が、その回のずっと後に作られているとき（記録を書かない版へ戻した本体）は、当てはまらない。
  bool fresh({
    required DateTime? listed,
    required DateTime? now,
    required Duration within,
  }) {
    final last = cycle;
    if (last == null) return false;
    final end = last.finishedAt,
        at = end != null && end.isAfter(last.startedAt) ? end : last.startedAt;
    return (now == null || now.difference(at) <= within) &&
        (listed == null || listed.difference(at) <= within);
  }
}
