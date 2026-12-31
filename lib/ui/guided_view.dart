import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'parts.dart';
import '../app/controller.dart';
import '../app/guided_controller.dart';
import '../core/guided.dart';
import '../core/models.dart';
import '../core/parser.dart' show clip;
import 'notice.dart';
import 'views.dart'
    show
        DiscardUnsavedButton,
        NoticeBox,
        checkSecretsBeforeSave,
        timeLabel,
        uncertainSaveText;
import 'dialogs/guided_settings_dialog.dart';
import 'guided/shared.dart';

part 'guided/setup.dart';
part 'guided/question.dart';
part 'guided/summary.dart';

/// 「AIと考える」を開く。入力フォームと同じく、開いている間はVaultを切り替えない。
Future<void> showGuided(
  BuildContext context,
  HubController c, {
  String? project,
}) async {
  if (c.composing || c.repository == null) return;
  c.composing = true;
  try {
    // 本文の領域ではなく、画面全体に開く（詳細の上から開いても同じ）。
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => GuidedPage(hub: c, project: project),
      ),
    );
  } finally {
    c.composing = false;
  }
}

class GuidedPage extends StatefulWidget {
  const GuidedPage({super.key, required this.hub, this.project});
  final HubController hub;

  /// 始めるときに選んでおくプロジェクト。
  final String? project;
  @override
  State<GuidedPage> createState() => _GuidedPageState();
}

/// 「AIと考える」の画面の状態。段ごとの組み立てと操作は`guided/`の`part`ファイルの拡張に置く（setStateは拡張から呼べないので[_update]を通す）。
/// 監視に渡すメソッド（`_sync`・`_hubChanged`）は、拡張のメソッドを切り取ると毎回別の関数になり外せないため、このクラスに置く。
class _GuidedPageState extends State<GuidedPage> {
  /// 拡張から描き直す（setStateは拡張から呼べない）。
  void _update(VoidCallback fn) => setState(fn);

  late final GuidedController g = GuidedController(widget.hub);
  late final AppLifecycleListener _lifecycle;
  final seed = TextEditingController(),
      other = TextEditingController(),
      summary = TextEditingController();
  GuidedPurpose purpose = GuidedPurpose.record;
  String? project;

  /// Vaultの資料を送るか。本人がオンにしたときだけ送り（既定はオフ）、送る全文を始める前に開いて見せる。
  bool includeContext = false, otherOpen = false;
  final picked = <String>{};
  GuidedQuestion? _shown;
  GuidedContext? _material;
  String? _materialFor;

  /// 資料を作ったときの読込結果。Vaultを読み込み直したら（追加規則が変わった場合を含む）作り直す。
  Object? _materialRepo;

  Map<String, HubProject> get _projects =>
      widget.hub.repository?.projects ?? const {};

  @override
  void initState() {
    super.initState();
    // 統合済みのプロジェクトから始めたときは、統合先のプロジェクトとして深掘りする。
    final given = _projects[widget.project];
    project = given == null ? null : given.mergeTarget ?? given.id;
    g.addListener(_sync);
    widget.hub.addListener(_hubChanged);
    _lifecycle = AppLifecycleListener(
      onInactive: g.flush,
      onHide: g.flush,
      onPause: g.flush,
    );
    g.load();
  }

  /// 問いが変わったら選びかけを消し、新しいまとめを入力欄へ入れる。
  void _sync() {
    if (!mounted) return;
    final q = g.active?.current;
    if (!identical(q, _shown)) {
      _shown = q;
      picked.clear();
      other.clear();
      otherOpen = false;
    }
    final text = g.active?.summary;
    if (text != null && text != summary.text) summary.text = text;
    setState(() {});
  }

  /// Vaultを読み込み直したら、表示する資料を作り直す（送るのは表示したもの）。
  void _hubChanged() {
    if (mounted && !identical(widget.hub.repository, _materialRepo)) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    widget.hub.removeListener(_hubChanged);
    g.removeListener(_sync);
    g.dispose();
    seed.dispose();
    other.dispose();
    summary.dispose();
    super.dispose();
  }

  /// 送る資料。始める前に見せたものをそのまま送る。
  GuidedContext _materialOf(String? id) {
    final key = id ?? '';
    final repo = widget.hub.repository;
    if (_material == null ||
        _materialFor != key ||
        !identical(_materialRepo, repo)) {
      _material = g.buildContext(id);
      _materialFor = key;
      _materialRepo = repo;
    }
    return _material!;
  }

  /// 表示した資料が今の読込結果のものか。違えば、見せていない資料を送らない。
  bool _materialShown(String? id) =>
      _material != null &&
      _materialFor == (id ?? '') &&
      identical(_materialRepo, widget.hub.repository);

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => HubAlertDialog(
          title: Text(title),
          onClose: () => Navigator.pop(context, false),
          content: SizedBox(width: 480, child: DialogScroll(child: Text(body))),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('やめる'),
            ),
            FilledButton(
              key: const Key('guided-confirm-action'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !g.saving,
    child: Scaffold(
      appBar: AppBar(
        // 閉じるボタンは、ほかのダイアログと同じく右上に置く（保存の途中は PopScope が閉じさせない）。
        automaticallyImplyLeading: false,
        title: const Text('AIと考える'),
        actions: [
          IconButton(
            key: const Key('guided-settings'),
            tooltip: 'AIの設定',
            icon: const Icon(Icons.tune),
            onPressed: g.ready ? () => showGuidedSettings(context, g) : null,
          ),
          // 保存の途中は閉じられない（PopScope）ので、押せない見た目にする。
          IconButton(
            key: const Key('guided-page-close'),
            tooltip: '閉じる',
            icon: const Icon(Icons.close),
            onPressed: g.saving ? null : () => Navigator.maybePop(context),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: !g.ready
            ? const Center(child: CircularProgressIndicator())
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 40),
                    children: [
                      if (g.persistFailed)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: NoticeBox(
                            '途中の状態をこの端末に残せませんでした。閉じると、続きから始められないことがあります。',
                          ),
                        ),
                      ...switch (g.phase) {
                        GuidedPhase.setup => _setup(context),
                        GuidedPhase.question => _question(context),
                        GuidedPhase.summary => _summary(context),
                      },
                    ],
                  ),
                ),
              ),
      ),
    ),
  );
}
