/// App-wide configuration.
class AppConfig {
  /// The backend API every build (debug and release) talks to.
  ///
  /// To test against a Django server on the PC instead, override it:
  ///   flutter run --dart-define=API_BASE=http://10.0.2.2:8000/api
  /// (10.0.2.2 is the Android emulator; use the PC's LAN IP for a phone.)
  /// The value must end in `/api`, with no trailing slash.
  static const String apiBase = String.fromEnvironment(
    'API_BASE',
    defaultValue: 'https://truckdrive.77-216-200-15.sslip.io/api',
  );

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
