import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../storage/capture_service.dart'
    show RequestTakenError, WithdrawUnsureError;
import '../storage/draft_store.dart' show DraftStore;
import 'labels.dart' show intakeParts;
import 'notice.dart';
import 'parts.dart';
import 'undo.dart';

/// 依頼を消す操作の名前。受け付けられなかった依頼は、もう効いていないので、取り消すのではなく「片付ける」。
String withdrawVerb(IntakeStatus status) => _refused(status) ? '片付ける' : '取り消す';
bool _refused(IntakeStatus status) => status.state == 'rejected';

/// この端末が保存した、まだ受け取られていない（または、受け付けられなかった）依頼を1件取り消す。取り消せたらtrue。
///
/// 書いた文ごと消える依頼（[IntakeStatus.written]）は、確かめてから消す。印や日付だけの依頼は、同じ操作をやり直せるので、すぐに消す。
/// [undone]は、取り消せた後に行うこと（[Undone]）。渡したときは、失うものがないので、確かめない。
/// [keeps]は、[undone]で書いた文を戻せる依頼。渡さなければ、全部を戻せる。
///
/// 取り消すと行が消え、押したときの部品もなくなる。確かめる画面と案内は、アプリの土台の文脈で出す。
Future<bool> withdrawOne(
  BuildContext context,
  HubController c,
  IntakeStatus status, {
  Undone? undone,
}) => _withdraw(
  context,
  c,
  [status],
  status.title,
  short: intakeParts(status).text,
  undone: undone,
);

/// 1つの答えで送った依頼のうち、まだ受け取られていないもの（[requests]）を、まとめて取り消す。全部取り消せたらtrue。
/// [about]は、何についての答えか。[sent]は、その答えで送った件数（先に受け取られた分があれば、残ることを伝える）。
/// [undoneEach]は、取り消せた依頼ごとに行うこと（`requestNotice`の`undoneEach`と同じ）。
Future<bool> withdrawAll(
  BuildContext context,
  HubController c,
  List<IntakeStatus> requests,
  String about, {
  required int sent,
  Undone? undone,
  Set<String>? keeps,
  void Function(String requestId)? undoneEach,
}) => _withdraw(
  context,
  c,
  requests,
  about,
  short: about,
  sent: sent,
  undone: undone,
  keeps: keeps,
  undoneEach: undoneEach,
);

/// 受け付けられなかった依頼[requests]に、「書き直す」で書いた、まだ保存できていない文が端末に残っているか。
Future<bool> _rewriting(HubController c, List<IntakeStatus> requests) async {
  for (final status in requests) {
    final key = c.draftKey(refused: status.id);
    if (key == null) continue;
    for (final slot in [key, DraftStore.sideKey(key)]) {
      final draft = await c.drafts.read(slot);
      if (draft == null || draft.text.isEmpty) continue;
      final op = draft.operationId;
      if (op == null || await c.operationState(op) != 'saved') return true;
    }
  }
  return false;
}

Future<bool> _withdraw(
  BuildContext context,
  HubController c,
  List<IntakeStatus> requests,
  String about, {
  required String short,
  int? sent,
  Undone? undone,
  Set<String>? keeps,
  void Function(String requestId)? undoneEach,
}) => c.holdRewrites(() async {
  final root = Navigator.of(context, rootNavigator: true).context;
  final vault = c.location?.identity;
  final refused = requests.every(_refused);
  // 取り消すと消える、書いた文のある依頼（戻せる文は除く）。
  bool kept(IntakeStatus s) =>
      undone != null && (keeps?.contains(s.id) ?? true);
  final lost = [
    for (final s in requests)
      if (s.written && !kept(s)) s,
  ];
  if (lost.isNotEmpty) {
    // 書き直しかけの文は、前の依頼と一緒に消える。
    final rewriting = refused && await _rewriting(c, requests);
    if (!root.mounted) return false;
    final yes = await showDialog<bool>(
      context: root,
      builder: (dialog) => HubAlertDialog(
        title: Text(refused ? '片付けますか' : '取り消しますか'),
        onClose: () => Navigator.pop(dialog, false),
        content: SizedBox(
          width: 520,
          child: DialogScroll(
            child: Text(
              refused
                  ? '$about\n\nこの依頼は、受け付けられませんでした。片付けると、書いた文や添えたファイルも消えます。'
                        '${rewriting ? '「書き直す」で書きかけた文も消えます。' : ''}'
                  : '$about\n\n${undone == null ? '書いた文や添えたファイルも消えます。' : '続けて送った次の文は、取り消すと消えます。\n${lost.map((s) => '・${clip(intakeParts(s).text, 80)}').join('\n')}\n\n'}先にMac miniが受け取っていたときは取り消せず、「反映待ち」でお知らせします。',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('やめる'),
          ),
          FilledButton(
            key: const Key('confirm-action'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(refused ? '片付ける' : '取り消す'),
          ),
        ],
      ),
    );
    if (yes != true || !root.mounted) return false;
  }
  // 自動の読み込みなどと重なったら、終わるのを待ってから取り消す。
  await c.whenIdle();
  if (!root.mounted || vaultSwitched(root, c, vault)) return false;
  final failures = <String, Object>{}, gone = <IntakeStatus>[];
  var back = false;
  WithdrawUnsureError? maybe;
  String? words;
  await c.withdrawRequests(
    [for (final s in requests) s.id],
    each: (id, failure) async {
      final status = requests.firstWhere((s) => s.id == id);
      if (failure is WithdrawUnsureError) {
        maybe ??= failure;
      } else if (failure != null) {
        failures[id] = failure;
        return true;
      } else {
        gone.add(status);
      }
      // 消したか、消えたかもしれない文は、一緒に送ったほかの依頼を取り消せなくても戻す。取り消した後の読み直しは待たない（待つ間に
      // アプリが終わっても、残っているように）。
      if (!back && kept(status)) {
        back = true;
        words = await undone!();
      }
      return true;
    },
  );
  // 選んでいた印などは、読み直して一覧に戻った行に付ける。
  if (undoneEach != null) gone.map((s) => s.id).forEach(undoneEach);
  final unsure = maybe, restored = words;
  if (!root.mounted) return failures.isEmpty && unsure == null;
  final done = gone.fold(0, (n, s) => n + s.count),
      all = sent ?? requests.fold<int>(0, (n, s) => n + s.count);
  // 取り消せていれば（消えたかもしれないときも）、読み直しの間にVaultが切り替わっていても、そう知らせる。
  if (failures.isEmpty && unsure == null) {
    notice(
      root,
      done < all
          ? '$all件のうち$done件だけを取り消しました。${restored ?? ''}残りは、Mac miniが既に受け取っています。'
          : restored != null
          ? undoneNotice(restored, switched: c.location?.identity != vault)
          // どれを取り消したのかが分かるように、名前を入れる。
          : '${quoted(short)}を${refused ? '片付けました' : '取り消しました'}。',
    );
    return true;
  }
  String why(Object failure) => failure is RequestTakenError
      ? takenNotice
      : HubController.message(failure);
  if (unsure != null) {
    notice(
      root,
      unsureNotice(
        unsure,
        restored,
        taken: failures.isEmpty ? null : why(worstFailure(failures).$2),
        switched: c.location?.identity != vault,
      ),
    );
    return false;
  }
  if (vaultSwitched(root, c, vault)) return false;
  // Mac miniが先に受け取っていても、戻す方法のある答えなら、元に戻すかを聞く。
  if (await afterTaken(
    root,
    c,
    failures,
    about: short,
    vault: vault,
    withdrawn: done,
    restored: restored,
  )) {
    return false;
  }
  if (!root.mounted) return false;
  final reason = why(worstFailure(failures).$2);
  notice(
    root,
    done == 0 ? reason : '$all件のうち$done件だけを取り消しました。${restored ?? ''}$reason',
  );
  return false;
});
