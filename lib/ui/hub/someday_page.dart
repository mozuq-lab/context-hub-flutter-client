import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/capture_service.dart';
import '../labels.dart';
import '../notice.dart';
import '../undo.dart';
import '../parts.dart';
import 'confirm_card.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'resume_section.dart';

/// 「いつかやる」の画面と、移す・見直す操作（いまやる・まだ休む・このまま置く・もうやらない）。
extension HubSomeday on HubViewState {
  /// 始める操作と、一覧から外す操作の名前（「確認」の「「いつかやる」の見直し」とそろえる）。プロジェクトは、休みと対になる言葉にする。
  ({String start, String drop}) somedayNames(SomedayEntry e) =>
      e.kind == 'project'
      ? (start: 'また始める', drop: '終わりにする')
      : (start: 'いまやる', drop: 'もうやらない');

  /// 項目を「いつかやる」へ移す、または元の欄（次の一手・未解決）へ戻すよう依頼する。移すかは本人が決め、AIは移さない。
  /// [projectId]は項目の置き場（プロジェクト未定もある）。
  Future<void> somedayItem(String projectId, NowItemRef item) async {
    final back = item.someday;
    if (!await confirmAction(
          back ? '「いつかやる」から戻す' : '「いつかやる」へ移す',
          back
              ? '${item.shown}\n\n項目を元の欄（${item.section == 'next' ? '次の一手' : 'まだ決めていないこと'}）へ戻すよう依頼します。'
              : '${item.shown}\n\n今は取り組まない項目として「いつかやる」へ移します。「次の一手」の件数からは外れ、「いつかやる」の画面でまとめて見直せます。いつでも戻せます。${item.action ? '' : '\n\nAIが書いた行は、次のAIの作業の記録で言い回しが変わると「いつかやる」から外れます（Vaultの「HOME.md」に示します）。長く置くなら、先に「やることにする」で引き取ってください。'}',
          back ? '戻す' : '移す',
        ) ||
        !mounted) {
      return;
    }
    await somedayRequest(
      () => c.requestItemSomeday(projectId, item.key, back ? 'back' : 'move'),
      back ? '戻す依頼を保存しました。' : '「いつかやる」へ移す依頼を保存しました。',
    );
  }

  /// 「いつかやる」の依頼を送り、結果を知らせる。
  /// 保存できたかを返す。
  Future<bool> somedayRequest(
    Future<CaptureResult> Function() send,
    String done, {
    ReportedItem? reported,
  }) async {
    try {
      final result = await send();
      if (mounted) {
        requestNotice(
          context,
          c,
          result,
          '${done}Mac miniで処理されると反映されます。',
          reported: reported,
        );
      }
      return result.saved;
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
      return false;
    }
  }

  /// 「いつかやる」の画面。本人が移した項目・休止中のプロジェクト・置いたアイデアを、見直していない順に並べる。
  /// 行ごとに「いまやる・このまま置く・もうやらない」（プロジェクトは「また始める・まだ休む・終わりにする」）を選ぶ。
  /// どれを移すか・始めるかは本人が決め、AIは決めない。
  List<Widget> somedayView() {
    final today = hubToday(),
        entries = repo.somedayEntries,
        days = repo.intakeFeatures.somedayReviewDays,
        stale = repo.staleSomedayEntries(today).length;
    if (!repo.intakeFeatures.someday && entries.isEmpty) {
      return [
        title('いつかやる', '今は取り組まないことを、置いておくところです。'),
        const Text('Mac miniの本体が「いつかやる」に対応していません。本体を更新すると使えます。'),
      ];
    }
    return [
      title(
        'いつかやる',
        '今は取り組まない次の一手・まだ決めていないこと、休んでいるプロジェクト、置いておくアイデアです。最後に見直した日の古い順です。'
            '\n$days日以上見直していないもの: $stale件 · 読み込み: ${timeLabel(repo.snapshot.loadedAt)}',
      ),
      if (repo.somedayGeneratedAt == null)
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            '本体がまだ一覧を作っていません。Mac miniで処理されると表示されます。',
            key: Key('someday-missing'),
          ),
        )
      else if (entries.isEmpty)
        const Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            '「いつかやる」は空です。「次の一手」で項目を押して「ほか」の「「いつかやる」へ移す」を選ぶか、アイデアの画面から置けます。',
            key: Key('someday-empty'),
          ),
        ),
      if (entries.isNotEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 2, 14, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: dividedRows([
                for (final e in entries) somedayRow(e, today, days),
              ]),
            ),
          ),
        ),
      const SizedBox(height: 12),
      Text(
        'いまやる: 項目は、元の欄へ戻します。アイデアは、始めた記録を残し、続けて次の一手を足せます。\n'
        'また始める: 休んでいるプロジェクトを、進行中にします。\n'
        'このまま置く: 見直した日だけを今日にします（一覧の後ろへ回ります）。\n'
        '${repo.intakeFeatures.projectResume ? 'まだ休む: 見直した日を今日にし、次にまた始めるかを考える日を決められます。\n' : ''}'
        'もうやらない・終わりにする: 一覧から外します。元のメモは残り、また始めたり、元に戻したりできます。'
        '${repo.intakeFeatures.ideaClose ? '\n「いまやる」「もうやらない」にしたアイデアは、アイデアの画面の「しまったアイデア」に移ります（そこから一覧へ戻せます）。' : ''}',
        style: const TextStyle(fontSize: 12),
      ),
    ];
  }

  /// 「いつかやる」の1行。種類ごとの依頼が反映待ちなら、操作の代わりにそう示す。
  Widget somedayRow(SomedayEntry e, String today, int reviewDays) {
    final tag = digest(e.ref).substring(0, 12),
        stale = e.stale(today, reviewDays),
        project = e.kind == 'project' ? repo.projects[e.id] : null,
        item = e.kind == 'item' ? currentItem(e.scope!, e.id) : null,
        pending = switch (e.kind) {
          'item' =>
            repo.somedayRequestIdFor(e.id) != null ||
                repo.itemRequestIdFor(e.id) != null ||
                repo.waitRequestIdFor(e.id) != null,
          'project' =>
            repo.somedayReviewRequestIdFor('project', e.id) != null ||
                repo.projectStatusRequestIdFor(e.id) != null,
          _ => repo.somedayReviewRequestIdFor('idea', e.id) != null,
        },
            // 操作に使う今の状態が読めない行（項目一覧やプロジェクトの定義が古い・欠けている）には操作を出さない。
            actionable =
            repo.intakeFeatures.someday &&
            switch (e.kind) {
              'item' => item != null && item.someday,
              'project' =>
                project != null &&
                    !project.merged &&
                    project.lifecycle == 'paused' &&
                    project.definitionHash != null,
              _ => repo.ideaRecord(e.id) != null,
            },
        kind = switch (e.kind) {
          'item' => [?e.place, if (e.section == 'open') 'まだ決めていないこと'].join('・'),
          'project' => '休んでいるプロジェクト',
          _ => 'アイデア',
        },
        sinceLabel = switch (e.kind) {
          'item' => '移した日',
          'project' => '休みにした日',
          _ => '置いた日',
        },
        age = e.days(today);
    return KeyedSubtree(
      key: Key('someday-$tag'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => openSomeday(e),
            child: Text(e.shown, style: const TextStyle(fontSize: 15)),
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (kind.isNotEmpty) kind,
              if (e.since != null) '$sinceLabel ${e.since}',
              age == null
                  ? '見直した記録なし'
                  : e.reviewed == e.since
                  ? '置いてから$age日'
                  : '見直してから$age日',
              if (e.resumeOn != null) 'また始めるかを考える日 ${e.resumeOn}',
            ].join(' · '),
            style: TextStyle(
              fontSize: 12,
              color: stale || e.resumeDue(today)
                  ? Theme.of(context).colorScheme.error
                  : null,
            ),
          ),
          // 休止したときに残した再開の手がかりを、見直す判断の材料として添える。
          if (e.kind == 'project')
            if (repo.statusNoteFor(e.id) case final closing?)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '${statusNoteLabels[closing.status]}: ${closing.note.replaceAll('\n', ' / ')}',
                  key: Key('someday-status-note-$tag'),
                  style: const TextStyle(fontSize: 13),
                ),
              ),
          if (pending)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('依頼済み（反映待ち）', style: noteStyle(context)),
            )
          else if (actionable)
            Wrap(
              spacing: 4,
              children: [
                TextButton.icon(
                  key: Key('someday-start-$tag'),
                  onPressed: busy ? null : () => startSomeday(e, item, project),
                  icon: const Icon(Icons.play_arrow_outlined, size: 15),
                  label: Text(somedayNames(e).start),
                ),
                // 休止中のプロジェクトは、対応する本体では次に再開を考える日も選べる。
                if (project != null && repo.intakeFeatures.projectResume)
                  TextButton.icon(
                    key: Key('someday-rest-$tag'),
                    onPressed: busy ? null : () => restProject(e),
                    icon: const Icon(Icons.schedule, size: 15),
                    label: const Text('まだ休む'),
                  )
                else
                  TextButton.icon(
                    key: Key('someday-keep-$tag'),
                    onPressed: busy || e.reviewed == today
                        ? null
                        : () => keepSomeday(e),
                    icon: const Icon(Icons.schedule, size: 15),
                    label: Text(e.reviewed == today ? '今日見直し済み' : 'このまま置く'),
                  ),
                TextButton.icon(
                  key: Key('someday-drop-$tag'),
                  onPressed: busy ? null : () => dropSomeday(e, project),
                  icon: const Icon(Icons.close, size: 15),
                  label: Text(somedayNames(e).drop),
                ),
              ],
            ),
        ],
      ),
    );
  }

  /// 「いつかやる」の行の元を開く。項目は置き場、プロジェクトはその画面、アイデアは記録。
  void openSomeday(SomedayEntry e) {
    switch (e.kind) {
      // プロジェクト未定の行動は、移している間はほかの一覧に出ない。この画面で決める。
      case 'item' when e.scope == unassignedScope:
        notice(context, 'プロジェクト未定の項目です。「いまやる」で、次の一手へ戻せます。');
      case 'item':
        widget.onNavigate('project:${e.scope}');
      case 'project':
        widget.onNavigate('project:${e.id}');
      default:
        if (repo.ideaRecord(e.id) case final record?) open(record.id);
    }
  }

  /// 始めた・やめたアイデアが「しまったアイデア」へ移ることの添え書き（対応する本体だけ）。
  String get closedIdeaNote => repo.intakeFeatures.ideaClose
      ? 'アイデアの一覧からも外れ、アイデアの画面の「しまったアイデア」に移ります（戻せます）。'
      : '';

  /// いまやる・また始める。項目は元の欄へ戻し、プロジェクトは進行中にし、アイデアは始めた記録を残して次の一手の追加を開く。
  Future<void> startSomeday(
    SomedayEntry e,
    NowItemRef? item,
    HubProject? project,
  ) async {
    final (body, ok) = switch (e.kind) {
      'item' => (
        'この項目を元の欄（${e.section == 'open' ? 'まだ決めていないこと' : '次の一手'}）へ戻すよう依頼します。',
        '戻す',
      ),
      'project' => ('このプロジェクトを進行中に戻すよう依頼します。', '進行中にする'),
      _ => (
        '${repo.intakeFeatures.actions ? 'このアイデアを始めたと記録し、「いつかやる」から外すよう依頼します。続けて最初の次の一手を足せます（足さなくても構いません）。' : 'このアイデアを始めたと記録し、「いつかやる」から外すよう依頼します。'}$closedIdeaNote',
        'いまやる',
      ),
    };
    if (c.confirmComplete &&
        (!await confirmAction(
              somedayNames(e).start,
              '${e.shown}\n\n$body',
              ok,
            ) ||
            !mounted)) {
      return;
    }
    switch (e.kind) {
      case 'item':
        await somedayRequest(
          () => c.requestItemSomeday(e.scope!, e.id, 'back'),
          '「${clip(e.shown, 40)}」を元の欄へ戻します。',
        );
      case 'project':
        await somedayRequest(
          () =>
              c.requestProjectStatus(e.id, project!.definitionHash!, 'active'),
          '「${clip(e.shown, 40)}」を進行中に戻します。',
        );
      default:
        final saved = await somedayRequest(
          () => c.requestSomedayReview('idea', e.id, 'start'),
          '「${clip(e.shown, 40)}」を始めました。',
        );
        if (saved && mounted && repo.intakeFeatures.actions) await addAction();
    }
  }

  /// このまま置く（見直した日だけを今日にする）。
  Future<void> keepSomeday(SomedayEntry e) => somedayRequest(
    () => e.kind == 'item'
        ? c.requestItemSomeday(e.scope!, e.id, 'keep')
        : c.requestSomedayReview(e.kind, e.id, 'keep'),
    '見直した日を依頼しました。',
  );

  /// もうやらない・終わりにする。項目は「もうやらない」にして外し、アイデアは一覧から外す。プロジェクトは、残っているものの行き先と
  /// 締めのひとことを聞いてから、終わりにする（ほかの画面から終わりにするときと同じ）。
  /// 「確認」の「今回の答え」に残す言葉があれば返す。
  Future<Object?> dropSomeday(SomedayEntry e, HubProject? project) async {
    if (e.kind == 'project') return restOrFinish(project!, 'done');
    final item = e.kind == 'item',
        body = item
            ? 'この項目を「もうやらない」にして外します。元のメモは残り、外した項目は元に戻せます。'
            : 'このアイデアをやめたと記録し、「いつかやる」から外すよう依頼します。アイデアの記録は残ります。$closedIdeaNote';
    if (c.confirmComplete &&
        (!await confirmAction(
              somedayNames(e).drop,
              '${e.shown}\n\n$body',
              '外す',
            ) ||
            !mounted)) {
      return null;
    }
    return somedayRequest(
      () => item
          ? c.requestItemResolution(
              e.scope!,
              e.id,
              'exclude',
              reason: 'outdated',
            )
          : c.requestSomedayReview('idea', e.id, 'drop'),
      '「${clip(e.shown, 40)}」を外しました。',
      reported: item ? (scope: e.scope!, itemKey: e.id, shown: e.shown) : null,
    );
  }
}
