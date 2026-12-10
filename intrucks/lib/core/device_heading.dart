import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_compass/flutter_compass.dart';

/// Which way the truck faces (degrees from north, 0..360). Null until known.
///
/// Driving: the direction of travel, from GPS ([fromMovement]). A phone in
/// a truck can lie any way round, so this is what counts. Stopped: the
/// truck keeps facing the way it was last going. The phone's compass is
/// only used until the first real movement.
///
/// Updates are thinned out (a change of 4° or more) so the map doesn't
/// redraw for sensor jitter.
class DeviceHeading {
  DeviceHeading._();

  static final ValueNotifier<double?> heading = ValueNotifier<double?>(null);
  static StreamSubscription<CompassEvent>? _sub;

  /// Set once a direction of travel is known; the compass is ignored then.
  static bool _fromTravel = false;

  /// Below this speed (m/s, about 7 km/h) GPS direction is unreliable.
  static const _minSpeed = 2.0;

  /// Direction of travel for a fix at [lat],[lng]: the GPS [course] when
  /// moving fast enough, else the bearing from the previous fix if it's far
  /// enough away. Null when standing still (keep the last direction).
  static double? directionOfTravel({
    required double lat,
    required double lng,
    double? speed,
    double? course,
    double? prevLat,
    double? prevLng,
  }) {
    if (speed != null && speed >= _minSpeed && course != null && course >= 0) {
      return (course % 360 + 360) % 360;
    }
    if (prevLat != null && prevLng != null && (speed == null || speed >= 0.8)) {
      if (_metres(prevLat, prevLng, lat, lng) >= 12) {
        return (_bearing(prevLat, prevLng, lat, lng) + 360) % 360;
      }
    }
    return null;
  }

  /// This phone's own new GPS fix: the truck faces the way it's driving.
  static void fromMovement({
    required double lat,
    required double lng,
    required double speed,
    required double course,
    double? prevLat,
    double? prevLng,
  }) {
    final h = directionOfTravel(
      lat: lat,
      lng: lng,
      speed: speed,
      course: course,
      prevLat: prevLat,
      prevLng: prevLng,
    );
    if (h == null) return;
    _fromTravel = true;
    _set(h);
  }

  static void _set(double h) {
    final next = (h % 360 + 360) % 360;
    final prev = heading.value;
    if (prev == null || _diff(prev, next) >= 4) heading.value = next;
  }

  static double _rad(double d) => d * math.pi / 180;

  static double _metres(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = _rad(lat2 - lat1), dLng = _rad(lng2 - lng1);
    final a =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(_rad(lat1)) *
            math.cos(_rad(lat2)) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(a));
  }

  static double _bearing(double lat1, double lng1, double lat2, double lng2) {
    final y = math.sin(_rad(lng2 - lng1)) * math.cos(_rad(lat2));
    final x =
        math.cos(_rad(lat1)) * math.sin(_rad(lat2)) -
        math.sin(_rad(lat1)) * math.cos(_rad(lat2)) * math.cos(_rad(lng2 - lng1));
    return math.atan2(y, x) * 180 / math.pi;
  }
  static int _users = 0;

  static void start() {
    _users++;
    if (_sub != null) return;
    final events = FlutterCompass.events;
    if (events == null) return; // no compass on this phone
    _sub = events.listen((e) {
      final h = e.heading;
      if (h == null || _fromTravel) return;
      _set(h);
    }, onError: (_) {});
  }

  static void stop() {
    if (_users > 0) _users--;
    if (_users > 0) return;
    _sub?.cancel();
    _sub = null;
  }

  static double _diff(double a, double b) {
    final d = (a - b).abs() % 360;
    return d > 180 ? 360 - d : d;
  }
}
