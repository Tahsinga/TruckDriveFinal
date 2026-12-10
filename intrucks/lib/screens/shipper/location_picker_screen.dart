import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../core/theme.dart';
import '../../core/travel.dart';
import '../../services/route_service.dart';
import '../../widgets/map_truck.dart';

const _pickupColor = AppTheme.amber;
const _dropoffColor = AppTheme.lime;

/// Pick a pickup or drop-off point on the map. While choosing, the whole
/// trip is shown: pickup pin → road route → drop-off pin, with distance and
/// drive time, updating each time you tap.
class LocationPickerScreen extends StatefulWidget {
  final String title;
  final LatLng? initialLocation;

  /// Where to open the map when nothing is picked yet.
  final LatLng? cityCenter;

  /// The other end of the trip (drop-off when picking the pickup, and the
  /// other way round), if it's already set.
  final LatLng? fixedPoint;

  /// Whether this screen is choosing the pickup (start) or the drop-off
  /// (finish). Decides the route's direction and which pin moves.
  final bool isPickup;

  const LocationPickerScreen({
    super.key,
    required this.title,
    this.initialLocation,
    this.cityCenter,
    this.fixedPoint,
    this.isPickup = true,
  });

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  static const _fallback = LatLng(-17.8292, 31.0522);
  final MapController _mapController = MapController();
  final NetworkTileProvider _tileProvider = NetworkTileProvider();
  LatLng? _selected;
  RouteInfo? _route;
  int _routeRequest = 0;

  LatLng? get _start => widget.isPickup ? _selected : widget.fixedPoint;
  LatLng? get _finish => widget.isPickup ? widget.fixedPoint : _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialLocation;
    if (widget.initialLocation == null && widget.cityCenter == null && widget.fixedPoint == null) {
      _locateMe();
    }
    _updateRoute();
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  /// Fetches start → finish. The old route stays on screen until the new
  /// one arrives (no loading popup), and a slow reply to an earlier tap is
  /// ignored so it can't overwrite a newer one.
  Future<void> _updateRoute() async {
    final a = _start, b = _finish;
    if (a == null || b == null) {
      setState(() => _route = null);
      return;
    }
    final request = ++_routeRequest;
    try {
      final info = await RouteService.getRoute(a, b);
      if (!mounted || request != _routeRequest) return;
      setState(() => _route = info);
    } catch (_) {
      // Keep whatever route we had; the pins still show the trip.
    }
  }

  Future<void> _locateMe({bool select = false}) async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        await Geolocator.requestPermission();
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
      );
      if (!mounted) return;
      final me = LatLng(position.latitude, position.longitude);
      _mapController.move(me, 15.5);
      if (select) _select(me);
    } catch (_) {
      // Keep the current view if location is unavailable.
    }
  }

  void _select(LatLng point) {
    HapticFeedback.selectionClick();
    setState(() => _selected = point);
    _updateRoute();
  }

  void _fitTrip() {
    final pts = [?_start, ?_finish];
    if (pts.length < 2) {
      if (pts.isNotEmpty) _mapController.move(pts.first, 15);
      return;
    }
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: pts,
        padding: const EdgeInsets.fromLTRB(56, 120, 56, 80),
        maxZoom: 16,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final start = _start, finish = _finish;
    final both = [?start, ?finish];

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        title: Text(widget.title),
        backgroundColor: AppTheme.darkSurface,
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    backgroundColor: AppTheme.darkBg,
                    initialCenter: _selected ?? widget.cityCenter ?? widget.fixedPoint ?? _fallback,
                    initialZoom: _selected == null && widget.cityCenter != null ? 12.5 : 15.5,
                    // Open showing the whole trip when both ends are known.
                    initialCameraFit: both.length == 2 && both[0] != both[1]
                        ? CameraFit.coordinates(
                            coordinates: both,
                            padding: const EdgeInsets.fromLTRB(56, 120, 56, 80),
                            maxZoom: 16,
                          )
                        : null,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                    ),
                    onTap: (_, point) => _select(point),
                  ),
                  children: [
                    ColorFiltered(
                      colorFilter: AppTheme.mapColorFilter(context) ??
                          const ColorFilter.mode(Colors.transparent, BlendMode.multiply),
                      child: TileLayer(
                        urlTemplate: AppTheme.mapTileUrl(context),
                        userAgentPackageName: 'com.tigerweb.truckrequest',
                        tileProvider: _tileProvider,
                        evictErrorTileStrategy: EvictErrorTileStrategy.notVisibleRespectMargin,
                        tileDisplay: const TileDisplay.fadeIn(),
                      ),
                    ),
                    if (_route != null && start != null && finish != null)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: _route!.points,
                            strokeWidth: 5,
                            color: _dropoffColor,
                            borderStrokeWidth: 2,
                            borderColor: Colors.black.withValues(alpha: 0.4),
                          ),
                        ],
                      ),
                    MarkerLayer(
                      markers: [
                        if (start != null)
                          _pin(start, 'Pickup', Icons.inventory_2_rounded, _pickupColor,
                              moving: widget.isPickup),
                        if (finish != null)
                          _pin(finish, 'Drop-off', Icons.flag_rounded, _dropoffColor,
                              moving: !widget.isPickup),
                      ],
                    ),
                  ],
                ),
                // Hint at the top
                Positioned(
                  left: 16,
                  right: 16,
                  top: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: AppTheme.darkSurface.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppTheme.darkBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.touch_app_rounded,
                            size: 18,
                            color: widget.isPickup ? _pickupColor : _dropoffColor),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Tap the map to set the ${widget.isPickup ? 'pickup' : 'drop-off'} point',
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: Column(
                    children: [
                      if (both.length == 2)
                        _mapButton(Icons.zoom_out_map_rounded, 'Show whole trip', _fitTrip),
                      const SizedBox(height: 10),
                      _mapButton(
                        Icons.my_location_rounded,
                        'Use my location',
                        () => _locateMe(select: true),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _bottomPanel(start, finish),
        ],
      ),
    );
  }

  Marker _pin(LatLng point, String label, IconData icon, Color color, {required bool moving}) {
    const w = 96.0, h = 70.0, circle = 38.0;
    return Marker(
      point: point,
      width: w,
      height: h,
      alignment: Marker.computePixelAlignment(width: w, height: h, left: w / 2, top: circle / 2),
      child: Column(
        children: [
          Container(
            width: circle,
            height: circle,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: moving ? 3 : 2),
              boxShadow: [
                if (moving) BoxShadow(color: color.withValues(alpha: 0.6), blurRadius: 12),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: AppIcon(icon, size: 19, color: AppTheme.ink),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: AppTheme.darkSurface.withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: color.withValues(alpha: 0.6)),
            ),
            child: Text(
              label,
              style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapButton(IconData icon, String tooltip, VoidCallback onTap) {
    return Material(
      color: AppTheme.darkSurface.withValues(alpha: 0.95),
      shape: const CircleBorder(side: BorderSide(color: AppTheme.darkBorder)),
      elevation: 4,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: AppIcon(icon, color: Colors.white),
      ),
    );
  }

  Widget _bottomPanel(LatLng? start, LatLng? finish) {
    String coords(LatLng p) => '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';

    Widget row(Color color, IconData icon, String label, LatLng? p, bool editing) {
      return Row(
        children: [
          AppIcon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(
                        color: color, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                Text(
                  p != null ? coords(p) : (editing ? 'Tap the map' : 'Not set yet'),
                  style: TextStyle(
                    color: p != null ? Colors.white : Colors.white54,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          if (editing)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('Choosing',
                  style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
            ),
        ],
      );
    }

    final route = _route;
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.darkSurface,
        border: Border(top: BorderSide(color: AppTheme.darkBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(_pickupColor, Icons.inventory_2_rounded, 'PICKUP', start, widget.isPickup),
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(width: 2, height: 14, color: Colors.white24),
                ),
              ),
              row(_dropoffColor, Icons.flag_rounded, 'DROP-OFF', finish, !widget.isPickup),
              if (start != null && finish != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: AppTheme.darkSurfaceHigh,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.darkBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.alt_route_rounded, size: 18, color: _dropoffColor),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          route != null
                              ? '${formatKm(route.distanceMeters / 1000)} · '
                                  '${formatMinutes(route.durationSeconds / 60)} drive'
                              : '${formatKm(const Distance().as(LengthUnit.Meter, start, finish) / 1000)} '
                                  'straight line',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _selected == null ? null : () => Navigator.pop(context, _selected),
                icon: const Icon(Icons.check_rounded),
                label: Text('Confirm ${widget.isPickup ? 'pickup' : 'drop-off'}'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.lime,
                  foregroundColor: AppTheme.ink,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(fontFamily: 'Figtree', fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
