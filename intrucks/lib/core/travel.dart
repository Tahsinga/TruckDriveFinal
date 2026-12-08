/// Rough road travel time for a straight-line distance, used where we don't
/// have (or don't want to fetch) a real route, e.g. map pins that refresh
/// every few seconds. Roads are ~30% longer than a straight line; short trips
/// are mostly town driving, long ones mostly highway.
double estimateDriveMinutes(double straightKm) {
  if (straightKm <= 0) return 0;
  final roadKm = straightKm * 1.3;
  final kmh = roadKm < 15 ? 30.0 : (roadKm < 60 ? 50.0 : 70.0);
  return roadKm / kmh * 60;
}

/// "850 m", "3.2 km", "124 km".
String formatKm(double km) {
  if (km < 1) return '${(km * 1000).round()} m';
  return km >= 100 ? '${km.round()} km' : '${km.toStringAsFixed(1)} km';
}

/// "4 min", "1 h 20 min".
String formatMinutes(double minutes) {
  final m = minutes.round().clamp(1, 100000);
  if (m < 60) return '$m min';
  final h = m ~/ 60, r = m % 60;
  return r == 0 ? '$h h' : '$h h $r min';
}
