import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/repository.dart';
import '../labels.dart';
import '../parts.dart';
import '../theme.dart';
import 'home_page.dart';
import 'due_load_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_rows.dart';
import 'promise_delegation_section.dart';
import 'question_section.dart';
import 'today_section.dart';
import 'unassigned_section.dart';

/// 「次の一手」画面と、項目の行・ボタン。
extension HubNext on HubViewState {
  /// 進行中のプロジェクトの「次の一手」（または未解決）を、ピン留めしたものから順に、残りは最後に動いた日時が新しい順にまとめる。
  /// 本人が付けた期日が過ぎた・今日・7日以内の項目はプロジェクトをまたいで先頭に出し、見直す日が先の項目はたたむ。
  /// 定例は、期日が来た回（今日・期限切れ）だけを先頭に出し、次の回を待っているものは「定例」の欄にたたむ。
  List<Widget> nextView() {
    // 期日の通知から開いたら、通知で数えた項目が隠れないよう、次の一手の欄に戻して絞り込みを外す。
    if (c.dueOpened != dueOpenedShown) {
      dueOpenedShown = c.dueOpened;
      nextSection = 'next';
      effortFilter = null;
      contextFilter = null;
    }
    final now = DateTime.now(),
        today = hubToday(now),
        projects = repo.actionableProjects,
        section = nextSection,
        // 次の一手には、本人が追加して反映待ちの行動も数える。
        // プロジェクトを決めずに本人が追加した行動も数える（AIの読み取りの行は数えない）。
        count = {
          'next':
              projects.fold<int>(0, (n, p) => n + p.nextCount) +
              repo.unassignedActionCount,
          'open': projects.fold<int>(
            0,
            (n, p) => n + p.activeEntries('open').length,
          ),
        },
        empty = projects
            .where(
              (p) => section == 'next'
                  ? p.nextCount == 0
                  : p.activeEntries(section).isEmpty,
            )
            .toList();
    // 前回見てから増えた行。この画面では既読にしない。
    final added = {
      for (final p in projects)
        p.id:
            c.changesSince(p)?.added.map((i) => i.id).toSet() ??
            const <String>{},
    };
    // 末尾の番号はNOWでの並び順。期日とプロジェクトが同じ項目の順を保つために使う。
    // プロジェクトとNOWの行がnullの項目は、プロジェクトを決めずに本人が追加した行動。
    final front =
            <DuePlacement, List<(HubProject?, NowEntry?, NowItemRef, int)>>{},
        resting = <(HubProject?, NowEntry?, NowItemRef, int)>[],
            // 次の回を待っている定例（繰り返しがあり、期日が今日より後）。期日の欄と一覧から外して下にたたむ（件数には含める）。
            // 毎日・毎週の定例が「7日以内」に出続けないようにする。
            routines =
            <(HubProject?, NowEntry?, NowItemRef, int)>[],
        listed = <String, List<NowEntry>>{},
            // プロジェクト未定の行動のうち、期日の欄・休ませている項目に出さないもの。
            ownListed =
            <NowItemRef>[],
            // 本人が連絡待ちの印を付けた項目。一覧・件数・期日の欄から外し、「連絡待ち」にまとめる。
            // 見直す日が来たものは、先頭の「連絡待ちの確認」にも出す。
            waits =
            <(HubProject?, NowEntry?, NowItemRef, int)>[],
            // 先の項目が残っている項目（先待ち）と、先の項目が片付いて取りかかれるようになった項目。
            // 先待ちは一覧から外して下にまとめ（件数には含める）、取りかかれるようになった項目は先頭に出す。
            blocked =
            <(HubProject?, NowEntry?, NowItemRef, int)>[],
        ready = <(HubProject?, NowEntry?, NowItemRef, int)>[],
            // 本人が取りかかり中の印を付けた次の一手。絞り込みに関係なく先頭にまとめる（件数には含める）。
            progressing =
            <(HubProject?, NowEntry?, NowItemRef, int)>[],
            // 本人が「AIに任せる」の印を付けた項目。連絡待ち・先待ち・取りかかり中より優先し、先頭の「AIに任せた」にまとめる（本体のHOMEと同じ）。
            delegated =
            <(HubProject?, NowEntry?, NowItemRef, int)>[],
            // 本人が「頼まれたこと」の印を付けた項目。連絡待ちの印もある項目はこちらに寄せる（返すのは自分なので）。
            promised =
            <(HubProject?, NowEntry?, NowItemRef, int)>[],
            // 次の一手の画面に出す、未解決の欄の連絡待ち・頼まれたこと・AIに任せた項目（HOMEと同じく、次の一手の画面でもまとめて示す）。
            openWaits =
            Set<NowEntry>.identity();
    // 手間の目安での絞り込み。目安に対応した本体のときだけ使う。
    final efforts = repo.intakeFeatures.effort,
        filter = efforts ? effortFilter : null;
    // 場所・道具の札での絞り込み。札に対応した本体のときだけ使う。手間の目安と両方選ぶと、両方に合う項目だけを出す。
    final contextsOn = repo.intakeFeatures.contexts,
        tags = contextsOn ? repo.contextTagsInUse : const <String>[],
        contextChoice = contextsOn && contextFilter != null
            ? (contextFilter == contextFilterNone ||
                      tags.contains(contextFilter)
                  ? contextFilter
                  : null)
            : null,
        filtering = filter != null || contextChoice != null;
    // 選んでいた札が選択肢から消えたら、絞り込みを外したことにする（後で札が戻っても、黙って絞り込み直さない）。
    if (contextFilter != null && contextChoice == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && contextFilter != null) {
          refresh(() => contextFilter = null);
        }
      });
    }
    var matched = 0, somedays = 0;
    for (final project in projects) {
      final rest = <NowEntry>[];
      var order = 0;
      for (final entry in project.entriesWithSource(section)) {
        order++;
        final item = project.itemOf(entry);
        // 「いつかやる」へ移した項目は、件数にも一覧にも出さず、「いつかやる」の画面にまとめる。
        if (item != null && item.someday) {
          somedays++;
          continue;
        }
        if (item != null && (item.delegated || item.promised)) {
          if (effortFits(filter, item.effort) &&
              contextFits(contextChoice, item.contexts)) {
            matched++;
          }
          // 頼まれたことをAIに任せた項目は、本体のHOMEと同じく両方の欄に出す。
          if (item.delegated) delegated.add((project, entry, item, order));
          if (item.promised) promised.add((project, entry, item, order));
          continue;
        }
        if (item != null && item.waiting) {
          waits.add((project, entry, item, order));
          continue;
        }
        if (item != null && blockedNow(item)) {
          blocked.add((project, entry, item, order));
          continue;
        }
        if (item != null && section == 'next' && item.progressing) {
          if (effortFits(filter, item.effort) &&
              contextFits(contextChoice, item.contexts)) {
            matched++;
          }
          progressing.add((project, entry, item, order));
          continue;
        }
        if (item != null && readyNow(item) && !filtering) {
          ready.add((project, entry, item, order));
          continue;
        }
        // 項目に結び付かない行は目安も札も分からないので、絞り込み中は出さない（「目安なし」「札なし」とも言えない）。
        if (filtering && item == null) continue;
        if (!effortFits(filter, item?.effort)) continue;
        if (!contextFits(contextChoice, item?.contexts ?? const [])) continue;
        if (item == null || !item.scheduled) {
          matched++;
          rest.add(entry);
          continue;
        }
        final b = scheduleBucket(item.due, item.reviewAfter, today),
            round = !b.hidden && awaitingRound(item, today);
        // 見直す日まで休ませている項目と、次の回を待っている定例は畳んで示すので、絞り込みの「該当なし」の判定には数えない。
        if (!b.hidden && !round) matched++;
        if (b.hidden) {
          resting.add((project, entry, item, order));
        } else if (round) {
          routines.add((project, entry, item, order));
        } else if (scheduleBucketLabels.containsKey(b.bucket)) {
          front
              .putIfAbsent(duePlacement(b.bucket, item.firmness), () => [])
              .add((project, entry, item, order));
        } else {
          rest.add(entry);
        }
      }
      listed[project.id] = rest;
      if (section == 'next') {
        var openOrder = 0;
        for (final entry in project.entriesWithSource('open')) {
          openOrder++;
          final item = project.itemOf(entry);
          if (item == null || item.someday) continue;
          if (!item.delegated && !item.promised && !item.waiting) continue;
          openWaits.add(entry);
          final row = (project, entry, item, order + openOrder);
          if (item.delegated) delegated.add(row);
          if (item.promised) promised.add(row);
          if (!item.delegated && !item.promised) waits.add(row);
        }
      }
    }
    // プロジェクトを決めずに本人が追加した行動も、期日が近いものはプロジェクトの項目と一緒に先頭へ出し、
    // 見直す日が先のものはたたむ（日付は、対応した本体が付けたものだけが載る）。
    if (section == 'next') {
      var waitOrder = 0;
      for (final item in repo.unassignedWaitingActions) {
        if (item.delegated || item.promised) continue;
        waits.add((null, null, item, ++waitOrder));
      }
      var order = 0;
      for (final item in repo.unassignedItems) {
        if (!item.action || !(item.delegated || item.promised)) continue;
        if (effortFits(filter, item.effort) &&
            contextFits(contextChoice, item.contexts)) {
          matched++;
        }
        order++;
        if (item.delegated) delegated.add((null, null, item, order));
        if (item.promised) promised.add((null, null, item, order));
      }
      for (final item in repo.unassignedOwnActions) {
        order++;
        if (item.delegated || item.promised) continue;
        if (item.progressing) {
          if (effortFits(filter, item.effort) &&
              contextFits(contextChoice, item.contexts)) {
            matched++;
          }
          progressing.add((null, null, item, order));
          continue;
        }
        if (!effortFits(filter, item.effort)) continue;
        if (!contextFits(contextChoice, item.contexts)) continue;
        final b = item.scheduled
                ? scheduleBucket(item.due, item.reviewAfter, today)
                : null,
            round = b != null && !b.hidden && awaitingRound(item, today);
        if (b == null || (!b.hidden && !round)) matched++;
        if (b != null && b.hidden) {
          resting.add((null, null, item, order));
        } else if (round) {
          routines.add((null, null, item, order));
        } else if (b != null && scheduleBucketLabels.containsKey(b.bucket)) {
          front
              .putIfAbsent(duePlacement(b.bucket, item.firmness), () => [])
              .add((null, null, item, order));
        } else {
          ownListed.add(item);
        }
      }
    }
    // 次の回の近い順（同じ日は置き場とNOWでの並び順）。
    for (final list in [...front.values, routines]) {
      list.sort(
        (a, b) => a.$3.due!.compareTo(b.$3.due!) != 0
            ? a.$3.due!.compareTo(b.$3.due!)
            : (a.$1?.id ?? unassignedScope).compareTo(
                    b.$1?.id ?? unassignedScope,
                  ) !=
                  0
            ? (a.$1?.id ?? unassignedScope).compareTo(
                b.$1?.id ?? unassignedScope,
              )
            : a.$4.compareTo(b.$4),
      );
    }
    // 取りかかり中は、印を更新した日の新しい順（同じ日は始めた日の古い順）。
    progressing.sort(
      (a, b) => b.$3.progressUpdated!.compareTo(a.$3.progressUpdated!) != 0
          ? b.$3.progressUpdated!.compareTo(a.$3.progressUpdated!)
          : a.$3.progressSince!.compareTo(b.$3.progressSince!),
    );
    final progressLimit = repo.intakeFeatures.progressLimits?.limit;
    // AIに任せた項目は任せた日の古い順、頼まれたことは期日を過ぎたもの→期日の近い順→頼まれた日の古い順（本体のHOMEと同じ）。
    delegated.sort(
      (a, b) => a.$3.delegationSince!.compareTo(b.$3.delegationSince!) != 0
          ? a.$3.delegationSince!.compareTo(b.$3.delegationSince!)
          : a.$4.compareTo(b.$4),
    );
    final promisedOrder = [
      for (final r in sortedPromised([
        for (final e in promised) (scope: e.$1?.id ?? unassignedScope, item: e.$3),
      ], today))
        promised.firstWhere((e) => identical(e.$3, r.item)),
    ];
    // 連絡待ちは頼んだ日の古い順（同じ日は置き場とNOWでの並び順）。
    // 見直す日が来た確認は絞り込みに関係なく先頭に出し、残りの連絡待ちは目安で絞り込んでいる間は出さない。
    waits.sort(
      (a, b) => a.$3.waitingSince!.compareTo(b.$3.waitingSince!) != 0
          ? a.$3.waitingSince!.compareTo(b.$3.waitingSince!)
          : (a.$1?.id ?? unassignedScope).compareTo(
                  b.$1?.id ?? unassignedScope,
                ) !=
                0
          ? (a.$1?.id ?? unassignedScope).compareTo(b.$1?.id ?? unassignedScope)
          : a.$4.compareTo(b.$4),
    );
    // 「返事が来たかも」の候補がある連絡待ちは、絞り込みに関係なく先頭に出す（本体のHOMEと同じ）。
    bool replied((HubProject?, NowEntry?, NowItemRef, int) w) =>
        repo.waitReplyFor(w.$1?.id ?? unassignedScope, w.$3) != null;
    final replies = [
          for (final w in waits)
            if (replied(w)) w,
        ],
        checks = [
          for (final w in waits)
            if (!replied(w) && waitingCheckDue(w.$3, today)) w,
        ],
        // 確認・返事の候補に出したものは、下の「連絡待ち」には重ねて出さない（同じ操作が2か所に並ばないように）。
        waitRest = [
          if (!filtering)
            for (final w in waits)
              if (!replied(w) && !waitingCheckDue(w.$3, today)) w,
        ];
    Widget crossEntry((HubProject?, NowEntry?, NowItemRef, int) e) =>
        switch (e) {
          (final HubProject project, final NowEntry entry, _, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              InkWell(
                onTap: () => widget.onNavigate('project:${project.id}'),
                child: Text(
                  openWaits.contains(entry)
                      ? '${project.title}・未解決'
                      : project.title,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
              nowEntry(
                project,
                openWaits.contains(entry) ? 'open' : section,
                entry,
                added[project.id]!,
                top: 2,
              ),
            ],
          ),
          (_, _, final item, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              Text(
                'プロジェクト未定',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              unassignedOwnRow(item, top: 2),
            ],
          ),
        };
    final scheme = Theme.of(context).colorScheme;
    // 絞り込みの1行。見出しの語に続けて、小さな札を並べる。
    Widget filterRow(String label, List<Widget> chips) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 札が折り返しても、2行目は札の列の頭にそろえる。文字を大きくした端末でも語は縮めない。
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 76),
            child: Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: Text(label, style: Theme.of(context).textTheme.bodySmall),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: chips,
            ),
          ),
        ],
      ),
    );
    return [
      title(
        '次の一手',
        '期日が近いものから並びます。プロジェクトに結び付いていないものは「プロジェクト未定」にあります。\n読み込み: ${timeLabel(repo.snapshot.loadedAt)}',
      ),
      ...todaySection(),
      Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<String>(
            key: const Key('next-section'),
            showSelectedIcon: false,
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
            segments: [
              ButtonSegment(
                value: 'next',
                label: Text('次の一手 ${count['next']}件'),
              ),
              ButtonSegment(
                value: 'open',
                label: Text('未解決 ${count['open']}件'),
              ),
            ],
            selected: {section},
            onSelectionChanged: (v) => refresh(() => nextSection = v.single),
          ),
          if (section == 'next' &&
              c.repository?.intakeFeatures.actions == true &&
              (projects.any((p) => !p.merged) ||
                  repo.intakeFeatures.unassignedActions))
            TextButton.icon(
              key: const Key('next-add-action'),
              onPressed: busy || c.composing ? null : () => addAction(),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('次の一手を追加'),
            ),
        ],
      ),
      if ((efforts || contextsOn) && count[section] != 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (efforts)
                filterRow('手間の目安', [
                  for (final (value, label) in [
                    (null, 'すべて'),
                    for (final e in effortFilters.entries) (e.key, e.value),
                  ])
                    ChoiceChip(
                      key: Key('effort-filter-${value ?? 'all'}'),
                      label: Text(label),
                      visualDensity: VisualDensity.compact,
                      selected: filter == value,
                      onSelected: (_) => refresh(() => effortFilter = value),
                    ),
                ]),
              if (contextsOn)
                filterRow('場所・道具', [
                  for (final (value, label) in [
                    (null, 'すべて'),
                    for (final t in tags) (t, t),
                    (contextFilterNone, '札なし'),
                  ])
                    ChoiceChip(
                      key: Key(switch (value) {
                        null => 'context-filter-all',
                        contextFilterNone => 'context-filter-none',
                        final t => 'context-filter-tag-$t',
                      }),
                      label: Text(label),
                      visualDensity: VisualDensity.compact,
                      selected: contextChoice == value,
                      onSelected: (_) => refresh(() => contextFilter = value),
                    ),
                  IconButton(
                    key: const Key('context-vocabulary-edit'),
                    tooltip: '札の一覧を編集',
                    visualDensity: VisualDensity.compact,
                    onPressed: busy ? null : () => editContextVocabulary(),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                  ),
                ]),
            ],
          ),
        ),
      const SizedBox(height: 4),
      ...questionSection('next'),
      if (delegated.isNotEmpty) ...[
        sectionHeading(
          'AIに任せた（${delegated.length}件）',
          key: const Key('next-delegated'),
          note:
              'AIエージェントに任せた項目です。エージェントに「任せた項目をやって」と頼むと、この一覧を読みます。$delegationStaleDays日動きのないものは週次レビューに出ます。',
        ),
        entryCard([for (final e in delegated) crossEntry(e)]),
      ],
      if (progressing.isNotEmpty) ...[
        sectionHeading(
          '取りかかり中（${progressing.length}件）',
          key: const Key('next-progress'),
          note: progressLimit != null && progressing.length > progressLimit
              ? '取りかかり中が$progressLimit件を超えています。終えたものは完了に、手を止めているものは「取りかかり中をやめる」にすると、今の仕事が見えやすくなります。'
              : '手を付けている項目です。区切りでは「…」の「どこまで進んだか書く」で、次に再開する位置を残せます。',
        ),
        entryCard([for (final e in progressing) crossEntry(e)]),
      ],
      if (ready.isNotEmpty) ...[
        sectionHeading(
          '動けるようになった項目（${ready.length}件）',
          key: const Key('next-ready'),
          note: '先に済ませることがすべて片付いた項目です。取りかかるか、「先に済ませることを変える・外す」で印を外してください。',
        ),
        entryCard([for (final e in ready) crossEntry(e)]),
      ],
      if (promisedOrder.isNotEmpty) ...[
        sectionHeading(
          '頼まれたこと（${promisedOrder.length}件）',
          key: const Key('next-promised'),
          note: '人から頼まれて、自分が返すものです。期日を過ぎたものから並びます。返したら完了にしてください。',
        ),
        entryCard([for (final e in promisedOrder) crossEntry(e)]),
      ],
      if (replies.isNotEmpty) ...[
        sectionHeading(
          '返事が来たかも（${replies.length}件）',
          key: const Key('next-wait-replies'),
          note: '頼んだ日より後のメモに、相手の名前と項目の言葉が出た連絡待ちです（文字の一致で拾っただけで、未確認です）。返事が来ていれば「連絡待ちを外す」か完了に、違えば「違う」を選んでください。',
        ),
        entryCard([for (final e in replies) crossEntry(e)]),
      ],
      if (checks.isNotEmpty) ...[
        sectionHeading(
          '連絡待ちの確認（${checks.length}件）',
          key: const Key('next-waiting-checks'),
          note: '見直す日が来た連絡待ちです。返事が来ていれば「連絡待ちを外す」か完了に、まだなら催促して見直す日を付け直してください。',
        ),
        entryCard([for (final e in checks) crossEntry(e)]),
      ],
      if (projects.isEmpty &&
          front.isEmpty &&
          resting.isEmpty &&
          routines.isEmpty &&
          waits.isEmpty &&
          blocked.isEmpty &&
          progressing.isEmpty &&
          delegated.isEmpty &&
          promised.isEmpty &&
          ready.isEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: emptyText(context, '進行中のプロジェクトはありません。'),
        )
      else if (filtering && count[section] != 0 && matched == 0)
        Padding(
          key: const Key('effort-filter-empty'),
          padding: const EdgeInsets.only(top: 20),
          child: emptyText(
            context,
            '「${[if (filter != null) effortFilters[filter], if (contextChoice != null) contextChoice == contextFilterNone ? '札なし' : '@$contextChoice'].join('・')}」に合う${sectionLabels[section]}はありません${routines.length + resting.length > 0 ? '（合うもののうち、次の回を待っている定例・見直す日まで休ませている項目${routines.length + resting.length}件は下にたたんでいます）' : ''}。目安と札は各項目の「…」から付けられます。',
          ),
        )
      else if (count[section] == 0)
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: emptyText(
            context,
            section == 'next'
                ? '進行中のプロジェクトに次の一手はありません。'
                : '進行中のプロジェクトに未解決はありません。',
          ),
        ),
      // 「必ず」の期限切れ・今日を先頭に、期限切れ・今日・7日以内と並べる。「目安」の期限切れは1行にたたむ（本体のHOMEと同じ）。
      for (final place in [
        DuePlacement.firm,
        DuePlacement.overdue,
        DuePlacement.today,
        DuePlacement.week,
      ])
        if (front[place] case final entries?) ...[
          sectionTitle(
            context,
            '${duePlacementLabels[place]}（${entries.length}件）',
            key: Key('next-bucket-${place.name}'),
            color: place == DuePlacement.overdue || place == DuePlacement.firm
                ? scheme.error
                : null,
          ),
          if (place == DuePlacement.firm)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                '人や外部と約束した、期限切れ・今日の締め切りです。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          entryCard([for (final e in entries) crossEntry(e)]),
        ],
      if (front[DuePlacement.softLate] case final late?) ...[
        const SizedBox(height: 16),
        Card(
          child: ExpansionTile(
            key: const Key('next-soft-late'),
            title: Text('目安を過ぎた ${late.length}件'),
            subtitle: Text(
              '自分で決めた目安の日を過ぎた項目です（最も古い目安 ${dateWithWeekday(late.first.$3.due!)}）。付け直す・期日を外す・いつかやるへ移すを、各項目の「…」から選んでください。',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: dividedRows([
              for (final e in late) crossEntry(e),
            ], gap: 4),
          ),
        ),
      ],
      // 期日が重なる日は、期日の欄の後に置く（ずらす項目を選ぶため）。絞り込み中は出さない。
      if (section == 'next' && !filtering) ...dueLoadNext(),
      for (final project in projects)
        if (listed[project.id]! case final entries
            when entries.isNotEmpty ||
                (section == 'next' &&
                    !filtering &&
                    project.pendingActions.isNotEmpty)) ...[
          Padding(
            padding: const EdgeInsets.only(top: 20, bottom: 4),
            child: InkWell(
              key: Key('next-project-${project.id}'),
              borderRadius: BorderRadius.circular(hubRadiusSmall),
              onTap: () => widget.onNavigate('project:${project.id}'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            project.title,
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          Text(
                            projectStatusLine(project, now),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
          entryCard([
            if (section == 'next' && !filtering)
              for (final action in project.pendingActions)
                pendingActionRow(action),
            for (final entry in entries)
              nowEntry(project, section, entry, added[project.id]!),
          ]),
        ],
      // 行をすべて片付けた後も、元に戻せるよう「完了・却下した行」を出す。目安・札で絞り込んでいる間は、
      // 合う本人の行動だけを出す（AIの行とメモには目安も札もない）。
      if (section == 'next' &&
          !filtering &&
          (repo.unassignedMemos.isNotEmpty ||
              repo.unassignedActionCount > 0 ||
              (repo.intakeFeatures.unassignedItems &&
                  repo.closedUnassigned.isNotEmpty)))
        ...unassignedGroup(ownListed)
      else if (section == 'next' && filtering && ownListed.isNotEmpty) ...[
        sectionHeading('プロジェクト未定', key: const Key('next-unassigned')),
        entryCard([
          for (final item in ownListed) unassignedOwnRow(item),
        ], key: const Key('unassigned-own')),
      ],
      // 連絡待ちのまとまり。見直す日が来たものは、先頭の「連絡待ちの確認」に出している。
      if (waitRest.isNotEmpty) ...[
        sectionHeading(
          '連絡待ち（${waitRest.length}件）',
          key: const Key('next-waiting'),
          note:
              '人に頼んだこと・返事を待っていることです。${sectionLabels[section]}の件数には入れていません。頼んだ日の古い順です。見直す日を付けると、その日に先頭の「連絡待ちの確認」へ出ます。',
        ),
        entryCard([for (final e in waitRest) crossEntry(e)]),
      ],
      // 先待ちのまとまり。絞り込み中は出さない（先の項目が片付くまで取りかかれないため）。
      if (blocked.isNotEmpty && !filtering) ...[
        sectionHeading(
          '先待ち（${blocked.length}件）',
          key: const Key('next-blocked'),
          note:
              '先に済ませることが残っている項目です。${sectionLabels[section]}の件数には含みます。先の項目が片付くと、先頭の「動けるようになった項目」に出ます。',
        ),
        entryCard([for (final e in blocked) crossEntry(e)]),
      ],
      if (routines.isNotEmpty) ...[
        const SizedBox(height: 24),
        Card(
          child: ExpansionTile(
            key: const Key('next-routines'),
            title: Text('定例（次の回を待っているもの ${routines.length}件）'),
            subtitle: Text(
              '毎日・毎週などの定例は、期日が来た回だけを上の期日の欄に出します。最も近い回は ${dateWithWeekday(routines.first.$3.due!)} です。',
            ),
            childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: dividedRows([
              for (final e in routines) crossEntry(e),
            ], gap: 4),
          ),
        ),
      ],
      if (resting.isNotEmpty) ...[
        SizedBox(height: routines.isEmpty ? 24 : 12),
        Card(
          child: ExpansionTile(
            key: const Key('next-resting'),
            title: Text('見直す日まで休ませている項目（${resting.length}件）'),
            subtitle: const Text('見直す日が来ると元の一覧に戻ります。'),
            childrenPadding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            // 行の操作が次の行に付いて見えないよう、ほかの一覧と同じく線で区切る。
            children: dividedRows([
              for (final e in resting) crossEntry(e),
            ], gap: 4),
          ),
        ),
      ],
      if (empty.isNotEmpty && count[section] != 0)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(
            '${sectionLabels[section]}がないプロジェクト: ${empty.map((p) => p.title).join('、')}',
            key: const Key('next-empty-projects'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      // 移した項目の数（プロジェクト未定の行動は次の一手の画面にだけ数える）。
      if (somedays + (section == 'next' ? repo.unassignedSomedayCount : 0)
          case final n when n > 0)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: InkWell(
            key: const Key('next-someday'),
            onTap: () => widget.onNavigate('someday'),
            child: Text(
              '「いつかやる」へ移した${sectionLabels[section]}$n件は、「いつかやる」の画面にあります。',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
          ),
        ),
    ];
  }
}
