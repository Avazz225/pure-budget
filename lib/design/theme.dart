import 'package:flutter/material.dart';

/// Colors of the version 5 design that Material has no role for. Read them with
/// `context.pb`.
@immutable
class PBColors extends ThemeExtension<PBColors> {
  /// Page background.
  final Color bg;

  /// Cards, lists, sheets and the navigation bar.
  final Color surface;
  final Color ink;

  /// Secondary text and icons. Readable on [bg] and on [surface].
  final Color mute;
  final Color line;

  /// Empty part of the arc and of all bars.
  final Color track;
  final Color accent;
  final Color onAccent;

  /// Selected and tonal surfaces.
  final Color soft;
  final Color onSoft;
  final Color danger;

  const PBColors({
    required this.bg,
    required this.surface,
    required this.ink,
    required this.mute,
    required this.line,
    required this.track,
    required this.accent,
    required this.onAccent,
    required this.soft,
    required this.onSoft,
    required this.danger,
  });

  static const light = PBColors(
    bg: Color(0xFFF5F5F4), surface: Color(0xFFFFFFFF), ink: Color(0xFF1E262C), mute: Color(0xFF5A646B),
    line: Color(0xFFE4E5E5), track: Color(0xFFE6E7E7), accent: Color(0xFF1F6FB5), onAccent: Color(0xFFFFFFFF),
    soft: Color(0xFFE2EDF7), onSoft: Color(0xFF134A7C), danger: Color(0xFFB3261E),
  );

  static const dark = PBColors(
    bg: Color(0xFF101315), surface: Color(0xFF1A1E21), ink: Color(0xFFEDF0F2), mute: Color(0xFFA0AAB1),
    line: Color(0xFF2B3135), track: Color(0xFF2A3034), accent: Color(0xFF7DB8EA), onAccent: Color(0xFF06263F),
    soft: Color(0xFF17344D), onSoft: Color(0xFFCFE5F9), danger: Color(0xFFFFB4AB),
  );

  @override
  PBColors copyWith() => this;

  @override
  PBColors lerp(PBColors? other, double t) {
    if (other == null) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return PBColors(
      bg: mix(bg, other.bg), surface: mix(surface, other.surface), ink: mix(ink, other.ink), mute: mix(mute, other.mute),
      line: mix(line, other.line), track: mix(track, other.track), accent: mix(accent, other.accent), onAccent: mix(onAccent, other.onAccent),
      soft: mix(soft, other.soft), onSoft: mix(onSoft, other.onSoft), danger: mix(danger, other.danger),
    );
  }
}

extension PBTheme on BuildContext {
  PBColors get pb => Theme.of(this).extension<PBColors>() ?? PBColors.light;

  /// From here on the app shows a sidebar instead of the bottom navigation.
  bool get isWide => MediaQuery.sizeOf(this).width >= 840;

  /// From here on there is room for a detail pane next to the list.
  bool get hasDetailPane => MediaQuery.sizeOf(this).width >= 1100;
}

ThemeData pbTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? PBColors.dark : PBColors.light;
  final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1F6FB5), brightness: brightness).copyWith(
    primary: c.accent, onPrimary: c.onAccent,
    primaryContainer: c.soft, onPrimaryContainer: c.onSoft,
    secondary: c.accent, onSecondary: c.onAccent,
    secondaryContainer: c.soft, onSecondaryContainer: c.onSoft,
    surface: c.bg, onSurface: c.ink, onSurfaceVariant: c.mute,
    surfaceContainerLowest: c.surface, surfaceContainerLow: c.surface, surfaceContainer: c.surface,
    surfaceContainerHigh: c.surface, surfaceContainerHighest: c.track,
    outline: c.mute, outlineVariant: c.line,
    error: c.danger, surfaceTint: Colors.transparent,
  );
  final base = ThemeData(colorScheme: scheme, brightness: brightness);
  final text = base.textTheme.apply(bodyColor: c.ink, displayColor: c.ink);
  RoundedRectangleBorder rounded(double radius) => RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));

  return base.copyWith(
    extensions: [c],
    scaffoldBackgroundColor: c.bg,
    cardColor: c.surface,
    dividerColor: c.line,
    hintColor: c.mute,
    textTheme: text,
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg, foregroundColor: c.ink, elevation: 0, scrolledUnderElevation: 0, centerTitle: false,
      titleTextStyle: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, color: c.ink),
    ),
    cardTheme: CardThemeData(color: c.surface, elevation: 0, margin: EdgeInsets.zero, shape: rounded(20)),
    dialogTheme: DialogThemeData(backgroundColor: c.surface, shape: rounded(24)),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface, modalBackgroundColor: c.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    ),
    dividerTheme: DividerThemeData(color: c.line, space: 1, thickness: 1),
    listTileTheme: ListTileThemeData(iconColor: c.mute, textColor: c.ink),
    snackBarTheme: SnackBarThemeData(
      // the action stays next to the text instead of getting a line of its own
      actionOverflowThreshold: 1,
      behavior: SnackBarBehavior.floating, backgroundColor: c.ink, contentTextStyle: text.bodyMedium?.copyWith(color: c.bg, fontSize: 15),
      actionTextColor: brightness == Brightness.dark ? const Color(0xFF134A7C) : const Color(0xFF8CC4F2), shape: rounded(14),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(64, 44), shape: rounded(14), textStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600, fontSize: 15))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(minimumSize: const Size(48, 44), shape: rounded(14))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(64, 44), side: BorderSide(color: c.line), shape: rounded(14))),
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: c.accent, foregroundColor: c.onAccent, shape: rounded(18)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true, fillColor: c.bg, contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c.accent, width: 2)),
    ),
  );
}
