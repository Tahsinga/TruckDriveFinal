import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show TileBuilder;
import 'package:google_fonts/google_fonts.dart';

import 'config.dart';

/// Dynamic Teal & Amber design system — clean, modern, freight-friendly.
class AppTheme {
  static const Color teal = Color(0xFF0F6E56);
  static const Color tealLight = Color(0xFF1D9E75);
  static const Color tealSurface = Color(0xFFE1F5EE);
  static const Color amber = Color(0xFFEF9F27);
  static const Color amberDark = Color(0xFFBA7517);
  static const Color ink = Color(0xFF18201D);
  static const Color slate = Color(0xFF5F6B66);
  static const Color bg = Color(0xFFF6F8F7);

  static const Color darkBg = Color(0xFF0F1512);
  static const Color darkSurface = Color(0xFF18201D);
  static const Color darkSurfaceHigh = Color(0xFF202A26);
  static const Color darkBorder = Color(0xFF2D3A35);

  /// Background for the opening pages (splash, connect, login, sign up):
  /// the same deep green as inside the app, with a soft teal glow at the top.
  static const LinearGradient welcomeGradient = LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: [Color(0xFF173A2F), Color(0xFF12201B), darkBg],
    stops: [0.0, 0.45, 1.0],
  );

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;
  static Color background(BuildContext context) =>
      isDark(context) ? darkBg : bg;
  static Color surface(BuildContext context) =>
      isDark(context) ? darkSurface : Colors.white;
  static Color surfaceHigh(BuildContext context) =>
      isDark(context) ? darkSurfaceHigh : Colors.white;
  static Color primaryText(BuildContext context) =>
      isDark(context) ? Colors.white : ink;
  static Color secondaryText(BuildContext context) =>
      isDark(context) ? Colors.white70 : slate;
  static Color border(BuildContext context) =>
      isDark(context) ? darkBorder : const Color(0xFFE2E8E5);
  static Color softAccent(BuildContext context) =>
      isDark(context) ? teal.withValues(alpha: 0.22) : tealSurface;

  static bool get hasMapTilerKey => AppConfig.mapTilerKey.isNotEmpty;

  /// Map tile source. CARTO basemaps now require an API key (every tile
  /// came back as an "API KEY REQUIRED" image), so:
  ///  - with MAPTILER_KEY: MapTiler streets, already @2x (sharp on phones),
  ///    with a native dark style;
  ///  - without: OpenStreetMap public tiles. Fine for development/light use;
  ///    OSM's tile policy forbids heavy production traffic, so set a key
  ///    before release.
  /// Both are already the right resolution, so TileLayers must NOT set
  /// retinaMode (that would fetch 4x the tiles).
  static String mapTileUrl(BuildContext context) {
    if (hasMapTilerKey) {
      final style = isDark(context) ? 'streets-v2-dark' : 'streets-v2';
      return 'https://api.maptiler.com/maps/$style/256/{z}/{x}/{y}@2x.png'
          '?key=${AppConfig.mapTilerKey}';
    }
    return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  }

  /// Dark-mode filter for tiles that have no dark style (OSM): invert, then
  /// rotate hue 180° so water stays blue and parks stay green while land
  /// goes dark. MapTiler has its own dark style, so no filter there.
  static ColorFilter? mapColorFilter(BuildContext context) {
    if (!isDark(context) || hasMapTilerKey) return null;
    return const ColorFilter.matrix(<double>[
      0.574,
      -1.430,
      -0.144,
      0,
      255,
      -0.426,
      -0.430,
      -0.144,
      0,
      255,
      -0.426,
      -1.430,
      0.856,
      0,
      255,
      0,
      0,
      0,
      1,
      0,
    ]);
  }

  /// Per-tile builder applying [mapColorFilter], for TileLayers that aren't
  /// already wrapped in a ColorFiltered.
  static TileBuilder? mapTileBuilder(BuildContext context) {
    final filter = mapColorFilter(context);
    if (filter == null) return null;
    return (context, tileWidget, tile) =>
        ColorFiltered(colorFilter: filter, child: tileWidget);
  }

  static ThemeData light(Color primary) {
    final base = ThemeData(
      useMaterial3: true,
      textTheme: GoogleFonts.robotoTextTheme(),
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        primary: primary,
        secondary: amber,
        surface: Colors.white,
        onSurface: ink,
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: bg,
    );

    return _customizations(base, Brightness.light, primary);
  }

  static ThemeData dark(Color primary) {
    final base = ThemeData(
      useMaterial3: true,
      textTheme: GoogleFonts.robotoTextTheme(ThemeData.dark().textTheme),
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        primary: primary,
        secondary: amber,
        surface: darkSurface,
        onPrimary: Colors.white,
        onSecondary: ink,
        onSurface: Colors.white,
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: darkBg,
    );

    return _customizations(base, Brightness.dark, primary);
  }

  static ThemeData _customizations(
    ThemeData base,
    Brightness brightness,
    Color primary,
  ) {
    final isDark = brightness == Brightness.dark;
    final primaryTextColor = isDark ? Colors.white : ink;
    final secondaryTextColor = isDark ? Colors.white70 : slate;
    final surfaceColor = isDark ? darkSurface : Colors.white;
    final surfaceHighColor = isDark ? darkSurfaceHigh : Colors.white;
    final borderColor = isDark ? Colors.white12 : const Color(0xFFE2E8E5);

    return base.copyWith(
      canvasColor: surfaceColor,
      splashColor: primary.withValues(alpha: 0.12),
      highlightColor: primary.withValues(alpha: 0.08),
      textTheme: base.textTheme.apply(
        bodyColor: primaryTextColor,
        displayColor: primaryTextColor,
      ),
      iconTheme: IconThemeData(color: primaryTextColor),
      appBarTheme: AppBarTheme(
        backgroundColor: surfaceColor,
        foregroundColor: primaryTextColor,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: primaryTextColor,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(52),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          minimumSize: const Size.fromHeight(52),
          side: BorderSide(color: primary, width: 1.4),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceHighColor,
        labelStyle: TextStyle(color: secondaryTextColor),
        hintStyle: TextStyle(color: secondaryTextColor),
        prefixIconColor: secondaryTextColor,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide(color: primary, width: 1.6),
        ),
      ),
      cardTheme: CardThemeData(
        color: surfaceColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(5),
          side: BorderSide(color: borderColor),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: isDark ? primary.withValues(alpha: 0.2) : tealSurface,
        selectedColor: isDark
            ? primary.withValues(alpha: 0.38)
            : primary.withValues(alpha: 0.16),
        secondarySelectedColor: isDark
            ? primary.withValues(alpha: 0.38)
            : primary.withValues(alpha: 0.16),
        labelStyle: TextStyle(
          color: isDark ? Colors.white : primary,
          fontWeight: FontWeight.w600,
        ),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: primaryTextColor,
        titleTextStyle: TextStyle(color: primaryTextColor),
        subtitleTextStyle: TextStyle(color: secondaryTextColor),
      ),
      dividerTheme: DividerThemeData(color: borderColor, thickness: 1),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: primaryTextColor,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(color: secondaryTextColor, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: surfaceColor,
        selectedItemColor: primary,
        unselectedItemColor: secondaryTextColor,
        type: BottomNavigationBarType.fixed,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaceColor,
        indicatorColor: primary.withValues(alpha: isDark ? 0.28 : 0.14),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? primary
                : secondaryTextColor,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.selected)
                ? primary
                : secondaryTextColor,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w700
                : FontWeight.w500,
          ),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: Colors.white,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceColor,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(color: primaryTextColor),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? darkSurfaceHigh : ink,
        contentTextStyle: const TextStyle(color: Colors.white),
        behavior: SnackBarBehavior.floating,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primary
              : secondaryTextColor,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primary.withValues(alpha: 0.35)
              : secondaryTextColor.withValues(alpha: 0.22),
        ),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        headerBackgroundColor: primary,
        headerForegroundColor: Colors.white,
      ),
    );
  }
}
