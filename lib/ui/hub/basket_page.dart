import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/models.dart';
import '../../core/repository.dart';
import '../../storage/basket_store.dart';
import '../labels.dart';
import '../notice.dart';
import '../parts.dart';
import '../save_checks.dart';
import 'hub_common.dart';
import 'hub_view.dart';

/// 文脈かごの画面。
extension HubBasketPage on HubViewState {
  /// 文脈かご。選んだ記録を並べ、出典・方針付きの1つの文章としてコピーする。
  List<Widget> basketView() {
    final ids = c.basket.ids, missing = c.missingInBasket.toSet();
    final out = <Widget>[
      title(
        '文脈かご',
        '別のAIに渡す記録を集めます。コピーすると、出典と注意書き付きの1つの文章になります。中身はこの端末だけに残ります。',
      ),
    ];
    if (ids.isEmpty) {
      out.add(
        const Text(
          'かごは空です。記録の一覧や詳細で ⊕ を押すと、ここに入ります。',
          key: Key('basket-empty'),
        ),
      );
      return out;
    }
    out.add(
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            key: const Key('copy-bundle'),
            onPressed: c.loading || missing.isNotEmpty
                ? null
                : () async {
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
                  },
            icon: const Icon(Icons.copy, size: 18),
            label: Text('${ids.length}件をまとめてコピー'),
          ),
          SegmentedButton<int>(
            key: const Key('basket-limit'),
            segments: [
              for (final limit in Basket.limits)
                ButtonSegment(value: limit, label: Text('$limit字')),
            ],
            selected: {c.basket.maxChars},
            onSelectionChanged: (v) =>
                guarded(context, () => c.setBasketLimit(v.first)),
          ),
          TextButton(
            key: const Key('basket-clear'),
            onPressed: () async {
              final yes = await showDialog<bool>(
                context: context,
                builder: (dialog) => HubAlertDialog(
                  title: const Text('かごを空にしますか'),
                  onClose: () => Navigator.pop(dialog, false),
                  content: DialogScroll(
                    child: Text('${ids.length}件をかごから外します。記録そのものは消えません。'),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: const Text('やめる'),
                    ),
                    FilledButton(
                      key: const Key('basket-clear-confirm'),
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('空にする'),
                    ),
                  ],
                ),
              );
              if (yes == true && mounted) {
                await guarded(context, c.clearBasket);
              }
            },
            child: const Text('かごを空にする'),
          ),
        ],
      ),
    );
    out.add(const SizedBox(height: 8));
    out.add(
      Text(
        '上限（${c.basket.maxChars}字）に収まらない記録は、本文の途中で切らずに丸ごと省きます。方針は必ず含めます。',
        style: noteStyle(context),
      ),
    );
    if (missing.isNotEmpty) {
      out.add(
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: NoticeBox(
            'このVaultで見つからない記録があります。同期を待つか、かごから外してからコピーしてください。',
            error: true,
          ),
        ),
      );
    }
    out.add(const SizedBox(height: 16));
    final rows = <Widget>[];
    for (var i = 0; i < ids.length; i++) {
      final id = ids[i], record = repo.records[id];
      rows.add(
        ListTile(
          key: Key('basket-item-$i'),
          contentPadding: const EdgeInsets.fromLTRB(20, 8, 8, 8),
          leading: Text(
            '${i + 1}',
            style: const TextStyle(
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          title: Text(
            record == null || missing.contains(id) ? '見つからない記録' : record.title,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: record == null || missing.contains(id)
              ? const Text('同期で消えたか、まだ届いていません。')
              : Text(
                  '${searchKindLabels[HubRepository.searchKindOf(record)] ?? record.kind} · ${originLabel(record.origin)} · ${recordWhen(record)}'
                  '${(repo.correctionChainOf(id)?.length ?? 1) > 1 ? '\n編集済み（最新の文を渡します）' : ''}',
                  style: noteStyle(context),
                ),
          onTap: record == null || missing.contains(id) ? null : () => open(id),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                key: Key('basket-up-$i'),
                tooltip: '上へ',
                onPressed: i == 0
                    ? null
                    : () => guarded(context, () => c.moveInBasket(i, i - 1)),
                icon: const Icon(Icons.arrow_upward),
              ),
              IconButton(
                key: Key('basket-down-$i'),
                tooltip: '下へ',
                onPressed: i == ids.length - 1
                    ? null
                    : () => guarded(context, () => c.moveInBasket(i, i + 1)),
                icon: const Icon(Icons.arrow_downward),
              ),
              IconButton(
                key: Key('basket-remove-$i'),
                tooltip: 'かごから外す',
                onPressed: () => guarded(context, () => c.removeFromBasket(id)),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isNotEmpty) out.add(groupCard(rows));
    return out;
  }
}
