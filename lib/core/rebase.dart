/// 書いた内容を、その後に別の端末などで変わった、今の内容に合わせる（送れなくて開き直すとき・前に書いた内容を戻すとき）。
library;

/// 1つの欄。書き直していなければ、今の内容にする。
T rebaseValue<T>(T seen, T next, T now) => next == seen ? now : next;

/// 1行に1つずつ書く欄（別名など）。[seen]を見て書いた[next]の、足した行と消した行だけを、今の行[now]に重ねる。
/// 変わっていなければ、書いたとおり（並べ替えも）にする。
List<String> rebaseLines(
  List<String> seen,
  List<String> next,
  List<String> now,
) {
  if (seen.length == now.length &&
      seen.indexed.every((line) => line.$2 == now[line.$1])) {
    return next;
  }
  final before = seen.toSet(), after = next.toSet(), current = now.toSet();
  return [
    for (final line in now)
      if (after.contains(line) || !before.contains(line)) line,
    for (final line in next)
      if (!before.contains(line) && !current.contains(line)) line,
  ];
}

/// IDのある並び（懸念・節目・数字）。[seen]の並びを見て書いた[next]を、今の並び[now]に合わせる。
///
/// 手を付けていない（[same]）1件は今の内容に替え、今はもうないもの（閉じた・外した）は外す。書き直していた1件がなくなっていたら、
/// 書いた内容を失わないよう、新しい1件として残す。増えていた1件は、後ろに足す。[carry]は、書いた1件を、今の同じ1件（なければnull）の
/// IDにする。
List<T> rebaseRows<T>(
  List<T> seen,
  List<T> next,
  List<T> now, {
  required String? Function(T row) idOf,
  required bool Function(T next, T seen) same,
  required T Function(T next, T? now) carry,
}) {
  T? among(List<T> list, T row) {
    final id = idOf(row);
    return id == null ? null : list.where((r) => idOf(r) == id).firstOrNull;
  }

  final result = <T>[];
  for (final row in next) {
    final before = among(seen, row), latest = among(now, row);
    if (before != null && same(row, before)) {
      if (latest != null) result.add(latest);
    } else {
      result.add(carry(row, latest));
    }
  }
  return [
    ...result,
    for (final row in now)
      if (among(seen, row) == null && among(next, row) == null) row,
  ];
}
