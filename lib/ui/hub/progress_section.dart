import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../dialogs/progress_dialog.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../send_written.dart';
import '../undo.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';
import 'item_actions.dart';
import 'next_row.dart' show nextOn;

/// 次の一手の「取りかかり中」の印（始めた日と、どこまで進んだかのひとこと）。行の操作・表示。
extension HubProgress on HubViewState {
  /// 項目に今付いている印（本体へ送る形）。付いていなければnull。
  ProgressInput? progressOf(NowItemRef item) => item.progressing
      ? (since: item.progressSince!, note: item.progressNote)
      : null;

  /// 印もひとことも更新しないまま、この日数が過ぎたら「止まった」と示す（本体の`item_progress.stale_days`）。
  int get progressStaleDays =>
      repo.intakeFeatures.progressLimits?.staleDays ?? progressStaleDaysDefault;

  /// 取りかかり中の印を付けられる（または付いている）次の一手か。統合済みのプロジェクトと片付いた項目には出さない。
  bool progressAvailable(NowItemRef item, {bool merged = false}) =>
      repo.intakeFeatures.progress &&
      !merged &&
      item.section == 'next' &&
      !item.resolved;

  /// 「ほか」に並べる、取りかかり中の操作。[enabled]がfalse（ほかの依頼が反映待ち）なら出さない。
  /// 連絡待ち・「いつかやる」・先待ちの項目には新しく付けない（付いている印のひとことの書き直しと、外すのは出す）。
  List<ItemAction> progressMenu(
    String scope,
    NowItemRef item,
    String tag, {
    required bool enabled,
  }) {
    if (!enabled) return const [];
    if (!item.progressing) {
      if (item.waiting ||
          item.someday ||
          blockedNow(item) ||
          repo.waitRequestIdFor(item.key) != null ||
          repo.blocksRequestIdFor(item.key) != null ||
          repo.somedayRequestIdFor(item.key) != null) {
        return const [];
      }
      return [
        ItemAction(
          ItemOp.progressStart,
          key: Key('progress-start-$tag'),
          run: () => startProgress(scope, item),
          label: '取りかかる',
        ),
      ];
    }
    return [
      ItemAction(
        ItemOp.progressNote,
        key: Key('progress-note-$tag'),
        run: () => editProgress(scope, item),
        label: 'どこまで進んだか書く',
      ),
      ItemAction(
        ItemOp.progressStop,
        key: Key('progress-stop-$tag'),
        run: () => stopProgress(scope, item),
        label: '取りかかり中をやめる',
      ),
    ];
  }

  /// 作業したAIが、作業の記録でこの項目を名指しした日と、進めた・終えたかも（完了にするかは本人が決める）。
  Widget workedLine(NowItemRef item) {
    final w = item.worked;
    if (w == null || item.resolved) return const SizedBox.shrink();
    return PhraseText(
      '作業したAI${w.tool == null ? '' : '（${agentLabel(w.tool!)}）'}が${nextOn(w.on, hubToday())}「${w.stateLabel}」と添えた',
      key: Key('worked-label-${item.key.substring(0, 12)}'),
      style: HubLook.of(context).noteStyle,
    );
  }

  /// 今日から取りかかり中にする（ひとことは後から「どこまで進んだか書く」で足す）。
  Future<void> startProgress(String scope, NowItemRef item) => _sendProgress(
    scope,
    item,
    (since: hubToday(), note: null),
    saved: '取りかかり中にする依頼を保存しました。Mac miniで処理されると、「次の一手」の「取りかかり中」に並びます。',
  );

  /// どこまで進んだかのひとこと（と始めた日）を書き直す。ひとことは保存の前に秘密情報らしい文字列を確かめる。
  Future<void> editProgress(String scope, NowItemRef item) async {
    final max =
        repo.intakeFeatures.progressLimits?.noteMaxChars ?? progressNoteChars;
    var now = item;
    await sendWritten<ProgressInput>(
      context,
      c,
      name: 'progress/$scope/${item.key}',
      form: (written) => ProgressDialog(
        item: now = currentItem(scope, item.key) ?? item,
        initial: written,
        noteMaxChars: max,
      ),
      check: (context, value) => checkWords(
        context,
        c,
        value,
        value.note,
        put: (note) => (since: value.since, note: note),
        fits: (note) => validProgressNote(note, max),
        over: '伏せ字にすると$max文字を超えます。ひとことを短くしてください。',
      ),
      hasWords: (value) => value.note != null,
      send: (value) => c.requestItemProgress(
        scope,
        item.key,
        progress: value,
        expected: progressOf(now),
      ),
      saved: (_) => '取りかかり中の依頼を保存しました。Mac miniで処理されると現状と一覧に反映されます。',
    );
  }

  /// 取りかかり中の印を外す（項目は次の一手に残る）。
  Future<void> stopProgress(String scope, NowItemRef item) async {
    if (!await confirmAction(
          '取りかかり中をやめる',
          '${item.shown}\n\n取りかかり中の印とひとことを外し、ふつうの次の一手に戻すよう依頼します。終えた場合は、外さずに「完了にする」を使ってください。',
          '印を外す',
        ) ||
        !mounted) {
      return;
    }
    await _sendProgress(
      scope,
      item,
      null,
      saved: '取りかかり中をやめる依頼を保存しました。Mac miniで処理されると現状に反映されます。',
    );
  }

  Future<void> _sendProgress(
    String scope,
    NowItemRef item,
    ProgressInput? progress, {
    required String saved,
  }) async {
    try {
      final result = await c.requestItemProgress(
        scope,
        item.key,
        progress: progress,
        expected: progressOf(item),
      );
      told.show((at) => requestNotice(at, c, result, saved));
    } catch (e) {
      tellFailure(e);
    }
  }
}
