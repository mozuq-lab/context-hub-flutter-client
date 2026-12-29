import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/models.dart';
import 'notice.dart';
import 'parts.dart';

/// この端末が保存した、まだ受け取られていない依頼を1件取り消す。
///
/// 書いた文ごと消える依頼（[IntakeStatus.written]）は、確かめてから消す。印や期日の依頼は、同じ操作をやり直せるので、すぐに消す。
/// [ask]を渡すと、どちらの扱いにするかを決められる。
Future<void> withdrawOne(
  BuildContext context,
  HubController c,
  IntakeStatus status, {
  bool? ask,
}) => c.holdRewrites(() async {
  if (ask ?? status.written) {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => HubAlertDialog(
        title: const Text('依頼を取り下げる'),
        onClose: () => Navigator.pop(dialog, false),
        content: SizedBox(
          width: 520,
          child: Text(
            '${status.title}\n\nこの端末が保存した依頼のファイル（添えたファイルを含む）を消します。同期で削除がMac miniへ伝わる前に受け付けられた場合は取り下げは間に合わず、「取り下げた依頼」にそう示します。',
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
            child: const Text('取り下げる'),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
  }
  try {
    await c.whenIdle();
    await c.withdrawRequest(status.id);
    if (context.mounted) notice(context, '依頼を取り下げました。');
  } catch (e) {
    if (context.mounted) notice(context, HubController.message(e));
  }
});
