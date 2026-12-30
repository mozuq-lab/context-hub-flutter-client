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
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../look/selectable_phrase.dart';
import '../look/tap.dart';
import '../markdown_view.dart';
import '../notice.dart';
import '../parts.dart' show entryNote, softEntryNotes;
import '../undo.dart';
import '../withdraw.dart';
import 'decisions_section.dart';
import 'fold_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_detail_page.dart';
import 'item_notes_section.dart';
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
import 'today_page.dart';
import 'today_pick_page.dart';
import 'unassigned_section.dart';
import 'wait_reply_section.dart';

/// もとのメモ。[own]は自分が書いたメモか（falseならAIの作業の記録）。
typedef NextSource = ({String text, bool own, String when, String recordId});

/// 右の欄（下から出る面）に出す、行ではないもの（「このプロジェクトについて」など）。[id]は開いているものの名前、[label]は読み上げの名前、
/// [parts]は上から並べる中身（行を並べることがあるので、行でないものは`nextInset`で包む）。
typedef PaneDetail = ({String id, String label, List<Widget> parts});

/// 右の欄（狭い画面では下から出る面）。選んだ行の、もとのメモ・付いている値・操作を出す。
/// 何も選んでいないときは、「やることの候補」の先頭を出す。
extension HubNextPane on HubViewState {
  /// 行を押したとき。広い画面では右の欄に、狭い画面では下から出る面に中身を出す。
  void pickNext(NextRow row, NextView view) =>
      openPane(row.id, wide: view.wide);

  /// [id]（行の名前か、[paneDetail]の名前）の中身を、右の欄（狭い画面では、下から出る面）に出す。
  void openPane(String id, {required bool wide}) {
    if (wide) {
      refresh(() {
        nextPicked = id;
        nextPaneOpen = null;
      });
    } else {
      unawaited(openNextSheet(id));
    }
  }

  /// 開いているもののうち、行ではないもの。行を開いている・何も開いていないときはnull。[close]は、「閉じる」に止まるためのフォーカス。
  PaneDetail? paneDetail({FocusNode? close}) {
    final project = openProject, id = nextPicked;
    if (project == null || id == null) return null;
    return id == aboutId(project)
        ? aboutProject(project, close: close)
        : decisionDetail(project, id, close: close);
  }

  /// 右の欄（下から出る面）を閉じる。右の欄に止まっていたときは、開いていた行の文へ戻る。
  void closeNextPane() {
    final close = closeNextSheet;
    if (close != null) close();
    if (nextPicked case final id?
        when nextSide.currentState?.hasFocus ?? false) {
      focusNext(id);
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

  /// 選んでいる行。[list]を渡すと、その並び（絞り込みに合うもの）だけから探し、渡さなければ、置き場をぜんぶ探す。
  /// 足したばかりの行を開いたまま反映されると、行の名前が変わるので、載った項目の行に選び直す。
  NextRow? nextPickedRow([NextList? list]) {
    final id = nextPicked, of = openProject;
    if (id == null) return null;
    final now = DateTime.now(),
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
    return record == null ? null : _source(record, item: item);
  }

  NextSource? _source(HubRecord record, {String item = ''}) {
    if (record.kind == 'action') return null;
    final own = record.origin == 'user-note',
        latest = repo.correctionChainOf(record.id)?.last ?? record,
        text = own ? sourceExcerpt(latest.body, item, size: 72) : '',
        at = record.at ?? record.receivedAt;
    return (
      text: text.isEmpty ? record.title : text,
      own: own,
      when: at == null ? '' : nextWritten(hubToday(at), hubToday()),
      recordId: record.id,
    );
  }

  /// もとのメモの1件。押すと記録を開く。AIの作業の記録は、自分の文と読み違えないよう、頭にそう書く。
  /// [name]は、自分のメモの読み上げでの呼び方。[above]は、すぐ上に出している文（題など）で、メモの文がそれと同じなら、
  /// 文は繰り返さず、[name]と日付だけにする。[edited]は、AIが読んだ後にメモを書き直したとき（文は、いまのメモのもの）。
  Widget sourceView(
    NextSource source, {
    Key? key,
    String name = 'もとのメモ',
    List<String> above = const [],
    bool edited = false,
  }) {
    final look = HubLook.of(context),
        size = look.touch ? 16.0 : 15.0,
        when = [
          if (source.when.isNotEmpty) source.when,
          if (edited) '編集済み',
        ].join('・');
    String bare(String text) =>
        text.replaceAll(RegExp(r'\s+|[。．.]+$', multiLine: true), '');
    final same = above.any((text) => bare(text) == bare(source.text));
    return HubTap(
      key: key,
      radius: 6,
      label: '${source.own ? name : 'AIの作業の記録'}: ${source.text}、$when',
      onTap: () => leaveNext(() => open(source.recordId)),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: look.touch ? 48 : 28),
        child: Text.rich(
          TextSpan(
            children: [
              if (!source.own || same)
                TextSpan(
                  text: source.own ? name : 'AIの作業の記録',
                  style: look.noteStyle.copyWith(height: 1.9),
                ),
              if (!source.own && !same) const TextSpan(text: '\u3000'),
              if (!same)
                TextSpan(
                  text: source.text,
                  style: source.own
                      ? look.ownStyle(size).copyWith(height: 1.9)
                      : look.bodyStyle.copyWith(color: look.sub),
                ),
              if (when.isNotEmpty)
                TextSpan(text: '\u3000$when', style: look.numberStyle),
            ],
          ),
        ),
      ),
    );
  }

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
    final detail = paneDetail(close: nextCloseFocus),
        id = detail?.id ?? row?.id;
    // 添えものには行を並べることがある。行は左右へ少しはみ出させるので、その分だけ余白を減らす。
    final over = id == null || detail != null
            ? HubRow.overhang(HubLook.of(context))
            : 0.0,
        side = (roomy ? 24.0 : 20.0) - over;
    // 出していた行が一覧から消えると、同じところに候補の丸などが並ぶ。「完了」などを狙った1回で、別のものを押さないようにする。
    if (id == null && nextPaneFilled) holdNext();
    nextPaneFilled = id != null;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: id == null ? idleLabel : detail?.label ?? '選んだ行の中身と操作',
      child: FocusColumn(
        key: nextSide,
        // 左の端からは、開いている行の文へ戻る。
        toLeft: () =>
            id == null ? nextMiddle.currentState?.enter() : focusNext(id),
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
            child: detail != null
                ? nextStack(detail.parts)
                : row == null
                ? idle()
                : nextStack([
                    ...nextDetail(row, today, close: nextCloseFocus),
                    ?nextOperations(row),
                    ?nextShownChoices(row, today),
                    ...nextFooter(row),
                  ]),
          ),
        ),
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

  /// 題・種類・もとのメモと、反映待ちの依頼・注意・付いている値。[close]は、「閉じる」に止まるためのフォーカス。
  List<Widget> nextDetail(NextRow row, String today, {FocusNode? close}) {
    final look = HubLook.of(context),
        item = row.item,
        project = row.project,
        sources = rowSources(row),
        near = sources.isEmpty ? _near(row) : const <NextSource>[],
        facts = nextFacts(row, today);
    final title = look.sectionStyle();
    return [
      Column(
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
                                      repo
                                          .records[project?.nowRecordId]
                                          ?.path ??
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
                                () =>
                                    widget.onNavigate('project:${project.id}'),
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
      ),
      ?_waiting(row),
      if (row.candidate) _candidateActions(row),
      if (row.reading && project != null) ?readingActions(project, row),
      ..._attention(row),
      if (facts.isNotEmpty) nextFactList(facts),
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
        ?_source(m.root),
    ];
  }

  // ---- 反映待ち ----

  /// 反映を待っている依頼の1行。この端末から送ったものは、ここから取り消せる。[undone]は、取り消せたときに行うこと
  /// （案内に出す文を返す）。
  Widget waitingLine(
    String text, {
    Key? key,
    String? requestId,
    String? Function()? undone,
  }) {
    final look = HubLook.of(context),
        status = requestId == null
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
            semanticLabel: '取り消す（$text）',
            onPressed: busy
                ? null
                : () => withdrawOne(context, c, status, undone: undone),
          ),
      ],
    );
  }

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
        if (notes > 0) waitingLine('この件のメモ$notes件は、まだ反映されていません。'),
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
            : full
            ? '今日の3つは、もう埋まっています'
            : '今日やる（今日の3つに入れる）',
        selected: picked,
        onPressed: !free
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
        selected: nextPaneOpen == 'more',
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
    refresh(() => nextPaneOpen = nextPaneOpen == name ? null : name);
    if (nextPaneOpen != 'more') return;
    await c.loadItemOps();
    if (mounted) refresh(() {});
  }

  /// 開いている操作の中身を、見えるところまで送って出す。
  Widget? nextShownChoices(NextRow row, String today) =>
      switch (_openedChoices(row, today)) {
        final opened? => KeepInView(
          key: ValueKey('choices:${row.id}:$nextPaneOpen'),
          child: opened,
        ),
        null => null,
      };

  /// 開いている操作の中身（「期日」か「ほか」）。
  Widget? _openedChoices(NextRow row, String today) {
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
            child: Text('繰り返すものの期日と間隔は、日を選ぶ画面で変えます。', style: look.noteStyle),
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
    final look = HubLook.of(context),
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        tag = nextTag(row)!,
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
                    row.question ? '決まったことにする' : '完了にする',
                    () => _leaving(
                      row,
                      () => row.project == null
                          ? reportUnassigned(item, 'resolve')
                          : reportItem(row.project!, item),
                    ),
                  ),
              ]
              case final words when words.isNotEmpty)
            group(g.label, words),
      ],
    );
  }

  /// 右の欄の終わりに置く、メモと詳しい画面への入口。
  List<Widget> nextFooter(NextRow row) {
    final item = row.item, look = HubLook.of(context);
    final edit = row.candidate && row.source != null
        ? HubLink(
            '直してやることにする',
            key: const Key('pane-take-edit'),
            onPressed: busy || c.composing
                ? null
                : () => takeCandidate(row, edit: true),
          )
        : null;
    if (item == null) {
      return [
        if (edit != null)
          Align(alignment: AlignmentDirectional.centerStart, child: edit),
      ];
    }
    return [
      Wrap(
        spacing: 20,
        runSpacing: 4,
        children: [
          ?edit,
          if (row.candidate && !nextLeaving(row))
            HubLink(
              nextPaneOpen == 'more' ? 'ほかの操作を閉じる' : 'ほかの操作',
              key: Key(
                '${row.unassigned ? 'unassigned' : 'item'}-more-${nextTag(row)}',
              ),
              onPressed: () => _toggleChoices('more'),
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
            onPressed: () => leaveNext(() => openItemDetail(row.scope, item)),
          ),
          // 片付いたものと、片付ける依頼を送ったものには、上の4つの操作が出ない。
          if (c.today.picked(item.key) && nextOperations(row) == null)
            HubLink(
              '今日の3つから外す',
              key: const Key('pane-today-remove'),
              color: look.sub,
              onPressed: () =>
                  leaveNext(() => setToday(row.scope, item.key, false)),
            ),
        ],
      ),
    ];
  }
}
