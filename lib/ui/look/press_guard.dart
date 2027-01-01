import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'tap.dart';

/// 続けて押した2回目が、1回目で替わって出た別のものに当たらないようにする（画面全体を包む）。
///
/// 送ると反映待ちの行が増える・次の段に替わる・面が閉じて案内が出るなど、押した所には、すぐ別のボタンが来る。少し前に押した所に
/// あったものが替わっていたら、同じ所で押した1回は受けない（マウスでは2回、指では何回も、続けて押されることがある）。同じ名前の
/// ボタン（「次の月」など）は続けて押せ、送る操作（スクロール）も止めない。EnterとSpaceも、止まるところがひとりでに移っていたら、
/// 同じように受けない。
class PressGuard extends StatefulWidget {
  const PressGuard({super.key, required this.child});
  final Widget child;

  @override
  State<PressGuard> createState() => _PressGuardState();
}

class _PressGuardState extends State<PressGuard> {
  final _hold = PressHold();
  late final _skip = _SkipPress(debugOwner: this);

  /// 少し前に押した所と、そのときそこにあったものの名前（押せるものがなければ空）。キーで押したときは、所はnull。
  ({Offset? at, String name})? _last;

  /// 同じ所を押したとみなす、ずれの大きさ。
  static const _near = 24.0;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_key);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_key);
    _hold.dispose();
    _skip.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton) return;
    final now = _pressedAt(event.position, event.viewId),
        last = _hold.held ? _last : null,
        place = last?.at;
    if (last != null &&
        place != null &&
        now.isNotEmpty &&
        now != last.name &&
        (event.position - place).distance <= _near &&
        // 押し損ねて、すぐ隣を押し直した1回は受ける。
        _pressedAt(place, event.viewId) != last.name) {
      _skip.addPointer(event);
    } else {
      _last = (at: event.position, name: now);
    }
    _hold.hold();
  }

  /// 送る操作をした・マウスを別の所へ動かしたら、次に押すのは、見て選んだもの。
  void _moved(PointerEvent event) {
    if (event is PointerMoveEvent || event is PointerHoverEvent) {
      final place = _last?.at;
      if (place == null || (event.position - place).distance <= _near) return;
    }
    _last = null;
  }

  KeyEventResult _key(KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final node = FocusManager.instance.primaryFocus;
    if (!_presses.contains(event.logicalKey) || node?.context == null) {
      _last = null;
      return KeyEventResult.ignored;
    }
    final now = _focused(node!), last = _hold.held ? _last : null;
    _hold.hold();
    if (last != null &&
        last.at == null &&
        now.isNotEmpty &&
        now != _writing &&
        now != last.name) {
      return KeyEventResult.handled;
    }
    _last = (at: null, name: now);
    return KeyEventResult.ignored;
  }

  static final _presses = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
  };

  /// 書く欄の名前（どの欄でも同じ）。続けて押すと、語を選んだり、字が入ったりするだけなので、いつも受ける。
  static const _writing = '\u001fwriting';

  /// [place]で押せるもの（いちばん手前）の名前。
  static String _pressedAt(Offset place, int viewId) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, place, viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderEditable) return _writing;
      if (target is RenderBox && _pressable(target)) return _nameOf(target);
    }
    return '';
  }

  static String _focused(FocusNode node) {
    final box = node.context!.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return '';
    return node.context!.findAncestorWidgetOfExactType<EditableText>() != null
        ? _writing
        : _nameOf(box);
  }

  static bool _pressable(RenderBox box) => switch (box) {
    RenderSemanticsGestureHandler(:final onTap) => onTap != null,
    RenderSemanticsAnnotations(:final properties) =>
      (properties.button ?? false) || properties.onTap != null,
    _ => false,
  };

  /// [box]の名前。中の文字と読み上げの名前を、外から付けた名前（アイコンのボタンの説明など。同じ大きさで重なっている）と合わせたもの。
  static String _nameOf(RenderBox box) {
    final names = <String>[];
    void read(RenderObject o) {
      if (o is RenderParagraph) names.add(o.text.toPlainText());
      if (o is RenderSemanticsAnnotations) {
        final told = o.properties;
        names.addAll([
          ?told.label,
          ?told.attributedLabel?.string,
          ?told.tooltip,
        ]);
      }
    }

    void within(RenderObject o) {
      read(o);
      o.visitChildren(within);
    }

    within(box);
    for (
      var around = box.parent;
      around is RenderBox && around.hasSize && around.size == box.size;
      around = around.parent
    ) {
      read(around);
    }
    return names.isEmpty ? '?' : names.join('\n');
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerMove: _moved,
    onPointerHover: _moved,
    onPointerSignal: _moved,
    onPointerPanZoomStart: _moved,
    child: widget.child,
  );
}

/// 押して離したら、ほかより先に受け取って、何もしない。動かし始めたら（送る操作）譲る。
class _SkipPress extends OneSequenceGestureRecognizer {
  _SkipPress({super.debugOwner});
  final _from = <int, Offset>{};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _from[event.pointer] = event.position;
  }

  @override
  void handleEvent(PointerEvent event) {
    final from = _from[event.pointer];
    if (from == null) return;
    if (event is PointerMoveEvent) {
      if ((event.position - from).distance > kTouchSlop) {
        resolvePointer(event.pointer, GestureDisposition.rejected);
        _end(event.pointer);
      }
    } else if (event is PointerUpEvent) {
      resolvePointer(event.pointer, GestureDisposition.accepted);
      _end(event.pointer);
    } else if (event is PointerCancelEvent) {
      resolvePointer(event.pointer, GestureDisposition.rejected);
      _end(event.pointer);
    }
  }

  void _end(int pointer) {
    _from.remove(pointer);
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => '続けて押した分';
}
