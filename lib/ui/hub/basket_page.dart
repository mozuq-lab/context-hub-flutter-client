import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/record_list.dart';
import '../../core/repository.dart';
import '../../storage/basket_store.dart';
import '../look/buttons.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../notice.dart';
import '../undo.dart';
import 'columns.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'record_nav.dart';
import 'record_rows.dart';
import 'records_page.dart';
import 'screen_head.dart';

/// 文脈かごの画面。
extension HubBasketPage on HubViewState {
  /// 選んだ記録を、渡す順に並べ、出典・方針付きの1つの文章としてコピーする。
  ///
  /// 行の見え方は「記録」の一覧と同じ。順番を変える・外す操作は、行を押した先（[basketBox]）に置く。
  Widget basketScreen(List<Widget> notices) {
    final ids = c.basket.ids,
        missing = c.missingInBasket.toSet(),
        found = [
          for (final id in ids)
            if (!missing.contains(id)) basketEntry(repo.records[id]!),
        ];
    return columns(
      at: 'basket',
      rows: [for (final e in found) e.id],
      notices: notices,
      middle: (frame) {
        final look = HubLook.of(context);
        return [
          pageHead(
            '文脈かご',
            wide: frame.wide,
            place: '記録',
            titleKey: const Key('basket-title'),
            note: ids.isEmpty ? null : '${ids.length}件',
            noteKey: const Key('basket-count'),
          ),
          nextInset(
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: PhraseText(
                ids.isEmpty
                    ? 'かごは空です。メモやAIの作業の記録を開いて、「ほか」の「文脈かごに入れる」を選ぶと、ここに並びます。'
                    : '別のAIに渡す記録を集めておくところです。コピーすると、出典と注意書きの付いた1つの文章になります。中身は、この端末だけに残ります。',
                key: Key(ids.isEmpty ? 'basket-empty' : 'basket-about'),
                style: look.noteStyle,
              ),
            ),
          ),
          if (ids.isNotEmpty) ...[
            screenPart('basket-copy', [_copy(ids, missing)], gap: 18),
            if (found.isNotEmpty) ...[
              const SizedBox(height: 22),
              ...recordPages(
                'basket',
                [for (final e in found) (entry: e, older: null, summary: null)],
                RecordListing(
                  wide: frame.wide,
                  picked: frame.wide ? nextPicked : null,
                ),
              ),
            ],
            screenPart('basket-clear', [
              nextInset(
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: HubLink(
                    'かごを空にする',
                    key: const Key('basket-clear'),
                    onPressed: _clear,
                  ),
                ),
              ),
            ]),
          ],
        ];
      },
      side: recordSide,
    );
  }

  /// まとめてコピーするボタンと、長さの上限。見つからない記録がある間は、コピーできない。
  Widget _copy(List<String> ids, Set<String> missing) {
    final look = HubLook.of(context);
    return nextInset(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (missing.isNotEmpty) ...[
            HubNote(
              key: const Key('basket-missing'),
              late: true,
              children: [
                PhraseText(
                  'このVaultで見つからない記録が${missing.length}件あります。同期を待つか、かごから外すと、コピーできます。',
                  style: look.bodyStyle,
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: OutlinedButton(
                    key: const Key('basket-drop-missing'),
                    onPressed: () => _drop(missing, '見つからない${missing.length}件'),
                    child: Text('見つからない${missing.length}件を外す'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          Wrap(
            spacing: 18,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                key: const Key('copy-bundle'),
                onPressed: c.loading || missing.isNotEmpty ? null : _bundle,
                child: Text('${ids.length}件をまとめてコピー'),
              ),
              HubSegments<int>(
                key: const Key('basket-limit'),
                name: 'basket-limit',
                label: 'コピーする文章の長さの上限',
                values: [for (final n in Basket.limits) (n, '$n字')],
                selected: c.basket.maxChars,
                onChanged: (n) => guarded(context, () => c.setBasketLimit(n)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          PhraseText(
            '上限（${c.basket.maxChars}字）に収まらない記録は、途中で切らずに丸ごと省きます。方針は必ず入ります。',
            style: look.noteStyle,
          ),
        ],
      ),
    );
  }

  Future<void> _bundle() async {
    try {
      final result = await c.bundleContext();
      await Clipboard.setData(ClipboardData(text: result.text));
      told.say(
        result.omitted.isEmpty
            ? '${result.included.length}件をまとめてコピーしました'
            : '${result.included.length}件をコピーしました。上限に収まらない${result.omitted.length}件は省き、末尾にIDを示しています',
      );
    } catch (e) {
      tellFailure(e);
    }
  }

  /// かごに入れた記録の、一覧での1件。メモとアイデアは「記録」の一覧と同じもの。一覧に載らない種類（プロジェクトの現在地のまとめ）は、題で示す。
  RecordEntry basketEntry(HubRecord record) =>
      book.entryOf(record.id) ??
      RecordEntry(
        id: 'record:${record.id}',
        kind: RecordKind.knowledge,
        at: record.at,
        text: record.title,
        record: record,
      );

  /// かごの画面で選んだ記録[record]に添える、何番目に渡すかと、並べ替える・外す操作。ほかの画面ではnull。
  Widget? basketBox(HubRecord record) {
    if (widget.page != 'basket') return null;
    final ids = c.basket.ids,
        key = repo.bundleKeyOf(record.id),
        at = ids.indexWhere((id) => repo.bundleKeyOf(id) == key);
    if (at < 0) return null;
    final look = HubLook.of(context);
    Widget move(String label, String name, int to) => OutlinedButton(
      key: Key('basket-$name'),
      onPressed: to < 0 || to >= ids.length
          ? null
          : () => guarded(context, () => c.moveInBasket(at, to)),
      child: Text(label),
    );
    return HubNote(
      key: const Key('basket-box'),
      children: [
        PhraseText(
          ids.length == 1
              ? 'この記録だけを渡します。'
              : '${ids.length}件のうち${at + 1}番目に渡します。',
          key: const Key('basket-place'),
          style: look.bodyStyle,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (ids.length > 1) ...[
                move('前へ', 'up', at - 1),
                move('後ろへ', 'down', at + 1),
              ],
              HubLink(
                'かごから外す',
                key: const Key('basket-remove'),
                onPressed: () => leaveNext(() => _drop({ids[at]}, '1件')),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// [gone]をかごから外す。[name]は、案内に出す言い方（「1件」など）。案内から、元の並びに戻せる。
  Future<void> _drop(Set<String> gone, String name) async {
    final before = c.basket.ids, vault = c.location?.identity;
    await guarded(context, () async {
      await c.dropFromBasket(gone);
      told.show((at) => _undoable(at, '$nameを、かごから外しました。', before, vault));
    });
  }

  /// かごを空にする。記録そのものは消えず、案内から元に戻せるので、確かめずに行う。
  Future<void> _clear() async {
    final before = c.basket.ids, vault = c.location?.identity;
    leaveNext(() async {
      await guarded(context, () async {
        await c.dropFromBasket(before.toSet());
        told.show(
          (at) => _undoable(at, 'かごを空にしました。記録そのものは消えていません。', before, vault),
        );
      });
    });
  }

  /// [before]（外す前のかごの並び）へ戻せる案内を出す。
  void _undoable(
    BuildContext at,
    String text,
    List<String> before,
    String? vault,
  ) => notice(
    at,
    text,
    duration: undoNoticeDuration,
    action: (
      label: '取り消す',
      onPressed: () => told.show((at) {
        if (vaultSwitched(at, c, vault)) return;
        guarded(at, () => c.restoreBasket(before));
      }),
    ),
  );
}
