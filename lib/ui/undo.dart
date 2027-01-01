import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/intake_features.dart' show unassignedScope;
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../core/repository.dart';
import '../core/review_candidates.dart';
import '../storage/capture_service.dart';
import 'labels.dart' show intakeParts;
import 'notice.dart';
import 'parts.dart';

/// 保存の結果を確かめられなかった依頼の案内。「取り消す」は出さず、「反映待ち」で確かめてもらう。
const unsavedNotice = '保存できたか確かめられません。「反映待ち」で確かめてください。';

/// 取り消そうとした依頼を、Mac miniが既に受け取っていたときの案内。
const takenNotice = 'Mac miniが既に受け取っているため、取り消せません。反映されてから、もう一度操作して直してください。';

/// 書いたことを残して閉じたとき（送れなかったときも）の案内と、残っていることを添える文。
const keptNotice = '書いたことは、残してあります。もう一度開くと、続きから書けます。',
    wordsKept = '書いたことは、もう一度開くと残っています。';

/// 案内に入れる、何についての操作かの名前。全部がもうかぎかっこに入っているもの（「「X」など」も）には、重ねない。
String quoted(String text) {
  final more = text.endsWith('」など') ? 'など' : '',
      last = text.length - more.length - 1;
  var whole = text.startsWith('「') && text.startsWith('」', last), depth = 0;
  // はじめのかぎかっこが途中で閉じる文（「「秋の会」の案内を刷る」など）は、全部には掛かっていない。
  for (var i = 0; whole && i < last; i++) {
    if (text[i] == '「') depth++;
    if (text[i] == '」' && --depth == 0) whole = false;
  }
  return whole
      ? '「${clip(text.substring(1, last), 40)}」$more'
      : '「${clip(text, 40)}」';
}

/// 取り消せた後に行うこと（書いた文を欄へ戻すなど）。書いた文をどうしたかを返すと、既定の案内の代わりに、
/// 「取り消しました。」に続けて出す。
///
/// 書いた文のある依頼（同じ操作で送ったうちの最初のもの）を取り消せたときに、1度だけ呼ぶ。消えたか確かめられなかったときも、書いた文を
/// 失わないように呼ぶ。一緒に送ったほかの依頼を取り消せなくても、もう受け取られた文は戻さない（2度送らないように）。
/// 取り消した後の読み直しは待たずに呼ぶ（待つ間にアプリが終わると、消した依頼の文がどこにも残らない）。取り消したものは、まだ一覧に
/// 戻っていない。Vaultが切り替わっていることもあるので、操作を始めたときのVaultのものだけに触る。
typedef Undone = FutureOr<String?> Function();

/// 何件かに分けて送った文を戻すときの、取り消せた後に行うこと。取り消せた（消えたかもしれないものも含む）依頼の受付ID[gone]を、
/// 1度だけまとめて渡す。返す文は、[Undone]と同じ。
typedef UndoneMany = FutureOr<String?> Function(Set<String> gone);

/// 取り消せた後の案内。[restored]は、[Undone]が返した「書いた文をどうしたか」。[switched]なら、もう別のVaultを開いている。
String undoneNotice(String restored, {bool switched = false}) =>
    '取り消しました。$restored${switched ? '元のVaultを開くと、続きを書けます。' : ''}';

/// 取り消せたかを確かめられなかった依頼があるときの案内。まだ残っていることも、Mac miniが先に受け取っていることもあるので、
/// 確かめてから送り直してもらう。[taken]は、一緒に取り消そうとして、確かに取り消せなかった依頼の理由。
/// [switched]なら、もう別のVaultを開いている。
String unsureNotice(
  WithdrawUnsureError error,
  String? restored, {
  String? taken,
  bool switched = false,
}) {
  final written = restored != null && restored.isNotEmpty,
      open = switched ? '元のVaultを開いて、' : '';
  if (taken != null) {
    return '取り消せなかった依頼があります: $taken\nほかの依頼は、取り消せたか、まだ確かめられません。'
        '${restored ?? ''}$open「反映待ち」で確かめてください。';
  }
  return '${HubController.message(error)}取り消せたか、まだ確かめられません。${restored ?? ''}'
      '${written ? '送り直すのは、$open「反映待ち」から消えたのを見てからにしてください。取り消しが間に合わなかったときは、そこでお知らせします。' : '$open「反映待ち」で確かめてください。'}';
}

/// 「取り消す」の付いた案内を出しておく時間。読んでから押せるよう、ふつうの案内（4〜10秒）より長くする。
const undoNoticeDuration = Duration(seconds: 12);

/// 片付けた・外したものへの依頼が反映を待っている間に、「元に戻す」の代わりに出す様子。[back]は、元に戻す依頼か。
String waitingWords({required bool back}) => back ? '元に戻しています' : '反映待ち';

/// 完了・解決・外す依頼を送った後の案内（[action]は依頼の種類、[reason]は外した理由）。
///
/// 反映を待っていることは「反映待ち」にいつも出ているので、ここでは操作の結果だけを短く言う。
String settledNotice(NowItemRef item, String action, {String? reason}) {
  final shown = '「${clip(item.shown, 40)}」',
          // AIの読み違いなどではなく、本人がやらない（決めなくてよい）と決めたもの。
          plain =
          reason == null || reason == 'outdated';
  return switch (action) {
    'resolve' when item.repeating => '$shownの繰り返しをやめました。',
    'resolve' when item.section == 'next' => '$shownを完了にしました。',
    'resolve' => '$shownを、決まったことにしました。',
    'exclude' when item.section == 'open' && plain => '$shownを、決めなくてよいことにしました。',
    'exclude' when plain => '$shownを、やらないことにしました。',
    _ =>
      '$shownを外しました。${switch (reason) {
        'misread' => '反映されると、AIがメモを読み直します。',
        'wrong-project' => '反映されると、AIがメモの行き先を見直します。',
        _ => '',
      }}',
  };
}

/// 項目への依頼を保存した結果を案内し、保存できていれば「取り消す」を付ける。
///
/// 取り消せるのは最後に出した案内の1件だけ（案内は次の案内に置き換わる）。それより前の依頼は「反映待ち」から取り消す。
/// 押したときにMac miniが受け取っていたら、戻す方法のある答えでは「元に戻す」を聞く（[afterTaken]）。
/// [reported]は、項目を欄から外す報告（完了・外すなど）のときに、その項目の文を渡す（取り消せたら、欄に戻ったと伝える）。
/// [also]は、同じ操作で先に保存した依頼。「取り消す」で一緒に取り消す。
/// [undone]は、取り消せた後に行うこと（[result]の依頼に書いた文を戻す）。
/// [undoneEach]は、依頼ごとに戻せるもの（選んでいた印など）があるときに、[undone]の代わりに渡す。読み直して一覧に戻った後に、
/// 取り消せた依頼の受付IDで、1件ずつ呼ぶ（一部しか取り消せなかったときも、その分は戻る）。
/// [undoneMany]は、何件かに分けて送った文を戻すときに、[undone]の代わりに渡す（[UndoneMany]）。
/// [more]は、「取り消す」の前に並べる、もう1つの操作。
void requestNotice(
  BuildContext context,
  HubController c,
  CaptureResult result,
  String saved, {
  String? reported,
  List<CaptureResult> also = const [],
  Undone? undone,
  void Function(String requestId)? undoneEach,
  UndoneMany? undoneMany,
  NoticeAction? more,
}) {
  if (!result.saved) {
    notice(context, unsavedNotice);
    return;
  }
  if (!c.access.withdrawSupported) {
    notice(
      context,
      saved,
      more: more,
      duration: more == null ? null : undoNoticeDuration,
    );
    return;
  }
  // 押すまでに画面が移っていることがあるため、画面の部品ではなく、アプリの土台の文脈で続ける。
  final root = Navigator.of(context, rootNavigator: true).context;
  final vault = c.location?.identity;
  final requests = [result.requestId, for (final r in also) r.requestId];
  var used = false;
  final shown = notice(
    context,
    saved,
    duration: undoNoticeDuration,
    more: more,
    action: (
      label: '取り消す',
      onPressed: () {
        // 案内が閉じる前に2回押せないようにする。
        if (used || !root.mounted) return;
        used = true;
        guarded(
          root,
          () => _undo(
            root,
            c,
            vault,
            requests,
            reported: reported,
            undone: undone,
            undoneEach: undoneEach,
            undoneMany: undoneMany,
          ),
        );
      },
    ),
  );
  // 次の操作を始めたら、この「取り消す」は下げる（保存を待つ間に、次の操作のつもりで前の操作を取り消さないように）。
  void next() {
    if (used || !c.saving) return;
    used = true;
    shown.close();
  }

  c.addListener(next);
  shown.closed.whenComplete(() => c.removeListener(next));
}

/// 依頼を送り、結果を「取り消す」と一緒に知らせる（送れなければ、その訳を知らせる）。保存できたらtrue。
Future<bool> sendRequest(
  BuildContext context,
  HubController c,
  Future<CaptureResult> Function() send,
  String saved,
) async {
  final to = NoticeTarget(context);
  try {
    final result = await send();
    to.show((at) => requestNotice(at, c, result, saved));
    return result.saved;
  } catch (e) {
    to.failure(e);
    return false;
  }
}

/// 依頼ごとの、まとめて送った件数（候補をまとめて「やらない」にした依頼は、候補の数）。取り消すと依頼の記録がなくなるので、
/// 取り消す前に控える。
Map<String, int> requestSizes(HubController c) => {
  for (final s in c.repository?.intake ?? const <IntakeStatus>[]) s.id: s.count,
};

Future<void> _undo(
  BuildContext context,
  HubController c,
  String? vault,
  List<String> requests, {
  required String? reported,
  required Undone? undone,
  required void Function(String requestId)? undoneEach,
  required UndoneMany? undoneMany,
}) async {
  // 自動の読み込みなどと重なったら、終わるのを待ってから取り下げる。
  await c.whenIdle();
  if (!context.mounted || vaultSwitched(context, c, vault)) return;
  final counts = requestSizes(c),
      failures = <String, Object>{},
      gone = <String>{},
      maybe = <String>{};
  WithdrawUnsureError? lost;
  String? back;
  // 消したか、消えたかもしれない文は、取り消した後の読み直しを待たずに戻す（待つ間にアプリが終わっても、残っているように）。
  await c.withdrawRequests(
    requests,
    each: (id, failure) async {
      if (failure is WithdrawUnsureError) {
        lost ??= failure;
      } else if (failure != null) {
        failures[id] = failure;
      } else {
        gone.add(id);
      }
      final first = id == requests.first;
      if (!failures.containsKey(id)) {
        maybe.add(id);
        if (first) back = await undone?.call();
      }
      // 項目を外す報告を取り消せなければ、一緒に送った依頼だけを取り消さない。
      return reported == null || !first || failure == null;
    },
    done: () async {
      if (maybe.isNotEmpty) back = await undoneMany?.call(maybe) ?? back;
    },
  );
  // 選んでいた印などは、読み直して一覧に戻った行に付ける。
  if (undoneEach != null) gone.forEach(undoneEach);
  if (!context.mounted) return;
  final unsure = lost,
      restored = back,
      withdrawn = gone.fold(0, (n, id) => n + (counts[id] ?? 1));
  // 取り消せていれば（消えたかもしれないときも）、読み直しの間にVaultが切り替わっていても、そう知らせる（消したのに
  // 「止めました」と言わない）。
  if (failures.isEmpty && unsure == null) {
    notice(
      context,
      restored != null
          ? undoneNotice(restored, switched: c.location?.identity != vault)
          : reported == null
          ? '依頼を取り消しました。'
          : '取り消しました。「${clip(reported, 40)}」は元の欄に戻りました。',
    );
    return;
  }
  if (unsure != null) {
    notice(
      context,
      unsureNotice(
        unsure,
        restored,
        taken: failures.isEmpty ? null : _whyLeft(worstFailure(failures).$2),
        switched: c.location?.identity != vault,
      ),
    );
    return;
  }
  if (vaultSwitched(context, c, vault)) return;
  if (await afterTaken(
    context,
    c,
    failures,
    about: failures.keys.first == requests.first ? reported : null,
    vault: vault,
    withdrawn: withdrawn,
    restored: restored,
    left: reported != null && requests.length > 1,
  )) {
    return;
  }
  if (!context.mounted) return;
  final (failed, failure) = worstFailure(failures);
  final left = c.repository?.intake.where((s) => s.id == failed).firstOrNull;
  final reason =
      '${_whyLeft(failure)}'
      '${failure is! RequestTakenError && left != null && c.canWithdraw(left) ? '「反映待ち」からも取り消せます。' : ''}';
  notice(
    context,
    withdrawn == 0
        ? reason
        : reported == null
        ? '一緒に送った依頼の一部だけを取り消しました。${restored ?? ''}残りの依頼: $reason'
        : '「${clip(reported, 40)}」は元の欄に戻りましたが、一緒に送った依頼が残っています: $reason',
  );
}

String _whyLeft(Object failure) => failure is RequestTakenError
    ? takenNotice
    : HubController.message(failure);

/// 操作を始めたとき（[vault]）からVaultが切り替わっていたら、別のVaultへ依頼を書かずに知らせる。
bool vaultSwitched(BuildContext context, HubController c, String? vault) {
  if (c.location?.identity == vault) return false;
  notice(
    context,
    'Vaultが切り替わったため、ここで止めました。元のVaultを開いて、「反映待ち」かプロジェクトの画面から直してください。',
  );
  return true;
}

/// 取り消せなかった依頼[failures]（受付ID → 理由）のうち、先に知らせるもの。もう受け取られていたことより、ほかの理由（保存先を
/// 読めないなど）を先にする。
(String, Object) worstFailure(Map<String, Object> failures) {
  final worst =
      failures.entries
          .where((e) => e.value is! RequestTakenError)
          .firstOrNull ??
      failures.entries.first;
  return (worst.key, worst.value);
}

/// 取り消せなかった依頼[failures]（受付ID → 理由）が、もう受け取られていたとき。反映されていれば元に戻すかを聞き、まだなら
/// 反映を待って案内する。
///
/// ほかの理由で取り消せなかった依頼か、戻す方法のない依頼（「方針にする」など）が1つでも混ざっていれば、何も出さずにfalseを返す
/// （一部だけが、元に戻ったように見えるため）。
///
/// [about]は何についての答えか（渡さなければ、依頼の見出しから取る）。[withdrawn]は、一緒に送ったもののうち、取り消せた件数。
/// [restored]は、取り消せた依頼に書いた文をどうしたか（[Undone]が返した文）。
/// [left]は、一緒に送った依頼を、取り消さずに残しているか。
Future<bool> afterTaken(
  BuildContext context,
  HubController c,
  Map<String, Object> failures, {
  required String? vault,
  String? about,
  int withdrawn = 0,
  String? restored,
  bool left = false,
}) async {
  final repo = c.repository,
      taken = failures.keys.toList(),
      now = [for (final id in taken) repo?.reversalOf(id)],
      state = reversalStateOf(now);
  if (repo == null ||
      state == null ||
      failures.values.any((e) => e is! RequestTakenError)) {
    return false;
  }
  final requests = [
        for (final id in taken) ...repo.intake.where((s) => s.id == id),
      ],
      what = about ?? intakeParts(requests.first).text,
      done = withdrawn == 0
          ? ''
          : '$withdrawn件は取り消しました。${restored ?? ''}',
      rest = done.isEmpty
          ? ''
          : '$done残りの${requests.fold<int>(0, (n, s) => n + s.count)}件は、';
  if (state == ReversalState.waiting) {
    c.offerReversalWhenReflected(taken, what);
    notice(
      context,
      '${rest}Mac miniが既に受け取っているため、反映を待っています。反映されたら、ここに「元に戻す」を出します。',
      duration: undoNoticeDuration,
      // 反映が先に届いたら、この案内が消えるのを待たずに置き換える。
      automatic: true,
    );
    return true;
  }
  final ways = [for (final r in now) ?r?.way];
  if (ways.isEmpty) {
    notice(context, '$done${_alreadyBack(state, what)}');
    return true;
  }
  if (await _askBack(
        context,
        repo,
        ways,
        what,
        before: '${rest}Mac miniが既に受け取っているため、依頼は取り消せません。代わりに、',
        after: left ? '一緒に送ったほかの依頼は、そのまま残ります。' : '',
      ) &&
      context.mounted) {
    await reverseAnswer(context, c, taken, what, vault: vault, asked: true);
  }
  return true;
}

/// 受け取られた答え（1つの答えで送った依頼[requests]）を、元に戻すよう依頼する。[about]は、何についての答えか。
/// [vault]は、操作を始めたときのVault。[asked]は、もう確かめたか。
Future<void> reverseAnswer(
  BuildContext context,
  HubController c,
  List<String> requests,
  String about, {
  required String? vault,
  bool asked = false,
}) => guarded(context, () async {
  await c.whenIdle();
  if (!context.mounted || vaultSwitched(context, c, vault)) return;
  final repo = c.repository,
      now = [for (final id in requests) repo?.reversalOf(id)],
      state = reversalStateOf(now),
      ways = [for (final r in now) ?r?.way],
      changed = now.where((r) => r?.state == ReversalState.changed).length;
  // 出してから変わっていて、一部だけを戻すことになるときも、送らない。
  if (repo == null || state != ReversalState.ready || ways.isEmpty) {
    notice(context, _alreadyBack(state, about));
    return;
  }
  await _sendReversals(
    context,
    c,
    repo,
    ways,
    about,
    vault,
    asked: asked,
    rest: changed == 0 ? '' : '$changed件は、その後に変わったため、そのままです。',
  );
});

/// 戻し方[ways]の分かっているものを、元に戻すよう依頼する（一覧の「元に戻す」）。[about]は、何を戻すか。
///
/// [inTurn]は、順番に送る列の中で呼ぶとき。送れなかった理由を、続けて押した次の案内に消されないよう、ここでは知らせずに列へ渡す。
Future<void> sendReversals(
  BuildContext context,
  HubController c,
  List<Reversal> ways,
  String about, {
  required String? vault,
  bool inTurn = false,
}) {
  Future<void> send() async {
    await c.whenIdle();
    if (!context.mounted || vaultSwitched(context, c, vault)) return;
    if (c.repository case final repo?) {
      await _sendReversals(context, c, repo, ways, about, vault);
    }
  }

  return inTurn ? send() : guarded(context, send);
}

Future<void> _sendReversals(
  BuildContext context,
  HubController c,
  HubRepository repo,
  List<Reversal> ways,
  String about,
  String? vault, {
  bool asked = false,
  String rest = '',
}) async {
  // 戻すほかにも変わることがあれば、先に知らせる。
  if (!asked && _besides(repo, ways).isNotEmpty) {
    if (!await _askBack(context, repo, ways, about) || !context.mounted) return;
    if (vaultSwitched(context, c, vault)) return;
  }
  final to = NoticeTarget(context), result = await c.requestReversals(ways);
  to.show(
    (at) => bulkNotice(
      at,
      c,
      result,
      '${reversalWords(repo, ways, about)}よう依頼しました。反映されると戻ります。$rest',
    ),
  );
}

String _alreadyBack(ReversalState? now, String about) =>
    '${quoted(about)}${switch (now) {
      ReversalState.waiting => 'は、反映を待っています。反映されると、戻せます。',
      ReversalState.sent => 'を元に戻す依頼は、もう送ってあります。反映されると戻ります。',
      ReversalState.back => 'は、もう元に戻っています。',
      _ => 'は、その後に変わったため、ここからは戻せません。今の様子を確かめてください。',
    }}';

/// 何をどう戻すかの言葉（「…よう依頼します」に続ける形）。1件だけを戻すときは、答えの名前（[about]。まとめて答えたものでは
/// 「「X」など」になる）ではなく、戻すものの名前で言う。
String reversalWords(HubRepository repo, List<Reversal> ways, String about) {
  final name = ways.length == 1 ? repo.reversalName(ways.single) : null,
      answers = {
        for (final way in ways)
          if (way is UndoAnswer) way.kind,
      };
  if (answers.isEmpty || ways.any((w) => w is! UndoAnswer)) {
    return switch (ways) {
      [ReopenItem(:final item)] => '${quoted(item.shown)}を元の欄に戻す',
      [RestoreCandidates()] when name != null => '${quoted(name)}を元の一覧に戻す',
      _ when ways.every(_candidates) =>
        '候補${[for (final way in ways)
          if (way is RestoreCandidates) ...way.candidates else way].length}件を、元の一覧に戻す',
      _ => '片付けた${ways.length}件を、元に戻す',
    };
  }
  // 1つの答えで送ったものなので、種類は1つにそろう（候補をまとめて外した答えなど）。
  final what = quoted(name ?? about);
  return switch (answers.first) {
    AnswerKind.policy ||
    AnswerKind.project => '${name == null ? '外した候補' : what}を、もう一度「確認」に並べる',
    AnswerKind.hint => '$whatの「片付いたかも」を、もう一度出す',
    AnswerKind.waitReply => '$whatの「返事が来たかも」を、もう一度出す',
    AnswerKind.round => '$whatの今回の分を、片付ける前に戻す',
    AnswerKind.check => '$whatの答え合わせを、答える前に戻す',
  };
}

/// 「やらない」にした候補を戻すものか（本体が断れない候補は、「もう古い」として外してある）。
bool _candidates(Reversal way) => switch (way) {
  RestoreCandidates() => true,
  ReopenItem(:final item) => item.excluded && !item.action,
  UndoAnswer() => false,
};

/// 元に戻すほかに、一緒に変わること（メモの読み直しなど）。
String _besides(HubRepository repo, List<Reversal> ways) => {
  for (final way in ways)
    switch (way) {
      ReopenItem(:final scope, :final item) => reopenNote(repo, scope, item),
      UndoAnswer(kind: AnswerKind.project, :final answerId) => switch (repo
          .review
          .byId(answeredCandidateId(answerId))
          ?.duplicates
          .length) {
        final n? when n > 0 => 'まとめて決めた案$n件も、一緒に戻ります。',
        _ => '',
      },
      _ => '',
    },
}.join();

/// 元に戻すかを聞く。[before]と[after]は、聞く文の前と後に添える文。
Future<bool> _askBack(
  BuildContext context,
  HubRepository repo,
  List<Reversal> ways,
  String about, {
  String before = '',
  String after = '',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => HubAlertDialog(
        title: const Text('元に戻す'),
        onClose: () => Navigator.pop(dialog, false),
        content: SizedBox(
          width: 520,
          child: DialogScroll(
            child: Text(
              '${ways.length == 1 ? repo.reversalName(ways.single) ?? about : about}\n\n'
              '$before${reversalWords(repo, ways, about)}よう依頼しますか。${_besides(repo, ways)}$after',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('やめる'),
          ),
          FilledButton(
            key: const Key('undo-reopen'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('戻す'),
          ),
        ],
      ),
    ) ??
    false;

/// まとめて送った結果を案内する。全部送れたら[done]と「取り消す」、送れなかったものがあれば、その件数と理由を添える。
/// [undoneEach]は、取り消せた依頼ごとに行うこと（[requestNotice]と同じ）。
void bulkNotice(
  BuildContext context,
  HubController c,
  BulkResult<Object?> result,
  String done, {
  String? reported,
  void Function(String requestId)? undoneEach,
}) {
  final BulkResult(:requests, :changed, :unsure, :left) = result;
  final problems = [
    if (changed > 0) '見ている間に変わった$changed件は、送っていません。',
    for (final MapEntry(key: why, value: n) in result.held.entries)
      '$n件は、送っていません。$why',
    for (final MapEntry(key: why, value: n) in result.failures.entries)
      '$n件は送れませんでした（$why）。',
    if (unsure > 0) '$unsure件は、保存できたか確かめられません。「反映待ち」で確かめてください。',
    if (left > 0) '残りの$left件は、まだ送っていません。',
  ].join();
  if (requests.isEmpty) {
    notice(
      context,
      // 1つの依頼だけを送って、保存できたか確かめられなかったとき。
      unsure > 0 && result.skipped + result.failed + left == 0
          ? unsavedNotice
          : problems.isEmpty
          ? '一覧が変わったため、送っていません。'
          : problems,
    );
    return;
  }
  requestNotice(
    context,
    c,
    requests.first,
    problems.isEmpty
        ? done
        : '${max(result.saved, result.sent.length)}件を送りました。$problems',
    also: requests.sublist(1),
    reported: reported,
    undoneEach: undoneEach,
  );
}

/// 読み違いなどとして外した項目を戻すときに、一緒に元へ戻ること（読み直し・関連の変更）。ほかの項目では空。
String reopenNote(HubRepository repo, String scope, NowItemRef item) =>
    switch (item.exclusionReason) {
      'misread' => '「読み違い」として外したときの、メモの読み直しも元に戻ります。',
      'wrong-project'
          when scope != unassignedScope &&
              !repo.itemOwnedByProject(scope, item) =>
        '「別のプロジェクトの話」として外したときの、メモの読み直しと、このプロジェクトとの関連の変更も元に戻ります。',
      _ => '',
    };
