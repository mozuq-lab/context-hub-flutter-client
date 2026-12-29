import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../labels.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/row.dart';
import '../parts.dart' show softEntryNotes;
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_candidates.dart';
import 'next_pane.dart';
import 'progress_section.dart';
import 'promise_delegation_section.dart';
import 'today_section.dart';
import 'unassigned_section.dart';

/// 「次の一手」の画面を1回描く間に使う値。
class NextView {
  const NextView({
    required this.list,
    required this.shape,
    required this.added,
    required this.wide,
  });
  final NextList list;
  final HubRowShape shape;

  /// 前回見てから増えた行（プロジェクトIDごとの[SeenItem.id]）。
  final Map<String, Set<String>> added;

  /// 右の欄を並べて出しているか（狭い画面では、下から出る面に出す）。
  final bool wide;
  String get today => list.today;
}

/// 一覧と右の欄に出す短い日付（「12/31(木)」「1/10」）。近い日と、[weekday]を渡したときは曜日を添える。
String nextDate(String date, String today, {bool? weekday}) {
  final ahead = date.compareTo(today) >= 0,
      days = ahead ? waitingDays(today, date) : waitingDays(date, today),
      month = int.parse(date.substring(5, 7)),
      day = int.parse(date.substring(8, 10)),
      far = days >= 300 ? '${date.substring(0, 4)}/' : '';
  return '$far$month/$day${weekday ?? (ahead && days <= 6) ? '(${RepeatRule.weekdayNames[scheduleWeekday(date) - 1]})' : ''}';
}

/// 期日の短い言い方（「3日過ぎ」「今日」「12/31(木)」）。
String nextDueLabel(String due, String today) => due.compareTo(today) < 0
    ? '${waitingDays(due, today)}日過ぎ'
    : due == today
    ? '今日'
    : nextDate(due, today);

/// 待ち始めてからの日数の言い方（「3日前から」「今日から」）。
String nextSince(String since, String today) =>
    switch (waitingDays(since, today)) {
      0 => '今日から',
      final days => '$days日前から',
    };

/// 「次の一手」の画面の行。印・文・添える1行・右の列・読み上げと、丸を押したときの操作。
extension HubNextRow on HubViewState {
  /// 項目の操作と行の鍵に付ける、項目キーの頭。項目に結び付かない行ではnull。
  String? nextTag(NextRow row) => row.item?.key.substring(0, 12);

  /// 片付ける報告を送って、反映を待っている行か。
  bool nextReported(NextRow row) {
    final key = row.item?.key ?? row.entry?.itemKey;
    return key != null && repo.itemRequestIdFor(key) != null;
  }

  /// 引き取った・新しいプロジェクトへ引き継ぐなど、反映されると今の一覧から外れる行か。
  bool nextLeaving(NextRow row) {
    final item = row.item;
    return nextReported(row) ||
        (item != null &&
            row.unassigned &&
            (repo.projectCreationTaking(item) != null ||
                (!item.action && repo.takenOver(item.inputId, item.text))));
  }

  /// 期日を過ぎて、手当てが要る行か。「目安」の日を過ぎただけのものは含めない。
  bool nextLate(NextRow row, String today) {
    final due = row.due;
    return due != null &&
        due.compareTo(today) < 0 &&
        (row.item?.firmness ?? row.pending?.firmness) != 'soft';
  }

  RingState nextRing(NextRow row, String today) {
    if (row.candidate) return RingState.candidate;
    final item = row.item;
    if (nextLeaving(row) || (item != null && repo.roundRequested(item.key))) {
      return RingState.sent;
    }
    if (item != null) {
      if (item.delegated || item.waiting || blockedItem(repo, item)) {
        return RingState.waiting;
      }
      if (item.progressing) return RingState.doing;
    }
    if (nextLate(row, today)) return RingState.late;
    if (item != null &&
        (awaitingRound(item, today) ||
            scheduleBucket(item.due, item.reviewAfter, today).hidden)) {
      return RingState.resting;
    }
    return RingState.own;
  }

  /// 丸を押したときの操作（完了・今回を完了・やることに確定）。押せない行ではnull。
  ({Key key, String label, VoidCallback? run})? nextTick(NextRow row) {
    final item = row.item, tag = nextTag(row);
    if (row.candidate) {
      final source = row.source;
      if (source == null) return null;
      return (
        key: item != null && row.unassigned
            ? Key('unassigned-take-$tag')
            : Key(
                'take-action-${digest('${source.inputId}\n${source.text}').substring(0, 12)}',
              ),
        label: 'やることに確定',
        run: busy || c.composing ? null : () => takeCandidate(row),
      );
    }
    if (item == null || tag == null || nextLeaving(row)) return null;
    if (item.repeating) {
      if (!canCompleteRound(item, unassigned: row.unassigned)) return null;
      return (
        key: Key('${row.unassigned ? 'unassigned-' : ''}round-done-$tag'),
        label: occurrenceActionLabels['done']!,
        run: busy ? null : () => completeRound(row.scope, item, 'done'),
      );
    }
    final project = row.project;
    return (
      key: Key('${row.unassigned ? 'unassigned-' : ''}resolve-$tag'),
      label: item.section == 'open' ? '解決にする' : '完了にする',
      run: busy
          ? null
          : project == null
          ? () => reportUnassigned(item, 'resolve')
          : () => reportItem(project, item, 'resolve'),
    );
  }

  /// 行の左の印。決めること（未解決）はひし形で、行を押してから操作する。
  Widget nextMark(NextRow row, String today) {
    final look = HubLook.of(context);
    if (row.question && !row.candidate) {
      return SizedBox.fromSize(
        size: look.ringBox,
        child: Center(
          child: DiamondMark(
            nextReported(row)
                ? DiamondState.done
                : nextLate(row, today)
                ? DiamondState.late
                : row.item?.action ?? row.pending != null
                ? DiamondState.own
                : DiamondState.candidate,
          ),
        ),
      );
    }
    final state = nextRing(row, today), tick = nextTick(row);
    if (tick == null) {
      return SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: RingMark(state)),
      );
    }
    return RingButton(
      key: tick.key,
      state: state,
      label: '${tick.label}: ${clip(row.shown, 60)}',
      onPressed: tick.run,
    );
  }

  /// 右の列に出す短い語（期日・いつから待っているか・手間や場所）。[wide]は列を広く取るとき。
  ({String text, bool late, bool wide})? nextWhen(NextRow row, String today) {
    ({String text, bool late, bool wide}) plain(String text) =>
        (text: text, late: false, wide: false);
    final item = row.item;
    if (nextLeaving(row) || (item != null && repo.roundRequested(item.key))) {
      return plain('反映待ち');
    }
    if (item != null && item.delegated) {
      return (
        text:
            '${item.delegationTo ?? 'AI'}・${nextSince(item.delegationSince!, today)}',
        late: false,
        wide: true,
      );
    }
    if (item != null && item.waiting && !item.promised) {
      final since = nextSince(item.waitingSince!, today);
      return (
        text: item.waitingWho == null ? since : '${item.waitingWho}・$since',
        late: false,
        wide: true,
      );
    }
    if (item != null && blockedItem(repo, item)) return plain('先待ち');
    if (item != null &&
        scheduleBucket(item.due, item.reviewAfter, today).hidden) {
      return (
        text: '${nextDate(item.reviewAfter!, today)}に見直す',
        late: false,
        wide: true,
      );
    }
    if (row.due case final due?) {
      return (
        text: nextDueLabel(due, today),
        late: nextLate(row, today),
        wide: false,
      );
    }
    if (item == null) return null;
    if (itemEffortLabels[item.effort] case final effort?) return plain(effort);
    if (item.contexts.isNotEmpty) return plain('@${item.contexts.first}');
    return null;
  }

  /// 文の下に小さく添える語。短いものだけを「・」でつなぐ。
  List<String> nextNotes(NextRow row, String today) {
    final item = row.item;
    if (item == null) {
      return [
        if (row.pending case final p? when p.state != 'waiting')
          'Mac miniが受け取りました',
        for (final w in row.entry?.warnings ?? const <String>[])
          if (!softEntryNotes.contains(w)) w,
      ];
    }
    final creating = row.unassigned ? repo.projectCreationTaking(item) : null;
    return [
      if (creating != null) '新しいプロジェクト「$creating」の次の一手にします',
      if (item.progressing && progressStale(item, today, progressStaleDays))
        '${waitingDays(progressMoved(item), today)}日更新なし',
      if (item.progressing) ?item.progressNote,
      if (item.promised) '${promiseFrom(item)}から頼まれた',
      if (item.steps case final steps?)
        steps.finished
            ? '手順は全部済み'
            : '手順${steps.done + 1}/${steps.items.length}',
      if (item.due != null) ...[
        ?dueFirmnessLabels[item.firmness],
        ?item.repeat?.label,
      ],
      if (item.lagging) '続いていません',
      if (item.choosing) '選択肢${item.options.length}個',
      if (questionWaiting(item)) 'AIからの質問あり',
      if (item.hints.isNotEmpty && !nextReported(row)) '片付いたかも（AIの推測）',
      for (final w in row.entry?.warnings ?? const <String>[])
        if (!softEntryNotes.contains(w)) w,
    ];
  }

  /// 未解決の行の、区分の語（本体の行頭の「提案・判断待ち: 」など）。本人が足した問いと、区分のない行ではnull。
  String? nextKind(NextRow row) {
    if (row.item?.action ?? row.pending != null) return '自分で足した';
    final label = row.item?.label ?? '';
    return label.replaceFirst(RegExp(r'[:：]\s*$'), '').trim().nullIfEmpty;
  }

  /// 行の読み上げ。文に続けて、状態・プロジェクト・日付を並べる。
  String nextSpoken(NextRow row, String today, {bool project = true}) {
    final item = row.item, when = nextWhen(row, today);
    return [
      row.shown,
      if (row.candidate) 'AIが拾った候補',
      if (row.question && !row.candidate) '未解決',
      if (item?.progressing ?? false) '取りかかり中',
      if (item != null && item.waiting) '連絡待ち',
      if (item != null && item.delegated) 'AIに任せた',
      if (item != null && c.today.picked(item.key)) '今日の3つ',
      if (project) row.project?.title ?? 'プロジェクト未定',
      if (row.due != null && when != null && !nextLeaving(row))
        '期日 ${when.text}'
      else
        ?when?.text,
      ...nextNotes(row, today),
      if (nextPendingMark(row)) '反映待ち',
    ].join('、');
  }

  /// 行の右端に、反映待ちの矢印を出すか（片付ける報告のほかに、期日などの依頼がある行・足したばかりの行）。
  bool nextPendingMark(NextRow row) =>
      row.pending != null ||
      (row.item != null &&
          (nextLeaving(row) || repo.pendingFor(row.item!).isNotEmpty));

  /// 一覧の1行。[project]なら、置き場の名前を右の列（狭い画面では文の下）に出す。[below]は、行の下に続ける部品。
  /// [above]は、すぐ上に並べた候補。同じメモの同じところから拾った候補が続くときは、メモの文を繰り返さない。
  Widget nextRow(
    NextRow row,
    NextView view, {
    bool project = true,
    Widget? below,
    NextRow? above,
  }) {
    final today = view.today,
        item = row.item,
        when = nextWhen(row, today),
        focus = c.today,
        reported = nextLeaving(row),
        picked = item != null && focus.picked(item.key),
        source = row.candidate ? nextSource(row.memoId, item: row.text) : null,
        same =
            source != null &&
            above != null &&
            above.memoId == row.memoId &&
            nextSource(above.memoId, item: above.text) == source,
        kind =
            !row.candidate &&
                row.section == 'open' &&
                view.list.section == 'open'
            ? nextKind(row)
            : null,
        notes = [?kind, if (same) '上と同じメモから', ...nextNotes(row, today)];
    return HubRow(
      key: row.pending != null
          ? Key('pending-action-${row.pending!.requestId}')
          : Key('next-row-${nextTag(row) ?? row.id}'),
      mark: nextMark(row, today),
      text: row.shown,
      lines: 4,
      onTap: () => pickNext(row, view),
      semanticLabel: nextSpoken(row, today, project: project),
      shape: view.shape,
      project: !project ? null : row.project?.title ?? 'プロジェクト未定',
      when: when?.text,
      wideWhen: when?.wide ?? false,
      late: when?.late ?? false,
      note: notes.isEmpty ? null : notes.join('・'),
      fresh:
          row.entry != null &&
          (view.added[row.scope]?.contains(
                SeenItem.of(row.section, row.entry!)?.id,
              ) ??
              false),
      picked: picked && !reported,
      // メモの文がそのまま候補になっているときは、同じ文を2回並べない。
      memo: same || source?.text == row.shown ? null : source?.text,
      memoOwn: source?.own ?? true,
      sent: nextPendingMark(row),
      struck: reported && !row.candidate,
      selected: view.wide && row.id == nextPicked,
      quick: item == null || reported || row.candidate || row.question || picked
          ? null
          : (
              key: Key('today-hover-${nextTag(row)}'),
              label: '今日やる',
              onPressed: focus.full
                  ? null
                  : () => setToday(row.scope, item.key, true),
            ),
      below: below,
    );
  }
}
