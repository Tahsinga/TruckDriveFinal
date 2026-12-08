import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

/// A named area (a city or a country) with its outer edges, as a box.
class Place {
  final String name;
  final double south, north, west, east;

  const Place(this.name, this.south, this.north, this.west, this.east);

  bool contains(double lat, double lng) =>
      lat >= south && lat <= north && lng >= west && lng <= east;

  /// Distance (km) from a point inside the place to its farthest corner,
  /// so a search of that radius covers the whole place.
  double coverRadiusKm(double lat, double lng) {
    double far = 0;
    for (final c in [
      (south, west),
      (south, east),
      (north, west),
      (north, east),
    ]) {
      far = math.max(far, distanceKm(lat, lng, c.$1, c.$2));
    }
    return far + 1;
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    's': south,
    'n': north,
    'w': west,
    'e': east,
  };

  static Place? fromJson(dynamic j) {
    if (j is! Map) return null;
    final s = (j['s'] as num?)?.toDouble(), n = (j['n'] as num?)?.toDouble();
    final w = (j['w'] as num?)?.toDouble(), e = (j['e'] as num?)?.toDouble();
    final name = j['name'];
    if (s == null || n == null || w == null || e == null || name is! String) {
      return null;
    }
    return Place(name, s, n, w, e);
  }
}

double distanceKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  double rad(double d) => d * math.pi / 180;
  final dLat = rad(lat2 - lat1), dLng = rad(lng2 - lng1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(rad(lat1)) *
          math.cos(rad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.asin(math.min(1, math.sqrt(a)));
}

/// Works out which city and country a position is in, using OpenStreetMap's
/// free place-name service (Nominatim). Two small requests; callers cache
/// the answer and only ask again after moving a long way.
class PlaceLookup {
  static const _host = 'nominatim.openstreetmap.org';
  // Nominatim asks every app to identify itself.
  static const _headers = {'User-Agent': 'TruckRequest-App/1.0'};

  static Future<(Place?, Place?)> cityAndCountry(double lat, double lng) async {
    final city = await _reverse(
      lat,
      lng,
      zoom: 10,
      nameKeys: const [
        'city',
        'town',
        'municipality',
        'village',
        'county',
        'state_district',
      ],
    );
    // Be polite to the free service: max one request a second.
    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final country = await _reverse(
      lat,
      lng,
      zoom: 3,
      nameKeys: const ['country'],
    );
    return (city, country);
  }

  static Future<Place?> _reverse(
    double lat,
    double lng, {
    required int zoom,
    required List<String> nameKeys,
  }) async {
    try {
      final uri = Uri.https(_host, '/reverse', {
        'format': 'jsonv2',
        'lat': '$lat',
        'lon': '$lng',
        'zoom': '$zoom',
        'accept-language': 'en',
      });
      final res = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body);
      if (j is! Map) return null;
      final address = j['address'];
      String? name;
      if (address is Map) {
        for (final k in nameKeys) {
          final v = address[k];
          if (v is String && v.trim().isNotEmpty) {
            name = v.trim();
            break;
          }
        }
      }
      name ??= j['name'] is String && (j['name'] as String).isNotEmpty
          ? j['name'] as String
          : null;
      // boundingbox: [south, north, west, east] as strings.
      final box = j['boundingbox'];
      if (name == null || box is! List || box.length < 4) return null;
      final b = box.map((v) => double.tryParse('$v')).toList();
      if (b.any((v) => v == null)) return null;
      return Place(name, b[0]!, b[1]!, b[2]!, b[3]!);
    } catch (_) {
      return null;
    }
  }
}
