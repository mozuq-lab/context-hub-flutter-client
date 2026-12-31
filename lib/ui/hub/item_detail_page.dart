import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/recent_store.dart' show RecentEntry;
import '../dialogs/guide_dialog.dart';
import '../labels.dart';
import '../look/buttons.dart' show HubLink;
import '../parts.dart';
import '../save_checks.dart' show NoticeBox;
import '../undo.dart' show sendReversals;
import 'hub_common.dart';
import 'agenda_section.dart';
import 'decision_check_section.dart';
import 'decisions_section.dart';
import 'options_section.dart';
import 'promise_delegation_section.dart';
import 'question_section.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_notes_section.dart';
import 'item_rows.dart';
import 'progress_section.dart';
import 'unassigned_section.dart';

/// 1つの次の一手・未解決の詳細（本文・元のメモ・付いている印・待っている項目・これまでの動き・操作）。
/// 新しい記録は増やさず、本体が残した記録を読んで並べる。印を変える操作は行の「…」と同じものを使う。
extension HubItemDetail on HubViewState {
  /// 項目の詳細を本文の領域に重ねて開く。[scope]は項目の置き場（プロジェクトIDかプロジェクト未定）。
  void openItemDetail(String scope, NowItemRef item) {
    // 詳細は本文の領域に開くので、その上に重なっている面を先に閉じる。
    closeNextSheet?.call();
    // この端末の「最近開いたもの」に残す。
    c.rememberRecent('item', RecentEntry.itemId(scope, item.key), item.text);
    _pushItemDetail(scope, item);
  }

  void _pushItemDetail(String scope, NowItemRef item) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ListenableBuilder(
        // 依頼の保存や再読込のたびに、最新の読み取りで描き直す。
        listenable: c,
        // 開いた元の画面が閉じられた後（設定を開いた遷移の途中など）は、その画面の操作を使えないので中身を描かない。
        builder: (context, _) => mounted
            ? _itemDetail(context, scope, item.key, item)
            : Scaffold(
                appBar: AppBar(title: const Text('項目の詳細')),
                body: const Center(child: Text('元の画面が閉じられました。戻ってから開き直してください。')),
              ),
      ),
    ),
  );

  /// 項目の詳細を開くボタン。行の操作の並びに置く。
  Widget itemDetailButton(String scope, NowItemRef item, String tag) =>
      IconButton(
        key: Key('item-detail-$tag'),
        tooltip: '詳しく見る',
        icon: const Icon(Icons.info_outline, size: 18),
        onPressed: () => openItemDetail(scope, item),
      );

  Widget _itemDetail(
    BuildContext context,
    String scope,
    String key,
    NowItemRef opened,
  ) {
    final repository = c.repository;
    // 保存先を切り替えている間（読み込み前）は、中身を示さない。
    if (repository == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('項目の詳細')),
        body: const Center(child: Text('読み込んでいます')),
      );
    }
    // 再読込で項目が見つからなくなったら、開いたときの内容を示し、操作は出さない。
    final now = itemActionsOf(scope, key), item = now?.item ?? opened;
    final project = scope == unassignedScope ? null : repo.projects[scope];
    final entry = project?.entryOf(item);
    final tag = key.substring(0, 12);
    final closed = now?.closed ?? true;
    // 印の横に置く操作。「…」の操作を名前で探す。
    List<Widget> actions(List<ItemOp> ops) => [
      for (final op in ops)
        for (final a in now?.actions ?? const <ItemAction>[])
          if (a.op == op)
            TextButton(
              key: Key('detail-${op.id}-$tag'),
              onPressed: busy || !a.enabled ? null : () => runItemAction(a),
              child: Text(a.label),
            ),
    ];
    final theme = Theme.of(context), today = hubToday();
    // 資料を添える・変える操作（「…」の「資料を添える」と同じ）。
    final referenceActions = actions([ItemOp.references]);
    final origin = repo.itemOrigin(item);
    final timeline = repo.itemTimeline(scope, item);
    final pending = repo.pendingFor(item);
    final dependents = repo.dependentsOf(scope, item);
    final state = item.excluded
        ? (scope == unassignedScope
              ? 'やらないことにした'
              : '外した${exclusionReasonLabels[item.exclusionReason] == null ? '' : '（${exclusionReasonText(item.exclusionReason, item.exclusionLine)}）'}')
        : item.resolved
        ? (repo.settledQuestion(item) ? '決まった' : '完了')
        : item.someday
        ? '「いつかやる」に置いている'
        : item.delegated
        ? 'AIに任せた'
        : item.promised
        ? '頼まれたこと'
        : item.waiting
        ? '返事待ち'
        : item.progressing
        ? '取りかかり中'
        : '残っている';
    Widget mark(
      String name,
      String label,
      String? value, {
      List<ItemOp> ops = const [],
      List<Widget> extra = const [],
    }) {
      final buttons = actions(ops);
      if (value == null && buttons.isEmpty && extra.isEmpty) {
        return const SizedBox.shrink();
      }
      return Padding(
        key: Key('detail-mark-$name'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              value ?? 'なし',
              style: value == null
                  ? noteStyle(context)
                  : theme.textTheme.bodyMedium?.copyWith(height: 1.6),
            ),
            ...extra,
            if (buttons.isNotEmpty)
              rowActions(context, Wrap(spacing: 2, children: buttons)),
          ],
        ),
      );
    }

    final steps = item.steps;
    final after = item.after;
    final afterStates = after == null || item.resolved
        ? const <PrerequisiteState>[]
        : prerequisiteStates(item);
    final operations = closed
        ? null
        : project == null
        ? unassignedItemActions(item, takeOver: !item.action, detail: false)
        : entry == null
        ? null
        : rowActions(
            context,
            Wrap(
              spacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: itemButtons(
                project,
                item.section,
                entry,
                item,
                detail: false,
              ),
            ),
          );
    return Scaffold(
      appBar: AppBar(
        title: const Text('項目の詳細'),
        actions: [
          GuideButton(controller: c, page: 'item'),
          const SizedBox(width: 8),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: pageMaxWidth),
          child: ListView(
            key: Key('item-detail-$tag'),
            padding: pagePadding(context),
            children: [
              pageTitle(
                context,
                item.shown,
                label:
                    '${scopeTitle(scope)} · ${item.section == 'next' ? '次の一手' : 'まだ決めていないこと'} · $state',
              ),
              if (now == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: NoticeBox('最新の読み込みでは、この項目が見つかりません。開いたときの内容を示しています。'),
                ),
              if (pending.isNotEmpty)
                Padding(
                  key: const Key('detail-pending'),
                  padding: const EdgeInsets.only(bottom: 12),
                  child: NoticeBox(
                    '反映を待っている依頼: ${pending.join('・')}。Mac miniで処理されると、ここにも反映されます。',
                  ),
                ),
              ?operations,
              // 解決にしたときに付けた答え合わせの日（答えを待つもの）と「答える」。
              ...pendingDecisionCheckLines(scope, item),
              // 前に決めた問いと似ている未解決なら、前の結論と返事。
              if (project != null) decisionRepeatBox(project, item),
              sectionTitle(context, '元のメモ', top: 20),
              Text(
                item.action
                    ? item.fromText == null
                          ? '自分で次の一手に足した項目です。'
                          : '「${clip(item.fromText!, 80)}」を引き継いだ項目です（AIの候補をやることにしたか、ほかの場所から移したもの）。'
                    : 'AIがメモから読み取った項目です。',
                key: const Key('detail-origin-kind'),
                style: noteStyle(context),
              ),
              if (origin != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: sourceLink(
                    context,
                    key: const Key('detail-origin'),
                    label:
                        '${origin.title}（${timeLabel(origin.at ?? origin.receivedAt)}）',
                    onPressed: () => open(origin.id),
                  ),
                )
              else
                Text('元のメモの原文はまだ届いていません。', style: noteStyle(context)),
              // 引き継いだ元の行の根拠のメモ（行動の依頼とは別のとき）。
              if (item.fromInputId case final from?
                  when from != item.inputId && repo.itemOriginOf(from) != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: sourceLink(
                    context,
                    key: const Key('detail-origin-from'),
                    label: '引き継いだ行の元のメモ: ${repo.itemOriginOf(from)!.title}',
                    onPressed: () => open(repo.itemOriginOf(from)!.id),
                  ),
                ),
              // 本人がこの項目について書いたメモと「メモを書く」。片付いた項目にも書ける。
              ...itemNotesSection(context, scope, item),
              if (item.references.isNotEmpty ||
                  referenceActions.isNotEmpty) ...[
                sectionTitle(
                  context,
                  '取りかかるときに見る資料',
                  key: const Key('detail-references'),
                  note: '自分で添えた記録とURLです。URLは押したときだけ外部のブラウザーで開きます。',
                ),
                if (item.references.isEmpty)
                  Text('まだ添えていません。', style: noteStyle(context)),
                for (final (i, r) in item.references.indexed)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: sourceLink(
                      context,
                      key: Key('detail-reference-$i'),
                      icon: r.url != null ? Icons.link : Icons.article_outlined,
                      label: switch (r) {
                        ItemReference(:final title?, :final url?) =>
                          '$title（${Uri.tryParse(url)?.host ?? url}）',
                        ItemReference(:final title?) => title,
                        ItemReference(:final inputId?) =>
                          itemReferenceInputLabel(inputId),
                        _ => r.url!,
                      },
                      onPressed: () => openItemReference(r),
                    ),
                  ),
                if (repo.itemReferencesRequestIdFor(key) != null)
                  Text('資料を依頼済み（反映待ち）', style: noteStyle(context)),
                Wrap(spacing: 4, children: referenceActions),
              ],
              sectionTitle(
                context,
                '付いている印',
                note: '自分で付けた印です。変えると、Mac miniで処理されてから反映されます。',
              ),
              mark(
                'schedule',
                '期日・見直す日',
                item.scheduled
                    ? [
                        if (item.due != null)
                          '期日 ${item.due}${dueNotes(item.repeat, item.firmness)}',
                        if (item.reviewAfter != null)
                          '見直す日 ${item.reviewAfter}',
                      ].join('・')
                    : null,
                ops: const [
                  ItemOp.schedule,
                  ItemOp.roundSkip,
                  ItemOp.roundKeep,
                ],
                extra: [
                  // 定例の直近の回の続き具合（古い回から。○は完了、－は見送り）。本体が数えたときだけ出す。
                  if (item.rounds case final rounds?
                      when item.repeating && rounds.recent.isNotEmpty)
                    Semantics(
                      // ○と－の並びは読み上げず、同じ内容の文だけを読む。
                      label:
                          '続き具合: ${rounds.label}${rounds.lagging ? '（続いていない）' : ''}${rounds.keptOn == null ? '' : '・${rounds.keptOn}にそのままにした'}',
                      excludeSemantics: true,
                      child: Text(
                        '続き具合: ${rounds.recent.map((a) => a == 'done' ? '○' : '－').join()}  ${rounds.label}${rounds.lagging ? '（続いていない）' : ''}${rounds.keptOn == null ? '' : '・${rounds.keptOn}にそのままにした'}',
                        key: const Key('detail-rounds'),
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
              mark(
                'effort',
                '手間の目安',
                itemEffortLabels[item.effort],
                ops: const [ItemOp.effort],
              ),
              mark(
                'contexts',
                '場所・道具の札',
                item.contexts.isEmpty ? null : contextsLabel(item.contexts),
                ops: const [ItemOp.contexts],
              ),
              mark(
                'steps',
                '手順',
                steps?.label,
                extra: [
                  if (steps != null)
                    for (final (i, s) in steps.items.indexed)
                      Text(
                        '${i < steps.done
                            ? '済'
                            : i == steps.done
                            ? '今'
                            : '　'} ${i + 1}. $s',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: i == steps.done ? FontWeight.w600 : null,
                        ),
                      ),
                ],
                ops: const [ItemOp.steps, ItemOp.stepsBack],
              ),
              mark(
                'progress',
                '取りかかり中',
                item.progressing
                    ? progressDetail(item, today, progressStaleDays)
                    : null,
                ops: const [
                  ItemOp.progressStart,
                  ItemOp.progressNote,
                  ItemOp.progressStop,
                ],
              ),
              mark(
                'wait',
                '返事待ち',
                item.waiting ? waitingLabel(item, today) : null,
                ops: const [ItemOp.wait, ItemOp.unwait],
              ),
              mark(
                'agenda',
                '次に話すこと',
                item.agendaPerson == null
                    ? null
                    : '${agendaName(item.agendaPerson!)}と話す',
                ops: const [ItemOp.agenda, ItemOp.agendaDone],
              ),
              mark(
                'promise',
                '頼まれたこと',
                item.promised ? promiseDetail(item, today) : null,
                ops: const [ItemOp.promise, ItemOp.promiseClear],
              ),
              mark(
                'delegation',
                'AIに任せる',
                item.delegated ? delegationDetail(item, today) : null,
                ops: const [ItemOp.delegate, ItemOp.delegateClear],
              ),
              // 任せたAIからの最後の質問と、本人の答え（前の質問と答えは経緯に残る）。
              mark(
                'question',
                'AIからの質問',
                questionDetail(item),
                ops: const [ItemOp.answer],
              ),
              // 並べた選択肢（未解決だけ。決めた後は経緯に「◯◯にした」として残る）。
              if (project != null && item.section == 'open')
                mark(
                  'options',
                  '選択肢',
                  item.choosing
                      ? '${optionsLabel(item)}（${item.optionsSince}から${optionsAge(item, today).undecided ? '・決めかねている' : ''}）'
                      : null,
                  extra: item.choosing
                      ? [
                          ...optionsDetail(
                            project,
                            item,
                            // 統合済みのプロジェクトの項目は、統合先で決める（本体が断るため）。
                            decidable: !closed && !project.merged,
                          ),
                          // 決める前に、同じプロジェクトで前に決めたことがどうだったかを見返せるようにする。
                          if (!item.resolved) ...pastDecisionCheckLines(scope),
                        ]
                      : const [],
                  ops: const [ItemOp.options, ItemOp.optionsClear],
                ),
              if (project != null)
                mark(
                  'milestone',
                  '節目',
                  switch (repo.milestoneOfItem(project.id, item)) {
                    final m? =>
                      '${m.title}${repo.milestonesOf(project.id)?.current?.id == m.id
                          ? '（今の節目）'
                          : m.passed
                          ? '（越えた節目）'
                          : ''}',
                    null => null,
                  },
                  ops: const [ItemOp.milestone, ItemOp.milestoneClear],
                ),
              mark(
                'blocks',
                '先に済ませること',
                after == null ? null : '${after.items.length}件',
                extra: [
                  for (final (i, a) in (after?.items ?? const []).indexed)
                    Text(
                      '${i + 1}. ${clip((repo.findPrerequisite(a)?.text ?? a.text).trim(), 60)}（${scopeTitle(repo.prerequisiteScope(a))}${i < afterStates.length ? '・${prerequisiteStateLabels[afterStates[i]]}' : ''}）',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
                ops: const [ItemOp.blocks],
              ),
              mark(
                'someday',
                '「いつかやる」',
                item.somedaySince == null
                    ? null
                    : '${item.somedaySince}に移した${item.somedayReviewed == null || item.somedayReviewed == item.somedaySince ? '' : '・最後に見直した日 ${item.somedayReviewed}'}',
                ops: const [ItemOp.someday],
              ),
              if (dependents.isNotEmpty) ...[
                sectionTitle(
                  context,
                  'この項目が済むと動ける項目',
                  key: const Key('detail-dependents'),
                  note: 'この項目を「先に済ませること」に選んでいる、残っている項目です。',
                ),
                for (final d in dependents)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Text(
                      '${d.item.shown}（${scopeTitle(d.scope)}）',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
              ],
              sectionTitle(
                context,
                'これまでの動き',
                note: '自分で付けた印と報告の記録を、古い順に並べています。「引き継いだ記録」は、統合する前のプロジェクトや、やることにする前・移す前・文面を直す前の行に付けた記録です。',
              ),
              if (timeline.isEmpty)
                Text('まだ記録はありません。', style: noteStyle(context))
              else
                for (final e in timeline)
                  Padding(
                    key: Key('detail-event-${e.id ?? e.kind}'),
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 128,
                          child: Text(
                            timeLabel(e.at),
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            e.former ? '${e.label}（引き継いだ記録）' : e.label,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                        if (e.answerId case final answer?)
                          ?switch (repo.answerReversal(answer)?.state) {
                            ReversalState.ready => HubLink(
                              '元に戻す',
                              key: Key('detail-undo-$answer'),
                              semanticLabel: '元に戻す: ${e.label}',
                              onPressed: c.saving || c.loading
                                  ? null
                                  : () => sendReversals(
                                      context,
                                      c,
                                      [UndoAnswer(answer)],
                                      item.shown,
                                      vault: c.location?.identity,
                                    ),
                            ),
                            ReversalState.sent => Text(
                              '元に戻しています',
                              style: noteStyle(context),
                            ),
                            _ => null,
                          },
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
