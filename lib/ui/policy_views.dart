import 'package:flutter/material.dart';

import '../app/controller.dart';
import '../core/policies.dart';
import '../core/repository.dart';
import '../core/review_candidates.dart';
import 'parts.dart';
import 'review_view.dart';

/// 方針がどこで使われるかの説明（「確認」とプロジェクトの画面でそろえる）。
const policyUseNote = 'AIがメモを読むとき・AIと考えるとき・AIに渡す文章に添えています。';

/// いま有効な方針1件の行。開くと、見直す・使うのをやめる画面へ進む。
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
      ? '\n使うのをやめる依頼が反映待ち'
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

/// 候補の一覧の「いま有効な方針」。共通の方針、プロジェクトごとの方針の順に並べる。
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
          note: policyUseNote,
        ),
        if (policies == null)
          Text(
            repo?.activePoliciesProblem ?? ActivePolicies.unreadPoliciesMessage,
            key: const Key('active-policies-unread'),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (policies.count == 0)
          Text(
            'まだありません。方針にすると、ここに並びます。',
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

/// プロジェクトの画面の「方針」。このプロジェクトの方針があるときだけ出す。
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
          'このプロジェクトの方針です。$policyUseNote${shared == 0 ? '' : 'すべての作業に共通の方針（$shared件）も合わせて添えます。'}',
    ),
    groupCard([for (final policy in own) policyRow(context, c, policy)]),
  ];
}
