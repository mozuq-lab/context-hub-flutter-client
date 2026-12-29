import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import '../storage/capture_service.dart' show RequestTakenError;
import 'notice.dart';
import 'parts.dart';
import 'undo.dart';

/// この端末が保存した、まだ受け取られていない依頼を1件取り消す。
///
/// 書いた文ごと消える依頼（[IntakeStatus.written]）は、確かめてから消す。印や日付だけの依頼は、同じ操作をやり直せるので、すぐに消す。
/// [listed]は「保存と反映」の画面から押したとき。いつも確かめ、その画面の言葉（取り下げる）で聞く。
///
/// 取り消すと行が消え、押したときの部品もなくなる。確かめる画面と案内は、アプリの土台の文脈で出す。
Future<void> withdrawOne(
  BuildContext context,
  HubController c,
  IntakeStatus status, {
  bool listed = false,
}) => c.holdRewrites(() async {
  final root = Navigator.of(context, rootNavigator: true).context;
  final vault = c.location?.identity;
  if (listed || status.written) {
    final yes = await showDialog<bool>(
      context: root,
      builder: (dialog) => HubAlertDialog(
        title: Text(listed ? '依頼を取り下げる' : '取り消しますか'),
        onClose: () => Navigator.pop(dialog, false),
        content: SizedBox(
          width: 520,
          child: Text(
            listed
                ? '${status.title}\n\nこの端末が保存した依頼のファイル（添えたファイルを含む）を消します。同期で削除がMac miniへ伝わる前に受け付けられた場合は取り下げは間に合わず、「取り下げた依頼」にそう示します。'
                : '${status.title}\n\n書いた文や添えたファイルも消えます。先にMac miniが受け取っていたときは取り消せず、「保存と反映」にそう示します。',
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
            child: Text(listed ? '取り下げる' : '取り消す'),
          ),
        ],
      ),
    );
    if (yes != true || !root.mounted) return;
  }
  try {
    // 自動の読み込みなどと重なったら、終わるのを待ってから取り消す。
    await c.whenIdle();
    if (!root.mounted || vaultSwitched(root, c, vault)) return;
    await c.withdrawRequest(status.id);
    if (!root.mounted || vaultSwitched(root, c, vault)) return;
    notice(root, listed ? '依頼を取り下げました。' : '取り消しました。');
  } catch (e) {
    if (!root.mounted || vaultSwitched(root, c, vault)) return;
    notice(
      root,
      e is RequestTakenError && !listed
          ? takenNotice
          : HubController.message(e),
    );
  }
});
