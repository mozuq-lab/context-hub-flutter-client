import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';

import '../../core/models.dart' show hubToday;
import '../look/focus_block.dart';
import '../look/look.dart';
import '../look/row.dart';
import '../notice_mirror.dart';
import 'hub_view.dart';
import 'next_pane.dart';
import 'record_nav.dart' show recordNavPane;
import 'record_pane.dart';

/// 狭い画面で、選んだ行の中身と操作を出す、下から出る面。中身は右の欄（next_pane.dart）と同じ部品で組む。
extension HubNextSheet on HubViewState {
  /// [id]（行の名前か、[HubNextPane.paneDetail]の名前）の中身を、下から出る面に出す。[anywhere]は[nextAnywhere]と同じ。
  /// [covered]は、記録などの画面の上に重ねて開くか（下の画面の右の欄に出していたものは、閉じた後に戻す）。
  Future<void> openNextSheet(
    String id, {
    bool anywhere = false,
    bool covered = false,
  }) async {
    if (closeNextSheet != null) return;
    final under = (
          picked: nextPicked,
          anywhere: nextAnywhere,
          open: nextPaneOpen,
        ),
        visit = nextVisit;
    refresh(() {
      nextPicked = id;
      nextAnywhere = anywhere;
      nextPaneOpen = null;
      sheetCovered = covered;
    });
    ModalRoute<Object?>? route;
    void close() {
      closeNextSheet = null;
      final r = route, navigator = r?.navigator;
      if (r == null || navigator == null || !r.isActive) return;
      // 上に確認の画面などが重なっていれば、この面だけを外す。
      r.isCurrent ? navigator.pop() : navigator.removeRoute(r);
    }

    closeNextSheet = close;
    final overlay = Overlay.of(context, rootOverlay: true);
    // 閉じていく間は、最後に出していた中身のままにする（選んだ印を外した後の、空の中身を見せない）。
    var shown = _sheetParts();
    await showModalBottomSheet<void>(
      context: context,
      // 下のタブも覆う（ほかのダイアログと同じ）。
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: 640),
      builder: (context) {
        route = ModalRoute.of(context);
        return NextSheet(
          redraw: Listenable.merge([c, nextRedraw]),
          parts: () => closeNextSheet == close ? shown = _sheetParts() : shown,
        );
      },
    );
    if (closeNextSheet == close) closeNextSheet = null;
    if (overlay.mounted) _TapShield.over(overlay);
    // キーボードでは、面を開く前に止まっていたところへ戻る。それが別の行の丸なら、続けて押したEnterで片付けないようにする。
    WidgetsBinding.instance.addPostFrameCallback((_) => leaveMark());
    if (!mounted) return;
    if (covered) {
      refresh(() {
        sheetCovered = false;
        // 面から別の画面へ移っていれば、そこで開いたもののままにする。
        if (nextVisit == visit) {
          nextPicked = under.picked;
          nextAnywhere = under.anywhere;
          nextPaneOpen = under.open;
        }
      });
      return;
    }
    // 画面が広がって閉じたときは、同じ行を右の欄に出したままにする（日付などの入口は、右の欄にいつも出ている）。
    if (nextPicked != null &&
        (nextPicked == recordNavPane ||
            MediaQuery.sizeOf(context).width < hubWideWindow)) {
      refresh(() {
        nextPicked = null;
        nextPaneOpen = null;
      });
    }
  }

  /// 下から出る面の中身（流れる部分と、下に固定する操作）。
  SheetParts _sheetParts() {
    final look = HubLook.of(context);
    if (!mounted || c.repository == null) {
      return (
        label: '',
        body: const SizedBox.shrink(),
        operations: null,
        over: 0,
        id: null,
      );
    }
    final other = paneDetail(),
        row = other == null ? nextPickedRow() : null,
        detail =
            other ??
            (row == null
                ? null
                : rowDetail(row, hubToday(), operations: false));
    if (detail == null) {
      return (
        label: '選んだ行の中身と操作',
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                recordPaneName(nextPicked ?? '')
                    ? 'この記録は、いまの一覧にありません。'
                    : 'この項目は、一覧から外れました。',
                key: const Key('next-sheet-gone'),
                style: look.bodyStyle,
              ),
            ),
            paneCloseButton(),
          ],
        ),
        operations: null,
        over: 0,
        id: null,
      );
    }
    return (
      id: detail.id,
      label: detail.label,
      body: nextStack(detail.parts),
      operations: row == null ? null : nextOperations(row),
      over: HubRow.overhang(look),
    );
  }
}

/// 下から出る面の、読み上げの名前・流れる部分・下に固定する操作。[over]は、流れる部分に並べる行を、左右へはみ出させる幅。
/// [id]は、開いたまま中身を替えることのあるものの名前（替わったら、先頭から見せる）。
typedef SheetParts = ({
  String? id,
  String label,
  Widget body,
  Widget? operations,
  double over,
});

/// 下から出る面の枠。操作の結果（「取り消す」も）は、画面下の案内が面に隠れるので、面の中にも出す。
class NextSheet extends StatelessWidget {
  const NextSheet({super.key, required this.redraw, required this.parts});

  /// 描き直すきっかけ（面は別の画面として重なっているので、元の画面を描き直しても変わらない）。
  final Listenable redraw;

  final SheetParts Function() parts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: redraw,
    builder: (context, _) {
      final look = HubLook.of(context);
      final (:id, :label, :body, :operations, :over) = parts();
      return Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: label,
        child: ConstrainedBox(
          key: const Key('next-sheet'),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .86,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    decoration: BoxDecoration(
                      color: look.line2,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Flexible(
                  child: NoticeMirror(
                    key: ValueKey('next-sheet:$id'),
                    name: 'next-sheet',
                    padding: EdgeInsets.fromLTRB(
                      20 - over,
                      look.touch ? 1 : 7,
                      20 - over,
                      26,
                    ),
                    child: body,
                  ),
                ),
                if (operations != null)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: look.line)),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
                      child: operations,
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// 面を閉じた直後の画面を、少しの間だけ覆って、押されたことを受け止める。「完了」や面の外を2回続けて押したときに、
/// 2回目が下のタブや一覧の丸に届かないようにする（閉じ始めた面は、もう押されたことを受け止めない）。
class _TapShield extends StatefulWidget {
  const _TapShield({required this.done});
  final VoidCallback done;

  static void over(OverlayState overlay) {
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _TapShield(
        done: () => entry
          ..remove()
          ..dispose(),
      ),
    );
    overlay.insert(entry);
  }

  @override
  State<_TapShield> createState() => _TapShieldState();
}

class _TapShieldState extends State<_TapShield>
    with SingleTickerProviderStateMixin {
  late final _time = AnimationController(
    vsync: this,
    duration: kDoubleTapTimeout,
    // 動きを減らす設定でも、覆う時間は変えない。
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void initState() {
    super.initState();
    _time.forward().whenComplete(() {
      if (mounted) widget.done();
    });
  }

  @override
  void dispose() {
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Listener(
    behavior: HitTestBehavior.opaque,
    child: SizedBox.expand(),
  );
}
