import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/next_list.dart' show nextItemId;
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../../storage/recent_store.dart' show RecentEntry;
import '../look/buttons.dart';
import '../look/choices.dart' show hubLabelWidth;
import '../look/ends_row.dart';
import '../look/facts.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../memo_line.dart';
import '../record_view.dart' show recordEdit;
import '../undo.dart';
import 'columns.dart';
import 'decision_check_section.dart';
import 'decisions_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'item_notes_section.dart';
import 'next_pane.dart';
import 'next_row.dart';
import 'options_section.dart';
import 'project_pane.dart';
import 'today_page.dart';

/// 項目1つの中身のうち、題・付いている値・操作に続けて出すもの（選択肢・手順・この件のメモ・見る資料・待っている項目・
/// これまでの動き）と、片付いた項目の中身。右の欄（狭い画面では、下から出る面）に並べる。
/// 新しい記録は増やさず、本体が残した記録を読んで並べるだけ。
extension HubItemMore on HubViewState {
  /// 項目の中身と操作を、右の欄（狭い画面では、下から出る面）に出す。いまの一覧に並んでいない項目（片付いたもの・ほかの
  /// 置き場のものなど）も出せる。[scope]は項目の置き場（プロジェクトIDかプロジェクト未定）。
  void openItem(String scope, NowItemRef item) {
    _remember(scope, item);
    openPane(nextItemId(scope, item.key), wide: wideWindow, anywhere: true);
  }

  /// この端末の「最近開いたもの」に残す。
  void _remember(String scope, NowItemRef item) =>
      c.rememberRecent('item', RecentEntry.itemId(scope, item.key), item.text);

  /// 置き場（プロジェクトなら、その画面へのリンク）。そのプロジェクトの画面を開いているときはnull。
  Widget? placePart(String scope) {
    final look = HubLook.of(context),
        project = repo.projects[repo.resolveProject(scope)];
    if (project != null && project.id == openProject?.id) return null;
    return nextInset(
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: project == null
            ? Text(
                scope == unassignedScope ? 'プロジェクト未定' : scope,
                style: look.noteStyle,
              )
            : HubLink(
                project.title,
                key: const Key('pane-project'),
                size: look.small,
                onPressed: () =>
                    leaveNext(() => widget.onNavigate('project:${project.id}')),
              ),
      ),
    );
  }

  /// 片付いた・外した項目の中身と操作。決めたことの一覧に載っていれば、プロジェクトの画面と同じ中身（考え直すなど）にする。
  PaneDetail closedDetail(
    String id,
    String scope,
    NowItemRef item, {
    FocusNode? close,
  }) {
    final project = repo.projects[repo.resolveProject(scope)],
        listed = project == null
            ? null
            : decisionDetail(
                project,
                decisionId(item.resolutionId!),
                close: close,
              );
    if (listed != null) {
      return (
        id: id,
        label: listed.label,
        parts: [listed.parts.first, ?placePart(scope), ...listed.parts.skip(1)],
      );
    }
    final next = !repo.settledQuestion(item),
        today = hubToday(),
        at = item.resolvedAt,
        decided = repo.decisionOf(item),
        waiting = repo.returningItem(item.key),
        notes = repo.pendingNotesFor(item.key),
        source = nextSource(
          item.action ? item.fromInputId : item.inputId,
          item: item.text,
        ),
        how = item.excluded
            ? '外した'
            : next
            ? '片付けた'
            : decided == null
            ? '決まった'
            : '決めた';
    HubFact fact(String label, String value) => (
      key: null,
      label: label,
      value: value,
      note: null,
      late: false,
      onTap: null,
    );
    return (
      id: id,
      label: item.excluded
          ? '外したことの中身と操作'
          : next
          ? '片付けたことの中身と操作'
          : '決めたことの中身と操作',
      parts: [
        paneHead(
          mark: next
              ? const RingMark(RingState.sent)
              : const DiamondMark(DiamondState.sent),
          text: decided?.chosen ?? item.shown,
          note: at == null ? how : '${nextOn(hubToday(at), today)}$how',
          close: close,
          sources: [
            if (source != null)
              sourceView(source, key: const Key('source-record')),
          ],
        ),
        ?placePart(scope),
        if (waiting != null)
          nextInset(
            waitingLine(
              waitingWords(back: waiting),
              requestId: repo.itemRequestIdFor(item.key),
            ),
          ),
        if (notes > 0) nextInset(waitingLine(pendingNotesWords(notes))),
        if ([
              if (decided != null) ...[
                fact('問い', item.shown),
                if (decided.reason case final reason?) fact('理由', reason),
                if (decided.others.isNotEmpty)
                  fact('見送った案', decided.others.join('・')),
              ],
              if (item.excluded) ...[
                fact(
                  '理由',
                  exclusionReasonText(item.exclusionReason, item.exclusionLine),
                ),
                if (item.exclusionNote case final note?) fact('ひとこと', note),
              ],
            ]
            case final facts when facts.isNotEmpty)
          nextInset(HubFacts(facts)),
        ?checkPart(scope, item),
        nextInset(
          _links([
            if (waiting == null)
              OutlinedButton(
                key: const Key('record-reopen'),
                onPressed: busy
                    ? null
                    : () => leaveNext(() => reopenItem(scope, item)),
                child: const Text('元に戻す'),
              ),
            ?noteLink(scope, item),
            if (c.today.picked(item.key)) unpickLink(scope, item),
          ]),
        ),
        ?referencesPart(item),
        ...itemParts(scope, item),
      ],
    );
  }

  Widget _links(List<Widget> children) => Wrap(
    spacing: 20,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: children,
  );

  /// 保存したメモが、まだこの項目に載っていないことを示す文。
  String pendingNotesWords(int count) => 'この件のメモ$count件は、まだ反映されていません。';

  /// 項目に、操作[op]をいま出せるか（片付いた項目と、依頼が反映待ちの間は出せない）。
  bool _offers(String scope, NowItemRef item, ItemOp op) =>
      itemActionsOf(scope, item.key)?.actions.any((a) => a.op == op) ?? false;

  /// 項目に添えるもの（この件のメモ・この件が済むと動けること・これまでの動き）。左右の余白は、それぞれが持つ。
  List<Widget> itemParts(String scope, NowItemRef item) => [
    ?_notes(item),
    ?_related(scope, item),
    ?_dependents(scope, item),
    _history(scope, item),
  ];

  /// 右の欄の中の、1つの節。
  Widget panePart(
    String title,
    List<Widget> children, {
    Key? key,
    int? count,
    String? note,
  }) => FocusBlock(
    child: Column(
      key: key,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        nextInset(
          HubSection(
            title,
            size: HubLook.of(context).row,
            count: count,
            note: note,
          ),
        ),
        ...children,
      ],
    ),
  );

  // ---- 手順 ----

  /// 手順。終えたものに印を付け、いまの手順の隣に「終えた」を置く。[tag]は、行の鍵に付ける名前。
  Widget? stepsPart(String scope, NowItemRef item, String tag) {
    final steps = item.steps;
    if (steps == null) return null;
    final look = HubLook.of(context),
        movable = _offers(scope, item, ItemOp.steps);
    Widget line(int i, String text) {
      final done = i < steps.done, now = i == steps.done;
      final label = Text(
        text,
        style: look.bodyStyle.copyWith(
          color: now ? null : look.sub,
          fontWeight: now ? FontWeight.w600 : null,
        ),
      );
      return Semantics(
        container: true,
        label: done
            ? '済み'
            : now
            ? 'いまの手順'
            : null,
        child: Padding(
          padding: const EdgeInsets.only(top: 6),
          child: EndsRow(
            leadWidth: 26,
            lead: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: done
                  ? Align(
                      alignment: AlignmentDirectional.topStart,
                      heightFactor: 1,
                      child: HubIcon(HubIcons.check, size: 15, color: look.acc),
                    )
                  : Text('${i + 1}', style: look.numberStyle),
            ),
            labels: [if (now && movable) '終えた'],
            ends: [
              if (now && movable)
                HubLink(
                  '終えた',
                  key: Key('steps-next-$tag'),
                  size: look.small,
                  semanticLabel: '手順${i + 1}を終えた: $text',
                  onPressed: busy ? null : () => moveStep(scope, item, 1),
                ),
            ],
            child: label,
          ),
        ),
      );
    }

    return panePart(
      '手順',
      key: Key('steps-label-$tag'),
      note: '${steps.done}/${steps.items.length}',
      [
        nextInset(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (i, text) in steps.items.indexed) line(i, text),
              if (steps.finished)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: PhraseText(
                    '手順は全部済みました。ほかに残っていなければ、完了にしてください。',
                    style: look.noteStyle,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // ---- この件のメモ ----

  /// この件のメモ（新しい順。書いていなければnull）。
  Widget? _notes(NowItemRef item) {
    final notes = repo.notesOf(item);
    if (notes.isEmpty) return null;
    final look = HubLook.of(context),
        name = 'notes:${item.key}',
        older = (item.notes?.count ?? 0) - notes.length;
    return panePart(
      'この件のメモ',
      key: const Key('detail-notes'),
      count: item.notes?.count,
      [
        ...cutList(name, 'この件のメモ', notes, limit: 3, (n, _) {
          final record = n.record,
              source = record == null ? null : memoSource(repo, record);
          return nextInset(
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: source == null
                  ? Text('書いたメモは、まだこの端末に届いていません。', style: look.noteStyle)
                  : sourceView(
                      source,
                      key: Key('detail-note-${n.inputId}'),
                      name: 'この件のメモ',
                      edited: n.latest!.id != record!.id,
                    ),
            ),
          );
        }),
        if (older > 0 && (nextOpened.contains(name) || notes.length <= 4))
          nextInset(Text('さらに古い$older件は、「記録」で探せます。', style: look.noteStyle)),
      ],
    );
  }

  // ---- 関係ありそうなメモ ----

  /// この項目に触れていそうだと、AIが推定したメモ（新しい順）。この件のメモ・もとのメモとして出ているものと、「関係ない」と
  /// 答えたものは除く。なければnull。
  Widget? _related(String scope, NowItemRef item) {
    final project = repo.projects[scope],
        above = {
          for (final n in repo.notesOf(item)) n.inputId,
          item.inputId,
          ?item.fromInputId,
        },
        found = [
          for (final h in item.related)
            if (!above.contains(h.inputId) &&
                repo.hintDismissRequestIdFor(item.key, h.inputId) == null)
              if (repo.inputRecord(h.inputId) case final record?)
                (hint: h, record: record),
        ];
    if (found.isEmpty) return null;
    final look = HubLook.of(context);
    return panePart(
      '関係ありそうなメモ',
      key: const Key('detail-related'),
      count: found.length,
      note: 'AIの推測',
      cutList(
        'related:${item.key}',
        '関係ありそうなメモ',
        found,
        limit: 3,
        (f, _) => nextInset(
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                sourceView(
                  (
                    text: clip(
                      f.hint.quote.trim().replaceAll(RegExp(r'\s+'), ' '),
                      100,
                    ),
                    own: f.record.origin == 'user-note',
                    when: f.record.at == null
                        ? ''
                        : nextWritten(hubToday(f.record.at!), hubToday()),
                    recordId: f.record.id,
                  ),
                  key: Key('detail-related-${f.hint.inputId}'),
                  name: '関係ありそうなメモ',
                ),
                if (project != null &&
                    !project.merged &&
                    !item.resolved &&
                    repo.itemRequestIdFor(item.key) == null)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: HubLink(
                      '関係ない',
                      key: Key('unrelated-${f.hint.inputId}'),
                      size: look.small,
                      semanticLabel: '関係ない: ${clip(f.hint.quote.trim(), 40)}',
                      onPressed: busy
                          ? null
                          : () => dismissRelated(project, item, f.hint),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 「＋ この件のメモを書く」。書けない項目ではnull。
  Widget? noteLink(String scope, NowItemRef item) =>
      !itemNoteAvailable(scope, item)
      ? null
      : HubLink(
          '＋ この件のメモを書く',
          key: const Key('pane-note'),
          onPressed: c.composing || c.saving
              ? null
              : () => writeItemNote(scope, item),
        );

  /// 今日やることから外す（片付いたものと、片付ける依頼を送ったものには、4つの操作が出ない）。
  Widget unpickLink(String scope, NowItemRef item) => HubLink(
    '今日やることから外す',
    key: const Key('pane-today-remove'),
    color: HubLook.of(context).sub,
    onPressed: () => leaveNext(() => setToday(scope, item.key, false)),
  );

  /// 自分で足した項目の文を直す。直せないときはnull。
  Widget? editLink(NowItemRef item) {
    final record = item.action ? repo.itemOrigin(item) : null;
    if (record == null) return null;
    final chain = repo.correctionChainOf(record.id),
        edit = recordEdit(c, chain?.first ?? record, chain);
    return edit?.go == null
        ? null
        : HubLink(
            '文を直す',
            key: const Key('pane-edit'),
            onPressed: edit!.now ? () => edit.go!(context) : null,
          );
  }

  // ---- 見る資料 ----

  /// 取りかかるときに見る資料（自分で添えた記録とURL）。添えていなければnull。
  Widget? referencesPart(NowItemRef item) {
    if (item.references.isEmpty) return null;
    return panePart(
      '見る資料',
      key: const Key('detail-references'),
      count: item.references.length,
      [
        for (final (i, r) in item.references.indexed)
          HubLine(
            switch (r) {
              ItemReference(:final title?) => title,
              ItemReference(:final inputId?) => itemReferenceInputLabel(
                inputId,
              ),
              _ => r.url!,
            },
            key: Key('detail-reference-$i'),
            below: r.url == null
                ? null
                : '${Uri.tryParse(r.url!)?.host ?? ''}（ブラウザーで開きます）',
            ruled: i > 0,
            // URLは、外のブラウザーで開くので、面は開いたままにする。
            onPressed: () => r.url == null
                ? leaveNext(() => openItemReference(r))
                : openItemReference(r),
          ),
      ],
    );
  }

  // ---- 先に済ませること ----

  /// ほかの項目の1行（押すと、その項目の中身に替わる）。
  Widget _other(
    String scope,
    NowItemRef? item,
    String text,
    String note,
    int i,
  ) => HubLine(
    clip(item?.shown ?? text.trim(), 80),
    below: note,
    ruled: i > 0,
    onPressed: item == null ? null : () => openItem(scope, item),
  );

  /// 先に済ませることと、その様子。
  Widget afterPart(NowItemRef item) {
    final after = item.after!, states = prerequisiteStates(item);
    final look = HubLook.of(context),
        left = states.where((s) => s == PrerequisiteState.open).length;
    return panePart(
      '先に済ませること',
      key: Key('after-note-${item.key.substring(0, 12)}'),
      note: left == 0 ? null : '残り$left件',
      [
        if (left == 0)
          nextInset(
            PhraseText(
              '片付きました。取りかかれます。',
              style: look.bodyStyle.copyWith(color: look.acc),
            ),
          ),
        for (final (i, a) in after.items.indexed)
          _other(
            repo.prerequisiteScope(a),
            repo.findPrerequisite(a),
            a.text,
            '${scopeTitle(repo.prerequisiteScope(a))}・${prerequisiteStateLabels[states[i]]}',
            i,
          ),
        if (states.contains(PrerequisiteState.missing))
          nextInset(
            PhraseText(
              '見当たらない項目は待ちません。文を直したときは、選び直してください。',
              style: look.noteStyle,
            ),
          ),
      ],
    );
  }

  /// この項目を「先に済ませること」に選んでいる、残っている項目。
  Widget? _dependents(String scope, NowItemRef item) {
    if (item.resolved) return null;
    final all = repo.dependentsOf(scope, item);
    if (all.isEmpty) return null;
    return panePart(
      'この件が済むと動けること',
      key: const Key('detail-dependents'),
      count: all.length,
      [
        for (final (i, d) in all.indexed)
          _other(d.scope, d.item, d.item.text, scopeTitle(d.scope), i),
      ],
    );
  }

  // ---- 選択肢 ----

  /// まだ決めていないことに並べた選択肢と、それに決めるボタン。
  Widget? optionsPart(HubProject project, NowItemRef item) {
    if (!item.choosing) return null;
    final look = HubLook.of(context),
        today = hubToday(),
        can = _offers(project.id, item, ItemOp.options),
        // 決める前に、同じプロジェクトで前に決めたことがどうだったかを見返せるようにする。
        past = pastChecks(
          project.id,
        );
    return panePart(
      '選択肢',
      key: Key('options-label-${item.key.substring(0, 12)}'),
      note: item.optionsSince == null
          ? null
          : [
              nextSince(item.optionsSince!, today),
              if (optionsAge(item, today).undecided) '決めかねています',
            ].join('・'),
      [
        for (final (i, o) in item.options.indexed)
          nextInset(
            Container(
              key: Key('detail-option-$i'),
              decoration: i == 0
                  ? null
                  : BoxDecoration(
                      border: Border(top: BorderSide(color: look.line)),
                    ),
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: EndsRow(
                labels: [if (can) 'これにする'],
                ends: [
                  if (can)
                    HubLink(
                      'これにする',
                      key: Key('detail-option-choose-$i'),
                      size: look.small,
                      semanticLabel: 'これにする: ${o.label}',
                      onPressed: busy
                          ? null
                          : () => settleItem(project, item, chosen: o),
                    ),
                ],
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PhraseText(
                      o.label,
                      style: look.bodyStyle.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (o.pros case final pros?)
                      Text('良い点: $pros', style: look.noteStyle),
                    if (o.cons case final cons?)
                      Text('気になる点: $cons', style: look.noteStyle),
                  ],
                ),
              ),
            ),
          ),
        if (past.isNotEmpty)
          nextInset(
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('このプロジェクトの最近の答え合わせ', style: look.noteStyle),
                  for (final (key, text) in past)
                    PhraseText('・$text', key: key, style: look.noteStyle),
                ],
              ),
            ),
          ),
      ],
    );
  }

  // ---- 繰り返しの続き具合 ----

  /// 繰り返しの、最近の回の続き具合（古い回から。塗った点が完了、輪が見送り）。本体が数えたときだけ出す。
  Widget? roundsPart(NowItemRef item) {
    final rounds = item.rounds;
    if (rounds == null || !item.repeating || rounds.recent.isEmpty) return null;
    final look = HubLook.of(context),
        kept = rounds.keptOn,
        say = [
          rounds.label,
          if (rounds.lagging) '続いていない',
          if (kept != null) '${nextOn(kept, hubToday())}、そのままにした',
        ].join('・');
    return Semantics(
      key: const Key('detail-rounds'),
      container: true,
      label: '続き具合: $say',
      excludeSemantics: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: hubLabelWidth(context),
            child: Text('続き具合', style: look.noteStyle),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5, bottom: 4),
                  child: Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: [
                      for (final a in rounds.recent)
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: a == 'done' ? look.acc : null,
                            border: a == 'done'
                                ? null
                                : Border.all(color: look.ring, width: 1.5),
                          ),
                        ),
                    ],
                  ),
                ),
                Text(
                  say,
                  style: look.noteStyle.copyWith(
                    color: rounds.lagging ? look.shu : null,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---- 答え合わせ ----

  /// 決まったことにしたときに付けた、答えを待つ答え合わせ（聞く日と「答える」）。なければnull。
  Widget? checkPart(String scope, NowItemRef item) {
    final check = pendingCheck(scope, item);
    if (check == null) return null;
    final look = HubLook.of(context);
    return nextInset(
      EndsRow(
        leadWidth: hubLabelWidth(context) + 12,
        lead: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('答え合わせ', style: look.noteStyle),
        ),
        labels: [if (check.answer != null) '答える'],
        ends: [
          if (check.answer case final answer?)
            HubLink(
              '答える',
              key: const Key('item-decision-check-answer'),
              size: look.small,
              semanticLabel: '答え合わせに答える: ${item.shown}',
              onPressed: busy ? null : answer,
            ),
        ],
        child: PhraseText(
          check.text,
          key: const Key('item-decision-check'),
          style: look.bodyStyle,
        ),
      ),
    );
  }

  // ---- これまでの動き ----

  /// 印を付けた・変えた・報告した記録を、古い順に並べる（ふだんは畳む）。
  Widget _history(String scope, NowItemRef item) {
    final name = 'history:${item.key}', open = nextOpened.contains(name);
    return HubFold(
      'これまでの動き',
      tapKey: const Key('item-history'),
      open: open,
      onChanged: (open) {
        if (open) _remember(scope, item);
        refresh(() => open ? nextOpened.add(name) : nextOpened.remove(name));
      },
      children: open ? _events(scope, item) : const [],
    );
  }

  /// 記録の文の中の日付（「期日 2026-12-05」）を、画面のほかの所と同じ短い書き方にする。「」の中は本人の文なので、そのままにする。
  String _eventWords(ItemEvent e, String today) =>
      const {
        'schedule',
        'wait',
        'promise',
        'delegation',
        'progress',
        'decision-check',
      }.contains(e.kind)
      ? e.label.replaceAllMapped(
          RegExp(r'「[^」]*」|\d{4}-\d{2}-\d{2}'),
          (m) => m[0]!.startsWith('「')
              ? m[0]!
              : nextDate(m[0]!, today, weekday: false),
        )
      : e.label;

  List<Widget> _events(String scope, NowItemRef item) {
    final look = HubLook.of(context),
        today = hubToday(),
        from = item.action ? item.fromText : null,
        all = repo.itemTimeline(scope, item);
    return [
      for (final e in all)
        nextInset(
          Padding(
            key: Key('detail-event-${e.id ?? e.kind}'),
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: hubLabelWidth(context),
                  child: Text(
                    nextWritten(hubToday(e.at), today),
                    style: look.numberStyle.copyWith(height: 1.7),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PhraseText(_eventWords(e, today), style: look.bodyStyle),
                      if (e.kind == 'origin' && from != null)
                        PhraseText(
                          '「${clip(from, 80)}」を引き継いだもの',
                          key: const Key('detail-origin-from'),
                          style: look.noteStyle,
                        ),
                      if (e.former) Text('前の行に付けた記録', style: look.noteStyle),
                      if (e.answerId case final answer?)
                        ?switch (repo.answerReversal(answer)?.state) {
                          ReversalState.ready => HubLink(
                            '元に戻す',
                            key: Key('detail-undo-$answer'),
                            size: look.small,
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
                            style: look.noteStyle,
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
      if (all.isEmpty) nextInset(Text('まだ記録はありません。', style: look.noteStyle)),
      if (all.any((e) => e.former))
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: PhraseText(
              '「前の行に付けた記録」は、プロジェクトを統合する前や、やることにする前・移す前・文を直す前の行に付けたものです。',
              style: look.noteStyle,
            ),
          ),
        ),
    ];
  }
}
