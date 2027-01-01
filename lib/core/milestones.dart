import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'models.dart';
import 'rebase.dart';

/// プロジェクトの節目（本体のproject-milestones）。本人がプロジェクトの途中に置く区切りで、順に越えていく。
/// 越えていない最初の節目が今の節目。AIは節目を作らず、越えたことにもしない。

/// 1つのプロジェクトに置ける節目の数・名前・越えたときのひとことの文字数の上限（本体と同じ。本体の`intake-features.json`の`project_milestones`で上書きする）。
const milestonesMax = 6;
const milestoneTitleChars = 40;
const milestoneNoteChars = 80;

final milestoneIdPattern = RegExp(r'^MS-[0-9A-HJKMNP-TV-Z]{26}$');
final milestonesRecordIdPattern = RegExp(r'^PMS-[0-9A-HJKMNP-TV-Z]{26}$');
final itemMilestoneIdPattern = RegExp(r'^IMS-[0-9A-HJKMNP-TV-Z]{26}$');

/// 本体のlineTextと同じ1行の文字の規則（制御文字・改行・書字方向の制御を使わず、前後に空白を付けない）。
bool _lineText(Object? value, int max) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= max &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value) &&
    value.trim() == value;

/// 節目の名前として送れるか。
bool validMilestoneTitle(Object? value, [int max = milestoneTitleChars]) =>
    _lineText(value, max);

/// 越えたときのひとことして送れるか。
bool validMilestoneNote(Object? value, [int max = milestoneNoteChars]) =>
    _lineText(value, max);

/// 入力した名前・ひとことを送る形に整える（前後の空白を除き、NFCにする）。
String normalizeMilestoneText(String value) => unicode.nfc(value.trim());

/// 名前の重なりの比べ方（本体のtitleKeyと同じ。NFKC・前後の空白・小文字）。
String milestoneTitleKey(String title) =>
    unicode.nfkc(title).trim().toLowerCase();

/// 1つの節目。[target]は目標日、[passedOn]は本人が越えたと報告した日、[note]は越えたときのひとこと（いずれもYYYY-MM-DD・任意）。
class Milestone {
  const Milestone({
    required this.id,
    required this.title,
    this.target,
    this.passedOn,
    this.note,
  });

  /// 節目のID。新しく足す節目（まだ本体が記録していない）ではnull。
  final String? id;
  final String title;
  final String? target, passedOn, note;

  bool get passed => passedOn != null;

  /// 依頼で送る形（本体のproject-milestonesの`milestones`の1件）。
  Map<String, dynamic> toRequest() => {
    'id': ?id,
    'title': title,
    'target': target,
    'passed_on': passedOn,
    'note': note,
  };

  Milestone copyWith({
    String? title,
    String? Function()? target,
    String? Function()? passedOn,
    String? Function()? note,
  }) => Milestone(
    id: id,
    title: title ?? this.title,
    target: target == null ? this.target : target(),
    passedOn: passedOn == null ? this.passedOn : passedOn(),
    note: note == null ? this.note : note(),
  );

  @override
  bool operator ==(Object other) =>
      other is Milestone &&
      other.id == id &&
      other.title == title &&
      other.target == target &&
      other.passedOn == passedOn &&
      other.note == note;

  @override
  int get hashCode => Object.hash(id, title, target, passedOn, note);

  /// 記録の1件。形が合わなければnull。
  static Milestone? tryParse(Object? raw) {
    // 本体の記録の形（milestoneSchema）と同じ。目標日・越えた日・ひとことは、ないときは欄ごと書かない。
    if (raw is! Map ||
        raw.keys.any(
          (k) =>
              !const ['id', 'title', 'target', 'passed_on', 'note'].contains(k),
        ) ||
        raw['id'] is! String ||
        !milestoneIdPattern.hasMatch(raw['id']) ||
        !validMilestoneTitle(raw['title']) ||
        (raw.containsKey('target') && !validScheduleDate(raw['target'])) ||
        (raw.containsKey('passed_on') &&
            !validScheduleDate(raw['passed_on'])) ||
        (raw.containsKey('note') &&
            (!validMilestoneNote(raw['note']) ||
                !raw.containsKey('passed_on')))) {
      return null;
    }
    return Milestone(
      id: raw['id'] as String,
      title: raw['title'] as String,
      target: raw['target'] as String?,
      passedOn: raw['passed_on'] as String?,
      note: raw['note'] as String?,
    );
  }
}

/// プロジェクトに今効いている節目の並び（本体の`90_system/project-milestones/PMS-*.json`の最後の記録）。
class ProjectMilestones {
  const ProjectMilestones({
    required this.recordId,
    required this.projectId,
    required this.milestones,
    required this.changedAt,
  });

  /// 記録のID。並びを変える依頼は、このIDを確かめた並び（`base`）として送る。
  final String recordId;
  final String projectId;
  final List<Milestone> milestones;
  final DateTime changedAt;

  /// 今の節目（越えていない最初の節目）。すべて越えたか節目がなければnull。
  Milestone? get current => milestones.where((m) => !m.passed).firstOrNull;
}

/// [seen]の並びを見て書いた[next]を、その後に別の端末などで変わった今の並び[now]に合わせる（[rebaseRows]）。
List<Milestone> rebaseMilestones(
  List<Milestone> seen,
  List<Milestone> next,
  List<Milestone> now,
) => rebaseRows(
  seen,
  next,
  now,
  idOf: (m) => m.id,
  same: (a, b) => a == b,
  merge: (m, before, latest) {
    // 越えた日とひとことは、合わせて1つの報告として扱う（ひとことだけを残せない）。
    final (passedOn, note) = rebaseValue(
      (before.passedOn, before.note),
      (m.passedOn, m.note),
      (latest.passedOn, latest.note),
    );
    return Milestone(
      id: m.id,
      title: rebaseValue(before.title, m.title, latest.title),
      target: rebaseValue(before.target, m.target, latest.target),
      passedOn: passedOn,
      note: note,
    );
  },
  fresh: (m) => Milestone(
    id: null,
    title: m.title,
    target: m.target,
    passedOn: m.passedOn,
    note: m.note,
  ),
);

/// 今の節目までの残り（本体のmilestoneSummaryと同じ）。
class MilestoneSummary {
  const MilestoneSummary({
    required this.total,
    required this.passed,
    required this.position,
    required this.current,
    required this.remaining,
    required this.daysLeft,
    required this.ready,
  });

  final int total, passed;

  /// 今の節目の番号（並びの位置。1から）。すべて越えていればtotal+1。
  final int position;
  final Milestone? current;

  /// 今の節目に入れた、片付いていない項目の数。
  final int remaining;

  /// 今の節目の目標日までの日数（過ぎていれば負）。目標日がなければnull。
  final int? daysLeft;

  /// 今の節目に入れた項目がすべて片付いた（越えたかは本人が報告する）。
  final bool ready;

  /// 「節目 2/4: β版を配る・残り3件・目標日まであと9日」（本体のmilestoneSummaryLabelと同じ）。
  String get label {
    final c = current;
    if (c == null) return '節目 $total/$total: すべて越えました';
    final d = daysLeft;
    final due = d == null
        ? ''
        : d > 0
        ? '・目標日まであと$d日'
        : d == 0
        ? '・目標日は今日'
        : '・目標日を${-d}日過ぎています';
    return '節目 $position/$total: ${c.title}・${ready ? '項目はすべて片付きました（越えたら報告してください）' : '残り$remaining件'}$due';
  }
}

/// 節目のまとめ。[items]はそのプロジェクトの項目一覧、[today]はYYYY-MM-DD。節目がなければnull。
MilestoneSummary? milestoneSummary(
  List<Milestone> milestones,
  Iterable<NowItemRef> items,
  String today,
) {
  if (milestones.isEmpty) return null;
  final current = milestones.where((m) => !m.passed).firstOrNull;
  // 誤りとして外した項目は数えない（片付けた項目は、片付いたものとして数える）。
  final assigned = current == null
      ? const <NowItemRef>[]
      : [
          for (final i in items)
            if (i.milestoneId == current.id && i.exclusionReason == null) i,
        ];
  final remaining = assigned.where((i) => !i.resolved).length;
  final target = current?.target;
  return MilestoneSummary(
    total: milestones.length,
    passed: milestones.where((m) => m.passed).length,
    position: current == null
        ? milestones.length + 1
        : milestones.indexOf(current) + 1,
    current: current,
    remaining: remaining,
    daysLeft: target == null
        ? null
        : DateTime.parse('${target}T00:00:00Z')
              .difference(DateTime.parse('${today}T00:00:00Z'))
              .inDays,
    ready: assigned.isNotEmpty && remaining == 0,
  );
}
