import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/controller.dart';
import '../../core/item_ops.dart';
import '../../core/people.dart' show foldName;
import '../look/look.dart';
import '../notice.dart';
import '../parts.dart';
import '../theme.dart';
import 'item_action_list.dart';

/// 一覧に出す、項目の今の内容（文面・出せる操作・反映を待っている依頼・操作に添える印の値）。
typedef ItemActionView = ({
  String title,
  List<ItemAction> actions,
  List<String> pending,
  String? Function(ItemOp op) valueOf,
});

/// 操作の一覧を開く。[anchor]（ボタンの位置）を渡すとその横の面に、渡さなければ下から出る面に出す。
/// 選んだ操作を返す（一覧の中で行ったときと、選ばずに閉じたときはnull）。
Future<ItemAction?> showItemActionPanel(
  BuildContext context, {
  required Rect? anchor,
  required WidgetBuilder builder,
}) => anchor == null
    ? showModalBottomSheet<ItemAction>(
        context: context,
        // 下のタブも覆う（ほかのダイアログと同じ）。
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        constraints: const BoxConstraints(maxWidth: 560),
        builder: (context) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .8,
          ),
          // 下のナビゲーションバー（Androidの3ボタン式など）に、最後の行を隠さない。
          child: SafeArea(top: false, child: builder(context)),
        ),
      )
    : showGeneralDialog<ItemAction>(
        context: context,
        barrierDismissible: true,
        barrierLabel: '操作の一覧を閉じる',
        barrierColor: Colors.transparent,
        transitionDuration: Duration.zero,
        pageBuilder: (context, _, _) => SafeArea(
          child: CustomSingleChildLayout(
            delegate: _BesideButton(anchor),
            child: Material(
              key: const Key('item-actions-popover'),
              elevation: 6,
              color: Theme.of(context).colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(hubRadiusLarge),
                side: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: builder(context),
            ),
          ),
        ),
      );

/// ボタンの左端にそろえて下に出す。入りきらなければ、ウインドウの中に収まるところまでずらす。
class _BesideButton extends SingleChildLayoutDelegate {
  const _BesideButton(this.anchor);
  final Rect anchor;
  static const margin = 8.0;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.min(380, constraints.maxWidth - margin * 2),
        maxHeight: math.min(560, constraints.maxHeight - margin * 2),
      );

  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
    anchor.left.clamp(
      margin,
      math.max(margin, size.width - child.width - margin),
    ),
    (anchor.bottom + 4).clamp(
      margin,
      math.max(margin, size.height - child.height - margin),
    ),
  );

  @override
  bool shouldRelayout(_BesideButton old) => old.anchor != anchor;
}

/// 項目の操作の一覧。先頭によく使う操作、続けて5つのまとまりを並べる。付いている印は、今の値を添える。
class ItemActionPanel extends StatefulWidget {
  const ItemActionPanel({
    super.key,
    required this.controller,
    required this.read,
    required this.busy,
    required this.run,
    required this.filterable,
  });
  final HubController controller;

  /// 項目の今の内容。項目が見つからなくなったらnull。
  final ItemActionView? Function() read;
  final bool Function() busy;

  /// 一覧を開いたまま操作を行う（続けて選ぶとき）。
  final Future<void> Function(ItemAction action) run;

  /// 文字での絞り込みと、矢印・Returnでの選択を出すか（Mac）。
  final bool filterable;

  @override
  State<ItemActionPanel> createState() => _ItemActionPanelState();
}

class _ItemActionPanelState extends State<ItemActionPanel> {
  final _filter = TextEditingController(), _filterFocus = FocusNode();

  /// 行の位置（矢印で選んだ行を見えるところまで送るため）と、画面に並ぶ順。
  final _rowKeys = <Key, GlobalKey>{};
  List<Key> _order = const [];

  /// 矢印で選んでいる行。開いている間に一覧が変わっても、別の操作に移らないよう鍵で覚える（なくなったら選んでいない状態に戻す）。
  Key? _selectedKey;

  /// 絞り込みの文字を変えた直後か（先頭の行を選ぶ）。
  bool _pickFirst = false;

  /// よく使う操作を選んでいるか。
  bool _choosing = false;
  bool _running = false;

  /// 続けて選んでいる間の、直前の操作の結果（画面下の案内はこの面に隠れるため、ここにも出す）。
  String? _result;

  /// その結果に付いていた操作（「取り消す」など）。
  NoticeAction? _resultAction;

  HubController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    noticeMirrors.add(_noticed);
    c.addListener(_changed);
  }

  @override
  void dispose() {
    noticeMirrors.remove(_noticed);
    c.removeListener(_changed);
    _filter.dispose();
    _filterFocus.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _noticed(
    String text,
    NoticeAction? action,
    Duration? duration,
    Future<void> closed,
  ) {
    if (!mounted) return;
    setState(() {
      _result = text;
      _resultAction = action;
    });
  }

  Future<void> _choose(ItemAction action) async {
    if (!action.enabled || _running || widget.busy()) return;
    // 別の置き場へ移す・外すなどは、項目がこの置き場からなくなる・画面が変わるので、いつも閉じてから行う。
    if (!c.itemOps.keepOpen || action.op.group == ItemOpGroup.tidy) {
      Navigator.pop(context, action);
      return;
    }
    setState(() {
      _running = true;
      _result = null;
      _resultAction = null;
    });
    try {
      await widget.run(action);
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _selectedKey = null;
          _filter.clear();
        });
        if (widget.filterable) _filterFocus.requestFocus();
      }
    }
  }

  /// 文字の揺れ（全角・半角、大文字・小文字、カタカナ・ひらがな）を吸収する。
  static String _fold(String text) => foldName(text).replaceAllMapped(
    RegExp('[ァ-ヶ]'),
    (m) => String.fromCharCode(m[0]!.codeUnitAt(0) - 0x60),
  );

  bool _matches(ItemAction action, String? value, List<String> words) {
    if (words.isEmpty) return true;
    final text = _fold(
      '${action.label} ${action.op.title} ${action.op.group.label} ${value ?? ''}',
    );
    return words.every(text.contains);
  }

  KeyEventResult _key(KeyEvent event, List<ItemAction> rows) {
    // 変換中の矢印・Returnは、日本語入力に渡す。
    if (event is KeyUpEvent ||
        rows.isEmpty ||
        (_filter.value.composing.isValid &&
            !_filter.value.composing.isCollapsed)) {
      return KeyEventResult.ignored;
    }
    final step = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      _ => 0,
    };
    if (step == 0) return KeyEventResult.ignored;
    final from = _order.indexWhere((k) => k == _selectedKey);
    setState(
      () => _selectedKey =
          _order[from < 0
              ? (step > 0 ? 0 : rows.length - 1)
              : (from + step) % rows.length],
    );
    final row = _rowKeys[_selectedKey]?.currentContext;
    if (row != null) {
      unawaited(
        Scrollable.ensureVisible(
          row,
          alignmentPolicy: step > 0
              ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
              : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), view = widget.read();
    final habits = c.itemOps;
    if (_choosing) return _chooser(theme, habits);
    final words = [
      for (final w in _fold(_filter.text).split(RegExp(r'\s+')))
        if (w.isNotEmpty) w,
    ];
    final actions = [
      for (final op in ItemOp.values)
        for (final a in view?.actions ?? const <ItemAction>[])
          if (a.op == op && _matches(a, view!.valueOf(op), words)) a,
    ];
    // 絞り込んでいる間は、同じ操作を2回並べない。
    final frequent = words.isNotEmpty
        ? const <ItemAction>[]
        : [
            for (final op in habits.frequent({for (final a in actions) a.op}))
              actions.firstWhere((a) => a.op == op),
          ];
    // 画面に並ぶ順の行（矢印で動く順）。
    final rows = [...frequent, ...actions];
    final keys = _order = [
      for (final a in frequent) Key('frequent-${a.op.id}'),
      for (final a in actions) a.key,
    ];
    if (_pickFirst) {
      _selectedKey = keys.firstOrNull;
      _pickFirst = false;
    }
    if (!keys.contains(_selectedKey)) _selectedKey = null;
    final blocked = _running || widget.busy();

    Widget row(ItemAction action, int index) {
      final value = view!.valueOf(action.op),
          key = keys[index],
          enabled = action.enabled && !blocked;
      return KeyedSubtree(
        key: _rowKeys.putIfAbsent(key, GlobalKey.new),
        child: ListTile(
          key: key,
          dense: widget.filterable,
          // 行の高さは、指で押す端末では48px、Macでは詰める。
          visualDensity: widget.filterable
              ? VisualDensity.compact
              : const VisualDensity(vertical: -2),
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          enabled: enabled,
          selected: key == _selectedKey,
          selectedTileColor: HubLook.of(context).hit,
          title: Text(action.label),
          subtitle: value == null
              ? null
              : Text(value, maxLines: 2, overflow: TextOverflow.ellipsis),
          onTap: enabled ? () => _choose(action) : null,
        ),
      );
    }

    var index = 0;
    final list = <Widget>[
      if (frequent.isNotEmpty) ...[
        _heading(theme, 'よく使う操作', const Key('item-ops-frequent')),
        for (final a in frequent) row(a, index++),
      ],
      for (final group in ItemOpGroup.values)
        if (actions.any((a) => a.op.group == group)) ...[
          _heading(theme, group.label, Key('item-ops-${group.name}')),
          for (final a in actions)
            if (a.op.group == group) row(a, index++),
        ],
      if (actions.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Text(
            view == null
                ? 'この項目は一覧から外れました。'
                : view.actions.isEmpty
                ? 'いま選べる操作はありません。'
                : '当てはまる操作がありません。',
            style: noteStyle(context),
          ),
        ),
    ];
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(20, widget.filterable ? 12 : 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  view?.title ?? '',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
              ),
              IconButton(
                key: const Key('item-actions-close'),
                tooltip: '閉じる',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
        ),
        if (view != null && view.pending.isNotEmpty)
          _line(
            '反映待ち: ${view.pending.join('・')}',
            const Key('item-actions-pending'),
          ),
        if (_result case final result?)
          Semantics(
            liveRegion: true,
            child: _line(result, const Key('item-actions-result')),
          ),
        if (_resultAction case final action?)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextButton(
                key: const Key('item-actions-result-action'),
                onPressed: _running || widget.busy()
                    ? null
                    : () {
                        setState(() => _resultAction = null);
                        action.onPressed();
                      },
                child: Text(action.label),
              ),
            ),
          ),
        if (widget.filterable)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: TextField(
              key: const Key('item-actions-filter'),
              controller: _filter,
              focusNode: _filterFocus,
              autofocus: true,
              decoration: const InputDecoration(
                isDense: true,
                hintText: '操作を絞り込む',
                prefixIcon: Icon(Icons.search, size: 18),
              ),
              onChanged: (_) => setState(() {
                _selectedKey = null;
                _pickFirst = _filter.text.trim().isNotEmpty;
              }),
              // 既定では確定で入力欄から外れるので、続けて選べるように残す。
              onEditingComplete: () {},
              onSubmitted: (_) {
                final at = keys.indexWhere((k) => k == _selectedKey);
                if (at >= 0) _choose(rows[at]);
              },
            ),
          ),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...list,
                const Divider(height: 17),
                SwitchListTile(
                  key: const Key('item-actions-keep-open'),
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  title: const Text('閉じずに続けて選ぶ'),
                  value: habits.keepOpen,
                  onChanged: c.keepItemOpsOpen,
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: TextButton(
                      key: const Key('item-actions-choose'),
                      onPressed: () => setState(() => _choosing = true),
                      child: const Text('先頭に置く操作を選ぶ'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return Semantics(
      // 開いたときに、操作の一覧であることを読み上げる。
      scopesRoute: true,
      namesRoute: true,
      explicitChildNodes: true,
      label: '項目の操作',
      child: widget.filterable
          ? Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, event) => _key(event, rows),
              child: body,
            )
          : body,
    );
  }

  /// 先頭に置く操作（固定）を選ぶ面。選ばなければ、使った回数の多い順に並ぶ。
  Widget _chooser(ThemeData theme, ItemOpHabits habits) {
    final full = habits.pinned.length >= ItemOpHabits.maxFrequent;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(20, widget.filterable ? 12 : 0, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Text('先頭に置く操作', style: theme.textTheme.titleSmall),
              ),
              TextButton(
                key: const Key('item-ops-chosen'),
                onPressed: () => setState(() => _choosing = false),
                child: const Text('一覧へ戻る'),
              ),
            ],
          ),
        ),
        _line(
          '${ItemOpHabits.maxFrequent}つまで選べます。空いたところには、この端末でよく使う操作が入ります（並びが変わるのは1日1回）。',
          null,
        ),
        Flexible(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final group in ItemOpGroup.values) ...[
                  _heading(theme, group.label, null),
                  for (final op in ItemOp.values)
                    if (op.group == group)
                      CheckboxListTile(
                        key: Key('pin-op-${op.id}'),
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        title: Text(op.title),
                        value: habits.pinned.contains(op),
                        onChanged: full && !habits.pinned.contains(op)
                            ? null
                            : (value) => c.pinItemOp(op, value ?? false),
                      ),
                ],
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _heading(ThemeData theme, String text, Key? key) => Padding(
    key: key,
    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    ),
  );

  Widget _line(String text, Key? key) => Padding(
    key: key,
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
    child: Text(text, style: noteStyle(context)),
  );
}
