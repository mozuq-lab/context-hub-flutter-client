import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../core/rebase.dart';
import '../parts.dart';

/// 資料を選ぶときの候補1件。[inputId]は元のメモのID、[label]は資料の一覧に示す文。
typedef ItemReferenceChoice = ({String inputId, String label});

/// 選び直した資料の全体と、選んだときに見ていた項目。
typedef ReferencesEdit = Edit<NowItemRef, List<ItemReference>>;

/// [next]に、項目にはまだ添えていないURL（打ったもの）があるか。
bool newItemReferenceUrls(NowItemRef item, List<ItemReference> next) =>
    next.any((r) => r.url != null && !item.references.contains(r));

/// [seen]を見て選んだ[next]の、足した資料と外した資料だけを、その後に別の端末などで変わった、今の資料[now]に重ねる。
List<ItemReference> rebaseReferences(
  List<ItemReference> seen,
  List<ItemReference> next,
  List<ItemReference> now,
) => [
  for (final r in now)
    if (next.any(r.sameTarget) || !seen.any(r.sameTarget)) r,
  for (final r in next)
    if (!seen.any(r.sameTarget) && !now.any(r.sameTarget)) r,
];

/// 次の一手・未解決に、取りかかるときに見る資料（記録・URL）を添える・外す。URLには足すときに名前を付けられる。
/// 資料は本人が選び、AIは付けない。結果が空なら、資料をすべて外す。
class ItemReferencesDialog extends StatefulWidget {
  const ItemReferencesDialog({
    super.key,
    required this.item,
    required this.shelf,
    required this.labelOf,
    this.initial,
    this.max = itemReferencesMax,
    this.titleMax = referenceTitleChars,
    this.urlMax = itemReferenceUrlChars,
    this.secretIn,
  });
  final NowItemRef item;

  /// 選べる資料（そのプロジェクトの資料。新しい順）。
  final List<ItemReferenceChoice> shelf;

  /// 名前のない記録の資料に示す文（資料の一覧の文か、記録の題名）。
  final String Function(String inputId) labelOf;

  /// 最初に並べておく、前に選んだ資料（`sendWritten`）。nullなら項目の今の資料。
  final List<ItemReference>? initial;
  final int max, titleMax, urlMax;

  /// URLや名前に秘密情報らしい文字列があるか（本体も断る）。
  final bool Function(String text)? secretIn;
  @override
  State<ItemReferencesDialog> createState() => _ItemReferencesDialogState();
}

class _ItemReferencesDialogState extends State<ItemReferencesDialog> {
  late List<ItemReference> selected = [
    ...widget.initial ?? widget.item.references,
  ];
  final url = TextEditingController(), urlTitle = TextEditingController();
  String? error;

  @override
  void initState() {
    super.initState();
    // 書きかけのURLだけでも依頼できるよう、URLの欄が変わったらボタンを更新する。
    url.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    url.dispose();
    urlTitle.dispose();
    super.dispose();
  }

  bool get unchanged => listEquals(selected, widget.item.references);
  bool get full => selected.length >= widget.max;

  String labelOf(ItemReference r) =>
      r.title ?? (r.inputId != null ? widget.labelOf(r.inputId!) : r.url!);

  void addInput(ItemReferenceChoice choice) => setState(() {
    error = null;
    selected = [...selected, ItemReference.input(choice.inputId)];
  });

  void addUrl() {
    final value = url.text.trim(), title = urlTitle.text.trim();
    setState(() {
      if (value.isEmpty) {
        error = null;
      } else if (!validItemReferenceUrl(value, max: widget.urlMax)) {
        error = 'URLは http:// か https:// で始まる1行で、${widget.urlMax}文字以内にしてください。';
      } else if (widget.secretIn?.call(value) ?? false) {
        error = 'URLに秘密情報らしい文字列（トークンなど）があります。その部分を除いたURLを添えてください。';
      } else if (title.isNotEmpty &&
          !validReferenceTitle(title, max: widget.titleMax)) {
        error = '名前は${widget.titleMax}文字以内の1行にしてください。';
      } else if (title.isNotEmpty && (widget.secretIn?.call(title) ?? false)) {
        error = referenceTitleSecretMessage;
      } else if (selected.any((r) => r.url == value)) {
        error = '同じURLが添えてあります。';
      } else if (full) {
        error = '資料は1つの項目に${widget.max}件までです。';
      } else {
        error = null;
        selected = [
          ...selected,
          ItemReference.url(value, title: title.isEmpty ? null : title),
        ];
        url.clear();
        urlTitle.clear();
      }
    });
  }

  /// 依頼する。URLの欄に書きかけがあれば先に足し、足せなければ理由を示して閉じない。
  void submit() {
    if (url.text.trim().isNotEmpty) {
      addUrl();
      if (url.text.trim().isNotEmpty) return;
    }
    if (unchanged) return;
    Navigator.pop<ReferencesEdit>(context, (seen: widget.item, next: selected));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final choices = [
      for (final c in widget.shelf)
        if (!selected.any((r) => r.inputId == c.inputId)) c,
    ];
    return HubAlertDialog(
      key: const Key('item-references-dialog'),
      title: const Text('取りかかるときに見る資料'),
      onClose: () => Navigator.pop(context),
      words: [
        for (final r in selected)
          if (r.url case final url?) '$url ${r.title ?? ''}',
      ],
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: DialogScroll(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.shown,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Text(
                '添えている資料（${selected.length}/${widget.max}）',
                style: theme.textTheme.labelLarge,
              ),
              if (selected.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text('まだありません。', style: noteStyle(context)),
                ),
              for (final (i, r) in selected.indexed)
                Row(
                  key: Key('item-reference-selected-$i'),
                  children: [
                    Icon(
                      r.inputId != null
                          ? Icons.description_outlined
                          : Icons.link,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        labelOf(r),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: Key('item-reference-remove-$i'),
                      tooltip: '外す',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => setState(() {
                        error = null;
                        selected = [...selected]..removeAt(i);
                      }),
                    ),
                  ],
                ),
              ...overLimit(
                context,
                '添えられる資料',
                selected.length,
                widget.max,
                '件',
              ),
              const SizedBox(height: 12),
              Text('資料から選ぶ', style: theme.textTheme.labelLarge),
              if (choices.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    widget.shelf.isEmpty
                        ? 'ここには、まだ資料がありません。メモを開くと、「ほか」から資料に加えられます。'
                        : 'ここの資料は、すべて添えています。',
                    style: noteStyle(context),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final c in choices)
                        ListTile(
                          key: Key('item-reference-choice-${c.inputId}'),
                          dense: true,
                          leading: const Icon(
                            Icons.description_outlined,
                            size: 18,
                          ),
                          title: Text(
                            c.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.add, size: 18),
                          enabled: !full,
                          onTap: full ? null : () => addInput(c),
                        ),
                    ],
                  ),
                ),
              const SizedBox(height: 12),
              Text('URLを添える', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              TextField(
                key: const Key('item-reference-url'),
                controller: url,
                enabled: !full,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(labelText: 'URL（http・https）'),
                onSubmitted: (_) => addUrl(),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('item-reference-url-title'),
                controller: urlTitle,
                enabled: !full,
                maxLength: widget.titleMax,
                decoration: const InputDecoration(labelText: '名前（任意）'),
                onSubmitted: (_) => addUrl(),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('item-reference-url-add'),
                  onPressed: full ? null : addUrl,
                  icon: const Icon(Icons.add_link, size: 16),
                  label: const Text('URLを足す'),
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    error!,
                    key: const Key('item-reference-error'),
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Text(
                '取りかかるときに見る記録やURLを${widget.max}件まで添えられます。URLの中身は取得しません。AIに渡す文章には件数だけが載り、名前とURLは載りません。Mac miniで処理されると反映されます。',
                style: noteStyle(context),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('やめる'),
        ),
        FilledButton(
          key: const Key('item-references-submit'),
          onPressed:
              selected.length > widget.max ||
                  unchanged && url.text.trim().isEmpty
              ? null
              : submit,
          child: Text(
            selected.isEmpty && widget.item.references.isNotEmpty
                ? '資料を外す'
                : '依頼する',
          ),
        ),
      ],
    );
  }
}
