import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/attention.dart' show attentionComplete;
import '../../core/confirm_list.dart';
import '../../core/decision_checks.dart'
    show
        DecisionCheckView,
        addMonthsClamped,
        decisionCheckOutcomeLabels,
        elapsedLabel;
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip, plainInline;
import '../../core/repository.dart';
import '../../core/review_candidates.dart';
import '../dialogs/capture_dialog.dart' show showCapture;
import '../dialogs/decision_check_dialog.dart';
import '../dialogs/options_dialog.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/tap.dart';
import '../review_view.dart';
import '../undo.dart';
import 'candidate_drops.dart';
import 'columns.dart';
import 'confirm_card.dart';
import 'confirm_page.dart';
import 'confirm_policies.dart';
import 'decisions_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_candidates.dart';
import 'next_page.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'options_section.dart';
import 'project_actions.dart';
import 'resume_section.dart';
import 'screen_head.dart';
import 'session.dart';
import 'someday_page.dart';
import 'unassigned_section.dart';

/// 「確認」で、急がないものを種類ごとにまとめて決める画面。
///
/// どの種類も、題・補足・もとのメモ・答えのボタンを1件ずつ縦に並べる。答えは1回押せば送り、反映されるまでは
/// 画面下の「取り消す」と「今回の答え」から取り消せる。方針の候補だけは、いくつか選んでから下の帯で決める（confirm_policies.dart）。
extension HubConfirmGroups on HubViewState {
  Widget confirmGroupScreen(
    ConfirmGroup group,
    ConfirmGroups groups,
    List<Widget> notices,
  ) {
    final count = groups.count(group);
    return columns(
      at: 'review-${group.name}',
      rows: _rowIds(group, groups),
      notices: notices,
      // 選んでいる間は、下の帯へTabで1回で移れるように、一覧をまとめて1つの区画にする（中は矢印で動く）。
      oneStop: group == ConfirmGroup.candidate ? pickingCandidates : null,
      bottom: switch (group) {
        ConfirmGroup.policy when count > 0 => (_) => nextInset(
          policyBar(groups),
        ),
        ConfirmGroup.candidate when count > 0 && pickingCandidates => (
          _,
        ) => nextInset(candidateBar(groups.next)),
        _ => null,
      },
      middle: (frame) => [
        _groupHead(group, count, wide: frame.wide),
        SizedBox(height: frame.wide ? 30 : 20),
        if (count == 0)
          nextInset(_allSeen())
        else
          ...switch (group) {
            ConfirmGroup.done => _doneRows(groups),
            ConfirmGroup.stall => stallRows(groups),
            ConfirmGroup.check => _checkRows(groups),
            ConfirmGroup.proposal => _proposalRows(groups),
            ConfirmGroup.candidate => candidateList(
              listView(groups.next, frame),
            ),
            ConfirmGroup.policy => policyRows(groups, frame),
            ConfirmGroup.open => _openRows(groups, frame),
            ConfirmGroup.draft => _draftRows(groups),
            ConfirmGroup.someday => somedayRows(groups),
          },
        if (group == ConfirmGroup.open) ...[
          ?foldedRows(
            _shelvedName,
            'いまは決めないもの',
            '見直す日まで休ませているものと、先に済ませることが残っているものなどです。件数には入れていません。',
            groups.shelved,
            listView(groups.openList, frame),
          ),
          ?foldedRows(
            _readingsName,
            'AIの読み取り',
            'AIがメモや作業の記録から読み取った現在地で、まだ確かめていないものです。決めることではないので、件数に入れていません。',
            groups.readings,
            listView(groups.openList, frame),
          ),
        ],
        if (group == ConfirmGroup.candidate && !pickingCandidates)
          ?droppedCandidates(groups.today),
        if (group == ConfirmGroup.policy && !frame.wide)
          screenPart('policies', [nextInset(activePolicyList())]),
      ],
      side: ({required roomy}) => sidePane(
        nextPickedRow(),
        today: groups.today,
        roomy: roomy,
        idleLabel: '今回の答え',
        idle: () => nextStack([
          nextInset(confirmAnswers(size: 15)),
          if (group == ConfirmGroup.policy)
            nextInset(activePolicyList(size: 15)),
        ], gap: 28),
      ),
    );
  }

  /// 並べている行の名前（画面の並び順）。
  List<String> _rowIds(ConfirmGroup group, ConfirmGroups groups) =>
      switch (group) {
        ConfirmGroup.done => [
          for (final d in groups.done) nextItemId(d.project.id, d.item.key),
        ],
        ConfirmGroup.stall => [for (final p in groups.stalled) 'stall:${p.id}'],
        ConfirmGroup.check => [
          for (final v in groups.checks) 'answer:${v.record.resolution}',
        ],
        ConfirmGroup.proposal => [
          for (final i in groups.proposals) 'proposal:${i.id}',
        ],
        ConfirmGroup.candidate => [for (final r in groups.candidates) r.id],
        ConfirmGroup.policy => [
          for (final i in groups.policies) policyRowId(i),
        ],
        ConfirmGroup.open => [
          for (final r in groups.open) r.id,
          if (nextOpened.contains(_shelvedName))
            for (final r in groups.shelved) r.id,
          if (nextOpened.contains(_readingsName))
            for (final r in groups.readings) r.id,
        ],
        ConfirmGroup.draft => [
          for (final d in groups.drafts) 'draft:${d.draft.id}',
        ],
        ConfirmGroup.someday => [
          for (final e in groups.someday) 'someday:${e.ref}',
        ],
      };

  /// 戻る印・種類の名前・件数と、説明。戻る印の中心は、下に並ぶ印の列にそろえる。
  Widget _groupHead(ConfirmGroup group, int count, {required bool wide}) {
    final look = HubLook.of(context),
        box = look.iconBox + 0.0,
        // マウスで使うときは、戻るの印を行の印に、題を行の文にそろえる。
        edge = look.touch
            ? 0.0
            : HubRow.overhang(look) + 10 - box / 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
          child: Row(
            children: [
              SizedBox(width: edge),
              IconButton(
                key: const Key('confirm-group-back'),
                tooltip: direct ? '戻る' : '確認に戻る',
                constraints: BoxConstraints.tightFor(
                  width: look.touch ? 48 : box,
                  height: look.touch ? 48 : box,
                ),
                padding: EdgeInsets.zero,
                onPressed: closeConfirmGroup,
                icon: const HubIcon(HubIcons.back, size: 20),
              ),
              SizedBox(width: look.touch ? 0 : 32 - 10 - box / 2),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Semantics(
                        header: true,
                        child: PhraseText(
                          group.title,
                          key: const Key('confirm-group-title'),
                          style: wide
                              ? look.headingStyle
                              : look.sectionStyle(look.title + 2),
                        ),
                      ),
                    ),
                    if (count > 0) ...[
                      const SizedBox(width: 12),
                      Padding(
                        padding: EdgeInsets.only(top: look.touch ? 4 : 10),
                        child: Text('$count件', style: look.numberStyle),
                      ),
                    ],
                    guideMark,
                  ],
                ),
              ),
              if (!wide) ?syncMark(iconOnly: true),
            ],
          ),
        ),
        if (count > 0)
          nextInset(
            Padding(
              padding: EdgeInsets.only(top: 4, left: wide ? 32 : 0),
              child: PhraseText(
                // 選んでいる間は、丸も、丸の説明も出さない。
                switch (group) {
                  ConfirmGroup.candidate when pickingCandidates =>
                    'AIがメモから拾いました。',
                  ConfirmGroup.stall when c.workSwitching =>
                    '$projectStaleDays日以上、動きがありません。',
                  _ => group.note,
                },
                style: look.bodyStyle.copyWith(color: look.sub),
              ),
            ),
          ),
      ],
    );
  }

  /// 全部決め終えたとき。読めていないものがある間は、全部とは言わない。
  Widget _allSeen() {
    final look = HubLook.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PhraseText(
          attentionComplete(repo) ? 'ぜんぶ見ました。' : '読めている分は、ぜんぶ見ました。',
          key: const Key('confirm-group-done'),
          style: look.sectionStyle(),
        ),
        const SizedBox(height: 14),
        OutlinedButton(
          key: const Key('confirm-group-leave'),
          onPressed: closeConfirmGroup,
          child: Text(direct ? '戻る' : '確認に戻る'),
        ),
      ],
    );
  }

  // ---- 共通の形 ----

  /// 1件。題と補足、もとのメモ、答えのボタンと文字の操作を縦に並べる。
  ///
  /// [onTap]を渡すと、題を押せるようにする（右の欄に中身を出す）。[fresh]は、前に見てから増えたもの。[more]は補足の下に添えるもの、
  /// [body]は、もとのメモの下に置くもの（選択肢など）。答えを送っている間は、薄くして押しても受けない。
  Widget decideEntry(
    String id, {
    required bool first,
    required String title,
    required String name,
    DiamondState mark = DiamondState.candidate,
    bool fresh = false,
    String? note,
    VoidCallback? onTap,
    List<Widget> more = const [],
    List<Widget> sources = const [],
    List<Widget> body = const [],
    List<ConfirmButton> answers = const [],
    List<Widget> links = const [],
  }) {
    final look = HubLook.of(context),
        sending = nextSending.contains(id),
        after = look.touch ? 4.0 : 8.0,
        lineHeight =
            MediaQuery.textScalerOf(context).scale(look.rowStyle.fontSize!) *
            look.rowStyle.height!,
        // 文の上下の余白。1行でも指で押せる高さにして、印は1行目にそろえる。
        pad = EdgeInsets.symmetric(
          vertical: math.max(0, ((look.touch ? 48 : 34) - lineHeight) / 2),
        );
    final text = PhraseText(title, style: look.rowStyle);
    final lines = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        onTap == null ? Semantics(header: true, child: text) : text,
        if (fresh || note != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Wrap(
              spacing: 10,
              children: [
                if (fresh) const FreshMark(),
                if (note != null) Text(note, style: look.noteStyle),
              ],
            ),
          ),
      ],
    );
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onTap == null)
          Padding(padding: pad, child: lines)
        else
          HubTap(
            onTap: onTap,
            focusNode: nextLine(id),
            radius: 6,
            selected: nextPicked == id,
            label: [title, if (fresh) '前に見てから増えたもの', ?note].join('、'),
            child: Ink(
              decoration: nextPicked != id
                  ? null
                  : BoxDecoration(
                      color: look.sel,
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: [BoxShadow(color: look.sel, spreadRadius: 4)],
                    ),
              child: Padding(
                padding: pad,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: lines),
                    const SizedBox(width: 10),
                    // 押すと開くことを示す。
                    SizedBox(
                      height: lineHeight,
                      child: Center(
                        widthFactor: 1,
                        child: HubIcon(
                          HubIcons.forward,
                          size: 15,
                          color: look.sub,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ...more,
      ],
    );
    return FocusBlock(
      key: ValueKey('entry-$id'),
      child: nextInset(
        Container(
          key: Key('confirm-entry-$name'),
          decoration: first
              ? null
              : BoxDecoration(
                  border: Border(top: BorderSide(color: look.line)),
                ),
          padding: EdgeInsets.only(top: first ? 0 : 16, bottom: 18),
          child: IgnorePointer(
            ignoring: sending,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: sending ? .45 : 1,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SourceThread(
                    mark: DiamondMark(sending ? DiamondState.sent : mark),
                    markHeight: lineHeight + pad.vertical,
                    head: head,
                    sources: sources,
                  ),
                  for (final part in body)
                    Padding(
                      padding: const EdgeInsets.only(left: 32, top: 10),
                      child: part,
                    ),
                  if (answers.isNotEmpty || links.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.only(
                        left: 32,
                        top: look.touch ? 8 : 10,
                      ),
                      child: PressOnce(
                        child: Wrap(
                          spacing: look.touch ? 12 : 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            // 文字だけのボタンの前後は、枠のあるボタンどうしより少し空ける。空きは後ろに付け、
                            // どの行の頭も文の左にそろえる。
                            for (final (i, a) in answers.indexed)
                              Padding(
                                padding: EdgeInsets.only(
                                  right: i == answers.length - 1 ? after : 0,
                                ),
                                child: OutlinedButton(
                                  key: Key('${a.name}-$name'),
                                  focusNode: i == 0 && onTap == null
                                      ? nextLine(id)
                                      : null,
                                  onPressed: a.onPressed,
                                  child: Text(
                                    a.label,
                                    // 同じ答えが並ぶので、どれへの答えかまで読む。
                                    semanticsLabel:
                                        '${a.label}: ${clip(title, 40)}',
                                  ),
                                ),
                              ),
                            for (final link in links)
                              Padding(
                                padding: EdgeInsets.only(right: after),
                                child: link,
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 答えを1回だけ送る。送っている間の2回目と、一覧がずれた直後に押した分は受けない。
  /// 「確認」では、送った答えを「今回の答え」に残す（プロジェクトの画面では、送った行をその場に残す）。
  Future<void> decideGroup(
    String id,
    String said,
    String about,
    Future<Object?> Function() send,
  ) async {
    if (nextShifting || !nextSending.add(id)) return;
    refresh(() {});
    await nextInTurn(
      () => widget.page == 'review' ? sendAnswer(said, about, send) : send(),
      about: about,
    );
    nextSending.remove(id);
    if (mounted) refresh(() {});
  }

  /// 答えのボタン。[can]がfalseの間は押せない。
  ConfirmButton _choice(
    String id,
    String name,
    String label,
    String about,
    Future<Object?> Function() send, {
    String? said,
    bool can = true,
  }) => (
    name: name,
    label: label,
    main: false,
    onPressed: !can || c.captureWarning != null
        ? null
        : () => decideGroup(id, said ?? label, about, send),
  );

  /// 答えの文字の操作。[id]の1件を、[label]と答える。
  Widget _word(
    String id,
    String name,
    String label,
    String about,
    Future<Object?> Function() send, {
    required String tag,
    String? said,
    bool can = true,
  }) => HubLink(
    label,
    key: Key('$name-$tag'),
    semanticLabel: '$label: $about',
    onPressed: !can || c.captureWarning != null
        ? null
        : () => decideGroup(id, said ?? label, about, send),
  );

  /// 画面を移すだけの文字の操作。
  Widget _go(String name, String label, String tag, VoidCallback run) =>
      HubLink(label, key: Key('$name-$tag'), onPressed: run);

  /// もとのメモのうち、初めに見せるもの（3件）。残りは[_moreSources]で開く。
  Iterable<T> _shownSources<T>(String id, List<T> sources) =>
      nextOpened.contains('sources:$id') ? sources : sources.take(3);

  /// 答えは見せていないメモにも付くので、残りがあることと、開くところを出す。
  Widget? _moreSources(String id, int count, {required String tag}) =>
      count <= 3 || nextOpened.contains('sources:$id')
      ? null
      : Align(
          alignment: AlignmentDirectional.centerStart,
          child: HubLink(
            'もとのメモをほか${count - 3}件見る',
            key: Key('more-sources-$tag'),
            onPressed: () => refresh(() => nextOpened.add('sources:$id')),
          ),
        );

  /// 完了の前に確かめる設定のときだけ、先に確かめる（ふだんは1回で送り、間違えたら取り消してもらう）。
  Future<bool> _sure(String title, String text, String yes) async =>
      !c.confirmComplete || await confirmAction(title, text, yes) && mounted;

  // ---- 片付いたかも ----

  List<Widget> _doneRows(ConfirmGroups groups) => [
    for (final (i, d) in groups.done.indexed)
      _doneRow(d, first: i == 0, view: groups.next),
  ];

  Widget _doneRow(DoneHint d, {required bool first, required NextList view}) {
    final (:project, :item, :hints) = d;
    final id = nextItemId(project.id, item.key),
        tag = item.key.substring(0, 12),
        about = clip(item.shown, 60);
    return decideEntry(
      id,
      first: first,
      name: tag,
      title: item.shown,
      note: project.title,
      sources: [for (final h in _shownSources(id, hints)) _hintSource(h)],
      body: [?_moreSources(id, hints.length, tag: tag)],
      answers: [
        if (settling(project.id, item) case final settle?)
          _choice(id, 'settled', '片付いた', about, settle),
      ],
      links: [
        _word(
          id,
          'not-yet',
          'まだ',
          about,
          () => dismissHints(project, item, hints),
          tag: tag,
          said: 'まだ片付いていない',
        ),
      ],
    );
  }

  /// 「片付いたかも」の根拠のメモ。
  Widget _hintSource(NowItemHint hint) {
    final look = HubLook.of(context),
        record = repo.inputRecord(hint.inputId),
        at = record?.at ?? record?.receivedAt,
        when = at == null ? '' : nextWritten(hubToday(at), hubToday());
    return record == null
        ? SelectableText(hint.quote, style: look.ownStyle(look.touch ? 16 : 15))
        : sourceView((
            text: hint.quote,
            own: record.origin == 'user-note',
            when: when,
            recordId: record.id,
          ), key: const Key('confirm-source'));
  }

  // ---- 止まっているプロジェクト ----

  List<Widget> stallRows(ConfirmGroups groups) => [
    for (final (i, p) in groups.stalled.indexed)
      _stallRow(p, groups, first: i == 0),
  ];

  Widget _stallRow(
    HubProject project,
    ConfirmGroups groups, {
    required bool first,
  }) {
    final id = 'stall:${project.id}',
        look = HubLook.of(context),
        title = project.title,
        hash = project.definitionHash,
        // 従来の一覧では、期日のある行を別に並べる。切り替え後は詳細で本人の項目を確かめる。
        rows = groups.workSwitching
            ? null
            : groups.next.counts[project.id] ?? 0,
        folded =
            !groups.workSwitching &&
            groups.next.stale.any((p) => p.project.id == project.id),
        days = daysAgo(project.lastActivityAt!, groups.now);
    // 動きが止まる前の、最後のメモ。
    final last = repo.recentMemos
        .where(
          (m) =>
              !m.root.pending &&
              m.root.kind == 'memo' &&
              m.root.origin == 'user-note' &&
              repo.projectRelation(m.root, project.id) == 'owned',
        )
        .firstOrNull;
    return decideEntry(
      id,
      first: first,
      name: project.id,
      title: title,
      note: [
        '$days日前から動きなし',
        if (rows != null) rows == 0 ? '次の一手なし' : '次の一手 $rows件',
      ].join('・'),
      more: [
        if (project.outcomeLines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'どうなったら終わりか: ${project.outcomeLines.join(' / ')}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: look.bodyStyle.copyWith(color: look.sub),
            ),
          ),
      ],
      sources: [
        if (last != null)
          if (nextSource(last.root.sourceId) case final source?)
            sourceView(source, key: const Key('confirm-source'), name: '最後のメモ'),
      ],
      answers: [
        !folded
            ? (
                name: 'stall-open',
                label: 'プロジェクトを開く',
                main: false,
                onPressed: () => widget.onNavigate('project:${project.id}'),
              )
            : (
                name: 'stall-next',
                label: '次の一手を見る',
                main: false,
                onPressed: () => widget.shell.open(
                  'next',
                  HubPlace(fold: 'next-stale-${project.id}', direct: true),
                ),
              ),
      ],
      links: [
        if (hash != null)
          _word(
            id,
            'stall-rest',
            'しばらく休む',
            title,
            () => restOrFinish(project, 'paused'),
            tag: project.id,
            said: '休みにした',
          ),
      ],
    );
  }

  // ---- 答え合わせ ----

  List<Widget> _checkRows(ConfirmGroups groups) => [
    for (final (i, v) in groups.checks.indexed)
      _checkRow(v, groups.today, first: i == 0),
  ];

  Widget _checkRow(
    DecisionCheckView view,
    String today, {
    required bool first,
  }) {
    final look = HubLook.of(context),
        record = view.record,
        id = 'answer:${record.resolution}',
        tag = record.resolution,
        about = clip(plainInline(record.text), 60),
        limits = repo.intakeFeatures.decisionCheckLimits;
    ConfirmButton answer(String outcome, {String? checkOn}) => _choice(
      id,
      'check-$outcome',
      decisionCheckOutcomeLabels[outcome]!,
      about,
      () => answerDecisionCheck(
        context,
        c,
        view,
        quick: (outcome: outcome, note: null, checkOn: checkOn),
      ),
      can: limits != null,
    );
    return decideEntry(
      id,
      first: first,
      name: tag,
      title: view.decided((t) => clip(t, 80)),
      note: [
        '${nextDate(view.resolvedOn, today, weekday: false)}に決めたこと',
        '${elapsedLabel(view.resolvedOn, today)}前',
        if (record.outcome == 'unsure') '前回は「まだ分からない」',
      ].join('・'),
      more: [
        if (view.chosen != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              record.text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: look.bodyStyle.copyWith(color: look.sub),
            ),
          ),
      ],
      sources: [
        if (nextSource(record.inputId, item: record.text) case final source?)
          sourceView(source, key: const Key('confirm-source')),
      ],
      answers: [
        answer('good'),
        answer('bad'),
        if (limits != null)
          answer(
            'unsure',
            checkOn: addMonthsClamped(today, limits.presetMonths.first),
          ),
      ],
      links: [
        _word(
          id,
          'check-words',
          'ひとことを添える',
          about,
          () => answerDecisionCheck(context, c, view),
          tag: tag,
          said: '答え合わせに答えた',
          can: limits != null,
        ),
      ],
    );
  }

  // ---- プロジェクト案 ----

  List<Widget> _proposalRows(ConfirmGroups groups) => [
    for (final (i, p) in groups.proposals.indexed)
      _proposalRow(p, groups.proposalInputs(p), first: i == 0),
  ];

  /// [inputs]は、もとのメモ（まとめた案の分も含む）。
  Widget _proposalRow(
    ReviewCandidate item,
    Set<String> inputs, {
    required bool first,
  }) {
    final look = HubLook.of(context),
        review = repo.review,
        id = 'proposal:${item.id}',
        covers = review.groupMembers(item),
        similar = similarProjectTitles(review, [item, ...covers]),
        // 名前の同じ案をプロジェクトにする答えが反映されるまでは、まとめた答えを送れない（外す案を選べば送れる）。
        held = review.groupBlocker(
          item,
          covers,
        ),
        // 名前の同じ案をまとめて決めた答えが反映されるまでは、プロジェクトにだけできない。
        waiting = review.approveBlocker(
          item,
        ),
        refused = review.failedRequestIdFor(item.id) != null;
    final sources = [
      for (final input in inputs) ?nextSource(input, item: item.title),
    ];

    /// 案を作る・作らないと答える。
    Future<Object?> decide(
      String action,
      String title,
      String text,
      String said,
    ) async {
      if (!await _sure(title, text, title)) return false;
      final ticket = await c.prepareReview(
        item.id,
        seen: review.shownAs(item.id),
      );
      final result = await c.submitReview(ticket, action);
      told.show((at) => requestNotice(at, c, result, said));
      return result.saved;
    }

    // 一緒に決める案の名前。多いときは、先頭の3つと残りの件数にする。
    final together = covers.isEmpty
        ? null
        : [
            for (final cover in covers.take(3)) '「${clip(cover.title, 40)}」',
            if (covers.length > 3) 'ほか${covers.length - 3}件',
          ].join();
    final many = together == null ? '' : '同じ対象の案の$togetherも、一緒に決めます。';
    Widget line(String text, {Key? key, Color? color}) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        text,
        key: key,
        style: look.noteStyle.copyWith(color: color ?? look.ink),
      ),
    );
    return decideEntry(
      id,
      first: first,
      name: item.id,
      title: item.title,
      note: clip(item.claim, 160),
      more: [
        if (together != null)
          line('同じ対象の案の$togetherも、一緒に決めます。', key: Key('together-${item.id}')),
        if (similar.isNotEmpty)
          line(
            '似たプロジェクトがあります: ${similar.join('、')}',
            key: Key('similar-${item.id}'),
          ),
        if (refused) line('前の答えは、受け付けられませんでした。もう一度答えてください。', color: look.shu),
        if (held != null)
          line(
            '名前の同じ「${held.title}」の答えが反映されると、決められます。先に決めるなら、「くわしく見る」で、一緒に決める案から外してください。',
            key: Key('blocked-${item.id}'),
          )
        else if (waiting != null)
          line(
            '名前の同じ「${waiting.title}」の答えが反映されるまで、プロジェクトにはできません。',
            key: Key('blocked-${item.id}'),
          ),
      ],
      sources: [
        for (final source in _shownSources(id, sources))
          sourceView(
            source,
            key: const Key('confirm-source'),
            above: [item.title, item.claim],
          ),
      ],
      body: [?_moreSources(id, sources.length, tag: item.id)],
      answers: [
        if (held == null && waiting == null)
          _choice(
            id,
            'proposal-make',
            'プロジェクトにする',
            item.title,
            () => decide(
              'approve',
              'プロジェクトにする',
              '「${item.title}」のプロジェクトを作ります。$many',
              '「${clip(item.title, 40)}」を、プロジェクトにします。',
            ),
          ),
      ],
      links: [
        if (held == null)
          _word(
            id,
            'proposal-drop',
            '作らない',
            item.title,
            () => decide(
              'reject',
              '作らない',
              '「${item.title}」のプロジェクトは作りません。メモは残ります。$many',
              '「${clip(item.title, 40)}」は、作らないことにしました。メモは残っています。',
            ),
            tag: item.id,
            said: '作らないことにした',
          ),
        _go('proposal-more', 'くわしく見る', item.id, () => openReview(item.id)),
      ],
    );
  }

  /// 候補の詳しい画面（内容・もとのメモ・まとめた案・決めた後の操作）を開く。使う場所に選んだものは、この画面と行き来しても残す。
  Future<void> openReview(String id) async {
    // 画面が描き直されるときに読むと、切り替えた先のVaultのものになるので、開くときに覚えておく。
    final identity = c.location!.identity;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ReviewDetail(
          controller: c,
          id: id,
          identity: identity,
          places: confirming.places,
        ),
      ),
    );
    if (mounted) refresh(() {});
  }

  // ---- まだ決めていないこと ----

  List<Widget> _openRows(ConfirmGroups groups, ColumnFrame frame) {
    final view = listView(groups.openList, frame);
    return [
      for (final (i, row) in groups.open.indexed)
        openRow(row, view, first: i == 0),
    ];
  }

  /// 問いの1件。もとのメモ・並べた選択肢・答えのボタンを、行の下に出しておく。
  /// [project]がfalseなら、プロジェクトの名前を書かない（プロジェクトの画面）。
  Widget openRow(
    NextRow row,
    NextView view, {
    required bool first,
    bool project = true,
  }) {
    final look = HubLook.of(context),
        item = row.item,
        today = view.today,
        tag = nextTag(row) ?? digest(row.id).substring(0, 12),
        about = clip(row.shown, 60),
        due = row.due;
    final sources = [
      for (final s in rowSources(row))
        sourceView(s, key: const Key('confirm-source'), above: [row.shown]),
    ];
    final asked = item != null && repo.optionsRequestIdFor(item.key) != null,
        options = item != null && item.choosing && !asked
            ? item.options
            : const <ItemOption>[],
            // 決めたことを、自分の言葉で書いて残せるか（プロジェクトの問いだけ）。
            writes =
            row.project != null && repo.intakeFeatures.decided,
        notes = [
          if (project) row.project?.title ?? 'プロジェクト未定',
          ?nextKind(row),
          if (due != null) '期日 ${nextDueLabel(due, today)}',
          if (item != null && item.choosing && item.optionsSince != null)
            if (optionsAge(item, today) case (:final days, undecided: true))
              '選択肢を並べて$days日',
          ...nextNotes(row, today).where((n) => !n.startsWith('選択肢')),
          if (asked) '選択肢は反映待ち',
        ];
    return decideEntry(
      row.id,
      first: first,
      name: tag,
      mark: nextDiamond(row, today),
      fresh: nextFresh(row, view),
      title: row.line,
      onTap: () => pickNext(row, view),
      note: notes.isEmpty ? null : notes.join('・'),
      sources: sources,
      body: [
        // 同じプロジェクトで前に決めた問いとよく似ていれば、そのときの結論を添える。
        if (item != null)
          if (row.project case final place?
              when repo.decisionRepeatFor(place.id, item) != null)
            decisionRepeatBox(
              place,
              item,
              answer: (said, send) => decideGroup(row.id, said, about, send),
            ),
        if (options.isNotEmpty)
          _optionGrid(options, (o) => _pickOption(row, item!, o), tag),
      ],
      answers: [
        if (item != null && options.isEmpty)
          _choice(
            row.id,
            'decided',
            writes ? '決めたことを書く' : '決まった',
            about,
            () => row.project == null
                ? reportUnassigned(item, 'resolve')
                : reportItem(row.project!, item),
            said: '決まったことにした',
          ),
      ],
      links: [
        if (item != null) ...[
          if (!nextLeaving(row))
            ideasLink(row.scope, item, 'ideas-$tag', clip(row.line, 60)),
          if (options.isEmpty &&
              !asked &&
              optionsAvailable(
                row.scope,
                item,
                merged: row.project?.merged ?? false,
              ))
            _word(
              row.id,
              'options',
              '選択肢を並べる',
              about,
              () => editItemOptions(context, c, row.scope, item),
              tag: tag,
              said: '選択肢を並べた',
            ),
          if (options.isNotEmpty && writes)
            _word(
              row.id,
              'decided-other',
              '別のことに決めた',
              about,
              () => settleItem(row.project!, item),
              tag: tag,
              said: '決まったことにした',
            ),
          _word(
            row.id,
            'undecided',
            '決めなくてよい',
            about,
            () => _letGo(row, item),
            tag: tag,
            said: '決めなくてよいことにした',
          ),
        ],
      ],
      more: [
        if (item == null)
          Text(
            row.pending != null
                ? '反映されると、決められます。'
                : 'Mac miniが一覧を作り直すと、決められます。',
            style: look.noteStyle,
          ),
      ],
    );
  }

  static const _shelvedName = 'confirm-shelved',
      _readingsName = 'confirm-readings';

  /// いまは決めないものと、決めることではないAIの読み取り。いちばん下に畳み、行を押すと、ほかの行と同じ操作ができる。
  /// [project]がfalseなら、行にプロジェクトの名前を書かない。
  Widget? foldedRows(
    String name,
    String title,
    String note,
    List<NextRow> rows,
    NextView view, {
    bool project = true,
  }) {
    if (rows.isEmpty) return null;
    final look = HubLook.of(context);
    return Padding(
      key: ValueKey('part-$name'),
      padding: EdgeInsets.only(top: look.touch ? 20 : 24),
      child: FocusBlock(
        child: HubFold(
          '$title ${rows.length}件',
          tapKey: Key(name),
          open: nextOpened.contains(name),
          onChanged: (open) => refresh(() {
            open ? nextOpened.add(name) : nextOpened.remove(name);
            if (!open && rows.any((r) => r.id == nextPicked)) nextPicked = null;
          }),
          children: [
            foldNote(note),
            for (final row in rows) nextRow(row, view, project: project),
          ],
        ),
      ),
    );
  }

  /// 選択肢を、幅いっぱいのボタンで2つずつ並べる（長いものは1つずつ）。
  Widget _optionGrid(
    List<ItemOption> options,
    ValueChanged<ItemOption> pick,
    String tag,
  ) {
    final look = HubLook.of(context),
        large = MediaQuery.textScalerOf(context).scale(10) / 10 > 1.3;
    return LayoutBuilder(
      builder: (context, box) {
        final short =
                !large &&
                options.every(
                  (o) => o.label.length * look.body < box.maxWidth / 2 - 40,
                ),
            width = short ? (box.maxWidth - 8) / 2 : box.maxWidth;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, o) in options.indexed)
              SizedBox(
                width: width,
                child: OutlinedButton(
                  key: Key('option-$i-$tag'),
                  style: const ButtonStyle(
                    alignment: AlignmentDirectional.centerStart,
                  ),
                  onPressed: c.captureWarning != null ? null : () => pick(o),
                  child: Text(o.label),
                ),
              ),
          ],
        );
      },
    );
  }

  /// 選択肢の1つに決める（理由と、答え合わせの日を聞く）。
  void _pickOption(NextRow row, NowItemRef item, ItemOption option) =>
      decideGroup(
        row.id,
        '「${clip(option.label, 40)}」に決めた',
        clip(row.shown, 60),
        () => settleItem(row.project!, item, chosen: option),
      );

  /// 決めなくてよいとして外す（AIには読み直させない）。
  Future<Object?> _letGo(NextRow row, NowItemRef item) async {
    if (!await _sure(
      '決めなくてよい',
      '${row.shown}\n\n「まだ決めていないこと」から外すよう依頼します。もとのメモは残ります。',
      '決めなくてよい',
    )) {
      return false;
    }
    final result = await c.requestItemResolution(
      row.scope,
      item.key,
      'exclude',
      reason: 'outdated',
    );
    told.show(
      (at) => requestNotice(
        at,
        c,
        result,
        '「${clip(row.shown, 40)}」は、決めなくてよいことにしました。',
        reported: item.shown,
      ),
    );
    return result.saved;
  }

  // ---- コミット履歴の下書き ----

  List<Widget> _draftRows(ConfirmGroups groups) => [
    for (final (i, d) in groups.drafts.indexed)
      _draftRow(d.project, d.draft, first: i == 0),
  ];

  Widget _draftRow(HubProject project, GitDraft draft, {required bool first}) {
    final look = HubLook.of(context), id = 'draft:${draft.id}';
    return decideEntry(
      id,
      first: first,
      name: draft.id,
      title: project.title,
      note: '${draft.repo}のコミット${draft.commitCount}件から',
      body: [
        SelectableText(
          draft.text,
          key: Key('draft-text-${draft.id}'),
          minLines: 1,
          maxLines: 12,
          style: look.bodyStyle,
        ),
      ],
      answers: [
        _choice(
          id,
          'draft-use',
          '直して保存',
          project.title,
          () async {
            final end = await showCapture(
              context,
              c,
              draft: draft,
              onNavigate: widget.onNavigate,
            );
            return (memo: end?.saved, undone: end?.undone);
          },
          said: 'メモにした',
          can: !c.composing,
        ),
      ],
      links: [
        _word(
          id,
          'draft-dismiss',
          '送らない',
          project.title,
          () => dismissDraft(draft),
          tag: draft.id,
          said: '送らないことにした',
        ),
      ],
    );
  }

  // ---- 「いつかやる」の見直し ----

  List<Widget> somedayRows(ConfirmGroups groups) => [
    for (final (i, e) in groups.someday.indexed)
      _somedayRow(e, groups.today, first: i == 0),
  ];

  Widget _somedayRow(SomedayEntry e, String today, {required bool first}) {
    final look = HubLook.of(context),
        id = 'someday:${e.ref}',
        tag = digest(e.ref).substring(0, 12),
        about = clip(e.shown, 60),
        project = e.kind == 'project' ? repo.projects[e.id] : null,
        item = e.kind == 'item' ? currentItem(e.scope!, e.id) : null,
        note = e.kind == 'project' ? repo.statusNoteFor(e.id) : null,
        // 操作に使う今の状態が読めない行には、操作を出さない。
        can = somedayOpen(
          e,
        );
    return decideEntry(
      id,
      first: first,
      name: tag,
      title: e.shown,
      note: [
        switch (e.kind) {
          'item' =>
            e.scope == unassignedScope
                ? 'プロジェクト未定'
                : repo.projects[e.scope]?.title ?? e.place ?? '',
          'project' => '休んでいるプロジェクト',
          _ => 'アイデア',
        },
        if (e.section == 'open') 'まだ決めていないこと',
        if (e.reviewed != null) somedayWhen(e, today).text,
      ].where((s) => s.isNotEmpty).join('・'),
      more: [
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${statusNoteLabels[note.status]}: ${note.note.replaceAll('\n', ' / ')}',
              style: look.ownStyle(look.body),
            ),
          ),
      ],
      sources: [
        if (e.kind == 'idea')
          if (repo.ideaRecord(e.id) case final record?)
            if (nextSource(record.sourceId) case final source?
                when source.text != e.shown)
              sourceView(source, key: const Key('confirm-source')),
      ],
      answers: [
        _choice(
          id,
          'someday-start',
          somedayNames(e).start,
          about,
          () => startSomeday(e, item, project),
          can: can,
          said: e.kind == 'project' ? 'また始める' : 'いまやることにした',
        ),
        if (project != null && repo.intakeFeatures.projectResume)
          _choice(
            id,
            'someday-rest',
            'まだ休む',
            about,
            () => restProject(e),
            can: can,
          )
        else
          _choice(
            id,
            'someday-keep',
            'このまま置く',
            about,
            () => keepSomeday(e),
            can: can,
          ),
      ],
      links: [
        _word(
          id,
          'someday-drop',
          somedayNames(e).drop,
          about,
          () => dropSomeday(e, project),
          tag: tag,
          can: can,
        ),
        if (canOpenSomeday(e))
          _go('someday-open', '開く', tag, () => openSomeday(e)),
      ],
    );
  }
}
