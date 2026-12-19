import 'package:flutter/material.dart';
import '../app/controller.dart';
import '../core/review_candidates.dart';
import '../core/parser.dart';
import '../core/repository.dart';
import 'markdown_view.dart';
import 'parts.dart';
import 'policy_views.dart';
import 'views.dart';

part 'review/row_labels.dart';
part 'review/requests.dart';
part 'review/target_picker.dart';
part 'review/content.dart';

class ReviewView extends StatelessWidget {
  const ReviewView({super.key, required this.controller});
  final HubController controller;
  @override
  Widget build(BuildContext context) {
    final r = controller.review!;
    // [below]は見出しの下に置く操作。見出しの行に並べると、狭い画面や大きな文字で見出しが押しつぶされる。
    Widget section(
      String title,
      List<ReviewCandidate> items, {
      Widget? below,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        sectionTitle(context, '$title（${items.length}件）'),
        if (below != null) Align(alignment: Alignment.centerLeft, child: below),
        if (items.isEmpty)
          Text(
            '該当する候補はありません。',
            style: Theme.of(context).textTheme.bodySmall,
          )
        else
          groupCard([
            for (final i in items)
              ListTile(
                key: Key('review-${i.id}'),
                title: Text(i.title),
                subtitle: Text(
                  '${i.label} · ${reviewState(i)}${groupNote(r, i)}${similarNote(r, i)}${requestNote(r, i)}${policyNote(r, i)}',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ReviewDetail(
                      controller: controller,
                      id: i.id,
                      identity: controller.location!.identity,
                    ),
                  ),
                ),
              ),
          ]),
      ],
    );
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: pageMaxWidth),
        child: ListView(
          padding: pagePadding(context),
          children: [
            pageTitle(
              context,
              '候補を確認する',
              subtitle:
                  'AIが見つけた方針の候補とプロジェクト案です。採用した方針は、下の「いま有効な方針」に並び、AIが以後の作業で使います。内容と元のメモを見て決めてください。',
            ),
            for (final w in r.warnings)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: NoticeBox(w, error: true),
              ),
            section(
              '確認待ち',
              r.pendingRows,
              below: BulkRejectButton(controller: controller),
            ),
            section('要確認', r.attention),
            ActivePoliciesSection(controller: controller),
            section('判断履歴', r.history),
          ],
        ),
      ),
    );
  }
}

class ReviewDetail extends StatefulWidget {
  const ReviewDetail({
    super.key,
    required this.controller,
    required this.id,
    required this.identity,
  });
  final HubController controller;
  final String id, identity;
  @override
  State<ReviewDetail> createState() => _ReviewDetailState();
}

class _ReviewDetailState extends State<ReviewDetail> {
  HubController get c => widget.controller;
  String? result, error;

  /// この画面で保存した依頼のREQ ID。本体が受け付けられなかったら、保存済みの表示をやめる。
  String? savedId;
  bool busy = false;
  AdoptionTarget? selectedTarget;
  bool targetInitialized = false;

  /// まとめた案のうち、本人がこの判断から外した案。
  final excluded = <String>{};

  /// 拡張（review/requests.dart・review/target_picker.dart）から描き直すためのsetState。
  void _update(VoidCallback fn) => setState(fn);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final item = c.location?.identity == widget.identity
          ? c.review?.byId(widget.id)
          : null;
      // 同じ対象を指すプロジェクト案のまとめ。代表の案ならまとめた案を、まとめられた案なら代表の案を示す。
      final members = item == null
              ? const <ReviewCandidate>[]
              : c.review!.groupMembers(item),
          lead = item == null ? null : c.review!.groupLead(item);
      // 依頼の状況と、この判断にまとめる案（本人が外した案を除く）。依頼済みのときは、依頼に含めた案がそのまま対象になる。
      final requested = item != null && c.review!.requestIdFor(item.id) != null,
          included = requested
              ? members
              : [
                  for (final member in members)
                    if (!excluded.contains(member.id)) member,
                ],
          failed = item == null
              ? const <String>[]
              : c.review!.failedRequestIdsFor(item.id),
          // この画面で保存した依頼を本体が受け付けられなかったら、保存済みの表示をやめて、もう一度判断できるようにする。
          notice = failed.contains(savedId)
              ? null
              : result,
          blocker = item == null
              ? null
              : c.review!.groupBlocker(item, included),
          waiting = item == null ? null : c.review!.approveBlocker(item);
      if (!targetInitialized && item != null) {
        targetInitialized = true;
        if (item.suggestedTarget?.scope == 'project') {
          selectedTarget = item.suggestedTarget;
        }
      }
      // 統合済み・定義が変わったプロジェクトは選択肢にない。選んだままにせず、選び直してもらう
      // （欄が空なのに「採用する」を押せる状態にしない）。
      if (selectedTarget case final t? when !_selectable(t)) {
        selectedTarget = null;
      }
      return Scaffold(
        appBar: AppBar(
          title: const Text('候補の詳細'),
        ),
        body: item == null
            ? const Center(child: Text('候補を再取得してください。一覧へ戻ってください。'))
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: ListView(
                    padding: pagePadding(context).copyWith(bottom: 48),
                    children: [
                      Text(
                        item.title,
                        style: Theme.of(context).textTheme.headlineSmall,
                      ),
                      const SizedBox(height: 8),
                      Text('${item.label} · ${reviewState(item)}'),
                      if (item.status == 'pending')
                        Text(item.inputIds.isEmpty ? '利用者の提案・未承認' : 'AI候補・未承認'),
                      const SizedBox(height: 16),
                      for (final warning in item.warnings)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(warning),
                        ),
                      if (similarProjectTitles(c.review!, [item, ...included])
                          case final similar when similar.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '似たプロジェクトが既にあります: ${similar.map((t) => '「$t」').join()}。採用すると、別のプロジェクトとして作ります。同じものなら却下し、別の取り組みなら採用してください。',
                            key: const Key('review-similar-projects'),
                          ),
                        ),
                      if (members.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '同じ対象を指す案${members.length}件をまとめています（根拠のメモ${members.length + 1}件）。採用・却下は、チェックを付けた案にも同じ判断として記録します。別の取り組みの案は、チェックを外すとこの判断から外れ、確認待ちに残ります。「この案だけを判断する」から1件ずつ判断することもできます。',
                            key: const Key('review-group'),
                          ),
                        ),
                      if (blocker != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            groupBlockedNote(
                              blocker,
                              item,
                              c.review!.sameNamed(blocker, [item, ...included]),
                            ),
                            key: const Key('review-group-blocked'),
                          ),
                        ),
                      if (waiting != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '「${waiting.title}」をまとめた判断を依頼済みです。この案の採用が先に反映されると、名前か別名が同じ案が古い案になり、まとめた依頼の全体が受け付けられなくなります。まとめた判断が反映されるまで、この案の採用は依頼できません。却下はできます。',
                            key: const Key('review-approve-blocked'),
                          ),
                        ),
                      if (lead != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '「${lead.title}」と同じ対象の案としてまとめて表示しています。ここでの採用・却下は、この案だけに記録します。',
                            key: const Key('review-grouped'),
                          ),
                        ),
                      // ほぼ同じ内容として本体がまとめた方針の候補。代表の候補を判断すると、まとめた候補は却下として記録する。
                      if (c.review!.policyMembers(item) case final similar
                          when similar.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              NoticeBox(
                                'ほぼ同じ内容の候補${similar.length}件をまとめています。この候補を採用・却下すると、まとめた候補は却下として記録します（同じ内容を二重に採用しないため）。違う内容なら「分ける」で確認待ちへ戻せます。',
                                key: const Key('review-policy-folds'),
                              ),
                              for (final m in similar)
                                Padding(
                                  key: Key('review-policy-fold-${m.id}'),
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      SelectableText('「${m.claim}」'),
                                      Text(
                                        item.folded.any(
                                              (f) => f.id == m.id && f.ai,
                                            )
                                            ? 'AIが同じことと判定'
                                            : '同じ文面',
                                        style: noteStyle(context),
                                      ),
                                      if (c.repository?.unfoldRequestIdFor(
                                            policyFoldScope,
                                            m.id,
                                          ) !=
                                          null)
                                        Text(
                                          '分ける依頼をしました（反映待ち）',
                                          style: noteStyle(context),
                                        )
                                      else if (c
                                              .repository
                                              ?.intakeFeatures
                                              .unfold ??
                                          false)
                                        TextButton.icon(
                                          key: Key('review-unfold-${m.id}'),
                                          onPressed: busy
                                              ? null
                                              : () => unfoldPolicy(m),
                                          icon: const Icon(
                                            Icons.call_split,
                                            size: 15,
                                          ),
                                          label: const Text('分ける'),
                                        ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (c.review!.policyLead(item) case final policy?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '「${policy.title}」とほぼ同じ内容の候補として、まとめて表示しています。ここでの採用・却下は、この候補だけに記録します。',
                            key: const Key('review-policy-folded'),
                          ),
                        ),
                      if (item.coveredBy case final by?)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '「${c.review!.byId(by)?.title ?? by}」と同じ対象の案として、まとめて判断しました。',
                            key: const Key('review-covered'),
                          ),
                        ),
                      // 判断済みの案だけに示す（この端末で読めないだけの確認待ちの案には示さない）。
                      if (const [
                            'approved',
                            'rejected',
                          ].contains(item.data['status']) &&
                          item.duplicates.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: NoticeBox(
                            '同じ判断にまとめた案: ${item.duplicates.map((id) => c.review!.byId(id)?.title ?? id).join('、')}',
                            key: const Key('review-covers'),
                          ),
                        ),
                      if (error != null) NoticeBox(error!, error: true),
                      if (notice != null) NoticeBox(notice),
                      if (item.rejectable && requested)
                        const NoticeBox(
                          '依頼保存済み・Mac miniの判断待ちです。保存と反映で結果を確認してください。',
                        ),
                      if (item.rejectable &&
                          notice == null &&
                          failed.isNotEmpty)
                        const NoticeBox(
                          '前の依頼は、Mac miniが受け付けませんでした。確認した後に、候補・採用先・まとめた案の状況が変わった可能性があります（保存と反映に理由が出ることがあります）。内容を確かめて、もう一度判断できます。',
                          key: Key('review-failed'),
                          error: true,
                        ),
                      const SizedBox(height: 20),
                      ReviewContent(controller: c, item: item),
                      for (final member in members) ...[
                        const Divider(height: 48),
                        Text(
                          'まとめた案: ${member.title}',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        ReviewContent(controller: c, item: member),
                        if (c.review!.failedRequestIdFor(member.id) != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: NoticeBox(
                              'この案の前の依頼は、Mac miniが受け付けませんでした。',
                              key: Key('review-member-failed-${member.id}'),
                              error: true,
                            ),
                          ),
                        CheckboxListTile(
                          key: Key('review-include-${member.id}'),
                          visualDensity: formTileDensity,
                          horizontalTitleGap: formTileGap,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: included.contains(member),
                          // 依頼を保存した後は、まとめる案を選び直せない。
                          onChanged: busy || requested || notice != null
                              ? null
                              : (value) => setState(
                                  () => value == true
                                      ? excluded.remove(member.id)
                                      : excluded.add(member.id),
                                ),
                          title: const Text('この案にも同じ判断を記録する'),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            key: Key('review-member-${member.id}'),
                            onPressed: busy
                                ? null
                                : () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => ReviewDetail(
                                        controller: c,
                                        id: member.id,
                                        identity: widget.identity,
                                      ),
                                    ),
                                  ),
                            child: const Text('この案だけを判断する'),
                          ),
                        ),
                      ],
                      const SizedBox(height: 24),
                      if (item.actionable && item.kind != 'project') ...[
                        _targetPicker(item),
                        const SizedBox(height: 16),
                      ],
                      // 採用した方針が、いまどこで使われているか。本体がAIへ渡している一覧にあるときだけ示す
                      // （置き換えられた方針や、一覧を確かめられないときは示さない）。
                      if (item.retirable &&
                          item.kind != 'knowledge' &&
                          c.repository?.activePolicies?.candidateIds.contains(
                                item.id,
                              ) ==
                              true)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text(
                            'いま有効な方針です。$policyUseNote',
                            key: Key('review-active-policy'),
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      if (item.keepable) _policyReview(item),
                      if (item.retirable)
                        FilledButton(
                          key: const Key('review-retire'),
                          onPressed:
                              busy ||
                                  notice != null ||
                                  c.captureWarning != null ||
                                  c.review!.retirementRequestIdFor(item.id) !=
                                      null
                              ? null
                              : () => decide('retire'),
                          child: const Text('適用停止する'),
                        ),
                      if (item.status == 'approved' &&
                          c.review!.retirementRequestIdFor(item.id) != null)
                        const NoticeBox('適用停止の依頼保存済み・Mac miniの判断待ちです。'),
                      // 古くなった候補は採用できない。不要なら却下して要確認から片付ける。
                      if (item.status == 'stale') ...[
                        NoticeBox(
                          item.rejectable
                              ? 'この候補は古くなったため採用できません。不要なら却下すると、判断履歴へ移ります。'
                              : item.staleReject
                              ? 'この候補は古くなったため採用できません。確認情報が同期されると、ここから却下できます。'
                              : 'この候補は古くなったため採用できません。Mac miniの本体を更新すると、ここから却下できます。',
                          key: const Key('review-stale'),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (item.status == 'stale' && item.rejectable) ...[
                        OutlinedButton(
                          key: const Key('review-reject-stale'),
                          onPressed:
                              busy ||
                                  notice != null ||
                                  requested ||
                                  c.captureWarning != null
                              ? null
                              : () => decide('reject'),
                          child: const Text('却下する'),
                        ),
                      ],
                      if (item.actionable)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            adoptMeaning(item.kind),
                            key: const Key('review-meaning'),
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      if (item.actionable)
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            FilledButton(
                              key: const Key('review-approve'),
                              onPressed:
                                  busy ||
                                      (item.kind != 'project' &&
                                          selectedTarget == null) ||
                                      notice != null ||
                                      requested ||
                                      blocker != null ||
                                      waiting != null ||
                                      c.captureWarning != null
                                  ? null
                                  : () => decide('approve'),
                              child: Text(
                                included.isEmpty
                                    ? '採用する'
                                    : '${included.length + 1}件をまとめて採用する',
                              ),
                            ),
                            OutlinedButton(
                              key: const Key('review-reject'),
                              onPressed:
                                  busy ||
                                      notice != null ||
                                      requested ||
                                      blocker != null ||
                                      c.captureWarning != null
                                  ? null
                                  : () => decide('reject'),
                              child: Text(
                                included.isEmpty
                                    ? '却下する'
                                    : '${included.length + 1}件をまとめて却下する',
                              ),
                            ),
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => Navigator.pop(context),
                              child: const Text('今は決めない'),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
      );
    },
  );
}
