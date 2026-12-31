import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/guide.dart';
import '../look/look.dart';
import '../markdown_view.dart';
import '../parts.dart';

/// 読み終えた説明。文書はアプリに同梱していて変わらないので、一度だけ読む。
List<GuideScene>? _scenes;

/// 同梱した説明（`docs/guide/`）を読む。通信はしない。
Future<List<GuideScene>> loadGuide(AssetBundle bundle) async => _scenes ??= [
  for (final id in guideScenes)
    parseGuideScene(id, await bundle.loadString(guideAsset(id))),
];

/// 「使い方を探す」。[page]を渡すと、その画面で使う説明だけを出す（見出しの「?」）。
/// 「この画面を開く」を押したら、閉じてからその画面へ移る。
Future<void> showGuide(
  BuildContext context,
  HubController controller, {
  String? page,
}) async {
  final target = await showDialog<String>(
    context: context,
    builder: (_) => _GuideDialog(controller: controller, page: page),
  );
  if (target != null) controller.openPage(target);
}

/// 画面の見出しに置く小さな「?」。その画面の説明だけを開く。
class GuideButton extends StatelessWidget {
  const GuideButton({super.key, required this.controller, required this.page});
  final HubController controller;
  final String page;

  /// ボタンの幅（見出しの行に、ほかのものがどれだけ入るかを決める）。
  static double widthOf(BuildContext context) =>
      HubLook.of(context).touch ? 48 : HubLook.of(context).iconBox;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('page-guide'),
    tooltip: 'この画面の使い方',
    icon: const Icon(Icons.help_outline, size: 20),
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    onPressed: () => showGuide(context, controller, page: page),
  );
}

class _GuideDialog extends StatefulWidget {
  const _GuideDialog({required this.controller, this.page});
  final HubController controller;
  final String? page;

  @override
  State<_GuideDialog> createState() => _GuideDialogState();
}

class _GuideDialogState extends State<_GuideDialog> {
  late String? page = widget.page;
  String query = '';
  List<GuideScene>? scenes = _scenes;
  bool failed = false, _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started || scenes != null) return;
    _started = true;
    _load(DefaultAssetBundle.of(context));
  }

  Future<void> _load(AssetBundle bundle) async {
    try {
      final read = await loadGuide(bundle);
      if (mounted) setState(() => scenes = read);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => HubAlertDialog(
    key: const Key('guide-dialog'),
    title: Text(page == null ? '使い方を探す' : 'この画面の使い方'),
    step: page,
    onClose: () => Navigator.pop(context),
    content: SizedBox(
      width: 640,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (page == null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: TextField(
                key: const Key('guide-query'),
                autofocus: true,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  labelText: '言葉で絞り込む',
                  hintText: '例: 期日 通知',
                ),
                onChanged: (v) => setState(() => query = v),
              ),
            ),
          Flexible(child: DialogScroll(child: _results(context))),
        ],
      ),
    ),
    actions: [
      if (page != null)
        TextButton(
          key: const Key('guide-all'),
          onPressed: () => setState(() => page = null),
          child: const Text('ほかの使い方を探す'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('閉じる'),
      ),
    ],
  );

  Widget _results(BuildContext context) {
    final read = scenes;
    if (failed) return const Text('使い方の説明を読めませんでした。アプリを入れ直してください。');
    if (read == null) return const Text('読み込んでいます…');
    final List<GuideEntry> entries;
    if (page case final page?) {
      entries = guideFor(read, page);
    } else if (query.trim().isNotEmpty) {
      entries = searchGuide(read, query);
    } else {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, scene) in read.indexed) ...[
            sectionTitle(
              context,
              scene.title,
              note: scene.lead,
              top: i == 0 ? 4 : 20,
            ),
            for (final entry in scene.entries) _tile(context, entry),
          ],
        ],
      );
    }
    if (entries.isEmpty) {
      return const Text('当てはまる説明がありません。別の言葉で探してください。', key: Key('guide-empty'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        fieldNote(context, '${entries.length}件', key: const Key('guide-count')),
        for (final entry in entries) _tile(context, entry),
      ],
    );
  }

  Widget _tile(BuildContext context, GuideEntry entry) {
    final c = widget.controller, repo = c.repository;
    final available = repo == null
        ? null
        : entry.available(repo.intakeFeatures);
    // 開いている画面へ移るボタンは出さない。メモの入力の途中は、入力を閉じずにほかの画面へ移れない。
    final here =
        widget.page != null && guidePageOf(widget.page!) == entry.pages.first;
    return ExpansionTile(
      key: ValueKey('guide-${entry.scene}-${entry.title}'),
      tilePadding: const EdgeInsets.symmetric(horizontal: 4),
      childrenPadding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      title: Text(entry.title),
      subtitle: available == false
          ? Text('今の本体では使えません', style: noteStyle(context))
          : null,
      children: [
        SafeMarkdown(
          text: entry.body,
          sourcePath: '',
          controller: c,
          onRecord: (_) {},
        ),
        if (entry.needs != null)
          fieldNote(context, switch (available) {
            true => '必要な本体の対応: 今の本体で使えます',
            false => '必要な本体の対応: 今の本体にはありません（本体の更新か、本体の設定が必要です）',
            null => '対応した本体が必要です（Vaultを開くと、使えるかを示します）',
          }, top: 10),
        if (!here && repo != null && !c.composing)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton(
              key: Key('guide-open-${entry.title}'),
              onPressed: () => Navigator.pop(context, entry.page.target),
              child: Text('この画面を開く: ${entry.page.label}'),
            ),
          ),
      ],
    );
  }
}
