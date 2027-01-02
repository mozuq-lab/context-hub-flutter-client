import 'package:unorm_dart/unorm_dart.dart' as unicode;

import 'happened.dart';
import 'intake_features.dart' show unassignedScope;
import 'models.dart';
import 'next_list.dart';
import 'parser.dart' show clip, plainInline, readableTitle;
import 'people.dart';
import 'repository.dart';
import 'work_history.dart';
import 'work_screen.dart';

part 'record_work.dart';

// 「記録」の画面の一覧。書いたメモ・AIの作業の記録・片付けたこと・決めたことを、1つの新しい順の一覧にまとめる。画面の部品は使わない。

/// 一覧に出す種類。[front]は検索欄の下にいつも並べ、ほかは「ほか」から選ぶ。
enum RecordTab {
  all('すべて'),
  decided('決めたこと'),
  done('片付けたこと'),
  memo('メモ'),
  idea('アイデア'),
  reference('資料'),
  work('AIの作業'),
  history('項目の履歴', front: false),
  action('足したやること', front: false),
  edited('編集したもの', front: false),
  knowledge('知識', front: false),
  shelved('しまったアイデア', front: false);

  const RecordTab(this.label, {this.front = true});
  final String label;
  final bool front;
}

enum RecordKind {
  /// 自分のメモと、AIの作業の記録。
  memo,
  work,

  /// 本人が「次の一手」と「まだ決めていないこと」に足したもの。
  action,
  question,

  /// もとのメモが見つからないアイデアと、知識。
  idea,
  knowledge,

  /// 片付けたこと・決めたことと、過去の判断や報告などの履歴。
  done,
  decided,
  history,

  /// 片付けた繰り返しの回・その日の締め・週次レビュー（日を選んだときだけ並べる）。
  round,
  close,
  review,
}

/// 一覧の1件。
class RecordEntry {
  const RecordEntry({
    required this.id,
    required this.kind,
    required this.text,
    this.at,
    this.own = false,
    this.question,
    this.places = const [],
    this.memo,
    this.record,
    this.done,
    this.event,
    this.round,
    this.idea,
    this.shelved = false,
    this.reference = false,
  });

  /// 選んでいる行を覚えるための名前。同じものは、読み直しても同じ名前になる。
  final String id;

  /// メモ・AIの作業の記録（[root]は、書き直す前の元の記録）の名前。
  static String idOf(HubRecord root) =>
      root.pending ? 'sent:${root.sourceId}' : 'record:${root.id}';

  final RecordKind kind;

  /// 並べる日時（出来事の日付のあるメモは、その日の正午）。分からないものではnull。
  final DateTime? at;

  /// 一覧に出す文と、それが自分で書いた文か。
  final String text;
  final bool own;

  /// 何を決めたかが残っている「決めたこと」の、もとの問い。
  final String? question;

  /// 置き場のプロジェクトのID（プロジェクト未定では空）。
  final List<String> places;

  /// メモ・AIの作業の記録・足したやること。
  final RecentMemo? memo;

  /// もとのメモが見つからないアイデアと、知識。
  final HubRecord? record;
  final DoneItem? done;

  /// 本人の一覧にも残る操作。旧版だけに残った報告には[done]を使う。
  final WorkEvent? event;
  String get _eventWords => [text, ?question].join('\n');
  final DayRoutine? round;

  /// AIが、このメモから作ったアイデア。[shelved]は、本人がしまったか。
  final HubRecord? idea;
  final bool shelved;

  /// 資料に載っているか。
  final bool reference;

  /// 並べる日（日本時間）。分からないものではnull。
  String? get day => _days[this] ??= at == null ? null : hubToday(at!);
  static final _days = Expando<String>();

  /// 反映を待っているメモ（編集を待っているものを含む）か。
  bool get pending => memo?.shown.pending ?? false;

  /// AIが読めなかったメモか。
  bool get unread => memo?.shown.status == 'failed';
  bool get edited => memo?.edited ?? false;

  /// 出来事の日付のあるメモを、書いた日。日付を付けていないものではnull。
  String? get writtenOn =>
      switch (memo == null ? null : happenedOf(memo!.root)) {
        final h? => hubToday(h.recordedAt),
        _ => null,
      };

  /// 時刻を出せるか（出来事の日付のあるメモの時刻は、仮のもの）。
  bool get timed =>
      at != null && writtenOn == null && (event == null || event!.at != null);

  /// [tab]に並べるか。
  bool inTab(RecordTab tab) => switch (tab) {
    RecordTab.all => const {
      RecordKind.memo,
      RecordKind.work,
      RecordKind.done,
      RecordKind.decided,
      RecordKind.history,
    }.contains(kind),
    RecordTab.history => event != null || kind == RecordKind.history,
    RecordTab.decided => kind == RecordKind.decided,
    RecordTab.done => kind == RecordKind.done || kind == RecordKind.round,
    RecordTab.memo => kind == RecordKind.memo,
    RecordTab.idea => idea != null && !shelved,
    RecordTab.reference => reference,
    RecordTab.work => kind == RecordKind.work,
    RecordTab.action =>
      kind == RecordKind.action || kind == RecordKind.question,
    RecordTab.edited => edited,
    RecordTab.knowledge => kind == RecordKind.knowledge,
    RecordTab.shelved => idea != null && shelved,
  };
}

/// 見つかった1件。[older]は、いまの文ではなく、編集する前の文に当たったときのその記録。[summary]は、メモの文ではなく、
/// AIが書いたアイデアの要約に当たったときのその文。
typedef RecordHit = ({RecordEntry entry, HubRecord? older, String? summary});

/// 探し方。[day]を選んだときは、種類（[tab]）のほかの条件を使わず、その日のものを全部並べる。
class RecordQuery {
  const RecordQuery({
    this.words = '',
    this.tab = RecordTab.all,
    this.project,
    this.days,
    this.tag,
    this.ranked = false,
    this.day,
  });
  final String words;
  final RecordTab tab;

  /// プロジェクトのID・何日前までか・タグ（比べる形）・日（YYYY-MM-DD）。nullなら絞らない。
  final String? project, tag, day;
  final int? days;

  /// 一致の多い順に並べるか（語があるときだけ）。
  final bool ranked;

  /// 語があるか。
  bool get worded => HubRepository.searchTokens(words).isNotEmpty;

  /// 語と日のほかの条件があるか。
  bool get narrowed =>
      tab != RecordTab.all || project != null || days != null || tag != null;

  /// 全部を月ごとに並べているのではなく、当てはまるものだけを並べているか。
  bool get active => worded || narrowed || day != null;

  static const _keep = Object();

  /// 一部だけを変えたもの。
  RecordQuery put({
    String? words,
    RecordTab? tab,
    Object? project = _keep,
    Object? days = _keep,
    Object? tag = _keep,
    bool? ranked,
    Object? day = _keep,
  }) {
    T? keep<T>(Object? value, T? now) =>
        identical(value, _keep) ? now : value as T?;
    return RecordQuery(
      words: words ?? this.words,
      tab: tab ?? this.tab,
      project: keep(project, this.project),
      days: keep(days, this.days),
      tag: keep(tag, this.tag),
      ranked: ranked ?? this.ranked,
      day: keep(day, this.day),
    );
  }

  (String, RecordTab, String?, int?, String?, bool, String?) get _all =>
      (words, tab, project, days, tag, ranked, day);
  @override
  bool operator ==(Object other) => other is RecordQuery && other._all == _all;
  @override
  int get hashCode => _all.hashCode;
}

/// 月ごとのまとまり（[month]はYYYY-MM。日時の分からないものではnull）。
typedef RecordMonth = ({String? month, List<RecordEntry> entries});

/// 語で探したときに、いまの状態から見つかったもの。
class RecordNow {
  const RecordNow({
    required this.next,
    required this.open,
    this.held = const [],
    required this.current,
    required this.projects,
    required this.inside,
    required this.people,
    required this.lists,
  });

  /// 自分の次の一手と、まだ決めていないこと。
  final List<NextRow> next, open;

  /// 本人が保留にした問い。検討中には数えない。
  final List<NextRow> held;

  /// 従来の画面で[next]と[open]を描くための一覧。切り替え後は本人の項目IDを使う。
  final ({NextList next, NextList open})? lists;

  /// 現在地の文。
  final List<({HubProject project, NowEntry entry})> current;

  /// 名前が当たったプロジェクトと、書いてあることのどこかが当たったプロジェクト。[inside]は、名前には当たっていないものの、当たった所の
  /// 前後の文（プロジェクトのIDごと）。
  final List<HubProject> projects;
  final Map<String, String> inside;
  final List<HubPerson> people;
  bool get isEmpty =>
      next.isEmpty &&
      open.isEmpty &&
      held.isEmpty &&
      current.isEmpty &&
      projects.isEmpty &&
      people.isEmpty;
}

/// AIに聞いたことか、調べてもらったことの1件。
class RecordAsk {
  const RecordAsk.ask(AskThread this.ask) : research = null;
  const RecordAsk.research(ResearchThread this.research) : ask = null;
  final AskThread? ask;
  final ResearchThread? research;

  /// 答えが届いても変わらない名前。
  String get id =>
      '${ask != null ? 'ask' : 'research'}:${ask?.answer?.requestId ?? research?.result?.requestId ?? ask?.request?.id ?? research?.request?.id ?? ask?.answer?.id ?? research?.result?.id}';
  String get question => ask?.question ?? research!.question;
  DateTime get at => ask?.at ?? research!.at;
  String? get project => ask != null ? ask!.project : research!.project;

  /// 調べる前に、本人が取り消したものか。
  bool get cancelled => research?.result?.error == 'cancelled';

  /// 最初に「調べて」の印を付けたメモから頼んだものなら、そのメモの入力ID。
  String? get memo => switch (research?.result) {
    final r? when r.fromMemo => r.requestId,
    _ => null,
  };

  /// 答え（調べた結果）が届いた日時。まだ届いていない・取り消したものではnull。
  DateTime? get cameAt {
    if (ask?.answer case final a? when !a.pending) {
      return a.answeredAt ?? a.askedAt;
    }
    if (research?.result case final r? when !r.pending && !cancelled) {
      return r.finishedAt ?? r.askedAt;
    }
    return null;
  }
}

final _heading = RegExp(r'^#{1,6}\s+'),
    _current = RegExp(r'^#{1,6}\s+現在地([（(].*|\s*)$'),
    _lead = RegExp(r'^(#{1,6}\s+|[-*+]\s+(\[[ xX]\]\s+)?|>\s?)+'),
    _state = RegExp(r'^\[(確認済み|未確認|提案|未解決)\]\s*'),
    _ended = RegExp(r'[。．.!?！？]$'),
    _spaces = RegExp(r'\s+');

/// メモの本文を、一覧に出す1つづきの文にする。行の頭の見出し・箇条書き・引用の記号と、強調などの印は除く。
/// AIの作業の記録（[work]）では、「現在地」の見出しの下の文だけを出す（なければ、見出しを除いた全部）。
String recordWords(String body, {bool work = false}) {
  final lines = [
    for (final line in body.split('\n'))
      if (line.trim() case final t when t.isNotEmpty && !t.startsWith('<!--'))
        t,
  ];
  var now = false;
  final here = <String>[], rest = <String>[];
  if (work) {
    for (final l in lines) {
      if (_heading.hasMatch(l)) {
        now = _current.hasMatch(l);
      } else {
        (now ? here : rest).add(l);
      }
    }
  }
  final kept = [
    for (final l
        in here.isNotEmpty
            ? here
            : rest.isNotEmpty
            ? rest
            : lines)
      l.replaceFirst(_lead, '').replaceFirst(_state, ''),
  ];
  final out = StringBuffer();
  for (final (i, l) in kept.indexed) {
    out.write(l);
    if (i == kept.length - 1) break;
    // 箇条書きの1行ずつを、文として読めるようにつなぐ。
    out.write(
      !work
          ? ' '
          : _ended.hasMatch(l)
          ? ''
          : '。',
    );
  }
  return plainInline('$out'.replaceAll(_spaces, ' ').trim());
}

/// [text]の中の、語（[tokens]。[HubRepository.searchTokens]の形）に当たった所の前後を、[max]字までで抜き出す。
/// 当たった所が、初めの2行に収まるようにする。どこにも当たらなければ、初めから抜き出す。
String recordSnippet(String text, List<String> tokens, {int max = 160}) {
  // 全角・半角などの違いで当たったときだけ、そろえた文を出す。
  final own = text.toLowerCase(),
      shown = own.length == text.length && tokens.every(own.contains)
          ? text
          : unicode.nfkc(text),
      lower = shown.toLowerCase();
  var start = 0;
  if (lower.length == shown.length) {
    final at = [
      for (final t in tokens)
        if (lower.indexOf(t) case final i when i >= 0) i,
    ]..sort();
    if (at.isNotEmpty && at.first > 36) start = at.first - 24;
  }
  // サロゲートペアの途中で切らない。
  if (start > 0 && (shown.codeUnitAt(start) & 0xFC00) == 0xDC00) start--;
  return clip('${start > 0 ? '…' : ''}${shown.substring(start)}', max);
}

/// アイデア（[idea]）の、AIが書いた要約。もとのメモの文（[body]）にそのまま書いてあれば、繰り返しになるのでnull。
String? ideaSummary(HubRecord idea, String body) {
  String flat(String text) => text.replaceAll(RegExp(r'\s+'), ' ');
  return flat(body).contains(flat(idea.title)) ? null : idea.title;
}

/// 語（[tokens]。[HubRepository.searchTokens]の形）のどれかが、[text]に入っているか。
bool recordTouches(String text, List<String> tokens) {
  if (tokens.isEmpty) return false;
  final lower = unicode.nfkc(text).toLowerCase();
  return tokens.any(lower.contains);
}

/// 記録の本文（[body]）のうち、語（[tokens]）が当たった所の前後。見出しや箇条書きの記号は除く。[shown]は、もう出している文
/// （そこにある語は探さない）。出していない語がないときと、記号などを除くと当たらないときはnull。
String? recordPlace(String body, List<String> tokens, {String shown = ''}) {
  final seen = unicode.nfkc(shown).toLowerCase(),
      left = [
        for (final t in tokens)
          if (!seen.contains(t)) t,
      ],
      words = recordWords(body);
  return recordTouches(words, left)
      ? recordSnippet(words, left, max: 120)
      : null;
}

/// 読み込んだVault（[repo]）の、「記録」の一覧。
class RecordBook {
  RecordBook._(this.repo, [this._work]);
  final WorkView? _work;
  bool get switched => _work != null;
  late final workIndex = _work?.screen == null
      ? null
      : WorkHistoryIndex(_work!.screen!);

  /// 端末の切り替え確認が読み込みの後から届く。従来の画面と、本人の一覧の未着・更新を区別する。
  static void useWork(HubRepository repo, WorkView? view) {
    final old = _books[repo]?._work;
    if ((old == null) == (view == null) &&
        identical(old?.screen, view?.screen)) {
      return;
    }
    _books[repo] = RecordBook._(repo, view);
  }

  factory RecordBook.of(HubRepository repo) =>
      _books[repo] ??= RecordBook._(repo);
  static final _books = Expando<RecordBook>();
  final HubRepository repo;

  /// すべての種類の全件（新しい順）。日時の分からないものは最後。
  late final List<RecordEntry> entries = _collect();
  late final Map<String, RecordEntry> _byId = {
    for (final e in entries) e.id: e,
  };

  /// 原文の記録（元のメモ）からの引き当て。
  late final Map<String, RecordEntry> _byRoot = {
    for (final e in entries)
      if (e.memo case final m?) m.root.id: e,
  };

  /// アイデアから、もとのメモの引き当て。
  late final Map<String, RecordEntry> _byIdea = {
    for (final e in entries)
      if (e.idea case final idea?) idea.id: e,
  };

  List<RecordEntry> _collect() {
    final ideas = {
          for (final r in repo.ideas) r: false,
          for (final r in repo.closedIdeaRecords) r: true,
        },
        ofMemo = <String, HubRecord>{
          for (final r in ideas.keys)
            for (final id in r.references)
              if (repo.records[id]?.kind == 'memo' ||
                  repo.records[id]?.kind == 'work-summary')
                repo.bundleKeyOf(id): r,
        },
        used = <String>{};
    final out = <RecordEntry>[];
    for (final m in repo.recentMemos) {
      final idea = ofMemo[m.root.id];
      if (idea != null) used.add(idea.id);
      out.add(_memoEntry(m, idea: idea, shelved: ideas[idea] ?? false));
    }
    for (final MapEntry(key: r, value: closed) in ideas.entries) {
      if (used.contains(r.id)) continue;
      out.add(
        RecordEntry(
          id: 'record:${r.id}',
          kind: RecordKind.idea,
          text: r.title,
          at: r.at ?? r.generatedAt,
          places: repo.placesOf(r),
          record: r,
          idea: r,
          shelved: closed,
        ),
      );
    }
    for (final r in repo.records.values) {
      if (r.kind != 'knowledge') continue;
      out.add(
        RecordEntry(
          id: 'record:${r.id}',
          kind: RecordKind.knowledge,
          text: r.title,
          at: r.at ?? r.generatedAt,
          places: repo.placesOf(r),
          record: r,
        ),
      );
    }
    if (switched) {
      out.addAll(_workEntries());
      return _newest(out);
    }
    // doneItemsは古い順。同じ日時のものが新しい順に並ぶよう、逆にたどる。
    for (final d in repo.doneItems.reversed) {
      out.add(_doneEntry(d));
    }
    return _newest(out);
  }

  RecordEntry _memoEntry(
    RecentMemo m, {
    HubRecord? idea,
    bool shelved = false,
  }) {
    final root = m.root,
        work = root.kind == 'work-summary',
        text = recordWords(m.shown.body, work: work);
    return RecordEntry(
      id: RecordEntry.idOf(root),
      kind: root.kind == 'action'
          ? (root.isQuestion ? RecordKind.question : RecordKind.action)
          : work
          ? RecordKind.work
          : RecordKind.memo,
      text: text.isEmpty ? m.shown.title : text,
      at: root.at ?? root.receivedAt,
      own: root.kind == 'memo' || root.kind == 'correction',
      places: repo.placesOf(root),
      memo: m,
      idea: idea,
      shelved: shelved,
      reference: !root.pending && repo.isReference(root),
    );
  }

  /// 話ごとに分けた、もとのメモ（一覧には、分けた方だけを並べる）。分けなかった部分の文は、ここにしかないので、語が当たれば出す。
  RecordEntry? _wholeOf(HubRecord r) {
    final chain = repo.correctionChainOf(r.id);
    return chain == null || !repo.hiddenBySplit(r.sourceId)
        ? null
        : _wholes[chain.first.id] ??= _memoEntry(
            RecentMemo(chain.first, chain.last),
          );
  }

  final _wholes = <String, RecordEntry>{};

  RecordEntry _doneEntry(DoneItem d) {
    final chosen = d.decision?.chosen;
    return RecordEntry(
      id: 'done:${d.id}',
      kind: switched
          ? RecordKind.history
          : d.question
          ? RecordKind.decided
          : RecordKind.done,
      text: plainInline(chosen ?? d.text),
      question: chosen == null ? null : plainInline(d.text),
      at: d.at,
      places: d.scope == unassignedScope ? const [] : [d.scope],
      done: d,
    );
  }

  /// 新しい順に並べる（同じ日時は、渡した順のまま）。
  static List<RecordEntry> _newest(List<RecordEntry> list) {
    final none = DateTime.utc(0),
        order = {for (final (i, e) in list.indexed) e: i};
    return list..sort((a, b) {
      final by = (b.at ?? none).compareTo(a.at ?? none);
      return by != 0 ? by : order[a]!.compareTo(order[b]!);
    });
  }

  /// 「すべて」に並べるものの、月ごとのまとまり（新しい順）。
  late final List<RecordMonth> months = () {
    final out = <RecordMonth>[];
    for (final e in entries) {
      if (!e.inTab(RecordTab.all)) continue;
      final month = e.day?.substring(0, 7);
      if (out.isEmpty || out.last.month != month) {
        out.add((month: month, entries: []));
      }
      out.last.entries.add(e);
    }
    return out;
  }();

  /// [from]（YYYY-MM-DD）からいままでに、書いたメモと、片付けたこと（決めたことを含む）の件数。
  ({int memos, int done}) since(String from) {
    var memos = 0, done = 0;
    for (final e in entries) {
      final day = e.day;
      if (day == null || day.compareTo(from) < 0) break;
      if (e.kind == RecordKind.memo) memos++;
      if (e.kind == RecordKind.done || e.kind == RecordKind.decided) done++;
    }
    return (memos: memos, done: done);
  }

  /// 名前で探す。反映を待っていたメモは、届いた後も、待っていたときの名前で見つかる。
  RecordEntry? find(String id) {
    if (_byId[id] case final e?) return e;
    if (!id.startsWith('sent:')) return null;
    final r = repo.inputOfRequest(id.substring(5));
    return r == null ? null : entryOf(r.id);
  }

  /// 記録（[recordId]。編集や、アイデアでもよい）の載っている1件。
  RecordEntry? entryOf(String recordId) =>
      _byRoot[repo.bundleKeyOf(recordId)] ??
      _byIdea[recordId] ??
      _byId['record:$recordId'];

  late final _workDays = _countWorkDays();

  /// 記録のある日（古い順。反映を待っているメモだけの日を含む）。
  late final List<String> days =
      switched
            ? (_workDays.keys.toList()..sort())
            : {
                ...repo.dayDates,
                for (final e in entries)
                  if (e.memo?.root.pending ?? false) ?e.day,
              }.toList()
        ..sort();

  /// [day]の前と次の、記録のある日（なければnull）。
  ({String? previous, String? next}) around(String day) => (
    previous: days.where((d) => d.compareTo(day) < 0).lastOrNull,
    next: days.where((d) => d.compareTo(day) > 0).firstOrNull,
  );

  /// 月（YYYY-MM）の、日ごとの件数（反映を待っているメモを含む）。
  Map<String, int> dayCounts(String month) {
    if (switched) {
      return {
        for (final d in _workDays.entries)
          if (d.key.startsWith('$month-')) d.key: d.value,
      };
    }
    final out = repo.dayCounts(month);
    for (final e in entries) {
      if (e.memo?.root.pending ?? false) {
        final day = e.day;
        if (day == null || !day.startsWith('$month-')) continue;
        out[day] = (out[day] ?? 0) + 1;
      }
    }
    return out;
  }

  /// [day]の1日分（新しい順）。片付けた繰り返しの回・締めの「明日の自分へ」・週次レビューも並べる。
  List<RecordEntry> onDay(String day) {
    final view = repo.dayView(day);
    return [
      if (view.weeklyReview)
        RecordEntry(id: 'review:$day', kind: RecordKind.review, text: '週次レビュー'),
      if (view.close case final close?)
        RecordEntry(
          id: 'close:$day',
          kind: RecordKind.close,
          at: close.at,
          text: close.note ?? '',
          own: true,
        ),
      ..._newest([
        for (final e in entries)
          if (e.day == day) e,
        if (!switched)
          for (final (i, r) in view.routines.indexed)
            RecordEntry(
              id: 'round:$day:$i',
              kind: RecordKind.round,
              at: r.at,
              text: plainInline(r.text),
              places: r.scope == unassignedScope ? const [] : [r.scope],
              round: r,
            ),
      ]),
    ];
  }

  /// [q]に当てはまるもの。
  List<RecordHit> search(RecordQuery q, {DateTime? now}) {
    RecordHit plain(RecordEntry e) => (entry: e, older: null, summary: null);
    if (q.day case final day?) {
      // 種類を選ばないときは、カレンダーの件数と同じものを並べる（AIがその日に作ったアイデアや知識は、本人の1日の記録ではない）。
      return [
        for (final e in onDay(day))
          if (q.tab == RecordTab.all ? e.record == null : e.inTab(q.tab))
            plain(e),
      ];
    }
    final tokens = HubRepository.searchTokens(q.words);
    if (tokens.isEmpty &&
        q.project == null &&
        q.days == null &&
        q.tag == null) {
      return [
        for (final e in entries)
          if (e.inTab(q.tab)) plain(e),
      ];
    }
    // 「この7日間」は、今日を入れて7日分（「この7日間」の画面と同じ）。
    final since = q.days == null
            ? null
            : dayBegins(addScheduleDays(hubToday(now), 1 - q.days!)),
        filter = SearchFilter(
          project: q.project,
          since: since,
          tag: q.tag,
          sort: 'newest',
        ),
        project = q.project == null ? null : repo.resolveProject(q.project!);
    // 当たった記録を、もとのメモごとにまとめる。
    final found = <RecordEntry, List<HubRecord>>{}, wholes = <RecordEntry>{};
    for (final r in repo.search(q.words, filter)) {
      var e = entryOf(r.id);
      if (e == null && (e = _wholeOf(r)) != null) wholes.add(e!);
      if (e != null) (found[e] ??= []).add(r);
    }
    final finished = {
      for (final d in repo.searchDone(q.words, filter)) 'done:${d.id}',
    };
    // 語のほかの条件に当てはまるもの。条件がなければnull（どれも当てはまる）。
    final within = !filter.active
        ? null
        : tokens.isEmpty
        ? found.keys.toSet()
        : {for (final r in repo.search('', filter)) ?entryOf(r.id)};
    RecordHit? hit(RecordEntry e) {
      if (e.event != null) {
        if (q.tag != null ||
            (project != null && !e.places.contains(project)) ||
            (since != null && (e.at == null || e.at!.isBefore(since))) ||
            q.words.length > 500 ||
            _scoreText(e._eventWords, tokens) == 0) {
          return null;
        }
        return plain(e);
      }
      if (e.done != null) return finished.contains(e.id) ? plain(e) : null;
      if (e.memo case final m?) {
        // 条件は、もとのメモで見る（まだ届いていないメモは、選んだプロジェクトと日時で見る）。語は、いまの文で先に見る。編集を待って
        // いる文も、タグで絞ったときの編集した文も、記録の検索では見つからない。
        final fits = !m.root.pending
            ? within == null || within.contains(e)
            : q.tag == null &&
                  (project == null || e.places.contains(project)) &&
                  (since == null || e.at != null && !e.at!.isBefore(since));
        if (fits && _score(m.shown, tokens) > 0) return plain(e);
        if (m.root.pending) return null;
      }
      final records = found[e];
      if (records == null) return null;
      if (tokens.isEmpty || e.record != null) return plain(e);
      if (records.any((r) => r.id == e.memo!.shown.id)) return plain(e);
      // 編集する前の文だけに当たったら、当たったうちのいちばん新しい文を出す。
      final older = [
        for (final r in records)
          if (r.id != e.idea?.id) r,
      ];
      if (older.isEmpty) {
        return (
          entry: e,
          older: null,
          // 短いメモのアイデアは、題がメモの文になっているので、中身から取る。
          summary: readableTitle(records.first.body),
        );
      }
      final chain = repo.correctionChainOf(e.memo!.root.id) ?? older;
      return (
        entry: e,
        older: chain.lastWhere(older.contains, orElse: () => older.first),
        summary: null,
      );
    }

    final hits = [
      for (final e
          in wholes.isEmpty ? entries : _newest([...entries, ...wholes]))
        ?hit(e),
    ];
    // 従来の「すべて」では、足したやることは、上に出す「いまの状態」や、片付けたことに同じ文がないときだけ並べる。
    final above = nowOf(q, at: now),
        spoken = switched || tokens.isEmpty || q.tab != RecordTab.all
            ? const <String>{}
            : {
                for (final h in hits)
                  if (h.entry.done case final d?) plainInline(d.text),
                for (final r in [...?above?.next, ...?above?.open]) r.text,
              };
    final out = [
      for (final h in hits)
        if (h.entry.inTab(q.tab) ||
            q.tab == RecordTab.all &&
                tokens.isNotEmpty &&
                !spoken.contains(h.entry.text))
          h,
    ];
    if (!q.ranked || tokens.isEmpty) return out;
    int score(RecordHit h) => switch (h) {
      (older: final r?, entry: _, summary: _) => _score(r, tokens),
      (summary: final s?, entry: _, older: _) => _scoreText(s, tokens),
      _ => switch (h.entry) {
        final e when e.event != null => _scoreText(e._eventWords, tokens),
        RecordEntry(done: final d?) => _scoreText(d.searchText, tokens),
        RecordEntry(memo: final m?) => _score(m.shown, tokens),
        RecordEntry(record: final r?) => _score(r, tokens),
        final e => _scoreText(e.text, tokens),
      },
    };
    final ranks =
        [for (final (i, h) in out.indexed) (hit: h, score: score(h), order: i)]
          ..sort(
            (a, b) => a.score != b.score
                ? b.score - a.score
                : a.order.compareTo(b.order),
          );
    return [for (final r in ranks) r.hit];
  }

  /// 語がすべて入っている文の、当たった数。1つでも入っていなければ0。
  static int _scoreText(String text, List<String> tokens) =>
      tokens.isEmpty ? 1 : _count(unicode.nfkc(text).toLowerCase(), tokens);

  /// [_scoreText]の、記録の題と本文の分。
  static int _score(HubRecord r, List<String> tokens) =>
      tokens.isEmpty ? 1 : _count(HubRepository.searchTextOf(r), tokens);

  static int _count(String text, List<String> tokens) =>
      tokens.every(text.contains)
      ? tokens.fold<int>(0, (n, t) => n + text.split(t).length - 1)
      : 0;

  /// [q]で探したときに、見つかったものの上に出す「いまの状態」。種類・期間・タグ・日で絞っているときは、当てはまるかを決められないので
  /// 出さない（null）。
  RecordNow? nowOf(RecordQuery q, {DateTime? at}) {
    if (q.day != null ||
        q.days != null ||
        q.tag != null ||
        q.tab != RecordTab.all) {
      return null;
    }
    final key = (q.words, q.project, hubToday(at));
    if (_nowKey != key) {
      _nowKey = key;
      _now = now(q.words, at: at ?? hubNow(), project: q.project);
    }
    return _now;
  }

  (String, String?, String)? _nowKey;
  RecordNow? _now;

  /// プロジェクトのまとめ（[body]）のうち、語が当たった行の文。行の後ろの出典は除く。まとめの行でなければ、当たった所の前後。
  static String? _lineOf(HubProject p, String body, List<String> tokens) {
    for (final section in p.sections.keys) {
      for (final e in p.entriesWithSource(section)) {
        final text = plainInline(p.itemOf(e)?.text ?? e.text);
        if (recordTouches(text, tokens)) {
          return recordSnippet(text, tokens, max: 120);
        }
      }
    }
    return recordPlace(body, tokens);
  }

  /// 語で探したときの、いまの状態。語のないときと、何も当たらないときはnull。[project]で絞っているときは、そのプロジェクトのものだけにする。
  RecordNow? now(String words, {required DateTime at, String? project}) {
    final tokens = HubRepository.searchTokens(words);
    if (tokens.isEmpty || words.length > 500) return null;
    final only = project == null ? null : repo.resolveProject(project);
    bool has(String text) => _scoreText(text, tokens) > 0;
    bool here(String scope) => only == null || scope == only;
    final lists = switched
            ? null
            : (
                next: nextListOf(repo, now: at),
                open: nextListOf(repo, section: 'open', now: at),
              ),
        seen = <String>{},
        next = [
          if (lists == null)
            ..._workNow('task', here, has)
          else
            for (final r in lists.next.rows)
              if (!r.candidate &&
                  !r.reading &&
                  here(r.scope) &&
                  (has(r.text) || has(r.line)) &&
                  seen.add(r.id))
                r,
        ],
        open = [
          if (lists == null)
            ..._workNow('question', here, has)
          else
            for (final r in lists.open.rows)
              if (!r.reading &&
                  here(r.scope) &&
                  (has(r.text) || has(r.line)) &&
                  seen.add(r.id))
                r,
        ],
        held = [
          if (lists == null) ..._workNow('question', here, has, held: true),
        ],
        active = [
          for (final p in repo.orderedProjects)
            if (!p.merged && here(p.id)) p,
        ],
        current = [
          for (final p in active)
            if (repo.pendingCurrentOf(p.id) == null)
              for (final text in p.currentDraft?.texts ?? const <String>[])
                if (has(text)) (project: p, entry: NowEntry(text, raw: text)),
          for (final p in active)
            for (final entry in p.entriesWithSource('current'))
              if (has(entry.text)) (project: p, entry: entry),
        ],
        shown = {
          for (final r in [...next, ...open, ...held]) r.scope,
          for (final c in current) c.project.id,
        },
        named = [
          for (final p in active)
            if (only == null && has(p.title)) p,
        ],
        inside = switched || only != null
            ? const <String, HubRecord>{}
            : {
                for (final r in repo.search(
                  words,
                  const SearchFilter(kinds: {'now'}),
                ))
                  r.sourceId: r,
              },
        rest = [
          for (final p in active)
            if (inside.containsKey(p.id) &&
                !shown.contains(p.id) &&
                !named.contains(p))
              p,
        ];
    final result = RecordNow(
      next: next,
      open: open,
      held: held,
      current: current,
      // 名前の当たったものを先に、行や現在地で示せていないものだけを後に足す。
      projects: [...named, ...rest],
      inside: {
        for (final p in rest) p.id: ?_lineOf(p, inside[p.id]!.body, tokens),
      },
      people: [
        if (only == null)
          for (final p in repo.orderedPeople)
            if (has([p.name, ...p.aliases].join('\n'))) p,
      ],
      lists: lists,
    );
    return result.isEmpty ? null : result;
  }

  /// AIに聞いたことと、調べてもらったこと（新しい順）。
  late final List<RecordAsk> asks = [
    for (final t in repo.asks) RecordAsk.ask(t),
    for (final t in repo.researches) RecordAsk.research(t),
  ]..sort((a, b) => b.at.compareTo(a.at));

  /// 頼んだこと1件（[id]は[RecordAsk.id]）。
  RecordAsk? asked(String id) => asks.where((a) => a.id == id).firstOrNull;
}
