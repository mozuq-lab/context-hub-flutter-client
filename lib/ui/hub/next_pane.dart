import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/item_ops.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show sourceExcerpt;
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../markdown_view.dart';
import '../notice.dart';
import '../parts.dart' show entryNote, softEntryNotes;
import '../undo.dart';
import 'agenda_section.dart';
import 'decisions_section.dart';
import 'fold_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'intake_page.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_detail_page.dart';
import 'item_notes_section.dart';
import 'item_rows.dart';
import 'next_candidates.dart';
import 'next_page.dart';
import 'next_row.dart';
import 'progress_section.dart';
import 'promise_delegation_section.dart';
import 'question_section.dart';
import 'today_section.dart';
import 'unassigned_section.dart';
import 'wait_reply_section.dart';

/// もとのメモ。[own]は自分が書いたメモか（falseならAIの作業の記録）。
typedef NextSource = ({String text, bool own, String when, String recordId});

/// 右の欄に並べる、項目に付いている値の1行。
typedef NextFact = ({
  String label,
  String value,
  String? note,
  bool late,
  Key? key,
  VoidCallback? onTap,
});

/// 右の欄（狭い画面では下から出る面）。選んだ行の、もとのメモ・付いている値・操作を出す。
/// 何も選んでいないときは、「やることの候補」の先頭を出す。
extension HubNextPane on HubViewState {
  /// 行を押したとき。広い画面では右の欄に、狭い画面では下から出る面に中身を出す。
  void pickNext(NextRow row, NextView view) {
    if (view.wide) {
      refresh(() {
        nextPicked = row.id;
        nextPaneOpen = null;
      });
    } else {
      unawaited(_openSheet(row));
    }
  }

  /// 右の欄（下から出る面）を閉じる。
  void closeNextPane() {
    final close = closeNextSheet;
    if (close != null) close();
    if (mounted && (nextPicked != null || nextPaneOpen != null)) {
      refresh(() {
        nextPicked = null;
        nextPaneOpen = null;
      });
    }
  }

  // ---- もとのメモ ----

  /// 入力ID（[inputId]）のもとのメモ。原文がこの端末に届いていなければnull。
  /// [item]を渡すと、その文の元になっていそうなところから[size]文字まで抜き出す。
  NextSource? nextSource(String? inputId, {String item = '', int size = 72}) {
    final record = inputId == null ? null : repo.inputRecord(inputId);
    return record == null ? null : _source(record, item: item, size: size);
  }

  NextSource? _source(HubRecord record, {String item = '', int size = 72}) {
    if (record.kind == 'action') return null;
    final own = record.origin == 'user-note',
        latest = repo.correctionChainOf(record.id)?.last ?? record,
        text = own ? sourceExcerpt(latest.body, item, size: size) : '',
        at = record.at ?? record.receivedAt;
    return (
      text: text.isEmpty ? record.title : text,
      own: own,
      when: at == null ? '' : _day(hubToday(at), hubToday()),
      recordId: record.id,
    );
  }

  /// メモの日付の短い言い方（「今日」「昨日」「12/26」）。
  String _day(String date, String today) => date == today
      ? '今日'
      : date == addScheduleDays(today, -1)
      ? '昨日'
      : nextDate(date, today, weekday: false);

  /// もとのメモの1件。押すと記録を開く。
  Widget _sourceView(NextSource source, {Key? key}) {
    final look = HubLook.of(context),
        size = look.touch ? 16.0 : 15.0;
    return Semantics(
      button: true,
      label: '${source.own ? 'もとのメモ' : 'もとの作業の記録'}: ${source.text}、${source.when}',
      excludeSemantics: true,
      onTap: () => _leave(() => open(source.recordId)),
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(6),
        onTap: () => _leave(() => open(source.recordId)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: look.touch ? 44 : 28),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: source.text,
                  style: source.own
                      ? look.ownStyle(size).copyWith(height: 1.9)
                      : look.bodyStyle.copyWith(color: look.sub),
                ),
                if (source.when.isNotEmpty)
                  TextSpan(
                    text: '\u3000${source.when}',
                    style: look.numberStyle,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 画面を移る操作の前に、下から出る面を閉じる（面は画面の上に重なっているため）。
  void _leave(VoidCallback go) {
    closeNextSheet?.call();
    go();
  }

  // ---- 右の欄の全体 ----

  Widget nextPane(NextList list, {required bool roomy}) {
    final row = list.find(nextPicked),
        // 何も選んでいないときは候補の行を並べる。行は左右へ少しはみ出させるので、その分だけ余白を減らす。
        over = row == null ? HubRow.overhang(HubLook.of(context)) : 0.0,
        side = (roomy ? 24.0 : 20.0) - over;
    return FocusBlock(
      child: SingleChildScrollView(
        // 別の行を選んだら、先頭から見せる。
        key: ValueKey('next-pane:${row?.id}'),
        padding: EdgeInsets.fromLTRB(side, roomy ? 46 : 40, side, 60),
        child: row == null
            ? _idlePane(list)
            : _spaced([
                ..._detail(row, list.today),
                ?_operations(row),
                ?_opened(row, list.today),
                ..._footer(row),
              ]),
      ),
    );
  }

  /// 縦に並べる。間は20。
  Widget _spaced(List<Widget> parts, {double gap = 20}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, part) in parts.indexed) ...[
        if (i > 0) SizedBox(height: gap),
        part,
      ],
    ],
  );

  /// 何も選んでいないとき。候補があれば先頭の3件を出す。
  Widget _idlePane(NextList list) {
    final look = HubLook.of(context), all = list.candidates;
    Widget say(String text) => nextInset(
      PhraseText(
        text,
        key: const Key('next-pane-empty'),
        style: look.bodyStyle.copyWith(color: look.sub),
      ),
    );
    if (list.section != 'next' || nextCandidatesShown) {
      return say('行を押すと、もとのメモと操作が、ここに出ます。');
    }
    if (all.isEmpty) {
      return say('メモを書くと、AIがやることの候補を拾って、ここに並べます。');
    }
    final view = NextView(
      list: list,
      shape: HubRowShape.below,
      added: const {},
      wide: true,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        nextInset(
          HubSection(
            'やることの候補',
            key: const Key('next-pane-candidates'),
            count: all.length,
          ),
        ),
        const SizedBox(height: 2),
        nextInset(
          PhraseText(
            'AIがメモから拾いました。丸を押すと、自分のやることになります。',
            style: look.noteStyle,
          ),
        ),
        const SizedBox(height: 10),
        for (final row in all.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: nextRow(row, view),
          ),
        const SizedBox(height: 6),
        nextInset(
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: HubLink(
              all.length > 3 ? '${all.length}件をまとめて見る' : '候補をまとめて見る',
              key: const Key('next-candidates-all'),
              onPressed: showCandidates,
            ),
          ),
        ),
      ],
    );
  }

  // ---- 選んだ行の中身 ----

  /// 種類の言葉。
  String _kind(NextRow row) {
    final item = row.item;
    if (row.candidate) return 'AIがメモから拾った候補';
    if (item?.delegated ?? false) return 'AIに任せたこと';
    if (row.question) {
      return item?.action ?? row.pending != null ? '自分で足した未解決' : '未解決';
    }
    return item?.action ?? row.pending != null
        ? '自分のやること'
        : 'AIがメモから拾った行';
  }

  /// 題・種類・もとのメモと、反映待ちの依頼・注意・付いている値。
  List<Widget> _detail(NextRow row, String today) {
    final look = HubLook.of(context),
        item = row.item,
        project = row.project,
        sources = _sources(row),
        near = sources.isEmpty ? _near(row) : const <NextSource>[],
        facts = _facts(row, today);
    final title = look.sectionStyle();
    return [
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SourceThread(
            mark: row.question && !row.candidate
                ? DiamondMark(
                    nextReported(row)
                        ? DiamondState.done
                        : nextLate(row, today)
                        ? DiamondState.late
                        : item?.action ?? row.pending != null
                        ? DiamondState.own
                        : DiamondState.candidate,
                  )
                : RingMark(nextRing(row, today)),
            head: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        // 文の中のリンクは、ここから開けるようにする。
                        child: _linked(row.text)
                            ? DefaultTextStyle.merge(
                                style: title,
                                child: SafeMarkdown(
                                  text: row.text,
                                  sourcePath:
                                      repo.records[project?.nowRecordId]?.path ??
                                      '',
                                  controller: c,
                                  onRecord: (id) => _leave(() => open(id)),
                                ),
                              )
                            : PhraseText(row.shown, style: title),
                      ),
                      Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(_kind(row), style: look.noteStyle),
                          if (project != null)
                            HubLink(
                              project.title,
                              key: const Key('pane-project'),
                              size: look.small,
                              onPressed: () => _leave(
                                () => widget.onNavigate(
                                  'project:${project.id}',
                                ),
                              ),
                            )
                          else
                            Text('プロジェクト未定', style: look.noteStyle),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  key: const Key('pane-close'),
                  tooltip: '閉じる',
                  constraints: BoxConstraints.tightFor(
                    width: look.iconBox,
                    height: look.iconBox,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: closeNextPane,
                  icon: const HubIcon(HubIcons.close, size: 18),
                ),
              ],
            ),
            sources: [
              for (final s in sources)
                _sourceView(s, key: const Key('source-record')),
            ],
          ),
          if (near.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('「${project!.title}」の最近のメモ', style: look.noteStyle),
            const SizedBox(height: 6),
            for (final s in near)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _sourceView(s, key: const Key('near-record')),
              ),
          ],
        ],
      ),
      ?_waiting(row),
      if (row.candidate) _candidateActions(row),
      ..._attention(row),
      if (facts.isNotEmpty) _factList(facts),
      if (item != null &&
          !nextLeaving(row) &&
          item.steps != null &&
          repo.stepsRequestIdFor(item.key) == null)
        if (stepButton(
              row.scope,
              item,
              '${row.unassigned ? 'unassigned-' : ''}${nextTag(row)}',
            )
            case final button?)
          Align(alignment: AlignmentDirectional.centerStart, child: button),
    ];
  }

  /// 押して開けるリンクを含む文か。
  static bool _linked(String text) =>
      text.contains('](') || text.contains('[[') || text.contains('://');

  /// 線でつなぐ、もとのメモ（3件まで）。直接足した行動には、もとのメモがない。
  List<NextSource> _sources(NextRow row) {
    final first = row.memoId == null ? null : repo.inputRecord(row.memoId!),
        out = <NextSource>[],
        seen = <String>{};
    for (final record in [
      ?first,
      for (final id in row.entry?.references ?? const <String>[])
        ?repo.records[id],
    ]) {
      if (out.length == 3 || !seen.add(record.id)) continue;
      if (_source(record, item: row.text) case final source?) out.add(source);
    }
    return out;
  }

  /// もとのメモがないときに添える、同じプロジェクトの最近のメモ（2件まで。つながりは分からないので、線は引かない）。
  List<NextSource> _near(NextRow row) {
    final project = row.project;
    if (project == null || row.candidate) return const [];
    return [
      for (final m
          in repo.recentMemos
              .where(
                (m) =>
                    !m.root.pending &&
                    m.root.kind == 'memo' &&
                    m.root.origin == 'user-note' &&
                    repo.projectRelation(m.root, project.id) == 'owned',
              )
              .take(2))
        ?_source(m.root, size: 60),
    ];
  }

  // ---- 反映待ち ----

  /// 反映を待っている依頼。この端末から送ったものは、1件ずつ取り消せる。
  Widget? _waiting(NextRow row) {
    final item = row.item,
        look = HubLook.of(context),
        notes = item == null ? 0 : repo.pendingNotesFor(item.key);
    Widget line(String text, {Key? key, String? requestId, bool note = false}) {
      final status = requestId == null
          ? null
          : repo.intake.where((s) => s.id == requestId).firstOrNull;
      return Wrap(
        key: key,
        spacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              HubIcon(HubIcons.up, size: 15, color: look.sub),
              const SizedBox(width: 6),
              Flexible(child: Text(text, style: look.noteStyle)),
            ],
          ),
          if (status != null && c.canWithdraw(status))
            HubLink(
              '取り消す',
              key: Key('pane-withdraw-$requestId'),
              size: look.small,
              semanticLabel: '$text取り消す',
              onPressed: busy
                  ? null
                  // 足したばかりの行は、書いた文ごと消えるので、確かめてから取り消す。
                  : row.pending != null
                  ? () => withdrawRequest(status)
                  : () => withdrawQuietly(status),
            ),
        ],
      );
    }

    final lines = [
      if (row.pending case final pending?)
        line(
          pending.state == 'waiting'
              ? 'まだ反映されていません。'
              : 'Mac miniが受け取りました。次の反映で、一覧に載ります。',
          key: const Key('pane-pending'),
          requestId: pending.requestId,
        ),
      if (item != null) ...[
        for (final r in repo.pendingRequestsFor(item))
          line(
            '${r.name}は、まだ反映されていません。',
            key: Key('pane-pending-${r.requestId}'),
            requestId: r.requestId,
          ),
        if (notes > 0) line('この件のメモ$notes件は、まだ反映されていません。'),
        if (row.unassigned)
          if (repo.projectCreationTaking(item) case final title?)
            line(
              '新しいプロジェクト「$title」の次の一手にします（反映待ち）',
              key: Key('unassigned-creating-${nextTag(row)}'),
            )
          else if (!item.action && repo.takenOver(item.inputId, item.text))
            line('やることに確定しました（反映待ち）'),
      ],
    ];
    return lines.isEmpty ? null : _spaced(lines, gap: 4);
  }

  /// 反映待ちの依頼を、確認なしで取り消す（同じ操作をやり直せるものだけに使う）。
  Future<void> withdrawQuietly(IntakeStatus status) => c.holdRewrites(() async {
    try {
      await c.whenIdle();
      await c.withdrawRequest(status.id);
      if (mounted) notice(context, '取り消しました。');
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  });

  // ---- 注意 ----

  /// 答えや確認が要るもの（AIからの質問・返事が来たかも・片付いたかも・前に決めた問い・先待ち・まとめた行）。
  List<Widget> _attention(NextRow row) {
    final item = row.item, project = row.project, entry = row.entry;
    if (item == null) {
      final from = row.source;
      return [
        for (final w in entry?.warnings ?? const <String>[])
          if (!softEntryNotes.contains(w)) entryNote(context, w, problem: true),
        if (project != null && from != null)
          if (repo.foldsIntoProposal(project.id, from.inputId, from.text)
              case final folds when folds.isNotEmpty)
            foldLine(project.id, folds),
      ];
    }
    if (nextLeaving(row)) return const [];
    final folds = repo.foldsInto(row.scope, item.key);
    return [
      for (final w in entry?.warnings ?? const <String>[])
        if (!softEntryNotes.contains(w)) entryNote(context, w, problem: true),
      if (questionWaiting(item) || repo.answerRequestIdFor(item.key) != null)
        questionLine(row.scope, item, merged: project?.merged ?? false),
      if (item.waiting && repo.waitReplyFor(row.scope, item) != null)
        waitReplyBox(project, item),
      if (project != null) ...[
        for (final hint in item.hints) hintBox(project, item, hint),
        if (repo.decisionRepeatFor(project.id, item) != null)
          decisionRepeatBox(project, item),
      ],
      if (item.after != null) afterNote(item),
      if (item.worked != null) workedLine(item),
      if (folds.isNotEmpty) foldLine(row.scope, folds),
    ];
  }

  // ---- 付いている値 ----

  List<NextFact> _facts(NextRow row, String today) {
    final item = row.item, tag = nextTag(row);
    NextFact fact(
      String label,
      String value, {
      String? note,
      bool late = false,
      String? name,
      VoidCallback? onTap,
    }) => (
      label: label,
      value: value,
      note: note,
      late: late,
      key: name == null || tag == null ? null : Key('$name-label-$tag'),
      onTap: onTap,
    );
    String dueNote(String due, String? firmness) => [
      due.compareTo(today) < 0
          ? '${waitingDays(due, today)}日過ぎ'
          : due == today
          ? '今日'
          : 'あと${waitingDays(today, due)}日',
      ?dueFirmnessLabels[firmness],
    ].join('・');
    if (item == null) {
      final pending = row.pending;
      return [
        if (pending?.due case final due?)
          fact(
            '期日',
            nextDate(due, today, weekday: true),
            note: dueNote(due, pending!.firmness),
          ),
        if (pending?.repeat case final repeat?) fact('繰り返し', repeat.label),
      ];
    }
    VoidCallback? person(String? id) => id != null && repo.people.containsKey(id)
        ? () => _leave(() => widget.onNavigate('person:$id'))
        : null;
    void detail() => _leave(() => openItemDetail(row.scope, item));
    return [
      if (item.progressing)
        fact(
          '取りかかり中',
          '${waitingDays(item.progressSince!, today) + 1}日目',
          note: [
            if (progressStale(item, today, progressStaleDays))
              '${waitingDays(progressMoved(item), today)}日更新なし',
            ?item.progressNote,
          ].join('・'),
          name: 'progress',
        ),
      if (item.waiting)
        fact(
          '連絡待ち',
          item.waitingWho ?? '相手は書いていません',
          note: nextSince(item.waitingSince!, today),
          name: 'waiting',
        ),
      if (item.promised)
        fact(
          '頼まれたこと',
          promiseFrom(item),
          note: [
            nextSince(item.promiseSince!, today),
            if (item.due == null &&
                waitingDays(item.promiseSince!, today) >= promiseUndatedDays)
              '期日なし',
          ].join('・'),
          name: 'promise',
          onTap: person(item.promisePerson),
        ),
      if (item.delegated) ...[
        fact(
          '任せた相手',
          item.delegationTo ?? 'AI（決めていません）',
          note: [
            nextSince(item.delegationSince!, today),
            if (delegationStale(item, today, delegationStaleDays))
              '${waitingDays(delegationMoved(item), today)}日動きなし',
          ].join('・'),
          late: delegationStale(item, today, delegationStaleDays),
          name: 'delegation',
        ),
        if (item.delegationNote case final note?) fact('ひとこと', note),
        fact('始め方', '任せたAIに「任せた項目をやって」と頼みます'),
      ],
      if (item.reviewAfter case final day?)
        fact(
          '見直す日',
          nextDate(day, today, weekday: true),
          note: day.compareTo(today) <= 0 ? '来ています' : null,
          name: 'review',
        ),
      if (item.due case final due?)
        fact(
          awaitingRound(item, today) ? '次の回' : '期日',
          nextDate(due, today, weekday: true),
          note: dueNote(due, item.firmness),
          late: nextLate(row, today),
          name: 'due',
        ),
      if (item.repeat case final repeat?)
        fact(
          '繰り返し',
          repeat.label,
          note: item.rounds?.label,
          late: item.lagging,
          name: 'repeat',
        ),
      if (itemEffortLabels[item.effort] case final effort?)
        fact('手間', effort, name: 'effort'),
      if (item.contexts.isNotEmpty)
        fact('場所・道具', contextsLabel(item.contexts), name: 'contexts'),
      if (item.steps case final steps?)
        fact(
          '手順',
          steps.finished ? '全部済み' : steps.items[steps.done],
          note: steps.finished
              ? '項目の完了を確かめる'
              : '${steps.done + 1}/${steps.items.length}',
          name: 'steps',
        ),
      if (item.references.isNotEmpty)
        fact(
          '資料',
          '${item.references.length}件',
          name: 'references',
          onTap: detail,
        ),
      if (item.agendaPerson case final id?)
        fact('次に話すこと', agendaName(id), name: 'agenda', onTap: person(id)),
      if (row.project case final project?)
        if (repo.milestoneOfItem(project.id, item) case final milestone?)
          fact(
            '節目',
            milestone.title,
            note: repo.milestonesOf(project.id)?.current?.id == milestone.id
                ? '今の節目'
                : null,
            name: 'milestone',
          ),
      if (item.choosing)
        fact(
          '選択肢',
          item.options.map((o) => o.label).join('・'),
          note: item.optionsSince == null
              ? null
              : nextSince(item.optionsSince!, today),
          name: 'options',
          onTap: detail,
        ),
      if (item.notes case final notes?)
        fact('この件のメモ', '${notes.count}件', name: 'notes', onTap: detail),
    ];
  }

  Widget _factList(List<NextFact> facts) {
    final look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        value = look.bodyStyle.copyWith(
          fontSize: look.touch ? 16 : look.body,
          height: 1.7,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, f) in facts.indexed)
          Padding(
            key: f.key,
            padding: EdgeInsets.only(top: i == 0 ? 0 : 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                SizedBox(
                  width: (look.touch ? 82 : 78) * scale.clamp(1, 1.4),
                  child: Text(f.label, style: look.noteStyle),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (f.onTap != null)
                        HubLink(
                          f.value,
                          size: value.fontSize,
                          onPressed: f.onTap,
                        )
                      else
                        Text(
                          f.value,
                          style: f.late
                              ? value.copyWith(color: look.shu)
                              : value,
                        ),
                      if (f.note case final note? when note.isNotEmpty)
                        Text(
                          note,
                          style: look.noteStyle.copyWith(
                            color: f.late ? look.shu : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ---- 候補の操作 ----

  Widget _candidateActions(NextRow row) {
    final look = HubLook.of(context),
        item = row.item,
        tag = nextTag(row),
        source = row.source,
        focus = c.today,
        blocked = busy || c.composing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    key: const Key('pane-take'),
                    onPressed: blocked || source == null
                        ? null
                        : () => takeCandidate(row),
                    child: const Text('やることに確定'),
                  ),
                  if (item != null)
                    OutlinedButton(
                      key: Key('today-$tag'),
                      onPressed: focus.full
                          ? null
                          : () => _keepToday(row, item),
                      child: const Text('今日やる'),
                    ),
                ],
              ),
            ),
            if (item != null) ...[
              const SizedBox(width: 12),
              HubLink(
                'やらない',
                key: const Key('pane-drop'),
                onPressed: busy ? null : () => dropCandidate(row),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (source == null)
          Text(
            'この行は、まだ操作できません。Mac miniの次の反映の後に、もう一度開いてください。',
            style: look.noteStyle,
          )
        else
          Wrap(
            spacing: 16,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (item != null && row.project != null) ...[
                Text('理由を伝えて外す', style: look.noteStyle),
                HubLink(
                  '読み違い',
                  key: const Key('pane-misread'),
                  size: look.small,
                  onPressed: busy
                      ? null
                      : () => excludeCandidate(row, 'misread'),
                ),
                HubLink(
                  '別のプロジェクトの話',
                  key: const Key('pane-wrong-project'),
                  size: look.small,
                  onPressed: busy
                      ? null
                      : () => excludeCandidate(row, 'wrong-project'),
                ),
              ],
              if (item == null)
                Text(
                  'AIの提案の行です。外す操作は、まだありません。',
                  key: const Key('pane-proposal'),
                  style: look.noteStyle,
                ),
              HubLink(
                '直してから確定',
                key: const Key('pane-take-edit'),
                size: look.small,
                onPressed: blocked
                    ? null
                    : () => takeCandidate(row, edit: true),
              ),
            ],
          ),
      ],
    );
  }

  /// 候補を「今日の3つ」に選ぶ。選んだ行は、まん中の一覧に移る。
  Future<void> _keepToday(NextRow row, NowItemRef item) async {
    await setToday(row.scope, item.key, true);
    if (mounted && c.today.picked(item.key)) closeNextPane();
  }

  // ---- 操作 ----

  /// 4つの操作（完了・今日の3つ・期日・ほか）。片付ける報告を送った行と、項目に結び付かない行では出さない。
  Widget? _operations(NextRow row) {
    final item = row.item, tag = nextTag(row);
    if (item == null || row.candidate || nextLeaving(row)) return null;
    final now = itemActionsOf(row.scope, item.key);
    if (now == null || now.closed) return null;
    final focus = c.today,
        picked = focus.picked(item.key),
        tick = nextTick(row),
        dated = now.actions.any((a) => a.op == ItemOp.schedule),
        others = now.actions.any((a) => a.op != ItemOp.schedule);
    Widget icon(HubIcons data) => HubIcon(data, size: 20);
    void toggle(String name) {
      refresh(() => nextPaneOpen = nextPaneOpen == name ? null : name);
      if (nextPaneOpen == 'more') unawaited(_loadPinned());
    }

    final all = [
      HubOperation(
        key: const Key('pane-done'),
        icon: icon(HubIcons.check),
        label: item.repeating
            ? '今回を完了'
            : row.question
            ? '解決'
            : '完了',
        semanticLabel: tick?.label,
        onPressed: tick?.run == null
            ? null
            : () => _leaving(row, () => tick!.run!()),
      ),
      HubOperation(
        key: Key('today-$tag'),
        icon: icon(HubIcons.sun),
        label: '今日の3つ',
        semanticLabel: picked
            ? '今日の3つから外す'
            : focus.full
            ? '今日の3つは、もう埋まっています'
            : '今日やる（今日の3つに入れる）',
        selected: picked,
        onPressed: !picked && focus.full
            ? null
            : () => setToday(row.scope, item.key, !picked),
      ),
      HubOperation(
        key: const Key('pane-due'),
        icon: icon(HubIcons.calendar),
        label: '期日',
        selected: nextPaneOpen == 'due',
        onPressed: dated ? () => toggle('due') : null,
      ),
      HubOperation(
        key: Key('${row.unassigned ? 'unassigned' : 'item'}-more-$tag'),
        icon: icon(HubIcons.more),
        label: 'ほか',
        semanticLabel: 'ほかの操作',
        selected: nextPaneOpen == 'more',
        onPressed: others ? () => toggle('more') : null,
      ),
    ];
    // 文字を大きくしているときは、2つずつ2段に並べる。
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    Widget line(List<Widget> ops) => IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, op) in ops.indexed) ...[
            if (i > 0) const SizedBox(width: 6),
            Expanded(child: op),
          ],
        ],
      ),
    );
    return scale <= 1.3
        ? line(all)
        : _spaced([line(all.sublist(0, 2)), line(all.sublist(2))], gap: 6);
  }

  /// 行が一覧から外れる操作を、下から出る面を閉じてから行う（広い画面では、右の欄に出したまま行う）。
  void _leaving(NextRow row, VoidCallback run) {
    if (closeNextSheet != null) closeNextPane();
    run();
  }

  Future<void> _loadPinned() async {
    await c.loadItemOps();
    if (mounted) refresh(() {});
  }

  /// 開いている操作の中身（「期日」か「ほか」）。
  Widget? _opened(NextRow row, String today) {
    final item = row.item;
    if (item == null || nextPaneOpen == null || nextLeaving(row)) return null;
    final now = itemActionsOf(row.scope, item.key);
    if (now == null || now.closed) return null;
    return switch (nextPaneOpen) {
      'due' when !row.candidate => _dueChoices(row, item, today),
      'more' => _moreChoices(row, item, now.actions),
      _ => null,
    };
  }

  Widget _dueChoices(NextRow row, NowItemRef item, String today) {
    final look = HubLook.of(context), tomorrow = addScheduleDays(today, 1);
    String next(int weekday) {
      var day = tomorrow;
      while (scheduleWeekday(day) != weekday) {
        day = addScheduleDays(day, 1);
      }
      return day;
    }

    final saturday = next(6), monday = next(1);
    return Column(
      key: const Key('pane-due-choices'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (item.repeating)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '定例の期日と繰り返しは、日を選ぶ画面で変えます。',
              style: look.noteStyle,
            ),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: look.touch ? 0 : 6,
            children: [
              for (final (label, day) in [
                ('今日', today),
                ('明日', tomorrow),
                if (saturday != tomorrow)
                  (nextDate(saturday, today, weekday: true), saturday),
                if (monday != tomorrow)
                  (nextDate(monday, today, weekday: true), monday),
                if (item.due != null) ('なし', null),
              ])
                ChoiceChip(
                  key: Key('pane-due-${day ?? 'none'}'),
                  label: Text(label),
                  selected: item.due == day,
                  onSelected: busy || item.due == day
                      ? null
                      : (_) => _setDue(row, item, day),
                ),
            ],
          ),
        HubLink(
          '日を選ぶ・見直す日を付ける',
          key: Key(
            '${row.unassigned ? 'unassigned-' : ''}schedule-${nextTag(row)}',
          ),
          onPressed: busy
              ? null
              : () => _run(row, ItemOp.schedule),
        ),
      ],
    );
  }

  /// 期日だけを変える。見直す日は残すが、新しい期日より後なら外す（期日を過ぎるまで隠れてしまうため）。
  Future<void> _setDue(NextRow row, NowItemRef item, String? due) async {
    final review =
        due != null && (item.reviewAfter?.compareTo(due) ?? -1) > 0
        ? null
        : item.reviewAfter;
    unawaited(c.rememberItemOp(ItemOp.schedule));
    try {
      final result = await c.requestItemSchedule(
        row.scope,
        item.key,
        due,
        review,
      );
      if (!mounted) return;
      if (result.saved) refresh(() => nextPaneOpen = null);
      requestNotice(
        context,
        c,
        result,
        due == null
            ? '期日を外す依頼をしました。Mac miniで処理されると一覧に反映されます。'
            : '期日を${nextDate(due, hubToday(), weekday: true)}にする依頼をしました。Mac miniで処理されると一覧に反映されます。',
      );
    } catch (e) {
      if (mounted) notice(context, HubController.message(e));
    }
  }

  /// 項目の操作を1つ行う。
  void _run(NextRow row, ItemOp op) {
    final action = itemActionsOf(
      row.scope,
      row.item!.key,
    )?.actions.where((a) => a.op == op).firstOrNull;
    if (action != null) unawaited(_act(row, action));
  }

  /// 片付ける・移す操作は、下から出る面を閉じてから行う（行が一覧から外れ、結果の案内も面に隠れるため）。
  Future<void> _act(NextRow row, ItemAction action) async {
    if (action.op.group == ItemOpGroup.tidy) {
      closeNextSheet?.call();
    }
    await runItemAction(action);
  }

  /// 「ほか」の操作。まとまりごとに、上に細い線を引いて並べる。
  Widget _moreChoices(NextRow row, NowItemRef item, List<ItemAction> actions) {
    final look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        tag = nextTag(row)!,
        blocked = busy,
        listed = [
          for (final a in actions)
            // 期日は4つの操作に、確定は候補の主なボタンにある。
            if (row.candidate ? a.op != ItemOp.take : a.op != ItemOp.schedule) a,
          // プロジェクト未定の行では、行に付けていた操作もここに入れる。
          if (row.unassigned && !row.candidate) ...[
            if (item.repeating)
              ItemAction(
                ItemOp.stopRepeating,
                key: Key('unassigned-resolve-$tag'),
                label: '定例をやめる',
                run: () => reportUnassigned(item, 'resolve'),
              ),
            ItemAction(
              ItemOp.exclude,
              key: Key('unassigned-reject-$tag'),
              label: '却下',
              run: () => reportUnassigned(item, 'exclude'),
            ),
          ],
        ],
        pinned = c.itemOps.pinned.isEmpty
            ? const <ItemAction>[]
            : [
                for (final op in c.itemOps.frequent({
                  for (final a in listed) a.op,
                }))
                  listed.firstWhere((a) => a.op == op),
              ];
    Widget word(Key key, String label, VoidCallback? run) => TextButton(
      key: key,
      style: TextButton.styleFrom(
        minimumSize: Size(0, look.touch ? 44 : 30),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        foregroundColor: look.ink,
        textStyle: look.bodyStyle.copyWith(height: 1.4),
        alignment: AlignmentDirectional.centerStart,
      ),
      onPressed: blocked ? null : run,
      child: Text(label),
    );
    Widget group(String label, List<Widget> words) => Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: look.line)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: (look.touch ? 82 : 78) * scale.clamp(1, 1.4),
            child: Padding(
              padding: EdgeInsets.only(top: look.touch ? 12 : 5),
              child: Text(label, style: look.noteStyle),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(child: Wrap(spacing: 6, children: words)),
        ],
      ),
    );
    VoidCallback? run(ItemAction a) => a.enabled ? () => _act(row, a) : null;
    return Column(
      key: const Key('pane-more-choices'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pinned.isNotEmpty)
          group('よく使う', [
            for (final a in pinned)
              word(Key('frequent-${a.op.id}'), a.label, run(a)),
          ]),
        for (final g in ItemOpGroup.values)
          if ([
                for (final a in listed)
                  if (a.op.group == g) word(a.key, a.label, run(a)),
                // もう済んでいた候補は、確定せずに片付けられる。
                if (g == ItemOpGroup.tidy && row.candidate)
                  word(
                    Key('${row.unassigned ? 'unassigned-' : ''}resolve-$tag'),
                    row.question ? '解決にする' : '完了にする',
                    () => _leaving(
                      row,
                      () => row.project == null
                          ? reportUnassigned(item, 'resolve')
                          : reportItem(row.project!, item, 'resolve'),
                    ),
                  ),
              ]
              case final words when words.isNotEmpty)
            group(g.label, words),
      ],
    );
  }

  /// 右の欄の終わりに置く、メモと詳しい画面への入口。
  List<Widget> _footer(NextRow row) {
    final item = row.item, look = HubLook.of(context);
    if (item == null) return const [];
    return [
      Wrap(
        spacing: 20,
        runSpacing: 4,
        children: [
          if (row.candidate && nextPaneOpen != 'more' && !nextLeaving(row))
            HubLink(
              'ほかの操作',
              key: Key(
                '${row.unassigned ? 'unassigned' : 'item'}-more-${nextTag(row)}',
              ),
              onPressed: () {
                refresh(() => nextPaneOpen = 'more');
                unawaited(_loadPinned());
              },
            ),
          if (itemNoteAvailable(row.scope, item))
            HubLink(
              '＋ この件のメモを書く',
              key: const Key('pane-note'),
              onPressed: c.composing || c.saving
                  ? null
                  : () => writeItemNote(row.scope, item),
            ),
          HubLink(
            'くわしく見る',
            key: Key('item-detail-${nextTag(row)}'),
            color: look.sub,
            semanticLabel: 'くわしく見る（印と、これまでの動き）',
            onPressed: () => _leave(() => openItemDetail(row.scope, item)),
          ),
        ],
      ),
    ];
  }

  // ---- 下から出る面（狭い画面） ----

  Future<void> _openSheet(NextRow row) async {
    if (closeNextSheet != null) return;
    refresh(() {
      nextPicked = row.id;
      nextPaneOpen = null;
    });
    ModalRoute<Object?>? route;
    void close() {
      closeNextSheet = null;
      final r = route, navigator = r?.navigator;
      if (r == null || navigator == null || !r.isActive) return;
      // 上に確認の画面などが重なっていれば、この面だけを外す。
      r.isCurrent ? navigator.pop() : navigator.removeRoute(r);
    }

    closeNextSheet = close;
    await showModalBottomSheet<void>(
      context: context,
      // 下のタブも覆う（ほかのダイアログと同じ）。
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) {
        route = ModalRoute.of(context);
        return NextSheet(
          redraw: Listenable.merge([c, nextRedraw]),
          build: () => _sheetParts(row),
        );
      },
    );
    if (closeNextSheet == close) closeNextSheet = null;
    if (mounted && nextPicked == row.id) {
      refresh(() {
        nextPicked = null;
        nextPaneOpen = null;
      });
    }
  }

  /// 下から出る面の中身（流れる部分と、下に固定する操作）。
  ({Widget body, Widget? operations}) _sheetParts(NextRow opened) {
    final look = HubLook.of(context);
    if (!mounted || c.repository == null) {
      return (body: const SizedBox.shrink(), operations: null);
    }
    final list = nextListOf(
          repo,
          section: nextSection,
          now: DateTime.now(),
          picked: {for (final p in c.today.picks) p.itemKey},
        ),
        row = list.find(opened.id);
    if (row == null) {
      return (
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'この項目は、一覧から外れました。',
                key: const Key('next-sheet-gone'),
                style: look.bodyStyle,
              ),
            ),
            IconButton(
              key: const Key('pane-close'),
              tooltip: '閉じる',
              onPressed: closeNextPane,
              icon: const HubIcon(HubIcons.close, size: 18),
            ),
          ],
        ),
        operations: null,
      );
    }
    return (
      body: _spaced([
        ..._detail(row, list.today),
        if (_opened(row, list.today) case final opened?)
          ShowOnce(key: ValueKey('sheet:$nextPaneOpen'), child: opened),
        ..._footer(row),
      ]),
      operations: _operations(row),
    );
  }
}

/// 組み立てられたときに、見えるところまで送る部品（開いた操作が、面の下に隠れたままにならないように）。
class ShowOnce extends StatefulWidget {
  const ShowOnce({super.key, required this.child});
  final Widget child;

  @override
  State<ShowOnce> createState() => _ShowOnceState();
}

class _ShowOnceState extends State<ShowOnce> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 下から出る面の枠。操作の結果（「取り消す」も）は、画面下の案内が面に隠れるので、面の中にも出す。
class NextSheet extends StatefulWidget {
  const NextSheet({super.key, required this.redraw, required this.build});

  /// 描き直すきっかけ（面は別の画面として重なっているので、元の画面を描き直しても変わらない）。
  final Listenable redraw;
  final ({Widget body, Widget? operations}) Function() build;

  @override
  State<NextSheet> createState() => _NextSheetState();
}

class _NextSheetState extends State<NextSheet> {
  String? _result;
  NoticeAction? _action;

  @override
  void initState() {
    super.initState();
    noticeMirrors.add(_noticed);
  }

  @override
  void dispose() {
    noticeMirrors.remove(_noticed);
    super.dispose();
  }

  void _noticed(String text, NoticeAction? action) {
    if (!mounted) return;
    setState(() {
      _result = text;
      _action = action;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.redraw,
    builder: (context, _) {
      final look = HubLook.of(context), parts = widget.build();
      return Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: '選んだ行の中身と操作',
        child: ConstrainedBox(
          key: const Key('next-sheet'),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .86,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    decoration: BoxDecoration(
                      color: look.line2,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 26),
                    child: parts.body,
                  ),
                ),
                if (_result case final result?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                    child: Semantics(
                      liveRegion: true,
                      child: HubNote(
                        children: [
                          Text(
                            result,
                            key: const Key('next-sheet-result'),
                            style: look.noteStyle.copyWith(color: look.ink),
                          ),
                          if (_action case final action?)
                            HubLink(
                              action.label,
                              key: const Key('next-sheet-undo'),
                              onPressed: () {
                                setState(() => _action = null);
                                action.onPressed();
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                if (parts.operations case final operations?)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: look.line)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                      child: operations,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
