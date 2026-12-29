import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../notice.dart';
import '../undo.dart';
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
    final tag = item.key.substring(0, 12),
            // 完了・解決や連絡待ちの変更を依頼済みなら、ここからは操作しない（行の表示が反映待ちを示す）。
            reported =
            repo.itemRequestIdFor(item.key) != null ||
            repo.waitRequestIdFor(item.key) != null,
        verb = item.section == 'next' ? '完了にする' : '決まったことにする',
        merged = project?.merged ?? false,
            // 定例は「片付いた」で今の回を完了にする（完了・解決にすると定例そのものが終わるため）。回を片付けられないときは出さない。
            rounds =
            item.repeating &&
            canCompleteRound(item, unassigned: project == null);
    return askBox(
      key: Key('wait-reply-$tag'),
      title: '返事が来たかも（名前と項目の言葉が出たメモ・未確認）',
      quote: reply.excerpt,
      quoteKey: Key('wait-reply-excerpt-$tag'),
      memo: repo.inputRecord(reply.inputId),
      memoKey: Key('wait-reply-memo-$tag'),
      on: reply.on,
      answers: [
        if (!reported && !merged) ...[
          HubLink(
            '返事が来た（返事待ちを外す）',
            key: Key('wait-reply-unwait-$tag'),
            onPressed: busy ? null : () => unwaitItem(scope, item),
          ),
          if (rounds)
            HubLink(
              '片付いた（${occurrenceActionLabels['done']}）',
              key: Key('wait-reply-resolve-$tag'),
              onPressed: busy ? null : () => completeRound(scope, item, 'done'),
            )
          else if (!item.repeating)
            HubLink(
              '片付いた（$verb）',
              key: Key('wait-reply-resolve-$tag'),
              onPressed: busy
                  ? null
                  : () => project == null
                        ? reportUnassigned(item, 'resolve')
                        : reportItem(project, item, 'resolve'),
            ),
          if (repo.intakeFeatures.waitReplies)
            HubLink(
              '返事ではない',
              key: Key('wait-reply-dismiss-$tag'),
              semanticLabel: 'このメモは、返事ではない',
              onPressed: busy
                  ? null
                  : () => dismissWaitReply(scope, item, reply),
            ),
        ],
      ],
    );
  }

  /// 「返事が来たかも」が違うときに、そのメモからの候補を見送る。返事待ちの印はそのままで、別のメモが来れば、また候補に出る。
  Future<void> dismissWaitReply(
    String scope,
    NowItemRef item,
    WaitReply reply,
  ) async {
    if (c.confirmComplete &&
        (!await confirmAction(
              '「返事が来たかも」の候補から外す',
              '${item.shown}\n\n${reply.on}のメモ: 「${reply.excerpt}」\n\nこのメモは返事ではないとして、候補から外すよう依頼します。返事待ちの印はそのままです。',
              '返事ではない',
            ) ||
            !mounted)) {
      return;
    }
    try {
      final result = await c.requestWaitReplyDismiss(
        scope,
        item.key,
        reply.inputId,
      );
      if (mounted) {
        requestNotice(context, c, result, 'このメモを、返事の候補から外しました。返事待ちは続きます。');
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }
}
