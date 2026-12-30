import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/decision_checks.dart' show decisionCheckOutcomeLabels;
import '../../core/decisions.dart';
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/capture_service.dart' show CaptureResult;
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/selectable_phrase.dart';
import '../undo.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_detail_page.dart';
import 'next_facts.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'project_closed.dart';
import 'project_pane.dart';

/// 決めたことの一覧（プロジェクトの画面の欄）と、似た未解決の行に出す「前に決めています」。
/// 一覧と似ているかの判定は本体が作る。アプリは出すだけで、どうするかは本人が選ぶ（自動では何も変えない）。
extension HubDecisions on HubViewState {
  /// 決めたことの行の名前（右の欄に出しているものを覚えるため）。
  static const _prefix = 'decision:';
  static const _name = 'decisions', _plainName = 'decisions-plain';

  /// プロジェクトの画面の「決めたこと」。決めた文を並べ、押すと、問い・理由・もとのメモと操作を出す。
  Widget? decisionsPart(HubProject project, NextView view) {
    final list = repo.decisionsFor(project.id);
    if (!repo.intakeFeatures.decisions || project.merged || list == null) {
      return null;
    }
    if (list.decisions.isEmpty && list.plain.isEmpty) return null;
    final look = HubLook.of(context),
        rest = list.total + list.redecidedTotal - list.decisions.length,
        whole =
            nextOpened.contains(_name) || list.decisions.length <= _first + 1;
    return screenPart('project-decisions', [
      nextInset(
        HubSection(
          '決めたこと',
          key: const Key('project-decisions'),
          count: list.total == 0 ? null : list.total,
        ),
      ),
      ...cutList(
        _name,
        '決めたこと',
        list.decisions,
        limit: _first,
        (d, _) => _decisionRow(d, view),
      ),
      if (whole && rest > 0)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'さらに古い$rest件は、Mac miniで「ctx decisions」を実行すると読めます。',
              style: look.noteStyle,
            ),
          ),
        ),
      if (list.plain.isNotEmpty)
        HubFold(
          list.decisions.isEmpty ? '決まった問い' : 'ほかの決まった問い',
          tapKey: const Key(_plainName),
          note: '${list.plainTotal}件',
          open: nextOpened.contains(_plainName),
          onChanged: (open) => refresh(
            () => open
                ? nextOpened.add(_plainName)
                : nextOpened.remove(_plainName),
          ),
          children: [
            foldNote('決めたことを書かずに、決まったことにした問いです。残しておきたいものは、「決めたこと」に入れられます。'),
            for (final (i, d) in list.plain.indexed)
              _plainRow(project, d, first: i == 0),
            if (list.plainTotal > list.plain.length)
              foldNote('新しい${list.plain.length}件を並べています。'),
          ],
        ),
    ]);
  }

  /// 初めに並べる件数。
  static const _first = 5;

  Widget _decisionRow(Decision d, NextView view) {
    final look = HubLook.of(context),
        id = '$_prefix${d.resolution}',
        when = nextWritten(d.decidedOn, view.today),
        text = clip(d.chosen ?? d.question, 200),
        note = [
          if (d.chosen != null) clip(d.question, 80),
          if (d.redecidedOn case final on?)
            '${nextWritten(on, view.today)}に決め直した'
          else if (d.check case (state: != 'waiting', checkOn: _, note: _))
            d.checkText!,
          if (repo.decisionListRequestIdFor(d.resolution) != null) '反映待ち',
        ].join('・');
    return HubRow(
      key: Key('decision-${d.resolution}'),
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: const Center(child: DiamondMark(DiamondState.sent)),
      ),
      text: text,
      note: note.isEmpty ? null : note,
      when: when,
      shape: view.shape,
      selected: nextPicked == id,
      focusNode: nextLine(id),
      semanticLabel: [
        text,
        '決めたこと',
        when,
        if (note.isNotEmpty) note,
      ].join('、'),
      onTap: () => openPane(id, wide: view.wide),
    );
  }

  /// 右の欄（下から出る面）に出す、決めたことの中身と操作。[id]がこのプロジェクトの決めたことでなければnull。
  PaneDetail? decisionDetail(HubProject project, String id, {FocusNode? close}) {
    if (!id.startsWith(_prefix)) return null;
    final d = repo
        .decisionsFor(project.id)
        ?.decisions
        .where((d) => '$_prefix${d.resolution}' == id)
        .firstOrNull;
    if (d == null) return null;
    final look = HubLook.of(context),
        today = hubToday(),
        item = currentItem(d.projectId, d.itemKey),
        source = nextSource(d.inputId, item: d.question),
        requested = repo.decisionListRequestIdFor(d.resolution),
        // 元に戻す（考え直す）依頼などが、反映を待っているか。
        waiting = item == null ? null : repo.returningItem(item.key),
        again = item != null && item.resolved && d.redecidedOn == null;
    return (
      id: id,
      label: '決めたことの中身と操作',
      parts: [
        nextInset(
          SourceThread(
            markHeight: look.iconBox,
            mark: const DiamondMark(DiamondState.sent),
            head: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(height: paneHeadInset),
                      Semantics(
                        header: true,
                        liveRegion: closeNextSheet == null,
                        child: SelectablePhrase(
                          d.chosen ?? d.question,
                          style: look.sectionStyle(),
                        ),
                      ),
                      Text(
                        '${nextWritten(d.decidedOn, today)}に${d.chosen == null ? '決まった' : '決めた'}',
                        style: look.noteStyle,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                paneCloseButton(focus: close),
              ],
            ),
            sources: [
              if (source != null)
                sourceView(source, key: const Key('source-record')),
            ],
          ),
        ),
        if (requested != null)
          nextInset(
            waitingLine('一覧の変更は、まだ反映されていません。', requestId: requested),
          ),
        if (waiting != null)
          nextInset(waitingLine(waitingWords(back: waiting))),
        nextInset(
          nextFactList([
            for (final (label, value) in [
              if (d.chosen != null) ('問い', d.question),
              if (d.reason != null) ('理由', d.reason!),
              if (d.passed.isNotEmpty) ('見送った案', d.passed.join('・')),
              if (d.check case (:final state, :final checkOn, :final note))
                (
                  '答え合わせ',
                  state == 'waiting'
                      ? '${nextWritten(checkOn, today)}に聞きます'
                      : '${decisionCheckOutcomeLabels[state]}${note == null ? '' : '（$note）'}',
                ),
              if (d.redecidedOn case final on?)
                ('決め直した日', nextWritten(on, today)),
            ])
              (
                key: null,
                label: label,
                value: value,
                note: null,
                late: false,
                onTap: null,
              ),
          ]),
        ),
        nextInset(
          Wrap(
            spacing: 18,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (again && waiting == null)
                OutlinedButton(
                  key: Key('decision-again-${d.resolution}'),
                  onPressed: busy
                      ? null
                      : () => leaveNext(() => reopenItem(project.id, item)),
                  child: const Text('考え直す'),
                ),
              if (requested == null && d.redecidedOn == null)
                HubLink(
                  '決めたことから外す',
                  key: Key('decision-exclude-${d.resolution}'),
                  onPressed: busy
                      ? null
                      : () => leaveNext(
                          () => _listDecision(project, d.resolution, 'exclude'),
                        ),
                ),
              if (item != null)
                HubLink(
                  'これまでの動き',
                  key: Key('decision-detail-${d.resolution}'),
                  onPressed: () =>
                      leaveNext(() => openItemDetail(d.projectId, item)),
                ),
            ],
          ),
        ),
        if (again && waiting == null)
          nextInset(
            PhraseText(
              '「考え直す」を押すと、「まだ決めていないこと」に戻します。決めた記録は残ります。',
              style: look.noteStyle,
            ),
          ),
      ],
    );
  }

  /// 決めたことを書かずに、決まったことにした問いの1行。
  Widget _plainRow(
    HubProject project,
    PlainResolved d, {
    required bool first,
  }) {
    final requested = repo.decisionListRequestIdFor(d.resolution) != null;
    return closedLine(
      key: Key('plain-decision-${d.resolution}'),
      first: first,
      text: clip(d.question, 200),
      note: '${nextWritten(d.decidedOn, hubToday())}に決まった',
      waiting: requested ? '反映待ち' : null,
      label: '決めたことに入れる',
      tapKey: Key('decision-include-${d.resolution}'),
      onPressed: busy
          ? null
          : () => _listDecision(project, d.resolution, 'include'),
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
    String? reported,
    List<CaptureResult> also = const [],
  }) async {
    try {
      final result = await request();
      told.show(
        (at) =>
            requestNotice(at, c, result, saved, reported: reported, also: also),
      );
    } catch (e) {
      tellFailure(e);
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
      reported: item.shown,
      also: also,
    );
  }
}
