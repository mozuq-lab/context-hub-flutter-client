import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'look/buttons.dart';
import 'look/focus_block.dart';
import 'look/look.dart';
import 'shortcuts.dart';
import 'theme.dart' show hubRadiusLarge;

/// 下の帯に置く欄（プロジェクト・期日など）。[width]は、中身が切れずに収まる幅。nullなら、電話では残りの幅いっぱいに広げる
/// （[build]に、広げて出すかを渡す）。
typedef WriteTool = ({double? width, Widget Function(bool expand) build});

/// 「書く」の面。広い画面では上のほうに浮かぶ白い箱、電話と低い窓では画面いっぱいに出す。[showDialog]で、`useSafeArea: false`を
/// 付けて開く（切り欠きやキーボードは、ここで避ける）。
///
/// 上から、書く中身[body]、書きながら見るもの[aside]、下の帯（書き方の切り替え[ways]・選ぶ欄[tools]・閉じる・主なボタン[primary]）。
/// 画面いっぱいのときは、閉じると主なボタンと切り替えを上に置く（キーボードに隠れず、親指でも届くように）。
class WriteFrame extends StatefulWidget {
  const WriteFrame({
    super.key,
    required this.name,
    this.title,
    this.ways,
    required this.body,
    this.aside,
    this.tools = const [],
    required this.onClose,
    this.closeLabel = '閉じる',
    this.primary,
    this.busy = false,
    this.onBlank,
    this.onSubmit,
    this.onEscape,
  });

  /// 読み上げの名前。
  final String name;

  /// 中身の先頭に出す題。切り替えを出すときは、切り替えが題の代わりになるので付けない。
  final String? title;

  /// 書き方の切り替え。渡される値は、幅いっぱいに広げるか。
  final Widget Function(bool expand)? ways;
  final Widget body;

  /// 中身の下に、送らずに残しておくもの（関係ありそうなメモ）。
  final Widget? aside;
  final List<WriteTool> tools;

  /// 閉じる。nullの間は押せない。
  final VoidCallback? onClose;
  final String closeLabel;

  /// 主なボタン（保存など）。
  final Widget? primary;

  /// 送っている途中か（主なボタンの隣に、回る印を出す）。
  final bool busy;

  /// 中身の下の、何もないところを押したとき（書く欄へ移る）。
  final VoidCallback? onBlank;

  /// ⌘Return（Ctrl+Enter）とEscを押したとき。
  final VoidCallback? onSubmit, onEscape;

  /// 画面いっぱいに出すか。キーボードが出ているかでは決めない（出し入れのたびに、面が替わらないように）。
  static bool isWhole(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < 600 ||
        size.height < (HubLook.of(context).touch ? 900 : 520);
  }

  @override
  State<WriteFrame> createState() => _WriteFrameState();
}

class _WriteFrameState extends State<WriteFrame> {
  /// 並べ方が替わっても（窓の大きさ・電話の向き・キーボード）、書いているところを作り直さない。
  final _body = GlobalKey(), _aside = GlobalKey();
  final _scroll = ScrollController();

  /// 書く欄に止まっていなくても（電話では、開いてすぐに止まらないことがある）、⌘ReturnとEscが届くようにする受け口。
  final _keys = FocusNode(debugLabel: 'write-keys', skipTraversal: true);

  /// 前に組み立てたときの並べ方。
  (bool, bool)? _shape;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_kept);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_kept);
    _keys.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// 止まっていた欄がなくなって（「AIと考える」を始めた・次の問いに替わった）、受け口の外の面そのものへ戻ったら、受け口へ移す。
  void _kept() {
    if (!mounted) return;
    final scope = FocusScope.of(context, createDependency: false);
    if (scope.hasPrimaryFocus) _keys.requestFocus();
  }

  /// 並べ方が替わったら、書いている行を見えるところへ送る（送る面が別のものになり、先頭に戻るため）。
  void _arranged(bool whole, bool low) {
    final before = _shape;
    _shape = (whole, low);
    if (before == null || before == _shape) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final field = primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>();
      if (field == null || !field.widget.focusNode.hasFocus) return;
      if (field.context.findAncestorStateOfType<_WriteFrameState>() != this) {
        return;
      }
      field.bringIntoView(field.textEditingValue.selection.extent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context),
        look = HubLook.of(context),
        scale = media.textScaler.scale(10) / 10,
        whole = WriteFrame.isWhole(context),
        room =
            media.size.height -
            media.padding.vertical -
            media.viewInsets.bottom,
        low = whole && room < 320 * scale;
    _arranged(whole, low);
    return CallbackShortcuts(
      bindings: {
        saveFormActivator: ?widget.onSubmit,
        const SingleActivator(LogicalKeyboardKey.escape): ?widget.onEscape,
      },
      child: Focus(
        focusNode: _keys,
        autofocus: true,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: widget.name,
          child: whole
              ? _whole(context, media, room, low)
              : _box(context, media, look),
        ),
      ),
    );
  }

  /// 題と中身。
  Widget _content(BuildContext context, EdgeInsets inset) => Padding(
    padding: inset,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.title case final title?)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Semantics(
              header: true,
              child: Text(title, style: HubLook.of(context).sectionStyle()),
            ),
          ),
        KeyedSubtree(key: _body, child: widget.body),
      ],
    ),
  );

  /// 中を送る面。Tabは、下に隠れている続きまで回ってから、その下の帯へ移る。
  Widget _scrolled(Widget child) => FocusBlock(whole: false, child: child);

  /// 下に残しておくもの。長ければ、中を送る。
  Widget _asideIn(double most, double inset) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: most),
    child: _scrolled(
      SingleChildScrollView(
        primary: false,
        padding: EdgeInsets.fromLTRB(inset, 0, inset, 8),
        child: KeyedSubtree(key: _aside, child: widget.aside!),
      ),
    ),
  );

  Widget get _close => HubLink(
    widget.closeLabel,
    key: const Key('dialog-close'),
    onPressed: widget.onClose,
  );

  List<Widget> _end(HubLook look) => [
    if (widget.busy)
      Padding(
        padding: const EdgeInsets.only(right: 12),
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2, color: look.acc),
        ),
      ),
    ?widget.primary,
  ];

  /// 広い画面の、上のほうに浮かぶ箱。
  Widget _box(BuildContext context, MediaQueryData media, HubLook look) {
    final size = media.size,
        top = math.max(
          math.min(size.height * .11, 90.0),
          media.padding.top + 12,
        ),
        bottom = math.max(media.viewInsets.bottom, media.padding.bottom) + 20,
        most = size.height - top - bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, top, 20, bottom),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(hubRadiusLarge),
              boxShadow: [
                BoxShadow(
                  color: HubLook.shade.withValues(alpha: .5),
                  blurRadius: 80,
                  spreadRadius: -20,
                  offset: const Offset(0, 30),
                ),
              ],
            ),
            child: Material(
              key: const Key('write-box'),
              color: look.card,
              borderRadius: BorderRadius.circular(hubRadiusLarge),
              clipBehavior: Clip.antiAlias,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: _blank(
                      _scrolled(
                        SingleChildScrollView(
                          key: const Key('write-scroll'),
                          controller: _scroll,
                          child: _content(
                            context,
                            const EdgeInsets.fromLTRB(32, 26, 32, 12),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (widget.aside != null) _asideIn(most * .4, 20),
                  Divider(height: 1, color: look.line),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ?widget.ways?.call(false),
                              for (final tool in widget.tools)
                                tool.build(false),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        _buttons(
                          context,
                          look,
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _close,
                              const SizedBox(width: 18),
                              ..._end(look),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 帯に並べるボタンの高さを、隣の選ぶ欄にそろえる。
  Widget _buttons(BuildContext context, HubLook look, Widget child) =>
      FilledButtonTheme(
        data: FilledButtonThemeData(
          style: FilledButtonTheme.of(context).style?.copyWith(
            minimumSize: WidgetStatePropertyAll(Size(0, look.touch ? 48 : 32)),
          ),
        ),
        child: child,
      );

  /// 何もないところを押したら、書く欄へ移る。
  Widget _blank(Widget child) => widget.onBlank == null
      ? child
      : GestureDetector(
          behavior: HitTestBehavior.translucent,
          excludeFromSemantics: true,
          onTap: widget.onBlank,
          child: child,
        );

  /// 画面いっぱいの面。[low]なら、上の帯だけを残して、ほかは一緒に送る（書く欄が、数行も見えなくならないように）。
  Widget _whole(
    BuildContext context,
    MediaQueryData media,
    double room,
    bool low,
  ) {
    final look = HubLook.of(context),
        safe = media.padding,
        width = media.size.width - safe.horizontal,
        wide = width >= 600,
        side = wide ? math.max(0.0, (width - 760) / 2) : 0.0,
        ways = widget.ways,
        turn = ways == null || wide
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: ways(true),
              ),
        inset = EdgeInsets.fromLTRB(24 + side, 12, 24 + side, 14),
        bar = widget.tools.isEmpty
            ? null
            : DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: look.line)),
                ),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16 + side, 10, 16 + side, 10),
                  child: _tools(context),
                ),
              );
    return Material(
      key: const Key('write-whole'),
      color: look.bg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          safe.left,
          safe.top,
          safe.right,
          math.max(safe.bottom, media.viewInsets.bottom),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  _close,
                  if (wide) ?ways?.call(false),
                  Row(mainAxisSize: MainAxisSize.min, children: _end(look)),
                ],
              ),
            ),
            if (!low) ?turn,
            Expanded(
              child: _blank(
                LayoutBuilder(
                  builder: (context, box) => _scrolled(
                    SingleChildScrollView(
                      key: const Key('write-scroll'),
                      controller: _scroll,
                      child: low
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                ?turn,
                                _content(context, inset),
                                if (widget.aside != null)
                                  Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 8 + side,
                                    ),
                                    child: KeyedSubtree(
                                      key: _aside,
                                      child: widget.aside!,
                                    ),
                                  ),
                                ?bar,
                              ],
                            )
                          : ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: box.maxHeight,
                              ),
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: _content(context, inset),
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            ),
            if (!low && widget.aside != null) _asideIn(room * .4, 8 + side),
            if (!low) ?bar,
          ],
        ),
      ),
    );
  }

  /// 電話の下の帯。広げる欄が狭くなりすぎるときは、それだけを上の行に出す。
  Widget _tools(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final tools = widget.tools,
          scale = MediaQuery.textScalerOf(context).scale(10) / 10,
          fixed = [
            for (final tool in tools)
              if (tool.width != null) tool,
          ],
          open = tools.length - fixed.length,
          rest = fixed.fold(
            box.maxWidth - 8 * (tools.length - 1),
            (left, tool) => left - tool.width!,
          );
      if (rest >= open * 150 * scale) {
        return Row(
          children: [
            for (final (i, tool) in tools.indexed) ...[
              if (i > 0) const SizedBox(width: 8),
              tool.width == null
                  ? Expanded(child: tool.build(true))
                  : tool.build(false),
            ],
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final tool in tools)
            if (tool.width == null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: tool.build(true),
              ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [for (final tool in fixed) tool.build(false)],
          ),
        ],
      );
    },
  );
}
