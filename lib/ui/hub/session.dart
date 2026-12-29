import 'package:flutter/widgets.dart';

import '../../core/confirm_list.dart';
import '../../core/today.dart' show TodayFocus;
import 'quick_add.dart';

/// 画面を作り直しても残しておくもの（設定を開いた・Vaultを切り替えたとき）。
///
/// 画面の外（アプリの枠）で持ち、Vaultごとに分ける。端末のメモリにだけ持ち、アプリを閉じると消える。
class HubSession {
  /// 1行で足す欄の書きかけ。
  final quickAdd = QuickAddDrafts();

  /// 次に開く画面で、はじめから開いておくところ。移る前の画面が書き、移った先が受け取って消す。
  /// 「今日」の3つを選ぶ画面・「確認」の種類の画面・「次の一手」の折り畳みの名前。
  bool pickFrom = false;
  ConfirmGroup? confirmFrom;
  String? nextFrom;

  final Map<String?, DayCloseDraft> _closing = {};
  final Map<String?, ConfirmSession> _confirm = {};

  /// [vault]の「今日を締める」の書きかけ。
  DayCloseDraft closing(String? vault) =>
      _closing.putIfAbsent(vault, DayCloseDraft.new);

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
  }
}

/// 「今日を締める」の書きかけ（明日へのひとことと、外す項目）。
class DayCloseDraft {
  final note = TextEditingController();

  /// 書き始めた日（YYYY-MM-DD）。書いていなければnull。
  String? day;

  /// 今日の3つから外すと選んだ項目のキー。ほかは「明日も」。
  final Set<String> drop = {};

  /// 締める前に選んでいた今日の3つ。締めを取り消したときに、ここへ戻す。
  TodayFocus? before;

  /// [today]の締めを書き始める。書きかけがあればそのまま使い、なければ[saved]（今日もう締めていれば、そのひとこと）から始める。
  void start(String today, {String? saved}) {
    if (day != null) {
      day = today;
      return;
    }
    day = today;
    note.text = saved ?? '';
    drop.clear();
  }

  /// 書きかけを捨てる（保存した後と、「やめる」を押したとき）。
  void clear() {
    day = null;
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

  /// 「今日」の「ひとつだけ確認」で、1件答えた（か、あとに回した）日。
  String? askedOn;

  /// 方針にすると選んだ候補のID。
  final Set<String> ticked = {};

  /// 候補ごとに選んだ、方針を使う場所（プロジェクトのID。すべてのメモは空文字）。
  final Map<String, String> places = {};

  /// 質問に自分の言葉で答える欄の書きかけ（項目ごと）。
  final Map<String, TextEditingController> _words = {};
  TextEditingController words(String item) =>
      _words.putIfAbsent(item, TextEditingController.new);

  void dispose() {
    for (final words in _words.values) {
      words.dispose();
    }
  }
}

/// 「今回の答え」の1件。[requests]は送った依頼のID（取り消せるかは、いまの反映の様子から引く）。
class ConfirmAnswer {
  const ConfirmAnswer(this.said, this.about, this.requests, {this.undone});

  /// 何と答えたか（「返事が来た」など）と、何についての答えか（項目やメモの文）。
  final String said, about;
  final List<String> requests;

  /// 取り消せた後に行うこと（書いた文を欄へ戻すなど。`requestNotice`の`undone`と同じ）。
  final String? Function()? undone;
}
