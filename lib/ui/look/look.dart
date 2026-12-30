import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../../core/appearance.dart';

/// 画面の文字の書体。やること・アプリの言葉・AIの文に使う。
const hubGothic = 'IBM Plex Sans JP';

/// 自分が書いた文の書体。
const hubMincho = 'Zen Old Mincho';

/// 同梱の書体にない文字（珍しい漢字など）を補う、端末の書体。並びにないものは端末が選ぶ。
const hubGothicFallback = ['Hiragino Sans', 'Noto Sans CJK JP'];
const hubMinchoFallback = [
  'Hiragino Mincho ProN',
  'Noto Serif CJK JP',
  hubGothic,
];

/// この幅から、左の並びと「次の一手」の右の欄を並べて出す（未満は、下のタブと下から出る面）。
const hubWideWindow = 820.0;

/// この幅から、左の並びに言葉も出す（未満は印だけ）。
const hubRoomyWindow = 1080.0;

/// 見出しとボタンの字間を詰める（かなのあいだの空きをそろえる）。
const hubPalt = [FontFeature.enable('palt')];

/// 数字の幅をそろえる（日付と件数の列）。
const hubTabular = [FontFeature.tabularFigures()];

/// 見た目の値。色（明るい・暗い）、文字の段、部品の寸法を、ここだけで決める。
///
/// 色の役割は決めてある。藍は、主なボタン・選んでいるところ・印・押せる文字の下線。朱は、期日が過ぎたものと、
/// 失敗や遅れのように手当てが要るもの。書体は、明朝が自分の書いた文（いまは、もとのメモの抜き出しと、確かめる箱の根拠の文）、
/// ゴシックがやること・アプリの言葉・AIの文。
@immutable
class HubLook extends ThemeExtension<HubLook> {
  const HubLook({
    required this.bg,
    required this.side,
    required this.pane,
    required this.card,
    required this.ink,
    required this.sub,
    required this.mute,
    required this.line,
    required this.line2,
    required this.hover,
    required this.sel,
    required this.acc,
    required this.btn,
    required this.btnHover,
    required this.onBtn,
    required this.shu,
    required this.shuBg,
    required this.ring,
    required this.thread,
    required this.scrim,
    required this.toast,
    required this.toastAction,
    required this.navOn,
    required this.raised,
    required this.hit,
    this.touch = false,
    this.mincho = true,
  });

  /// 本文・左の並び・右の欄・持ち上げた面の地。
  final Color bg, side, pane, card;

  /// 文字の色。[sub]は補足、[mute]は日時と、まだ書いていない欄の案内。
  final Color ink, sub, mute;

  /// 区切りの線（[line]）と、押すもの・選ぶものの枠（[line2]）。
  final Color line, line2;

  /// 重ねたときの地と、選んでいるところの地。
  final Color hover, sel;

  /// 藍。[acc]は文字と線、[btn]は塗りのボタン。
  final Color acc, btn, btnHover, onBtn;

  /// 朱（過ぎた期日・失敗・遅れ）。
  final Color shu, shuBg;

  /// 丸の印と書き込む欄の線、もとのメモへの線と押せる文字の下線。
  final Color ring, thread;

  final Color scrim, toast, toastAction;

  /// 左の並びで、開いている画面の行の地。切り替えで、選んでいる側の地。
  final Color navOn, raised;

  /// 本文の中で、探した語や抜き書きを目立たせる地。
  final Color hit;

  /// 影の色。濃さは使う側で決める。
  static const shade = Color(0xff141628);

  /// 指で押す端末の寸法にするか。
  final bool touch;

  /// 自分が書いた文を明朝にするか（設定の「自分の文の書体」）。
  final bool mincho;

  static const _light = HubLook(
    bg: Color(0xffffffff),
    side: Color(0xfff5f6f9),
    pane: Color(0xfffbfbfd),
    card: Color(0xffffffff),
    ink: Color(0xff15171e),
    sub: Color(0xff5a5e6b),
    mute: Color(0xff696d7b),
    line: Color(0xffe7e9ef),
    line2: Color(0xffd8dbe4),
    hover: Color(0xfff3f4f8),
    sel: Color(0xffedeffb),
    acc: Color(0xff3a43b8),
    btn: Color(0xff3a43b8),
    btnHover: Color(0xff2e369b),
    onBtn: Color(0xffffffff),
    shu: Color(0xffc2321b),
    shuBg: Color(0xfffdf1ee),
    ring: Color(0xff80849a),
    thread: Color(0xff8389d6),
    scrim: Color(0x57121420),
    toast: Color(0xff20222c),
    toastAction: Color(0xffc3c9ff),
    navOn: Color(0xffffffff),
    raised: Color(0xffffffff),
    hit: Color(0xffd9ddfb),
  );

  static const _dark = HubLook(
    bg: Color(0xff15161b),
    side: Color(0xff0f1014),
    pane: Color(0xff121317),
    card: Color(0xff1a1b22),
    ink: Color(0xffe8e9ee),
    sub: Color(0xffa6aab7),
    mute: Color(0xff9194a3),
    line: Color(0xff262831),
    line2: Color(0xff383b47),
    hover: Color(0xff1d1f27),
    sel: Color(0xff23263a),
    acc: Color(0xffa9b1fb),
    btn: Color(0xff5059d0),
    btnHover: Color(0xff5d66dd),
    onBtn: Color(0xffffffff),
    shu: Color(0xffff8b72),
    shuBg: Color(0xff2a1b1a),
    ring: Color(0xff7e8291),
    thread: Color(0xff656cab),
    scrim: Color(0x99000000),
    toast: Color(0xff343745),
    toastAction: Color(0xffc3c9ff),
    navOn: Color(0xff23252f),
    raised: Color(0xff343745),
    hit: Color(0xff3b4170),
  );

  /// [brightness]の色と、この端末の寸法。
  static HubLook resolve(
    Brightness brightness, {
    OwnFont font = OwnFont.mincho,
  }) => (brightness == Brightness.dark ? _dark : _light).copyWith(
    touch:
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS,
    mincho: font == OwnFont.mincho,
  );

  static HubLook of(BuildContext context) {
    final theme = Theme.of(context);
    // テーマを渡さずに部品だけを組み立てたとき（テストなど）は、明るさに合わせた既定の値を使う。
    return theme.extension<HubLook>() ?? resolve(theme.brightness);
  }

  // ---- 文字の段 ----
  /// 補足・日付。
  double get small => touch ? 13 : 12.5;

  /// ボタン・札・AIの作業の文。
  double get body => touch ? 15 : 14;

  /// 行の文。
  double get row => touch ? 16 : 15;

  /// 節の見出しと、大きめに読む文。
  double get large => 17;
  double get title => 20;

  /// 画面の見出し。
  double get heading => touch ? 25 : 28;

  // ---- 部品の寸法 ----
  /// 丸の印を押せる範囲と、図形の大きさ。
  Size get ringBox => touch ? const Size(48, 48) : const Size(36, 36);
  double get ringSize => touch ? 22 : 20;

  /// ボタンの高さと、印だけのボタンの大きさ。
  double get buttonHeight => touch ? 48 : 36;
  double get iconBox => touch ? 44 : 32;

  /// 角の丸み。小さな部品と、カード。
  double get r1 => touch ? 12 : 10;
  double get r2 => touch ? 16 : 14;

  // ---- 文字の形 ----
  TextStyle get rowStyle => TextStyle(
    fontFamily: hubGothic,
    fontFamilyFallback: hubGothicFallback,
    fontSize: row,
    fontWeight: FontWeight.w400,
    height: touch ? 26 / 16 : 25 / 15,
    letterSpacing: 0,
    color: ink,
  );

  TextStyle get bodyStyle => rowStyle.copyWith(fontSize: body, height: 1.6);

  TextStyle get noteStyle =>
      rowStyle.copyWith(fontSize: small, height: 1.5, color: sub);

  /// 日付と件数。数字の幅をそろえる。
  TextStyle get numberStyle => noteStyle.copyWith(fontFeatures: hubTabular);

  /// 画面の見出し。
  TextStyle get headingStyle => rowStyle.copyWith(
    fontSize: heading,
    fontWeight: FontWeight.w600,
    height: 1.35,
    letterSpacing: heading * .01,
    fontFeatures: hubPalt,
  );

  /// 節の見出し。[size]を渡さなければ17。
  TextStyle sectionStyle([double? size]) => rowStyle.copyWith(
    fontSize: size ?? large,
    fontWeight: FontWeight.w600,
    height: 1.5,
    letterSpacing: (size ?? large) * .01,
    fontFeatures: hubPalt,
  );

  /// 自分が書いた文（メモ・現在地・ひとこと）。
  TextStyle ownStyle([double? size]) => rowStyle.copyWith(
    fontFamily: mincho ? hubMincho : hubGothic,
    fontFamilyFallback: mincho ? hubMinchoFallback : hubGothicFallback,
    fontWeight: mincho ? FontWeight.w500 : FontWeight.w400,
    fontSize: size ?? row,
    height: 1.75,
    letterSpacing: mincho ? (size ?? row) * .01 : 0,
  );

  @override
  HubLook copyWith({bool? touch, bool? mincho}) => HubLook(
    bg: bg,
    side: side,
    pane: pane,
    card: card,
    ink: ink,
    sub: sub,
    mute: mute,
    line: line,
    line2: line2,
    hover: hover,
    sel: sel,
    acc: acc,
    btn: btn,
    btnHover: btnHover,
    onBtn: onBtn,
    shu: shu,
    shuBg: shuBg,
    ring: ring,
    thread: thread,
    scrim: scrim,
    toast: toast,
    toastAction: toastAction,
    navOn: navOn,
    raised: raised,
    hit: hit,
    touch: touch ?? this.touch,
    mincho: mincho ?? this.mincho,
  );

  @override
  HubLook lerp(HubLook? other, double t) {
    if (other == null || identical(this, other)) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return HubLook(
      bg: c(bg, other.bg),
      side: c(side, other.side),
      pane: c(pane, other.pane),
      card: c(card, other.card),
      ink: c(ink, other.ink),
      sub: c(sub, other.sub),
      mute: c(mute, other.mute),
      line: c(line, other.line),
      line2: c(line2, other.line2),
      hover: c(hover, other.hover),
      sel: c(sel, other.sel),
      acc: c(acc, other.acc),
      btn: c(btn, other.btn),
      btnHover: c(btnHover, other.btnHover),
      onBtn: c(onBtn, other.onBtn),
      shu: c(shu, other.shu),
      shuBg: c(shuBg, other.shuBg),
      ring: c(ring, other.ring),
      thread: c(thread, other.thread),
      scrim: c(scrim, other.scrim),
      toast: c(toast, other.toast),
      toastAction: c(toastAction, other.toastAction),
      navOn: c(navOn, other.navOn),
      raised: c(raised, other.raised),
      hit: c(hit, other.hit),
      touch: t < .5 ? touch : other.touch,
      mincho: t < .5 ? mincho : other.mincho,
    );
  }
}
