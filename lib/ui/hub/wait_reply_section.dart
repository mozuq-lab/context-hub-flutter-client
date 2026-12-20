import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../notice.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'unassigned_section.dart';

/// 連絡待ちの「返事が来たかも」（本体がモデルを使わずに、頼んだ日より後のメモに相手の名前と項目の語が出たものを拾う）。
/// 連絡待ちの行の下に根拠のメモと3つの操作（連絡待ちを外す・完了/解決・違う）を出す。判定は文字列の一致だけなので、
/// 自動では何も変えず、本人が選ぶ。
extension HubWaitReplies on HubViewState {
  /// 連絡待ちの行の下に出す「返事が来たかも」。候補がなければ何も出さない。
  /// [project]はプロジェクトの項目のときだけ渡す（プロジェクト未定の行はnull）。
  Widget waitReplyBox(HubProject? project, NowItemRef item) {
    final scope = project?.id ?? unassignedScope;
    final reply = repo.waitReplyFor(scope, item);
    if (reply == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme,
        memo = repo.inputRecord(reply.inputId),
        tag = item.key.substring(0, 12),
            // 完了・解決や連絡待ちの変更を依頼済みなら、ここからは操作しない（行の表示が反映待ちを示す）。
            reported =
            repo.itemRequestIdFor(item.key) != null ||
            repo.waitRequestIdFor(item.key) != null,
        verb = item.section == 'next' ? '完了にする' : '解決にする',
        merged = project?.merged ?? false,
            // 定例は「片付いた」で今の回を完了にする（完了・解決にすると定例そのものが終わるため）。回を片付けられないときは出さない。
            rounds =
            item.repeating &&
            canCompleteRound(item, unassigned: project == null);
    return Container(
      key: Key('wait-reply-$tag'),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      decoration: BoxDecoration(
        color: scheme.tertiaryContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '返事が来たかも（名前と項目の言葉が出たメモ・未確認）',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: scheme.onTertiaryContainer,
            ),
          ),
          const SizedBox(height: 2),
          SelectableText(
            '${reply.on}のメモ「${reply.excerpt}」',
            key: Key('wait-reply-excerpt-$tag'),
            style: const TextStyle(fontSize: 13),
          ),
          Wrap(
            spacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (memo != null)
                TextButton.icon(
                  key: Key('wait-reply-memo-$tag'),
                  onPressed: () => open(memo.id),
                  icon: const Icon(Icons.article_outlined, size: 15),
                  label: Text(
                    memo.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (!reported && !merged) ...[
                TextButton(
                  key: Key('wait-reply-unwait-$tag'),
                  onPressed: busy ? null : () => unwaitItem(scope, item),
                  child: const Text('返事が来た（連絡待ちを外す）'),
                ),
                if (rounds)
                  TextButton(
                    key: Key('wait-reply-resolve-$tag'),
                    onPressed: busy
                        ? null
                        : () => completeRound(scope, item, 'done'),
                    child: Text('片付いた（${occurrenceActionLabels['done']}）'),
                  )
                else if (!item.repeating)
                  TextButton(
                    key: Key('wait-reply-resolve-$tag'),
                    onPressed: busy
                        ? null
                        : () => project == null
                              ? reportUnassigned(item, 'resolve')
                              : reportItem(project, item, 'resolve'),
                    child: Text('片付いた（$verb）'),
                  ),
                if (repo.intakeFeatures.waitReplies)
                  TextButton.icon(
                    key: Key('wait-reply-dismiss-$tag'),
                    onPressed: busy
                        ? null
                        : () => dismissWaitReply(scope, item, reply),
                    icon: const Icon(Icons.close, size: 15),
                    label: const Text('違う'),
                  ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// 「返事が来たかも」が違うときに、そのメモからの候補を見送る。連絡待ちの印はそのまま。
  Future<void> dismissWaitReply(
    String scope,
    NowItemRef item,
    WaitReply reply,
  ) async {
    if (!await confirmAction(
          '「返事が来たかも」を見送る',
          '${item.display}\n\n${reply.on}のメモ: 「${reply.excerpt}」\n\nこのメモは返事ではないとして、候補から外すよう依頼します。連絡待ちの印はそのままで、別のメモが来れば、また候補に出ます。',
          '違う',
        ) ||
        !mounted) {
      return;
    }
    try {
      final result = await c.requestWaitReplyDismiss(
        scope,
        item.key,
        reply.inputId,
      );
      if (mounted) {
        notice(
          context,
          result.saved
              ? '「違う」を保存しました。Mac miniで処理されると候補から外れます。'
              : '保存結果を確認できません。保存と反映から同じ操作を確認してください。',
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
