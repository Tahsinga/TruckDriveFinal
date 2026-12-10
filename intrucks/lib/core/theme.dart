import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' show TileBuilder;

import 'config.dart';

/// innTruck design system: black, lime and white, as on the opening pages.
///
/// [lime] is the brand colour for buttons, icons and highlights; anything
/// drawn on top of it must be [ink], not white. [leaf] is the darker green to
/// use behind white text. [amber] is kept for meaning: loads on the map,
/// trips in progress, warnings.
class AppTheme {
  static const Color lime = Color(0xFF87EE3D);
  static const Color limeSurface = Color(0xFFEAF9DC);
  static const Color leaf = Color(0xFF2B720C);
  static const Color amber = Color(0xFFEF9F27);
  static const Color amberDark = Color(0xFFBA7517);
  static const Color ink = Color(0xFF0B0D0A);
  static const Color slate = Color(0xFF5F6B66);
  static const Color bg = Color(0xFFF2F5EF);

  static const Color darkBg = ink;
  static const Color darkSurface = Color(0xFF151813);
  static const Color darkSurfaceHigh = Color(0xFF1F241C);
  static const Color darkBorder = Color(0xFF343A30);

  /// Big page titles, in Figtree like the rest of the app.
  static const TextStyle headline = TextStyle(
    fontFamily: 'Figtree',
    fontWeight: FontWeight.w800,
    fontSize: 28,
    height: 1.15,
    letterSpacing: -0.6,
    color: Colors.white,
  );

  /// Page header: a darkened truck photo from assets/welcome, so white text
  /// on top stays readable.
  static BoxDecoration photoHeader(String name, {double radius = 0}) =>
      BoxDecoration(
        color: ink,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(radius)),
        image: DecorationImage(
          image: AssetImage('assets/welcome/$name.jpg'),
          fit: BoxFit.cover,
          colorFilter: const ColorFilter.mode(
            Color(0xBF0B0D0A),
            BlendMode.srcOver,
          ),
        ),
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
      isDark(context) ? lime.withValues(alpha: 0.14) : limeSurface;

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
      fontFamily: 'Figtree',
      textTheme: ThemeData.light().textTheme.apply(fontFamily: 'Figtree'),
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
      fontFamily: 'Figtree',
      textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Figtree'),
      colorScheme: ColorScheme.fromSeed(
        seedColor: primary,
        primary: primary,
        secondary: amber,
        surface: darkSurface,
        onPrimary: ink,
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
        titleTextStyle: headline.copyWith(
          color: primaryTextColor,
          fontSize: 21,
          letterSpacing: -0.3,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: ink,
          minimumSize: const Size.fromHeight(52),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Figtree',
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primary,
          minimumSize: const Size.fromHeight(52),
          side: BorderSide(color: primary, width: 1.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Figtree',
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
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
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: primary, width: 1.6),
        ),
      ),
      cardTheme: CardThemeData(
        color: surfaceColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: isDark ? primary.withValues(alpha: 0.16) : limeSurface,
        selectedColor: isDark
            ? primary.withValues(alpha: 0.38)
            : primary.withValues(alpha: 0.16),
        secondarySelectedColor: isDark
            ? primary.withValues(alpha: 0.38)
            : primary.withValues(alpha: 0.16),
        labelStyle: TextStyle(
          fontFamily: 'Figtree',
          color: isDark ? Colors.white : primary,
          fontWeight: FontWeight.w600,
        ),
        side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: primaryTextColor,
        titleTextStyle: TextStyle(
          fontFamily: 'Figtree',
          fontSize: 16,
          color: primaryTextColor,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: 'Figtree',
          fontSize: 14,
          color: secondaryTextColor,
        ),
      ),
      dividerTheme: DividerThemeData(color: borderColor, thickness: 1),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: headline.copyWith(
          color: primaryTextColor,
          fontSize: 21,
          letterSpacing: -0.3,
        ),
        contentTextStyle: TextStyle(
          fontFamily: 'Figtree',
          color: secondaryTextColor,
          fontSize: 14,
        ),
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
        foregroundColor: ink,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surfaceColor,
        surfaceTintColor: Colors.transparent,
        textStyle: TextStyle(fontFamily: 'Figtree', color: primaryTextColor),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: isDark ? darkSurfaceHigh : ink,
        contentTextStyle: const TextStyle(
          fontFamily: 'Figtree',
          color: Colors.white,
        ),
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
        headerForegroundColor: ink,
      ),
    );
  }
}
