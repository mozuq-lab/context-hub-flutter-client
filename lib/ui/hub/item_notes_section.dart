import 'package:flutter/material.dart';

import '../../core/intake_features.dart' show unassignedScope;
import '../../core/models.dart';
import '../../core/parser.dart' show clip;
import '../../core/repository.dart';
import '../dialogs/capture_dialog.dart';
import '../labels.dart';
import '../parts.dart';
import 'hub_common.dart';
import 'hub_view.dart';
import 'item_action_list.dart';

/// 項目についてのメモ（次の一手・未解決を1つ選んで書くメモ）。書く操作・行の件数・詳細画面の一覧。
extension HubItemNotes on HubViewState {
  /// この項目についてメモを書けるか（本体が対応し、項目一覧に今もあり、統合済みのプロジェクトの項目でない）。片付いた項目にも書ける。
  bool itemNoteAvailable(String scope, NowItemRef item) =>
      repo.intakeFeatures.aboutItem &&
      (scope == unassignedScope || repo.projects[scope]?.merged == false) &&
      (repo.itemsOf(scope) ?? const <NowItemRef>[]).any(
        (i) => i.key == item.key,
      );

  /// メモの入力を、選んだ項目を添えて開く。
  Future<void> writeItemNote(String scope, NowItemRef item) => showCapture(
    context,
    c,
    about: AboutItemTarget(scope: scope, item: item),
  );

  /// 「…」の操作に並べる「この項目についてメモを書く」。
  List<ItemAction> itemNoteMenu(
    String scope,
    NowItemRef item,
    String tag,
  ) => [
    if (itemNoteAvailable(scope, item))
      ItemAction(
          ItemOp.note,
        key: Key('note-$tag'),
        enabled: !c.composing,
        run: () => writeItemNote(scope, item),
        label: 'この項目についてメモを書く',
      ),
  ];

  /// 行の下に添える、メモの件数と最後の日。
  Widget itemNotesLine(NowItemRef item) => Text(
    item.notes!.label,
    key: Key('notes-label-${item.key.substring(0, 12)}'),
    style: Theme.of(context).textTheme.bodySmall,
  );

  /// 詳細画面の「この項目のメモ」。新しい順に、日時と最新の訂正の本文の頭を並べ、押すと記録を開く。
  List<Widget> itemNotesSection(
    BuildContext context,
    String scope,
    NowItemRef item,
  ) {
    final notes = repo.notesOf(item),
        available = itemNoteAvailable(scope, item),
        pending = repo.pendingNotesFor(item.key),
        more = (item.notes?.count ?? 0) - notes.length;
    if (notes.isEmpty && !available && pending == 0) return const [];
    return [
      sectionTitle(
        context,
        'この項目のメモ',
        key: const Key('detail-notes'),
        note: '調べたこと・途中の結果・考えを、項目の経過としてためておけます。書いても項目の状態は変わりません。',
      ),
      if (notes.isEmpty && pending == 0) Text('まだ書いていません。', style: noteStyle(context)),
      for (final n in notes)
        if (n.record case final record?)
          ListTile(
            key: Key('detail-note-${n.inputId}'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            title: Text(
              clip(n.latest!.body.replaceAll(RegExp(r'\s+'), ' ').trim(), 200),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            subtitle: Text(
              '${timeLabel(record.at ?? record.receivedAt)}${n.latest!.id == record.id ? '' : '・訂正あり'}',
            ),
            onTap: () => open(record.id),
          )
        else
          Text('メモ（${n.inputId}）の原文はまだ届いていません。', style: noteStyle(context)),
      if (more > 0) Text('ほか$more件（検索で見つけられます）', style: noteStyle(context)),
      if (pending > 0)
        Text('メモを$pending件保存済み（反映待ち）', style: noteStyle(context)),
      if (available)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('detail-note-write'),
            onPressed: c.composing || c.saving
                ? null
                : () => writeItemNote(scope, item),
            icon: const Icon(Icons.edit_note, size: 18),
            label: const Text('この項目についてメモを書く'),
          ),
        ),
    ];
  }
}
