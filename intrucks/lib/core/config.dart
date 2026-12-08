import 'package:flutter/foundation.dart' show kReleaseMode;

/// App-wide configuration.
///
/// Point [apiBase] at your running Django backend:
///   - Flutter web/local PC:    http://localhost:8000/api
///   - Android emulator:        http://10.0.2.2:8000/api
///   - Physical phone on Wi-Fi: http://your-laptop-lan-ip:8000/api
///   - Production:              https://truckrequest.tigerweb.co.zw/api
class AppConfig {
  /// True only for a `--release` build (App Store/Play Store builds, and
  /// `flutter build ios`/`flutter build apk` without a build mode flag
  /// default to release). False for debug and profile builds, i.e. anything
  /// launched via `flutter run` -- that's "test" for our purposes.
  static const bool isProduction = kReleaseMode;

  /// Real production API domain. Requires the server to actually be
  /// reachable there over HTTPS (DNS + TLS cert + DJANGO_ALLOWED_HOSTS
  /// including this domain) before a release build can reach the backend.
  static const String productionApiBase =
      "https://truckrequest.tigerweb.co.zw/api";

  static const String defaultApiBase = "http://localhost:8000/api";

  /// What the app should actually default to: the fixed production domain
  /// in a release build, or the locally-configurable dev default otherwise.
  static String get effectiveDefaultApiBase =>
      isProduction ? productionApiBase : defaultApiBase;

  /// Optional MapTiler key (free tier at maptiler.com) for sharp high-DPI map
  /// tiles and a real dark style. Supplied at run/build time, not committed:
  ///   flutter run --dart-define=MAPTILER_KEY=your_key
  /// Empty -> falls back to OpenStreetMap's public tiles (no key needed).
  static const String mapTilerKey = String.fromEnvironment('MAPTILER_KEY');

  /// How often the driver broadcasts location while online (seconds). The
  /// server drops a driver after 2 minutes of silence, so 20 s is plenty.
  static const int presenceIntervalSec = 20;

  /// How often the map re-fetches nearby loads/trucks while on screen.
  static const int nearbyRefreshSec = 15;

  /// Default map search radius for nearby trucks/loads (km).
  static const double nearbyRadiusKm = 50;
}
