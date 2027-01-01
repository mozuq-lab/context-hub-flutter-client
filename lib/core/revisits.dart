/// 記録の「また読む日」（本体のrecord-revisits）。本人がメモ・作業要約に、もう一度読みたい日を付ける。
/// その日が来た予約は「確認」のカードに出し、本人が「読んだ」か日を進めるまで残る。
/// 同じ記録の予約は、本人が判断した日時の順で最後の記録が効く（本体のlatestRevisitsと同じ）。
library;

/// ひとことの文字数・並べる件数・読み返し待ちとする日数（本体と同じ。本体の`intake-features.json`の`record_revisits`で上書きする）。
const revisitNoteChars = 80;
const revisitHomeLimit = 5;
const revisitOverdueDays = 7;

final revisitIdPattern = RegExp(r'^RRV-[0-9A-HJKMNP-TV-Z]{26}$');

/// ひとことして送れるか（本体のrevisitNoteSchemaと同じ規則）。
bool validRevisitNote(Object? value, [int max = revisitNoteChars]) =>
    value is String &&
    value.isNotEmpty &&
    value.runes.length <= max &&
    !RegExp(
      r'[\p{Cc}\p{Zl}\p{Zp}\u202A-\u202E\u2066-\u2069]',
      unicode: true,
    ).hasMatch(value) &&
    value.trim() == value;

/// 予約の記録1件。[on]がnullなら予約を外した記録で、[reason]は読んだ（read）か取りやめた（cancelled）。
class RecordRevisit {
  const RecordRevisit({
    required this.id,
    required this.inputId,
    required this.on,
    required this.decidedAt,
    required this.createdAt,
    this.note,
    this.reason,
  });

  final String id, inputId;
  final String? on, note, reason;
  final DateTime decidedAt, createdAt;
}

/// 記録に付いている予約の、読み返す日とひとこと（書き直す画面で、見ていた内容として比べる）。
typedef RevisitMark = ({String on, String? note});

/// 今の予約。付いていなければ（外した記録を含む）null。
RevisitMark? revisitMark(RecordRevisit? revisit) => switch (revisit?.on) {
  null => null,
  final on => (on: on, note: revisit!.note),
};

/// 記録ごとに、本人が最後に判断した記録（外した記録を含む）。入力ID → 記録。
Map<String, RecordRevisit> latestRevisits(Iterable<RecordRevisit> records) {
  final ordered = records.toList()
    ..sort((a, b) {
      final c = a.decidedAt.compareTo(b.decidedAt);
      return c != 0 ? c : a.id.compareTo(b.id);
    });
  return {for (final r in ordered) r.inputId: r};
}

/// 2つの暦日（YYYY-MM-DD）の間の日数。
int revisitDaysBetween(String from, String to) =>
    DateTime.parse('${to}T00:00:00Z')
        .difference(DateTime.parse('${from}T00:00:00Z'))
        .inDays;
