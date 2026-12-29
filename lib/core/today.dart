import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'parser.dart' show clip;
import 'repository.dart';

/// 「今日の3つ」で選べる件数。
const todayMax = 3;

/// 持ち越しの確認に残す件数。端末の設定の大きさを抑えるため、古いものから手放す。
const todayCarryMax = todayMax * 2;

/// 続けて持ち越した日数がこれ以上になったら、大きすぎるかもしれないと添える。
const todayCarryNudge = 3;

/// 本人が今日やると選んだ、次の一手・未解決の1件。端末ごと・Vaultごとに保存し、Vaultには書かない。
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
  });
  final String projectId, itemKey, text;

  /// 「今日」の画面で足したばかりで、まだ一覧に載っていないときの、足した依頼のID。載ったら、その項目の選択に置き換える
  /// （[TodayFocus.settle]）。それまで[itemKey]は依頼から作った仮のもので、どの項目にも当たらない。
  final String? request;

  /// 選んだときの期日（YYYY-MM-DD）。定例は回を片付けると期日が次の回へ進むので、選んだ後に回を片付けたかを見分けるのに使う
  /// （選ぶ前に同じ日の回を片付けていた定例を、選んだ直後に片付いたものと見なさないため）。期日のない項目・前の版の記録ではnull。
  final String? due;

  /// 前の日から持ち越した日数（日付が変わって開くたびに1つ増える）。今日選んだばかりなら0。
  final int carried;

  static final _key = RegExp(r'^[a-f0-9]{64}$');
  static const _maxText = 40;

  TodayPick carry() => _carried(carried + 1);
  TodayPick _carried(int days) => TodayPick(
    projectId,
    itemKey,
    text,
    carried: days,
    due: due,
    request: request,
  );

  Map<String, Object?> toJson() => {
    'p': projectId,
    'k': itemKey,
    't': text,
    if (carried > 0) 'n': carried,
    if (due != null) 'd': due,
    if (request != null) 'r': request,
  };

  /// 読めない値はnull（その1件だけを捨てる）。
  static TodayPick? fromJson(Object? value) {
    if (value is! Map) return null;
    final p = value['p'], k = value['k'], t = value['t'], n = value['n'];
    final d = value['d'], r = value['r'];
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
    );
  }

  /// 「今日」の画面で足したばかりの文[text]（足した依頼が[request]）を、今日選ぶときの記録。
  factory TodayPick.added(String request, String text) => TodayPick(
    unassignedScope,
    digest(request),
    clip(text.trim(), _maxText),
    request: request,
  );

  /// [item]を今日選ぶときの記録。
  factory TodayPick.of(HubProject project, NowItemRef item) =>
      TodayPick(
        project.id,
        item.key,
        clip(item.text.trim(), _maxText),
        due: item.due,
      );

  /// プロジェクト未定の行[item]を今日選ぶときの記録。
  factory TodayPick.unassigned(NowItemRef item) =>
      TodayPick(
        unassignedScope,
        item.key,
        clip(item.text.trim(), _maxText),
        due: item.due,
      );

  /// プロジェクト未定の行か。
  bool get unassigned => projectId == unassignedScope;
}

/// 「今日の3つ」の状態。[date]は選んだ日（日本時間の暦日。期日と同じ日付の決め方）。
///
/// 日付が変わると、選んでいた項目のうち片付いていないものを[carry]（持ち越しの確認）へ回し、
/// 本人が「今日もやる・外す」を選ぶまで残す。1日を締めたときに「明日も」と残したもの（[keep]）は、もう決めてあるので確認せず、
/// 次の日もそのまま今日の3つに残す。
class TodayFocus {
  const TodayFocus({
    this.date,
    this.picks = const [],
    this.carry = const [],
    this.keep = const {},
  });
  final String? date;
  final List<TodayPick> picks, carry;

  /// 1日を締めたときに「明日も」と残した項目のキー（[picks]にあるものだけ）。
  final Set<String> keep;

  bool get isEmpty => picks.isEmpty && carry.isEmpty;
  bool get full => picks.length >= todayMax;
  bool picked(String itemKey) => picks.any((p) => p.itemKey == itemKey);

  /// 選んでいる項目と、持ち越しの確認に残る項目のキー。「次の一手」では、どちらも本人が選んだものとして並べる
  /// （AIが拾った行が、日付が変わっただけで候補へ戻らないように）。
  Set<String> get keys => {
    for (final p in [...picks, ...carry]) p.itemKey,
  };
  bool carried(String itemKey) => carry.any((p) => p.itemKey == itemKey);

  Map<String, Object?> toJson() => {
    if (date != null) 'date': date,
    'picks': [for (final p in picks) p.toJson()],
    if (carry.isNotEmpty) 'carry': [for (final p in carry) p.toJson()],
    if (keep.isNotEmpty) 'keep': [...keep],
  };

  /// 読めない値は空として扱う。同じ項目は1回だけ、件数は上限までにする。
  static TodayFocus fromJson(Object? value) {
    if (value is! Map) return const TodayFocus();
    final date = value['date'];
    final seen = <String>{};
    List<TodayPick> list(Object? raw, int max) {
      final out = <TodayPick>[];
      if (raw is! List) return out;
      for (final v in raw) {
        if (out.length >= max) break;
        final p = TodayPick.fromJson(v);
        if (p != null && seen.add(p.itemKey)) out.add(p);
      }
      return out;
    }

    final picks = list(value['picks'], todayMax);
    // 持ち越しは前の日の3件と、まだ決めていない持ち越しだけ。壊れた記録で増え続けないよう抑える。
    final carry = list(value['carry'], todayCarryMax), keep = value['keep'];
    return TodayFocus(
      date: date is String && scheduleDatePattern.hasMatch(date) ? date : null,
      picks: picks,
      carry: carry,
      keep: {
        for (final p in picks)
          if (keep is List && keep.contains(p.itemKey)) p.itemKey,
      },
    );
  }

  /// [today]になっていたら、前の日に選んだもののうち[open]（まだ片付いていない）を持ち越しの確認へ回す。
  /// 締めたときに「明日も」と残したものは、確認へ回さず今日の3つに残す。
  /// 片付いたものは消す。同じ日なら何もしない。まだ決めていない持ち越しも、続けた日数を1つ増やして残す。
  /// 上限を超えるときは、古い持ち越しから手放す（前の日に選んだものを残す）。
  TodayFocus rollOver(String today, bool Function(TodayPick) open) {
    if (date == today) return this;
    // 日付を戻した端末などで、前の日付へ戻ったときも同じように扱う（選んだ日と違えば持ち越し）。
    final seen = <String>{},
        left = [
          for (final p in [...picks, ...carry])
            if (open(p) && seen.add(p.itemKey)) p.carry(),
        ];
    return TodayFocus(
      date: today,
      picks: [
        for (final p in left)
          if (keep.contains(p.itemKey)) p,
      ],
      carry: [
        for (final p in left)
          if (!keep.contains(p.itemKey)) p,
      ].take(todayCarryMax).toList(),
    );
  }

  /// 足したばかりだった選択のうち、一覧に載ったもの（[find]が、載った項目の選択を返す）を置き換える。
  TodayFocus settle(TodayPick? Function(TodayPick) find) {
    if (![...this.picks, ...this.carry].any((p) => p.request != null)) {
      return this;
    }
    final names = <String, String>{}, seen = <String>{};
    List<TodayPick> settled(List<TodayPick> list) {
      final out = <TodayPick>[];
      for (final p in list) {
        final now = p.request == null
            ? p
            : find(p)?._carried(p.carried) ?? p;
        names[p.itemKey] = now.itemKey;
        // 同じ項目を別に選んでいたら、1つにする。
        if (seen.add(now.itemKey)) out.add(now);
      }
      return out;
    }

    final picks = settled(this.picks), carry = settled(this.carry);
    return TodayFocus(
      date: date,
      picks: picks,
      carry: carry,
      keep: {for (final key in keep) names[key] ?? key},
    );
  }

  TodayFocus _with({
    List<TodayPick>? picks,
    List<TodayPick>? carry,
    Set<String>? keep,
  }) {
    final chosen = picks ?? this.picks;
    return TodayFocus(
      date: date,
      picks: chosen,
      carry: carry ?? this.carry,
      keep: {
        for (final p in chosen)
          if ((keep ?? this.keep).contains(p.itemKey)) p.itemKey,
      },
    );
  }

  /// 1日を締めて、[itemKeys]の項目を「明日も」と残す（今日の3つに選んでいるものだけ）。
  TodayFocus keepFor(Set<String> itemKeys) => _with(keep: itemKeys);

  /// 締めを取り消したときに、締める前（[before]）に選んでいたものへ戻す。締めた後に選んだものは、入るだけうしろに残す。
  /// 日付が変わっていたら、何もしない（前の日の残りとして、もう聞いている）。
  TodayFocus reopen(TodayFocus before) {
    if (before.date != date) return this;
    final seen = {for (final p in before.picks) p.itemKey},
        picks = [
          ...before.picks,
          for (final p in this.picks)
            if (seen.add(p.itemKey)) p,
        ].take(todayMax).toList();
    return TodayFocus(
      date: date,
      picks: picks,
      carry: [
        for (final p in carry)
          if (!picks.any((e) => e.itemKey == p.itemKey)) p,
      ],
      keep: before.keep,
    );
  }

  /// 今日の3つに加える。持ち越しの確認にあれば、そこから移す（続けた日数を残す）。
  TodayFocus add(TodayPick pick) {
    if (picked(pick.itemKey)) return this;
    if (full) throw StateError('今日の3つは$todayMax件までです。先にどれかを外してください。');
    final kept = carry.where((p) => p.itemKey == pick.itemKey).firstOrNull;
    return _with(
      picks: [
        ...picks,
        // 持ち越しから移すときも、期日は今選んだ時点のものにする（持ち越した後に回を片付けた定例を、
        // 選び直した直後に片付いたものと見なさないため）。
        kept == null
            ? pick
            : TodayPick(
                kept.projectId,
                kept.itemKey,
                kept.text,
                carried: kept.carried,
                due: pick.due,
                request: kept.request,
              ),
      ],
      carry: [
        for (final p in carry)
          if (p.itemKey != pick.itemKey) p,
      ],
    );
  }

  /// 今日の3つ、または持ち越しの確認から外す。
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

  /// 足したばかりで、まだ一覧に載っていないか。
  bool get adding => item == null && pick.request != null;

  /// 完了・解決した（誤りとして外したものも含む）。
  bool get done => item?.resolved ?? false;

  /// 「いつかやる」へ移した。
  bool get someday => item?.someday ?? false;

  /// 表示する本文。見つからないときは選んだときの本文。
  String get text => item?.text.trim() ?? pick.text;
}

/// [pick]をNOWの項目へ結び付ける。
/// 選んだ行が、後からほぼ同じ行として代表の行へまとめられていたら、代表の行に結び付ける（完了などの報告は代表の行に付けるため）。
TodayEntry todayEntry(HubRepository repo, TodayPick pick) {
  final scope = pick.unassigned ? unassignedScope : pick.projectId;
  final lead = repo
      .foldsIn(scope)
      .where((f) => f.key == pick.itemKey)
      .firstOrNull
      ?.intoKey;
  NowItemRef? find(Iterable<NowItemRef> items) =>
      items.where((i) => i.key == pick.itemKey).firstOrNull ??
      (lead == null ? null : items.where((i) => i.key == lead).firstOrNull);
  if (pick.unassigned) {
    return TodayEntry(pick, null, find(repo.unassignedItems));
  }
  final project = repo.projects[pick.projectId];
  return TodayEntry(pick, project, find(project?.nowItems ?? const []));
}

/// 足したばかりだった選択[pick]の文が一覧に載っていれば、その項目の選択。まだならnull。
TodayPick? settledPick(HubRepository repo, TodayPick pick) {
  final request = pick.request,
      input = request == null ? null : repo.inputOfRequest(request)?.sourceId;
  if (input == null) return null;
  final item = repo.unassignedItems
      .where((i) => i.action && i.inputId == input)
      .firstOrNull;
  return item == null ? null : TodayPick.unassigned(item);
}

/// [since]（今日の3つを選んだ日）から後に、選んだ定例の回を片付けたか（完了・見送り）。
///
/// 定例は回を片付けても項目が欄に残り、期日だけが次の回へ進む。アプリは回の記録を読まないので、
/// 日付から振り返る画面と同じ見分け方（本体が付けた次の回の期日の記録）で判定する。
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
    if (repo
        .dayView(date)
        .routines
        .any((r) => r.item?.key == pick.itemKey)) {
      return true;
    }
  }
  return false;
}

/// 持ち越すか（日付が変わったときに、まだ片付いていないか）。[since]は今日の3つを選んだ日。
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

/// 選んだもの[entry]が、反映まで済んで片付いているか。依頼を送って反映を待っているものは含めない。[since]は今日の3つを選んだ日。
///
/// 「いつかやる」へ移した項目は、今はやらないと決めたものなので片付いたものとする。定例は、選んだ日から後に回を片付けていれば
/// 片付いたものとする。
bool todaySettled(HubRepository repo, TodayEntry entry, {String? since}) =>
    entry.done ||
    entry.someday ||
    (!repo.roundRequested(entry.pick.itemKey) &&
        todayRoundCleared(repo, entry.pick, since));
