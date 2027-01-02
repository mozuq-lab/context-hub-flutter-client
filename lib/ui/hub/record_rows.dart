import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/image_files.dart' show imageAutoBytes;
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../hit_text.dart';
import '../hub_image.dart';
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/marks.dart';
import '../look/phrase_text.dart';
import '../look/pick.dart';
import '../look/row.dart' show HubRow;
import '../look/text_width.dart';
import '../work_decisions.dart';
import 'columns.dart';
import 'records_page.dart';
import 'hub_view.dart';
import 'next_candidates.dart' show doneWord;
import 'next_pane.dart';
import 'next_row.dart' show nextDate, nextOn;
import 'screen_head.dart' show monthDay;

/// 「記録」の一覧の並べ方。
class RecordListing {
  const RecordListing({
    required this.wide,
    this.tokens = const [],
    this.marked = true,
    this.project,
    this.dated = true,
    this.tab = RecordTab.all,
    this.picked,
  });

  /// 右の欄を並べて出しているか。
  final bool wide;

  /// 当たった所の前後を抜き出す語（`HubRepository.searchTokens`の形）と、そこに地の色を付けるか（どの行でも同じ語に当たると
  /// 分かっている一覧では、付けない）。
  final List<String> tokens;
  final bool marked;

  /// 絞っているプロジェクト（行には、その名前を出さない）。
  final String? project;

  /// 左に日付を出すか（1日だけを並べるときは、見出しに日付があるので出さない）。
  final bool dated;
  final RecordTab tab;

  /// 中身を出している行の名前。
  final String? picked;
}

/// 時刻（日本時間）の短い言い方（「8:14」）。
String clockTime(DateTime at) {
  final t = at.toUtc().add(const Duration(hours: 9));
  return '${t.hour}:${'${t.minute}'.padLeft(2, '0')}';
}

/// 「記録」の一覧の行。日ごとにまとめ、左に日付を、右に文と、種類・プロジェクト・時刻の小さな1行を並べる。
extension HubRecordRows on HubViewState {
  /// [hits]を、[HubViewState.pageSize]件ずつの区画に分けて並べる（画面の外の区画は組み立てない）。[name]は鍵に付ける名前。
  List<Widget> recordPages(
    String name,
    List<RecordHit> hits,
    RecordListing view,
  ) {
    const size = HubViewState.pageSize;
    return [
      for (var at = 0; at < hits.length; at += size)
        Builder(
          key: ValueKey('records-$name:${at ~/ size}'),
          builder: (_) => FocusBlock(
            child: _days(
              hits.sublist(at, math.min(at + size, hits.length)),
              view,
              after: at == 0 ? null : hits[at - 1],
            ),
          ),
        ),
    ];
  }

  /// 日ごとのまとまり。[after]は、すぐ上に並んでいる1件（同じ日が続くときは、日付をくり返さない）。
  Widget _days(List<RecordHit> hits, RecordListing view, {RecordHit? after}) {
    final days = <(String?, List<RecordHit>)>[];
    for (final hit in hits) {
      final day = hit.entry.day;
      if (days.isEmpty || days.last.$1 != day) days.add((day, []));
      days.last.$2.add(hit);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, (day, list)) in days.indexed) ...[
          if (view.dated && (i > 0 || after != null && after.entry.day != day))
            const SizedBox(height: 14),
          _day(
            day,
            list,
            view,
            named: i > 0 || after == null || after.entry.day != day,
          ),
        ],
      ],
    );
  }

  Widget _day(
    String? day,
    List<RecordHit> hits,
    RecordListing view, {
    required bool named,
  }) {
    final look = HubLook.of(context),
        lines = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [for (final hit in hits) recordLine(hit, view)],
        );
    if (!view.dated) return lines;
    final style = _dayStyle(look),
        far = day != null && _otherYear(day),
        // 日付の列は、どの日でも同じ幅にそろえる（いちばん長い「12/29」が入る幅。文字を大きくしていれば、その分広げる）。
        width = math.max(
          look.touch ? 46.0 : 58.0,
          math.max(
            textWidth(context, '12/29', style),
            far ? textWidth(context, '2025年', look.numberStyle) : 0.0,
          ),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(width: HubRow.overhang(look)),
        SizedBox(width: width, child: named ? _dayMark(day, look) : null),
        SizedBox(width: look.touch ? 8 : 14),
        Expanded(child: lines),
      ],
    );
  }

  TextStyle _dayStyle(HubLook look) => look.rowStyle.copyWith(
    fontWeight: FontWeight.w600,
    height: 1.4,
    fontFeatures: hubTabular,
  );

  bool _otherYear(String day) =>
      day.substring(0, 4) != hubToday().substring(0, 4);

  /// 日付。下に小さく「今日」「昨日」か曜日（違う年なら、その年）を添える。
  Widget _dayMark(String? day, HubLook look) {
    final today = hubToday(),
        big = day == null
            ? '不明'
            : '${int.parse(day.substring(5, 7))}/${int.parse(day.substring(8))}',
        small = day == null
            ? '日付'
            : day == today
            ? '今日'
            : day == addScheduleDays(today, -1)
            ? '昨日'
            : _otherYear(day)
            ? '${day.substring(0, 4)}年'
            : '${RepeatRule.weekdayNames[scheduleWeekday(day) - 1]}曜',
        align = look.touch ? TextAlign.start : TextAlign.end;
    return Semantics(
      header: true,
      label: day == null
          ? '日付の分からないもの'
          : _otherYear(day)
          ? '$small${monthDay(day)}'
          : '${monthDay(day)} $small',
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(big, maxLines: 1, textAlign: align, style: _dayStyle(look)),
            Text(
              small,
              textAlign: align,
              style: look.numberStyle.copyWith(height: 1.4),
            ),
          ],
        ),
      ),
    );
  }

  /// 一覧の1件。押すと、右の欄（狭い画面では下から出る面）に中身を出す。
  Widget recordLine(RecordHit hit, RecordListing view) {
    final e = hit.entry,
        look = HubLook.of(context),
        touch = look.touch,
        marks = view.marked ? view.tokens : const <String>[],
        text = _shownText(hit, view),
        style = e.own
            ? look.ownStyle(look.large)
            : (touch ? look.bodyStyle : look.rowStyle).copyWith(height: 1.75),
        small = look.noteStyle.copyWith(height: 1.7, fontFeatures: hubTabular),
        facts = _facts(hit, view),
        under = _under(hit, view, text);
    // 1行目の高さ。印の中心を、1行目の中心にそろえる。
    final line =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    final mark = switch (e.kind) {
      RecordKind.done || RecordKind.round => const RingMark(RingState.sent),
      RecordKind.decided => const DiamondMark(DiamondState.sent),
      _ => null,
    };
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        marks.isEmpty
            ? PhraseText(
                text,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: style,
              )
            : _marked(text, marks, style, maxLines: 3),
        for (final t in under)
          marks.isEmpty
              ? Text(
                  t,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                )
              : _marked(t, marks, small, maxLines: 2),
        if (facts.isNotEmpty)
          Text.rich(
            TextSpan(
              children: [
                for (final (i, (fact, late)) in facts.indexed) ...[
                  if (i > 0) const TextSpan(text: '・'),
                  TextSpan(
                    text: fact,
                    style: late ? TextStyle(color: look.shu) : null,
                  ),
                ],
              ],
            ),
            style: small,
          ),
      ],
    );
    final file = e.memo?.root.attachment,
        image = file == null || file.bytes > imageAutoBytes
            ? null
            : HubImageSource.file(c, file);
    return HubPick(
      key: ValueKey('record-row-${e.memo == null ? e.id : e.memo!.shown.id}'),
      focusNode: nextLine(e.id),
      selected: view.picked == e.id,
      label: [text, ...under, for (final (fact, _) in facts) fact].join('、'),
      // 週次レビューをした印は、中身がないので開かない。
      onTap: e.kind == RecordKind.review
          ? null
          : () => openEntry(e, wide: view.wide),
      padding: EdgeInsets.fromLTRB(
        view.dated ? (touch ? 10 : 12) : HubRow.overhang(look),
        touch ? 9 : 8,
        touch ? 14 : 12,
        touch ? 8 : 7,
      ),
      end: image == null
          ? null
          : Padding(
              padding: EdgeInsets.fromLTRB(0, touch ? 11 : 10, 12, 10),
              child: HubImage.thumbnail(controller: c, source: image),
            ),
      child: mark == null
          ? body
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: line,
                  child: Center(child: mark),
                ),
                const SizedBox(width: 10),
                Expanded(child: body),
              ],
            ),
    );
  }

  /// 片付けたこと・決めたことの1行。ほかの行と同じ並べ方で、右に片付けた日を出す。押すと中身を出す。
  Widget closedRow(RecordEntry e, ColumnFrame frame, {required Key key}) {
    final look = HubLook.of(context),
        decided = e.kind == RecordKind.decided,
        scope = e.places.firstOrNull,
        place = scope == null || scope == unassignedScope
            ? 'プロジェクト未定'
            : repo.dayPlaceTitle(scope),
        when = nextDate(e.day!, hubToday(), weekday: false);
    return HubRow(
      key: key,
      mark: SizedBox.fromSize(
        size: look.ringBox,
        child: Center(
          child: decided
              ? const DiamondMark(DiamondState.sent)
              : const RingMark(RingState.sent),
        ),
      ),
      text: e.text,
      lines: 2,
      note: e.question,
      project: place,
      when: when,
      shape: frame.shape,
      selected: frame.wide && nextPicked == e.id,
      focusNode: nextLine(e.id),
      semanticLabel: [e.text, ?e.question, place, when].join('、'),
      onTap: () => openEntry(e, wide: frame.wide),
    );
  }

  /// [e]の中身を、右の欄（狭い画面では下から出る面）に出す。メモと作業の記録は「最近開いたもの」に残す。
  void openEntry(RecordEntry e, {required bool wide}) {
    if (e.event case final event?) {
      final index = book.workIndex;
      if (index != null && book.find(e.id) == e) {
        workEventTap(context, c, index, event)?.call();
      }
      return;
    }
    final record = e.memo?.root ?? e.record;
    if (record != null && !record.pending) {
      c.rememberRecent('record', record.id, record.title);
    }
    openPane(e.id, wide: wide);
  }

  /// 語に当たった所に、地の色を付けた文。
  Widget _marked(
    String text,
    List<String> tokens,
    TextStyle style, {
    required int maxLines,
  }) => Text.rich(
    TextSpan(
      children: highlightSpans(
        text,
        tokens,
        HubLook.of(context).hit,
        bold: false,
      ),
    ),
    maxLines: maxLines,
    overflow: TextOverflow.ellipsis,
    style: style,
  );

  /// 一覧に出す文。語で探したときは、当たった所の前後を出す。
  String _shownText(RecordHit hit, RecordListing view) {
    final e = hit.entry, older = hit.older;
    final text = older != null
        ? recordWords(older.body, work: e.kind == RecordKind.work)
        : e.text;
    if (text.isEmpty) {
      return e.kind == RecordKind.close ? 'この日を締めた' : '（文がありません）';
    }
    return view.tokens.isEmpty
        ? clip(text, 200)
        : recordSnippet(text, view.tokens);
  }

  /// 文のすぐ下に、小さく添える文。決めたことの問い・当たった理由・AIが書いた要約・ほかに語が当たった所。
  List<String> _under(RecordHit hit, RecordListing view, String shown) {
    final e = hit.entry, tokens = view.tokens, decision = e.done?.decision;
    final idea = e.idea,
        summary =
            hit.summary ??
            // アイデアだけを並べているときは、長いメモの何がアイデアなのかを、AIの要約で添える（編集する前のメモから作ったものは、いまの文と
            // 食い違うので出さない）。
            (e.memo != null &&
                    idea != null &&
                    !idea.beforeEdit &&
                    (view.tab == RecordTab.idea ||
                        view.tab == RecordTab.shelved)
                ? ideaSummary(idea, e.memo!.shown.body)
                : null),
            // 出している文が本文の一部だけのとき（AIの作業の記録は「現在地」だけ、アイデアと知識は題だけ）は、語の当たった所を添える。
            record =
            hit.older ?? e.memo?.shown ?? e.record,
        place = tokens.isEmpty || record == null
            ? null
            : recordPlace(
                record.body,
                tokens,
                shown: [shown, ?summary].join('\n'),
              );
    return [
      if (e.question case final q?)
        tokens.isEmpty ? clip(q, 120) : recordSnippet(q, tokens, max: 120),
      if (decision?.reason case final r? when recordTouches(r, tokens))
        '理由: ${recordSnippet(r, tokens, max: 120)}',
      for (final other in decision?.others ?? const <String>[])
        if (recordTouches(other, tokens))
          '見送った案: ${recordSnippet(other, tokens, max: 120)}',
      if (summary != null)
        'AIの要約: ${tokens.isEmpty ? clip(summary, 120) : recordSnippet(summary, tokens, max: 120)}',
      ?place,
    ];
  }

  /// 行の下に並べる短い語（種類・プロジェクト・時刻・状態）と、朱で出すか。いま札で選んでいる種類と、絞っているプロジェクトは、見出しで
  /// 分かるので、行ではくり返さない。
  List<(String, bool)> _facts(RecordHit hit, RecordListing view) {
    final e = hit.entry,
        m = e.memo,
        today = hubToday(),
        written = e.writtenOn,
        file = m?.root.attachment;
    return [
      if (e.event case final event?) ...[
        (event.label, false),
        if (event.decision case final d? when d['conclusion'] != null)
          (decisionStateLabel(d), false),
        if (event.action == 'complete' &&
            event.item?['state'] == 'open' &&
            event.item?['repeat'] == null)
          ('再開済み', false),
      ] else if (c.workSwitching && e.kind == RecordKind.action)
        ('足したやることの原文', false)
      else if (c.workSwitching && e.kind == RecordKind.question)
        ('足した問いの原文', false)
      else if (recordKindName(e) case final kind? when kind != view.tab.label)
        (kind, false),
      if (e.reference && view.tab != RecordTab.reference) ('資料', false),
      for (final id in e.places)
        if (id != view.project && repo.projects[id] != null)
          (repo.projects[id]!.title, false),
      if ((e.done != null || e.event != null) && e.places.isEmpty)
        ('プロジェクト未定', false),
      if (e.timed &&
          e.kind != RecordKind.idea &&
          e.kind != RecordKind.knowledge)
        (clockTime(e.at!), false),
      if (written != null && written != e.day)
        ('${nextOn(written, today)}書いた', false),
      if (file != null && HubImageSource.file(c, file) == null)
        (clip(file.name, 40), false),
      if (e.edited) ('編集済み', false),
      if (hit.older != null) ('編集する前の文', false),
      if (view.project case final p?
          when m != null &&
              !m.root.pending &&
              repo.projectRelation(m.root, p) == 'estimated')
        ('AIの推測で関連', false),
      if (view.tab == RecordTab.idea)
        if (ideaNote(e.idea!) case final note?) (note, false),
      if (view.tab == RecordTab.shelved)
        if (repo.closedIdeas[e.idea!.sourceId] case final closed?)
          (
            '${nextOn(closed.on, today)}${closed.action == 'start' ? '始めた' : 'しまった'}',
            false,
          ),
      if (e.pending)
        (m!.shown.kind == 'correction' ? '編集の反映待ち' : '反映待ち', false),
      if (m != null && !e.pending && repo.organizeSkipped(m.shown.sourceId))
        ('自動読み取りから除外', false)
      else if (e.unread)
        ('AIが読めていません', true),
    ];
  }

  /// アイデアに添える、束ねたアイデアと、未確認の似ているアイデアの数。どちらもなければnull。
  String? ideaNote(HubRecord idea) {
    final group = repo.ideaGroupOf(idea.sourceId),
        similar = repo.similarIdeas(idea.sourceId).length;
    final parts = [
      if (group != null)
        group.representative == idea.sourceId
            ? '束ねたアイデアの代表（${group.ideas.length}件）'
            : '束ねたアイデア（${group.ideas.length}件）',
      if (similar > 0) '似ているアイデア $similar件',
    ];
    return parts.isEmpty ? null : parts.join('・');
  }
}

/// 種類の短い言い方。自分のメモでは出さない。
String? recordKindName(RecordEntry e) => switch (e.kind) {
  RecordKind.memo => null,
  RecordKind.work => switch (e.memo!.root.metadata['tool']) {
    final String tool when tool.trim().isNotEmpty => '${agentLabel(tool)}の作業',
    _ => 'AIの作業',
  },
  RecordKind.action when e.memo!.root.metadata['done'] == true => doneWord,
  RecordKind.action => '足したやること',
  RecordKind.question => '足した問い',
  RecordKind.idea => 'アイデア',
  RecordKind.knowledge => '知識',
  RecordKind.history =>
    e.event?.label ?? (e.done?.decision == null ? '旧版の報告' : '旧版の決定（履歴）'),
  RecordKind.done => '片付けたこと',
  RecordKind.decided => '決めたこと',
  RecordKind.round => '繰り返しの回',
  RecordKind.close => '明日の自分へ',
  RecordKind.review => null,
};
