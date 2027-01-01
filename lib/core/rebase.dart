/// 書いた内容を、その後に別の端末などで変わった、今の内容に合わせる（送れなくて開き直すとき・前に書いた内容を戻すとき）。
library;

/// 書き直した内容[next]と、書いたときに見ていたもの[seen]（書き直す項目・目標など。新しく書いたものではnull）。
typedef Edit<S, T> = ({S seen, T next});

/// 1行に1つずつ書く内容（手順・札の一覧など）の、書き直した行と、見ていた行。
typedef LinesEdit = Edit<List<String>, List<String>>;

/// 1つの欄。書き直していなければ、今の内容にする。
T rebaseValue<T>(T seen, T next, T now) => next == seen ? now : next;

/// いくつかの欄をまとめて書く内容（印・目標など）。[merge]で、書き直した欄だけを、今の内容[now]に重ねる。
/// 書いたときか今のどちらかに内容がなければ（新しく付ける・その後に外された）、書いたとおりにする。
T rebaseFields<T extends Object>(
  T? seen,
  T next,
  T? now,
  T Function(T seen, T next, T now) merge,
) => seen == null || now == null ? next : merge(seen, next, now);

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
/// 手を付けていない（[same]）1件は今の内容に替え、今はもうないもの（閉じた・外した）は外す。書き直した1件は、[merge]で、書き直した欄だけを
/// 今の内容に重ねる。書き直していた1件がなくなっていたら、書いた内容を失わないよう、[fresh]で新しい1件（IDなし）として残す。
///
/// 手元で並べ替えていたら、手元の並びのまま、増えていた1件を後ろに足す。並べ替えていなければ、今の並びに、手元で足した1件を、書いたときの
/// 前の1件の後ろへ差し込む（終わりに足したものは、終わりに）。
List<T> rebaseRows<T extends Object>(
  List<T> seen,
  List<T> next,
  List<T> now, {
  required String? Function(T row) idOf,
  required bool Function(T next, T seen) same,
  required T Function(T next, T seen, T now) merge,
  required T Function(T next) fresh,
}) {
  T? among(List<T> list, T row) {
    final id = idOf(row);
    return id == null ? null : list.where((r) => idOf(r) == id).firstOrNull;
  }

  bool grown(T row) =>
      idOf(row) != null && among(seen, row) == null && among(next, row) == null;
  List<String?> shared(List<T> list, List<T> other) => [
    for (final row in list)
      if (among(other, row) != null) idOf(row),
  ];

  // 書いた行ごとの、合わせた後の行（手を付けていないまま、なくなっていた行はnull）。
  final rows = [
    for (final row in next)
      switch ((among(seen, row), among(now, row))) {
        (final before?, final latest) when same(row, before) => latest,
        (final before?, final latest?) => merge(row, before, latest),
        (_, null) => fresh(row),
        _ => row,
      },
  ];
  final order = shared(next, seen);
  if (shared(seen, next).indexed.any((id) => id.$2 != order[id.$1])) {
    return [...rows.nonNulls, ...now.where(grown)];
  }
  final result = [
    for (final row in now)
      if (among(seen, row) == null || among(next, row) != null) row,
  ];
  int place(T row) => among(result, row) == null
      ? -1
      : result.indexWhere((r) => idOf(r) == idOf(row));
  var at = 0;
  for (final (i, row) in next.indexed) {
    final here = place(row);
    if (here >= 0) {
      result[here] = rows[i]!;
      at = here + 1;
    } else if (rows[i] case final kept?) {
      if (!next.skip(i + 1).any((r) => place(r) >= 0)) {
        at = result.lastIndexWhere((r) => !grown(r)) + 1;
      }
      result.insert(at++, kept);
    }
  }
  return result;
}
