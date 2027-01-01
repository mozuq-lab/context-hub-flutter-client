import 'package:flutter/widgets.dart';

import '../../core/confirm_list.dart';
import '../../core/record_list.dart' show RecordQuery, RecordTab;
import '../../core/today.dart' show TodayFocus;
import '../../storage/capture_service.dart' show CaptureResult;
import '../undo.dart' show Undone;
import 'quick_add.dart';

/// 画面を作り直しても残しておくもの（設定を開いた・Vaultを切り替えたとき）。
///
/// 画面の外（アプリの枠）で持ち、Vaultごとに分ける。端末のメモリにだけ持ち、アプリを閉じると消える。
class HubSession {
  /// 1行で足す欄の書きかけ。
  final quickAdd = QuickAddDrafts();

  /// 次に描く画面で、はじめから開いておくところ。アプリの枠が画面を替えるときに書き、画面が受け取って消す。
  HubPlace? opening;

  /// 画面を開いた回数。開くたびに新しい番号を付け、一覧をどこまで送ったかは、番号ごとに覚える。
  int _visits = 0;
  int visit() => ++_visits;

  final Map<String?, DayCloseDraft> _closing = {};
  final Map<String?, ConfirmSession> _confirm = {};
  final Map<(String?, String, String?), ProjectStatusDraft> _status = {};
  final Map<(String?, String, String, String?), SettleDraft> _settling = {};

  final Map<(String?, Asking), AskDraft> _asking = {};

  /// [vault]の「AIに聞く」「調べてもらう」の書きかけ。
  AskDraft asking(String? vault, Asking what) =>
      _asking.putIfAbsent((vault, what), AskDraft.new);

  final Map<String?, NextNarrowing> _narrowing = {};

  /// [vault]の「次の一手」の絞り込み。
  NextNarrowing narrowing(String? vault) =>
      _narrowing.putIfAbsent(vault, NextNarrowing.new);

  /// [vault]の「今日を締める」の書きかけ。
  DayCloseDraft closing(String? vault) =>
      _closing.putIfAbsent(vault, DayCloseDraft.new);

  /// [vault]の[project]の状態を変える画面の書きかけ。[to]は、はじめから決まっている状態（「しばらく休む」など。なければnull）。
  ProjectStatusDraft status(String? vault, String project, String? to) =>
      _status.putIfAbsent((vault, project, to), ProjectStatusDraft.new);

  /// [vault]の[project]の問い（項目キーが[item]）を決まったことにする画面の書きかけ。[chosen]は、決める選択肢の名前
  /// （選択肢から選ばないときはnull）。
  SettleDraft settling(
    String? vault,
    String project,
    String item,
    String? chosen,
  ) => _settling.putIfAbsent((vault, project, item, chosen), SettleDraft.new);

  /// [vault]の「確認」で、あとに回したものと、今回の答え。
  ConfirmSession confirm(String? vault) =>
      _confirm.putIfAbsent(vault, ConfirmSession.new);

  void dispose() {
    quickAdd.dispose();
    for (final draft in _closing.values) {
      draft.note.dispose();
    }
    for (final confirm in _confirm.values) {
      confirm.dispose();
    }
    for (final draft in _status.values) {
      draft.note.dispose();
    }
    for (final draft in _settling.values) {
      draft.dispose();
    }
    for (final draft in _asking.values) {
      draft.question.dispose();
    }
  }
}

/// 「記録」で開く、AIに頼む欄。メモの中から答えてもらうか、Webを調べてもらうか。
enum Asking { ask, research }

/// 「AIに聞く」「調べてもらう」の書きかけ。送るまで残す（画面を移っても、送れなかったときも）。
class AskDraft {
  final question = TextEditingController();

  /// 絞るプロジェクトのID（nullならすべての記録から）。
  String? project;

  /// 調べてもらうとき、関係する記録と突き合わせるか。
  bool records = true;

  /// 送った（か、書いた文を消した）ので、はじめからにする。
  void clear() {
    question.clear();
    project = null;
    records = true;
  }
}

/// 問いを決まったことにする画面の書きかけ。保存できなかったとき・外側を押すなどして閉じたとき・送った依頼を取り消したときに
/// 残し、次に開いたときに続きから書ける。
class SettleDraft {
  /// 自分の言葉で書く、決めたことと、決めた理由。
  final decided = TextEditingController(), reason = TextEditingController();

  /// 答え合わせの日（YYYY-MM-DD）。
  String? checkOn;

  /// 続けて、決めたことを次の一手に足すか。
  bool followUp = false;

  /// 書いたことか、選んだ日があるか。
  bool get written =>
      decided.text.trim().isNotEmpty ||
      reason.text.trim().isNotEmpty ||
      checkOn != null;

  /// 書きかけを捨てる（保存した後と、「やめる」を押したとき）。
  void clear() {
    decided.clear();
    reason.clear();
    checkOn = null;
    followUp = false;
  }

  /// 送った依頼を取り消したので、書いたことを戻す。次のものを書き始めていたら、そのままにする。
  void restore({
    String? decided,
    String? reason,
    String? checkOn,
    bool followUp = false,
  }) {
    if (written) return;
    this.decided.text = decided ?? '';
    this.reason.text = reason ?? '';
    this.checkOn = checkOn;
    this.followUp = followUp;
  }

  void dispose() {
    decided.dispose();
    reason.dispose();
  }
}

/// プロジェクトの状態を変える画面（「しばらく休む」「終わりにする」など）の書きかけ。
/// 保存できなかったときと、外側を押すなどして閉じたときに残し、次に開いたときに続きから書ける。
class ProjectStatusDraft {
  /// また始めるときの手がかり・締めのひとこと。
  final note = TextEditingController();

  /// 選んだ状態と、また始めるかを考える日（YYYY-MM-DD）。
  String? status, resumeOn;

  /// 残っている項目の行き先（項目キー → `resolve`、または`move:<置き場>`）。
  final Map<String, String> items = {};

  /// 書いたことか、選んだ行き先・日付があるか。
  bool get written =>
      note.text.trim().isNotEmpty || items.isNotEmpty || resumeOn != null;

  /// 書きかけを捨てる（保存した後と、「やめる」を押したとき）。
  void clear() {
    status = resumeOn = null;
    items.clear();
    note.clear();
  }

  /// 送った依頼を取り消したので、書いたことを戻す。次のものを書き始めていたら、そのままにする。
  void restore(
    String status, {
    String? note,
    String? resumeOn,
    Map<String, String> items = const {},
  }) {
    if (written) return;
    this.status = status;
    this.resumeOn = resumeOn;
    this.items.addAll(items);
    this.note.text = note ?? '';
  }
}

/// 「次の一手」の絞り込み。
class NextNarrowing {
  /// 手間の目安（`effortFilters`のキー）と、場所・道具の札（`contextFilterNone`なら札なし）。nullならすべて。
  String? effort, context;
  void clear() => effort = context = null;
}

/// 「今日」「確認」「次の一手」「記録」などの中で、開いているところ。ほかの画面へ移る前に覚えておき、「戻る」でここへ戻る。
/// ほかの画面の中の決まったところを、直接開くのにも使う。
class HubPlace {
  const HubPlace({
    this.visit,
    this.direct = false,
    this.picking = false,
    this.group,
    this.listing = false,
    this.failures = false,
    this.fold,
    this.opened = const {},
    this.closed = const {},
    this.picked,
    this.anywhere = false,
    this.day,
    this.find,
    this.finding = false,
    this.asking,
    this.month,
    this.period,
    this.fromYear,
  });

  /// 画面を開いた番号（[HubSession.visit]）。戻ったときに、前に送っていたところから見せる。新しく開くときはnull。
  final int? visit;

  /// ほかの画面から、中のここを直接開いたか。「戻る」では、画面の先頭ではなく、その画面へ戻る。
  final bool direct;

  /// 「今日」で、今日やることを選んでいるか。
  final bool picking;

  /// 「確認」で開いている種類と、狭い画面で一覧を開いているか。
  final ConfirmGroup? group;
  final bool listing;

  /// 「失敗」の印から来たか。「あとで」に回した失敗も、先頭に出し直す。
  final bool failures;

  /// 「次の一手」と「今日」で、開いて見えるところまで送るまとまりの名前。
  final String? fold;

  /// 残りまで開いたまとまり・畳んだまとまり・右の欄に出している行・選んでいる日。
  final Set<String> opened, closed;
  final String? picked, day;

  /// 右の欄に出しているのが、いまの一覧に並んでいるとは限らない項目か（ほかの項目やリンクから開いたもの）。
  final bool anywhere;

  /// 「記録」で探している条件と、検索欄に止まるか・開いておくAIに頼む欄。
  final RecordQuery? find;
  final bool finding;
  final Asking? asking;

  /// カレンダーに出している月（YYYY-MM）。
  final String? month;

  /// 「月と年のふりかえり」で読んでいる期間（「2026-12」か「2026」）と、年の棒から進んできた月なら、その年。
  final String? period, fromYear;
}

/// 画面の名前[target]を、いまの画面と、その中で開くところに読み替える。検索や「AIに聞く」のように、前は1つの画面だったものは
/// 「記録」の中で開く（使い方の説明・キーボード・メモを書く画面は、いまもこの名前で開く）。
(String, HubPlace?) hubPlaceOf(String target) => switch (target) {
  'search' || 'recents' => ('recent', const HubPlace(finding: true)),
  'ideas' => ('recent', const HubPlace(find: RecordQuery(tab: RecordTab.idea))),
  'ask' => ('recent', const HubPlace(asking: Asking.ask)),
  'research' => ('recent', const HubPlace(asking: Asking.research)),
  'people' => ('recent', const HubPlace(fold: 'people')),
  // 週次レビューは、「この7日間」の「見直す」で行う。
  'weekly' => ('digest', const HubPlace(fold: 'weekly')),
  _ => (target, null),
};

/// 「今日を締める」の書きかけ（明日へのひとことと、外す項目）。
class DayCloseDraft {
  final note = TextEditingController();

  /// 締める日（YYYY-MM-DD）と、画面を開いたときに入れておいた文。
  String? _day;
  String _opened = '';

  /// 今日やることから外すと選んだ項目のキー。ほかは「明日も」。
  final Set<String> drop = {};

  /// 締める前に選んでいた今日やること。締めを取り消したときに、ここへ戻す。
  TodayFocus? before;

  /// 締めを保存している間か（終わるまでは、もう一度開かせない）。
  bool saving = false;

  /// 開いたときの文から書き換えて、まだ保存していないか。
  bool get written => note.text != _opened;

  /// [today]の締めを書き始める。書き換えた文があればそのまま使い、なければ[saved]（今日もう締めていれば、そのひとこと）から
  /// 始める。どれを外すかは、日が変わったら選び直す。
  void start(String today, {String? saved}) {
    if (_day != today) drop.clear();
    _day = today;
    if (!written) note.text = _opened = saved ?? '';
  }

  /// 締め（[day]。ひとことは[text]、外したものは[dropped]）を取り消したので、書きかけに戻す。次の文を書き始めていたら、そのままにする。
  void restore(String day, String? text, [Set<String> dropped = const {}]) {
    if (written) return;
    clear();
    _day = day;
    note.text = text ?? '';
    drop.addAll(dropped);
  }

  /// 書きかけを捨てる（保存した後と、「やめる」を押したとき）。
  void clear() {
    _day = null;
    _opened = '';
    note.clear();
    drop.clear();
  }
}

/// 「確認」で、アプリを開いている間だけ覚えておくこと。
class ConfirmSession {
  /// 「あとで」に回したカードの名前（回した順）。
  final List<String> later = [];

  /// この端末から答えたもの（新しい順）。
  final List<ConfirmAnswer> answers = [];

  /// 「今日」の「ひとつだけ確認」で、1件答えた（か、あとに回した）日と、その答えで送った依頼のID。
  String? askedOn;
  List<String> askedSent = const [];

  /// 答えずに、あとに回したか。
  bool askedLater = false;

  /// [today]のぶんは答えたか。送った答えを全部取り消したら（[withdrawn]は、取り消した依頼のID）、また聞く。
  bool asked(String today, Set<String> withdrawn) =>
      askedOn == today &&
      (askedSent.isEmpty || !askedSent.every(withdrawn.contains));

  /// 方針にすると選んだ候補のID。
  final Set<String> ticked = {};

  /// 候補ごとに選んだ、方針を使う場所（プロジェクトのID。すべてのメモは空文字）。
  final Map<String, String> places = {};

  /// 「やることの候補」で、まとめて「やらない」にするものとして選んだ行の名前（`NextRow.id`）。選んでいないときはnull。
  Set<String>? dropping;

  /// 質問に自分の言葉で答える欄の書きかけ（項目ごと）。
  final Map<String, TextEditingController> _words = {};
  TextEditingController words(String item) =>
      _words.putIfAbsent(item, TextEditingController.new);

  /// その欄の鍵。窓の幅が変わって、欄の置き場所（カードの中・画面の下）が替わっても、止まっている所と変換中の文字を保つ。
  final Map<String, GlobalKey> _fields = {};
  GlobalKey field(String item) => _fields.putIfAbsent(item, GlobalKey.new);

  void dispose() {
    for (final words in _words.values) {
      words.dispose();
    }
  }
}

/// 答えを送ったところが返す、「今回の答え」に残すもの。[said]は何と答えたか（nullなら、押したボタンの言葉）、
/// [undone]は取り消せた後に行うこと（書いた文を戻すなど）。
typedef AnswerSent = ({String? said, Undone? undone});

/// メモを書く画面で答えたとき、送る操作が返すもの。[memo]は、書いたメモを保存した結果（保存せずに閉じたらnull）、
/// [undone]は、それを取り消せた後に行うこと（書いた文を戻す）。
///
/// 書いている間に開いた記録で、「また読む日」などの別の依頼も保存できる。答えとして残し、取り消せるのは、このメモだけにする。
typedef MemoSent = ({CaptureResult? memo, Undone? undone});

/// 「今回の答え」の1件。[requests]は送った依頼のID（取り消せるかは、いまの反映の様子から引く）。
class ConfirmAnswer {
  const ConfirmAnswer(
    this.said,
    this.about,
    this.requests, {
    this.sizes = const {},
    this.undone,
    this.undoneEach,
  });

  /// 何と答えたか（「返事が来た」など）と、何についての答えか（項目やメモの文）。
  final String said, about;
  final List<String> requests;

  /// 依頼ごとの、まとめて送った件数（渡さなければ、どれも1件）。
  final Map<String, int> sizes;

  /// 依頼[ids]で送った件数。
  int count(Iterable<String> ids) =>
      ids.fold(0, (n, id) => n + (sizes[id] ?? 1));

  /// 取り消せた後に行うこと（`requestNotice`の`undone`と同じ）。戻せるのは、最初の依頼で送った文だけ。
  final Undone? undone;

  /// 取り消せた依頼ごとに行うこと（選んでいた印を付け直すなど。`requestNotice`の`undoneEach`と同じ）。
  final void Function(String requestId)? undoneEach;
}
