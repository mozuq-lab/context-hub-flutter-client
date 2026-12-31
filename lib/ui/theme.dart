import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../core/appearance.dart';
import 'look/look.dart';
import 'look/tap.dart' show keyboardMoves;

/// 角丸の大きさ。小さな部品・カード・ダイアログの3段にそろえる。
const hubRadiusSmall = 10.0, hubRadius = 14.0, hubRadiusLarge = 20.0;

/// アプリ全体の見た目。色・書体・文字の段は[HubLook]で決め、ここではFlutterの部品へ渡す。
///
/// [font]は、自分が書いた文の書体（設定の「自分の文の書体」）。
ThemeData hubTheme(Brightness brightness, {OwnFont font = OwnFont.mincho}) {
  final dark = brightness == Brightness.dark;
  final look = HubLook.resolve(brightness, font: font);
  final scheme =
      ColorScheme.fromSeed(
        seedColor: HubLook.resolve(Brightness.light).btn,
        brightness: brightness,
      ).copyWith(
        primary: look.acc,
        onPrimary: dark ? look.bg : look.onBtn,
        primaryContainer: look.sel,
        onPrimaryContainer: look.acc,
        secondary: look.sub,
        secondaryContainer: look.sel,
        onSecondaryContainer: look.ink,
        tertiary: look.acc,
        tertiaryContainer: look.sel,
        onTertiaryContainer: look.acc,
        error: look.shu,
        onError: dark ? look.card : look.onBtn,
        errorContainer: look.shuBg,
        onErrorContainer: look.ink,
        surface: look.card,
        surfaceDim: look.side,
        surfaceBright: look.card,
        surfaceContainerLowest: look.bg,
        surfaceContainerLow: look.side,
        surfaceContainer: look.hover,
        surfaceContainerHigh: look.hover,
        surfaceContainerHighest: look.line,
        onSurface: look.ink,
        onSurfaceVariant: look.sub,
        outline: look.ring,
        outlineVariant: look.line,
        surfaceTint: Colors.transparent,
        scrim: look.scrim,
      );
  final small = BorderRadius.circular(hubRadiusSmall),
      radius = BorderRadius.circular(hubRadius),
      large = BorderRadius.circular(hubRadiusLarge);
  final t = ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    useMaterial3: true,
    fontFamily: hubGothic,
    fontFamilyFallback: hubGothicFallback,
  ).textTheme;
  final text = t
      .copyWith(
        headlineSmall: t.headlineSmall?.copyWith(
          fontSize: look.heading,
          fontWeight: FontWeight.w600,
          height: 1.35,
          letterSpacing: look.heading * .01,
          fontFeatures: hubPalt,
        ),
        titleLarge: t.titleLarge?.copyWith(
          fontSize: look.title,
          fontWeight: FontWeight.w600,
          height: 1.4,
          letterSpacing: 0,
          fontFeatures: hubPalt,
        ),
        titleMedium: t.titleMedium?.copyWith(
          fontSize: look.large,
          fontWeight: FontWeight.w600,
          height: 1.5,
          letterSpacing: look.large * .01,
          fontFeatures: hubPalt,
        ),
        titleSmall: t.titleSmall?.copyWith(
          fontSize: look.row,
          fontWeight: FontWeight.w600,
          height: 1.5,
          letterSpacing: 0,
        ),
        bodyLarge: t.bodyLarge?.copyWith(
          fontSize: look.row,
          height: 1.6,
          letterSpacing: 0,
        ),
        bodyMedium: t.bodyMedium?.copyWith(
          fontSize: look.body,
          height: 1.6,
          letterSpacing: 0,
        ),
        bodySmall: t.bodySmall?.copyWith(
          fontSize: look.small,
          height: 1.5,
          letterSpacing: 0,
        ),
        labelLarge: t.labelLarge?.copyWith(
          fontSize: look.body,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
          fontFeatures: hubPalt,
        ),
        labelMedium: t.labelMedium?.copyWith(
          fontSize: look.small,
          fontWeight: FontWeight.w500,
          letterSpacing: 0,
        ),
      )
      .apply(bodyColor: look.ink, displayColor: look.ink);
  // 補足の文字は薄い色にして、本文と見分けやすくする。
  final textTheme = text.copyWith(
    bodySmall: text.bodySmall?.copyWith(color: look.sub),
  );
  final disabledText = look.mute;
  final buttonShape = WidgetStatePropertyAll<OutlinedBorder>(
    RoundedRectangleBorder(borderRadius: small),
  );
  const buttonPadding = WidgetStatePropertyAll<EdgeInsetsGeometry>(
    EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  );
  final buttonSize = WidgetStatePropertyAll<Size>(Size(0, look.buttonHeight));
  final buttonText = WidgetStatePropertyAll<TextStyle?>(text.labelLarge);
  // キーボードで止まっているボタンは、一覧の行と同じ太さの枠で示す。[rest]は、ふだんの枠。
  WidgetStateProperty<BorderSide?> edge({BorderSide? rest, Color? ring}) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused) && keyboardMoves
            ? BorderSide(color: ring ?? look.acc, width: 2)
            : rest,
      );
  // 指で押すAndroidでは押せる範囲を48に広げ、マウスで押すMacでは見た目の大きさにそろえる。
  final tapTarget = look.touch
      ? MaterialTapTargetSize.padded
      : MaterialTapTargetSize.shrinkWrap;
  final base = ThemeData(
    colorScheme: scheme,
    brightness: brightness,
    useMaterial3: true,
    fontFamily: hubGothic,
    fontFamilyFallback: hubGothicFallback,
    extensions: [look],
    // 日本語にすると、文字の基準線の決め方（`dense`）が替わり、欄やボタンの文字が上下にずれる。欧文と同じ決め方のままにする。
    typography: Typography.material2021(
      platform: defaultTargetPlatform,
      colorScheme: scheme,
      dense: Typography.englishLike2021,
    ),
    textTheme: textTheme,
    scaffoldBackgroundColor: look.bg,
    canvasColor: look.bg,
    visualDensity: VisualDensity.standard,
    dividerTheme: DividerThemeData(color: look.line, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: look.bg,
      foregroundColor: look.ink,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 60,
      titleSpacing: 20,
      titleTextStyle: text.titleMedium,
      shape: Border(bottom: BorderSide(color: look.line)),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: look.card,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: look.line),
      ),
    ),
    listTileTheme: ListTileThemeData(
      selectedColor: scheme.primary,
      selectedTileColor: look.sel,
      iconColor: look.sub,
      titleTextStyle: text.bodyLarge,
      subtitleTextStyle: textTheme.bodySmall,
      minVerticalPadding: 10,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    focusColor: look.acc.withValues(alpha: dark ? .24 : .14),
    hoverColor: look.sub.withValues(alpha: dark ? .12 : .08),
    splashColor: look.acc.withValues(alpha: .1),
    highlightColor: look.acc.withValues(alpha: .06),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: buttonSize,
        tapTargetSize: tapTarget,
        textStyle: buttonText,
        elevation: const WidgetStatePropertyAll(0),
        // 藍の地の上では藍の枠が見えないので、墨にする。
        side: edge(ring: look.ink),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? look.line
              : states.contains(WidgetState.hovered)
              ? look.btnHover
              : look.btn,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? look.sub : look.onBtn,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? look.sub : look.onBtn,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        padding: buttonPadding,
        minimumSize: buttonSize,
        tapTargetSize: tapTarget,
        textStyle: buttonText,
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? disabledText : look.ink,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? disabledText : look.sub,
        ),
        side: edge(rest: BorderSide(color: look.line2)),
      ),
    ),
    // 文字だけのボタンは、藍の文字の控えめな操作。項目の行に並べる操作は、rowActions（parts.dart）で文字を本文の色にする。
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: WidgetStatePropertyAll(
          text.labelLarge?.copyWith(fontSize: look.touch ? 14 : 13.5),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(0, 40)),
        tapTargetSize: tapTarget,
        side: edge(),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? disabledText : look.acc,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? disabledText : look.acc,
        ),
        overlayColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.pressed) ||
                  states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)
              ? look.acc.withValues(alpha: dark ? .14 : .08)
              : null,
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        side: edge(),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledText.withValues(alpha: .5)
              : states.contains(WidgetState.selected)
              ? look.acc
              : look.sub,
        ),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: look.btn,
      foregroundColor: look.onBtn,
      elevation: 3,
      extendedTextStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        // 押せない間は、枠・地・文字を薄くする（選んだ側も、藍にしない）。
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: states.contains(WidgetState.disabled)
                ? look.line
                : look.line2,
          ),
        ),
        // 選んだ側は、札と同じく淡い藍の地と藍の文字にする。
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => !states.contains(WidgetState.selected)
              ? null
              : states.contains(WidgetState.disabled)
              ? look.hover
              : look.sel,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledText.withValues(alpha: .6)
              : states.contains(WidgetState.selected)
              ? look.acc
              : look.sub,
        ),
        iconColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledText.withValues(alpha: .6)
              : states.contains(WidgetState.selected)
              ? look.acc
              : look.sub,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: WidgetStateBorderSide.resolveWith(
        (states) => states.contains(WidgetState.focused) && keyboardMoves
            ? BorderSide(color: look.acc, width: 2)
            : BorderSide(
                color: states.contains(WidgetState.selected)
                    ? look.acc
                    : look.line2,
              ),
      ),
      // 選んだ札は、地の色に加えて文字と枠も藍にする（印を付けない分、選んだことが分かるように）。
      labelStyle: text.bodyMedium?.copyWith(
        color: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledText
              : states.contains(WidgetState.selected)
              ? look.acc
              : look.sub,
        ),
      ),
      backgroundColor: look.card,
      selectedColor: look.sel,
      checkmarkColor: look.acc,
      showCheckmark: false,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      labelPadding: const EdgeInsets.symmetric(horizontal: 6),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: look.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 66,
      indicatorColor: look.sel,
      indicatorShape: RoundedRectangleBorder(borderRadius: small),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelMedium?.copyWith(
          fontSize: 11.5,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w600
              : FontWeight.w400,
          color: states.contains(WidgetState.selected) ? look.acc : look.sub,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected) ? look.acc : look.sub,
        ),
      ),
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: look.side,
      surfaceTintColor: Colors.transparent,
      scrimColor: look.scrim,
      width: 304,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: look.card,
      surfaceTintColor: Colors.transparent,
      barrierColor: look.scrim,
      shape: RoundedRectangleBorder(borderRadius: large),
      titleTextStyle: text.titleLarge,
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: look.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: large),
      headerHeadlineStyle: text.headlineSmall,
      dividerColor: look.line,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: look.card,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: look.scrim,
      dragHandleColor: look.line2,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(hubRadiusLarge),
        ),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: look.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: small,
        side: BorderSide(color: look.line2),
      ),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(look.card),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: small,
            side: BorderSide(color: look.line2),
          ),
        ),
      ),
    ),
    // 入力欄の補足・文字数・誤りの文字は、本文の補足と同じ大きさ・色にそろえ、長い説明は途中で切らずに折り返す。
    inputDecorationTheme: InputDecorationTheme(
      hintStyle: text.bodyLarge?.copyWith(color: look.mute),
      helperStyle: textTheme.bodySmall,
      counterStyle: textTheme.bodySmall,
      errorStyle: textTheme.bodySmall?.copyWith(color: look.shu),
      helperMaxLines: 4,
      errorMaxLines: 4,
      border: OutlineInputBorder(borderRadius: small),
      enabledBorder: OutlineInputBorder(
        borderRadius: small,
        borderSide: BorderSide(color: look.ring),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: small,
        borderSide: BorderSide(color: look.acc, width: 1.6),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 400),
      textStyle: TextStyle(
        fontFamily: hubGothic,
        fontFamilyFallback: hubGothicFallback,
        fontSize: 12.5,
        height: 1.5,
        color: Colors.white,
      ),
      decoration: BoxDecoration(
        color: look.toast,
        borderRadius: BorderRadius.circular(8),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: look.toast,
      contentTextStyle: text.bodyMedium?.copyWith(color: Colors.white),
      actionTextColor: look.toastAction,
      closeIconColor: Colors.white70,
      shape: RoundedRectangleBorder(borderRadius: radius),
    ),
    badgeTheme: BadgeThemeData(
      backgroundColor: look.btn,
      textColor: look.onBtn,
    ),
    expansionTileTheme: ExpansionTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: radius),
      collapsedShape: RoundedRectangleBorder(borderRadius: radius),
    ),
  );
  return base;
}

/// 狭い画面（スマートフォン）でのダイアログの外側の余白。既定（左右40）のままだと、本文の幅が狭くなり、欄が詰まって見える。
const narrowDialogInset = EdgeInsets.symmetric(horizontal: 16, vertical: 24);

/// 画面の幅に合わせて、ダイアログの外側の余白を変える。[MaterialApp.builder]から使う。
Widget hubThemeForWidth(BuildContext context, Widget? child) {
  final content = child ?? const SizedBox.shrink();
  if (MediaQuery.sizeOf(context).width >= 600) return content;
  final theme = Theme.of(context);
  return Theme(
    data: theme.copyWith(
      dialogTheme: theme.dialogTheme.copyWith(insetPadding: narrowDialogInset),
    ),
    child: content,
  );
}
