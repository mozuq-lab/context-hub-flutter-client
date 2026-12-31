import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../answer_view.dart';
import '../look/buttons.dart';
import '../look/facts.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../record_view.dart' show RecordDetail;
import '../undo.dart';
import 'basket_page.dart';
import 'columns.dart';
import 'decisions_section.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'item_detail_page.dart';
import 'next_pane.dart';
import 'next_row.dart' show nextDate, nextWritten;
import 'record_ask.dart';
import 'record_nav.dart';
import 'records_page.dart';
import 'session.dart';

/// 反映を待っているメモの名前（[RecordEntry.id]）と、届いた記録の名前の頭。
const _sent = 'sent:', _kept = 'record:';

final _recordPane = RegExp(
  r'^(record:record-|sent:[A-Z]|done:RES-|(round|close):\d{4}-|(ask|research):[A-Z])',
);

/// [id]が、「記録」の一覧の1件（か、日付・ふりかえり・人の入口）の名前か。項目の行の名前（`<置き場>:<項目のキー>`）とは、続きの形で見分ける。
bool recordPaneName(String id) =>
    id == recordNavPane || _recordPane.hasMatch(id);

/// 「記録」で選んだ1件の中身と操作。右の欄（狭い画面では下から出る面）に出す。
extension HubRecordPane on HubViewState {
  /// [id]（[RecordEntry.id]か[RecordAsk.id]）の中身。見つからなければnull。
  PaneDetail? recordDetail(String id, {FocusNode? close}) {
    if (id == recordNavPane) {
      // 広い画面では、何も選んでいないときの右の欄が、この中身になっている。
      return closeNextSheet == null ? null : recordNavDetail(close: close);
    }
    if (book.asked(id) case final ask?) return _answerDetail(ask, close: close);
    final e = _entry(id);
    // 反映を待っていたメモは、届いたり書き直したりすると、一覧での名前が替わる。欄には開いたときの名前を付けたままにし、
    // 読んでいるところ・止まっているところ・開いた「ほか」を保つ。
    // 文脈かごには、「記録」の一覧に載らない種類の記録もある。
    final record =
        e?.memo?.root ??
        e?.record ??
        (e == null && id.startsWith(_kept)
            ? repo.records[id.substring(_kept.length)]
            : null);
    if (record != null) return _memoDetail(id, record, close: close);
    if (e == null) return null;
    if (e.done case final done?) return _doneDetail(id, done, close: close);
    if (e.round case final round?) return _roundDetail(id, round, close: close);
    return e.kind == RecordKind.close ? _closeDetail(e, close: close) : null;
  }

  /// 開いている1件（[id]は、開いたときの名前）の、いまの一覧での行の名前。
  String recordLineName(String id) => _entry(id)?.id ?? id;

  /// 一覧の1件。その日の中だけにあるもの（繰り返しの回・締め）は、日から引く。
  RecordEntry? _entry(String id) {
    if (book.find(id) case final e?) return e;
    if (id.startsWith(_sent)) {
      final now = c.currentRequest(id.substring(_sent.length));
      return book.find('$_sent$now');
    }
    final day = RegExp(r'^\w+:(\d{4}-\d{2}-\d{2})').firstMatch(id)?.group(1);
    return day == null
        ? null
        : book.onDay(day).where((e) => e.id == id).firstOrNull;
  }

  // ---- 記録 ----

  PaneDetail _memoDetail(String id, HubRecord record, {FocusNode? close}) => (
    id: id,
    label: '選んだ記録の中身と操作',
    parts: [
      RecordDetail(
        key: ValueKey('record-detail:$id'),
        controller: c,
        record: record,
        onOpen: (to) => leaveNext(() => open(to)),
        onItem: _openItem,
        onProject: (to) => leaveNext(() => widget.onNavigate('project:$to')),
        onWiden: record.pending ? null : () => leaveNext(() => open(record.id)),
        lead: basketBox(record),
        close: paneCloseButton(focus: close),
        live: closeNextSheet == null,
      ),
    ],
  );

  /// 項目の中身を、同じ欄に出す。片付けた・外した項目は一覧にないので、詳しい画面を開く。
  void _openItem(String scope, NowItemRef item) {
    final id = nextItemId(scope, item.key);
    if (item.resolved || item.excluded || nextRowById(repo, id) == null) {
      leaveNext(() => openItemDetail(scope, item));
    } else {
      openPane(id, wide: wideWindow);
    }
  }

  // ---- 片付けたこと・決めたこと ----

  /// 置き場（プロジェクトなら、その画面へのリンク）。
  Widget _place(String scope) {
    final look = HubLook.of(context),
        project = repo.projects[repo.resolveProject(scope)];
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

  PaneDetail _doneDetail(String id, DoneItem done, {FocusNode? close}) {
    final project = repo.projects[done.scope],
        // 決めたことの一覧に載っていれば、プロジェクトの画面と同じ中身（考え直す・答え合わせなど）を出す。
        listed = project == null
            ? null
            : decisionDetail(project, decisionId(done.id), close: close);
    if (listed != null) {
      return (
        id: id,
        label: listed.label,
        parts: [
          listed.parts.first,
          _place(done.scope),
          ...listed.parts.skip(1),
        ],
      );
    }
    final item = done.item,
        decision = done.decision,
        next = done.section == 'next',
        waiting = item == null ? null : repo.returningItem(item.key),
        source = item == null
            ? null
            : nextSource(item.inputId, item: item.text);
    return (
      id: id,
      label: next ? '片付けたことの中身と操作' : '決めたことの中身と操作',
      parts: [
        paneHead(
          mark: next
              ? const RingMark(RingState.sent)
              : const DiamondMark(DiamondState.sent),
          text: decision?.chosen ?? done.text,
          note:
              '${nextWritten(hubToday(done.at), hubToday())}に${next
                  ? '片付けた'
                  : decision == null
                  ? '決まった'
                  : '決めた'}',
          close: close,
          sources: [
            if (source != null)
              sourceView(source, key: const Key('source-record')),
          ],
        ),
        _place(done.scope),
        if (waiting != null)
          nextInset(
            waitingLine(
              waitingWords(back: waiting),
              requestId: repo.itemRequestIdFor(item!.key),
            ),
          ),
        if (decision != null)
          nextInset(
            HubFacts([
              for (final (label, value) in [
                ('問い', done.text),
                if (decision.reason case final reason?) ('理由', reason),
                if (decision.others.isNotEmpty)
                  ('見送った案', decision.others.join('・')),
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
        if (item != null)
          _operations([
            if (waiting == null)
              OutlinedButton(
                key: const Key('record-reopen'),
                onPressed: busy
                    ? null
                    : () => leaveNext(() => reopenItem(done.scope, item)),
                child: const Text('元に戻す'),
              ),
            HubLink(
              'これまでの動き',
              key: const Key('record-item'),
              onPressed: () =>
                  leaveNext(() => openItemDetail(done.scope, item)),
            ),
          ])
        else
          nextInset(
            Text(
              'いまの一覧にはないので、ここからは元に戻せません。',
              style: HubLook.of(context).noteStyle,
            ),
          ),
      ],
    );
  }

  Widget _operations(List<Widget> children) => nextInset(
    Wrap(
      spacing: 18,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    ),
  );

  // ---- 繰り返しの回・締め ----

  PaneDetail _roundDetail(String id, DayRoutine round, {FocusNode? close}) {
    final today = hubToday(), item = round.item;
    return (
      id: id,
      label: '繰り返しの回の中身',
      parts: [
        paneHead(
          mark: const RingMark(RingState.sent),
          text: round.text,
          // アプリに届く記録では、完了と見送りを見分けられない。
          note: '${nextWritten(hubToday(round.at), today)}に、この回を完了にしたか、見送った',
          close: close,
        ),
        _place(round.scope),
        nextInset(
          HubFacts([
            (
              key: null,
              label: '次の回',
              value: nextDate(round.due, today, weekday: true),
              note: null,
              late: false,
              onTap: null,
            ),
          ]),
        ),
        if (item != null)
          _operations([
            HubLink(
              'くわしく見る',
              key: const Key('record-item'),
              onPressed: () =>
                  leaveNext(() => openItemDetail(round.scope, item)),
            ),
          ]),
      ],
    );
  }

  PaneDetail _closeDetail(RecordEntry e, {FocusNode? close}) => (
    id: e.id,
    label: '締めたときのひとこと',
    parts: [
      paneHead(
        text: e.text.isEmpty ? 'この日を締めた' : e.text,
        own: e.text.isNotEmpty,
        note:
            '${nextWritten(e.day ?? hubToday(e.at), hubToday())}を締めたとき${e.text.isEmpty ? '' : 'の、「明日の自分へ」'}',
        close: close,
      ),
    ],
  );

  // ---- AIの答え ----

  PaneDetail _answerDetail(RecordAsk ask, {FocusNode? close}) {
    void again(RecordAsk from) => openAsking(
      from.ask != null ? Asking.ask : Asking.research,
      RecordQuery(words: from.question, project: from.project),
    );
    return (
      id: ask.id,
      label: ask.ask != null ? 'AIの答え' : '調べた結果',
      parts: [
        nextInset(
          AnswerDetail(
            key: ValueKey('answer-detail:${ask.id}'),
            controller: c,
            ask: ask,
            onOpen: (to) => leaveNext(() => open(to)),
            onAgain: () => leaveNext(() => again(ask)),
            onWiden: () => leaveNext(
              () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (page) => AnswerView(
                    controller: c,
                    id: ask.id,
                    onOpen: (to) {
                      if (repo.records[to] case final record?) {
                        openRecordFrom(page, record);
                      }
                    },
                    onAgain: (from) {
                      Navigator.pop(page);
                      again(from);
                    },
                  ),
                ),
              ),
            ),
            close: paneCloseButton(focus: close),
            live: closeNextSheet == null,
          ),
        ),
      ],
    );
  }
}
