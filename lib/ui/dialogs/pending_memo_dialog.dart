import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../labels.dart';
import '../markdown_view.dart';
import '../parts.dart';
import '../save_checks.dart' show NoticeBox;

/// 反映待ちのメモで選んだ操作。
enum PendingMemoChoice { edit, withdraw }

/// 反映待ちのメモ（まだ原文が届いていない保存済みの依頼）の本文と、今の段階を示すダイアログ。
/// 「編集」「取り下げる」を選ぶと[PendingMemoChoice]で閉じる（操作は呼び出し元が行う）。
class PendingMemoDialog extends StatelessWidget {
  const PendingMemoDialog({
    super.key,
    required this.controller,
    required this.memo,
  });
  final HubController controller;
  final HubRecord memo;

  /// 開いている間に自動の読み込みで段階が進むことがあるため、今の読み込みから引き直す。
  String _stage(IntakeStatus? status, bool pending) => pending
      ? status?.state == 'accepted'
            ? 'Mac miniが受け取りました。原文の同期が終わると、記録として開けます。'
            : 'この端末に保存済みです。Mac miniが受け取ると、記録として開けます。'
      : status == null
      ? 'この依頼は見当たりません。取り下げたか、片付けられた可能性があります。'
      : 'もう反映待ちではありません（${intakeStateLabel(status.state)}）。閉じて一覧から開き直してください。';

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final theme = Theme.of(context), repo = controller.repository;
      final status = repo?.intake
          .where((s) => s.id == memo.sourceId)
          .firstOrNull;
      final pending =
          repo?.pendingMemos.any((r) => r.sourceId == memo.sourceId) ?? false;
      return HubAlertDialog(
        key: const Key('pending-memo-dialog'),
        title: const Text('反映待ちのメモ'),
        onClose: () => Navigator.pop(context),
        content: SizedBox(
          width: 560,
          child: DialogScroll(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                NoticeBox(_stage(status, pending)),
                const SizedBox(height: 12),
                Text(
                  [
                    originLabel(memo.origin),
                    ?pendingKindLabel(memo),
                    recordWhen(memo),
                  ].join(' · '),
                  style: theme.textTheme.bodySmall,
                ),
                if (memo.metadata.containsKey('attachment'))
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'ファイルを添えたメモは、Mac miniが受け取ってから編集できます。',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                const SizedBox(height: 12),
                SafeMarkdown(
                  text: memo.body,
                  sourcePath: memo.path,
                  controller: controller,
                  onRecord: (_) {},
                  links: false,
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (pending && status != null && controller.canWithdraw(status))
            TextButton(
              key: const Key('pending-memo-withdraw'),
              onPressed: controller.saving || controller.loading
                  ? null
                  : () => Navigator.pop(context, PendingMemoChoice.withdraw),
              child: const Text('取り下げる'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('閉じる'),
          ),
          if (pending && controller.canEditPending(memo))
            FilledButton(
              key: const Key('pending-memo-edit'),
              onPressed: controller.saving || controller.loading
                  ? null
                  : () => Navigator.pop(context, PendingMemoChoice.edit),
              child: const Text('編集'),
            ),
        ],
      );
    },
  );
}
