import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/repository.dart';
import '../dialogs/project_current_dialog.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/selectable_phrase.dart';
import '../send_written.dart';
import '../undo.dart';
import '../waiting_line.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_pane.dart';
import 'next_row.dart';

/// プロジェクトの画面の「現在地」。
///
/// 自分で書いた文（反映待ちの文も）があればそれを、なければAIのまとめを出す。自分の文があるときのAIのまとめと、AIがメモから
/// 読み取った様子は、「AIの読み取り」に畳む。AIの文は1つずつ行として並べ、押すと、右の欄（下から出る面）にもとの記録を出す。
extension HubProjectCurrent on HubViewState {
  /// 「AIの読み取り」の欄の名前。
  static const readingsPart = 'project-readings';

  /// 本体が、まだまとめるもののない欄に書く文（「不明（根拠となる入力がありません）」など）か。
  static bool _unknown(NowEntry entry) =>
      entry.references.isEmpty && entry.text.startsWith('不明（');

  /// 「現在地」に並ぶ、AIのまとめの文。
  List<NextRow> currentRows(HubProject project) => [
    for (final (i, entry) in project.sections['current']!.indexed)
      if (!entry.own && !_unknown(entry))
        NextRow(
          id: '${project.id}:entry:${digest('current\n${entry.raw}').substring(0, 16)}',
          scope: project.id,
          section: 'current',
          text: entry.text,
          project: project,
          entry: entry,
          reading: true,
          order: i,
        ),
  ];

  /// AIがメモからまとめた現在地の下書きの文。現在地の依頼が反映待ちの間は出さない（書いても下げても、本体が下書きを片付ける）。
  List<NextRow> draftRows(HubProject project) {
    final draft = project.currentDraft;
    if (draft == null || repo.pendingCurrentOf(project.id) != null) {
      return const [];
    }
    return [
      for (final (i, line) in draft.lines.indexed)
        NextRow(
          id: '${project.id}:draft:${digest('$i\n${line.text}').substring(0, 16)}',
          scope: project.id,
          section: 'current',
          text: line.text,
          project: project,
          entry: NowEntry(line.text, raw: line.text)
            ..references.addAll([
              for (final id in line.inputIds) ?repo.inputRecord(id)?.id,
            ]),
          reading: true,
          order: i,
        ),
    ];
  }

  /// 「現在地」の欄。[readings]は、「まだ決めていないこと」の欄に載っていても、決めることではない、AIの読み取り。
  Widget currentPart(
    HubProject project,
    NextView view,
    List<NextRow> readings,
  ) {
    final look = HubLook.of(context),
        own = project.ownCurrent,
        current = projectCurrentDisplay(c, project),
        mine = current.lines.isNotEmpty,
        older = currentRows(project),
        draft = draftRows(project),
        // メモからの下書きは、作業の記録のまとめより新しいときだけ、本体が載せる。
        rows = draft.isNotEmpty
            ? draft
            : older,
        folded = [if (mine || draft.isNotEmpty) ...older, ...readings],
        evidence = project.lastEvidenceAt,
        writes = repo.intakeFeatures.projectCurrent && !project.merged;
    final edit = !writes
        ? null
        : HubLink(
            mine || rows.isNotEmpty ? '書き直す' : '＋ 現在地を書く',
            key: const Key('project-current-edit'),
            semanticLabel: mine
                ? '書き直す（自分で書いた現在地）'
                : rows.isNotEmpty
                ? '書き直す（自分の言葉で、現在地を書く）'
                : null,
            onPressed: busy || c.composing || current.waiting != null
                ? null
                : () => editProjectCurrent(context, c, project),
          );
    return screenPart('project-current', [
      nextInset(
        HubSection(
          '現在地',
          key: const Key('project-current'),
          note: current.sent
              ? '自分で書いた・反映待ち'
              : mine
              ? [
                  '自分で書いた',
                  if (own != null) nextWritten(own.writtenOn, view.today),
                ].join('・')
              : rows.isEmpty
              ? null
              : draft.isNotEmpty
              ? 'AIのまとめ・${nextWritten(hubToday(project.currentDraft!.createdAt), view.today)}までのメモから'
              : [
                  'AIのまとめ',
                  if (evidence != null)
                    '${nextWritten(hubToday(evidence), view.today)}の記録まで',
                ].join('・'),
          trailing: mine || rows.isNotEmpty ? edit : null,
        ),
      ),
      if (mine)
        nextInset(
          Padding(
            key: Key(current.sent ? 'own-current-pending' : 'own-current'),
            padding: const EdgeInsets.only(top: 4),
            child: SelectablePhrase(
              current.lines.join('\n'),
              style: look.ownStyle(look.touch ? 19 : 20).copyWith(height: 1.6),
            ),
          ),
        ),
      if (current.waiting case final waiting?)
        nextInset(
          Padding(padding: const EdgeInsets.only(top: 4), child: waiting),
        ),
      if (mine && draft.isNotEmpty) ...[
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: PhraseText(
              'この後のメモから、AIがまとめた案です（未確認）。',
              key: const Key('current-draft-note'),
              style: look.noteStyle,
            ),
          ),
        ),
        for (final row in draft) nextRow(row, view, project: false),
      ] else if (staleCurrentRecords(repo, project) case final count?)
        nextInset(
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'この後にメモが$count件あります。今の現在地に書き直しますか。',
              key: const Key('own-current-stale'),
              style: look.noteStyle,
            ),
          ),
        ),
      if (!mine)
        for (final row in rows) nextRow(row, view, project: false),
      if (draft.isNotEmpty && writes)
        nextInset(_draftAnswers(project, own: own)),
      if (!mine && rows.isEmpty) ...[
        if (edit == null || project.generatedAt == null)
          nextInset(
            Text(
              project.generatedAt == null ? 'まだAIが読み取っていません。' : 'いまは、ありません。',
              style: look.bodyStyle.copyWith(color: look.sub),
            ),
          ),
        if (edit != null)
          nextInset(
            Align(alignment: AlignmentDirectional.centerStart, child: edit),
          ),
      ],
      if (folded.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: HubFold(
            'AIの読み取り',
            tapKey: const Key(readingsPart),
            note: '${folded.length}件',
            open: nextOpened.contains(readingsPart),
            onChanged: (open) => refresh(() {
              open
                  ? nextOpened.add(readingsPart)
                  : nextOpened.remove(readingsPart);
              if (!open && folded.any((r) => r.id == nextPicked)) {
                nextPicked = null;
              }
            }),
            children: [
              foldNote('AIがメモとAIの作業の記録から読み取った、いまの様子です。まだ確かめていません。'),
              for (final row in folded) nextRow(row, view, project: false),
            ],
          ),
        ),
    ]);
  }

  /// AIがまとめた案への答え。自分の現在地にする（直してから載せる）か、案を使わない。
  Widget _draftAnswers(HubProject project, {required ProjectCurrent? own}) {
    final blocked = busy || c.composing, draft = project.currentDraft!;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        key: const Key('current-draft-answers'),
        spacing: 18,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton(
            key: const Key('current-draft-use'),
            onPressed: blocked
                ? null
                : () => editProjectCurrent(
                    context,
                    c,
                    project,
                    instead: draft.texts,
                  ),
            child: Text(own == null ? '自分の現在地にする' : 'この案で書き直す'),
          ),
          HubLink(
            own == null ? '使わない' : '今のままでよい',
            key: const Key('current-draft-drop'),
            semanticLabel: own == null
                ? '使わない（AIのまとめを下げる）'
                : '今のままでよい（自分で書いた現在地を残し、AIの案を下げる）',
            onPressed: blocked ? null : () => _dropDraft(project, own),
          ),
        ],
      ),
    );
  }

  /// 案を下げる。自分の現在地があれば、同じ文を「今もこのとおり」として書き直す（空で送ると、自分の現在地まで下がる）。
  Future<void> _dropDraft(HubProject project, ProjectCurrent? own) async {
    // 見ていた案。読み直したら新しい案に替わっていたときは、送らずに知らせる。
    final seen = project.currentDraft?.createdAt;
    if (c.confirmComplete &&
        (!await confirmAction(
              'AIのまとめを下げる',
              'AIがメモからまとめた案を下げるよう依頼します。メモは変わりません。${own == null ? '' : '自分で書いた現在地は、今日の日付で、そのまま残ります。'}新しいメモが増えると、またまとめることがあります。',
              '下げる',
            ) ||
            !mounted)) {
      return;
    }
    await nextInTurn(
      () => sendRequest(
        context,
        c,
        () => c.requestProjectCurrent(
          project.id,
          own?.id,
          own?.lines ?? const [],
          draft: seen,
        ),
        own == null ? 'AIのまとめを下げました。' : '今の現在地を、今日の日付でそのまま残しました。',
      ),
      about: project.title,
      tells: true,
    );
  }

  /// AIの読み取りの行を開いたときの操作。自分の現在地に載せることと、（項目になっている行では）違うと伝えて外すこと。
  Widget? readingActions(HubProject project, NextRow row) {
    final item = row.item,
        own = project.ownCurrent,
        writes = repo.intakeFeatures.projectCurrent && !project.merged,
        wrong = item != null && !nextLeaving(row),
        blocked = busy || c.composing;
    if (!writes && !wrong) return null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 18,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (writes)
              OutlinedButton(
                key: const Key('pane-put-current'),
                onPressed: blocked || repo.pendingCurrentOf(project.id) != null
                    ? null
                    : () => leaveNext(
                        () => editProjectCurrent(
                          context,
                          c,
                          project,
                          add: [row.shown],
                        ),
                      ),
                child: Text(own == null ? '自分の現在地にする' : '現在地に足す'),
              ),
            if (wrong)
              HubLink(
                '違う',
                key: const Key('pane-not-so'),
                semanticLabel: '違う（AIの読み違いとして外す）',
                onPressed: blocked
                    ? null
                    : () => excludeItem(project, item, reason: 'misread'),
              ),
          ],
        ),
        if (writes) ...[
          const SizedBox(height: 8),
          Text(
            own == null
                ? '文を直してから載せられます。載せると、AIのまとめの代わりに、自分の文が「現在地」に出ます。'
                : '自分で書いた現在地の後ろに足した文を、直してから載せられます。',
            style: HubLook.of(context).noteStyle,
          ),
        ],
      ],
    );
  }
}

/// 本人が最後に送った文を優先し、項目一覧だけが未着ならNOWの本人の文を使う。
/// 現在地を下げる依頼では、反映されるまで前の文と依頼の状態を一緒に示す。
({List<String> lines, bool sent, Widget? waiting}) projectCurrentDisplay(
  HubController c,
  HubProject project,
) {
  final repo = c.repository!,
      pending = repo.pendingCurrentOf(project.id),
      own = project.ownCurrent,
      sent = pending != null && pending.lines.isNotEmpty,
      lines = sent
          ? pending.lines
          : own?.lines ??
                [
                  for (final e in project.sections['current']!)
                    if (e.own) e.text,
                ];
  if (pending == null) return (lines: lines, sent: false, waiting: null);
  final vault = c.location?.identity;
  final waiting = WaitingLine(
    [
      if (!sent) own == null ? 'AIのまとめを下げる依頼は、' : '現在地を下げる依頼は、',
      repo.requestReceived(pending.requestId)
          ? 'Mac miniが受け取りました。次の反映で、一覧に載ります。'
          : 'まだ反映されていません。',
    ].join(),
    key: const Key('project-current-requested'),
    controller: c,
    requestId: c.workSwitching && !c.workActive ? null : pending.requestId,
    // 書いた文ごと消えるので、次に開いたときに戻す。
    // 「今のままでよい」で送り直しただけの文は、書きかけにしない。
    undone: !sent
        ? null
        : listEquals(pending.lines, own?.lines)
        ? () => null
        : () => keepUndone(c, vault, projectCurrentName(project.id), (
            lines: pending.lines,
            seen: own?.id,
          )),
  );
  return (lines: lines, sent: sent, waiting: waiting);
}

/// 書き直しを促すときの、現在地を書いた後の記録の数。促さないならnull。
int? staleCurrentRecords(HubRepository repo, HubProject project) {
  final current = project.ownCurrent,
      limits = repo.intakeFeatures.projectCurrentLimits;
  if (current == null ||
      limits == null ||
      project.merged ||
      repo.pendingCurrentOf(project.id) != null) {
    return null;
  }
  final count = repo.recordsSinceCurrent(project.id, current);
  return projectCurrentStale(
        current.writtenOn,
        hubToday(),
        count,
        days: limits.staleDays,
      )
      ? count
      : null;
}
