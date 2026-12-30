import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/decisions.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/capture_service.dart' show CaptureResult;
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../notice.dart';
import '../undo.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_detail_page.dart';

/// 決めたことの一覧（プロジェクトの画面の欄）と、似た未解決の行に出す「前に決めています」。
/// 一覧と似ているかの判定は本体が作る。アプリは出すだけで、どうするかは本人が選ぶ（自動では何も変えない）。
extension HubDecisions on HubViewState {
  /// 初めに並べる件数。残りは「ほかN件を表示」で出す。
  static const _first = 5;

  /// プロジェクトの画面の「決めたこと」。採用した方針（これからAIが守ること）とは別の欄にし、方針の画面へも移れるようにする。
  List<Widget> decisionsSection(HubProject project) {
    final list = repo.decisionsFor(project.id);
    if (!repo.intakeFeatures.decisions || project.merged || list == null) {
      return const [];
    }
    if (list.decisions.isEmpty && list.plain.isEmpty) return const [];
    final shown = decisionsExpanded
        ? list.decisions
        : list.decisions.take(_first).toList();
    final rest = list.total + list.redecidedTotal - list.decisions.length;
    return [
      sectionHeading(
        '決めたこと（${list.total}件）',
        key: const Key('project-decisions'),
        note: '選択肢から決めた問いと、答え合わせの日を付けて決めた問いです。これからAIに守ってほしいことは「方針」に分けています。',
        trailing: [
          TextButton(
            key: const Key('decisions-policies'),
            onPressed: () => widget.onNavigate('candidates'),
            child: const Text('いま有効な方針を見る'),
          ),
        ],
      ),
      if (list.decisions.isNotEmpty)
        groupCard([for (final d in shown) _decisionTile(project, d)]),
      if (list.decisions.length > _first)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('decisions-more'),
            onPressed: () =>
                refresh(() => decisionsExpanded = !decisionsExpanded),
            child: Text(
              decisionsExpanded
                  ? '先頭の$_first件だけにする'
                  : 'ほか${list.decisions.length - _first}件を表示',
            ),
          ),
        ),
      if (decisionsExpanded && rest > 0)
        fieldNote(context, 'さらに古い$rest件は、Mac miniで「ctx decisions」を実行すると読めます。'),
      if (list.plain.isNotEmpty)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const Key('decisions-plain'),
            onPressed: () =>
                refresh(() => plainDecisionsShown = !plainDecisionsShown),
            child: Text(
              plainDecisionsShown
                  ? 'ほかの決まった問いを閉じる'
                  : 'ほかの決まった問い ${list.plainTotal}件',
            ),
          ),
        ),
      if (plainDecisionsShown && list.plain.isNotEmpty) ...[
        groupCard([for (final d in list.plain) _plainTile(project, d)]),
        if (list.plainTotal > list.plain.length)
          fieldNote(context, '新しい${list.plain.length}件を並べています。'),
      ],
    ];
  }

  Widget _decisionTile(HubProject project, Decision d) {
    final requested = repo.decisionListRequestIdFor(d.resolution) != null,
        memo = repo.inputRecord(d.inputId),
        item = currentItem(d.projectId, d.itemKey),
        theme = Theme.of(context);
    final lines = [
      '${d.decidedOn} → ${d.outcome}${d.redecidedOn == null ? '' : '（${d.redecidedOn}に決め直した）'}',
      if (d.reason != null) '理由: ${d.reason}',
      if (d.passed.isNotEmpty) '見送った案: ${d.passed.join('・')}',
      ?d.checkText,
      if (requested) '依頼済み（反映待ち）',
    ];
    return ListTile(
      key: Key('decision-${d.resolution}'),
      dense: true,
      title: Text(
        clip(d.question, 200),
        style: d.redecidedOn == null
            ? null
            : TextStyle(color: theme.colorScheme.onSurfaceVariant),
      ),
      subtitle: Text(lines.join('\n')),
      onTap: item == null ? null : () => openItemDetail(d.projectId, item),
      trailing: PopupMenuButton<VoidCallback>(
        key: Key('decision-menu-${d.resolution}'),
        tooltip: 'この決めたことの操作',
        icon: const Icon(Icons.more_horiz),
        enabled: memo != null || (!requested && !busy && d.redecidedOn == null),
        onSelected: (action) => action(),
        itemBuilder: (_) => [
          if (memo != null)
            PopupMenuItem(
              value: () => open(memo.id),
              child: const Text('元のメモを開く'),
            ),
          if (!requested && !busy && d.redecidedOn == null)
            PopupMenuItem(
              value: () => _listDecision(project, d.resolution, 'exclude'),
              child: const Text('決めたことから外す'),
            ),
        ],
      ),
    );
  }

  Widget _plainTile(HubProject project, PlainResolved d) {
    final requested = repo.decisionListRequestIdFor(d.resolution) != null;
    return ListTile(
      key: Key('plain-decision-${d.resolution}'),
      dense: true,
      title: Text(clip(d.question, 200)),
      // ボタンは題の下に置く（横に置くと、狭い画面と大きな文字で題が読めなくなる）。
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${d.decidedOn}に決まった${requested ? '・依頼済み（反映待ち）' : ''}'),
          if (!requested)
            TextButton(
              key: Key('decision-include-${d.resolution}'),
              onPressed: busy
                  ? null
                  : () => _listDecision(project, d.resolution, 'include'),
              child: const Text('決めたことに入れる'),
            ),
        ],
      ),
    );
  }

  Future<void> _listDecision(
    HubProject project,
    String resolution,
    String action,
  ) => _send(
    () => c.requestDecisionList(project.id, resolution, action),
    '「${decisionMarkActionLabels[action]}」を依頼しました。Mac miniで処理されると一覧に反映されます。',
  );

  Future<void> _send(
    Future<CaptureResult> Function() request,
    String saved, {
    ReportedItem? reported,
    List<CaptureResult> also = const [],
  }) async {
    try {
      final result = await request();
      if (mounted) {
        requestNotice(
          context,
          c,
          result,
          saved,
          reported: reported,
          also: also,
        );
      }
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 前に決めた問いと似ている未解決の行の下に出す、前の結論と3つの返事。似た問いがなければ何も出さない。
  /// [answer]を渡すと、返事を送るところを任せる（「確認」では、ほかの答えと同じ順番で送り、「今回の答え」に残す）。
  Widget decisionRepeatBox(
    HubProject project,
    NowItemRef item, {
    void Function(String said, Future<void> Function() send)? answer,
  }) {
    if (!repo.intakeFeatures.decisions || project.merged) {
      return const SizedBox.shrink();
    }
    final repeat = repo.decisionRepeatFor(project.id, item);
    if (repeat == null) return const SizedBox.shrink();
    final look = HubLook.of(context),
        d = repeat.decision,
        tag = item.key.substring(0, 12),
        replied = repo.decisionReplyRequestFor(item.key),
        reported = repo.itemRequestIdFor(item.key) != null;
    if (replied?.action == 'different') return const SizedBox.shrink();
    HubLink choice(String name, String label, Future<void> Function() send) =>
        HubLink(
          label,
          key: Key('decision-$name-$tag'),
          onPressed: c.captureWarning != null || answer == null && busy
              ? null
              : answer == null
              ? send
              : () => answer(label, send),
        );
    final before = [
      if (d.chosen != null) '前の問い: ${clip(d.question, 120)}',
      if (d.reason != null) '理由: ${d.reason}',
      if (d.passed.isNotEmpty) '見送った案: ${d.passed.join('・')}',
      ?d.checkText,
    ];
    return Padding(
      key: Key('decision-repeat-$tag'),
      padding: const EdgeInsets.only(top: 6),
      child: HubNote(
        children: [
          PhraseText(
            repeat.text(hubToday()),
            style: look.noteStyle.copyWith(
              color: look.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (before.isNotEmpty) ...[
            const SizedBox(height: 4),
            SelectableText(before.join('\n'), style: look.bodyStyle),
          ],
          if (!reported)
            Padding(
              padding: EdgeInsets.only(top: look.touch ? 0 : 4),
              child: replied != null
                  ? Text(
                      '「${decisionMarkActionLabels[replied.action]}」を依頼済み（反映待ち）',
                      style: look.noteStyle,
                    )
                  : Wrap(
                      spacing: 18,
                      runSpacing: 2,
                      children: [
                        choice(
                          'keep',
                          '前の結論のまま',
                          () => _keepDecision(project, item, repeat),
                        ),
                        if (!repeat.revisiting)
                          choice(
                            'revisit',
                            '考え直す',
                            () => _reply(project, item, repeat, 'revisit'),
                          ),
                        choice(
                          'different',
                          '別の問い',
                          () => _reply(project, item, repeat, 'different'),
                        ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  Future<void> _reply(
    HubProject project,
    NowItemRef item,
    DecisionRepeat repeat,
    String action,
  ) => _send(
    () => c.requestDecisionReply(
      project.id,
      item.key,
      repeat.decision.resolution,
      action,
    ),
    action == 'revisit'
        ? '「考え直す」を依頼しました。この問いが決まると、前の結論を決め直したものとして残ります。'
        : '「別の問い」を依頼しました。Mac miniで処理されると、この問いには出なくなります。',
  );

  /// 前の結論のまま、似た未解決を解決にする。「考え直す」とした後なら、先にそれを取り消す（取り消さずに解決にすると、決め直したことになるため）。
  Future<void> _keepDecision(
    HubProject project,
    NowItemRef item,
    DecisionRepeat repeat,
  ) async {
    if (!await confirmAction(
          '前の結論のままにする',
          '${item.shown}\n\n${repeat.text(hubToday())}\n\n前の結論を変えずに、この問いを決まったことにするよう依頼します。元のメモは変わりません。',
          '決まったことにする',
        ) ||
        !mounted) {
      return;
    }
    // 続けて送った「考え直す」の取り消しも、案内の「取り消す」で一緒に取り下げる。
    final also = <CaptureResult>[];
    await _send(
      () async {
        if (repeat.revisiting) {
          final kept = await c.requestDecisionReply(
            project.id,
            item.key,
            repeat.decision.resolution,
            'keep',
          );
          // 取り消しの保存を確かめられないまま解決にすると、決め直したことになりうるので、続けない。
          if (!kept.saved) return kept;
          also.add(kept);
        }
        // 本体は2つの依頼をどちらの順で処理しても、前の結論のままにする。
        return c.requestItemResolution(
          project.id,
          item.key,
          'resolve',
          keeping: repeat,
        );
      },
      '前の結論のまま、「${clip(item.shown, 40)}」を決まったことにしました。',
      reported: reportedItem(project.id, item),
      also: also,
    );
  }
}
