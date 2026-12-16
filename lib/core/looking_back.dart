/// 前の今ごろ（本体のlooking-back.ts）。今日からちょうど1か月前・3か月前・半年前・1年前の日に書いたメモ・作業要約を、
/// 各日[lookingBackPerDay]件まで出す。日の数え方は「日付から振り返る」と同じで、モデルは使わず、読んだ印も付けない。
library;

/// 何か月前の日を出すか（本体のLOOKING_BACK_OFFSETS。本体の`intake-features.json`の`looking_back`で上書きする）。
const lookingBackMonths = [1, 3, 6, 12];

/// 1日に出す記録の数（本体のLOOKING_BACK_PER_DAY）。
const lookingBackPerDay = 2;

/// 何か月前かの言い方（本体のLOOKING_BACK_OFFSETSのlabel）。
String lookingBackLabel(int months) => switch (months) {
  6 => '半年前',
  12 => '1年前',
  _ when months % 12 == 0 => '${months ~/ 12}年前',
  _ => '$monthsか月前',
};

String _pad(int n, [int width = 2]) => '$n'.padLeft(width, '0');
int _lastDay(int year, int month) => DateTime.utc(year, month + 1, 0).day;

/// [today]（YYYY-MM-DD）の[months]か月前に当たる日（古い順。本体のlookingBackDatesと同じ）。ふだんは同じ日にちの1日だけ。
/// その月にない日にち（3月29〜31日の1か月前など）は出さず、[today]が月の最終日なら、その月の残りの日をまとめて出す。
List<String> lookingBackDates(String today, int months) {
  final [y, m, d] = today.split('-').map(int.parse).toList();
  final index = y * 12 + (m - 1) - months,
      year = (index / 12).floor(),
      month = index - year * 12 + 1,
      last = _lastDay(year, month);
  if (d > last) return const [];
  final until = d == _lastDay(y, m) ? last : d;
  return [
    for (var day = d; day <= until; day++)
      '${_pad(year, 4)}-${_pad(month)}-${_pad(day)}',
  ];
}
