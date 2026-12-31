import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import '../storage/capture_service.dart'
    show RequestTakenError, WithdrawUnsureError;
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
/// [listed]は「送ったものの一覧」から押したとき。いつも確かめる。
/// [undone]は、取り消せた後に行うこと（[Undone]）。渡したときは、失うものがないので、確かめない。
/// [keeps]は、[undone]で書いた文を戻せる依頼。渡さなければ、全部を戻せる。
///
/// 取り消すと行が消え、押したときの部品もなくなる。確かめる画面と案内は、アプリの土台の文脈で出す。
Future<bool> withdrawOne(
  BuildContext context,
  HubController c,
  IntakeStatus status, {
  bool listed = false,
  Undone? undone,
}) => _withdraw(
  context,
  c,
  [status],
  status.title,
  short: intakeParts(status).text,
  listed: listed,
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
  listed: false,
  sent: sent,
  undone: undone,
  keeps: keeps,
  undoneEach: undoneEach,
);

/// 受け付けられなかった依頼[requests]に、「書き直す」で書いた、まだ保存できていない文が端末に残っているか。
Future<bool> _rewriting(HubController c, List<IntakeStatus> requests) async {
  for (final status in requests) {
    final key = c.draftKey(refused: status.id),
        draft = key == null ? null : await c.drafts.read(key);
    if (draft == null || draft.text.isEmpty) continue;
    final op = draft.operationId;
    if (op == null || await c.operationState(op) != 'saved') return true;
  }
  return false;
}

Future<bool> _withdraw(
  BuildContext context,
  HubController c,
  List<IntakeStatus> requests,
  String about, {
  required String short,
  required bool listed,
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
  if (listed || lost.isNotEmpty) {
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
                  : listed
                  ? '$about\n\nこの端末が保存した依頼のファイル（添えたファイルを含む）を消します。同期で削除がMac miniへ伝わる前に受け付けられた場合は間に合わず、「取り消した依頼」にそう示します。'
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
  final failures = <String, Object>{};
  var done = 0, back = false;
  WithdrawUnsureError? unsure;
  String? restored;
  for (final status in requests) {
    if (!root.mounted || vaultSwitched(root, c, vault)) return false;
    try {
      await c.withdrawRequest(status.id);
      done += status.count;
      undoneEach?.call(status.id);
    } on WithdrawUnsureError catch (e) {
      unsure ??= e;
    } catch (e) {
      failures[status.id] = e;
      continue;
    }
    // 消したか、消えたかもしれない文は、一緒に送ったほかの依頼を取り消せなくても、その間にVaultが切り替わっていても戻す。
    if (!back && kept(status)) {
      back = true;
      restored = await undone!();
    }
  }
  if (!root.mounted) return failures.isEmpty && unsure == null;
  final all = sent ?? requests.fold<int>(0, (n, s) => n + s.count);
  // 取り消せていれば（消えたかもしれないときも）、読み直しの間にVaultが切り替わっていても、そう知らせる。
  if (failures.isEmpty && unsure == null) {
    notice(
      root,
      done < all
          ? '$all件のうち$done件だけを取り消しました。${restored ?? ''}残りは、Mac miniが既に受け取っています。'
          : restored != null
          ? undoneNotice(restored)
          // どれを取り消したのかが分かるように、名前を入れる。
          : '${quoted(short)}を${refused ? '片付けました' : '取り消しました'}。',
    );
    return true;
  }
  String why(Object failure) => failure is RequestTakenError && !listed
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
    done == 0
        ? reason
        : '$all件のうち$done件だけを取り消しました。${restored ?? ''}$reason',
  );
  return false;
});
