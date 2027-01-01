import 'package:flutter/material.dart';

import 'focus_block.dart';
import 'icons.dart';
import 'look.dart';
import 'marks.dart';
import 'phrase_text.dart';
import 'tap.dart';

/// 行の、プロジェクトと日付の置き方。
enum HubRowShape {
  /// 右に2列（プロジェクト・日付）を並べる。広い画面。
  columns,

  /// 文の下に、小さく並べる。幅が狭いときと、文字を大きくしたとき。
  below,

  /// プロジェクトは文の下に小さく、日付は右に置く。指で押す端末。
  side;

  /// 行の幅[width]と、文字の大きさ[scaler]に合う置き方。
  static HubRowShape fit(
    double width,
    TextScaler scaler, {
    required bool touch,
  }) {
    final scale = scaler.scale(10) / 10;
    if (touch) return width >= 290 * scale ? side : below;
    return width >= 540 * scale ? columns : below;
  }
}

/// 重ねたとき（キーボードでは行を選んだとき）だけ、行の右に出す操作。指で押す端末では、マウスをつないでいても出さない
/// （日付のない行に空けておく場所がなく、文の終わりを隠すため。同じ操作は、行を押した先にある）。
typedef HubRowQuick = ({
  Key? key,
  HubIcons icon,
  String label,
  VoidCallback? onPressed,
});

/// やること・決めることの1行。左に印、中ほどに文と添える小さな1行、右にプロジェクトと日付を置く。
///
/// 行の地は、本文の左右に少しはみ出して描く（[overhang]。文字の頭を見出しにそろえるため）。
class HubRow extends StatefulWidget {
  const HubRow({
    super.key,
    required this.mark,
    required this.text,
    required this.onTap,
    required this.semanticLabel,
    this.shape = HubRowShape.side,
    this.lines,
    this.project,
    this.when,
    this.wideWhen = false,
    this.late = false,
    this.due,
    this.note,
    this.fresh = false,
    this.picked = false,
    this.memo,
    this.memoOwn = true,
    this.sent = false,
    this.struck = false,
    this.selected = false,
    this.checked,
    this.quick,
    this.end,
    this.large = false,
    this.below,
    this.focusNode,
  });

  /// 左の印（[RingButton]など。大きさは[HubLook.ringBox]）。
  final Widget mark;
  final String text;
  final VoidCallback? onTap;

  /// 行を押す部分の読み上げ（文に続けて、状態・プロジェクト・日付を並べる）。
  final String semanticLabel;
  final HubRowShape shape;

  /// 文を何行まで出すか。渡さなければ全部出す。
  final int? lines;
  final String? project, when;

  /// 日付の列を広く取るか（「田中・3日前から」のように長いとき）。
  final bool wideWhen;

  /// 期日が過ぎたもの（日付を朱で示す）。
  final bool late;

  /// 日付の列をほかの語（「田中・3日前から」など）に使っている行の期日。文の下に添える。
  final ({String text, bool late})? due;

  /// 文の下に添える小さな1行。
  final String? note;

  /// 前に見てから増えた行と、今日やることに選んでいる行。
  final bool fresh, picked;

  /// もとのメモの頭。[memoOwn]なら自分の書いた文として示す。
  final String? memo;
  final bool memoOwn;

  /// 送った依頼が、まだ反映されていないか。
  final bool sent;

  /// 片付ける報告を送ったか（文に線を引く）。
  final bool struck;

  /// 右の欄（下から出る面）に中身を出している行か。
  final bool selected;

  /// まとめて選ぶ行で、選んでいるか（ほかの行ではnull）。
  final bool? checked;
  final HubRowQuick? quick;

  /// 右端に、いつも出しておくボタンなど。
  final Widget? end;

  /// 文を大きく出すか（今日やること）。
  final bool large;

  /// 行の下に続ける部品。
  final Widget? below;

  /// 行の文に止まるためのフォーカス。渡さなければ、行の中で持つ。
  final FocusNode? focusNode;

  /// 行の地を、本文の左右にはみ出させる幅。印の左端が、見出しの文字の頭にそろう。
  static double overhang(HubLook look) => look.touch ? 14 : 10;

  /// 行の地の左端から、文の頭までの幅。行の下に続けるものを、文の頭にそろえるのに使う。
  static double textInset(HubLook look) => look.touch ? 48 : 42;

  @override
  State<HubRow> createState() => _HubRowState();
}

/// 前に見てから増えたことを示す印。
class FreshMark extends StatelessWidget {
  const FreshMark({super.key});

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context);
    return Text(
      'NEW',
      key: const Key('new-entry'),
      style: look.noteStyle.copyWith(
        color: look.acc,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _HubRowState extends State<HubRow> {
  bool hovered = false, inside = false;

  /// 止まっている[HubRow.focusNode]を付け替えられても（行が別のまとまりへ移るときなど）、Flutterは知らせないので、受け取ったときに
  /// 確かめる。
  late bool focused = widget.focusNode?.hasFocus ?? false;
  FocusNode? _own;
  FocusNode get _line => widget.focusNode ?? (_own ??= FocusNode());

  @override
  void didUpdateWidget(HubRow old) {
    super.didUpdateWidget(old);
    if (old.focusNode != widget.focusNode) focused = _line.hasFocus;
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = HubLook.of(context),
        w = widget,
        scale = MediaQuery.textScalerOf(context).scale(10) / 10,
        quick =
            w.quick != null &&
            !look.touch &&
            (hovered || inside && keyboardMoves);
    final number = look.numberStyle.copyWith(
      color: w.late ? look.shu : look.sub,
    );
    final columns = w.shape == HubRowShape.columns,
        below = w.shape == HubRowShape.below,
            // 右端にボタンを出している狭い行では、日付を右に置くと文の幅が足りなくなるので、文の下に添える。
            under =
            below || w.shape == HubRowShape.side && w.end != null;
    // 日付の列がない置き方では、重ねて出す操作を印だけにして、文の右に場所を空けておく（文の終わりを隠さないように）。
    final reserve = below && w.quick != null && !look.touch;
    // 文の下に、小さく添えるもの。
    final small = [
      if (w.fresh) const FreshMark(),
      if (w.picked)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HubIcon(HubIcons.sun, size: 14, color: look.acc),
            const SizedBox(width: 4),
            Flexible(child: Text('今日', style: look.noteStyle)),
          ],
        ),
      if (w.due case final due?)
        Text(
          due.text,
          style: look.numberStyle.copyWith(
            color: due.late ? look.shu : look.sub,
          ),
        ),
      if ([?w.note, if (!columns) ?w.project].join('・') case final line
          when line.isNotEmpty)
        Text(line, style: look.noteStyle),
      if (under && w.when != null) Text(w.when!, style: number),
    ];
    final style = w.large
        ? look.rowStyle.copyWith(fontSize: look.large, height: 27 / 17)
        : look.rowStyle;
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        PhraseText(
          w.text,
          maxLines: w.lines,
          overflow: w.lines == null ? null : TextOverflow.ellipsis,
          style: w.struck
              ? style.copyWith(
                  color: look.mute,
                  decoration: TextDecoration.lineThrough,
                  decorationColor: look.ring,
                )
              : style,
        ),
        if (small.isNotEmpty)
          Wrap(
            spacing: 10,
            // 2行の語に添えるときは、日付を最後の行にそろえる。
            crossAxisAlignment: w.note?.contains('\n') ?? false
                ? WrapCrossAlignment.end
                : WrapCrossAlignment.center,
            children: small,
          ),
        if (w.memo != null)
          Text(
            w.memo!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: (w.memoOwn ? look.ownStyle(look.body) : look.bodyStyle)
                .copyWith(color: look.sub, height: 1.6),
          ),
      ],
    );
    // 反映待ちの印は、日付の左に添える（行の右に足すと、右の列の位置がほかの行とずれる）。
    Widget? when({bool date = true}) {
      final day = date ? w.when : null;
      if (day == null && !w.sent) return null;
      return Opacity(
        // 重ねて「今日やる」を出している間は、同じ場所の日付を隠す。
        opacity: quick ? 0 : 1,
        child: !w.sent
            ? Text(day!, textAlign: TextAlign.end, style: number)
            : Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  // 文字の行に載せて、日付のない行でも、文の1行目と高さをそろえる。
                  Text.rich(
                    const WidgetSpan(
                      alignment: PlaceholderAlignment.middle,
                      child: PendingMark(),
                    ),
                    style: number,
                  ),
                  if (day != null) ...[
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(day, textAlign: TextAlign.end, style: number),
                    ),
                  ],
                ],
              ),
      );
    }

    final side = columns ? null : when(date: !under);
    final line = Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(child: body),
        if (columns && w.project != null) ...[
          const SizedBox(width: 12),
          SizedBox(
            width: 104 * scale,
            child: Text(
              w.project!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: look.noteStyle,
            ),
          ),
        ],
        if (columns) ...[
          const SizedBox(width: 12),
          SizedBox(width: (w.wideWhen ? 124 : 88) * scale, child: when()),
        ],
        if (side != null) ...[
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 132 * scale),
            child: side,
          ),
        ],
      ],
    );
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.only(left: look.touch ? 0 : 2),
          child: w.mark,
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                container: true,
                button: w.onTap != null,
                selected: w.selected,
                checked: w.checked,
                label: w.semanticLabel,
                child: InkWell(
                  onTap: w.onTap,
                  focusNode: _line,
                  onFocusChange: (value) => setState(() => focused = value),
                  borderRadius: BorderRadius.circular(look.r1),
                  hoverColor: Colors.transparent,
                  focusColor: Colors.transparent,
                  child: ExcludeSemantics(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: look.touch ? 48 : 36,
                      ),
                      child: Padding(
                        padding: look.touch
                            ? const EdgeInsets.fromLTRB(0, 11, 14, 11)
                            : EdgeInsets.fromLTRB(4, 5, reserve ? 38 : 10, 6),
                        child: line,
                      ),
                    ),
                  ),
                ),
              ),
              ?w.below,
            ],
          ),
        ),
        if (w.end != null)
          Padding(
            padding: EdgeInsets.only(right: look.touch ? 14 : 10),
            child: w.end,
          ),
      ],
    );
    final radius = Radius.circular(look.r1);
    final whole = MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (value) => setState(() => inside = value),
        child: ClipRRect(
          borderRadius: w.selected
              ? BorderRadius.horizontal(
                  left: const Radius.circular(3),
                  right: radius,
                )
              : BorderRadius.all(radius),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.all(radius),
              border: focused && keyboardMoves
                  ? Border.all(color: look.acc, width: 2)
                  : null,
            ),
            child: Material(
              color: w.selected || (w.checked ?? false)
                  ? look.sel
                  : hovered
                  ? look.hover
                  : Colors.transparent,
              child: Stack(
                children: [
                  row,
                  if (w.selected)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 3,
                      child: ColoredBox(color: look.acc),
                    ),
                  if (quick)
                    Positioned(
                      right: reserve ? 5 : 10,
                      top: 3,
                      child: reserve
                          ? IconButton(
                              key: w.quick!.key,
                              tooltip: w.quick!.label,
                              constraints: const BoxConstraints.tightFor(
                                width: 30,
                                height: 30,
                              ),
                              padding: EdgeInsets.zero,
                              onPressed: w.quick!.onPressed,
                              icon: HubIcon(w.quick!.icon, size: 17),
                            )
                          : OutlinedButton(
                              key: w.quick!.key,
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 30),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                backgroundColor: look.bg,
                                textStyle: look.noteStyle,
                                foregroundColor: look.ink,
                              ),
                              onPressed: w.quick!.onPressed,
                              child: Text(w.quick!.label),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return RowLine(node: _line, child: whole);
  }
}
