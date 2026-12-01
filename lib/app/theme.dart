import 'package:flutter/material.dart';

/// Material's 8dp spacing scale, for padding and gaps.
abstract final class Spacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
}

/// Material 3, dark only: true black, with one bright gold for everything that is
/// selected or switched on. Screens take their colours from
/// `Theme.of(context).colorScheme`, never from fixed values.
class AppTheme {
  AppTheme._();

  static const _starGold = Color(0xFFFFC233);

  static final ThemeData dark = _buildTheme();

  static ThemeData _buildTheme() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _starGold,
      brightness: Brightness.dark,
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    ).copyWith(
      // the generated primary is a pale cream; the star's own gold reads far better on black
      primary: _starGold,
      onPrimary: const Color(0xFF251A00),
      // black theme: the page is black and each container level a step lighter
      surface: Colors.black,
      surfaceDim: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF101010),
      surfaceContainer: const Color(0xFF161616),
      surfaceContainerHigh: const Color(0xFF1E1E1E),
      surfaceContainerHighest: const Color(0xFF282828),
      surfaceBright: const Color(0xFF323232),
    );
    // selected things are solid gold with dark text, not a muted tint
    final selectedFill = WidgetStateProperty.resolveWith<Color?>(
      (states) => states.contains(WidgetState.selected) ? scheme.primary : null,
    );
    final selectedText = WidgetStateColor.resolveWith(
      (states) => states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurface,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(backgroundColor: selectedFill, foregroundColor: selectedText),
      ),
      chipTheme: ChipThemeData(
        selectedColor: scheme.primary,
        checkmarkColor: scheme.onPrimary,
        labelStyle: TextStyle(color: selectedText),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        indicatorColor: scheme.primary,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected) ? scheme.onPrimary : scheme.onSurfaceVariant,
          ),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(border: OutlineInputBorder()),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );
  }
}
