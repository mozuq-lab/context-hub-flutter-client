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
/// [listed]は「反映待ち」の画面から押したとき。いつも確かめる。
/// [kept]は、書いた文を呼び出し元が書きかけに戻すときの案内（失うものがないので、確かめない）。
///
/// 取り消すと行が消え、押したときの部品もなくなる。確かめる画面と案内は、アプリの土台の文脈で出す。
Future<void> withdrawOne(
  BuildContext context,
  HubController c,
  IntakeStatus status, {
  bool listed = false,
  String? kept,
}) => _withdraw(context, c, [status], status.title, listed: listed, kept: kept);

/// 1つの答えで送った依頼（[requests]）を、まとめて取り消す。[about]は、何についての依頼か。
Future<void> withdrawAll(
  BuildContext context,
  HubController c,
  List<IntakeStatus> requests,
  String about,
) => _withdraw(context, c, requests, about, listed: false);

Future<void> _withdraw(
  BuildContext context,
  HubController c,
  List<IntakeStatus> requests,
  String about, {
  required bool listed,
  String? kept,
}) => c.holdRewrites(() async {
  final root = Navigator.of(context, rootNavigator: true).context;
  final vault = c.location?.identity;
  if (listed || kept == null && requests.any((s) => s.written)) {
    final yes = await showDialog<bool>(
      context: root,
      builder: (dialog) => HubAlertDialog(
        title: const Text('取り消しますか'),
        onClose: () => Navigator.pop(dialog, false),
        content: SizedBox(
          width: 520,
          child: Text(
            listed
                ? '$about\n\nこの端末が保存した依頼のファイル（添えたファイルを含む）を消します。同期で削除がMac miniへ伝わる前に受け付けられた場合は間に合わず、「取り消した依頼」にそう示します。'
                : '$about\n\n書いた文や添えたファイルも消えます。先にMac miniが受け取っていたときは取り消せず、「反映待ち」にそう示します。',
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
            child: const Text('取り消す'),
          ),
        ],
      ),
    );
    if (yes != true || !root.mounted) return;
  }
  // 自動の読み込みなどと重なったら、終わるのを待ってから取り消す。
  await c.whenIdle();
  var done = 0;
  Object? failure;
  for (final status in requests) {
    if (!root.mounted || vaultSwitched(root, c, vault)) return;
    try {
      await c.withdrawRequest(status.id);
      done++;
    } catch (e) {
      failure ??= e;
    }
  }
  if (!root.mounted || vaultSwitched(root, c, vault)) return;
  if (failure == null) {
    notice(root, '取り消しました。${kept ?? ''}');
    return;
  }
  final reason = failure is RequestTakenError && !listed
      ? takenNotice
      : HubController.message(failure);
  notice(
    root,
    done == 0 ? reason : '${requests.length}件のうち$done件だけを取り消しました。$reason',
  );
});
