import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../dialogs/correction_dialog.dart';
import '../dialogs/guide_dialog.dart';
import '../dialogs/pending_memo_dialog.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../notice.dart';
import '../parts.dart';
import '../record_view.dart';
import 'hub_view.dart';
import 'intake_page.dart';
import 'item_detail_page.dart';
import 'next_row.dart' show nextDate;

/// 主な画面と下位の画面で共通に使う見出しと、記録を開く・確かめる操作。
extension HubCommon on HubViewState {
  void open(String id) {
    final record = repo.records[id];
    if (record != null) {
      // 記録は本文の領域に開くので、その上に重なっている面を先に閉じる。
      closeNextSheet?.call();
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              RecordView(controller: c, record: record, onItem: openItemDetail),
        ),
      );
    }
  }

  /// 確かめてほしいことの箱（返事が来たかも・片付いたかも）。[quote]は根拠の文、[memo]はその記録（この端末に届いていなければnull）、
  /// [on]は根拠の日、[answers]は答え方の操作。根拠が自分のメモなら、文は自分の書いた文の書体にする。
  Widget askBox({
    required Key key,
    required String title,
    required String quote,
    Key? quoteKey,
    HubRecord? memo,
    Key? memoKey,
    String? on,
    required List<Widget> answers,
  }) {
    final look = HubLook.of(context),
        own = memo?.origin == 'user-note',
        at = memo?.at ?? memo?.receivedAt,
        day = on ?? (at == null ? null : hubToday(at)),
        when = day == null ? '' : nextDate(day, hubToday(), weekday: false);
    return Padding(
      key: key,
      padding: const EdgeInsets.only(top: 6),
      child: HubNote(
        children: [
          PhraseText(
            title,
            style: look.noteStyle.copyWith(
              color: look.ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            '「$quote」',
            key: quoteKey,
            style: own ? look.ownStyle(look.body) : look.bodyStyle,
          ),
          if (memo != null)
            HubLink(
              own ? '$whenのメモを開く' : 'AIの作業の記録を開く',
              key: memoKey,
              size: look.small,
              onPressed: () => open(memo.id),
            )
          else if (when.isNotEmpty)
            Text('$whenのメモ', style: look.numberStyle),
          if (answers.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: look.touch ? 0 : 4),
              child: Wrap(
                spacing: 18,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: answers,
              ),
            ),
        ],
      ),
    );
  }

  /// 画面の見出し。labelは状態など、見出しの上に添える短い語（任意）。
  /// 右の「?」は、その画面の説明だけを開く。
  Widget title(String text, String subtitle, {String? label}) => pageTitle(
    context,
    text,
    subtitle: subtitle,
    label: label,
    trailing: [GuideButton(controller: c, page: widget.page)],
  );

  /// 欄の見出し。[trailing]は見出しの右に置く小さな操作。
  Widget sectionHeading(
    String text, {
    Key? key,
    String? note,
    List<Widget> trailing = const [],
  }) => sectionTitle(context, text, key: key, note: note, trailing: trailing);

  /// 反映待ちのメモの本文を開く。この端末から保存した受け取り前のメモは、そこから編集・取り下げができる。
  Future<void> openPendingMemo(HubRecord memo) async {
    final choice = await c.holdRewrites(() async {
      final choice = await showDialog<PendingMemoChoice>(
        context: context,
        builder: (_) => PendingMemoDialog(controller: c, memo: memo),
      );
      if (choice != PendingMemoChoice.withdraw || !mounted) return choice;
      final status = repo.intake
          .where((s) => s.id == memo.sourceId)
          .firstOrNull;
      if (status == null) {
        notice(context, 'このメモの依頼が見当たりません。「反映待ち」で確かめてください。');
      } else {
        await withdrawRequest(status);
      }
      return choice;
    });
    if (choice == PendingMemoChoice.edit && mounted) {
      await showPendingEdit(context, c, memo);
    }
  }

  /// 送る前に確かめる。[action]は送るボタンの言葉（題かボタンが「…をやめる」「もうやらない」のときは、閉じるほうを「戻る」にして
  /// 紛れないようにする）。
  Future<bool> confirmAction(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => HubAlertDialog(
          title: Text(title),
          onClose: () => Navigator.pop(context, false),
          content: SizedBox(width: 520, child: DialogScroll(child: Text(body))),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                RegExp('やめ|やらない').hasMatch('$title$action') ? '戻る' : 'やめる',
              ),
            ),
            FilledButton(
              key: const Key('confirm-action'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  /// 置き場（プロジェクト未定もある）とキーで、今の一覧の項目を引く。
  NowItemRef? currentItem(String projectId, String key) {
    final r = c.repository;
    if (r == null) return null;
    // プロジェクト未定は本人が追加した行動だけ（連絡待ち・「いつかやる」の行動も含む）。
    final items = projectId == unassignedScope
        ? [
            for (final i in r.unassignedItems)
              if (i.action) i,
          ]
        : r.projects[projectId]?.nowItems ?? const <NowItemRef>[];
    return items.where((i) => i.key == key).firstOrNull;
  }

  /// 先の項目の置き場の名前（プロジェクトの名前か「プロジェクト未定」）。
  String scopeTitle(String scope) => scope == unassignedScope
      ? 'プロジェクト未定'
      : repo.projects[scope]?.title ?? scope;

  /// 別の画面（資料棚など）からメモを開く。
  void openRecordFrom(BuildContext from, HubRecord record) => Navigator.push(
    from,
    MaterialPageRoute(
      builder: (_) =>
          RecordView(controller: c, record: record, onItem: openItemDetail),
    ),
  );

  bool get busy => c.loading || c.saving || c.captureWarning != null;
}
