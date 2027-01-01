import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/next_list.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../look/icons.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/row.dart';
import '../memo_line.dart' show NextSource;
import '../parts.dart' show softEntryNotes;
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_candidates.dart';
import 'next_pane.dart';
import 'progress_section.dart';
import 'promise_delegation_section.dart';
import 'someday_page.dart';
import 'today_page.dart';
import 'unassigned_section.dart';

/// 「次の一手」の画面を1回描く間に使う値。
class NextView {
  const NextView({
    required this.list,
    required this.shape,
    required this.added,
    required this.wide,
    this.gutter = 0,
  });
  final NextList list;
  final HubRowShape shape;

  /// 前回見てから増えた行（プロジェクトIDごとの[SeenItem.id]）。
  final Map<String, Set<String>> added;

  /// 右の欄を並べて出しているか（狭い画面では、下から出る面に出す）。
  final bool wide;

  /// 行の地の外側に空ける、左右の余白。
  final double gutter;
  String get today => list.today;
}

/// まとめて選ぶ間の行。[on]は選んでいるか、[onTap]は押したときの操作（選べない行ではnull）。
typedef RowPick = ({bool on, VoidCallback? onTap});

/// 一覧と右の欄に出す短い日付（「12/31(木)」「1/10」）。近い日と、[weekday]を渡したときは曜日を添える。
String nextDate(String date, String today, {bool? weekday}) {
  final ahead = date.compareTo(today) >= 0,
      days = ahead ? waitingDays(today, date) : waitingDays(date, today),
      month = int.parse(date.substring(5, 7)),
      day = int.parse(date.substring(8, 10)),
      far = days >= 300 ? '${date.substring(0, 4)}/' : '';
  return '$far$month/$day${weekday ?? (ahead && days <= 6) ? '(${RepeatRule.weekdayNames[scheduleWeekday(date) - 1]})' : ''}';
}

/// 期日の短い言い方（「3日過ぎ」「今日」「明日」「12/31(木)」）。
String nextDueLabel(String due, String today) => due.compareTo(today) < 0
    ? '${waitingDays(due, today)}日過ぎ'
    : due == today
    ? '今日'
    : due == addScheduleDays(today, 1)
    ? '明日'
    : nextDate(due, today);

/// 書いた日の短い言い方（「今日」「昨日」「12/26」）。
String nextWritten(String date, String today) => date == today
    ? '今日'
    : date == addScheduleDays(today, -1)
    ? '昨日'
    : nextDate(date, today, weekday: false);

/// 書いた日・した日を、動きの前に置く言い方（「12/26に」。近い日は「今日」「昨日」だけにする）。
String nextOn(String date, String today) {
  final day = nextWritten(date, today);
  return day.contains('/') ? '$dayに' : day;
}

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

  /// 今回の分を片付ける依頼を送って、反映を待っている定例か。
  bool nextRoundSent(NextRow row) =>
      row.item != null && repo.roundRequested(row.item!.key);

  /// 送った依頼（片付ける・引き取る・今回の分）の、今の様子。Mac miniが受け取った後は取り消せないので、待っている間と分ける。
  String nextSentLabel(NextRow row) {
    final item = row.item, key = item?.key ?? row.entry?.itemKey;
    final request = key == null
        ? null
        : repo.itemRequestIdFor(key) ??
              (nextRoundSent(row) ? repo.scheduleRequestIdFor(key) : null);
    return repo.requestReceived(request) ? '受け取り済み' : '反映待ち';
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
    // 押したことがすぐ分かるように、順番を待っている間と送っている間も、送った印にする。
    if (nextSending.contains(row.id)) return RingState.sent;
    if (row.candidate) return RingState.candidate;
    final item = row.item;
    if (nextLeaving(row) || nextRoundSent(row)) return RingState.sent;
    if (item != null) {
      if (item.someday) return RingState.resting;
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

  /// 未解決の行の、ひし形の印の状態。
  DiamondState nextDiamond(NextRow row, String today) => nextReported(row)
      ? DiamondState.sent
      : nextLate(row, today)
      ? DiamondState.late
      : row.item?.action ?? row.pending != null
      ? DiamondState.own
      : DiamondState.candidate;

  /// 決めることの欄の行の印。
  Widget questionMark(NextRow row, String today) =>
      row.reading ? const AiMark() : DiamondMark(nextDiamond(row, today));

  /// 丸を押したときの操作（完了・今回を完了・やることにする）。押せない行ではnull。
  /// 保存や読み直しの間も押せて、順に送る（[HubViewState.nextInTurn]）。保存できたか確かめられていない間だけ、押せなくする。
  ({Key key, String label, VoidCallback? run})? nextTick(NextRow row) {
    final item = row.item,
        tag = nextTag(row),
        unsure = c.captureWarning != null;
    if (row.candidate) {
      final source = row.source;
      if (source == null) return null;
      return (
        key: item != null && row.unassigned
            ? Key('unassigned-take-$tag')
            : Key(
                'take-action-${digest('${source.inputId}\n${source.text}').substring(0, 12)}',
              ),
        label: 'やることにする',
        run: unsure || c.composing ? null : () => takeCandidate(row),
      );
    }
    if (item == null || tag == null || nextLeaving(row)) return null;
    if (item.repeating) {
      if (!canCompleteRound(item, unassigned: row.unassigned)) return null;
      return (
        key: Key('${row.unassigned ? 'unassigned-' : ''}round-done-$tag'),
        label: occurrenceActionLabels['done']!,
        run: unsure
            ? null
            : () => _finish(row, () => completeRound(row.scope, item, 'done')),
      );
    }
    final project = row.project;
    return (
      key: Key('${row.unassigned ? 'unassigned-' : ''}resolve-$tag'),
      label: item.section == 'open' ? '決まったことにする' : '完了にする',
      run: unsure
          ? null
          : () => _finish(
              row,
              () => project == null
                  ? reportUnassigned(item, 'resolve')
                  : reportItem(project, item),
            ),
    );
  }

  /// 自分の行を片付ける依頼を送る。同じ行を続けて押しても、1回だけ送る。
  Future<void> _finish(NextRow row, Future<void> Function() send) async {
    if (!nextSending.add(row.id)) return;
    refresh(() {});
    await nextInTurn(send, about: row.shown);
    nextSending.remove(row.id);
    if (mounted) refresh(() {});
  }

  /// 行の左の印。決めること（未解決）はひし形、AIの読み取りは藍の点で、どちらも行を押してから操作する。
  Widget nextMark(NextRow row, String today) {
    final look = HubLook.of(context);
    if (row.reading || row.question && !row.candidate) {
      return SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: questionMark(row, today)),
      );
    }
    final state = nextRing(row, today), tick = nextTick(row);
    if (tick == null) {
      return SizedBox.fromSize(
        size: look.ringBox,
        child: Center(child: RingMark(state)),
      );
    }
    final run = tick.run;
    return RingButton(
      key: tick.key,
      state: state,
      label: '${tick.label}: ${clip(row.shown, 60)}',
      onPressed: run == null
          ? null
          : () {
              if (!nextShifting) run();
            },
    );
  }

  /// 右の列に出す短い語（期日・いつから待っているか・手間や場所）。[wide]は列を広く取るとき、[due]は期日を出しているとき。
  ({String text, bool late, bool wide, bool due})? nextWhen(
    NextRow row,
    String today,
  ) {
    ({String text, bool late, bool wide, bool due}) say(
      String text, {
      bool late = false,
      bool wide = false,
      bool due = false,
    }) => (text: text, late: late, wide: wide, due: due);
    final item = row.item;
    if (nextLeaving(row) || nextRoundSent(row)) return say(nextSentLabel(row));
    if (item != null && item.someday) {
      final (:text, :late) = somedayWhen(
        somedayEntryOf(row.scope, item),
        today,
      );
      return say(text, late: late, wide: true);
    }
    if (item != null && item.delegated) {
      return say(
        '${item.delegationTo ?? 'AI'}・${nextSince(item.delegationSince!, today)}',
        wide: true,
      );
    }
    if (item != null && item.waiting && !item.promised) {
      final since = nextSince(item.waitingSince!, today);
      return say(
        item.waitingWho == null ? since : '${item.waitingWho}・$since',
        wide: true,
      );
    }
    if (item != null && blockedItem(repo, item)) return say('順番待ち');
    if (item != null &&
        scheduleBucket(item.due, item.reviewAfter, today).hidden) {
      return say('${nextDate(item.reviewAfter!, today)}に見直す', wide: true);
    }
    if (row.due case final due?) {
      return say(
        nextDueLabel(due, today),
        late: nextLate(row, today),
        due: true,
      );
    }
    // AIのまとめの文には、もとにした記録の数を添える。
    if (row.section == 'current') {
      final count = repo.sourcesOf(row.entry!.references).length;
      return count == 0 ? null : say('記録$count件');
    }
    if (item == null) return null;
    if (itemEffortLabels[item.effort] case final effort?) return say(effort);
    if (item.contexts.isNotEmpty) return say('@${item.contexts.first}');
    return null;
  }

  /// 右の列をほかの語（いつから待っているか・見直す日など）に使っている行の期日。文の下に添える（過ぎていれば朱）。
  ({String text, bool late})? nextDueNote(NextRow row, String today) {
    final due = row.due;
    if (due == null ||
        nextLeaving(row) ||
        nextRoundSent(row) ||
        (nextWhen(row, today)?.due ?? false)) {
      return null;
    }
    final firmness = dueFirmnessLabels[row.item?.firmness];
    return (
      text:
          '期日 ${nextDueLabel(due, today)}${firmness == null ? '' : '（$firmness）'}',
      late: nextLate(row, today),
    );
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
      // 頼んだ人の画面では、くり返さない。
      if (item.promised && widget.page != 'person:${item.promisePerson}')
        '${promiseFrom(item)}から頼まれた',
      if (item.steps case final steps?)
        steps.finished
            ? '手順は全部済み'
            : '手順${steps.done + 1}/${steps.items.length}',
      if (item.due != null) ...[
        if (nextDueNote(row, today) == null) ?dueFirmnessLabels[item.firmness],
        ?item.repeat?.label,
      ],
      if (item.lagging) '続いていません',
      if (item.choosing) '選択肢${item.options.length}個',
      if (questionWaiting(item)) 'AIからの質問あり',
      if (item.waiting && !nextReported(row))
        if (repo.waitReplyFor(row.scope, item) != null)
          '返事が来たかも（未確認）'
        else if (waitingCheckDue(item, today))
          '見直す日が来ました',
      if (item.hints.isNotEmpty && !nextReported(row)) '片付いたかも（AIの推測）',
      for (final w in row.entry?.warnings ?? const <String>[])
        if (!softEntryNotes.contains(w)) w,
    ];
  }

  /// 行の文が、誰のどんな文かを示す語（右の欄に出す）。AIが書いた文には、必ずAIのものと書く。
  String nextOrigin(NextRow row) {
    final item = row.item;
    if (row.section == 'current') return 'AIのまとめ（未確認）';
    if (item?.delegated ?? false) return 'AIに任せたこと';
    if (item?.action ?? row.pending != null) {
      return row.question ? '自分で足した、決めたいこと' : '自分のやること';
    }
    if (_summary(row)) return 'AIのまとめ（未確認）';
    if (item != null && item.label.startsWith('未確認')) return 'AIの推測（未確認）';
    if (row.question) return 'AIが拾った、決めたいこと';
    final record = row.memoId == null ? null : repo.inputRecord(row.memoId!),
        name = row.candidate ? '候補' : '行';
    return record == null
        ? 'AIが拾った$name'
        : record.origin == 'user-note'
        ? 'AIがメモから拾った$name'
        : 'AIの作業の記録から拾った$name';
  }

  /// 長いメモの、AIの要約をそのまま出している行か。
  bool _summary(NextRow row) =>
      row.memo != null && !row.memo!.ownWords && row.text == row.memo!.text;

  /// 「まだ決めていないこと」の行に添える、種類の語。本体が行の頭に付ける区分の語（「未確認: 」など）を、画面の言い方に直す。
  /// 欄の名前にあたる「未解決」は繰り返さない。
  String? nextKind(NextRow row) {
    if (row.item?.action ?? row.pending != null) return '自分で足した';
    final label = (row.item?.label ?? '')
        .replaceFirst(RegExp(r'[:：]\s*$'), '')
        .trim();
    return switch (label) {
      '' || '未解決' => null,
      '未確認' => 'AIの推測',
      '提案・判断待ち' => 'AIの提案',
      // 前の作業の記録の「現在地」にあって、いちばん新しい記録にはないこと。
      '過去の報告との差異（矛盾・時点差は未確認）' => '前の作業の記録にだけある',
      _ => label,
    };
  }

  /// 行の読み上げ。文に続けて、見えているものと同じ中身（種類・送った依頼・状態・プロジェクト・日付・添えた語・もとのメモ）を並べる。
  /// [notes]は文の下に添えた語、[fresh]は前に見てから増えた行か、[source]は文の下に出したもとのメモ。
  String nextSpoken(
    NextRow row,
    String today, {
    bool project = true,
    List<String> notes = const [],
    bool fresh = false,
    NextSource? source,
  }) {
    final item = row.item,
        when = nextWhen(row, today),
        round = nextRoundSent(row),
        leaving = nextLeaving(row) || round;
    return [
      row.line,
      if (row.candidate)
        'AIが拾った候補'
      else if (row.reading)
        row.section == 'current' ? 'AIのまとめ' : 'AIの読み取り'
      else if (row.question)
        'まだ決めていないこと',
      if (item != null && nextReported(row))
        '${repo.itemRequestNameFor(item) ?? '完了'}を送りました'
      else if (round)
        '今回の分を送りました',
      if (fresh) '前に見てから増えた行',
      if (!leaving) ...[
        if (item?.someday ?? false) 'いつかやる',
        if (item?.progressing ?? false) '取りかかり中',
        if (item?.waiting ?? false) '返事待ち',
        if (item?.delegated ?? false) 'AIに任せた',
      ],
      if (item != null && c.today.picked(item.key)) '今日の3つ',
      if (project) row.project?.title ?? 'プロジェクト未定',
      if (when != null) when.due ? '期日 ${when.text}' : when.text,
      ?nextDueNote(row, today)?.text,
      ...notes,
      if (nextPendingMark(row) && !leaving) '反映待ち',
      if (source != null)
        '${source.own ? 'もとのメモ' : 'AIの作業の記録'}: ${source.text}',
    ].join('、');
  }

  /// 前に見てから増えた行か（プロジェクトの画面だけで示す）。
  bool nextFresh(NextRow row, NextView view) {
    final entry = row.entry, added = view.added[row.scope];
    return entry != null &&
        added != null &&
        added.contains(SeenItem.of(row.section, entry)?.id);
  }

  /// 行の右端に、反映待ちの矢印を出すか（片付ける報告のほかに、期日などの依頼がある行・足したばかりの行）。
  bool nextPendingMark(NextRow row) =>
      row.pending != null ||
      (row.item != null &&
          (nextLeaving(row) || repo.pendingFor(row.item!).isNotEmpty));

  /// 一覧の1行。[project]なら、置き場の名前を右の列（狭い画面では文の下）に出す。[below]は、行の下に続ける部品。
  /// [above]は、すぐ上に並べた候補。同じメモの同じところから拾った候補が続くときは、メモの文を繰り返さない。
  /// [lead]は、文の下に添える語の先頭に足すもの。[closed]は、もう片付いている行（線を引き、丸を押せなくする）。
  /// [today3]は、今日の3つに並べるとき（文を大きくし、「今日」の印は付けない）。[end]は、行の右端に置くボタン。
  /// [pick]は、まとめて選ぶ間の行（丸の代わりに四角を出し、行のどこを押しても選ぶ）。
  Widget nextRow(
    NextRow row,
    NextView view, {
    bool project = true,
    Widget? below,
    NextRow? above,
    List<String> lead = const [],
    bool closed = false,
    bool today3 = false,
    Widget? end,
    RowPick? pick,
  }) {
    final today = view.today,
        item = row.item,
        when = nextWhen(row, today),
        focus = c.today,
        reported = closed || nextLeaving(row),
        picked = item != null && focus.picked(item.key) && !reported,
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
        notes = [
          ...lead,
          ?kind,
          if (row.candidate && _summary(row)) 'AIのまとめ',
          if (same) '上と同じメモから',
          if (!closed) ...nextNotes(row, today),
        ],
        fresh = nextFresh(row, view),
        // メモの文がそのまま候補になっているときは、同じ文を2回並べない（短い見出しを出しているときは、メモの文を添える）。
        memo = same || source?.text == row.line
            ? null
            : source;
    return HubRow(
      key: row.pending != null
          ? Key('pending-action-${row.pending!.requestId}')
          : Key('next-row-${nextTag(row) ?? row.id}'),
      mark: closed
          ? SizedBox.fromSize(
              size: HubLook.of(context).ringBox,
              child: Center(
                child: row.question
                    ? const DiamondMark(DiamondState.sent)
                    : const RingMark(RingState.sent),
              ),
            )
          : pick != null
          ? SizedBox.fromSize(
              size: HubLook.of(context).ringBox,
              child: pick.onTap == null
                  ? null
                  : Center(child: SquareMark(pick.on)),
            )
          : nextMark(row, today),
      text: row.line,
      lines: 4,
      focusNode: nextLine(row.id),
      onTap: pick == null ? () => pickNext(row, view) : pick.onTap,
      checked: pick?.onTap == null ? null : pick!.on,
      semanticLabel: nextSpoken(
        row,
        today,
        project: project,
        notes: notes,
        fresh: fresh,
        source: memo,
      ),
      shape: view.shape,
      project: !project ? null : row.project?.title ?? 'プロジェクト未定',
      when: closed ? null : when?.text,
      wideWhen: when?.wide ?? false,
      late: when?.late ?? false,
      due: closed ? null : nextDueNote(row, today),
      note: notes.isEmpty ? null : notes.join('・'),
      fresh: fresh,
      picked: picked && !today3,
      large: today3,
      end: end,
      // AIが書いた作業の記録の文は、自分の文と読み違えないよう、頭に書く。
      memo: memo == null
          ? null
          : memo.own
          ? memo.text
          : 'AIの作業の記録: ${memo.text}',
      memoOwn: memo?.own ?? true,
      sent: nextPendingMark(row),
      struck: reported && !row.candidate,
      selected: pick == null && view.wide && row.id == nextPicked,
      quick:
          item == null ||
              reported ||
              row.candidate ||
              row.question ||
              picked ||
              end != null
          ? null
          : (
              key: Key('today-hover-${nextTag(row)}'),
              icon: HubIcons.sun,
              label: '今日やる',
              onPressed: () {
                // 見出しの下に「今日の3つ」の行が入ってずれた所を、続けて押しても、隣の行まで選ばない。
                if (!takePress()) return;
                c.todayFull ? todayFull() : setToday(row.scope, item.key, true);
              },
            ),
      below: below,
    );
  }
}
