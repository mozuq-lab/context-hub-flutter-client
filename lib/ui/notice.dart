import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/controller.dart';
import 'look/icons.dart';
import 'look/phrase_text.dart';
import 'look/text_width.dart';

/// 案内に付ける操作。
typedef NoticeAction = ({String label, VoidCallback onPressed});

/// 案内を出したときに、同じ文と操作を受け取る面（下から出る操作の一覧など、画面下の案内を隠す面が、開いている間だけ登録する）。
/// [duration]は出しておく時間（nullなら、閉じるか次の案内が出るまで残す）。[closed]は、画面下の案内が閉じたときに終わる
/// （次の操作を始めて「取り消す」を下げたときなど）。
typedef NoticeListener = void Function(
  String text,
  NoticeAction? action,
  Duration? duration,
  Future<void> closed,
);
final noticeMirrors = <NoticeListener>{};

/// 本人の操作の結果の案内が出ているか。出ている間は自動の知らせで置き換えず、閉じてから待たせていた知らせを出す
/// （「取り消す」が、読む前に別の知らせに変わらないように）。
final noticeHeld = ValueNotifier(false);
Object? _held;

/// いま出ている案内の文。画面を重ねて開いている間は、下の画面と上の画面の両方に同じ案内が出る。
final _texts = <Element>[];

/// いま出ている、画面の下に付けておく帯（[NoticeFloor]）。
final _floors = <Element>[];

/// いま出ている案内（出ていなければnull）。
final _current = ValueNotifier<_Notice?>(null);

class _Notice {
  _Notice(this.words, {required this.automatic, required this.plain});
  final ValueNotifier<String> words;

  /// 本人の操作の結果ではない知らせか。
  final bool automatic;

  /// 操作（「取り消す」など）の付いていない案内か。
  final bool plain;

  /// 画面下の案内を隠している面（[noticeMirrors]）にも、いまの文を出す。
  late final VoidCallback mirror;
}

/// 続けて押すボタンのある、画面の下に付けておく帯。案内は、この帯を隠さないように、上に出す。
///
/// 案内の場所は、出した後には変えられない。帯より先に出ていた案内があるときは、それが閉じるか替わるまで、帯のほうを案内の上まで
/// 上げておく。
class NoticeFloor extends StatefulWidget {
  const NoticeFloor({super.key, required this.child});
  final Widget child;

  @override
  State<NoticeFloor> createState() => _NoticeFloorState();
}

class _NoticeFloorState extends State<NoticeFloor> {
  /// 先に出ていた案内と、それが下の端から隠している高さ。
  final _Notice? _earlier = _current.value;
  double _lift = noticeCover();

  @override
  void initState() {
    super.initState();
    _current.addListener(_settle);
  }

  @override
  void dispose() {
    _current.removeListener(_settle);
    super.dispose();
  }

  void _settle() {
    if (_lift > 0 && _current.value != _earlier) setState(() => _lift = 0);
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: _lift),
    child: _Shown(_floors, child: widget.child),
  );
}

/// [child]がどこに出ているかを、出ている間だけ[among]に残す。
class _Shown extends StatefulWidget {
  const _Shown(this.among, {required this.child});
  final List<Element> among;
  final Widget child;

  @override
  State<_Shown> createState() => _ShownState();
}

class _ShownState extends State<_Shown> {
  late final Element _element = context as Element;

  @override
  void initState() {
    super.initState();
    widget.among.add(_element);
  }

  @override
  void dispose() {
    widget.among.remove(_element);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 案内の面。置いたところの中央に、読みやすい幅（[widest]）までで描く。両わきは、押した分を下の画面へ通す。
///
/// 出したときの窓の幅から決めておくと、後から窓を狭くしたときや、端末を回したときに、文がつぶれたり端が切れたりする。
class _NoticeShape extends ShapeBorder {
  const _NoticeShape(this.face);
  final ShapeBorder face;
  static const widest = 560.0;

  Rect _middle(Rect room) => Rect.fromCenter(
    center: room.center,
    width: math.min(room.width, widest),
    height: room.height,
  );

  @override
  EdgeInsetsGeometry get dimensions => face.dimensions;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      face.getOuterPath(_middle(rect), textDirection: textDirection);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      face.getInnerPath(_middle(rect), textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      face.paint(canvas, _middle(rect), textDirection: textDirection);

  @override
  ShapeBorder scale(double t) => _NoticeShape(face.scale(t));
}

double _heightOf(Element? shown) => switch (shown?.renderObject) {
  RenderBox(hasSize: true, :final size) => size.height,
  _ => 0,
};

/// 案内の中身。文の右に操作と閉じる印を置く。文字が大きくて文の幅が足りないときは、操作を下の段に置く
/// （1行に数文字ずつ折り返して、案内が画面の半分を隠さないように）。
class _NoticeBody extends StatelessWidget {
  const _NoticeBody(this.text, this.actions);
  final ValueNotifier<String> text;
  final List<NoticeAction> actions;

  /// 文の1行に、少なくともこの文字数が入る幅がなければ、操作を下の段に置く。
  static const _fewest = 8;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final style = DefaultTextStyle.of(context).style,
          label = Theme.of(context).textTheme.labelLarge,
          close = IconButton(
            tooltip: '案内を閉じる',
            color: SnackBarTheme.of(context).closeIconColor,
            onPressed: () =>
                ScaffoldMessenger.of(context)
                    .hideCurrentSnackBar(reason: SnackBarClosedReason.dismiss),
            icon: const HubIcon(HubIcons.close, size: 18),
          ),
          words = Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: _Shown(
              _texts,
              child: ValueListenableBuilder(
                valueListenable: text,
                builder: (_, text, _) => PhraseText(text),
              ),
            ),
          );
      if (actions.isEmpty) {
        return Padding(
          padding: const EdgeInsets.only(left: 16),
          child: Row(
            children: [
              Expanded(child: words),
              close,
            ],
          ),
        );
      }
      final buttons = [
            for (final action in actions)
              TextButtonTheme(
                data: TextButtonThemeData(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                ),
                child: SnackBarAction(
                  label: action.label,
                  // 押した直後にFlutterが今の案内を閉じるので、操作の中で出した案内（断る理由など）まで閉じないよう、後で行う。
                  onPressed: () => scheduleMicrotask(action.onPressed),
                ),
              ),
          ],
              // 左の余白（16）、操作の左右の余白（1つに32と、まわりの16）、閉じる印（48）を引いた、文に使える幅。
              room =
              box.maxWidth -
              80 -
              actions.fold(
                0.0,
                (sum, a) => sum + 32 + textWidth(context, a.label, label),
              );
      return room < textWidth(context, '文' * _fewest, style)
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: words,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    for (final button in buttons) Flexible(child: button),
                    close,
                  ],
                ),
              ],
            )
          : Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Row(
                children: [
                  Expanded(child: words),
                  const SizedBox(width: 8),
                  ...buttons,
                  const SizedBox(width: 8),
                  close,
                ],
              ),
            );
    },
  );
}

/// 画面下の案内が、いま下の端から隠している高さ（出ていなければ0）。
double noticeCover() {
  Element? face;
  _texts.lastOrNull?.visitAncestorElements((e) {
    if (e.widget is Material) face = e;
    return face == null;
  });
  // 案内と下の端の間（10）も、押すところには使えない。
  return switch (_heightOf(face)) {
    0 => 0,
    final height => height + 10,
  };
}

/// 案内を出す画面を作り直したときに、前の画面の案内を待たない。
void resetNotices() {
  _held = null;
  noticeHeld.value = false;
}

/// 画面下に案内を出す。
///
/// 前の案内が表示中・順番待ちでも待たせず、新しい案内に置き換える。
/// SnackBarの既定では前の案内が消えるまで（約4秒）次が出ないため、続けて操作したときの結果が遅れて見えていた。
///
/// [action]を渡すと、案内の右に押せる操作を出す。操作の付いた案内は、押すか閉じるか次の案内が出るまで残る。
/// [duration]を渡すと、操作が付いていてもその時間で消える（読み上げなどを使っていて急げないときは残す）。
/// [more]は、[action]の前に並べる、もう1つの操作（ほかの画面を開くなど）。
/// [automatic]は、本人の操作の結果ではない知らせ（同期で届いた変更など）。[noticeHeld]の間は出さない。
/// 知らせの操作は画面を移すもので、下から出る面の中では使えないため、面には文だけを渡す。
ScaffoldFeatureController<SnackBar, SnackBarClosedReason> notice(
  BuildContext context,
  String text, {
  NoticeAction? action,
  NoticeAction? more,
  Duration? duration,
  bool automatic = false,
}) {
  final words = ValueNotifier(text),
      shownFor = duration ?? noticeDuration(text),
      persist =
          (action ?? more) != null &&
          (duration == null || MediaQuery.accessibleNavigationOf(context));
  final floor = _floors.fold(0.0, (h, e) => math.max(h, _heightOf(e)));
  // 前の案内は、消える動きを待たずに外す。順番待ちにすると、続けて操作したときに、
  // まだ出ていない案内の「取り消す」を下げられず、押しても何も起きないまま残るため。
  final messenger = ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..removeCurrentSnackBar();
  final shown = messenger.showSnackBar(
    SnackBar(
      padding: EdgeInsets.zero,
      content: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _NoticeShape.widest),
          child: _NoticeBody(words, [?more, ?action]),
        ),
      ),
      shape: _NoticeShape(
        SnackBarTheme.of(context).shape ?? const RoundedRectangleBorder(),
      ),
      duration: shownFor,
      persist: persist,
      behavior: SnackBarBehavior.floating,
      margin: EdgeInsets.fromLTRB(15, 5, 15, floor + 10),
    ),
  );
  final now = _current.value = _Notice(
    words,
    automatic: automatic,
    plain: action == null,
  );
  var open = true;
  final closed = shown.closed.then<void>((_) {
    open = false;
    if (_current.value == now) _current.value = null;
  });
  now.mirror = () {
    for (final mirror in noticeMirrors.toList()) {
      mirror(
        words.value,
        automatic || action == null
            ? null
            : (
                label: action.label,
                onPressed: () {
                  // 画面下の案内の操作を押したときと同じく、案内は閉じる。
                  if (open) shown.close();
                  action.onPressed();
                },
              ),
        persist ? null : shownFor,
        closed,
      );
    }
  };
  now.mirror();
  // 前の案内が閉じたときの後始末で、後から出した案内の印を外さない。
  final token = automatic ? null : Object();
  _held = token;
  noticeHeld.value = !automatic;
  if (token != null) {
    unawaited(
      shown.closed.then((_) {
        if (_held != token) return;
        _held = null;
        noticeHeld.value = false;
      }),
    );
  }
  return shown;
}

/// 案内を出しておく時間。長い文ほど長く出す（4〜10秒）。
Duration noticeDuration(String text) =>
    Duration(milliseconds: (2000 + text.length * 80).clamp(4000, 10000));

/// いま出ている案内の印（出ていなければnull）。その後に別の案内が出たかを、比べて見分ける。
Object? get shownNotice => _current.value;

/// いま出ている案内の文の前に[before]、後に[after]を足す（付いている「取り消す」などは、そのまま使える）。
///
/// 続けて行った操作の結果を、次の案内に替えて見えなくしないために使う。[since]（[shownNotice]で控えた印）の後に出た案内が
/// なければ、足す文だけを新しい案内に出す。
void addToNotice(
  BuildContext context, {
  String before = '',
  String after = '',
  required Object? since,
}) {
  final now = _current.value,
      kept = now != null && now != since && !now.automatic,
      text = '$before${kept ? now.words.value : ''}$after';
  if (!kept || now.plain) {
    notice(context, text);
  } else {
    now.words.value = text;
    now.mirror();
  }
}

/// 操作の結果を知らせる先。操作を始めるときに作る。
///
/// 保存している間に元の画面がなくなっても（設定を開いた・「戻る」で閉じたなど）、移った先の画面で知らせる。送れなかったことを、
/// 黙って捨てない。
class NoticeTarget {
  NoticeTarget(this._screen)
    : _root = Navigator.of(_screen, rootNavigator: true);
  final BuildContext _screen;
  final NavigatorState _root;

  /// いま知らせを出せる画面で、[tell]を行う（アプリの画面がもうなければ、何もしない）。
  void show(void Function(BuildContext context) tell) {
    if (_screen.mounted) {
      tell(_screen);
    } else if (_root.mounted) {
      tell(_root.context);
    }
  }

  void say(String text) => show((at) => notice(at, text));

  /// 操作の失敗[e]を、理由と一緒に知らせる。
  void failure(Object e) => say(HubController.message(e));
}

/// 操作を行い、失敗したら理由を案内に出す（押しても何も起きないように見せない）。
Future<void> guarded(
  BuildContext context,
  Future<void> Function() action,
) async {
  final to = NoticeTarget(context);
  try {
    await action();
  } catch (e) {
    to.failure(e);
  }
}
