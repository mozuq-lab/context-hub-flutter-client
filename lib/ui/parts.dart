import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderProxyBox, ScrollDirection;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';

import 'look/look.dart';
import 'notice_box.dart';

/// 画面の共通の部品。どの画面も同じ見出し・余白・面の作法で並べるために使う。

/// 本文の一覧の余白。
EdgeInsets pagePadding(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width;
  return width < 600
      ? const EdgeInsets.fromLTRB(16, 12, 16, 40)
      : width < hubWideWindow
      ? const EdgeInsets.fromLTRB(28, 20, 28, 56)
      : const EdgeInsets.fromLTRB(40, 32, 40, 48);
}

/// 本文の一覧の最大幅。広い画面でも行が長くなりすぎないようにする。
const pageMaxWidth = 1000.0;

/// 画面の見出し。[label]は状態など見出しの上に添える短い語、[subtitle]は1〜2行の説明（どちらも任意）。
Widget pageTitle(
  BuildContext context,
  String text, {
  String? subtitle,
  String? label,
  List<Widget> trailing = const [],
}) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(text, style: theme.textTheme.headlineSmall),
            ),
            ...trailing,
          ],
        ),
        if (subtitle != null && subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              height: 1.65,
            ),
          ),
        ],
      ],
    ),
  );
}

/// 欄の見出し。[note]は見出しの下に添える短い説明、[trailing]は見出しの右に置く小さな操作。
Widget sectionTitle(
  BuildContext context,
  String text, {
  Key? key,
  String? note,
  Color? color,
  double top = 28,
  List<Widget> trailing = const [],
}) {
  final theme = Theme.of(context);
  return Padding(
    padding: EdgeInsets.only(top: top, bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                text,
                key: key,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
            ...trailing,
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(note, style: theme.textTheme.bodySmall),
          ),
      ],
    ),
  );
}

/// 行を1枚の面にまとめる。行の間には細い線を引く。
Widget groupCard(List<Widget> rows, {Key? key}) => Card(
  key: key,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (i, row) in rows.indexed) ...[
        if (i > 0) const Divider(indent: 16, endIndent: 16),
        row,
      ],
    ],
  ),
);

/// 項目に添える小さな注記（AI自己報告・未検証など）。[problem]は確かめが要る問題で、赤で示す。
Widget entryNote(BuildContext context, String text, {bool problem = false}) {
  final scheme = Theme.of(context).colorScheme;
  final color = problem ? scheme.error : scheme.onSurfaceVariant;
  return Padding(
    padding: const EdgeInsets.only(top: 2),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          problem ? Icons.error_outline : Icons.info_outline,
          size: 13,
          color: color,
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(text, style: TextStyle(fontSize: 12, color: color)),
        ),
      ],
    ),
  );
}

/// 注記のうち、確かめが要る問題ではなく、性質を示すだけのもの（控えめに出す）。
const softEntryNotes = {'AI自己報告・未検証', 'プロジェクトとの関連は候補です'};

/// 一覧が空のときの一言。本文より控えめに出す。
Widget emptyText(BuildContext context, String text, {Key? key}) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Text(
    text,
    key: key,
    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  ),
);

/// 行の小さな状態（「反映待ち」など）。
Widget statusText(BuildContext context, String text, {Key? key}) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
  child: Text(
    text,
    key: key,
    style: Theme.of(context).textTheme.bodySmall,
  ),
);

/// 見出しの下や記録の下に置く枠付きボタンの、一回り小さい形。
ButtonStyle compactOutlinedStyle(BuildContext context) => OutlinedButton.styleFrom(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  minimumSize: const Size(0, 38),
  textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
    fontSize: 13.5,
    fontWeight: FontWeight.w500,
  ),
);

/// 出典・根拠のメモへの小さなリンク。本文の下に、本文より控えめに並べる。
Widget sourceLink(
  BuildContext context, {
  Key? key,
  IconData icon = Icons.article_outlined,
  required String label,
  required VoidCallback? onPressed,
}) {
  final theme = Theme.of(context);
  return TextButton.icon(
    key: key,
    style: TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      minimumSize: const Size(0, 32),
      textStyle: theme.textTheme.bodySmall,
      foregroundColor: theme.colorScheme.onSurfaceVariant,
      iconColor: theme.colorScheme.onSurfaceVariant,
    ),
    onPressed: onPressed,
    icon: Icon(icon, size: 14),
    label: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    ),
  );
}

/// 本文とその下の操作を持つ行を、1枚の面の中に縦に並べる。行の間に細い線を引き、上下に同じ余白を取る。
/// 線がないと、ある行の操作が次の行の上に付いているように見えるため。
List<Widget> dividedRows(Iterable<Widget> rows, {double gap = 12}) => [
  for (final (i, row) in rows.indexed) ...[
    if (i > 0) const Divider(height: 1),
    Padding(
      // 行の鍵をこの包みにも付け、行が増減しても隣の行と取り違えないようにする。
      key: row.key == null ? null : ValueKey(row.key),
      padding: EdgeInsets.symmetric(vertical: gap),
      child: row,
    ),
  ],
];

/// 項目の行に並べる操作（完了・今日やる・却下など）。文字を本文の色にし、印だけを藍にして、行が続いても目立ちすぎないようにする。
Widget rowActions(BuildContext context, Widget child) {
  final theme = Theme.of(context);
  final base = TextButtonTheme.of(context).style ?? const ButtonStyle();
  return TextButtonTheme(
    data: TextButtonThemeData(
      style: base.copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? theme.colorScheme.onSurface.withValues(alpha: .38)
              : theme.colorScheme.onSurface,
        ),
      ),
    ),
    child: child,
  );
}

// ---- フォームとダイアログ ----

/// フォームの欄と欄の間の余白。欄どうしがくっついて見えないよう、どのフォームでもこの間を空ける。
const fieldGap = SizedBox(height: 20);

/// フォームの欄の見出し。入力欄の枠の外に置く選択肢の組（札・切り替え）や、フォームの中の小さなまとまりの上に付ける。
Widget fieldLabel(BuildContext context, String text, {Key? key}) {
  final theme = Theme.of(context);
  return Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      key: key,
      style: theme.textTheme.labelLarge?.copyWith(
        fontSize: 13,
        color: theme.colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

/// 補足の説明の文字（薄い色の小さな文字）。画面やダイアログの説明文をこの1つにそろえる。
TextStyle? noteStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.6);

/// フォームの補足の説明。欄の下や、保存の前に知らせることに使う。
Widget fieldNote(
  BuildContext context,
  String text, {
  Key? key,
  double top = 6,
}) => Padding(
  padding: EdgeInsets.only(top: top),
  child: Text(text, key: key, style: noteStyle(context)),
);

/// フォームの中のチェック欄・切り替え欄（CheckboxListTile・SwitchListTile）の詰め具合。
/// 既定のままだと、印と文字の間が広く空き、フォームのほかの欄より一段内側に見える。
const formTileDensity = VisualDensity(horizontal: -2, vertical: -2);

/// フォームの中のチェック欄の、印と文字の間。
const formTileGap = 10.0;

/// フォームの中のチェック欄の題名の文字（ほかの欄の文字とそろえる）。
TextStyle? formTileTitle(BuildContext context) => Theme.of(
  context,
).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500);

/// 選択欄（DropdownButtonFormField）の選んだ値の文字。既定（titleMedium）だと太く大きく、入力欄の文字とそろわない。
TextStyle? fieldTextStyle(BuildContext context) =>
    Theme.of(context).textTheme.bodyLarge;

/// ダイアログの本文のスクロール。上下にまだ続きがあるときは、題名・ボタンとの境に細い線を引き、
/// 欄が途中で切れているのではなく続いていることが分かるようにする。入力欄の枠が切れないよう、上下を少し空ける。
class DialogScroll extends StatefulWidget {
  const DialogScroll({super.key, required this.child});
  final Widget child;
  @override
  State<DialogScroll> createState() => _DialogScrollState();
}

class _DialogScrollState extends State<DialogScroll> {
  final _scroll = ScrollController();
  _HubAlertDialogState? _dialog;
  bool _above = false, _below = false;

  @override
  void initState() {
    super.initState();
    _dialog = context.findAncestorStateOfType<_HubAlertDialogState>()
      ?.._body = this;
  }

  @override
  void dispose() {
    if (_dialog?._body == this) _dialog!._body = null;
    _scroll.dispose();
    super.dispose();
  }

  bool _update(ScrollMetrics m, int depth) {
    // 本文の中の複数行の入力欄も自分のスクロールを持つので、本文そのもの（深さ0）だけを見る。
    if (depth != 0) return false;
    final above = m.pixels > m.minScrollExtent + .5,
        below = m.pixels < m.maxScrollExtent - .5;
    if (above != _above || below != _below) {
      void line() {
        if (!mounted) return;
        setState(() {
          _above = above;
          _below = below;
        });
      }

      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        WidgetsBinding.instance.addPostFrameCallback((_) => line());
      } else {
        line();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
        note = context.dependOnInheritedWidgetOfExactType<FormNote>();
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _update(n.metrics, n.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _update(n.metrics, n.depth),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            border: Border(
              top: _above ? line : BorderSide.none,
              bottom: _below ? line : BorderSide.none,
            ),
          ),
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: note?.text == null
                ? widget.child
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      NoticeBox(
                        note!.text!,
                        key: const Key('form-note'),
                        error: note.late,
                        live: true,
                      ),
                      const SizedBox(height: 16),
                      widget.child,
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// ダイアログの右上の閉じる（×）ボタン。押したときは、そのダイアログの「やめる」「閉じる」などと同じことをする。
/// [onPressed]には、その取り消しのボタンと同じ処理を渡す（保存の途中などで取り消せないときは null にして、一緒に押せなくする）。
/// 閉じるときは、ダイアログを開いたページの context ではなく、ダイアログ自身の context で pop すること
/// （本文の領域は入れ子の Navigator なので、ページの context だと後ろのページを閉じてしまう）。
class DialogCloseButton extends StatelessWidget {
  const DialogCloseButton({super.key, required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('dialog-close'),
    tooltip: '閉じる',
    icon: const Icon(Icons.close),
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    onPressed: onPressed,
  );
}

/// 閉じるボタンを右上に置くダイアログの、題名のまわりの余白。右と上は、ボタン自身の余白の分だけ詰める。
const closableTitlePadding = EdgeInsets.fromLTRB(24, 16, 12, 0);

/// 題名の右に閉じる（×）ボタンを並べる。[closableTitlePadding]と組にして使う。
/// 題名が長いときは折り返し、ボタンは1行目の高さにそろえたまま右上に残す。
Widget closableTitle(Widget title, VoidCallback? onClose) => Builder(
  builder: (context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        // ボタンの中ほどに、題名の1行目（高さ約28）がくるようにする。ボタンの高さは、
        // 押せる範囲を広げる端末（Android）では48、そうでなければ40。
        child: Padding(
          padding: EdgeInsets.only(
            top:
                Theme.of(context).materialTapTargetSize ==
                    MaterialTapTargetSize.padded
                ? 10
                : 6,
          ),
          child: title,
        ),
      ),
      const SizedBox(width: 8),
      DialogCloseButton(onPressed: onClose),
    ],
  ),
);

/// 右上に閉じる（×）ボタンのある AlertDialog。アプリのダイアログはすべてこれで開く
/// （SimpleDialog は題名に[closableTitle]を使う。全画面のダイアログは AppBar の右端に CloseButton を置く）。
/// [onClose]には、[actions]の中の「やめる」「閉じる」などと同じ処理を渡す（[DialogCloseButton]を参照）。nullの間（保存の途中など）は、
/// 枠の外を押しても、端末の「戻る」でも閉じない（閉じると、失敗を伝えるところがなくなる）。
/// Flutter 標準の日付選択（showDatePicker）とライセンスの画面（showLicensePage）は作りを変えられないので、
/// それぞれの「やめる」・戻るボタンのままにしている。
///
/// 使える高さが足りないとき（横向きの電話でキーボードを出したときや、大きな文字で題が長いとき、狭い幅でボタンが縦に積まれた
/// とき）は、題とボタンだけで面がいっぱいになり、書く欄が見えなくなる。そのときは、題も本文と一緒に送り、外側の余白を詰める
/// （何をするかは題の終わりに書いてあるので、長くても題は切らない）。
///
/// 本文は、短い文でも[DialogScroll]に入れる（低い画面や大きな文字では、入りきらない文が、送れないまま切れてしまう）。
///
/// 本文の欄に書いたことがあれば、×・端末の「戻る」・枠の外で閉じるときは、消してよいかを先に聞く（「やめる」は、そのまま閉じる）。
/// [FormNote]の中では、送れなかった訳などを、本文の先頭に出す。
class HubAlertDialog extends StatefulWidget {
  const HubAlertDialog({
    super.key,
    required this.title,
    required this.onClose,
    this.content,
    this.actions,
    this.step,
    this.asks = true,
    this.edited = false,
  });
  final Widget title;
  final VoidCallback? onClose;
  final Widget? content;
  final List<Widget>? actions;

  /// 同じ面の中で次の段へ進むとき（選んでから確かめるなど）の、いまの段。替わったら、題と本文の先頭から見せる。
  final Object? step;

  /// 書いたことがあるときに、聞いてから閉じるか。文をほかで残している面と、探す言葉しか書かない面ではfalse。
  final bool asks;

  /// 書いたことが、この面の書く欄のほかにもあるか（別の画面で書いて並べた、節目の名前など）。
  final bool edited;

  /// 2行までの題と、1段のボタンを残したまま、書く欄も見せられる高さ（文字が標準の大きさのとき）。
  static const _room = 360.0;

  @override
  State<HubAlertDialog> createState() => _HubAlertDialogState();
}

class _HubAlertDialogState extends State<HubAlertDialog> {
  /// 使える高さが変わって並べ方を替えても、本文（書きかけや、文字を入れているところ）を作り直さない。
  /// （中の送る面は、外に送る面があるかで作りが変わるので、いつも外にないものとして作らせる）
  final _content = GlobalKey();

  /// 題も本文と一緒に送っているか。
  bool _together = false;

  /// 次の段へ進んだところか（前の段で見ていたところは、もう関係がない）。
  bool _stepped = false;

  /// 送る本文。送らない短い本文（1つの文だけなど）ならnull。
  _DialogScrollState? _body;

  /// 本文の、見えている高さ。
  double? _height;

  /// 並べ直す前に、文字を入れている欄の、書いている行が見えていたか（次に並べ終わった後も、見せておくか）。
  bool _writing = false;

  /// 文字を入れるところになってから、書いている行が一度は見えた欄。
  EditableTextState? _seen;

  /// ボタンも本文と一緒に送っているか（ボタンを下に残すと、書いている1行も入らないほど低いとき）。
  bool _low = false;

  /// ボタンの並びと、下に残したときの高さ、幅が足りずに縦に積まれたときの2段目からの高さ。並べ終わらないと分からないので、測って
  /// から並べ直す。
  final _buttons = GlobalKey();
  double _bar = 0, _stacked = 0;

  /// 開いたときに、書く欄に入っていた文。
  Set<String> _first = const {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _first = {..._texts});
  }

  /// 本文の中の書く欄に、いま入っている文。
  List<String> get _texts {
    final found = <String>[];
    void visit(Element e) {
      if (e case StatefulElement(state: final EditableTextState field)) {
        if (!field.widget.readOnly) found.add(field.widget.controller.text);
      } else {
        e.visitChildren(visit);
      }
    }

    if (_body case final body? when body.mounted) {
      body.context.visitChildElements(visit);
    }
    return found;
  }

  /// 閉じると消える、書いたことがあるか。日付と数だけの欄は、入れ直せるので数えない。欄を外した・並べ替えただけで、開いたときの文しか
  /// なければ、書いていない。戻した書きかけは、変えていなくても数える。
  bool get _written {
    if (widget.edited) return true;
    final kept = context.getInheritedWidgetOfExactType<FormNote>() != null;
    return _texts.any(
      (text) => _words.hasMatch(text) && (kept || !_first.contains(text)),
    );
  }

  static final _words = RegExp(r'[^\s\d.,:/+-]');

  /// ×・端末の「戻る」・枠の外・Escで閉じる。
  Future<void> _leave() async {
    if (widget.onClose == null) return;
    if (_written && !await askToLoseWriting(context)) return;
    if (mounted) widget.onClose?.call();
  }

  @override
  void didUpdateWidget(HubAlertDialog old) {
    super.didUpdateWidget(old);
    if (old.step == widget.step) return;
    _stepped = true;
    _show(null);
  }

  /// いま本文を送っている面と、その面の中での本文の先頭。
  (ScrollPosition, double)? get _scroll {
    final body = _body;
    if (body == null) return null;
    if (!_together) {
      return body._scroll.hasClients ? (body._scroll.position, 0) : null;
    }
    final position = Scrollable.maybeOf(body.context)?.position,
        box = body.context.findRenderObject(),
        viewport = RenderAbstractViewport.maybeOf(box);
    return position == null || box == null || viewport == null
        ? null
        : (position, viewport.getOffsetToReveal(box, 0).offset);
  }

  /// 次に並べ終わったら、本文の[place]（先頭からの距離）を、送る面の上の端に見せる。nullなら、題から見せる。
  void _show(double? place) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scroll case (final position, final top)?) {
          final to = place == null ? 0.0 : top + place;
          position.jumpTo(
            to.clamp(position.minScrollExtent, position.maxScrollExtent),
          );
        }
      });

  /// 題も一緒に送る形と、題を上に残す形を替える。見ていたところは、そのままにする。
  void _arrange(bool together) {
    if (together == _together) return;
    final at = _stepped ? null : _scroll,
        seen = at == null ? 0.0 : at.$1.pixels - at.$2;
    _together = together;
    // 送る面が別のものになるので、見えていた高さとは比べられない。いつも、変わったものとして扱う。
    _height = double.infinity;
    if (seen > 0) _show(seen);
  }

  /// この面の中で、文字を入れている欄。
  EditableTextState? get _field {
    final text = primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    return text?.context.findAncestorStateOfType<_HubAlertDialogState>() == this
        ? text
        : null;
  }

  /// 文字を入れている欄を、並べ直した後も見せておくか。入れるところになったばかりの欄は、見えるところまで自分で送っている途中
  /// なので、まだ見えていなくても見せる（開いてすぐに、キーボードが出たときなど）。
  bool _follow() {
    final text = _field, shown = _fieldShown, fresh = text != _seen;
    if (text == null || shown) _seen = text;
    return text != null && (shown || fresh);
  }

  /// 文字を入れている欄の、書いている行が、いま見えているか。
  bool get _fieldShown {
    final text = _field, line = text?.renderEditable;
    if (text == null || line == null) return false;
    // 題も一緒に送る形では、本文の全部の高さがある中の送る面ではなく、外の送る面で見る。
    final view = RenderAbstractViewport.maybeOf(
      _together ? _content.currentContext?.findRenderObject() : line,
    );
    // 送る面の外にある欄（「使い方を探す」「タグで絞り込む」の、探す言葉）は、いつも見えている。本文を下へ送って読んでいるときは、
    // 書いているのではないものとして扱う。
    if (view == null) return (_scroll?.$1.pixels ?? 0) < 1;
    if (view is! RenderBox) return false;
    final box = view as RenderBox,
        at = MatrixUtils.transformRect(
          line.getTransformTo(box),
          line.getLocalRectForCaret(text.textEditingValue.selection.extent),
        );
    // 1行も入らないほど低い間（回した直後の1コマなど）は、見えていたかが分からない。その前に見たときのままにする。
    if (box.size.height < at.height) return _writing;
    // 端で少し切れているだけなら、離れて読んでいるのではない。
    return at.center.dy > 0 && at.center.dy < box.size.height;
  }

  /// 下に残したボタンの並びの高さを測り、変わっていたら並べ直す。本文と一緒に送っている間は測らない（余白が違い、積まれ方が
  /// 変わるので、その高さで決めると、2つの並べ方を行き来し続けることがある）。
  void _measure() {
    final bar = _buttons.currentContext?.findRenderObject();
    if (!mounted || _low || bar is! RenderBox) return;
    var row = 0.0;
    bar.visitChildren(
      (button) => row = math.max(row, (button as RenderBox).size.height),
    );
    final all = bar.size.height, stacked = all - row;
    if ((all - _bar).abs() < .5 && (stacked - _stacked).abs() < .5) return;
    setState(() {
      _bar = all;
      _stacked = stacked;
    });
  }

  /// 題の、3行目からの高さ（題は、どのダイアログも文字だけ）。
  double _titleOver(BuildContext context, EdgeInsets inset) {
    final title = widget.title;
    if (title is! Text || title.data == null) return 0;
    final theme = Theme.of(context),
        button = theme.materialTapTargetSize == MaterialTapTargetSize.padded
            ? 48
            : 40;
    final painter =
        TextPainter(
          text: TextSpan(
            text: title.data,
            style:
                theme.dialogTheme.titleTextStyle ??
                theme.textTheme.headlineSmall,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout(
          maxWidth: math.max(
            0,
            MediaQuery.sizeOf(context).width -
                inset.horizontal -
                closableTitlePadding.horizontal -
                8 -
                button,
          ),
        );
    final over = painter
        .computeLineMetrics()
        .skip(2)
        .fold(0.0, (sum, line) => sum + line.height);
    painter.dispose();
    return over;
  }

  bool _notified(Notification n) {
    // 自分で送って読み始めたら、次に並べ直すまで、書いているのではないものとして扱う（本文が伸び縮みしても、欄まで戻さない）。
    if (n is UserScrollNotification && n.direction != ScrollDirection.idle) {
      _writing = false;
      _seen = _field;
    }
    return n is ScrollMetricsNotification && _keepField(n);
  }

  /// 本文の見えている高さが変わったら、文字を入れている欄を、見えるところまで送る。書いている行が見えていなかったら（欄から
  /// 離れて、ほかを読んでいるなら）、動かさない。
  ///
  /// キーボードが出たときは、欄も自分で送るが、面はその後で少しずつ低くなるので、欄が下に隠れたままになる。高くなったときは、
  /// 低い間は入りきらなかった欄の、残りも見せる。
  bool _keepField(ScrollMetricsNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final before = _height,
        now = _height = n.metrics.viewportDimension,
        text = _field;
    if (!_writing || text == null || before == null) return false;
    if (now != before) {
      final field =
          text.context.findAncestorStateOfType<State<TextField>>()?.context ??
          text.context;
      if (field.findRenderObject() case final RenderBox box) {
        final whole = (Offset.zero & box.size).inflate(8);
        if (now < before || now >= whole.height) box.showOnScreen(rect: whole);
      }
    }
    text.bringIntoView(text.textEditingValue.selection.extent);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        height =
            MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).vertical -
            // ダイアログは、時計や切り欠きを避けて開く（ここより上で避けるので、`MediaQuery`の余白は、もう0になっている）。
            MediaQueryData.fromView(View.of(context)).padding.vertical,
        inset =
            DialogTheme.of(context).insetPadding ??
            const EdgeInsets.symmetric(horizontal: 40, vertical: 24);
    _writing = _follow() && !_stepped;
    _arrange(
      height <
          HubAlertDialog._room * scale + _titleOver(context, inset) + _stacked,
    );
    _stepped = false;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final content = widget.content == null
        ? null
        : PrimaryScrollController.none(key: _content, child: widget.content!);
    // 高さを測るために、ここで並べる（並べ方は、`AlertDialog`に任せたときと同じ）。
    final bar = widget.actions == null
        ? null
        : OverflowBar(
            key: _buttons,
            alignment: MainAxisAlignment.end,
            spacing: 8,
            overflowAlignment: OverflowBarAlignment.end,
            children: widget.actions!,
          );
    // 小さな横向きの電話でキーボードを出し、大きな文字で、ボタンが縦に積まれたときなど。
    _low =
        _together &&
        content != null &&
        bar != null &&
        height - 24 - _bar < 48 * scale;
    return PopScope(
      canPop: !widget.asks && widget.onClose != null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && widget.asks) _leave();
      },
      child: NotificationListener<Notification>(
        onNotification: _notified,
        child: AlertDialog(
          scrollable: _together,
          insetPadding: _together ? inset.copyWith(top: 8, bottom: 8) : null,
          titlePadding: closableTitlePadding,
          title: closableTitle(
            widget.title,
            widget.asks && widget.onClose != null ? _leave : widget.onClose,
          ),
          content: content == null
              ? null
              : _UnmeasuredHeight(
                  child: _low
                      ? Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [content, const SizedBox(height: 16), bar!],
                        )
                      : content,
                ),
          actionsPadding: _together
              ? const EdgeInsets.fromLTRB(24, 0, 24, 8)
              : null,
          actions: _low || bar == null ? null : [bar],
        ),
      ),
    );
  }
}

/// 書く欄のあるダイアログ（[HubAlertDialog]）を、前に書いた内容を入れて開くことと、本文の先頭に出す知らせ（送れなかった訳・前に書いた
/// 内容を戻したこと）を渡す。
class FormNote extends InheritedWidget {
  const FormNote(
    this.text, {
    super.key,
    this.late = false,
    required super.child,
  });

  /// 知らせがなければnull。
  final String? text;

  /// 手当ての要ること（送れなかった訳）か。
  final bool late;

  @override
  bool updateShouldNotify(FormNote old) => text != old.text || late != old.late;
}

/// 閉じると、書いたことが消える。消してよいかを聞く。[note]は、その訳。
Future<bool> askToLoseWriting(
  BuildContext context, {
  String note = '閉じると、書いたことは残りません。',
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => HubAlertDialog(
        title: const Text('書いたことを消して、閉じますか?'),
        onClose: () => Navigator.pop(context, false),
        content: SizedBox(width: 440, child: DialogScroll(child: Text(note))),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('続きを書く'),
          ),
          FilledButton(
            key: const Key('write-lose'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('消して閉じる'),
          ),
        ],
      ),
    ) ==
    true;

/// 「並べる前に、中身の高さを教えて」と聞かれたら、中身に聞かずに0と答える箱。
///
/// 題と本文を一緒に送る形の AlertDialog は、面の幅を決めるときに、本文の高さも先に聞く。中に、並べる前には高さを答えられない
/// 部品（選択肢の並び`SegmentedButton`・`LayoutBuilder`など）があると、面が描けず、閉じるボタンもない白い面だけになる。
/// 聞かれる高さは、幅を決めるのには使われない（本文の幅は、中身が自分で決めている）。
class _UnmeasuredHeight extends SingleChildRenderObjectWidget {
  const _UnmeasuredHeight({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderUnmeasuredHeight();
}

class _RenderUnmeasuredHeight extends RenderProxyBox {
  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;
}

/// 入力欄の長さを本体と同じ数え方（UTF-16の単位、絵文字は2）で[max]までに抑える。
/// TextFieldのmaxLengthは見た目の文字で数えるため、絵文字を含むと本体の上限を超えて入力できてしまう。
/// 変換中（IMEの未確定）は抑えず、確定した時に切る。保存の前の確かめは各画面で行う。
class Utf16LengthLimit extends TextInputFormatter {
  Utf16LengthLimit(this.max);
  final int max;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = newValue.text;
    if (text.length <= max || newValue.composing.isValid) return newValue;
    // 上限に達した本文の途中へ打ったときは、末尾を黙って消さずに入力を受け付けない（maxLengthと同じ）。
    if (oldValue.text.length >= max && oldValue.selection.isCollapsed) {
      return oldValue;
    }
    // サロゲートペアの途中では切らない。
    final end = (text.codeUnitAt(max - 1) & 0xFC00) == 0xD800 ? max - 1 : max;
    final cut = text.substring(0, end);
    return TextEditingValue(
      text: cut,
      selection: TextSelection.collapsed(
        offset: newValue.selection.extentOffset.clamp(0, cut.length),
      ),
    );
  }
}

/// [Utf16LengthLimit]と組にする文字数の表示（今の長さ/上限、UTF-16の単位）。
InputCounterWidgetBuilder utf16Counter(TextEditingController controller, int max) =>
    (context, {required currentLength, required isFocused, maxLength}) =>
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final theme = Theme.of(context);
            return Text(
              '${controller.text.length}/$max',
              style: theme.textTheme.bodySmall?.copyWith(
                color: controller.text.length > max
                    ? theme.colorScheme.error
                    : null,
              ),
            );
          },
        );
