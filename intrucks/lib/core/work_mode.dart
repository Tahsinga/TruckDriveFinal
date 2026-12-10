import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The driver's "At work" switch. On: they share their location, show on
/// shippers' maps and see live requests. Off: they're off duty, hidden from
/// shippers and get no new requests (for their safety and rest). Kept across
/// restarts.
class WorkMode {
  WorkMode._();

  static const _key = 'driver_at_work';
  static const _storage = FlutterSecureStorage();

  static final ValueNotifier<bool> atWork = ValueNotifier<bool>(true);
  static Future<void>? _loading;

  /// Reads the saved choice (once).
  static Future<void> load() => _loading ??= () async {
    try {
      final v = await _storage.read(key: _key);
      if (v != null) atWork.value = v == '1';
    } catch (_) {}
  }();

  static Future<void> set(bool on) async {
    atWork.value = on;
    try {
      await _storage.write(key: _key, value: on ? '1' : '0');
    } catch (_) {}
  }
}
