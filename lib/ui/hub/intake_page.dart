import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/reflection.dart';
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../labels.dart';
import '../parts.dart';
import '../undo.dart';
import '../withdraw.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// 「反映待ち」の画面（この端末から保存した依頼の状況と、取り消し）。
extension HubIntake on HubViewState {
  /// この端末が保存した、まだ受け付けられていない依頼を、確かめてから取り下げる。
  Future<void> withdrawRequest(IntakeStatus status) =>
      withdrawOne(context, c, status, listed: true);

  /// 保存できていない操作（Inputに依頼のファイルがないと確かめられたもの）を破棄する。
  Future<void> discardPending(CaptureResult result) async {
    final preference = c.preferenceRequest(result),
        resent = preference && c.preferenceSyncEnabled,
        draft = await c.drafts.ofOperation(result.operationId),
        left = switch (draft) {
          null => '',
          (text: false, kind: _) => '書いた文は、この端末に残っていません。',
          (text: true, kind: 'memo') => '書いた文は、「書く」に残っています。',
          (text: true, kind: 'refused') => '書き直した文は、「確認」の「書き直す」に残っています。',
          _ => '書いた文は残っています。同じところをもう一度開くと、続きから書けます。',
        };
    if (!mounted ||
        !await confirmAction(
          '保存できていない操作を破棄する',
          '${pendingLabel(result)}\n\n${unsavedReason(result)}\n\n'
              '${resent
                  ? '好みや今日の3つをほかの端末とそろえる依頼なので、破棄すると、アプリがあとで送り直します。'
                  : preference
                  ? '好みや今日の3つをほかの端末とそろえる依頼です。そろえるのはやめているので、破棄しても送り直しません。'
                  : '破棄すると、ほかの操作をまた保存できるようになります。'}破棄で変わるのはこの端末の記録だけで、Vaultのファイルは消しません。'
              '${preference ? '' : '同じ内容は、もう一度操作して送り直してください。$left${c.restoresAction(result.operationId) ? '保存できていなかった次の一手は「次の一手を足す」に残っています。' : ''}'}',
          '破棄する',
        ) ||
        !mounted) {
      return;
    }
    try {
      await c.discardPending(result.operationId);
      told.say(
        resent
            ? '操作を破棄しました。アプリがあとで送り直します。'
            : preference
            ? '操作を破棄しました。'
            : '操作を破棄しました。必要なら、もう一度操作してください。',
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// 保存できていない操作を破棄すると、どうなるか。
  String _discarding(CaptureResult result) => !c.preferenceRequest(result)
      ? '破棄すると、ほかの操作をまた保存できるようになり、同じ内容を送り直せます。'
      : '好みや今日の3つをほかの端末とそろえる依頼です。残っていても、ほかの操作は保存できます。'
            '${c.preferenceSyncEnabled ? '破棄すると、アプリがあとで送り直します。' : 'そろえるのはやめているので、破棄しても送り直しません。'}';

  /// 保存を確かめていない操作の見出し（操作した日時と受付ID）。
  String pendingLabel(CaptureResult result) => [
    if (result.occurredAt case final at?) '${timeLabel(at.toLocal())}の操作',
    result.requestId,
  ].join(' · ');

  /// 「送ったものの一覧」。この端末から保存した依頼と、本体での受付・反映の状況。
  List<Widget> intakeView() {
    final children = <Widget>[];
    children.add(
      title(
        '送ったものの一覧',
        'この端末で保存したものが、Mac miniに受け取られ、反映されるまでを示します。同期の後に読み直すと進みます。',
      ),
    );
    // 本体が古い依頼を自動でまとめる設定なら、一覧から消えることを先に知らせる。
    if (repo.intakeFeatures.archiveAfterDays case final days?) {
      children.add(
        emptyText(
          context,
          key: const Key('intake-archive-note'),
          'Mac miniは、受け取ってから$days日を過ぎた依頼をまとめて片付けます（アプリが読むファイルを増やしすぎないため）。片付けた依頼はこの一覧から消えますが、反映した内容は残ります。',
        ),
      );
    }
    for (final result in c.pending) {
      final confirm = TextButton(
        onPressed: c.saving
            ? null
            : () async {
                try {
                  final r = await c.confirm(result.operationId);
                  told.say(
                    r.saved
                        ? 'この端末に保存されています'
                        : r.missing
                        ? 'Inputに依頼のファイルがありません。この操作を破棄すると、送り直せます。'
                        : 'まだ保存を確かめられません。少し待ってから、もう一度「同じ操作を確認」を押してください。',
                  );
                } catch (e) {
                  tellFailure(e);
                }
              },
        child: const Text('同じ操作を確認'),
      );
      children.add(
        Card(
          child: result.missing
              // 依頼のファイルがないと確かめられた操作は、確認を繰り返しても進まないので、破棄できるようにする。
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '保存できていない操作',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${pendingLabel(result)}\n'
                        '${unsavedReason(result)}'
                        '${_discarding(result)}',
                        key: Key('pending-missing-${result.requestId}'),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 2,
                          children: [
                            confirm,
                            TextButton(
                              key: Key('pending-discard-${result.requestId}'),
                              onPressed: c.saving
                                  ? null
                                  : () => discardPending(result),
                              child: const Text('この操作を破棄する'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : ListTile(
                  title: const Text('保存を確かめていない操作'),
                  subtitle: Text(pendingLabel(result)),
                  trailing: confirm,
                ),
        ),
      );
    }
    if (repo.intake.isEmpty &&
        c.pending.isEmpty &&
        c.withdrawnRequests.isEmpty) {
      children.add(emptyText(context, 'この端末から保存したものはありません。'));
    }
    if (repo.intake.isNotEmpty) {
      children.add(
        groupCard([
          for (final status in sentRequests(repo))
            ListTile(
              title: Text(intakeStatusLabel(status)),
              subtitle: Text(
                [
                  status.title,
                  timeLabel(status.at),
                  if (status.detail.isNotEmpty) status.detail,
                  ?intakeNextStep(
                    status,
                    removable: c.canWithdraw(status),
                    reread: repo.intakeFeatures.organizeRetry,
                  ),
                ].join('\n'),
                style: const TextStyle(height: 1.7),
              ),
              // この端末が保存し、まだ受け付けられていない依頼は取り下げられる。受け取られた答えは、逆の依頼で元に戻せる
              // （どの端末から送ったものでも）。
              trailing: c.canWithdraw(status)
                  ? TextButton(
                      key: Key('withdraw-${status.id}'),
                      onPressed: c.saving || c.loading
                          ? null
                          : () => withdrawRequest(status),
                      child: Text(withdrawVerb(status)),
                    )
                  : repo.reversalOf(status.id)?.state == ReversalState.ready
                  ? TextButton(
                      key: Key('reverse-${status.id}'),
                      onPressed: c.saving || c.loading
                          ? null
                          : () => reverseAnswer(
                              context,
                              c,
                              [status.id],
                              intakeParts(status).text,
                              vault: c.location?.identity,
                            ),
                      child: const Text('元に戻す'),
                    )
                  : null,
              onTap: () {
                showDialog<void>(
                  context: context,
                  // 閉じるときは、ダイアログ自身のcontextで閉じる。画面のcontextで閉じると、
                  // 本文の領域のNavigatorから一覧の画面を外してしまい、ダイアログは残る。
                  builder: (dialog) => HubAlertDialog(
                    title: Text(intakeStatusLabel(status)),
                    onClose: () => Navigator.pop(dialog),
                    // 題には初めの40〜60字しか入らないので、書いた文は、ここで全部を読めるようにする。
                    content: DialogScroll(
                      child: SelectableText(
                        [
                          if (repo.sentWords(status) case final words
                              when words.isNotEmpty)
                            '$words\n',
                          if (status.detail.isNotEmpty) status.detail,
                          status.id,
                        ].join('\n'),
                        key: const Key('intake-detail'),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(dialog),
                        child: const Text('閉じる'),
                      ),
                    ],
                  ),
                );
              },
            ),
        ]),
      );
    }
    // この端末で取り下げた依頼。受付の記録が後から届いたら、間に合わなかったと示す。
    if (c.withdrawnRequests.isNotEmpty) {
      children.add(
        sectionHeading(
          '取り消した依頼',
          key: const Key('intake-withdrawn'),
          note:
              'この端末で取り消した依頼です（$withdrawnKeepDays日間示します）。Mac miniへ削除が伝わる前に受け付けられた場合は「間に合いませんでした」と示します。',
        ),
      );
      children.add(
        groupCard([
          for (final w in c.withdrawnRequests.reversed) _withdrawn(w),
        ]),
      );
    }
    return children;
  }

  /// この端末で取り消した依頼の1行。間に合わなかった答えは、受け取られた後の戻し方があれば、ここから戻せる。
  Widget _withdrawn(WithdrawnRequest w) {
    final late = c.withdrawnTooLate(w),
        way = late ? repo.reversalOf(w.requestId)?.state : null;
    return ListTile(
      key: Key('withdrawn-${w.requestId}'),
      title: Text(
        late
            ? '取り消しが間に合いませんでした'
            : repo.snapshot.files.containsKey('Input/${w.requestId}.md')
            ? '取り消し中（依頼のファイルが残っています）'
            : '取り消しました',
      ),
      subtitle: Text(
        [
          w.title,
          '${timeLabel(w.at)}に取り消し',
          if (late)
            'Mac miniが先に受け取りました。${switch (way) {
              ReversalState.waiting => '反映されると、ここから元に戻せます。',
              ReversalState.ready => '「元に戻す」で、送る前に戻せます。',
              ReversalState.sent => '元に戻す依頼を送ってあります（反映待ち）。',
              ReversalState.back => 'いまは、もう元に戻っています。',
              _ => '編集・元に戻す・外すなど、その依頼に合う逆の操作をしてください。',
            }}',
        ].join('\n'),
        style: const TextStyle(height: 1.7),
      ),
      trailing: way == ReversalState.ready
          ? TextButton(
              key: Key('reverse-${w.requestId}'),
              onPressed: c.saving || c.loading
                  ? null
                  : () => reverseAnswer(
                      context,
                      c,
                      [w.requestId],
                      titleParts(w.title).text,
                      vault: c.location?.identity,
                    ),
              child: const Text('元に戻す'),
            )
          : null,
    );
  }
}
