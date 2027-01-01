import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'json_record.dart';
import 'models.dart';
import 'parser.dart' show inputIdPattern;

/// 本人が自分の言葉で書くプロジェクトの現在地（本体のproject-current）。
/// 本体の記録はプロジェクトごとに最後の1件が効き、NOWの現在地と項目一覧（`now-items`の`current`）に載る。AIは書かない・書き直さない。

/// 行数・1行の文字数の上限と、書き直しを促す日数（本体と同じ。本体の`intake-features.json`の`project_current`で上書きする）。
const projectCurrentMaxLines = 3;
const projectCurrentLineChars = 100;
const projectCurrentStaleDays = 14;

final projectCurrentIdPattern = RegExp(r'^PCU-[0-9A-HJKMNP-TV-Z]{26}$');

/// 今効いている、本人が書いた現在地。[writtenAt]は本人が書いた日時。
class ProjectCurrent {
  const ProjectCurrent({
    required this.id,
    required this.lines,
    required this.writtenAt,
  });
  final String id;
  final List<String> lines;
  final DateTime writtenAt;

  /// 書いた日（YYYY-MM-DD。本体と同じ1日の区切りで数えた日）。
  String get writtenOn => hubToday(writtenAt);

  /// 項目一覧の`current`。形が合わなければ[RecordFormatException]。
  factory ProjectCurrent.from(JsonRecord j) {
    final lines = j.list('lines', nonEmpty: true);
    j.check('lines', lines.every((l) => l is String && l.trim().isNotEmpty));
    return ProjectCurrent(
      id: j.str('id', pattern: projectCurrentIdPattern),
      lines: lines.cast<String>(),
      writtenAt: j.time('written_at'),
    );
  }
}

/// 本体がメモからまとめさせた現在地の下書き（項目一覧の`current_draft`。AIのまとめ・未確認）。本人の現在地は書き換えない。
/// 本人が現在地を書く・下げると、本体は下書きを出さなくなる。
class CurrentDraft {
  const CurrentDraft({required this.createdAt, required this.lines});

  /// AIがメモを読んだ日時。
  final DateTime createdAt;

  /// 1行ずつの文と、もとのメモの入力ID。
  final List<({String text, List<String> inputIds})> lines;
  List<String> get texts => [for (final l in lines) l.text];

  /// 項目一覧の`current_draft`。形が合わなければ[RecordFormatException]。
  factory CurrentDraft.from(JsonRecord j) => CurrentDraft(
    createdAt: j.time('created_at'),
    lines: [
      for (final l in j.records('lines', nonEmpty: true, max: 10))
        (
          text: l.str('text', nonBlank: true).trim(),
          inputIds: [
            for (final id in l.list('input_ids', max: 20))
              if (id is String && inputIdPattern.hasMatch(id)) id,
          ],
        ),
    ],
  );
}

/// 反映を待っている現在地の依頼。[lines]が空なら下げる依頼。
class PendingProjectCurrent {
  const PendingProjectCurrent({
    required this.requestId,
    required this.lines,
    required this.state,
    this.at,
  });
  final String requestId, state;
  final List<String> lines;

  /// 書いた日時。
  final DateTime? at;
}

/// 本人が書いた文を行に分ける（本体のsplitProjectCurrentと同じ）。改行をそろえ、タブは空白にし、
/// 行頭の箇条書きの印・各行の前後の空白・空の行を除く。
List<String> splitProjectCurrent(String text) => [
  for (final line
      in unicode
          .nfc(text)
          .replaceAll(RegExp(r'\r\n?'), '\n')
          .replaceAll('\t', ' ')
          .split('\n'))
    line.trim().replaceFirst(RegExp(r'^(?:[-*+](?:\s+|$)|・\s*)+'), '').trim(),
].where((l) => l.isNotEmpty).toList();

/// 分けた行が本体の決まり（行数・1行の文字数・使える文字）に合うか。文字数は本体と同じくコードポイントで数える。
bool validProjectCurrentLines(
  List<String> lines, {
  int maxLines = projectCurrentMaxLines,
  int maxChars = projectCurrentLineChars,
}) =>
    lines.length <= maxLines &&
    lines.every(
      (l) =>
          l.isNotEmpty &&
          l.runes.length <= maxChars &&
          l.trim() == l &&
          !RegExp(
            r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
            unicode: true,
          ).hasMatch(l),
    );

/// 書き直しを促すか（本体のprojectCurrentStaleと同じ）。書いた後の記録があり、書いた日から[days]日以上たったとき。
bool projectCurrentStale(
  String writtenOn,
  String today,
  int recordsSince, {
  int days = projectCurrentStaleDays,
}) => recordsSince > 0 && waitingDays(writtenOn, today) >= days;

/// 本体がNOWの現在地に載せる、本人が書いた行（出典のリンクは付かない）。
final projectCurrentRow = RegExp(r'^本人が書いた（\d{4}-\d{2}-\d{2}）: ');
