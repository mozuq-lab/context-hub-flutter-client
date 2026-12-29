import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/controller.dart';
import '../../core/next_list.dart';
import '../look/icons.dart';
import '../look/keep_in_view.dart';
import '../look/look.dart';
import '../notice_mirror.dart';
import 'hub_view.dart';
import 'next_pane.dart';

/// 狭い画面で、選んだ行の中身と操作を出す、下から出る面。中身は右の欄（next_pane.dart）と同じ部品で組む。
extension HubNextSheet on HubViewState {
  /// [row]の中身を、下から出る面に出す。
  Future<void> openNextSheet(NextRow row) async {
    if (closeNextSheet != null) return;
    refresh(() {
      nextPicked = row.id;
      nextPaneOpen = null;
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
          parts: _sheetParts,
        );
      },
    );
    if (closeNextSheet == close) closeNextSheet = null;
    // 画面が広がって閉じたときは、同じ行を右の欄に出したままにする。
    if (mounted &&
        nextPicked != null &&
        MediaQuery.sizeOf(context).width < hubWideWindow) {
      refresh(() {
        nextPicked = null;
        nextPaneOpen = null;
      });
    }
  }

  /// 下から出る面の中身（流れる部分と、下に固定する操作）。
  ({Widget body, Widget? operations}) _sheetParts() {
    final look = HubLook.of(context);
    if (!mounted || c.repository == null) {
      return (body: const SizedBox.shrink(), operations: null);
    }
    final list = nextListOf(
          repo,
          section: nextSection,
          now: DateTime.now(),
          picked: c.today.keys,
        ),
        row = nextPickedRow(list);
    if (row == null) {
      return (
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'この項目は、一覧から外れました。',
                key: const Key('next-sheet-gone'),
                style: look.bodyStyle,
              ),
            ),
            IconButton(
              key: const Key('pane-close'),
              tooltip: '閉じる',
              onPressed: closeNextPane,
              icon: const HubIcon(HubIcons.close, size: 18),
            ),
          ],
        ),
        operations: null,
      );
    }
    return (
      body: nextStack([
        ...nextDetail(row, list.today),
        if (nextOpenedChoices(row, list.today) case final opened?)
          KeepInView(key: ValueKey('sheet:$nextPaneOpen'), child: opened),
        ...nextFooter(row),
      ]),
      operations: nextOperations(row),
    );
  }
}

/// 下から出る面の枠。操作の結果（「取り消す」も）は、画面下の案内が面に隠れるので、面の中にも出す。
class NextSheet extends StatelessWidget {
  const NextSheet({super.key, required this.redraw, required this.parts});

  /// 描き直すきっかけ（面は別の画面として重なっているので、元の画面を描き直しても変わらない）。
  final Listenable redraw;

  /// 流れる部分と、下に固定する操作。
  final ({Widget body, Widget? operations}) Function() parts;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: redraw,
    builder: (context, _) {
      final look = HubLook.of(context);
      final (:body, :operations) = parts();
      return Semantics(
        scopesRoute: true,
        namesRoute: true,
        explicitChildNodes: true,
        label: '選んだ行の中身と操作',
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
                    name: 'next-sheet',
                    padding: EdgeInsets.fromLTRB(
                      20,
                      look.touch ? 1 : 7,
                      20,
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
