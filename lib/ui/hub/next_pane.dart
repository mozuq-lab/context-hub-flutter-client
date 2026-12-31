import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/item_ops.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../labels.dart' show dayChoiceLabel;
import '../look/buttons.dart';
import '../look/choices.dart';
import '../look/facts.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/selectable_phrase.dart';
import '../markdown_view.dart';
import '../memo_line.dart';
import '../notice.dart';
import '../parts.dart' show entryNote, softEntryNotes;
import '../undo.dart';
import '../waiting_line.dart';
import 'agenda_section.dart';
import 'decisions_section.dart';
import 'fold_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'intake_page.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_more.dart';
import 'item_rows.dart';
import 'next_candidates.dart';
import 'next_facts.dart';
import 'columns.dart';
import 'next_row.dart';
import 'next_sheet.dart';
import 'progress_section.dart';
import 'project_about.dart';
import 'project_current.dart';
import 'question_section.dart';
import 'record_pane.dart';
import 'someday_page.dart';
import 'today_page.dart';
import 'today_pick_page.dart';
import 'unassigned_section.dart';
import 'wait_reply_section.dart';

/// 右の欄（下から出る面）に出す、行ではないもの（「このプロジェクトについて」など）。[id]は開いているものの名前、[label]は読み上げの名前、
/// [parts]は上から並べる中身（行を並べることがあるので、行でないものは`nextInset`で包む）。
typedef PaneDetail = ({String id, String label, List<Widget> parts});

/// 右の欄（狭い画面では下から出る面）。選んだ行の、もとのメモ・付いている値・操作を出す。
/// 何も選んでいないときは、「やることの候補」の先頭を出す。
extension HubNextPane on HubViewState {
  /// 行を押したとき。広い画面では右の欄に、狭い画面では下から出る面に中身を出す。
  void pickNext(NextRow row, NextView view) =>
      openPane(row.id, wide: view.wide);

  /// [id]（行の名前か、[paneDetail]の名前）の中身を、右の欄（狭い画面では、下から出る面）に出す。面がもう開いていれば、中身を替える。
  /// 記録の画面などを重ねている間は、広い画面でも、その上に面で出す。[anywhere]は、いまの一覧に並んでいなくても出す項目か。
  void openPane(String id, {required bool wide, bool anywhere = false}) {
    final covered = !(ModalRoute.of(context)?.isCurrent ?? true);
    if (closeNextSheet != null || wide && !covered) {
      refresh(() {
        nextPicked = id;
        nextAnywhere = anywhere;
        nextPaneOpen = null;
      });
    } else {
      unawaited(openNextSheet(id, anywhere: anywhere, covered: covered));
    }
  }

  /// 開いているもののうち、行ではないもの。行を開いている・何も開いていないときはnull。[close]は、「閉じる」に止まるためのフォーカス。
  PaneDetail? paneDetail({FocusNode? close}) {
    final project = openProject, id = nextPicked;
    if (id == null) return null;
    if (recordPaneName(id)) return recordDetail(id, close: close);
    if (id.startsWith('someday:')) return somedayDetail(id, close: close);
    if (id.startsWith('intake:')) return intakeDetail(id, close: close);
    if (project == null) return null;
    return id == aboutId(project)
        ? aboutProject(project, close: close)
        : decisionDetail(project, id, close: close);
  }

  /// 開いているもの[id]の、行の名前。
  String _pickedLine(String id) => recordPaneName(id) ? recordLineName(id) : id;

  /// 右の欄（下から出る面）を閉じる。右の欄に止まっていたときは、開いていた行の文へ戻る。
  void closeNextPane() {
    final close = closeNextSheet;
    if (close != null) close();
    if (nextPicked case final id?
        when nextSide.currentState?.hasFocus ?? false) {
      focusNext(_pickedLine(id));
    }
    if (mounted && (nextPicked != null || nextPaneOpen != null)) {
      refresh(() {
        nextPicked = null;
        nextPaneOpen = null;
      });
    }
  }

  /// 右の欄（下から出る面）で押したボタンが押せなくなる前に、止まる所をそこから外しておく（右の欄では「閉じる」へ移す）。
  ///
  /// 止まったまま押せなくなると、Flutterと[FocusColumn]が次に止まる所を選び直す。続けて開いた面より後に決まるので、面の後ろに
  /// 止まったままになり、キーボードでは面の中を押せない。
  void letGoOfPane() {
    if (closeNextSheet != null) {
      final now = FocusManager.instance.primaryFocus;
      if (now is! FocusScopeNode) now?.unfocus();
    } else if (nextSide.currentState?.hasFocus ?? false) {
      stopAt(nextCloseFocus);
    }
  }

  /// 選んでいる行。[list]を渡すと、その並び（絞り込みに合うもの）だけから探し、渡さなければ、置き場をぜんぶ探す
  /// （[nextAnywhere]の間は、渡してもぜんぶ探す）。
  /// 足したばかりの行を開いたまま反映されると、行の名前が変わるので、載った項目の行に選び直す。
  NextRow? nextPickedRow([NextList? list]) {
    final id = nextPicked;
    if (id == null) return null;
    if (nextAnywhere) list = null;
    // 行の名前は、置き場で始まる（`nextItemId`）。
    final of = nextAnywhere ? repo.projects[id.split(':').first] : openProject,
        now = hubNow(),
        lists = [
          ?list,
          if (list == null)
            for (final section in ['next', 'open'])
              nextListOf(
                repo,
                section: section,
                now: now,
                picked: c.today.keys,
                of: of,
              ),
        ];
    for (final list in lists) {
      if (list.find(id) case final row?) return row;
    }
    // プロジェクトの画面の「現在地」に並ぶ、AIのまとめの文。
    if (of != null) {
      for (final row in currentRows(of)) {
        if (row.id == id) return row;
      }
    }
    if (id.startsWith(nextPendingPrefix)) {
      final input = repo
          .inputOfRequest(id.substring(nextPendingPrefix.length))
          ?.sourceId;
      if (input == null) return null;
      for (final list in lists) {
        for (final row in list.rows) {
          if ((row.item?.action ?? false) && row.item!.inputId == input) {
            nextPicked = row.id;
            return row;
          }
        }
      }
      return null;
    }
    // 一覧には並ばない項目（「いつかやる」へ移した・片付いた行を、今日の3つに選んだままのときなど）。
    return list == null ? nextRowById(repo, id) : null;
  }

  // ---- もとのメモ ----

  /// 入力ID（[inputId]）のもとのメモ。原文がこの端末に届いていなければnull。
  /// [item]を渡すと、その文の元になっていそうなところから抜き出す。
  NextSource? nextSource(String? inputId, {String item = ''}) {
    final record = inputId == null ? null : repo.inputRecord(inputId);
    return record == null ? null : memoSource(repo, record, item: item);
  }

  /// もとのメモの1件。押すと記録を開く（[MemoLine]）。
  Widget sourceView(
    NextSource source, {
    Key? key,
    String name = 'もとのメモ',
    List<String> above = const [],
    bool edited = false,
  }) => MemoLine(
    source,
    key: key,
    name: name,
    above: above,
    edited: edited,
    onTap: () => leaveNext(() => open(source.recordId)),
  );

  /// 画面を移る操作の前に、下から出る面を閉じる（面は画面の上に重なっているため）。
  void leaveNext(VoidCallback go) {
    closeNextSheet?.call();
    go();
  }

  // ---- 右の欄の全体 ----

  /// 右の欄。[row]（選んでいる行）か[paneDetail]があればその中身と操作、なければ画面ごとの添えもの（[idle]。読み上げの名前は
  /// [idleLabel]）を出す。
  Widget sidePane(
    NextRow? row, {
    required String today,
    required bool roomy,
    required String idleLabel,
    required Widget Function() idle,
  }) {
    final detail =
        paneDetail(close: nextCloseFocus) ??
        (row == null ? null : rowDetail(row, today, close: nextCloseFocus));
    final id = detail?.id;
    // 行を並べることがある。行は左右へ少しはみ出させるので、その分だけ余白を減らす。
    final side = (roomy ? 24.0 : 20.0) - HubRow.overhang(HubLook.of(context));
    // 出していた行が一覧から消えると、同じところに候補の丸などが並ぶ。「完了」などを狙った1回で、別のものを押さないようにする。
    if (id == null && nextPaneFilled) holdNext();
    nextPaneFilled = id != null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: detail?.label ?? idleLabel,
      child: FocusColumn(
        key: nextSide,
        // 左の端からは、開いている行の文へ戻る。
        toLeft: () => id == null
            ? nextMiddle.currentState?.enter()
            : focusNext(_pickedLine(id)),
        home: nextCloseFocus,
        child: FocusBlock(
          child: SingleChildScrollView(
            // 別の行を選んだら、先頭から見せる。
            key: ValueKey('next-pane:$id'),
            // 送るキー（PageDownなど）を受けるのは、まん中の一覧だけにする（Androidでは、両方が受けると例外になる）。
            primary: false,
            padding: EdgeInsets.fromLTRB(
              side,
              (roomy ? 46 : 40) - (id == null ? 0 : paneHeadInset),
              side,
              60,
            ),
            child: detail == null ? idle() : nextStack(detail.parts),
          ),
        ),
      ),
    );
  }

  /// 選んだものの頭。印・文（[own]なら自分の書いた文の書体）・その下の短い語[note]と、右の「閉じる」。[sources]があれば、線でつなぐ。
  /// 印を付けないときは、文を本文の端にそろえる。
  Widget paneHead({
    Widget? mark,
    required String text,
    required String note,
    bool own = false,
    FocusNode? close,
    List<Widget> sources = const [],
  }) {
    final look = HubLook.of(context),
        head = Row(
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
                      text,
                      style: own
                          ? look.ownStyle(look.title)
                          : look.sectionStyle(),
                    ),
                  ),
                  Text(note, style: look.noteStyle),
                ],
              ),
            ),
            const SizedBox(width: 8),
            paneCloseButton(focus: close),
          ],
        );
    return nextInset(
      mark == null
          ? head
          : SourceThread(
              markHeight: look.iconBox,
              mark: mark,
              head: head,
              sources: sources,
            ),
    );
  }

  /// 「閉じる」のボタンと題の1行目の中心をそろえるために、題の上に空ける幅（欄の上の余白から、同じ分だけ引く）。
  double get paneHeadInset => (HubLook.of(context).iconBox - 26) / 2;

  /// 右の欄（下から出る面）を閉じるボタン。
  Widget paneCloseButton({FocusNode? focus}) {
    final look = HubLook.of(context);
    return IconButton(
      key: const Key('pane-close'),
      focusNode: focus,
      tooltip: '閉じる',
      constraints: BoxConstraints.tightFor(
        width: look.iconBox,
        height: look.iconBox,
      ),
      padding: EdgeInsets.zero,
      onPressed: closeNextPane,
      icon: const HubIcon(HubIcons.close, size: 18),
    );
  }

  /// 縦に並べる。間は20。
  Widget nextStack(List<Widget> parts, {double gap = 20}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, part) in parts.indexed) ...[
        if (i > 0) SizedBox(height: gap),
        part,
      ],
    ],
  );

  /// 右の欄の、短い案内。
  Widget paneSay(String text, {Key? key}) => nextInset(
    PhraseText(
      text,
      key: key,
      style: HubLook.of(context).bodyStyle
          .copyWith(color: HubLook.of(context).sub),
    ),
  );

  /// 「次の一手」で何も選んでいないとき。候補があれば先頭の3件を出す。
  Widget candidatesPane(NextList list) {
    final look = HubLook.of(context), all = list.candidates;
    if (all.isEmpty) {
      return paneSay(
        'メモを書くと、AIがやることの候補を拾って、ここに並べます。',
        key: const Key('next-pane-empty'),
      );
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
          PhraseText('AIがメモから拾いました。丸を押すと、自分のやることになります。', style: look.noteStyle),
        ),
        const SizedBox(height: 10),
        for (final (i, row) in all.take(3).indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: nextRow(row, view, above: i == 0 ? null : all[i - 1]),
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

  /// 選んだ行の中身と操作。片付いた項目なら、その中身。[close]は、「閉じる」に止まるためのフォーカス、[operations]は、4つの操作も
  /// 並べるか（下から出る面では、下に固定する）。
  PaneDetail rowDetail(
    NextRow row,
    String today, {
    FocusNode? close,
    bool operations = true,
  }) {
    final item = row.item, project = row.project;
    if (item != null && item.resolved) {
      return closedDetail(row.id, row.scope, item, close: close);
    }
    return (
      id: row.id,
      label: '選んだ行の中身と操作',
      parts: [
        ..._detail(row, today, close: close),
        if (item != null && !nextLeaving(row)) ...[
          if (project != null) ?optionsPart(project, item),
          ?stepsPart(
            row.scope,
            item,
            '${row.unassigned ? 'unassigned-' : ''}${nextTag(row)}',
          ),
        ],
        if (item != null) ?referencesPart(item),
        if (operations)
          if (nextOperations(row) case final four?) nextInset(four),
        if (_shownChoices(row, today) case final shown?) nextInset(shown),
        if (_links(row) case final links?) nextInset(links),
        if (item != null) ...itemParts(row.scope, item),
      ],
    );
  }

  /// 題・種類・もとのメモと、反映待ちの依頼・注意・付いている値。左右の余白は、それぞれが持つ。
  List<Widget> _detail(NextRow row, String today, {FocusNode? close}) {
    final look = HubLook.of(context),
        item = row.item,
        project = row.project,
        sources = rowSources(row),
        near = sources.isEmpty ? _near(row) : const <NextSource>[],
        facts = nextFacts(row, today);
    final title = look.sectionStyle();
    final head = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SourceThread(
          markHeight: look.iconBox,
          mark: row.reading || row.question && !row.candidate
              ? questionMark(row, today)
              : RingMark(nextRing(row, today)),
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
                      // 右の欄は、行を押すと離れたところで変わるので、何を開いたかを読み上げる。
                      liveRegion: closeNextSheet == null,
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
                                onRecord: (id) => leaveNext(() => open(id)),
                              ),
                            )
                          : SelectablePhrase(row.shown, style: title),
                    ),
                    Wrap(
                      spacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(nextOrigin(row), style: look.noteStyle),
                        if (project == null)
                          Text('プロジェクト未定', style: look.noteStyle)
                        else if (project.id != openProject?.id)
                          HubLink(
                            project.title,
                            key: const Key('pane-project'),
                            size: look.small,
                            onPressed: () => leaveNext(
                              () => widget.onNavigate('project:${project.id}'),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              paneCloseButton(focus: close),
            ],
          ),
          sources: [
            for (final s in sources)
              sourceView(s, key: const Key('source-record')),
          ],
        ),
        if (near.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text('「${project!.title}」の最近のメモ', style: look.noteStyle),
          const SizedBox(height: 6),
          for (final s in near)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: sourceView(
                s,
                key: const Key('near-record'),
                name: '最近のメモ',
              ),
            ),
        ],
      ],
    );
    return [
      nextInset(head),
      if (_waiting(row) case final waiting?) nextInset(waiting),
      if (row.candidate) nextInset(_candidateActions(row)),
      if (item != null && item.someday && !nextLeaving(row))
        if (somedayEntryOf(row.scope, item) case final entry
            when !repo.somedayAsked(entry))
          nextInset(somedayActions(entry)),
      if (row.reading && project != null)
        if (readingActions(project, row) case final actions?)
          nextInset(actions),
      ..._attention(row),
      if (facts.isNotEmpty)
        nextInset(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              HubFacts(facts),
              if (item == null ? null : roundsPart(item) case final rounds?)
                Padding(padding: const EdgeInsets.only(top: 4), child: rounds),
            ],
          ),
        ),
    ];
  }

  /// 押して開けるリンクを含む文か。
  static bool _linked(String text) =>
      text.contains('](') || text.contains('[[') || text.contains('://');

  /// 線でつなぐ、もとのメモ（3件まで）。直接足した行動には、もとのメモがない。
  List<NextSource> rowSources(NextRow row) {
    final first = row.memoId == null ? null : repo.inputRecord(row.memoId!),
        out = <NextSource>[],
        seen = <String>{};
    for (final record in [
      ?first,
      for (final id in row.entry?.references ?? const <String>[])
        ?repo.records[id],
    ]) {
      if (out.length == 3 || !seen.add(record.id)) continue;
      if (memoSource(repo, record, item: row.text) case final source?) {
        out.add(source);
      }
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
        ?memoSource(repo, m.root),
    ];
  }

  // ---- 反映待ち ----

  /// 反映を待っている依頼の1行（[WaitingLine]）。
  Widget waitingLine(
    String text, {
    Key? key,
    String? requestId,
    Undone? undone,
  }) => WaitingLine(
    text,
    key: key,
    controller: c,
    requestId: requestId,
    undone: undone,
  );

  /// 反映を待っている依頼。
  Widget? _waiting(NextRow row) {
    final item = row.item,
        notes = item == null ? 0 : repo.pendingNotesFor(item.key);
    final lines = [
      if (row.pending case final pending?)
        waitingLine(
          pending.state == 'waiting'
              ? 'まだ反映されていません。'
              : 'Mac miniが受け取りました。次の反映で、一覧に載ります。',
          key: const Key('pane-pending'),
          requestId: pending.requestId,
        ),
      if (item != null) ...[
        for (final r in repo.pendingRequestsFor(item))
          waitingLine(
            repo.requestReceived(r.requestId)
                ? '${r.name}は、Mac miniが受け取りました。次の反映で、一覧に載ります。'
                : '${r.name}は、まだ反映されていません。',
            key: Key('pane-pending-${r.requestId}'),
            requestId: r.requestId,
          ),
        if (repo.correctionRequestIdForInput(item.inputId) case final id?)
          waitingLine('文の変更は、まだ反映されていません。', requestId: id),
        if (notes > 0) waitingLine(pendingNotesWords(notes)),
        if (row.unassigned)
          if (repo.projectCreationTaking(item) case final title?)
            waitingLine(
              '新しいプロジェクト「$title」の次の一手にします（反映待ち）',
              key: Key('unassigned-creating-${nextTag(row)}'),
            )
          else if (!item.action && repo.takenOver(item.inputId, item.text))
            waitingLine('やることにしました（反映待ち）'),
      ],
    ];
    return lines.isEmpty ? null : nextStack(lines, gap: 4);
  }

  // ---- 注意 ----

  /// 答えや確認が要るもの（AIからの質問・返事が来たかも・片付いたかも・前に決めた問い・先待ち・まとめた行）。左右の余白は、
  /// それぞれが持つ。
  List<Widget> _attention(NextRow row) {
    final item = row.item, project = row.project, entry = row.entry;
    if (item == null) {
      final from = row.source;
      return [
        for (final w in entry?.warnings ?? const <String>[])
          if (!softEntryNotes.contains(w))
            nextInset(entryNote(context, w, problem: true)),
        if (project != null && from != null)
          if (repo.foldsIntoProposal(project.id, from.inputId, from.text)
              case final folds when folds.isNotEmpty)
            nextInset(foldLine(project.id, folds)),
      ];
    }
    if (nextLeaving(row)) return const [];
    final folds = repo.foldsInto(row.scope, item.key);
    return [
      if (talkBox(row.scope, item) case final talk?) nextInset(talk),
      for (final w in entry?.warnings ?? const <String>[])
        if (!softEntryNotes.contains(w))
          nextInset(entryNote(context, w, problem: true)),
      if (questionLine(row.scope, item, merged: project?.merged ?? false)
          case final question?)
        nextInset(question),
      if (item.waiting && repo.waitReplyFor(row.scope, item) != null)
        nextInset(waitReplyBox(project, item)),
      if (project != null) ...[
        for (final hint in item.hints) nextInset(hintBox(project, item, hint)),
        if (repo.decisionRepeatFor(project.id, item) != null)
          nextInset(decisionRepeatBox(project, item)),
      ],
      if (item.after != null) afterPart(item),
      if (item.worked != null) nextInset(workedLine(item)),
      if (folds.isNotEmpty) nextInset(foldLine(row.scope, folds)),
    ];
  }

  // ---- 候補の操作 ----

  Widget _candidateActions(NextRow row) {
    final look = HubLook.of(context),
        item = row.item,
        tag = nextTag(row),
        source = row.source;
    // 保存や読み直しの間も押せる（終わるのを待って送る）。
    final blocked = c.captureWarning != null || nextSending.contains(row.id);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          // 狭い欄でボタンが2段になったら、「やらない」は下の段にそろえる。
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    key: const Key('pane-take'),
                    onPressed: blocked || c.composing || source == null
                        ? null
                        : () => takeCandidate(row, chosen: true),
                    child: const Text('やることにする'),
                  ),
                  if (item != null)
                    OutlinedButton(
                      key: Key('today-$tag'),
                      onPressed: nextSending.contains(row.id)
                          ? null
                          : () => c.todayFull
                                ? todayFull()
                                : _keepToday(row, item),
                      child: const Text('今日やる'),
                    ),
                ],
              ),
            ),
            if (row.dropTarget != null) ...[
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: look.touch ? 48 : 40),
                child: Align(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: HubLink(
                    'やらない',
                    key: const Key('pane-drop'),
                    onPressed: blocked
                        ? null
                        : () => dropCandidate(row, chosen: true),
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        if (source == null)
          Text(
            row.unassigned && !repo.intakeFeatures.unassignedActions
                ? 'Mac miniの本体が、プロジェクト未定の行の操作に対応していません。本体を更新すると使えます。'
                : 'この行は、まだ操作できません。Mac miniの次の反映の後に、もう一度開いてください。',
            key: const Key('pane-not-ready'),
            style: look.noteStyle,
          )
        else if (row.dropTarget == null)
          Text(
            repo.intakeFeatures.candidateDeclines
                ? 'この候補は、まだ「やらない」にできません。Mac miniの次の反映の後に、もう一度開いてください。'
                : 'この候補には、本体にまだ外す操作がありません。いまは「やることにする」だけができます。',
            key: const Key('pane-proposal'),
            style: look.noteStyle,
          )
        else if (item != null && row.project != null) ...[
          Text(
            '$dropNote\nAIの読み違いなら、理由を伝えて外すと、AIがメモを読み直します。',
            key: const Key('pane-drop-note'),
            style: look.noteStyle,
          ),
          Wrap(
            spacing: 16,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (reason, label, key) in const [
                ('misread', '読み違い', Key('pane-misread')),
                ('wrong-project', '別のプロジェクトの話', Key('pane-wrong-project')),
              ])
                HubLink(
                  label,
                  key: key,
                  size: look.small,
                  semanticLabel: '$labelとして外す',
                  onPressed: blocked
                      ? null
                      : () => excludeCandidate(row, reason),
                ),
            ],
          ),
        ] else
          Text(
            dropNote,
            key: const Key('pane-drop-note'),
            style: look.noteStyle,
          ),
      ],
    );
  }

  /// 「今日の3つ」が埋まっているときに押したら、理由と、空ける場所を示す。
  void todayFull() => notice(
    context,
    '今日選べるのは3つまでです。入れるには、先にどれかを外してください。',
    action: (label: '選び直す', onPressed: () => leaveNext(openTodayPick)),
    // 押した理由を読めればよいので、「取り消す」と同じ時間で消す（1つ外した後まで残さない）。
    duration: undoNoticeDuration,
  );

  /// 候補を「今日の3つ」に選ぶ。選んだ行は、まん中の一覧に移る。
  Future<void> _keepToday(NextRow row, NowItemRef item) async {
    if (await setToday(row.scope, item.key, true) && mounted) closeNextPane();
  }

  // ---- 操作 ----

  /// 4つの操作（完了・今日の3つ・期日・ほか）。片付ける報告を送った行と、項目に結び付かない行では出さない。
  Widget? nextOperations(NextRow row) {
    final item = row.item, tag = nextTag(row);
    if (item == null || row.candidate || nextLeaving(row)) return null;
    final now = itemActionsOf(row.scope, item.key);
    if (now == null || now.closed) return null;
    final picked = c.today.picked(item.key),
        full = !picked && c.todayFull,
            // 「いつかやる」に置いている間は選べない（先に「いまやる」で戻す）。選んだままなら、外せる。
            away =
            !picked && item.someday,
        tick = nextTick(row),
        dated = now.actions.any((a) => a.op == ItemOp.schedule),
        others = now.actions.any((a) => a.op != ItemOp.schedule);
    // 片付ける依頼を送っている間は、続けて押したキーがほかの操作に届かないよう、どれも止める。
    final free = !nextSending.contains(row.id);
    Widget icon(HubIcons data) => HubIcon(data, size: 20);

    final all = [
      HubOperation(
        key: const Key('pane-done'),
        icon: icon(HubIcons.check),
        label: item.repeating
            ? '今回を完了'
            : row.question
            ? '決まった'
            : '完了',
        semanticLabel: tick?.label,
        onPressed: !free || tick?.run == null
            ? null
            : () => _leaving(row, () => tick!.run!()),
      ),
      HubOperation(
        key: Key('today-$tag'),
        icon: icon(HubIcons.sun),
        label: '今日の3つ',
        semanticLabel: picked
            ? '今日の3つから外す'
            : away
            ? '今日の3つには、「いまやる」で戻してから入れられます'
            : full
            ? '今日の3つは、もう埋まっています'
            : '今日やる（今日の3つに入れる）',
        selected: picked,
        onPressed: !free || away
            ? null
            : () => full ? todayFull() : setToday(row.scope, item.key, !picked),
      ),
      HubOperation(
        key: const Key('pane-due'),
        icon: icon(HubIcons.calendar),
        label: '期日',
        selected: nextPaneOpen == 'due',
        onPressed: free && dated ? () => _toggleChoices('due') : null,
      ),
      HubOperation(
        key: Key('${row.unassigned ? 'unassigned' : 'item'}-more-$tag'),
        icon: icon(HubIcons.more),
        label: 'ほか',
        semanticLabel: 'ほかの操作',
        selected: nextPaneOpen == 'more' || nextPaneOpen == 'pins',
        onPressed: free && others ? () => _toggleChoices('more') : null,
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
        : nextStack([line(all.sublist(0, 2)), line(all.sublist(2))], gap: 6);
  }

  /// 行が一覧から外れる操作を、下から出る面を閉じてから行う（広い画面では、右の欄に出したまま行う）。
  void _leaving(NextRow row, VoidCallback run) {
    closeNextSheet == null ? letGoOfPane() : closeNextPane();
    run();
  }

  /// 操作の中身（[name]は`due`か`more`）を開く。開いていれば畳む。
  Future<void> _toggleChoices(String name) async {
    final open =
        nextPaneOpen == name || name == 'more' && nextPaneOpen == 'pins';
    refresh(() => nextPaneOpen = open ? null : name);
    if (nextPaneOpen != 'more') return;
    await c.loadItemOps();
    if (mounted) refresh(() {});
  }

  /// 開いている操作の中身を、見えるところまで送って出す。
  Widget? _shownChoices(NextRow row, String today) =>
      switch (_openedChoices(row, today)) {
        final opened? => KeepInView(
          key: ValueKey('choices:${row.id}:$nextPaneOpen'),
          child: opened,
        ),
        null => null,
      };

  /// 開いている操作の中身（「期日」か「ほか」か、「ほか」の先頭に置く操作の選び直し）。
  Widget? _openedChoices(NextRow row, String today) {
    final item = row.item;
    if (item == null || nextPaneOpen == null || nextLeaving(row)) return null;
    final now = itemActionsOf(row.scope, item.key);
    if (now == null || now.closed) return null;
    return switch (nextPaneOpen) {
      'due' when !row.candidate => _dueChoices(row, item, today),
      'more' => _moreChoices(row, item, now.actions),
      'pins' => _pinChoices(),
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
            child: Text('繰り返すものの期日と間隔は、日を選ぶ画面で変えます。', style: look.noteStyle),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: look.touch ? 0 : 6,
            children: [
              for (final (label, day) in [
                (dayChoiceLabel('今日', today), today),
                (dayChoiceLabel('明日', tomorrow), tomorrow),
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
          onPressed: busy ? null : () => _run(row, ItemOp.schedule),
        ),
      ],
    );
  }

  /// 期日だけを変える。見直す日は残すが、新しい期日より後なら外す（期日を過ぎるまで隠れてしまうため）。
  Future<void> _setDue(NextRow row, NowItemRef item, String? due) async {
    final before = item.reviewAfter,
        drops = due != null && (before?.compareTo(due) ?? -1) > 0,
        review = drops ? null : before;
    unawaited(c.rememberItemOp(ItemOp.schedule));
    try {
      await c.whenIdle();
      if (!mounted) return;
      final result = await c.requestItemSchedule(
        row.scope,
        item.key,
        due,
        review,
        // 見ている間に別の端末で日付が変わっていたら、見直す日を知らずに書き戻さないよう、止めて知らせる。
        seen: (due: item.due, reviewAfter: before),
      );
      if (result.saved && mounted) refresh(() => nextPaneOpen = null);
      final today = hubToday(),
          said = [
            due == null
                ? '期日を外しました。'
                : '期日を${nextDate(due, today, weekday: true)}にしました。',
            if (drops)
              '見直す日（${nextDate(before!, today, weekday: false)}）は、期日より後なので外しました。',
            'Mac miniが受け取るまで、「反映待ち」と出ます。',
          ].join();
      told.show((at) => requestNotice(at, c, result, said));
    } catch (e) {
      tellFailure(e);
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
    final tag = nextTag(row)!,
        blocked = busy,
        listed = [
          for (final a in actions)
            // 期日は4つの操作に、確定は候補の主なボタンにある。
            if (row.candidate ? a.op != ItemOp.take : a.op != ItemOp.schedule)
              a,
          // プロジェクト未定の行では、行に付けていた操作もここに入れる。
          if (row.unassigned && !row.candidate) ...[
            if (item.repeating)
              ItemAction(
                ItemOp.stopRepeating,
                key: Key('unassigned-resolve-$tag'),
                label: '繰り返しをやめる',
                run: () => reportUnassigned(item, 'resolve'),
              ),
            ItemAction(
              ItemOp.exclude,
              key: Key('unassigned-reject-$tag'),
              label: row.question ? '決めなくてよい' : 'もうやらない',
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
    HubChoice choice(Key key, String label, VoidCallback? run) =>
        (key: key, label: label, onPressed: blocked ? null : run);
    VoidCallback? run(ItemAction a) => a.enabled ? () => _act(row, a) : null;
    final look = HubLook.of(context);
    return Column(
      key: const Key('pane-more-choices'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HubChoices([
          (
            label: 'よく使う',
            choices: [
              for (final a in pinned)
                choice(Key('frequent-${a.op.id}'), a.label, run(a)),
            ],
          ),
          for (final g in ItemOpGroup.values)
            (
              label: g.label,
              choices: [
                for (final a in listed)
                  if (a.op.group == g) choice(a.key, a.label, run(a)),
                // もう済んでいた候補は、確定せずに片付けられる。
                if (g == ItemOpGroup.tidy && row.candidate)
                  choice(
                    Key('${row.unassigned ? 'unassigned-' : ''}resolve-$tag'),
                    row.question ? '決まったことにする' : '完了にする',
                    () => _leaving(
                      row,
                      () => row.project == null
                          ? reportUnassigned(item, 'resolve')
                          : reportItem(row.project!, item),
                    ),
                  ),
              ],
            ),
        ]),
        const SizedBox(height: 4),
        HubLink(
          '先頭に置く操作を選ぶ',
          key: const Key('item-ops-choose'),
          size: look.small,
          color: look.sub,
          onPressed: () => refresh(() => nextPaneOpen = 'pins'),
        ),
      ],
    );
  }

  /// 「ほか」の先頭（「よく使う」）に置く操作を選ぶ。この端末だけに残る。
  Widget _pinChoices() {
    final look = HubLook.of(context),
        pinned = c.itemOps.pinned,
        full = pinned.length >= ItemOpHabits.maxFrequent;
    // 期日は4つの操作に、「やることにする」は候補の主なボタンにあるので、「ほか」には並ばない。
    bool listed(ItemOp op) =>
        op != ItemOp.schedule && op != ItemOp.take || pinned.contains(op);
    return Column(
      key: const Key('pane-pins'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PhraseText(
          '「ほか」の先頭に置く操作を、${ItemOpHabits.maxFrequent}つまで選べます。空いたところには、この端末でよく使う操作が入ります（並びが変わるのは1日1回）。',
          style: look.noteStyle,
        ),
        for (final g in ItemOpGroup.values) ...[
          const SizedBox(height: 12),
          Text(g.label, style: look.noteStyle),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: look.touch ? 0 : 6,
            children: [
              for (final op in ItemOp.values)
                if (op.group == g && listed(op))
                  FilterChip(
                    key: Key('pin-op-${op.id}'),
                    label: Text(op.title),
                    showCheckmark: true,
                    selected: pinned.contains(op),
                    onSelected: full && !pinned.contains(op)
                        ? null
                        : (on) => c.pinItemOp(op, on),
                  ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        HubLink(
          '選び終える',
          key: const Key('item-ops-chosen'),
          onPressed: () => refresh(() => nextPaneOpen = 'more'),
        ),
      ],
    );
  }

  /// 操作に続けて置く、押せる文字（候補の細かい操作・この件のメモ・文を直す）。なければnull。
  Widget? _links(NextRow row) {
    final item = row.item;
    final edit = row.candidate && row.source != null
        ? HubLink(
            '直してやることにする',
            key: const Key('pane-take-edit'),
            onPressed: busy || c.composing
                ? null
                : () => takeCandidate(row, edit: true),
          )
        : null;
    // 片付ける依頼を送ったものには、4つの操作が出ない。
    final open = item != null && nextOperations(row) != null,
        links = [
          ?edit,
          if (item != null) ...[
            if (row.candidate && !nextLeaving(row))
              HubLink(
                nextPaneOpen == 'more' || nextPaneOpen == 'pins'
                    ? 'ほかの操作を閉じる'
                    : 'ほかの操作',
                key: Key(
                  '${row.unassigned ? 'unassigned' : 'item'}-more-${nextTag(row)}',
                ),
                onPressed: () => _toggleChoices('more'),
              ),
            ?noteLink(row.scope, item),
            if (open) ?editLink(item),
            if (c.today.picked(item.key) && !open) unpickLink(row.scope, item),
          ],
        ];
    return links.isEmpty
        ? null
        : Wrap(
            spacing: 20,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: links,
          );
  }
}
