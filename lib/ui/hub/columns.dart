import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/phrase_text.dart';
import '../look/row.dart';
import '../shell/sync_panel.dart';
import 'hub_view.dart';

/// まん中の列に並べるときの寸法。
class ColumnFrame {
  const ColumnFrame({
    required this.wide,
    required this.roomy,
    required this.gutter,
    required this.width,
    required this.shape,
  });

  /// 右の欄を並べて出しているか（狭い画面では、下から出る面に出す）。
  final bool wide;

  /// 窓に余裕があるか（[hubRoomyWindow]以上）。
  final bool roomy;

  /// 行の地の外側に空ける、左右の余白。
  final double gutter;

  /// 本文の幅（行の地のはみ出しは含まない）。
  final double width;

  /// 行の右の列の置き方。
  final HubRowShape shape;
}

/// 一覧の左右の余白まで使うもの（横に流す日の帯と札）。流す範囲を列の幅いっぱいにして、端に見えていて押せない所を作らない。
class FullWidth extends StatelessWidget {
  const FullWidth({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// 「今日」「確認」「次の一手」の、まん中の列と右の欄。
///
/// まん中に自分のこと（やること・決めること）を1列に並べ、右の欄に、選んだ行の中身か、画面ごとの添えものを出す。
/// 狭い画面では右の欄を出さず、選んだ行の中身は下から出る面に出す（next_sheet.dart）。
extension HubColumns on HubViewState {
  /// 右の欄を並べて出す幅か。
  bool get wideWindow => MediaQuery.sizeOf(context).width >= hubWideWindow;

  /// [at]は、見ているところの名前。変わると、まん中の列を先頭から見せる（戻ったら、前に見ていたところへ戻す）。
  /// [rows]は、並べている行の名前（画面の並び順）。[top]と[bottom]は、流さずに上と下に付けておくもの。列の高さが[topRoom]に
  /// 足りないとき（横向きの電話・大きな文字など）は、下の一覧が見えなくなるので、[top]も一覧と一緒に流す。
  /// [fill]は、一覧の代わりに、列の高さいっぱいに出す1つの部品（入りきらなければ流す）。知らせも、その中に置く。
  /// [oneStop]は、一覧をまとめて1つの区画（[FocusBlock]）にするか（下に付けておく帯へ、Tabで1行ずつ送らずに移れるように）。
  /// 途中で切り替えるときは、はじめから渡す（渡さなければ、区画を置かない）。
  Widget columns({
    required String at,
    required List<String> rows,
    required List<Widget> notices,
    required List<Widget> Function(ColumnFrame frame) middle,
    required Widget Function({required bool roomy}) side,
    Widget Function(ColumnFrame frame)? top,
    double Function(ColumnFrame frame)? topRoom,
    Widget Function(ColumnFrame frame)? bottom,
    Widget Function(ColumnFrame frame, List<Widget> notices)? fill,
    bool? oneStop,
  }) {
    final window = MediaQuery.sizeOf(context).width,
        wide = window >= hubWideWindow,
        look = HubLook.of(context);
    // 画面が広がったら、下から出る面を閉じて、同じ行を右の欄に出す。狭まったら、右の欄と一緒に選んだ印も外す
    // （残すと、見えないものを閉じるだけのEscが1回要る）。
    if (closeNextSheet case final close? when wide && !sheetCovered) {
      WidgetsBinding.instance.addPostFrameCallback((_) => close());
    } else if (!wide && closeNextSheet == null) {
      nextPicked = null;
      nextPaneOpen = null;
    }
    nextDrawn(rows);
    final column = FocusColumn(
      key: nextMiddle,
      toRight: wide ? () => nextSide.currentState?.enter() : null,
      child: _middleColumn(
        at,
        notices,
        middle,
        top: top,
        topRoom: topRoom,
        bottom: bottom,
        fill: fill,
        oneStop: oneStop,
        window: window,
        wide: wide,
      ),
    );
    if (!wide) return column;
    // 上の端に時計など、右の端に切り欠きがあるときは、右の欄の地をそこまで伸ばし、中身だけを内側へ寄せる。
    final edge = MediaQuery.paddingOf(context).right;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SafeArea(
            left: false,
            right: false,
            bottom: false,
            child: column,
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: look.pane,
            border: Border(left: BorderSide(color: look.line)),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: SizedBox(
              key: const Key('next-pane'),
              width:
                  edge +
                  (window >= hubRoomyWindow
                      ? 348
                      : window >= 980
                      ? 328
                      : 316),
              child: SafeArea(
                left: false,
                bottom: false,
                child: side(roomy: window >= hubRoomyWindow),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _middleColumn(
    String at,
    List<Widget> notices,
    List<Widget> Function(ColumnFrame frame) middle, {
    required Widget Function(ColumnFrame frame)? top,
    required double Function(ColumnFrame frame)? topRoom,
    required Widget Function(ColumnFrame frame)? bottom,
    required Widget Function(ColumnFrame frame, List<Widget> notices)? fill,
    required bool? oneStop,
    required double window,
    required bool wide,
  }) => LayoutBuilder(
    builder: (context, box) {
      final look = HubLook.of(context),
          over = HubRow.overhang(look),
          roomy = window >= hubRoomyWindow,
          base = roomy
              ? const EdgeInsets.fromLTRB(40, 46, 40, 88)
              : wide
              ? const EdgeInsets.fromLTRB(28, 40, 28, 80)
              : window < 600
              ? const EdgeInsets.fromLTRB(20, 14, 20, 40)
              : const EdgeInsets.fromLTRB(28, 20, 28, 56),
          // 一覧の終わりには、画面下の案内の分を空けておき、案内が出ている間も、最後の行まで送って押せるようにする
          // （案内の高さは、文字が大きいほど行も増えるので、倍率の2乗で見積もる）。
          letters = MediaQuery.textScalerOf(context)
              .scale(1),
          end = math.max(base.bottom, 96 * letters * letters),
          side = math.max(base.left, (box.maxWidth - columnWidth) / 2),
          width = box.maxWidth - side * 2,
          frame = ColumnFrame(
            wide: wide,
            roomy: roomy,
            gutter: side - over,
            width: width,
            shape: HubRowShape.fit(
              width,
              MediaQuery.textScalerOf(context),
              touch: look.touch,
            ),
          ),
          flows = box.maxHeight < (topRoom?.call(frame) ?? 0),
          above = top?.call(frame),
          head = flows ? null : above,
          foot = bottom?.call(frame);
      final key = PageStorageKey('$nextVisit:${c.location?.handle}:$at');
      Widget page = fill != null
          ? LayoutBuilder(
              key: key,
              builder: (context, box) => SingleChildScrollView(
                // 中身が短くても、引き下げて読み直せるようにする。
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.symmetric(horizontal: side),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: _spoken(fill(frame, notices)),
                ),
              ),
            )
          : ListView(
              key: key,
              // 決まったところを見せに来たときは、遠くにあっても送れるように、下のほうまで組み立てる（近くしか組み立てないと、そこまで送る
              // [KeepInView]がまだない）。
              scrollCacheExtent: nextReveal == null || widget.page == 'recent'
                  ? null
                  : const ScrollCacheExtent.pixels(20000),
              padding: EdgeInsets.only(
                top: head == null ? base.top : 0,
                bottom: end,
              ),
              children: [
                for (final child in [
                  if (flows && above != null) nextInset(above),
                  for (final notice in notices) nextInset(notice),
                  ...middle(frame),
                ])
                  // 行は本文の左右へ少しはみ出させるので、その分だけ余白を減らす。
                  Padding(
                    key: child.key == null
                        ? null
                        : ValueKey(('next-part', child.key)),
                    padding: EdgeInsets.symmetric(
                      horizontal: child is FullWidth ? 0 : frame.gutter,
                    ),
                    child: _spoken(child),
                  ),
              ],
            );
      if (oneStop != null) page = FocusBlock(whole: oneStop, child: page);
      if (look.touch) {
        page = RefreshIndicator(
          onRefresh: () => refreshDisplay(context, c),
          child: page,
        );
      }
      if (head == null && foot == null) return page;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (head != null)
            Padding(
              padding: EdgeInsets.fromLTRB(side, base.top, side, 0),
              child: head,
            ),
          Expanded(child: page),
          // 下の帯には行を置くことがあるので、余白は一覧の行と同じにする（行でないものは、[nextInset]で包む）。
          if (foot != null)
            Padding(
              padding: EdgeInsets.only(
                left: frame.gutter,
                right: frame.gutter,
                // 下のタブがない幅では、端末の操作の帯に重ならないように空ける。
                bottom: MediaQuery.paddingOf(context).bottom,
              ),
              child: foot,
            ),
        ],
      );
    },
  );

  /// 読み上げで、中の見出し・文・欄を1つずつ読ませる。囲まないと、並びの1つ（節）が、中の文を全部つないだ名前の、
  /// 見出しとも入力欄ともつかない1つの部品になる。
  Widget _spoken(Widget child) =>
      Semantics(container: true, explicitChildNodes: true, child: child);

  /// 本文の幅の上限。長い行を目で追いやすいところで止める。
  static const columnWidth = 640.0;

  /// 行ではないもの（見出し・札など）を、本文の幅に収める。
  Widget nextInset(Widget child) => Padding(
    key: child.key == null ? null : ValueKey(('inset', child.key)),
    padding: EdgeInsets.symmetric(
      horizontal: HubRow.overhang(HubLook.of(context)),
    ),
    child: child,
  );

  /// 畳んだ欄の中の短い説明。行の文の頭にそろえる。
  Widget foldNote(String text, {Key? key}) {
    final look = HubLook.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        HubRow.textInset(look),
        0,
        HubRow.overhang(look),
        4,
      ),
      child: PhraseText(text, key: key, style: look.noteStyle),
    );
  }

  /// 絞り込みの札の並び。指で押す端末では1列に並べ、横に流す。[end]は、末尾に付ける印（横に流すときも、右の端に出しておく。
  /// 札と一緒に流すと、画面の外にあって気付けないため）。
  Widget chipStrip(
    double gutter, {
    required Key key,
    required List<Widget> chips,
    Widget? end,
  }) {
    final look = HubLook.of(context), side = gutter + HubRow.overhang(look);
    return FullWidth(
      key: PageStorageKey(('chips', key)),
      child: FocusBlock(
        child: look.touch
            ? Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      key: key,
                      scrollDirection: Axis.horizontal,
                      padding: EdgeInsets.only(
                        left: side,
                        right: end == null ? side : 7,
                      ),
                      child: Row(
                        children: [
                          for (final (i, chip) in chips.indexed) ...[
                            if (i > 0) const SizedBox(width: 7),
                            chip,
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (end != null)
                    Padding(
                      padding: EdgeInsets.only(right: side),
                      child: end,
                    ),
                ],
              )
            : Padding(
                key: key,
                padding: EdgeInsets.symmetric(horizontal: side),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ...chips.take(chips.length - 1),
                    // 末尾の印だけが次の行に残らないよう、最後の札と一緒に折り返す。
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(child: chips.last),
                        if (end != null) const SizedBox(width: 6),
                        ?end,
                      ],
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  /// 画面の中の節。見出しと中身の間は、行の余白だけで空ける。
  Widget screenPart(String name, List<Widget> children, {double? gap}) {
    final look = HubLook.of(context);
    return Padding(
      key: ValueKey('part-$name'),
      padding: EdgeInsets.only(top: gap ?? (look.touch ? 28 : 32)),
      child: FocusBlock(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}
