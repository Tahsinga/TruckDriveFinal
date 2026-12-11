import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'complete_trip_screen.dart';
import 'pod_screen.dart';
import '../../core/device_heading.dart';
import '../../core/api_client.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/auth_provider.dart';
import '../../providers/market_provider.dart';
import '../../providers/messaging_provider.dart';
import '../../providers/notification_provider.dart';
import '../../services/route_service.dart';
import '../../widgets/rate_sheet.dart';
import '../../widgets/rating_badge.dart';
import '../../widgets/status_pill.dart';
import '../live_voice_call_screen.dart';
import '../messaging_screen.dart';
import '../../widgets/map_truck.dart';

// Route colours: truck → pickup, then pickup → drop-off.
const _toPickupColor = AppTheme.amber;
const _deliveryColor = AppTheme.lime;
const _muted = Colors.white70;

/// Live trip view for both sides. The driver shares their location; the
/// shipper watches the truck. The map shows the truck's way to the pickup
/// (amber) and the delivery route from pickup to drop-off (green).
class TripTrackScreen extends StatefulWidget {
  final Trip trip;
  const TripTrackScreen({super.key, required this.trip});

  @override
  State<TripTrackScreen> createState() => _TripTrackScreenState();
}

class _TripTrackScreenState extends State<TripTrackScreen> {
  final MapController _mapController = MapController();
  final NetworkTileProvider _tileProvider = NetworkTileProvider();

  // Trip details sheet: drag it down to see the map, up for all details.
  final DraggableScrollableController _sheet = DraggableScrollableController();
  static const double _sheetMin = 0.17; // handle + headline
  static const double _sheetMid = 0.45; // opens here
  // Everything, but stops below the top bar so Back stays reachable.
  static const double _sheetMax = 0.84;

  void _toggleSheet() {
    if (!_sheet.isAttached) return;
    HapticFeedback.selectionClick();
    _sheet.animateTo(
      _sheet.size < (_sheetMin + _sheetMid) / 2 ? _sheetMid : _sheetMin,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }
  StreamSubscription<Position>? _positionSub;
  WebSocketChannel? _locationChannel;
  StreamSubscription<dynamic>? _locationSocketSub;
  bool _isDriver = false;
  bool _socketConnected = false;
  bool _follow = true;
  bool _updating = false;
  LatLng? _truck;

  /// Which way the truck is driving (degrees from north); kept while it
  /// stands still.
  double? _truckHeading;

  /// Moves the truck to [p], turning it to its direction of travel.
  void _moveTruck(LatLng p, {double? speed, double? course}) {
    final h = DeviceHeading.directionOfTravel(
      lat: p.latitude,
      lng: p.longitude,
      speed: speed,
      course: course,
      prevLat: _truck?.latitude,
      prevLng: _truck?.longitude,
    );
    if (h != null) _truckHeading = h;
    _truck = p;
  }
  double? _speedMps;
  double? _etaSeconds;
  String _status = '';

  /// Stars I gave on this trip (null = not rated yet).
  int? _myRating;
  NotificationProvider? _notificationProvider;

  // Pickup → drop-off (fetched once).
  RouteInfo? _deliveryRoute;
  // Truck → pickup (refetched as the truck moves, while not yet picked up).
  RouteInfo? _pickupRoute;
  LatLng? _pickupRouteFrom;
  bool _fetchingPickupRoute = false;

  static const _fallback = LatLng(-17.8292, 31.0522);
  static const int _locationShareDistanceMeters = 10;
  // Re-route to the pickup once the truck has moved this far.
  static const double _rerouteMeters = 400;

  Load? get _load => widget.trip.load;

  LatLng? get _origin => (_load?.originLat != null && _load?.originLng != null)
      ? LatLng(_load!.originLat!, _load!.originLng!)
      : null;

  LatLng? get _destination => (_load?.destLat != null && _load?.destLng != null)
      ? LatLng(_load!.destLat!, _load!.destLng!)
      : null;

  /// Before pickup the truck is still on its way to the pickup point.
  bool get _headingToPickup => _status == 'assigned';

  @override
  void initState() {
    super.initState();
    _status = widget.trip.status;
    _myRating = widget.trip.myRating;
    if (widget.trip.currentLat != null && widget.trip.currentLng != null) {
      _truck = LatLng(widget.trip.currentLat!, widget.trip.currentLng!);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _isDriver = context.read<AuthProvider>().user?.isDriver ?? false;
      _connectLocationSocket();
      _fetchDeliveryRoute();
      if (_isDriver && _truck == null) _locateDriverOnce();
      _maybeFetchPickupRoute();
      _notificationProvider = context.read<NotificationProvider>()
        ..addListener(_onNotificationsChanged);
      // LiveSync re-fetches trips on live events / reconnects; follow it so
      // e.g. "Delivered" appears here without leaving the screen.
      _market = context.read<MarketProvider>()..addListener(_onMarketChanged);
    });
  }

  MarketProvider? _market;

  void _onMarketChanged() {
    if (!mounted) return;
    for (final t in _market?.trips ?? const <Trip>[]) {
      if (t.id == widget.trip.id) {
        if (t.status != _status || t.myRating != _myRating) {
          setState(() {
            _status = t.status;
            _myRating = t.myRating ?? _myRating;
          });
        }
        return;
      }
    }
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _locationSocketSub?.cancel();
    _locationChannel?.sink.close();
    _notificationProvider?.removeListener(_onNotificationsChanged);
    _market?.removeListener(_onMarketChanged);
    _sheet.dispose();
    _mapController.dispose();
    super.dispose();
  }

  // Trip status changes made by the other party arrive over the
  // notifications socket rather than the location one.
  void _onNotificationsChanged() {
    final list = _notificationProvider?.notifications;
    if (!mounted || list == null || list.isEmpty) return;
    final data = list.first.data;
    final newStatus = data['status'];
    if (data['trip_id'] == widget.trip.id && newStatus is String && newStatus != _status) {
      setState(() => _status = newStatus);
    }
  }

  AppUser? _otherParty() => _isDriver ? _load?.shipper : widget.trip.bid?.driver;

  // ---- Routes -------------------------------------------------------------

  Future<void> _fetchDeliveryRoute() async {
    final a = _origin, b = _destination;
    if (a == null || b == null) return;
    try {
      final info = await RouteService.getRoute(a, b);
      if (mounted) setState(() => _deliveryRoute = info);
    } catch (e) {
      debugPrint('Delivery route error: $e');
    }
  }

  Future<void> _maybeFetchPickupRoute() async {
    final from = _truck, to = _origin;
    if (!_headingToPickup || from == null || to == null || _fetchingPickupRoute) return;
    final last = _pickupRouteFrom;
    if (last != null && const Distance().as(LengthUnit.Meter, last, from) < _rerouteMeters) {
      return;
    }
    _fetchingPickupRoute = true;
    try {
      final info = await RouteService.getRoute(from, to);
      if (mounted) {
        setState(() {
          _pickupRoute = info;
          _pickupRouteFrom = from;
        });
      }
    } catch (e) {
      debugPrint('Pickup route error: $e');
    } finally {
      _fetchingPickupRoute = false;
    }
  }

  Future<void> _locateDriverOnce() async {
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (!mounted) return;
      setState(() => _truck = LatLng(p.latitude, p.longitude));
      _maybeFetchPickupRoute();
    } catch (_) {}
  }

  // ---- Live location ------------------------------------------------------

  Uri _buildLocationWsUri(int userId, String? token) {
    final apiUri = Uri.parse(ApiClient.instance.baseUrl);
    return Uri(
      scheme: apiUri.scheme == 'https' ? 'wss' : 'ws',
      host: apiUri.host,
      port: apiUri.port, // always explicit: Dart reports port 0 for a portless wss:// URI
      path: '/ws/location/${widget.trip.id}/$userId/',
      queryParameters: token == null || token.isEmpty ? null : {'token': token},
    );
  }

  Future<void> _connectLocationSocket() async {
    final user = context.read<AuthProvider>().user;
    if (user == null || !mounted) return;
    try {
      await _locationSocketSub?.cancel();
      _locationSocketSub = null;
      _locationChannel?.sink.close();

      final token = await ApiClient.instance.getFreshAccessToken();
      final channel = WebSocketChannel.connect(_buildLocationWsUri(user.id, token));
      await channel.ready.timeout(const Duration(seconds: 10));
      if (!mounted) {
        channel.sink.close();
        return;
      }
      setState(() {
        _locationChannel = channel;
        _socketConnected = true;
      });
      _locationSocketSub = channel.stream.listen(
        _onLocationSocketData,
        onError: (_) {
          if (mounted) setState(() => _socketConnected = false);
        },
        onDone: () {
          if (mounted) setState(() => _socketConnected = false);
        },
      );
      if (_isDriver) _startLocationSharing();
    } catch (_) {
      if (mounted) setState(() => _socketConnected = false);
    }
  }

  void _onLocationSocketData(dynamic raw) {
    try {
      final data = raw is String ? jsonDecode(raw) as Map<String, dynamic> : raw;
      if (data is! Map<String, dynamic>) return;
      final type = data['type'];
      if (type != 'location' && type != 'ack') return;

      final location = data['location'];
      final latRaw = location is Map<String, dynamic> ? location['lat'] : data['lat'];
      final lngRaw = location is Map<String, dynamic> ? location['lng'] : data['lng'];
      if (latRaw == null || lngRaw == null) return;

      final p = LatLng((latRaw as num).toDouble(), (lngRaw as num).toDouble());
      final speedRaw = data['speed'];
      final headingRaw = data['heading'];
      final etaRaw = data['eta_seconds'];
      if (!mounted) return;
      setState(() {
        _moveTruck(
          p,
          speed: speedRaw is num ? speedRaw.toDouble() : null,
          course: headingRaw is num ? headingRaw.toDouble() : null,
        );
        if (speedRaw is num) _speedMps = speedRaw.toDouble();
        if (etaRaw is num) _etaSeconds = etaRaw.toDouble();
      });
      if (_follow) _mapController.move(p, _mapController.camera.zoom);
      _maybeFetchPickupRoute();
    } catch (_) {}
  }

  void _startLocationSharing() {
    _positionSub?.cancel();
    _shareCurrentLocationOnce();
    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: _locationShareDistanceMeters,
      ),
    ).listen(_sharePosition, onError: (_) {});
  }

  Future<void> _shareCurrentLocationOnce() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      await _sharePosition(position);
    } catch (_) {}
  }

  Future<void> _sharePosition(Position position) async {
    try {
      final channel = _locationChannel;
      if (channel == null || !_socketConnected || !mounted) return;
      setState(() {
        _moveTruck(
          LatLng(position.latitude, position.longitude),
          speed: position.speed,
          course: position.heading,
        );
        _speedMps = position.speed;
      });
      channel.sink.add(jsonEncode({
        'type': 'location',
        'lat': position.latitude,
        'lng': position.longitude,
        'speed': position.speed,
        'heading': position.heading,
      }));
      _maybeFetchPickupRoute();
    } catch (_) {}
  }

  // ---- Actions ------------------------------------------------------------

  Future<void> _advance(String next) async {
    setState(() => _updating = true);
    try {
      await context.read<MarketProvider>().updateTripStatus(widget.trip.id, next);
      if (mounted) setState(() => _status = next);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update the trip: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _deliver() async {
    final ok = await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => CompleteTripScreen(trip: widget.trip)),
    );
    if (ok == true && mounted) {
      setState(() => _status = 'delivered');
      context.read<MarketProvider>().fetchTrips();
    }
  }

  Future<void> _confirmAndPay() async {
    setState(() => _updating = true);
    try {
      await context.read<MarketProvider>().completeTrip(widget.trip.id);
      if (mounted) setState(() => _status = 'completed');
      // Straight away: how was the driver?
      if (!mounted) return;
      final market = context.read<MarketProvider>();
      if (_myRating == null && await market.claimRatingPrompt(widget.trip.id) && mounted) {
        setState(() => _updating = false);
        await _rateDriver();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not complete the trip: $e'), backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  Future<void> _rateDriver() async {
    final d = widget.trip.bid?.driver;
    final name = d == null
        ? 'your driver'
        : ([d.firstName, d.lastName].where((p) => p != null && p.trim().isNotEmpty).join(' ').trim().isNotEmpty
            ? [d.firstName, d.lastName].where((p) => p != null && p.trim().isNotEmpty).join(' ')
            : d.username);
    final stars = await showRateSheet(context, tripId: widget.trip.id, personName: name);
    if (stars != null && mounted) {
      setState(() => _myRating = stars);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Thanks! You gave $stars star${stars == 1 ? '' : 's'}.')),
      );
    }
  }

  Future<void> _confirmCancelTrip() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel trip?'),
        content: const Text(
          'This cancels the trip and refunds any escrowed payment. This cannot be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Yes, cancel'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await context.read<MarketProvider>().cancelTrip(widget.trip.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Could not cancel trip: $e')));
      }
    }
  }

  Future<void> _openChat() async {
    final roomId = await context.read<MessagingProvider>().messageOnTrip(widget.trip.id);
    if (!mounted || roomId == null) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => Basic(preferredRoomId: roomId)));
  }

  Future<void> _call() async {
    final authUser = context.read<AuthProvider>().user;
    final other = _otherParty();
    if (authUser == null || other == null) return;
    String? callId;
    try {
      final response = await ApiClient.instance.dio.post(
        '/calling/sessions/',
        data: {'caller_id': authUser.id, 'callee_id': other.id, 'call_type': 'audio'},
      );
      final data = response.data;
      if (data is Map<String, dynamic>) callId = (data['call_id'] ?? data['callId'])?.toString();
    } catch (e) {
      debugPrint('Error creating call session: $e');
    }
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LiveVoiceCallScreen(
          targetUserId: other.id,
          targetLabel: other.username.isNotEmpty ? other.username : 'User #${other.id}',
          isCaller: true,
          existingCallId: callId,
        ),
      ),
    );
  }

  Future<void> _completeStop(LoadStop stop) async {
    if (stop.id == null) return;
    final market = context.read<MarketProvider>();
    final ok = await market.completeStop(widget.trip.id, stop.id!);
    if (!ok && mounted && market.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(market.error!), backgroundColor: Colors.redAccent),
      );
    }
  }

  void _fitAll() {
    final pts = [?_truck, ?_origin, ?_destination];
    if (pts.length < 2) {
      if (pts.isNotEmpty) _mapController.move(pts.first, 14);
      return;
    }
    setState(() => _follow = false);
    final sheetPx = MediaQuery.of(context).size.height *
        (_sheet.isAttached ? _sheet.size : _sheetMid);
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: pts,
        padding: EdgeInsets.fromLTRB(48, 140, 48, sheetPx + 24),
      ),
    );
  }

  void _showShareTrackingSheet(String trackingCode) {
    final link = ApiClient.instance.trackingUrl(trackingCode);
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Share tracking',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white)),
              const SizedBox(height: 6),
              const Text(
                "Anyone with this link can see this shipment's status without logging in — "
                'handy for a customer waiting on delivery.',
                style: TextStyle(color: _muted),
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                decoration: BoxDecoration(
                  color: AppTheme.darkSurfaceHigh,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.darkBorder),
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(link, style: const TextStyle(color: Colors.white))),
                    IconButton(
                      tooltip: 'Copy link',
                      icon: const Icon(Icons.copy_rounded, size: 18, color: _deliveryColor),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: link));
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                          const SnackBar(content: Text('Tracking link copied')),
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Center(
                child: Text('Code: $trackingCode',
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, letterSpacing: 2, color: _muted)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- Formatting ---------------------------------------------------------

  String _km(double meters) {
    final km = meters / 1000;
    return km >= 100 ? '${km.round()} km' : '${km.toStringAsFixed(1)} km';
  }

  String _duration(double seconds) {
    final m = (seconds / 60).round();
    if (m < 60) return '$m min';
    return '${m ~/ 60}h ${m % 60}m';
  }

  /// Time left: the live ETA if the server sent one, else route estimates.
  String? get _etaText {
    if (_etaSeconds != null && _etaSeconds! > 0) return _duration(_etaSeconds!);
    double total = 0;
    if (_headingToPickup && _pickupRoute != null) total += _pickupRoute!.durationSeconds;
    if (_deliveryRoute != null && _status != 'delivered' && _status != 'completed') {
      total += _deliveryRoute!.durationSeconds;
    }
    return total > 0 ? _duration(total) : null;
  }

  // ---- Build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final origin = _origin, destination = _destination;
    final initialPts = [?_truck, ?origin, ?destination];

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              backgroundColor: AppTheme.darkBg,
              initialCenter: _truck ?? origin ?? _fallback,
              initialZoom: 12,
              initialCameraFit: initialPts.length >= 2
                  ? CameraFit.coordinates(
                      coordinates: initialPts,
                      padding: const EdgeInsets.fromLTRB(48, 140, 48, 380),
                    )
                  : null,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onPositionChanged: (_, hasGesture) {
                if (hasGesture && _follow) setState(() => _follow = false);
              },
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
              PolylineLayer(
                polylines: [
                  if (_deliveryRoute != null)
                    Polyline(
                      points: _deliveryRoute!.points,
                      strokeWidth: 5,
                      color: _deliveryColor.withValues(alpha: _headingToPickup ? 0.75 : 1),
                      borderStrokeWidth: 2,
                      borderColor: Colors.black.withValues(alpha: 0.35),
                    ),
                  if (_headingToPickup && _pickupRoute != null)
                    Polyline(
                      points: _pickupRoute!.points,
                      strokeWidth: 5,
                      color: _toPickupColor,
                      borderStrokeWidth: 2,
                      borderColor: Colors.black.withValues(alpha: 0.35),
                      pattern: StrokePattern.dashed(segments: const [14, 8]),
                    ),
                ],
              ),
              MarkerLayer(
                markers: [
                  if (origin != null)
                    Marker(
                      point: origin,
                      width: 44,
                      height: 44,
                      child: const _MapPin(icon: Icons.inventory_2_rounded, color: _toPickupColor),
                    ),
                  if (destination != null)
                    Marker(
                      point: destination,
                      width: 44,
                      height: 44,
                      child: const _MapPin(icon: Icons.flag_rounded, color: _deliveryColor),
                    ),
                  if (_truck != null)
                    Marker(
                      point: _truck!,
                      width: 60,
                      height: 60,
                      child: _TruckMarker(heading: _truckHeading),
                    ),
                ],
              ),
            ],
          ),
          _topBar(context),
          Positioned(
            right: 14,
            top: MediaQuery.of(context).padding.top + 76,
            child: Column(
              children: [
                _MapButton(icon: Icons.zoom_out_map_rounded, tooltip: 'Show whole trip', onTap: _fitAll),
                const SizedBox(height: 8),
                if (_truck != null)
                  _MapButton(
                    icon: _follow ? Icons.gps_fixed_rounded : Icons.gps_not_fixed_rounded,
                    tooltip: 'Follow the truck',
                    active: _follow,
                    onTap: () {
                      setState(() => _follow = true);
                      _mapController.move(_truck!, 15);
                    },
                  ),
              ],
            ),
          ),
          Positioned(
            left: 14,
            top: MediaQuery.of(context).padding.top + 76,
            child: _Legend(showPickupLeg: _headingToPickup && _pickupRoute != null),
          ),
          DraggableScrollableSheet(
            controller: _sheet,
            initialChildSize: _sheetMid,
            minChildSize: _sheetMin,
            maxChildSize: _sheetMax,
            snap: true,
            snapSizes: const [_sheetMin, _sheetMid, _sheetMax],
            builder: (context, scroll) => _bottomPanel(context, scroll),
          ),
        ],
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    return Positioned(
      left: 12,
      right: 12,
      top: MediaQuery.of(context).padding.top + 8,
      child: Container(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
        decoration: BoxDecoration(
          color: AppTheme.darkSurface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppTheme.darkBorder),
          boxShadow: [
            BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 16, offset: const Offset(0, 6)),
          ],
        ),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _load?.title ?? 'Trip #${widget.trip.id}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 15),
                  ),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _socketConnected ? const Color(0xFF2ECC71) : Colors.white38,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _socketConnected ? 'Live' : 'Connecting…',
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (widget.trip.trackingCode != null)
              IconButton(
                tooltip: 'Share tracking link',
                icon: const Icon(Icons.ios_share_rounded, color: Colors.white),
                onPressed: () => _showShareTrackingSheet(widget.trip.trackingCode!),
              ),
            if (_status == 'assigned')
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
                color: AppTheme.darkSurfaceHigh,
                onSelected: (v) {
                  if (v == 'cancel') _confirmCancelTrip();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'cancel',
                    child: Text('Cancel trip', style: TextStyle(color: Colors.redAccent)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _bottomPanel(BuildContext context, ScrollController scroll) {
    final load = _load;
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.darkSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: const Border(top: BorderSide(color: AppTheme.darkBorder)),
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 20, offset: const Offset(0, -6)),
        ],
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          // Shared with the sheet: scrolling at the top drags the sheet.
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Grab handle: drag, or tap to switch between map and details.
              Semantics(
                button: true,
                label: 'Show more map or more details',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggleSheet,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    child: Center(
                      child: Container(
                        width: 44,
                        height: 5,
                        decoration: BoxDecoration(
                          color: Colors.white38,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _headline(),
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                    ),
                  ),
                  StatusPill(_status),
                ],
              ),
              const SizedBox(height: 14),
              _ProgressSteps(status: _status),
              const SizedBox(height: 16),
              _stats(),
              const SizedBox(height: 14),
              _personCard(),
              const SizedBox(height: 14),
              if (load != null) _routeCard(load),
              if ((load?.stops ?? const []).isNotEmpty) ...[
                const SizedBox(height: 14),
                _stopsCard(load!),
              ],
              ..._actions(),
            ],
          ),
        ),
      ),
    );
  }

  String _headline() {
    switch (_status) {
      case 'assigned':
        return _isDriver ? 'Head to the pickup' : 'Driver is on the way to pickup';
      case 'picked_up':
        return 'Cargo picked up';
      case 'in_transit':
        return _isDriver ? 'Deliver the load' : 'On the way to drop-off';
      case 'delivered':
        return _isDriver ? 'Delivered — waiting for the shipper' : 'Delivered — please confirm';
      case 'completed':
        return 'Trip completed';
      case 'cancelled':
        return 'Trip cancelled';
      default:
        return 'Trip';
    }
  }

  Widget _stats() {
    final pickupLeft = _headingToPickup && _pickupRoute != null
        ? _km(_pickupRoute!.distanceMeters)
        : null;
    final tiles = <(IconData, String, String)>[
      (Icons.schedule_rounded, 'Time left', _etaText ?? '—'),
      if (pickupLeft != null)
        (Icons.inventory_2_rounded, 'To pickup', pickupLeft)
      else
        (Icons.straighten_rounded, 'Trip distance',
            _deliveryRoute != null ? _km(_deliveryRoute!.distanceMeters) : '—'),
      (Icons.speed_rounded, 'Speed',
          _speedMps != null && _speedMps! >= 0 ? '${(_speedMps! * 3.6).toStringAsFixed(0)} km/h' : '—'),
    ];
    return Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.darkSurfaceHigh,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.darkBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppIcon(tiles[i].$1, size: 16, color: _deliveryColor),
                  const SizedBox(height: 6),
                  Text(
                    tiles[i].$3,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800),
                  ),
                  Text(tiles[i].$2, style: const TextStyle(color: _muted, fontSize: 11)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _personCard() {
    final other = _otherParty();
    final vehicle = widget.trip.bid?.vehicle;
    final name = other == null
        ? (_isDriver ? 'Shipper' : 'Driver')
        : ([other.firstName, other.lastName].where((p) => p != null && p.trim().isNotEmpty).join(' ')
                .trim()
                .isNotEmpty
            ? [other.firstName, other.lastName].where((p) => p != null && p.trim().isNotEmpty).join(' ')
            : '@${other.username}');
    final rating = double.tryParse(other?.ratingAvg ?? '') ?? 0;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.darkSurfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.darkBorder),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 48,
              height: 48,
              color: AppTheme.leaf,
              child: !_isDriver && vehicle?.image != null
                  ? Image.network(vehicle!.image!, fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const AppIcon(Icons.local_shipping_rounded, color: Colors.white))
                  : Center(
                      child: Text(
                        (other?.username.isNotEmpty == true ? other!.username[0] : '?').toUpperCase(),
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_isDriver ? 'SHIPPER' : 'YOUR DRIVER',
                    style: const TextStyle(
                        color: _muted, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Flexible(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                    ),
                    if (other?.isVerified == true) ...[
                      const SizedBox(width: 4),
                      const Icon(Icons.verified_rounded, size: 15, color: _deliveryColor),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: RatingBadge(average: rating, count: other?.ratingCount ?? 0, size: 12),
                      ),
                    ),
                    if (!_isDriver && vehicle != null) ...[
                      const Text('  ·  ', style: TextStyle(color: _muted, fontSize: 12)),
                      Flexible(
                        child: Text(
                          '${vehicle.make} ${vehicle.model} · ${vehicle.plateNumber}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: _muted, fontSize: 12),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          _RoundAction(icon: Icons.chat_bubble_rounded, tooltip: 'Message', onTap: _openChat),
          const SizedBox(width: 8),
          _RoundAction(icon: Icons.call_rounded, tooltip: 'Call', onTap: _call, filled: true),
        ],
      ),
    );
  }

  Widget _routeCard(Load load) {
    Widget line(Color color, IconData icon, String label, String value, {String? trailing}) {
      return Row(
        children: [
          AppIcon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.8)),
                Text(value.isEmpty ? '—' : value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
          if (trailing != null) Text(trailing, style: const TextStyle(color: _muted, fontSize: 12)),
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.darkSurfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.darkBorder),
      ),
      child: Column(
        children: [
          line(_toPickupColor, Icons.inventory_2_rounded, 'PICKUP', load.origin,
              trailing: _headingToPickup && _pickupRoute != null
                  ? _km(_pickupRoute!.distanceMeters)
                  : null),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(width: 2, height: 16, color: Colors.white24),
            ),
          ),
          line(_deliveryColor, Icons.flag_rounded, 'DROP-OFF', load.destination,
              trailing: _deliveryRoute != null ? _km(_deliveryRoute!.distanceMeters) : null),
          if (widget.trip.bid != null) ...[
            const Divider(height: 24, color: AppTheme.darkBorder),
            Row(
              children: [
                const Text('Agreed price', style: TextStyle(color: _muted, fontSize: 13)),
                const Spacer(),
                Text('\$${widget.trip.bid!.price}',
                    style: const TextStyle(color: AppTheme.amber, fontSize: 18, fontWeight: FontWeight.w900)),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _stopsCard(Load load) {
    final canComplete = _isDriver && (_status == 'picked_up' || _status == 'in_transit');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.darkSurfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.darkBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Stops · ${load.stops.where((s) => s.isCompleted).length}/${load.stops.length} done',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
          if (canComplete)
            const Text('Tap a stop when you finish it',
                style: TextStyle(color: _muted, fontSize: 12)),
          const SizedBox(height: 8),
          for (final s in load.stops)
            InkWell(
              onTap: canComplete && !s.isCompleted ? () => _completeStop(s) : null,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Icon(
                      s.isCompleted
                          ? Icons.check_circle_rounded
                          : (s.isPickup ? Icons.radio_button_checked : Icons.location_on),
                      size: 18,
                      color: s.isCompleted ? _deliveryColor : (s.isPickup ? _toPickupColor : _muted),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        s.label,
                        style: TextStyle(
                          color: s.isCompleted ? _muted : Colors.white,
                          decoration: s.isCompleted ? TextDecoration.lineThrough : null,
                        ),
                      ),
                    ),
                    Text(s.isPickup ? 'Pickup' : 'Drop-off',
                        style: const TextStyle(color: _muted, fontSize: 11)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  List<Widget> _actions() {
    Widget primary(String label, IconData icon, VoidCallback? onTap, {Color color = AppTheme.lime, Color fg = AppTheme.ink}) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: ElevatedButton.icon(
          onPressed: _updating ? null : onTap,
          icon: _updating
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : AppIcon(icon, size: 20),
          label: Text(label),
          style: ElevatedButton.styleFrom(
            backgroundColor: color,
            foregroundColor: fg,
            minimumSize: const Size.fromHeight(54),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            textStyle: const TextStyle(fontFamily: 'Figtree', fontSize: 16, fontWeight: FontWeight.w700),
          ),
        ),
      );
    }

    if (_isDriver) {
      switch (_status) {
        case 'assigned':
          return [primary("I've picked up the cargo", Icons.inventory_rounded, () => _advance('picked_up'),
              color: AppTheme.amber, fg: AppTheme.ink)];
        case 'picked_up':
          return [primary('Start delivery', Icons.local_shipping_rounded, () => _advance('in_transit'))];
        case 'in_transit':
          return [primary('Mark as delivered', Icons.task_alt_rounded, _deliver)];
      }
    } else if (_status == 'delivered') {
      return [primary('Confirm delivery & pay', Icons.verified_rounded, _confirmAndPay)];
    }
    if (_status == 'delivered' || _status == 'completed') {
      return [
        // Shipper: rate the driver (once).
        if (!_isDriver && _status == 'completed')
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _myRating == null
                ? ElevatedButton.icon(
                    onPressed: _rateDriver,
                    icon: const Icon(Icons.star_rounded, color: Color(0xFFF5B301)),
                    label: const Text('Rate your driver'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.darkSurfaceHigh,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(52),
                      side: const BorderSide(color: Color(0xFFF5B301)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      textStyle: const TextStyle(fontFamily: 'Figtree', fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  )
                : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Text('You rated  ', style: TextStyle(color: _muted)),
                      for (var i = 1; i <= 5; i++)
                        Icon(
                          i <= _myRating! ? Icons.star_rounded : Icons.star_outline_rounded,
                          size: 22,
                          color: i <= _myRating! ? const Color(0xFFF5B301) : Colors.white24,
                        ),
                    ],
                  ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: OutlinedButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => ProofOfDeliveryScreen(trip: widget.trip)),
            ),
            icon: const Icon(Icons.receipt_long_rounded),
            label: const Text('View proof of delivery'),
            style: OutlinedButton.styleFrom(
              foregroundColor: _deliveryColor,
              side: const BorderSide(color: _deliveryColor),
              minimumSize: const Size.fromHeight(50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ),
      ];
    }
    return const [];
  }
}

// ---- Small widgets --------------------------------------------------------

class _ProgressSteps extends StatelessWidget {
  final String status;
  const _ProgressSteps({required this.status});

  static const _steps = [
    ('assigned', 'Assigned', Icons.handshake_rounded),
    ('picked_up', 'Picked up', Icons.inventory_rounded),
    ('in_transit', 'On the way', Icons.local_shipping_rounded),
    ('delivered', 'Delivered', Icons.flag_rounded),
  ];

  int get _current {
    if (status == 'completed') return _steps.length - 1;
    final i = _steps.indexWhere((s) => s.$1 == status);
    return i < 0 ? 0 : i;
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    return Row(
      children: [
        for (var i = 0; i < _steps.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i <= current ? _deliveryColor : AppTheme.darkSurfaceHigh,
                    border: Border.all(
                      color: i <= current ? _deliveryColor : AppTheme.darkBorder,
                      width: 1.5,
                    ),
                    boxShadow: i == current
                        ? [BoxShadow(color: _deliveryColor.withValues(alpha: 0.45), blurRadius: 10)]
                        : null,
                  ),
                  child: AppIcon(
                    i < current ? Icons.check_rounded : _steps[i].$3,
                    size: 17,
                    color: i <= current ? AppTheme.ink : Colors.white38,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _steps[i].$2,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: i <= current ? Colors.white : Colors.white38,
                    fontSize: 11,
                    fontWeight: i == current ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (i < _steps.length - 1)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 22),
                child: Container(
                  height: 2,
                  color: i < current ? _deliveryColor : AppTheme.darkBorder,
                ),
              ),
            ),
        ],
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  final bool showPickupLeg;
  const _Legend({required this.showPickupLeg});

  @override
  Widget build(BuildContext context) {
    Widget row(Color c, String label, {bool dashed = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                child: dashed
                    ? Row(children: [
                        Container(width: 8, height: 4, color: c),
                        const SizedBox(width: 4),
                        Container(width: 8, height: 4, color: c),
                      ])
                    : Container(height: 4, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2))),
              ),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.darkSurface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.darkBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showPickupLeg) row(_toPickupColor, 'To pickup', dashed: true),
          row(_deliveryColor, 'Delivery route'),
        ],
      ),
    );
  }
}

class _MapPin extends StatelessWidget {
  final IconData icon;
  final Color color;
  const _MapPin({required this.icon, required this.color});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 2.5),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.4), blurRadius: 6, offset: const Offset(0, 2))],
        ),
        child: AppIcon(icon, size: 17, color: AppTheme.ink),
      ),
    );
  }
}

/// The truck on the trip map, seen from above and facing the way it's
/// driving (north until it first moves).
class _TruckMarker extends StatelessWidget {
  final double? heading;
  const _TruckMarker({this.heading});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SmoothTurn(
        degrees: heading,
        child: const MapTruck(length: 50),
      ),
    );
  }
}

class _MapButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;
  const _MapButton({required this.icon, required this.tooltip, required this.onTap, this.active = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTheme.darkSurface.withValues(alpha: 0.95),
      shape: const CircleBorder(side: BorderSide(color: AppTheme.darkBorder)),
      elevation: 4,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: AppIcon(icon, color: active ? _deliveryColor : Colors.white),
      ),
    );
  }
}

class _RoundAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool filled;
  const _RoundAction({required this.icon, required this.tooltip, required this.onTap, this.filled = false});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: filled ? AppTheme.lime : Colors.white.withValues(alpha: 0.08),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: AppIcon(icon, size: 20, color: filled ? AppTheme.ink : _deliveryColor),
      ),
    );
  }
}
