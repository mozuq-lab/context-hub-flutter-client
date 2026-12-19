import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/policies.dart';
import '../core/repository.dart';
import '../core/review_candidates.dart';
import 'notice.dart';
import 'parts.dart';
import 'review_view.dart';

/// 採用した方針がどこで使われるかの説明（確認待ちの画面とプロジェクトの画面でそろえる）。
const policyUseNote = 'AIがメモを整理するとき・質問に答えてまとめるとき・AI向けにコピーする資料に添えています。';

/// いま有効な方針1件の行。開くと採用履歴の詳細（見直し・適用停止）へ進む。
/// [place]は使う場所の表示（プロジェクトの画面では、場所が分かっているので出さない）。
Widget policyRow(
  BuildContext context,
  HubController c,
  ActivePolicy policy, {
  String? place,
}) {
  final review = c.review, item = review?.byId(policy.candidateId);
  final note = item == null || review == null
      ? ''
      : review.retirementRequestIdFor(item.id) != null
      ? '\n適用停止を依頼済み・Mac miniの判断待ち'
      : policyNote(review, item);
  return ListTile(
    key: Key('policy-${policy.id}'),
    title: Text(policy.claim, maxLines: 4, overflow: TextOverflow.ellipsis),
    subtitle: Text('${place == null ? '' : '$place · '}${policy.label}$note'),
    trailing: item == null ? null : const Icon(Icons.chevron_right),
    onTap: item == null
        ? null
        : () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ReviewDetail(
                controller: c,
                id: item.id,
                identity: c.location!.identity,
              ),
            ),
          ),
  );
}

/// 確認待ちの画面の「いま有効な方針」。共通の方針、プロジェクトごとの方針の順に並べる。
class ActivePoliciesSection extends StatelessWidget {
  const ActivePoliciesSection({super.key, required this.controller});
  final HubController controller;
  @override
  Widget build(BuildContext context) {
    final repo = controller.repository, policies = repo?.activePolicies;
    String titleOf(String id) => repo?.projects[id]?.title ?? id;
    final projects = [...?policies?.projects.keys]
      ..sort((a, b) => titleOf(a).compareTo(titleOf(b)));
    return Column(
      key: const Key('active-policies'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        sectionTitle(
          context,
          policies == null ? 'いま有効な方針' : 'いま有効な方針（${policies.count}件）',
          note: '採用した方針です。$policyUseNote',
        ),
        if (policies == null)
          Text(
            repo?.activePoliciesProblem ?? ActivePolicies.unreadPoliciesMessage,
            key: const Key('active-policies-unread'),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (policies.count == 0)
          Text(
            'まだありません。方針の候補を採用すると、ここに並びます。',
            key: const Key('active-policies-empty'),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          groupCard([
            for (final policy in policies.global)
              policyRow(context, controller, policy, place: 'すべての作業（共通）'),
            for (final id in projects)
              for (final policy in policies.of(id))
                policyRow(context, controller, policy, place: titleOf(id)),
          ]),
      ],
    );
  }
}

/// プロジェクトの画面の「方針」。このプロジェクトで採用した方針があるときだけ出す。
/// 方針の一覧を読めないときは、方針がないのと見分けられるように、読めないことを示す。
List<Widget> projectPolicySection(
  BuildContext context,
  HubController c,
  String projectId,
) {
  final repo = c.repository, policies = repo?.activePolicies;
  if (repo == null) return const [];
  if (policies == null) {
    return [
      sectionTitle(
        context,
        '方針',
        key: const Key('project-policies'),
        note: repo.activePoliciesProblem ?? ActivePolicies.unreadPoliciesMessage,
      ),
    ];
  }
  final own = policies.of(projectId);
  if (own.isEmpty) return const [];
  final shared = policies.global.length;
  return [
    sectionTitle(
      context,
      '方針（${own.length}件）',
      key: const Key('project-policies'),
      note:
          'このプロジェクトで採用した方針です。$policyUseNote${shared == 0 ? '' : 'すべての作業に共通の方針（$shared件）も合わせて添えます。'}',
    ),
    groupCard([for (final policy in own) policyRow(context, c, policy)]),
  ];
}

/// まとめて却下した結果の案内。保存できた件数を先に、依頼しなかった・保存できなかった件数を後に伝える。
String bulkRejectMessage(BulkRejectResult r) {
  final saved = r.saved == 0
          ? ''
          : r.unknown
          ? '${r.saved}件の却下を保存しました。'
          : '${r.saved}件の却下を依頼しました。同期・Mac miniの判断待ちです。',
      skipped = r.skipped == 0 ? '' : '確認の後に変わった${r.skipped}件は依頼していません。',
      failed = r.failed == 0
          ? ''
          : '${r.failed}件は保存できませんでした${r.problem == null ? '' : '（${r.problem}）'}。その候補は1件ずつ開いて確かめてください。',
      unknown = r.unknown
          ? '次の1件は保存結果が不明なため、そこで止めました。再送せず、保存と反映から同じ操作の保存確認をしてください。'
          : '';
  if (saved.isEmpty && failed.isEmpty && unknown.isEmpty) {
    return r.problem ?? '確認の後に候補が変わったため、依頼しませんでした。表示を確かめてください。';
  }
  return '$saved$skipped$failed$unknown';
}

/// 確認待ちの方針の候補を、まとめて却下するボタン。候補が2件以上あるときだけ出す。
class BulkRejectButton extends StatefulWidget {
  const BulkRejectButton({super.key, required this.controller});
  final HubController controller;
  @override
  State<BulkRejectButton> createState() => _BulkRejectButtonState();
}

class _BulkRejectButtonState extends State<BulkRejectButton> {
  bool busy = false;

  Future<void> run() async {
    final c = widget.controller, identity = c.location?.identity;
    if (busy || c.composing || identity == null) return;
    setState(() => busy = true);
    c.composing = true;
    try {
      // 確認の画面に出す候補は、開いた時点のものに固定する（開いている間に一覧が変わっても、見せた候補だけを依頼する）。
      final items = c.review!.bulkRejectable;
      final chosen = await showDialog<List<ReviewCandidate>>(
        context: context,
        builder: (_) => BulkRejectDialog(items: items),
      );
      if (chosen == null || chosen.isEmpty || !mounted) return;
      if (c.location?.identity != identity) {
        throw StateError('Vaultが切り替わりました。一覧を確かめてください。');
      }
      // ほぼ同じ内容として代表の候補へまとめた候補も、代表と一緒に却下する（1件ずつの判断と同じ）。
      final review = c.review!;
      final result = await c.rejectReviewCandidates([
        for (final lead in chosen) ...[lead, ...review.policyMembers(lead)],
      ]);
      if (mounted) notice(context, bulkRejectMessage(result));
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    } finally {
      c.composing = false;
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller,
        count = c.review?.bulkRejectable.length ?? 0;
    if (count < 2) return const SizedBox.shrink();
    return TextButton(
      key: const Key('review-bulk-reject'),
      onPressed: busy || c.saving || c.loading || c.captureWarning != null
          ? null
          : run,
      child: const Text('方針の候補をまとめて却下'),
    );
  }
}

/// まとめて却下する候補を確かめる画面。はじめはすべて選び、残したい候補のチェックを外す。
class BulkRejectDialog extends StatefulWidget {
  const BulkRejectDialog({super.key, required this.items});
  final List<ReviewCandidate> items;
  @override
  State<BulkRejectDialog> createState() => _BulkRejectDialogState();
}

class _BulkRejectDialogState extends State<BulkRejectDialog> {
  late final selected = {for (final item in widget.items) item.id};

  @override
  Widget build(BuildContext context) {
    final all = selected.length == widget.items.length;
    return HubAlertDialog(
      title: const Text('方針の候補をまとめて却下しますか？'),
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 650,
        child: DialogScroll(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'チェックを付けた候補を却下します。却下した候補は判断履歴へ移り、方針にはなりません。元のメモとアイデアはそのまま残ります。'
                '方針として残したい候補は、チェックを外して1件ずつ確かめてください。',
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('bulk-reject-toggle'),
                  onPressed: () => setState(() {
                    if (all) {
                      selected.clear();
                    } else {
                      selected.addAll(widget.items.map((i) => i.id));
                    }
                  }),
                  child: Text(all ? 'すべて外す' : 'すべて選ぶ'),
                ),
              ),
              for (final item in widget.items)
                CheckboxListTile(
                  key: Key('bulk-reject-${item.id}'),
                  visualDensity: formTileDensity,
                  horizontalTitleGap: formTileGap,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: selected.contains(item.id),
                  onChanged: (value) => setState(
                    () => value == true
                        ? selected.add(item.id)
                        : selected.remove(item.id),
                  ),
                  title: Text(
                    item.claim,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(item.label),
                ),
              const SizedBox(height: 12),
              const Text('これは依頼の保存です。Mac miniで判断が確定し反映されるまで、正式データは変わりません。'),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const Key('bulk-reject-confirm'),
          onPressed: selected.isEmpty
              ? null
              : () => Navigator.pop(context, [
                  for (final item in widget.items)
                    if (selected.contains(item.id)) item,
                ]),
          child: Text('${selected.length}件の却下を依頼'),
        ),
      ],
    );
  }
}
