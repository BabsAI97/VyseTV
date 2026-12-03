import 'dart:async';
import 'dart:io' show Platform;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../data/app_settings.dart';
import 'platform/platform_detector.dart' show PlatformDetector;
import 'tv_theme.dart';

/// The app's own colours, for the widgets that draw themselves (most of the app predates
/// Material 3). They are a view of the [ColorScheme] in use ([use]): the theme picked in Settings >
/// Appearance, Material You's colours, light or dark. So a page drawn by hand and a Material 3
/// control beside it always agree. Read as the app builds: a change of scheme rebuilds every page
/// once ([rebuildForTheme]).
class VyseColors {
  // (until the app is built: the default theme's, Rabbit Ears' own blue on navy)
  static ColorScheme _s = glowScheme(const Color(0xFF2F7CF6), Brightness.dark);

  /// Takes [scheme]'s colours. True when they changed (the caller then rebuilds the app).
  static bool use(ColorScheme scheme) {
    if (scheme == _s) return false;
    _s = scheme;
    return true;
  }

  /// The colour scheme the app is drawn with.
  static ColorScheme get scheme => _s;

  /// Whether the app is light (Settings > Appearance, or the system's).
  static bool get light => _s.brightness == Brightness.light;

  static Color get bg => _s.surface;
  static Color get surface => _s.surfaceContainer;
  static Color get surfaceHi => _s.surfaceContainerHigh;
  static Color get stroke => _s.onSurface.withValues(alpha: .08);
  static Color get strokeHi => _s.onSurface.withValues(alpha: .2);
  static Color get text => _s.onSurface;
  static Color get textDim => _s.onSurfaceVariant;
  static Color get textFaint => _s.outline;

  /// VyseTV's own look: the main button's fill, white in a dark app ([rest] at rest, [lit]
  /// under the pointer), the page's dark ink in a light one; and its words ([onPill]).
  static Color pill(bool hovered, {Color rest = Colors.white, Color lit = const Color(0xFFE6E7EE)}) =>
      light ? (hovered ? Color.lerp(text, bg, .18)! : text) : (hovered ? lit : rest);
  static Color get onPill => light ? bg : Colors.black;

  /// Body text a step softer than [text]: descriptions, the names under cards.
  static Color get textSoft => Color.lerp(text, textDim, .35)!;

  /// The ink for hover tints and hairlines over the page: white on dark, black on light.
  static Color get ink => light ? Colors.black : Colors.white;

  /// The accent: the scheme's primary, from the theme picked in Settings > Appearance (it was a
  /// fixed amber, whatever was picked), or Material You's.
  static Color get accent => _s.primary;

  /// The accent's deeper end, for gradients.
  static Color get accentHot => deeper(accent);

  /// Text and icons on an accent fill.
  static Color get onAccent => _s.onPrimary;

  /// A page's soft haze at the top. VyseTV's own style: the brand's blue into violet
  /// (fainter in a light app). Solid: in the accent, none for the default theme, and none in the
  /// TV look.
  static RadialGradient? haze(double alpha) {
    if (!AppSettings.solidStyle) {
      final a = light ? alpha * .6 : alpha;
      return RadialGradient(colors: [const Color(0xFF2F7CF6).withValues(alpha: a), violet.withValues(alpha: a * .5), violet.withValues(alpha: 0)], stops: const [0, .45, 1]);
    }
    if (!AppSettings.theme.glow || light || tvLook) return null;
    return RadialGradient(colors: [accent.withValues(alpha: alpha), accent.withValues(alpha: alpha * .4), accent.withValues(alpha: 0)], stops: const [0, .45, 1]);
  }

  /// Errors and warnings: a soft red, whatever the theme.
  static const alert = Color(0xFFFF6B5B);

  /// [c]'s deeper end: a touch further round the wheel and darker.
  static Color deeper(Color c) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withHue((hsl.hue - 10) % 360).withLightness((hsl.lightness - .08).clamp(0, 1)).toColor();
  }

  static const violet = Color(0xFF7A5CFF);
  static const star = Color(0xFFFFC23A);
}

/// The dark colours, whatever the app's: for what is drawn over a video or a picture (the player,
/// the readers, the full players), which stays dark in a light app.
abstract final class VyseDark {
  static const bg = BrandColors.dark;
  static const surface = Color(0xFF1E1E1E);
  static const surfaceHi = Color(0xFF262626);
  static const stroke = Color(0x14FFFFFF);
  static const strokeHi = Color(0x33FFFFFF);
  static const text = BrandColors.ink;
  static const textDim = Color(0xFFBDBDBD);
  static const textFaint = Color(0xFF8E8E8E);
  static const ink = Colors.white;
}

/// VyseTV's own look, on a phone or a computer (Settings > Appearance > Style: VyseTV): its glass
/// panels, its white and see-through buttons, its gradients. Solid draws Material 3's controls,
/// and a TV always the TV look's.
bool get classicLook => !AppSettings.solidStyle && !tvLook;

/// How long a pointer rests on a control before its tooltip opens: [pointer] where there is a
/// mouse, never on a TV. A TV is driven by its remote, and a pointer parked on the screen (a
/// remote with a touchpad, an air mouse) opened "Favorite" over a card the remote was not on.
/// The tooltip itself stays in the tree, so a screen reader still reads it as the control's name.
Duration tooltipWait([Duration pointer = const Duration(milliseconds: 500)]) => PlatformDetector.isTV() ? const Duration(days: 365) : pointer;

/// The Solid style's font: the system's. Roboto on Android (and a TV), Segoe UI on Windows;
/// others keep their own. VyseTV's own look keeps Inter ([_classicTheme]).
String? get appFont => defaultTargetPlatform == TargetPlatform.windows ? 'Segoe UI' : null;

/// The colour scheme for [brightness]. VyseTV's own style ([glowScheme]): deep navy, the theme
/// picked in Settings > Appearance in the accents. Solid: the theme seeds every colour, and the
/// default theme follows [system] (Material You, or Windows' accent) where there is one, the
/// logo's monochrome where there isn't.
ColorScheme schemeFor(Brightness brightness, {ColorScheme? system}) {
  final picked = AppSettings.theme;
  if (!AppSettings.solidStyle) return glowScheme(picked.color, brightness);
  if (picked.id != 'vyse') return ColorScheme.fromSeed(seedColor: picked.color, brightness: brightness);
  return system ?? monoScheme(brightness);
}

/// VyseTV's own colours with [accent]: the deep navy (light: the near-white) the app always had,
/// the accent on its controls, and the accent's tint where Material 3 fills a selected control.
ColorScheme glowScheme(Color accent, Brightness brightness) {
  final tone = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
  if (brightness == Brightness.light) {
    final base = monoScheme(Brightness.light);
    return base.copyWith(
      primary: tone.primary,
      onPrimary: tone.onPrimary,
      primaryContainer: tone.primaryContainer,
      onPrimaryContainer: tone.onPrimaryContainer,
      secondaryContainer: Color.alphaBlend(tone.primary.withValues(alpha: .14), base.surfaceContainer),
      onSecondaryContainer: base.onSurface,
      inversePrimary: tone.inversePrimary,
    );
  }
  return navyScheme.copyWith(
    primary: accent,
    onPrimary: accent.computeLuminance() > .3 ? Colors.black : Colors.white,
    primaryContainer: tone.primaryContainer,
    onPrimaryContainer: tone.onPrimaryContainer,
    secondaryContainer: Color.alphaBlend(accent.withValues(alpha: .18), navyScheme.surfaceContainer),
    onSecondaryContainer: navyScheme.onSurface,
    inversePrimary: tone.inversePrimary,
  );
}

/// VyseTV's navy: the colours the app was drawn in before the themes could colour all of it
/// (with its blue, the Rabbit Ears theme).
const navyScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: Color(0xFF2F7CF6),
  onPrimary: Color(0xFFFFFFFF),
  primaryContainer: Color(0xFF123C80),
  onPrimaryContainer: Color(0xFFD6E4FF),
  secondary: Color(0xFF7A5CFF),
  onSecondary: Color(0xFFFFFFFF),
  secondaryContainer: Color(0xFF1B3566),
  onSecondaryContainer: Color(0xFFDCE7FF),
  tertiary: Color(0xFFFFC23A),
  onTertiary: Color(0xFF000000),
  error: Color(0xFFFF6B5B),
  onError: Color(0xFF000000),
  surface: Color(0xFF0B1A33),
  onSurface: Color(0xFFF4F5FB),
  onSurfaceVariant: Color(0xFFA9B4D0),
  surfaceContainerLowest: Color(0xFF081429),
  surfaceContainerLow: Color(0xFF0E1F3B),
  surfaceContainer: Color(0xFF112443),
  surfaceContainerHigh: Color(0xFF192E52),
  surfaceContainerHighest: Color(0xFF223963),
  outline: Color(0xFF6B7AA0),
  outlineVariant: Color(0xFF2D4268),
  inverseSurface: Color(0xFFF4F5FB),
  onInverseSurface: Color(0xFF0B1A33),
  inversePrimary: Color(0xFF0F4FB5),
  scrim: Color(0xFF000000),
  shadow: Color(0xFF000000),
);

/// The system's colours for the default theme, where a device has them: Material You on Android
/// 12 and later (a phone or a tablet), the accent colour on Windows and macOS. Never asked on a
/// TV, which keeps the logo's monochrome, nor anywhere else: [builder] gets nulls there.
class SystemColors extends StatefulWidget {
  const SystemColors({super.key, required this.builder});
  final Widget Function(ColorScheme? light, ColorScheme? dark) builder;

  static bool get _asked =>
      !kIsWeb &&
      !tvLook &&
      !Platform.environment.containsKey('FLUTTER_TEST') &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android || TargetPlatform.windows || TargetPlatform.macOS => true,
        _ => false,
      };

  @override
  State<SystemColors> createState() => _SystemColorsState();
}

class _SystemColorsState extends State<SystemColors> {
  ColorScheme? _light, _dark;

  @override
  void initState() {
    super.initState();
    if (SystemColors._asked) unawaited(_ask());
  }

  // (anything going wrong leaves the logo's monochrome: a device without them, an old Android)
  Future<void> _ask() async {
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (palette != null) {
        if (mounted) {
          setState(() {
            _light = palette.toColorScheme();
            _dark = palette.toColorScheme(brightness: Brightness.dark);
          });
        }
        return;
      }
    } catch (_) {}
    try {
      final accent = await DynamicColorPlugin.getAccentColor();
      if (accent != null && mounted) {
        setState(() {
          _light = ColorScheme.fromSeed(seedColor: accent);
          _dark = ColorScheme.fromSeed(seedColor: accent, brightness: Brightness.dark);
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => widget.builder(_light, _dark);
}

/// Phone and PC: Material 3, light or dark ([brightness]; a TV is always dark, [tvLook]).
ThemeData buildVyseTheme({Brightness brightness = Brightness.dark, ColorScheme? system}) {
  if (tvLook) return _tvTheme();
  final s = schemeFor(brightness, system: system);
  if (classicLook) return _classicTheme(s);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: s,
    fontFamily: appFont,
    scaffoldBackgroundColor: s.surface,
    splashFactory: InkSparkle.splashFactory,
  );
  const pill = StadiumBorder();
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: s.onSurface, displayColor: s.onSurface),
    // M3's shape scale: small 8 (chips), medium 12 (cards), large 16, extra large 28 (dialogs, sheets)
    cardTheme: CardThemeData(
      color: s.surfaceContainerHighest,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(shape: pill, minimumSize: const Size(64, 40))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: pill, minimumSize: const Size(64, 40))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(shape: pill)),
    chipTheme: ChipThemeData(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
    dialogTheme: DialogThemeData(
      backgroundColor: s.surfaceContainerHigh,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: s.surfaceContainerLow,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    popupMenuTheme: PopupMenuThemeData(color: s.surfaceContainer, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: s.surfaceContainer, indicatorColor: s.secondaryContainer, height: 80),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: s.surface, indicatorColor: s.secondaryContainer),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(s.surfaceContainerHigh),
      elevation: const WidgetStatePropertyAll(0),
    ),
    listTileTheme: ListTileThemeData(iconColor: s.onSurfaceVariant),
    dividerTheme: DividerThemeData(color: s.outlineVariant),
    inputDecorationTheme: InputDecorationTheme(filled: true, fillColor: s.surfaceContainerHighest),
    tooltipTheme: TooltipThemeData(waitDuration: tooltipWait()),
  );
}

/// VyseTV's own look (Settings > Appearance > Style: VyseTV): Inter, no ripples, its own
/// tooltips; Material's few controls of its own in the scheme's colours.
ThemeData _classicTheme(ColorScheme s) {
  final base = ThemeData(
    brightness: s.brightness,
    useMaterial3: true,
    // google_fonts 9 speaks material_ui's TextTheme, so take just the family (this also starts the download).
    fontFamily: GoogleFonts.inter().fontFamily,
    scaffoldBackgroundColor: s.surface,
    colorScheme: s,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: s.onSurface, displayColor: s.onSurface),
    tooltipTheme: TooltipThemeData(
      waitDuration: tooltipWait(),
      decoration: BoxDecoration(
        color: s.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: s.onSurface.withValues(alpha: .08)),
      ),
      textStyle: TextStyle(color: s.onSurface, fontSize: 12),
    ),
  );
}

/// The logo's monochrome: white on #121212 dark, #121212 on near-white light.
ColorScheme monoScheme(Brightness brightness) => brightness == Brightness.dark
    ? tvColorScheme()
    : const ColorScheme(
        brightness: Brightness.light,
        primary: Color(0xFF1F1F1F),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFE3E3E3),
        onPrimaryContainer: BrandColors.dark,
        secondary: Color(0xFF5E5E5E),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFE6E6E6),
        onSecondaryContainer: BrandColors.dark,
        tertiary: Color(0xFF5E5E5E),
        onTertiary: Color(0xFFFFFFFF),
        error: Color(0xFFBA1A1A),
        onError: Color(0xFFFFFFFF),
        surface: Color(0xFFFAFAFA),
        onSurface: BrandColors.dark,
        onSurfaceVariant: Color(0xFF474747),
        surfaceContainerLowest: Color(0xFFFFFFFF),
        surfaceContainerLow: Color(0xFFF4F4F4),
        surfaceContainer: Color(0xFFEEEEEE),
        surfaceContainerHigh: Color(0xFFE8E8E8),
        surfaceContainerHighest: Color(0xFFE2E2E2),
        outline: Color(0xFF777777),
        outlineVariant: Color(0xFFC6C6C6),
        inverseSurface: Color(0xFF2F2F2F),
        onInverseSurface: BrandColors.ink,
        inversePrimary: Color(0xFFC6C6C6),
        scrim: Colors.black,
        shadow: Colors.black,
      );

/// The TV look: TV Material 3's colours (monochrome from the logo, or tinted by the accent picked
/// in Settings > Appearance), the M3 type scale at 960 x 540 dp, and Roboto from the system (no
/// font to download, one font less in a TV's memory).
ThemeData _tvTheme() {
  final picked = AppSettings.theme;
  // (VyseTV's own style: the navy and the theme's accent, here too)
  final scheme = AppSettings.solidStyle ? tvColorScheme(seed: picked.id == 'vyse' ? null : picked.color) : glowScheme(picked.color, Brightness.dark);
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    // nothing lights up under a pointer parked on the screen: the remote is in charge
    hoverColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [tvThemeFor(scheme)],
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(hoverColor: Colors.transparent, focusColor: scheme.onSurface.withValues(alpha: .12), highlightColor: scheme.onSurface.withValues(alpha: .12)),
    ),
    tooltipTheme: TooltipThemeData(waitDuration: tooltipWait()),
  );
}

/// Rebuilds every page once, after the theme picked in Settings > Appearance changes: the app's
/// own colours ([VyseColors.accent]) are read as it builds, not looked up in an inherited theme.
/// A rare, deliberate step, so one full rebuild is fine, even on a weak TV.
void rebuildForTheme() {
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(mark);
}

/// Drag-to-scroll with mouse and trackpad, no scrollbars: feels like a native media app.
class VyseScrollBehavior extends MaterialScrollBehavior {
  const VyseScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => PointerDeviceKind.values.toSet();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
}
