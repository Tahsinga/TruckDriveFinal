import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

class RouteInfo {
  final List<LatLng> points;
  final double distanceMeters;
  final double durationSeconds;

  RouteInfo({
    required this.points,
    required this.distanceMeters,
    required this.durationSeconds,
  });
}

class RouteService {
  static const String _baseUrl = 'https://router.project-osrm.org';

  /// Returns the road-following points and info from [start] to [end].
  static Future<RouteInfo> getRoute(LatLng start, LatLng end) async {
    try {
      // OSRM expects coordinates as lon,lat
      final url = Uri.parse(
        '$_baseUrl/route/v1/driving/'
        '${start.longitude},${start.latitude};'
        '${end.longitude},${end.latitude}'
        '?overview=full&geometries=geojson',
      );

      final response = await http.get(url);

      if (response.statusCode != 200) {
        throw Exception('Failed to load route: ${response.statusCode}');
      }

      final data = jsonDecode(response.body);

      if (data['routes'] == null || (data['routes'] as List).isEmpty) {
        throw Exception('No route found between the two points.');
      }

      final route = data['routes'][0];
      final coords = route['geometry']['coordinates'] as List;
      final distance = (route['distance'] as num).toDouble();
      final duration = (route['duration'] as num).toDouble();

      // GeoJSON gives [lon, lat] -> convert to LatLng(lat, lon)
      final points = coords
          .map((c) => LatLng(c[1] as double, c[0] as double))
          .toList();

      return RouteInfo(
        points: points,
        distanceMeters: distance,
        durationSeconds: duration,
      );
    } catch (e) {
      rethrow;
    }
  }
}
