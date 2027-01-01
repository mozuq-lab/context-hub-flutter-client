import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/repository.dart';
import '../look/buttons.dart';
import '../look/ends_row.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../undo.dart';
import 'candidate_drops.dart';
import 'columns.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_actions.dart';
import 'next_row.dart';
import 'project_pane.dart';

/// プロジェクトの画面の「片付けたこと」と「外したこと」。畳んでおき、1件ずつ元に戻せる。
extension HubProjectClosed on HubViewState {
  static const _resolved = 'resolved-items', _excluded = 'excluded-items';

  /// はじめに並べる件数。
  static const _shown = 10;

  /// 終わったこと1件の行。文と短い説明、右に1つの操作。[waiting]は、反映を待っている依頼があるときに、操作の代わりに出す様子。[below]は、説明の
  /// 下に続けるもの。
  Widget closedLine({
    required Key key,
    required bool first,
    required String text,
    required String note,
    required String? waiting,
    required String label,
    required Key tapKey,
    required VoidCallback? onPressed,
    Widget? below,
  }) {
    final look = HubLook.of(context);
    return Padding(
      key: key,
      padding: EdgeInsets.only(
        left: HubRow.textInset(look),
        right: HubRow.overhang(look),
      ),
      child: Container(
        decoration: first
            ? null
            : BoxDecoration(
                border: Border(top: BorderSide(color: look.line)),
              ),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: EndsRow(
          labels: [waiting ?? label],
          ends: [
            waiting != null
                ? Text(waiting, style: look.noteStyle)
                : HubLink(
                    label,
                    key: tapKey,
                    size: look.small,
                    semanticLabel: '$label: $text',
                    onPressed: onPressed,
                  ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PhraseText(text, style: look.bodyStyle),
              if (note.isNotEmpty) PhraseText(note, style: look.noteStyle),
              ?below,
            ],
          ),
        ),
      ),
    );
  }

  /// 畳んだ「片付けたこと」「外したこと」。
  List<Widget> closedParts(HubProject project) {
    final today = hubToday(),
        blocked = busy || c.captureWarning != null,
        resolved = _newest(project.resolvedItems, (i) => i.resolvedAt),
        // 「やらない」にした候補のうち、項目一覧の項目（[HubProject.excludedItems]）には載っていないもの。
        dropped = [
          for (final d in repo.droppedIn(project.id))
            if (d.way is RestoreCandidates) d,
        ];
    String on(DateTime? at) =>
        at == null ? '' : nextWritten(hubToday(at), today);
    String? words(bool? back) => back == null ? null : waitingWords(back: back);
    Widget back(
      String text,
      String note,
      String key, {
      required bool first,
      required bool? waiting,
      required VoidCallback run,
    }) => closedLine(
      key: Key('closed-${key.substring(0, 12)}'),
      first: first,
      text: text,
      note: note,
      waiting: words(waiting),
      label: '元に戻す',
      tapKey: Key('reopen-${key.substring(0, 12)}'),
      onPressed: blocked ? null : run,
    );
    // 外したものは、項目と「やらない」にした候補を、外した日の新しい順に混ぜて並べる。
    final out = _newest([
      for (final item in project.excludedItems)
        (
          at: item.resolvedAt,
          row: (bool first) => back(
            item.shown,
            [
              repo.settledQuestion(item) ? '決めること' : '次の一手',
              '${exclusionReasonText(item.exclusionReason, item.exclusionLine)}${item.exclusionNote == null ? '' : '（${item.exclusionNote}）'}',
              if (on(item.resolvedAt) case final day when day.isNotEmpty) day,
            ].join('・'),
            item.key,
            first: first,
            waiting: repo.returningItem(item.key),
            run: () => reopenItem(project.id, item),
          ),
        ),
      for (final d in dropped)
        (
          at: d.at,
          row: (bool first) => back(
            d.shown,
            [
              'やることの候補',
              'やらない',
              if (on(d.at) case final day when day.isNotEmpty) day,
            ].join('・'),
            d.key,
            first: first,
            waiting: repo.returning(d),
            run: () => bringBack(d),
          ),
        ),
    ], (e) => e.at);
    return [
      if (resolved.isNotEmpty)
        _fold(_resolved, '片付けたこと', resolved.length, [
          ...cutList(
            _resolved,
            '片付けたこと',
            resolved,
            limit: _shown,
            indent: true,
            (item, i) {
              return back(
                item.shown,
                [
                  repo.settledQuestion(item) ? '決まった' : '完了',
                  if (on(item.resolvedAt) case final day when day.isNotEmpty)
                    day,
                ].join('・'),
                item.key,
                first: i == 0,
                waiting: repo.returningItem(item.key),
                run: () => reopenItem(project.id, item),
              );
            },
          ),
        ]),
      if (out.isNotEmpty)
        _fold(_excluded, '外したこと', out.length, [
          foldNote(
            '「もうやらない」「決めなくてよい」にしたものと、AIの読み違いで外したものです。理由と一言は、次からAIがメモを読むときに渡します（「もう古い」は、同じメモを読み直すときだけ）。',
          ),
          ...cutList(
            _excluded,
            '外したこと',
            out,
            limit: _shown,
            indent: true,
            (e, i) => e.row(i == 0),
          ),
        ]),
    ];
  }

  /// 新しい順に並べる。同じ日時は、もとの並びのまま残す。
  static List<T> _newest<T>(Iterable<T> items, DateTime? Function(T) at) {
    final all = items.indexed.toList()
      ..sort((a, b) {
        final byTime = (at(b.$2) ?? DateTime(0)).compareTo(
          at(a.$2) ?? DateTime(0),
        );
        return byTime != 0 ? byTime : a.$1.compareTo(b.$1);
      });
    return [for (final (_, item) in all) item];
  }

  Widget _fold(String name, String title, int count, List<Widget> children) =>
      HubFold(
        title,
        key: ValueKey('part-$name'),
        tapKey: Key(name),
        focusNode: nextLine(name),
        note: '$count件',
        open: nextOpened.contains('$name-open'),
        onChanged: (open) => refresh(
          () => open
              ? nextOpened.add('$name-open')
              : nextOpened.removeAll({'$name-open', name}),
        ),
        children: children,
      );
}
