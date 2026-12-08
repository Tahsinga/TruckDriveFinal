import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum ThemeModeOption { light, dark, system }

class ThemeProvider extends ChangeNotifier {
  final _storage = const FlutterSecureStorage();
  ThemeModeOption _themeMode = ThemeModeOption.system;
  Color _primaryColor = const Color(0xFF0F6E56); // Default Teal

  ThemeModeOption get themeModeOption => _themeMode;
  Color get primaryColor => _primaryColor;

  ThemeMode get themeMode {
    switch (_themeMode) {
      case ThemeModeOption.light:
        return ThemeMode.light;
      case ThemeModeOption.dark:
        return ThemeMode.dark;
      case ThemeModeOption.system:
        return ThemeMode.system;
    }
  }

  ThemeProvider() {
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final savedTheme = await _storage.read(key: 'theme_mode');
    if (savedTheme != null) {
      _themeMode = ThemeModeOption.values.firstWhere(
        (e) => e.name == savedTheme,
        orElse: () => ThemeModeOption.system,
      );
    }
    
    final savedColor = await _storage.read(key: 'primary_color');
    if (savedColor != null) {
      try {
        _primaryColor = Color(int.parse(savedColor, radix: 16));
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeModeOption mode) async {
    _themeMode = mode;
    await _storage.write(key: 'theme_mode', value: mode.name);
    notifyListeners();
  }

  Future<void> setPrimaryColor(Color color) async {
    _primaryColor = color;
    await _storage.write(key: 'primary_color', value: color.toARGB32().toRadixString(16));
    notifyListeners();
  }

  void toggleDarkMode(bool isDark) {
    setThemeMode(isDark ? ThemeModeOption.dark : ThemeModeOption.light);
  }

  bool isDarkMode(BuildContext context) {
    if (_themeMode == ThemeModeOption.system) {
      return MediaQuery.of(context).platformBrightness == Brightness.dark;
    }
    return _themeMode == ThemeModeOption.dark;
  }
}
