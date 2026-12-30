/// 項目の「…」の操作のまとまり。一覧はこの順に並べる。
enum ItemOpGroup {
  progress('進める'),
  time('いつ'),
  people('だれと'),
  clues('手がかり'),
  tidy('片付ける・移す');

  const ItemOpGroup(this.label);
  final String label;
}

/// 項目の「…」に出す操作。まとまりの中では、この順に並べる。
/// [id]は、画面の鍵と、端末に残す使った操作の記録で使う名前（変えると、端末に残した記録と固定が外れる）。
/// [title]は、固定する操作を選ぶときの名前（一覧の行の文言は、今の印に合わせて変わる）。
/// まとまりを必ず持つので、新しい操作が一覧から漏れることはない。
enum ItemOp {
  progressStart('progress-start', '取りかかる', ItemOpGroup.progress),
  progressNote('progress-note', 'どこまで進んだか書く', ItemOpGroup.progress),
  progressStop('progress-stop', '取りかかり中をやめる', ItemOpGroup.progress),
  steps('steps', '手順', ItemOpGroup.progress),
  stepsBack('steps-back', '手順を1つ戻す', ItemOpGroup.progress),
  blocks('blocks', '先に済ませること', ItemOpGroup.progress),

  schedule('schedule', '期日', ItemOpGroup.time),
  roundSkip('round-skip', '今回を見送る', ItemOpGroup.time),
  roundKeep('round-keep', '繰り返しをそのままにする', ItemOpGroup.time),
  calendar('calendar', 'カレンダーに入れる', ItemOpGroup.time),
  someday('someday', 'いつかやる', ItemOpGroup.time),

  wait('wait', '返事待ち', ItemOpGroup.people),
  unwait('unwait', '返事待ちを外す', ItemOpGroup.people),
  agenda('agenda', '次に話すこと', ItemOpGroup.people),
  agendaDone('agenda-done', '話した', ItemOpGroup.people),
  promise('promise', '頼まれたこと', ItemOpGroup.people),
  promiseClear('promise-clear', '頼まれたことから外す', ItemOpGroup.people),
  answer('answer', 'AIからの質問に答える', ItemOpGroup.people),
  delegate('delegate', 'AIに任せる', ItemOpGroup.people),
  delegateClear('delegate-clear', 'AIに任せるのをやめる', ItemOpGroup.people),

  note('note', '項目についてのメモ', ItemOpGroup.clues),
  effort('effort', '手間の目安', ItemOpGroup.clues),
  contexts('contexts', '場所・道具の札', ItemOpGroup.clues),
  references('references', '資料', ItemOpGroup.clues),
  milestone('milestone-item', '節目', ItemOpGroup.clues),
  milestoneClear('milestone-item-clear', '節目から外す', ItemOpGroup.clues),
  options('options', '選択肢', ItemOpGroup.clues),
  optionsClear('options-clear', '選択肢を外す', ItemOpGroup.clues),

  take('take-action', 'やることにする', ItemOpGroup.tidy),
  move('move', 'ほかのプロジェクトへ移す', ItemOpGroup.tidy),
  newProject('new-project', '新しいプロジェクトにする', ItemOpGroup.tidy),
  stopRepeating('stop-repeating', '繰り返しをやめる', ItemOpGroup.tidy),
  exclude('exclude', 'もうやらない', ItemOpGroup.tidy);

  const ItemOp(this.id, this.title, this.group);
  final String id, title;
  final ItemOpGroup group;

  static ItemOp? byId(Object? id) =>
      values.where((op) => op.id == id).firstOrNull;
}

/// 項目の「…」の先頭に並べる「よく使う操作」の元（この端末だけ）。中身は操作の名前と日付だけで、項目の文は持たない。
class ItemOpHabits {
  const ItemOpHabits({
    this.used = const [],
    this.pinned = const [],
    this.order = const [],
    this.orderedOn,
    this.keepOpen = false,
  });

  /// 使った操作（新しい順に[maxUsed]件まで）。
  final List<ItemOp> used;

  /// 本人が固定した操作（先頭に、選んだ順で並べる）。
  final List<ItemOp> pinned;

  /// 使った回数で決めた並び。使うたびに場所が変わらないよう、[orderedOn]の日の間は変えない。
  final List<ItemOp> order;
  final String? orderedOn;

  /// 操作を終えても一覧を閉じず、続けて選べるようにするか。
  final bool keepOpen;

  static const maxUsed = 60, maxFrequent = 4;

  /// よく使う操作。固定したものを先に、残りを回数の順で、[available]にあるものから[maxFrequent]件まで。
  List<ItemOp> frequent(Set<ItemOp> available) => <ItemOp>{
    ...pinned,
    ...order,
  }.where(available.contains).take(maxFrequent).toList();

  /// [today]の並び。日が変わっていれば、残っている使用の記録から決め直す（多い順、同じ回数なら最近使った順）。
  ItemOpHabits on(String today) {
    if (orderedOn == today) return this;
    final counts = <ItemOp, int>{};
    for (final op in used) {
      counts[op] = (counts[op] ?? 0) + 1;
    }
    // 挿入順は最近使った順。回数の多い順に並べ、同じ回数ではその順を保つ。
    final ops = counts.keys.toList(),
        recency = {for (final (i, op) in ops.indexed) op: i};
    ops.sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : recency[a]!.compareTo(recency[b]!);
    });
    return _copy(order: ops, orderedOn: today);
  }

  ItemOpHabits use(ItemOp op, String today) =>
      on(today)._copy(used: [op, ...used].take(maxUsed).toList());

  /// 固定する・外す。[maxFrequent]件を超えては固定しない。
  ItemOpHabits pin(ItemOp op, bool value) => value
      ? pinned.contains(op) || pinned.length >= maxFrequent
            ? this
            : _copy(pinned: [...pinned, op])
      : _copy(
          pinned: [
            for (final p in pinned)
              if (p != op) p,
          ],
        );

  ItemOpHabits keepingOpen(bool value) => _copy(keepOpen: value);

  ItemOpHabits _copy({
    List<ItemOp>? used,
    List<ItemOp>? pinned,
    List<ItemOp>? order,
    String? orderedOn,
    bool? keepOpen,
  }) => ItemOpHabits(
    used: used ?? this.used,
    pinned: pinned ?? this.pinned,
    order: order ?? this.order,
    orderedOn: orderedOn ?? this.orderedOn,
    keepOpen: keepOpen ?? this.keepOpen,
  );

  Map<String, dynamic> toJson() => {
    'version': 1,
    'used': [for (final op in used) op.id],
    'pinned': [for (final op in pinned) op.id],
    'order': [for (final op in order) op.id],
    if (orderedOn != null) 'ordered_on': orderedOn,
    'keep_open': keepOpen,
  };

  static final _day = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// 知らない名前（別の版で増えた・なくなった操作）は読み飛ばす。形が違えば空として扱う。
  static ItemOpHabits fromJson(Object? value) {
    if (value is! Map || value['version'] != 1) return const ItemOpHabits();
    List<ItemOp> ops(String key, int max, {bool unique = true}) {
      final list = [
        if (value[key] case final List<dynamic> ids)
          for (final id in ids) ?ItemOp.byId(id),
      ];
      return (unique ? list.toSet() : list).take(max).toList();
    }

    final day = value['ordered_on'];
    return ItemOpHabits(
      used: ops('used', maxUsed, unique: false),
      pinned: ops('pinned', maxFrequent),
      order: ops('order', ItemOp.values.length),
      orderedOn: day is String && _day.hasMatch(day) ? day : null,
      keepOpen: value['keep_open'] == true,
    );
  }
}
