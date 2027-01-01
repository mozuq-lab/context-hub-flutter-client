import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/guide.dart';
import '../look/buttons.dart';
import '../look/field_name.dart';
import '../look/focus_block.dart';
import '../look/icons.dart';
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
    icon: HubIcon(HubIcons.help, size: 20, color: HubLook.of(context).sub),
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
  final _query = TextEditingController();
  String get query => _query.text;
  List<GuideScene>? scenes;
  bool failed = false, _started = false;

  /// 開いている説明。
  final _open = <GuideEntry>{};

  @override
  void initState() {
    super.initState();
    if (_scenes case final read?) _take(read);
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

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
      if (mounted) setState(() => _take(read));
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  /// 読み終えた説明を受け取る。この画面の説明が1つだけなら、開いて見せる。
  void _take(List<GuideScene> read) {
    scenes = read;
    if (_entries case [final only] when page != null) _open.add(only);
  }

  /// この画面の説明か、[query]に当てはまる説明。場面ごとに全部を並べるときはnull。
  List<GuideEntry>? get _entries => switch ((scenes, page)) {
    (null, _) => null,
    (final read?, final page?) => guideFor(read, page),
    (final read?, null) =>
      query.trim().isEmpty ? null : searchGuide(read, query),
  };

  /// 本文の高さ。絞り込んでも、説明を開いても、面の大きさと、欄や行の場所が変わらないように、先に決めておく（この画面の説明は、
  /// 数に、1つ開いて読めるだけを足した高さ）。説明が1つだけなら、その文の高さに任せる。
  double? get _height {
    final count = page == null ? null : _entries?.length;
    return count == null
        ? 620
        : count > 1
        ? math.min(620, 48.0 * count + 280)
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return HubAlertDialog(
      key: const Key('guide-dialog'),
      title: Text(page == null ? '使い方を探す' : 'この画面の使い方'),
      step: page,
      // 書くのは、探す言葉だけ。
      asks: false,
      onClose: () => Navigator.pop(context),
      content: SizedBox(
        width: 640,
        child: LayoutBuilder(
          builder: (context, box) => SizedBox(
            height: switch (_height) {
              final height? when box.hasBoundedHeight =>
                MediaQuery.textScalerOf(context).scale(height),
              _ => null,
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (page == null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: FieldName(
                      '言葉で絞り込む',
                      controller: _query,
                      child: TextField(
                        key: const Key('guide-query'),
                        controller: _query,
                        autofocus: true,
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          prefixIcon: Center(
                            widthFactor: 1,
                            child: HubIcon(
                              HubIcons.find,
                              size: 18,
                              color: look.sub,
                            ),
                          ),
                          hintText: '言葉で絞り込む（例: 期日 通知）',
                        ),
                        // 確定しても欄から外れない（続けて直せるように）。
                        onEditingComplete: () {},
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ),
                Flexible(
                  child: DialogScroll(words: query, child: _results(look)),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        if (page != null)
          TextButton(
            key: const Key('guide-all'),
            onPressed: () => setState(() {
              page = null;
              _open.clear();
            }),
            child: const Text('ほかの使い方を探す'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('閉じる'),
        ),
      ],
    );
  }

  Widget _results(HubLook look) {
    final read = scenes, entries = _entries;
    if (read == null) {
      return _inset(
        look,
        Text(
          failed ? '使い方の説明を読めませんでした。アプリを入れ直してください。' : '読み込んでいます…',
          style: look.bodyStyle,
        ),
      );
    }
    if (entries == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, scene) in read.indexed)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 6 : 26),
              child: _list(
                scene.entries,
                look,
                head: [
                  HubSection(scene.title),
                  Text(scene.lead, style: look.noteStyle),
                  const SizedBox(height: 4),
                ],
              ),
            ),
        ],
      );
    }
    if (page != null) return _list(entries, look);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 6),
        _inset(
          look,
          Semantics(
            liveRegion: true,
            child: entries.isEmpty
                ? Text(
                    '当てはまる説明がありません。別の言葉で探してください。',
                    key: const Key('guide-empty'),
                    style: look.bodyStyle,
                  )
                : HubSection(
                    '見つかった説明',
                    key: const Key('guide-count'),
                    count: entries.length,
                  ),
          ),
        ),
        _list(entries, look),
      ],
    );
  }

  /// 見出しと行の頭を、行の左端の印にそろえる。
  static Widget _inset(HubLook look, Widget child) => Padding(
    padding: EdgeInsets.symmetric(horizontal: look.touch ? 16 : 12),
    child: child,
  );

  /// 説明の一覧。Tabでは1回だけ止まり、中は矢印で動く。
  Widget _list(
    List<GuideEntry> entries,
    HubLook look, {
    List<Widget> head = const [],
  }) => FocusBlock(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final part in head) _inset(look, part),
        for (final entry in entries) _entry(entry, look),
      ],
    ),
  );

  Widget _entry(GuideEntry entry, HubLook look) {
    final c = widget.controller, repo = c.repository;
    final available = repo == null
        ? null
        : entry.available(repo.intakeFeatures);
    // 開いている画面へ移るボタンは出さない。メモの入力の途中は、入力を閉じずにほかの画面へ移れない。
    final here =
        widget.page != null && guidePageOf(widget.page!) == entry.pages.first;
    return HubFold(
      entry.title,
      tapKey: ValueKey('guide-${entry.scene}-${entry.title}'),
      note: available == false ? '今の本体では使えません' : null,
      open: _open.contains(entry),
      onChanged: (open) =>
          setState(() => open ? _open.add(entry) : _open.remove(entry)),
      children: [
        Padding(
          // 広い画面では、本文を題の頭にそろえる。
          padding: look.touch
              ? const EdgeInsets.fromLTRB(16, 2, 14, 20)
              : const EdgeInsets.fromLTRB(42, 2, 12, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SafeMarkdown(
                text: entry.body,
                sourcePath: '',
                controller: c,
                onRecord: (_) {},
                style: look.bodyStyle,
              ),
              if (entry.needs != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(switch (available) {
                    true => '必要な本体の対応: 今の本体で使えます',
                    false => '必要な本体の対応: 今の本体にはありません（本体の更新か、本体の設定が必要です）',
                    null => '対応した本体が必要です（Vaultを開くと、使えるかを示します）',
                  }, style: look.noteStyle),
                ),
              if (!here && repo != null && !c.composing)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OutlinedButton(
                    key: Key('guide-open-${entry.title}'),
                    onPressed: () => Navigator.pop(context, entry.page.target),
                    child: Text('この画面を開く: ${entry.page.label}'),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
