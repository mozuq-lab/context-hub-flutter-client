import 'dart:convert';
import 'dart:math' show max, min;

import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'parser.dart' show clip;
import 'preferences.dart';
import 'repository.dart';

/// 続けて持ち越した日数がこれ以上になったら、大きすぎるかもしれないと添える。
const todayCarryNudge = 3;

/// 本人が今日やると選んだ、次の一手・未解決の1件。端末に、Vaultごとに保存する。好みを端末間でそろえているときは、
/// ほかの端末とも同じものにする（[TodayFocus.shared]）。
///
/// 項目はプロジェクトIDとNOWの項目キーで指す。本文は、NOWから項目が見つからなくなったときに
/// 何を選んでいたかを示すためだけに短く残す。
class TodayPick {
  const TodayPick(
    this.projectId,
    this.itemKey,
    this.text, {
    this.carried = 0,
    this.due,
    this.request,
    this.input,
    this.past = const [],
  });
  final String projectId, itemKey, text;

  /// 自分で足したやることの、足した記録のID。文を編集すると[itemKey]は変わるが、これは変わらない。AIが拾った行（1つのメモから
  /// 何行も出る）・前の版の記録ではnull。
  final String? input;

  /// この選択の、前の項目キー（新しい順）。文の編集・引き取り・移動で行が替わるたびに足す。ほかの端末が前のキーのまま送ってきても、
  /// 同じものだと分かり、[input]を引き継いでいまの行に当てられるようにする（[TodayFocus.shared]）。
  final List<String> past;
  static const _maxPast = 4;

  /// 「今日」の画面で足したばかりで、まだ一覧に載っていないときの、足した依頼のID。載ったら、その項目の選択に置き換える
  /// （[TodayFocus.settle]）。それまで[itemKey]は依頼から作った仮のもので、どの項目にも当たらない。
  final String? request;

  /// 選んだときの期日（YYYY-MM-DD）。定例は回を片付けると期日が次の回へ進むので、選んだ後に回を片付けたかを見分けるのに使う
  /// （選ぶ前に同じ日の回を片付けていた定例を、選んだ直後に片付いたものと見なさないため）。期日のない項目・前の版の記録ではnull。
  final String? due;

  /// 前の日から持ち越した日数（日付が変わって開くたびに1つ増える）。今日選んだばかりなら0。
  final int carried;

  static final _key = RegExp(r'^[a-f0-9]{64}$');
  static const _maxText = todayTextMax;

  /// 端末だけの欄を補った選択。
  TodayPick _known({String? request, String? input}) => TodayPick(
    projectId,
    itemKey,
    text,
    carried: carried,
    due: due,
    request: request ?? this.request,
    input: input ?? this.input,
    past: past,
  );

  TodayPick carry() => _carried(carried + 1);
  TodayPick _carried(int days) => _copy(days, due);
  TodayPick _copy(int carried, String? due) => TodayPick(
    projectId,
    itemKey,
    text,
    carried: carried,
    due: due,
    request: request,
    input: input,
    past: past,
  );

  /// [old]の行が、この選択の行に替わったことを覚える。
  TodayPick _after(TodayPick old) => TodayPick(
    projectId,
    itemKey,
    text,
    carried: carried,
    due: due,
    request: request,
    input: input,
    past: [
      for (final key in {old.itemKey, ...old.past})
        if (key != itemKey) key,
    ].take(_maxPast).toList(),
  );

  Map<String, Object?> toJson() => {
    'p': projectId,
    'k': itemKey,
    't': text,
    if (carried > 0) 'n': carried,
    if (due != null) 'd': due,
    if (request != null) 'r': request,
    if (input != null) 'i': input,
    if (past.isNotEmpty) 'o': past,
  };

  /// 読めない値はnull（その1件だけを捨てる）。
  static TodayPick? fromJson(Object? value) {
    if (value is! Map) return null;
    final p = value['p'], k = value['k'], t = value['t'], n = value['n'];
    final d = value['d'], r = value['r'], i = value['i'], o = value['o'];
    if (p is! String || p.isEmpty || p.length > 200) return null;
    if (k is! String || !_key.hasMatch(k)) return null;
    if (t is! String) return null;
    if (n != null && (n is! int || n < 0)) return null;
    return TodayPick(
      p,
      k,
      clip(t, _maxText),
      carried: n is int ? (n > 365 ? 365 : n) : 0,
      due: d is String && scheduleDatePattern.hasMatch(d) ? d : null,
      request: r is String && r.isNotEmpty && r.length <= 100 ? r : null,
      input: i is String && i.isNotEmpty && i.length <= 100 ? i : null,
      past: [
        if (o is List)
          for (final key in o.take(_maxPast))
            if (key is String && _key.hasMatch(key)) key,
      ],
    );
  }

  /// 「今日」の画面で足したばかりの文[text]（足した依頼が[request]）を、今日選ぶときの記録。
  factory TodayPick.added(String request, String text) => TodayPick(
    unassignedScope,
    digest(request),
    clip(text.trim(), _maxText),
    request: request,
  );

  /// 置き場[scope]（プロジェクトのIDか[unassignedScope]）の[item]を今日選ぶときの記録。
  factory TodayPick.of(String scope, NowItemRef item) => TodayPick(
    scope,
    item.key,
    clip(item.text.trim(), _maxText),
    due: item.due,
    input: item.action ? item.inputId : null,
  );

  /// ほかの端末とそろえる形。端末だけの欄（[request]・[input]・[past]）は送らず、受け取った端末が引き直す（[settledPick]）。
  SharedTodayPick get shared =>
      (scope: projectId, key: itemKey, text: text, due: due, carried: carried);

  /// プロジェクト未定の行か。
  bool get unassigned => projectId == unassignedScope;
}

/// 「今日やること」の状態。[date]は選んだ日（期日と同じく、1日の区切りで数えた日）。
///
/// 日付が変わると、選んでいた項目のうち片付いていないものを[carry]（持ち越しの確認）へ回し、
/// 本人が「今日もやる・外す」を選ぶまで残す。1日を締めたときに「明日も」と残したもの（[keep]）は、もう決めてあるので確認せず、
/// 次の日もそのまま今日やることに残す。
class TodayFocus {
  const TodayFocus({
    this.date,
    this.picks = const [],
    this.carry = const [],
    this.keep = const {},
    this.from,
    this.at,
    this.elsewhere = false,
    this.inferKeep = false,
  });
  final String? date;

  /// 本人が最後に決めた（選んだ・外した・「明日も」と残した）日時。日付が変わって残りになっても、そのまま。ほかの端末で決めたものは、
  /// その版の日時。前の版のアプリが残した記録ではnull。
  final DateTime? at;

  /// 前の日から残ったものを、選んでいた日。何日か開かなかった後は、昨日とは限らない。
  final String? from;
  final List<TodayPick> picks, carry;

  /// 1日を締めたときに「明日も」と残した項目のキー（[picks]にあるものだけ）。
  final Set<String> keep;

  /// ほかの端末で決めた選択を受け取ったままで、この端末ではまだ何も変えていないか（日付が変わって残りになっただけなら、そのまま）。
  final bool elsewhere;

  /// 「明日も」を送れない旧形式（today）だけ、同じ日の締めから推定する。
  final bool inferKeep;

  bool get isEmpty => picks.isEmpty && carry.isEmpty;
  bool picked(String itemKey) => picks.any((p) => p.itemKey == itemKey);

  /// 選んだ[pick]を片付けたかを見るときの、選んだ日。0時すぎに暦の日付で選んだ後で、1日の区切りがその時刻より遅くなったとき（区切りの違う
  /// 端末で選んだときも）は、[date]がいまの数え方より1日先になるので、いまの数え方の日にする。
  /// 前の日から残したもの（[TodayPick.carried]）は、[date]のままにする。日付が変わったときに、いまの数え方の日になっているため
  /// （0時に残りへ回った後で、その夜のうちに区切りを遅くしたときだけは、1日先のままになる）。
  String? sinceOf(TodayPick pick) {
    final at = this.at;
    return at != null && pick.carried == 0 && calendarDay(at) == date
        ? hubToday(at)
        : date;
  }

  /// 本人が最後に決めた日時（[at]）。前の版のアプリの記録では、選んだ日のはじめ（1日の区切りの時刻）と見る（前の日の残りしかなければ、続けて残っている日数
  /// からさかのぼる）。何もなければnull。
  DateTime? get chosenAt {
    final date = this.date;
    if (date == null || isEmpty) return null;
    if (at != null) return at;
    final day = picks.isNotEmpty
        ? date
        : addScheduleDays(
            from ?? addScheduleDays(date, -1),
            1 - carry.map((p) => max(p.carried, 1)).reduce(min),
          );
    final begins = dayBegins(day);
    // 前の版は0時に日付を変えたので、0時すぎに選んだものでは、区切りの時刻がまだ来ていないことがある。先の日時にしない。
    return begins.isAfter(DateTime.now())
        ? DateTime.parse('${day}T00:00:00+09:00')
        : begins;
  }

  /// 選んでいる項目と、持ち越しの確認に残る項目のキー。「次の一手」では、どちらも本人が選んだものとして並べる
  /// （AIが拾った行が、日付が変わっただけで候補へ戻らないように）。
  Set<String> get keys => {
    for (final p in [...picks, ...carry]) p.itemKey,
  };
  bool carried(String itemKey) => carry.any((p) => p.itemKey == itemKey);

  /// ほかの端末で決めた選択[value]（決めた日時は[at]）。[local]は、この端末の今までの選択（端末だけの欄を引き継ぐ。ほかの端末が、文を
  /// 編集する前の行や、移す前の行を選んだままでも、同じものだと分かる）。
  factory TodayFocus.shared(
    SharedToday value,
    TodayFocus local, {
    DateTime? at,
    Set<String>? keep,
  }) {
    final own = [...local.picks, ...local.carry],
        mine = {
          for (final p in own)
            for (final key in p.past) key: p,
          for (final p in own) p.itemKey: p,
        };
    TodayPick pick(SharedTodayPick p) {
      final known = mine[p.key];
      return TodayPick(
        p.scope,
        p.key,
        p.text,
        carried: p.carried,
        due: p.due,
        request: known?.request,
        input: known?.input,
        past: [
          for (final key in known?.past ?? const <String>[])
            if (key != p.key) key,
        ],
      );
    }

    List<TodayPick> list(List<SharedTodayPick> picks) => [
      for (final p in picks) pick(p),
    ];
    return TodayFocus(
      date: value.date,
      from: local.date == value.date ? local.from : null,
      at: at,
      picks: list(value.picks),
      carry: list(value.carry),
      keep: keep ?? const {},
      inferKeep: keep == null,
      elsewhere: true,
    );
  }

  /// 選んでいるものを、どれも「明日も」と残したことにする。
  TodayFocus keepAll() =>
      _with(keep: {for (final p in picks) p.itemKey}, elsewhere: elsewhere);

  /// 本人が[at]に決めたものとする。
  TodayFocus decided(DateTime at) => _with(at: at, elsewhere: elsewhere);

  /// ほかの端末とそろえる形。
  SharedToday get shared => (
    date: date ?? hubToday(),
    picks: [for (final p in picks) p.shared],
    carry: [for (final p in carry) p.shared],
  );

  /// ほかの端末から見て、[other]と同じ選択か。
  bool sameChoice(TodayFocus other) =>
      jsonEncode(encodeToday(shared)) == jsonEncode(encodeToday(other.shared));

  /// 今日やることそのもの（前の日の残りは除く）が、[other]と同じか。
  bool samePicks(TodayFocus other) =>
      picks.length == other.picks.length &&
      picks.indexed.every((e) => other.picks[e.$1].itemKey == e.$2.itemKey);

  /// 選んでいたものの行の名前（項目キー）が変わったもの（文の編集・引き取り・移動）が、[next]にあるか。「今日」で足したばかりの
  /// ものが一覧に載ったのは除く（どの端末でも、足した依頼から引き直せる）。
  bool renamedIn(TodayFocus next) {
    final known = {
      for (final p in [...picks, ...carry]) p.itemKey,
    };
    return [
      ...next.picks,
      ...next.carry,
    ].any((p) => !known.contains(p.itemKey) && p.past.any(known.contains));
  }

  Map<String, Object?> toJson() => {
    if (date != null) 'date': date,
    'picks': [for (final p in picks) p.toJson()],
    if (carry.isNotEmpty) 'carry': [for (final p in carry) p.toJson()],
    if (keep.isNotEmpty) 'keep': [...keep],
    'from': ?from,
    'at': ?at?.toIso8601String(),
    if (elsewhere) 'elsewhere': true,
    if (elsewhere && !inferKeep) 'explicitKeep': true,
  };

  /// 読めない値は空として扱う。同じ項目は1回だけ残す。
  static TodayFocus fromJson(Object? value) {
    if (value is! Map) return const TodayFocus();
    String? day(Object? v) =>
        v is String && scheduleDatePattern.hasMatch(v) ? v : null;
    final seen = <String>{};
    List<TodayPick> list(Object? raw) {
      final out = <TodayPick>[];
      if (raw is! List) return out;
      for (final v in raw) {
        final p = TodayPick.fromJson(v);
        if (p != null && seen.add(p.itemKey)) out.add(p);
      }
      return out;
    }

    final picks = list(value['picks']),
        carry = list(value['carry']),
        keep = value['keep'];
    return TodayFocus(
      date: day(value['date']),
      from: day(value['from']),
      at: DateTime.tryParse('${value['at']}')?.toUtc(),
      picks: picks,
      carry: carry,
      keep: {
        for (final p in picks)
          if (keep is List && keep.contains(p.itemKey)) p.itemKey,
      },
      elsewhere: value['elsewhere'] == true,
      inferKeep: value['elsewhere'] == true && value['explicitKeep'] != true,
    );
  }

  /// [today]になっていたら、前の日に選んだもののうち[open]（まだ片付いていない）を持ち越しの確認へ回す。
  /// 締めたときに「明日も」と残したものは、確認へ回さず今日やることに残す。
  /// 片付いたものは消す。同じ日なら何もしない。まだ決めていない持ち越しも、続けた日数を1つ増やして残す。
  /// 「明日も」は翌日だけ有効。何日か開かなければ、ほかの残りと同様に確認する。
  ///
  /// 1日先の日付は、時計の少し進んだほかの端末で、日付が変わった直後に選んだもの。持ち越しにせず、そのまま使う。
  TodayFocus rollOver(String today, bool Function(TodayPick) open) {
    if (date == today || date == addScheduleDays(today, 1)) return this;
    // 日付を戻した端末などで、前の日付へ戻ったときも同じように扱う（選んだ日と違えば持ち越し）。
    final kept = date == addScheduleDays(today, -1) ? keep : const <String>{};
    final seen = <String>{},
        left = [
          for (final p in [...picks, ...carry])
            if (open(p) && seen.add(p.itemKey)) p.carry(),
        ];
    return TodayFocus(
      date: today,
      from: date,
      at: at,
      picks: [
        for (final p in left)
          if (kept.contains(p.itemKey)) p,
      ],
      carry: [
        for (final p in left)
          if (!kept.contains(p.itemKey)) p,
      ],
      elsewhere: elsewhere,
      inferKeep: elsewhere && inferKeep,
    );
  }

  /// 選んだ項目が別の行に替わっていれば（[find]が、いまの行の選択を返す。[settledPick]）、その行の選択に置き換える。
  TodayFocus settle(TodayPick? Function(TodayPick) find) {
    final found = {
      for (final p in [...this.picks, ...this.carry]) p.itemKey: ?find(p),
    };
    if (found.isEmpty) return this;
    final names = <String, String>{}, seen = <String>{};
    List<TodayPick> settled(List<TodayPick> list) {
      final out = <TodayPick>[];
      for (final p in list) {
        final now = found[p.itemKey]?._carried(p.carried) ?? p;
        names[p.itemKey] = now.itemKey;
        // 同じ項目を別に選んでいたら、1つにする。
        if (seen.add(now.itemKey)) out.add(now);
      }
      return out;
    }

    final picks = settled(this.picks), carry = settled(this.carry);
    return TodayFocus(
      date: date,
      from: from,
      at: at,
      picks: picks,
      carry: carry,
      keep: {for (final key in keep) names[key] ?? key},
      elsewhere: elsewhere,
      inferKeep: elsewhere && inferKeep,
    );
  }

  /// この端末で変えた選択（[elsewhere]は、渡さなければ外れる）。
  TodayFocus _with({
    List<TodayPick>? picks,
    List<TodayPick>? carry,
    Set<String>? keep,
    DateTime? at,
    bool elsewhere = false,
  }) {
    final chosen = picks ?? this.picks;
    return TodayFocus(
      date: date,
      from: from,
      at: at ?? this.at,
      picks: chosen,
      carry: carry ?? this.carry,
      keep: {
        for (final p in chosen)
          if ((keep ?? this.keep).contains(p.itemKey)) p.itemKey,
      },
      elsewhere: elsewhere,
      inferKeep: elsewhere && inferKeep,
    );
  }

  /// [day]を締めて、今日やることと前の日の残りのうち、[keep]の項目を「明日も」と残し、[drop]の項目を外す。
  ///
  /// 前の日の残りの「明日も」は、すべて今日やることへ移す。
  /// 締めている間に日付が変わっていたら、「明日も」と残したものは、確かめずに今日やることへ入れる。
  TodayFocus close(
    String day, {
    required Set<String> keep,
    Set<String> drop = const {},
  }) {
    List<TodayPick> left(List<TodayPick> list) => [
      for (final p in list)
        if (!drop.contains(p.itemKey)) p,
    ];
    final next = _with(
      picks: left(picks),
      carry: left(carry),
    )._fill(carry.where((p) => keep.contains(p.itemKey)));
    return date == day ? next._with(keep: keep) : next;
  }

  /// 締めを取り消したときに、締める前（[before]）に選んでいたものへ戻す。締めた後に選んだものは、うしろに残す。
  /// 日付が変わっていたら、何もしない（前の日の残りとして、もう聞いている）。締める前が分からない（null。アプリを開き直した後など）
  /// ときと、締めた後にほかの端末で選び直したものを受け取っているとき（[elsewhere]）は、「明日も」と残したことだけを消す（後から
  /// 選んだものを、締める前のものに戻さない）。
  TodayFocus reopen(TodayFocus? before) {
    if (before != null && before.date != date) return this;
    if (before == null || elsewhere) return _with(keep: const {});
    final at = this.at,
        next = before._fill(
          picks.where(
            // 締めるときに「明日も」と答えて移した前の日の残りは、残りに戻す。
            (p) => !(before.carried(p.itemKey) && keep.contains(p.itemKey)),
          ),
        );
    // 決めた日時も、締める前に戻す。締めた後に選んだものが残れば、それを選んだ日時。
    return at == null || next.samePicks(before) ? next : next.decided(at);
  }

  /// 締めるときと取り消すときに、すでに選んだものを重ねずまとめて足す。
  TodayFocus _fill(Iterable<TodayPick> more) {
    final seen = {for (final p in picks) p.itemKey};
    final added = [
      for (final p in more)
        if (seen.add(p.itemKey)) p,
    ];
    return _with(
      picks: [...picks, ...added],
      carry: [
        for (final p in carry)
          if (!seen.contains(p.itemKey)) p,
      ],
    );
  }

  /// 選んだ順番だけを変える。「明日も」や持ち越しの日数はそのまま。
  TodayFocus move(String key, int by) {
    final index = picks.indexWhere((p) => p.itemKey == key), to = index + by;
    if (index < 0 || to < 0 || to >= picks.length) return this;
    final sorted = [...picks];
    sorted.insert(to, sorted.removeAt(index));
    return _with(picks: sorted);
  }

  /// 今日やることに加える。持ち越しの確認にあれば、そこから移す（続けた日数を残す）。
  TodayFocus add(TodayPick pick, {bool tomorrow = false}) {
    if (picked(pick.itemKey)) return this;
    final kept = carry.where((p) => p.itemKey == pick.itemKey).firstOrNull;
    return _with(
      keep: tomorrow ? {...keep, pick.itemKey} : keep,
      picks: [
        ...picks,
        // 持ち越しから移すときも、期日は今選んだ時点のものにする（持ち越した後に回を片付けた定例を、
        // 選び直した直後に片付いたものと見なさないため）。
        kept == null ? pick : kept._copy(kept.carried, pick.due),
      ],
      carry: [
        for (final p in carry)
          if (p.itemKey != pick.itemKey) p,
      ],
    );
  }

  /// 今日やること、または持ち越しの確認から外す。
  TodayFocus remove(String itemKey) => _with(
    picks: [
      for (final p in picks)
        if (p.itemKey != itemKey) p,
    ],
    carry: [
      for (final p in carry)
        if (p.itemKey != itemKey) p,
    ],
  );

  /// 持ち越しの確認をすべて外す。
  TodayFocus clearCarry() => _with(carry: const []);
}

/// 選んだ項目が、読込済みのNOWのどこにあるか。
class TodayEntry {
  const TodayEntry(this.pick, this.project, this.item);
  final TodayPick pick;

  /// 項目があるプロジェクトと、NOWの項目。見つからなければnull。プロジェクト未定の行ではprojectはいつもnull。
  final HubProject? project;
  final NowItemRef? item;

  /// プロジェクト未定の行か。
  bool get unassigned => pick.unassigned;

  bool get missing => item == null;

  /// 一覧に出す文（短い見出しがあれば、それ）。
  String get line => item?.line ?? text;

  /// 足したばかりで、まだ一覧に載っていないか。
  bool get adding => item == null && pick.request != null;

  /// 完了・解決した（誤りとして外したものも含む）。
  bool get done => item?.resolved ?? false;

  /// 「いつかやる」へ移した。
  bool get someday => item?.someday ?? false;

  /// 表示する本文。見つからないときは選んだときの本文。
  String get text => item?.text.trim() ?? pick.text;
}

/// [pick]の項目の、いまの置き場と行。見つからなければnull。
///
/// 選んだ後に、ほぼ同じ行として代表の行へまとめられたものは代表の行（完了などの報告は代表の行に付けるため）、「やることにする」や
/// ほかのプロジェクトへの移動で新しい行になったものは新しい行、足したばかりだったものは一覧に載った行、自分で足した文を編集したものは
/// 編集した後の行に当てる。AIの行は、プロジェクトを統合するとキーが変わり、たどれる記録もないので、統合先に同じ文の行が1件だけなら、
/// それと見る。
({String scope, NowItemRef item})? locatePick(
  HubRepository repo,
  TodayPick pick,
) {
  final own = pick.projectId;
  ({String scope, NowItemRef item})? find(
    Iterable<String> scopes,
    bool Function(NowItemRef) test,
  ) {
    for (final scope in scopes) {
      final items = scope == unassignedScope
          ? repo.unassignedItems
          : repo.projects[scope]?.nowItems ?? const <NowItemRef>[];
      final item = items.where(test).firstOrNull;
      if (item != null) return (scope: scope, item: item);
    }
    return null;
  }

  final everywhere = [own, unassignedScope, ...repo.projects.keys],
      request = pick.request;
  if (request != null) {
    final input = repo.inputOfRequest(request)?.sourceId;
    return input == null
        ? null
        : find(everywhere, (i) => repo.sameAction(i, const {}, action: input));
  }
  final lead = repo
      .foldsIn(own)
      .where((f) => f.key == pick.itemKey)
      .firstOrNull
      ?.intoKey;
  final found =
      find([own], (i) => i.key == pick.itemKey) ??
      (lead == null ? null : find([own], (i) => i.key == lead)) ??
      find(
        everywhere,
        (i) => repo.sameAction(i, {pick.itemKey}, action: pick.input),
      );
  final into = repo.resolveProject(own);
  if (found != null || into == own || pick.input != null) return found;
  final same = [
    for (final i in repo.projects[into]?.nowItems ?? const <NowItemRef>[])
      if (TodayPick.of(into, i).text == pick.text) i,
  ];
  return same.length == 1 ? (scope: into, item: same.single) : null;
}

/// [pick]をNOWの項目へ結び付ける。
TodayEntry todayEntry(HubRepository repo, TodayPick pick) {
  final found = locatePick(repo, pick);
  return TodayEntry(
    pick,
    repo.projects[found?.scope ?? pick.projectId],
    found?.item,
  );
}

/// 選んだ項目[pick]が別の行に替わっていれば（[locatePick]）、その行の選択。替わっていない・見つからないときはnull。
///
/// ほかの端末で選んだものには、端末だけの欄が付いていない。足したばかりのもの（[TodayPick.added]。項目キーは、足した依頼から
/// 作った仮のもの）は、Vaultに届いている依頼から引き直す。自分で足したやることには、足した記録のIDを付ける。
TodayPick? settledPick(HubRepository repo, TodayPick pick) {
  final found = locatePick(repo, pick);
  if (found == null && pick.request == null) {
    final request = repo.addedRequest(pick.itemKey);
    if (request == null) return null;
    final added = pick._known(request: request);
    return settledPick(repo, added) ?? added;
  }
  if (found == null) return null;
  if (found.item.key == pick.itemKey) {
    return pick.input == null && found.item.action
        ? pick._known(input: found.item.inputId)
        : null;
  }
  final now = TodayPick.of(found.scope, found.item);
  // 期日は、選んだときのまま（選んだ後に回を片付けたかを見分ける）。足したばかりだったものは、載ったときの期日。
  return pick.request != null ? now : now._after(pick)._copy(0, pick.due);
}

/// [since]（今日やることを選んだ日）から後に、選んだ定例の回を片付けたか（完了・見送り）。
///
/// 定例は回を片付けても項目が欄に残り、期日だけが次の回へ進む。アプリは回の記録を読まないので、
/// 日ごとの記録と同じ見分け方（本体が付けた次の回の期日の記録）で判定する。
/// 反映が日付をまたいだ回も拾えるよう、選んだ日より後の日も見る。
///
/// 見分けは日付の単位なので、選ぶ前に同じ日の回を片付けていた定例も拾ってしまう。選んだときの期日を覚えている選択では、
/// 期日が選んだときのままなら、選んだ後には片付けていないものとして扱う。
bool todayRoundCleared(HubRepository repo, TodayPick pick, String? since) {
  if (since == null) return false;
  if (pick.due != null && todayEntry(repo, pick).item?.due == pick.due) {
    return false;
  }
  for (final date in repo.dayDates.reversed) {
    if (date.compareTo(since) < 0) break;
    if (repo.dayView(date).routines.any((r) => r.item?.key == pick.itemKey)) {
      return true;
    }
  }
  return false;
}

/// 持ち越すか（日付が変わったときに、まだ片付いていないか）。[since]は今日やることを選んだ日。
///
/// NOWから見つからない項目は、同期の途中や読取の失敗で見えないだけのこともあるため、持ち越して本人に外してもらう。
bool todayOpen(HubRepository repo, TodayPick pick, {String? since}) {
  final entry = todayEntry(repo, pick);
  if (entry.missing) return true;
  // 片付ける依頼（完了・解決・外す・今回の分）を送って反映を待っている項目も、片付いたものとして扱う。
  return !todaySettled(repo, entry, since: since) &&
      repo.itemRequestIdFor(pick.itemKey) == null &&
      !repo.roundRequested(pick.itemKey);
}

/// 選んだもの[entry]が、反映まで済んで片付いているか。依頼を送って反映を待っているものは含めない。[since]は今日やることを選んだ日。
///
/// 「いつかやる」へ移した項目は、今はやらないと決めたものなので片付いたものとする（元の欄へ戻すよう頼んだ後は、反映を待たずに、
/// やるものとして扱う）。定例は、選んだ日から後に回を片付けていれば片付いたものとする。
bool todaySettled(HubRepository repo, TodayEntry entry, {String? since}) =>
    entry.done ||
    (entry.someday && !repo.comingBack(entry.item!.key)) ||
    (!repo.roundRequested(entry.pick.itemKey) &&
        todayRoundCleared(repo, entry.pick, since));
