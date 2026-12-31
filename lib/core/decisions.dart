import 'decision_checks.dart' show decisionCheckOutcomeLabels, elapsedLabel;
import 'json_record.dart';
import 'parser.dart' show clip, inputIdPattern, projectIdPattern;

/// 決めたことの一覧（本体の`packages/core/src/decisions.ts`が`90_system/decisions.json`に書く派生物）。
/// 何に決めたかを残した未解決（選択肢から決めた・自分の言葉で書いた）と、答え合わせの日を付けて解決にした未解決を、プロジェクトごとに新しい順に並べる。ふつうに解決に
/// しただけのものは件数と直近の数件だけで、本人が「決めたことに入れる」を選ぶと加わる。似た未解決がまた出てきたら
/// 「前に決めています」と示し、「前の結論のまま」「考え直す」「別の問い」を本人が選ぶ。似ているかの判定は本体が行い、
/// アプリは一覧を読むだけにする。依頼は`item-decision-mark`。

/// 本体が書く一覧の置き場（`intake-features.json`の`item_decisions.path`と同じ）。
const decisionsPath = '90_system/decisions.json';

/// 依頼の操作（本体の`decisionMarkActions`）。後ろの3つは似た未解決への返事で、項目も指定する。
const decisionMarkActions = ['include', 'exclude', 'revisit', 'different', 'keep'];
const decisionReplyActions = ['revisit', 'different', 'keep'];
const decisionMarkActionLabels = {
  'include': '決めたことに入れる',
  'exclude': '決めたことから外す',
  'revisit': '考え直す',
  'different': '別の問い',
  'keep': '前の結論のまま',
};

final resolutionIdPattern = RegExp(r'^RES-[0-9A-HJKMNP-TV-Z]{26}$');
final _itemKey = RegExp(r'^[a-f0-9]{64}$');

/// 決めたこと1件。[chosen]（選んだ案の名前か、自分で書いた文）・[reason]・[passed]（見送った案の名前）は、何に決めたかを残したときだけ持つ。
class Decision {
  const Decision({
    required this.resolution,
    required this.projectId,
    required this.itemKey,
    required this.inputId,
    required this.question,
    required this.decidedOn,
    this.chosen,
    this.reason,
    this.passed = const [],
    this.check,
    this.redecidedOn,
  });

  /// 解決の記録ID（RES-…）。
  final String resolution;
  final String projectId, itemKey, inputId, question, decidedOn;
  final String? chosen, reason;
  final List<String> passed;

  /// 答え合わせ（[state]はwaiting・good・bad）。
  final ({String state, String checkOn, String? note})? check;

  /// 後で決め直したときの、決め直した日。
  final String? redecidedOn;

  static Decision read(JsonRecord r) {
    final check = r.optRecord('check'), redecided = r.optRecord('redecided');
    return Decision(
      resolution: r.str('resolution_id', pattern: resolutionIdPattern),
      projectId: r.str('project_id', pattern: projectIdPattern),
      itemKey: r.str('item_key', pattern: _itemKey),
      inputId: r.str('input_id', pattern: inputIdPattern),
      question: r.str('question'),
      decidedOn: r.date('decided_on'),
      chosen: r.optStr('chosen'),
      reason: r.optStr('reason'),
      passed: [
        if (r.has('passed'))
          for (final (i, label) in r.list('passed').indexed)
            label is String ? label : r.fail('passed[$i]'),
      ],
      check: check == null
          ? null
          : (
              state: check.oneOf('state', const ['waiting', 'good', 'bad']),
              checkOn: check.date('check_on'),
              note: check.optStr('note'),
            ),
      redecidedOn: redecided?.date('on'),
    );
  }

  /// 結論（「「直接渡す」」か「決まった」）。
  String get outcome => chosen == null ? '決まった' : '「$chosen」';

  /// 答え合わせの状態（「答え合わせ: よかった（ひとこと）」）。
  String? get checkText => switch (check) {
    null => null,
    (state: 'waiting', :final checkOn, note: _) => '答え合わせは$checkOn',
    (:final state, checkOn: _, :final note) =>
      '答え合わせ: ${decisionCheckOutcomeLabels[state]}${note == null ? '' : '（$note）'}',
  };
}

/// ふつうに解決にしただけの未解決（「決めたことに入れる」の候補）。
typedef PlainResolved = ({
  String resolution,
  String itemKey,
  String question,
  String decidedOn,
});

/// 1つのプロジェクトの決めたこと。[total]は今の結論、[redecidedTotal]は決め直した前の結論の件数
/// （[decisions]は今の結論を新しい順に並べ、その後ろに決め直した前の結論を並べたもの。本体の上限まで）。
typedef ProjectDecisions = ({
  int total,
  int redecidedTotal,
  List<Decision> decisions,
  int plainTotal,
  List<PlainResolved> plain,
});

/// 前に決めた問いとよく似ている、今の未解決。[revisiting]は本人が「考え直す」とした後。
class DecisionRepeat {
  const DecisionRepeat({
    required this.projectId,
    required this.itemKey,
    required this.revisiting,
    required this.decision,
  });
  final String projectId, itemKey;
  final bool revisiting;
  final Decision decision;

  /// 行に添える文（「前に決めています: 「直接渡す」（2026-09-21・3か月前）」）。本体の`repeatText`にあたる。
  String text(String today) {
    final d = decision,
        what = d.chosen == null
            ? '「${clip(d.question, 60)}」を決めた'
            : '「${d.chosen}」';
    return '${revisiting ? '考え直し中。前の結論' : '前に決めています'}: $what（${d.decidedOn}・${elapsedLabel(d.decidedOn, today)}前）';
  }
}

/// 一覧の全体。[generatedAt]は中身が変わったときだけ進む。
class Decisions {
  const Decisions({
    required this.generatedAt,
    required this.projects,
    required this.repeats,
  });
  final String generatedAt;
  final Map<String, ProjectDecisions> projects;
  final List<DecisionRepeat> repeats;

  /// 一覧を読む。形が違えば[RecordFormatException]（上位の版は呼び出し側が先に区別する）。
  static Decisions read(JsonRecord r) {
    r.requireVersion(1);
    r.time('generated_at');
    return Decisions(
      generatedAt: r.str('generated_at'),
      projects: {
        for (final p in r.records('projects'))
          p.str('project_id', pattern: projectIdPattern): (
            total: p.integer('total', min: 0),
            redecidedTotal: p.integer('redecided_total', min: 0),
            decisions: [
              for (final d in p.records('decisions')) Decision.read(d),
            ],
            plainTotal: p.integer('plain_total', min: 0),
            plain: [
              for (final d in p.records('plain'))
                (
                  resolution: d.str(
                    'resolution_id',
                    pattern: resolutionIdPattern,
                  ),
                  itemKey: d.str('item_key', pattern: _itemKey),
                  question: d.str('question'),
                  decidedOn: d.date('decided_on'),
                ),
            ],
          ),
      },
      repeats: [
        for (final d in r.records('repeats'))
          DecisionRepeat(
            projectId: d.str('project_id', pattern: projectIdPattern),
            itemKey: d.str('item_key', pattern: _itemKey),
            revisiting:
                d.oneOf('state', const ['new', 'revisiting']) == 'revisiting',
            decision: Decision.read(d.record('decision')),
          ),
      ],
    );
  }
}
