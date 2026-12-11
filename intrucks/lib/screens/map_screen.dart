import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../core/cities.dart';
import '../core/config.dart';
import '../core/device_heading.dart';
import '../core/work_mode.dart';
import '../core/truck_types.dart';
import '../core/theme.dart';
import '../core/travel.dart';
import '../services/route_service.dart';
import '../models/models.dart';
import '../providers/auth_provider.dart';
import '../providers/market_provider.dart';
import '../widgets/rating_badge.dart';
import '../widgets/map_truck.dart';
import '../widgets/notification_badge.dart';
import '../widgets/offer_sheet.dart';
import 'trips/trip_track_screen.dart';
import 'shipper/load_detail_screen.dart';
import 'shipper/post_load_screen.dart';

/// The heart of the app — an inDrive-style map using Leaflet (flutter_map).
/// Whether the driver is currently online (sharing location). The home
/// screen's nav bar listens to this to colour its outline green / red.
final ValueNotifier<bool> driverOnline = ValueNotifier<bool>(false);

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final MapController _mapController = MapController();
  // Built-in on-disk tile cache is on by default in flutter_map 8.2+, so
  // revisited areas load from disk instead of the network.
  final NetworkTileProvider _tileProvider = NetworkTileProvider();
  bool _loadingNearby = false;
  LatLng? _me;
  bool _online = false;
  Timer? _presenceTimer;
  Timer? _refreshTimer;
  StreamSubscription<Position>? _positionStream;
  StreamSubscription<ServiceStatus>? _serviceStatusStream;
  // GPS, the nearby-refresh and presence timers only run while the app is on
  // screen; they are paused in the background to save battery.
  bool _paused = false;
  bool _locationStarted = false;

  List<Bid> _activeBids = [];
  Load? _activeLoad;
  bool _manualLoadSelection = false;
  bool _openLoadsFetched = false;
  bool _isSearching = false;
  // The truck button opens the sheet of nearby trucks (true while open).
  // Their pins are always on the map.
  bool _showDrivers = false;

  // Driver map: floating list of load locations, and the one in focus.
  bool _showLoadList = false;
  int? _selectedLoadId;

  // Driver map: live request popups folded down to a small bar.
  bool _requestsCollapsed = false;

  // Shipper map: the selected load's card folded down to its header.
  bool _activeBriefCollapsed = false;

  // Harare CBD fallback if location permission is denied.
  static const _fallback = LatLng(-17.8292, 31.0522);

  AnimationController? _moveController;

  /// Driver: the compass is running (turns my truck the way the phone faces).
  bool _compassOn = false;

  // ---- Real-time trucks ----------------------------------------------------
  /// Shipper: trucks are re-read this often (lighter than the full refresh).
  static const _driversEvery = Duration(seconds: 4);
  Timer? _driversTimer;
  bool _loadingDrivers = false;

  /// Driver: after moving or turning, send my position at most this often.
  static const _pushEvery = Duration(seconds: 3);
  DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
  double? _lastPushedHeading;

  /// Trucks glide from where they were to where they are now.
  late final AnimationController _glide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  final Map<int, LatLng> _glideFrom = {};
  final Map<int, LatLng> _glideTo = {};

  LatLng _glidePos(int id, LatLng target) {
    final f = _glideFrom[id], t = _glideTo[id];
    if (f == null || t == null) return target;
    final v = Curves.easeInOut.transform(_glide.value);
    return LatLng(
      f.latitude + (t.latitude - f.latitude) * v,
      f.longitude + (t.longitude - f.longitude) * v,
    );
  }

  /// New truck positions arrived: glide each one from where it's drawn now.
  void _retargetDrivers() {
    final drivers = context.read<MarketProvider>().nearby.where(
      (m) => m.type == 'driver',
    );
    var moved = false;
    final seen = <int>{};
    for (final m in drivers) {
      seen.add(m.id);
      final target = LatLng(m.lat, m.lng);
      final old = _glideTo[m.id];
      if (old == null) {
        _glideFrom[m.id] = target;
        _glideTo[m.id] = target;
      } else if (old != target) {
        _glideFrom[m.id] = _glidePos(m.id, old);
        _glideTo[m.id] = target;
        moved = true;
      }
    }
    _glideFrom.removeWhere((id, _) => !seen.contains(id));
    _glideTo.removeWhere((id, _) => !seen.contains(id));
    if (moved) _glide.forward(from: 0);
  }

  /// Shipper: re-read nearby trucks only (positions and directions).
  Future<void> _refreshDrivers() async {
    if (!mounted || _paused || _loadingDrivers || _loadingNearby) return;
    final pos = _me;
    if (pos == null) return;
    _loadingDrivers = true;
    try {
      await context.read<MarketProvider>().fetchNearby(
        pos.latitude,
        pos.longitude,
      );
      if (mounted) _retargetDrivers();
    } finally {
      _loadingDrivers = false;
    }
  }

  void _startDriversTimer() {
    _driversTimer?.cancel();
    if (context.read<AuthProvider>().user?.isDriver ?? true) return;
    _driversTimer = Timer.periodic(_driversEvery, (_) => _refreshDrivers());
  }

  /// Driver: moved or turned. Tell shippers straight away (at most every
  /// few seconds), so their map follows in real time.
  void _pushMovement() {
    if (!_online || _paused || _me == null) return;
    final now = DateTime.now();
    if (now.difference(_lastPush) < _pushEvery) return;
    _lastPush = now;
    _lastPushedHeading = DeviceHeading.heading.value;
    context.read<MarketProvider>().pushPresence(
      _me!.latitude,
      _me!.longitude,
      true,
      heading: _lastPushedHeading,
    );
  }

  void _onHeading() {
    final h = DeviceHeading.heading.value, last = _lastPushedHeading;
    if (h == null) return;
    var d = (h - (last ?? h + 180)).abs() % 360;
    if (d > 180) d = 360 - d;
    if (d >= 15) _pushMovement();
  }

  /// The driver flipped the "At work" switch.
  void _onWorkMode() {
    if (!(context.read<AuthProvider>().user?.isDriver ?? false)) return;
    if (!_locationStarted) return;
    _syncPresence(WorkMode.atWork.value);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WorkMode.atWork.addListener(_onWorkMode);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.read<AuthProvider>().user?.isDriver ?? false) {
        DeviceHeading.start();
        DeviceHeading.heading.addListener(_onHeading);
        _compassOn = true;
      }
      _initLocation();
      _listenToServiceStatus();
      context.read<MarketProvider>().fetchSystemSettings();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    WorkMode.atWork.removeListener(_onWorkMode);
    if (_compassOn) {
      DeviceHeading.heading.removeListener(_onHeading);
      DeviceHeading.stop();
    }
    _driversTimer?.cancel();
    _glide.dispose();
    driverOnline.value = false;
    _moveController?.dispose();
    _presenceTimer?.cancel();
    _refreshTimer?.cancel();
    _positionStream?.cancel();
    _serviceStatusStream?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_paused) return;
      _paused = false;
      if (!_locationStarted) return;
      _startPositionStream();
      _startRefreshTimer();
      _startDriversTimer();
      _loadNearby();
      if (_online) _startPresenceTimer(pushNow: true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_paused) return;
      _paused = true;
      _positionStream?.cancel();
      _positionStream = null;
      _refreshTimer?.cancel();
      _driversTimer?.cancel();
      _presenceTimer?.cancel();
    }
  }

  void _startRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(
      const Duration(seconds: AppConfig.nearbyRefreshSec),
      (_) => _loadNearby(),
    );
  }

  void _startPresenceTimer({bool pushNow = false}) {
    final market = context.read<MarketProvider>();
    Future<void> push() async {
      if (!_online || _paused) return;
      // The GPS stream already keeps _me fresh; no extra GPS fix needed.
      final p = _me ?? await _currentPosition();
      await market.pushPresence(
        p.latitude,
        p.longitude,
        true,
        heading: DeviceHeading.heading.value,
      );
    }

    _presenceTimer?.cancel();
    if (pushNow) push();
    _presenceTimer = Timer.periodic(
      const Duration(seconds: AppConfig.presenceIntervalSec),
      (_) => push(),
    );
  }

  void _listenToServiceStatus() {
    _serviceStatusStream = Geolocator.getServiceStatusStream().listen((status) {
      if (status == ServiceStatus.enabled) {
        _initLocation();
      } else {
        _syncPresence(false);
      }
    });
  }

  void _animatedMapMove(
    LatLng destLocation,
    double destZoom, {
    Duration duration = const Duration(milliseconds: 1000),
  }) {
    _moveController?.stop();
    _moveController?.dispose();

    final camera = _mapController.camera;
    final latTween = Tween<double>(
      begin: camera.center.latitude,
      end: destLocation.latitude,
    );
    final lngTween = Tween<double>(
      begin: camera.center.longitude,
      end: destLocation.longitude,
    );
    final zoomTween = Tween<double>(begin: camera.zoom, end: destZoom);

    _moveController = AnimationController(duration: duration, vsync: this);
    final Animation<double> animation = CurvedAnimation(
      parent: _moveController!,
      curve: Curves.easeInOutCubic,
    );

    _moveController!.addListener(() {
      if (!mounted) return;
      _mapController.move(
        LatLng(latTween.evaluate(animation), lngTween.evaluate(animation)),
        zoomTween.evaluate(animation),
      );
    });

    _moveController!.forward();
  }

  Future<void> _initLocation() async {
    final hasPermission = await _handlePermission();
    if (!hasPermission) return;

    final lastPos = await Geolocator.getLastKnownPosition();
    if (lastPos != null && mounted) {
      setState(() => _me = LatLng(lastPos.latitude, lastPos.longitude));
      _animatedMapMove(_me!, 16.5);
    }

    _locationStarted = true;
    if (!_paused) _startPositionStream();

    final pos = await _currentPosition();
    if (!mounted) return;

    setState(() => _me = pos);
    _animatedMapMove(pos, 16.5);
    // Only drivers go "online" for shippers to find. (Shippers used to send
    // this too and showed up as an extra driver on their own map.)
    // Off work: stay hidden until the driver switches back on.
    if (context.read<AuthProvider>().user?.isDriver ?? false) {
      await WorkMode.load();
      if (!mounted) return;
      await _syncPresence(WorkMode.atWork.value);
    }

    _loadNearby();
    if (!_paused) {
      _startRefreshTimer();
      _startDriversTimer();
    }
  }

  void _startPositionStream() {
    _positionStream?.cancel();
    _positionStream =
        Geolocator.getPositionStream(
          // 15 m between updates: enough to follow a truck on the map,
          // far fewer GPS wake-ups than 5 m.
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: 5,
          ),
        ).listen((p) {
          // The truck faces the way it's driving.
          DeviceHeading.fromMovement(
            lat: p.latitude,
            lng: p.longitude,
            speed: p.speed,
            course: p.heading,
            prevLat: _me?.latitude,
            prevLng: _me?.longitude,
          );
          if (mounted) {
            setState(() => _me = LatLng(p.latitude, p.longitude));
            _pushMovement();
          }
        });
  }

  Future<bool> _handlePermission() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) return false;
      }
      return permission != LocationPermission.deniedForever;
    } catch (_) {
      return false;
    }
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<LatLng> _currentPosition() async {
    try {
      final p = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      return LatLng(p.latitude, p.longitude);
    } catch (_) {
      return _me ?? _fallback;
    }
  }

  Future<void> _loadNearby() async {
    // Skip a tick if the previous refresh is still in flight, so slow
    // responses can't pile up requests and stall marker updates.
    if (!mounted || _loadingNearby) return;
    _loadingNearby = true;
    try {
      await _loadNearbyOnce();
    } finally {
      _loadingNearby = false;
    }
  }

  Future<void> _loadNearbyOnce() async {
    if (!mounted) return;
    final pos = _me ?? await _currentPosition();
    if (!mounted) return;
    final market = context.read<MarketProvider>();
    await market.fetchNearby(pos.latitude, pos.longitude);
    if (!mounted) return;
    _retargetDrivers();

    final user = context.read<AuthProvider>().user;
    if (user?.isShipper ?? false) {
      await market.refreshOpenLoads();
      _openLoadsFetched = true;
      // Backup for live updates: if a trip moved on (e.g. delivered) and
      // the live message was missed, update My Loads too.
      if (await market.refreshTripsSilently()) {
        await market.refreshLoadsSilently();
      }

      // Ensure _activeLoad is still valid/open. If it was accepted elsewhere, reset it.
      if (_activeLoad != null &&
          !market.openLoads.any((l) => l.id == _activeLoad!.id)) {
        _activeLoad = null;
        _activeBids = [];
        if (_isSearching) _stopSearching();
      }

      if (market.openLoads.isNotEmpty) {
        if (!_manualLoadSelection || _activeLoad == null) {
          _activeLoad = market.openLoads.first;
        } else {
          // Swap in the fresh copy so edits show up on the card.
          final id = _activeLoad!.id;
          for (final l in market.openLoads) {
            if (l.id == id) {
              _activeLoad = l;
              break;
            }
          }
        }
        // Only fetch and show bids if the shipper is actively searching
        if (_isSearching && _activeLoad != null) {
          final allBids = await market.fetchBidsForLoad(_activeLoad!.id);
          // Only show 'pending' bids; rejected/expired ones vanish completely
          _activeBids = allBids.where((b) => b.status == 'pending').toList();
          _refreshBidRoutes();
        } else {
          _activeBids = [];
        }
      } else {
        _activeLoad = null;
        _activeBids = [];
        if (_isSearching) _stopSearching();
      }
    } else {
      // Drivers: one load at a time. Picks up a newly accepted bid within
      // one refresh, and frees the driver again once the trip is delivered.
      await market.refreshTripsSilently();
    }

    if (mounted) setState(() {});
  }

  Future<void> _editActiveLoad() async {
    final load = _activeLoad;
    if (load == null) return;
    HapticFeedback.selectionClick();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PostLoadScreen(existingLoad: load)),
    );
    if (!mounted) return;
    // Pull the saved changes so the card shows them right away.
    await context.read<MarketProvider>().refreshOpenLoads();
    if (!mounted) return;
    _loadNearby();
  }

  Future<void> _startSearching() async {
    if (_activeLoad == null) {
      _showSnackBar('Please select a load first');
      _showLoadPicker();
      return;
    }

    final market = context.read<MarketProvider>();
    final ok = await market.broadcastLoad(_activeLoad!.id, true);
    if (!ok) {
      _showSnackBar('Could not start search. Try again.');
      return;
    }

    // Very slow zoom out
    _animatedMapMove(
      _me ?? _fallback,
      13.5,
      duration: const Duration(milliseconds: 4500),
    );

    // Rings appear after zoom is well underway
    await Future.delayed(const Duration(milliseconds: 2000));
    if (mounted) {
      setState(() => _isSearching = true);
    }
    _loadNearby();
  }

  void _stopSearching() async {
    if (_activeLoad != null) {
      final market = context.read<MarketProvider>();
      // Notify backend to stop broadcasting
      await market.broadcastLoad(_activeLoad!.id, false);
      if (!mounted) return;

      // Expire current offers: Reject them on the backend so drivers see they are no longer active
      for (var bid in _activeBids) {
        if (bid.status == 'pending') {
          market.rejectBid(bid.id);
        }
      }
    }

    setState(() {
      _isSearching = false;
      _activeBids = []; // Immediately clear from UI
    });
    // Extra slow zoom in
    _animatedMapMove(
      _me ?? _fallback,
      16.5,
      duration: const Duration(milliseconds: 7000),
    );
  }

  void _showLoadPicker() {
    final theme = Theme.of(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Select a load to search for',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.4,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: context.read<MarketProvider>().openLoads.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, i) {
                  final load = context.read<MarketProvider>().openLoads[i];
                  return ListTile(
                    tileColor: _Pal.of(context).card,
                    textColor: _Pal.of(context).text,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                      side: BorderSide(color: _Pal.of(context).border),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 4,
                    ),
                    leading: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: _Pal.of(context).tint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: AppIcon(
                        Icons.inventory_2_rounded,
                        color: _Pal.of(context).accent,
                        size: 20,
                      ),
                    ),
                    title: Text(
                      load.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 15,
                        color: _Pal.of(context).text,
                      ),
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '${load.originCity} → ${load.destinationCity}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _Pal.of(context).muted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: _Pal.of(context).accent,
                    ),
                    onTap: () {
                      setState(() {
                        _activeLoad = load;
                        _manualLoadSelection = true;
                      });
                      Navigator.pop(context);
                      _loadNearby();
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Future<void> _syncPresence(bool value) async {
    final hasPermission = await _handlePermission();
    if (!hasPermission && value) {
      setState(() => _online = false);
      driverOnline.value = false;
      return;
    }

    if (!mounted) return;
    final market = context.read<MarketProvider>();

    if (value && !WorkMode.atWork.value) value = false;
    if (value) {
      final pos = await _currentPosition();
      await market.pushPresence(
        pos.latitude,
        pos.longitude,
        true,
        heading: DeviceHeading.heading.value,
      );

      if (!mounted) return;

      setState(() => _online = true);
      driverOnline.value = true;
      _startPresenceTimer();
    } else {
      setState(() => _online = false);
      driverOnline.value = false;
      _presenceTimer?.cancel();
      final pos = _me ?? _fallback;
      await market.pushPresence(pos.latitude, pos.longitude, false);
    }
  }

  /// Where distances are measured from on the shipper's map: the selected
  /// load's pickup if it has coordinates, else the shipper's own position.
  LatLng? get _shipperRef {
    final l = _activeLoad;
    if (l?.originLat != null && l?.originLng != null) {
      return LatLng(l!.originLat!, l.originLng!);
    }
    return _me;
  }

  Bid? _bidFrom(int driverId) {
    for (final b in _activeBids) {
      if (b.driver?.id == driverId) return b;
    }
    return null;
  }

  /// Road route from each bidding driver to the pickup, cached and only
  /// refetched when the driver has moved a fair way.
  final Map<int, ({LatLng from, RouteInfo route})> _bidRoutes = {};

  Future<void> _refreshBidRoutes() async {
    final to = _shipperRef;
    if (to == null) return;
    for (final bid in _activeBids) {
      final id = bid.driver?.id;
      if (id == null || !bid.hasDriverLocation) continue;
      final from = LatLng(bid.driverLat!, bid.driverLng!);
      final cached = _bidRoutes[id];
      if (cached != null &&
          const Distance().as(LengthUnit.Meter, cached.from, from) < 500) {
        continue;
      }
      try {
        final route = await RouteService.getRoute(from, to);
        _bidRoutes[id] = (from: from, route: route);
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  /// Straight-line km from a point to the shipper's reference point.
  double _kmToRef(LatLng p, double fallbackKm) {
    final ref = _shipperRef;
    if (ref == null) return fallbackKm;
    return const Distance().as(LengthUnit.Meter, p, ref) / 1000;
  }

  /// Minutes to drive: the road route when we have it, else an estimate.
  double _minutes(double km, RouteInfo? route) =>
      route != null ? route.durationSeconds / 60 : estimateDriveMinutes(km);

  /// Text for an offer card: how far the driver is and how long to pickup.
  String? _bidAwayText(Bid bid) {
    if (!bid.hasDriverLocation) return null;
    final route = _bidRoutes[bid.driver?.id]?.route;
    final km = route != null
        ? route.distanceMeters / 1000
        : (bid.distanceToPickupKm ??
              _kmToRef(LatLng(bid.driverLat!, bid.driverLng!), 0));
    return '${formatKm(km)} away · ${formatMinutes(_minutes(km, route))} to pickup';
  }

  /// A live request gets a popup card unless the driver closed it.
  bool _showsRequestPopup(MarketProvider market, NearbyMarker m) =>
      m.type == 'load' &&
      m.isSearching &&
      !market.dismissedRequestIds.contains(m.id);

  /// Live requests the driver can see on the map, nearest first.
  List<NearbyMarker> _requestLoads(MarketProvider market) {
    if (market.activeTrip != null) return const [];
    return market.nearby
        .where((m) => m.type == 'load' && m.isSearching)
        .toList()
      ..sort((a, b) => a.distanceKm.compareTo(b.distanceKm));
  }

  void _toggleLoadList(List<NearbyMarker> loads) {
    HapticFeedback.selectionClick();
    setState(() {
      _showLoadList = !_showLoadList;
      if (!_showLoadList) _selectedLoadId = null;
    });
    if (_showLoadList && loads.isNotEmpty) _fitLoads(loads);
  }

  /// Shipper: the trucks near me, in a sheet that slides up over the map.
  /// It shows straight away from what the map already has (refreshed every
  /// few seconds) and keeps updating while open.
  Future<void> _openDriversSheet() async {
    HapticFeedback.selectionClick();
    setState(() => _showDrivers = true);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.35),
      builder: (_) => _DriversSheet(
        onShowAll: (drivers) {
          Navigator.pop(context);
          _fitLoads(drivers);
        },
        onPick: (m) {
          Navigator.pop(context);
          _animatedMapMove(_glidePos(m.id, LatLng(m.lat, m.lng)), 16);
          _showMarkerDetails(m);
        },
      ),
    );
    if (mounted) setState(() => _showDrivers = false);
  }

  /// Zoom out to show every load (and the driver).
  void _fitLoads(List<NearbyMarker> loads) {
    final pts = [?_me, for (final l in loads) LatLng(l.lat, l.lng)];
    if (pts.length == 1) {
      _animatedMapMove(pts.first, 15);
      return;
    }
    final top = MediaQuery.of(context).padding.top;
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: pts,
        padding: EdgeInsets.fromLTRB(60, top + 310, 60, 300),
        maxZoom: 16,
      ),
    );
  }

  /// First tap flies to the load; tapping the same one again opens it.
  void _focusLoad(NearbyMarker m) {
    HapticFeedback.lightImpact();
    if (_selectedLoadId == m.id) {
      _openLoadDetails(m);
      return;
    }
    setState(() => _selectedLoadId = m.id);
    _animatedMapMove(LatLng(m.lat, m.lng), 15.5);
  }

  List<Marker> _markers(List<NearbyMarker> items) {
    final markers = <Marker>[];
    if (_me != null) {
      markers.add(
        Marker(
          key: const ValueKey('my-location'),
          point: _me!,
          width: _MyLocationMarker.size,
          height: _MyLocationMarker.size,
          child: _MyLocationMarker(active: _isSearching || _online),
        ),
      );
    }
    final isShipper = !(context.read<AuthProvider>().user?.isDriver ?? false);
    // Driver: my own truck on the spot, facing the way the phone points.
    if (_me != null && !isShipper) {
      markers.add(
        Marker(
          key: const ValueKey('my-truck'),
          point: _me!,
          width: 56,
          height: 56,
          child: ValueListenableBuilder<double?>(
            valueListenable: DeviceHeading.heading,
            builder: (_, h, _) => Center(
              child: SmoothTurn(
                degrees: h,
                child: MapTruck(
                  length: 46,
                  cab: _online ? AppTheme.lime : const Color(0xFF9AA3AD),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final shownDrivers = <int>{};

    // Shipper: the selected load's pickup point.
    final l = _activeLoad;
    if (isShipper && l?.originLat != null && l?.originLng != null) {
      markers.add(
        Marker(
          point: LatLng(l!.originLat!, l.originLng!),
          width: _PickupPin.width,
          height: _PickupPin.height,
          // The white square (not the callout) sits on the pickup point.
          alignment: Marker.computePixelAlignment(
            width: _PickupPin.width,
            height: _PickupPin.height,
            left: _PickupPin.width / 2,
            top: _PickupPin.height - _PickupPin.square / 2,
          ),
          child: _PickupPin(place: l.origin),
        ),
      );
    }

    for (final m in items) {
      String? label;
      Bid? bid;
      if (m.type == 'driver' && isShipper) {
        bid = _bidFrom(m.id);
        shownDrivers.add(m.id);
        final km = _kmToRef(LatLng(m.lat, m.lng), m.distanceKm);
        final mins = formatMinutes(_minutes(km, _bidRoutes[m.id]?.route));
        final stars = RatingBadge.short(m.ratingAvg, m.ratingCount);
        // Offers: price + rating; other trucks: rating + time away.
        label = bid != null ? '\$${bid.price} · $stars' : '$stars · $mins';
      } else if (m.type == 'load' && !isShipper) {
        label =
            '${formatKm(m.distanceKm)} · '
            '${formatMinutes(estimateDriveMinutes(m.distanceKm))}';
      }
      final isRequest = m.type == 'load' && !isShipper;
      markers.add(
        _placeMarker(
          point: m.type == 'driver'
              ? _glidePos(m.id, LatLng(m.lat, m.lng))
              : LatLng(m.lat, m.lng),
          isDriverPin: m.type == 'driver',
          id: m.id,
          heading: m.heading,
          highlighted: bid != null || (isRequest && m.id == _selectedLoadId),
          image: m.image,
          label: label,
          // Shippers' live requests ripple in coral, so they stand apart from
          // the driver's own green/amber location ripple.
          ripple: isRequest ? _requestCoral : null,
          onTap: () => _showMarkerDetails(m),
        ),
      );
    }

    // Offers from drivers outside the nearby radius: still show where they are.
    if (isShipper) {
      for (final b in _activeBids) {
        final id = b.driver?.id;
        if (id == null || shownDrivers.contains(id) || !b.hasDriverLocation) {
          continue;
        }
        markers.add(
          _placeMarker(
            point: LatLng(b.driverLat!, b.driverLng!),
            isDriverPin: true,
            id: id,
            highlighted: true,
            label:
                '\$${b.price} · ${RatingBadge.short(double.tryParse(b.driver?.ratingAvg ?? '') ?? 0, b.driver?.ratingCount ?? 0)}',
          ),
        );
      }
    }
    return markers;
  }

  Marker _placeMarker({
    required LatLng point,
    required bool isDriverPin,
    int? id,
    double? heading,
    bool highlighted = false,
    String? image,
    String? label,
    Color? ripple,
    VoidCallback? onTap,
  }) {
    const w = 124.0, h = 78.0, circle = 46.0;
    if (isDriverPin) {
      return Marker(
        point: point,
        width: w,
        height: _TruckPin.height,
        // The truck's middle (not the label) sits on the map point.
        alignment: Marker.computePixelAlignment(
          width: w,
          height: _TruckPin.height,
          left: w / 2,
          top: _TruckPin.box / 2,
        ),
        child: _TruckPin(
          // Their direction of travel, else a steady made-up one.
          degrees: heading ?? MapTruck.turnsFor(id ?? point.hashCode) * 360,
          highlighted: highlighted,
          label: label,
          onTap: onTap,
        ),
      );
    }
    return Marker(
      point: point,
      width: w,
      height: h,
      // Put the circle's centre (not the label) on the map point.
      alignment: Marker.computePixelAlignment(
        width: w,
        height: h,
        left: w / 2,
        top: circle / 2,
      ),
      child: _LabeledPin(
        size: circle,
        color:
            ripple ??
            (highlighted
                ? AppTheme.amber
                : (isDriverPin ? AppTheme.lime : AppTheme.amber)),
        ripple: ripple,
        icon: isDriverPin
            ? Icons.local_shipping_rounded
            : Icons.inventory_2_rounded,
        // Loads always show the parcel icon on the map (their photo is on
        // the card), so every load looks the same at a glance.
        image: isDriverPin ? image : null,
        label: label,
        highlighted: highlighted,
        onTap: onTap,
      ),
    );
  }

  /// Full-screen details for a live request (driver side). Uses the load
  /// that came with the map data, or fetches it if only the short form came.
  Future<void> _openLoadDetails(NearbyMarker m) async {
    final load = m.load ?? await context.read<MarketProvider>().fetchLoad(m.id);
    if (!mounted) return;
    if (load == null) {
      _showSnackBar('Could not load details');
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LoadDetailScreen(
          load: load,
          // Busy drivers can look but not bid.
          onBid: context.read<MarketProvider>().activeTrip == null
              ? () => _openBidSheet(load)
              : null,
        ),
      ),
    );
  }

  void _showMarkerDetails(NearbyMarker m) {
    final theme = Theme.of(context);
    final auth = context.read<AuthProvider>();
    final isShipper = auth.user?.isShipper ?? true;

    // Drivers tapping a load pin get the full details page.
    if (m.type == 'load' && !isShipper) {
      _openLoadDetails(m);
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (m.image != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.network(
                      m.image!,
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: m.type == 'driver'
                              ? _Pal.of(context).tint
                              : _Pal.of(context).amberTint,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: AppIcon(
                          m.type == 'driver'
                              ? Icons.local_shipping
                              : Icons.inventory_2,
                          color: m.type == 'driver'
                              ? AppTheme.lime
                              : Colors.orange,
                        ),
                      ),
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: m.type == 'driver'
                          ? _Pal.of(context).tint
                          : _Pal.of(context).amberTint,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: AppIcon(
                      m.type == 'driver'
                          ? Icons.local_shipping
                          : Icons.inventory_2,
                      color: m.type == 'driver' ? AppTheme.lime : Colors.orange,
                    ),
                  ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 18,
                        ),
                      ),
                      Text(
                        m.subtitle,
                        style: TextStyle(color: _Pal.of(context).muted),
                      ),
                      if (m.type == 'driver') ...[
                        const SizedBox(height: 4),
                        RatingBadge(
                          average: m.ratingAvg,
                          count: m.ratingCount,
                          size: 14,
                          textColor: _Pal.of(context).text,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                if (m.type == 'load' && !isShipper) {
                  _fetchAndBid(m.id);
                }
              },
              child: Text(
                m.type == 'driver' ? 'Contact Driver' : 'Place a Bid',
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _fetchAndBid(int loadId) async {
    try {
      final res = await context.read<MarketProvider>().fetchLoad(loadId);
      if (res != null && mounted) {
        _openBidSheet(res);
      }
    } catch (e) {
      _showSnackBar('Could not load details');
    }
  }

  /// The offer form. Once sent, the load's popup closes (it stays in
  /// Requests, marked "Offer sent").
  Future<void> _openBidSheet(Load load) => showOfferSheet(context, load);

  @override
  Widget build(BuildContext context) {
    final isDriver = context.watch<AuthProvider>().user?.isDriver ?? false;
    final market = context.watch<MarketProvider>();
    final center = _me ?? _fallback;

    return Scaffold(
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              // Dark fill behind tiles that are still loading, instead of
              // flutter_map's default light grey (showed as white boxes).
              backgroundColor: AppTheme.darkBg,
              initialCenter: center,
              initialZoom: 17.0,
              minZoom: 3,
              maxZoom: 20,
            ),
            children: [
              _darkTiles(
                context,
                TileLayer(
                  // See AppTheme.mapTileUrl: MapTiler @2x with a key, else
                  // OpenStreetMap. No retinaMode (tiles are already sized
                  // right; emulating retina would fetch 4x the tiles).
                  urlTemplate: AppTheme.mapTileUrl(context),
                  userAgentPackageName: 'com.tigerweb.truckrequest',
                  // One provider for the screen's lifetime: creating it in
                  // build() made a new HTTP client (no connection reuse) on
                  // every location tick / refresh.
                  tileProvider: _tileProvider,
                  // Keep more off-screen tiles in memory so panning back is
                  // instant, and retry tiles that failed on a network blip.
                  keepBuffer: 4,
                  panBuffer: 1,
                  evictErrorTileStrategy:
                      EvictErrorTileStrategy.notVisibleRespectMargin,
                ),
              ),
              if ((_isSearching || _online) && _me != null)
                CircleLayer(
                  circles: [
                    CircleMarker(
                      point: _me!,
                      radius: 800,
                      useRadiusInMeter: true,
                      color: AppTheme.lime.withValues(alpha: 0.04),
                      borderColor: AppTheme.lime.withValues(alpha: 0.1),
                      borderStrokeWidth: 1,
                    ),
                  ],
                ),
              AnimatedBuilder(
                animation: _glide,
                builder: (context, _) => MarkerLayer(
                  markers: _markers(
                    market.nearby.where((m) {
                      if (isDriver) {
                        // Where shippers are requesting, online or not
                        // (bidding still needs a free driver).
                        return market.activeTrip == null &&
                            m.type == 'load' &&
                            m.isSearching;
                      }
                      return m.type == 'driver' || m.isSearching;
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          // Off work: no requests to browse.
          if (isDriver && WorkMode.atWork.value)
            Positioned(
              right: 20,
              top: MediaQuery.of(context).padding.top + 175,
              child: _LoadsFab(
                count: _requestLoads(market).length,
                active: _showLoadList,
                onTap: () => _toggleLoadList(_requestLoads(market)),
              ),
            ),
          if (isDriver && _showLoadList && WorkMode.atWork.value)
            Positioned(
              left: 0,
              right: 0,
              top: MediaQuery.of(context).padding.top + 240,
              child: _LoadLocationsBar(
                loads: _requestLoads(market),
                selectedId: _selectedLoadId,
                onSelect: _focusLoad,
                onShowAll: () => _fitLoads(_requestLoads(market)),
              ),
            ),
          if (!isDriver)
            Positioned(
              right: 20,
              top: MediaQuery.of(context).padding.top + 175,
              child: _TrucksButton(
                count: market.nearby.where((m) => m.type == 'driver').length,
                open: _showDrivers,
                onTap: _openDriversSheet,
              ),
            ),
          Positioned(
            left: 20,
            right: 20,
            top: MediaQuery.of(context).padding.top + 20,
            child: _TopCard(
              isDriver: isDriver,
              online: _online,
              count: market.nearby
                  .where(
                    (m) => isDriver ? m.type == 'load' : m.type == 'driver',
                  )
                  .length,
            ),
          ),
          Positioned(
            right: 20,
            top: MediaQuery.of(context).padding.top + 110,
            child: Column(
              children: [
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () async {
                      HapticFeedback.lightImpact();
                      if (_me != null) {
                        _animatedMapMove(
                          _me!,
                          16.5,
                          duration: const Duration(milliseconds: 1500),
                        );
                      }
                      final pos = await _currentPosition();
                      if (mounted) {
                        setState(() => _me = pos);
                        _animatedMapMove(
                          pos,
                          16.5,
                          duration: const Duration(milliseconds: 1500),
                        );
                        _loadNearby();
                      }
                    },
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: AppTheme.darkSurface,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.1),
                            blurRadius: 15,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.near_me_outlined,
                          color: Colors.white,
                          size: 24,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Notifications: below the location buttons. On the driver map it
          // slides down under the load-locations row while that's open.
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            right: 20,
            top:
                MediaQuery.of(context).padding.top +
                (isDriver && _showLoadList ? 312 : 240),
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: AppTheme.darkSurface,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 15,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: const NotificationBadge(color: AppTheme.lime),
            ),
          ),
          // Action Panels
          Align(
            alignment: Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!isDriver && _activeBids.isNotEmpty)
                  _BidsOverlay(
                    bids: _activeBids,
                    awayText: _bidAwayText,
                    onAccept: (bid) async {
                      final trip = await market.acceptBid(bid.id);
                      if (trip == null) {
                        // e.g. the driver took another load meanwhile.
                        _showSnackBar(
                          market.error ?? 'Could not accept this offer.',
                        );
                        _loadNearby();
                        return;
                      }
                      if (!context.mounted) return;
                      _stopSearching();
                      _showSnackBar('Bid accepted! Trip started.');
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => TripTrackScreen(trip: trip),
                        ),
                      );
                      _loadNearby();
                    },
                    onDecline: (bid) async {
                      final ok = await market.rejectBid(bid.id);
                      if (ok && mounted) {
                        setState(() {
                          _activeBids.removeWhere((b) => b.id == bid.id);
                        });
                        _showSnackBar('Offer declined');
                      }
                    },
                  ),
                if (isDriver && market.activeTrip != null)
                  _ActiveTripCard(
                    trip: market.activeTrip!,
                    onOpen: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            TripTrackScreen(trip: market.activeTrip!),
                      ),
                    ),
                  )
                else if (isDriver &&
                    _online &&
                    market.nearby.any((m) => _showsRequestPopup(market, m)))
                  _NearbyLoadsOverlay(
                    markers: market.nearby
                        .where((m) => _showsRequestPopup(market, m))
                        .toList(),
                    collapsed: _requestsCollapsed,
                    onToggleCollapsed: () {
                      HapticFeedback.selectionClick();
                      setState(() => _requestsCollapsed = !_requestsCollapsed);
                    },
                    onOpen: _openLoadDetails,
                    // Hides the popup only; the load stays in Requests.
                    onClose: (m) {
                      HapticFeedback.lightImpact();
                      market.dismissRequest(m.id);
                    },
                    onBid: (m) => m.load != null
                        ? _openBidSheet(m.load!)
                        : _fetchAndBid(m.id),
                  ),
                // The page runs behind the nav bar; keep the driver's live
                // request cards above the whole bar.
                // (The shipper's panel handles this with its own SafeArea.)
                if (isDriver)
                  SizedBox(height: MediaQuery.of(context).padding.bottom + 6),
                if (!isDriver)
                  _ActionPanel(
                    child: Column(
                      children: [
                        // No "select a load" card: the first open load is
                        // picked automatically, and Request a truck opens
                        // the picker if none is selected. Only say "no
                        // loads" once the first fetch has actually come back
                        // empty, so nothing flashes up at startup.
                        if (!_isSearching &&
                            _activeLoad == null &&
                            _openLoadsFetched &&
                            market.openLoads.isEmpty) ...[
                          _NoLoadsPrompt(),
                          const SizedBox(height: 16),
                        ] else if (!_isSearching && _activeLoad != null) ...[
                          _ActiveLoadBrief(
                            load: _activeLoad!,
                            collapsed: _activeBriefCollapsed,
                            onToggleCollapsed: () {
                              HapticFeedback.selectionClick();
                              setState(
                                () => _activeBriefCollapsed =
                                    !_activeBriefCollapsed,
                              );
                            },
                            onClear: () {
                              setState(() {
                                _activeLoad = null;
                                _manualLoadSelection = true;
                                _activeBids = [];
                              });
                            },
                          ),
                          const SizedBox(height: 16),
                        ],
                        // Show drivers who have seen the request while searching
                        if (_isSearching) ...[
                          Builder(
                            builder: (ctx) {
                              final drivers = market.nearby
                                  .where((m) => m.type == 'driver')
                                  .toList();
                              if (drivers.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8.0),
                                child: Row(
                                  children: [
                                    const SizedBox(width: 8),
                                    ...drivers.take(5).map((d) {
                                      final match = RegExp(
                                        r"@([A-Za-z0-9_]+)",
                                      ).firstMatch(d.subtitle);
                                      final initial =
                                          match != null &&
                                              (match.group(1) ?? '').isNotEmpty
                                          ? (match.group(1)![0].toUpperCase())
                                          : (d.title.isNotEmpty
                                                ? d.title[0].toUpperCase()
                                                : '?');
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          right: 6.0,
                                        ),
                                        child: CircleAvatar(
                                          radius: 16,
                                          child: Text(initial),
                                        ),
                                      );
                                    }),
                                    if (drivers.length > 5)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: 8.0,
                                        ),
                                        child: CircleAvatar(
                                          radius: 16,
                                          child: Text('+${drivers.length - 5}'),
                                        ),
                                      ),
                                    const Spacer(),
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        right: 12.0,
                                      ),
                                      child: Text(
                                        '${drivers.length} drivers saw request',
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: _Pal.of(context).muted,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                        Row(
                          children: [
                            Expanded(
                              child: _RequestTruckButton(
                                isRequested: _isSearching,
                                isLoading: market.loading,
                                onPressed: () {
                                  if (_isSearching) {
                                    _stopSearching();
                                  } else {
                                    _startSearching();
                                  }
                                },
                              ),
                            ),
                            // Edit the selected load before requesting.
                            // Hidden while searching: drivers are already
                            // looking at this version of the load.
                            if (!_isSearching && _activeLoad != null) ...[
                              const SizedBox(width: 10),
                              _EditLoadButton(onTap: _editActiveLoad),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NoLoadsPrompt extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final pal = _Pal.of(context);
    return _PromptCard(
      icon: Icons.post_add_rounded,
      title: 'No active loads yet',
      subtitle: 'Post a load to start searching for trucks.',
      trailing: FilledButton(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PostLoadScreen()),
        ),
        style: FilledButton.styleFrom(
          backgroundColor: AppTheme.lime,
          foregroundColor: AppTheme.ink,
          minimumSize: const Size(0, 38),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Figtree',
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        child: const Text('Post'),
      ),
      iconColor: pal.muted,
    );
  }
}

/// Shared card for the prompts in the home action panel.
class _PromptCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final Color? iconColor;
  const _PromptCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final pal = _Pal.of(context);
    return Material(
      color: pal.card,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: pal.border),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: pal.tint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: AppIcon(icon, color: iconColor ?? pal.accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: pal.text,
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: pal.muted,
                        fontSize: 13,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 10), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

/// Theme-aware colours for the home screen cards. Dark mode gets a lifted
/// surface, white text and a brighter green that reads well on dark grey.
class _Pal {
  final bool dark;
  final Color text, muted, accent, card, border, tint, amberTint, chip;
  const _Pal._({
    required this.dark,
    required this.text,
    required this.muted,
    required this.accent,
    required this.card,
    required this.border,
    required this.tint,
    required this.amberTint,
    required this.chip,
  });

  factory _Pal.of(BuildContext context) {
    final dark = AppTheme.isDark(context);
    const darkAccent = AppTheme.lime;
    return dark
        ? _Pal._(
            dark: true,
            text: Colors.white,
            muted: Colors.white.withValues(alpha: 0.72),
            accent: darkAccent,
            card: AppTheme.darkSurfaceHigh,
            border: darkAccent.withValues(alpha: 0.30),
            tint: darkAccent.withValues(alpha: 0.16),
            amberTint: AppTheme.amber.withValues(alpha: 0.18),
            chip: Colors.white.withValues(alpha: 0.07),
          )
        : _Pal._(
            dark: false,
            text: AppTheme.ink,
            muted: AppTheme.slate,
            accent: AppTheme.leaf,
            card: AppTheme.limeSurface.withValues(alpha: 0.55),
            border: AppTheme.lime.withValues(alpha: 0.15),
            tint: AppTheme.lime.withValues(alpha: 0.12),
            amberTint: Colors.orange.shade50,
            chip: Colors.white,
          );
  }
}

class _ActiveLoadBrief extends StatelessWidget {
  final Load load;
  final VoidCallback onClear;

  /// Folded down to just the header (title + Show), to free up the map.
  final bool collapsed;
  final VoidCallback onToggleCollapsed;
  const _ActiveLoadBrief({
    required this.load,
    required this.onClear,
    required this.collapsed,
    required this.onToggleCollapsed,
  });

  @override
  Widget build(BuildContext context) {
    final pal = _Pal.of(context);
    final dark = pal.dark;
    final primary = pal.text;
    final secondary = pal.muted;
    final accent = pal.accent;
    // Slightly see-through so the map shows behind the card.
    final cardBg = pal.card.withValues(alpha: 0.82);
    final borderColor = pal.border;
    final chipBg = pal.chip;

    final details = <(IconData, String)>[
      if (load.weightKg.trim().isNotEmpty)
        (Icons.scale_outlined, '${load.weightKg} kg'),
      if (load.requiredTruckType.trim().isNotEmpty)
        (Icons.local_shipping_outlined, truckTypeLabel(load.requiredTruckType)),
      if (load.pickupDate.trim().isNotEmpty)
        (Icons.event_outlined, load.pickupDate),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: status label + clear button
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: dark ? 0.18 : 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'ACTIVE REQUEST',
                      style: TextStyle(
                        color: accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              // Hide / show the details.
              TextButton.icon(
                onPressed: onToggleCollapsed,
                style: TextButton.styleFrom(
                  foregroundColor: accent,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(
                    fontFamily: 'Figtree',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                iconAlignment: IconAlignment.end,
                icon: Icon(
                  collapsed
                      ? Icons.keyboard_arrow_up_rounded
                      : Icons.keyboard_arrow_down_rounded,
                  size: 18,
                ),
                label: Text(collapsed ? 'Show' : 'Hide'),
              ),
              IconButton(
                onPressed: onClear,
                tooltip: 'Clear',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close_rounded, size: 20, color: secondary),
              ),
            ],
          ),
          // Folded: just the load's name, so you still know what's selected.
          if (collapsed)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 4),
              child: Text(
                load.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: primary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: collapsed
                ? const SizedBox(width: double.infinity)
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 8),
                      // Title + budget
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              width: 44,
                              height: 44,
                              color: accent.withValues(
                                alpha: dark ? 0.18 : 0.12,
                              ),
                              child: load.image != null
                                  ? Image.network(
                                      load.image!,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => AppIcon(
                                        Icons.inventory_2_rounded,
                                        color: accent,
                                      ),
                                    )
                                  : AppIcon(
                                      Icons.inventory_2_rounded,
                                      color: accent,
                                    ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              load.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: primary,
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                                height: 1.25,
                              ),
                            ),
                          ),
                          if (load.budget != null) ...[
                            const SizedBox(width: 8),
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    'Budget',
                                    style: TextStyle(
                                      color: secondary,
                                      fontSize: 11,
                                    ),
                                  ),
                                  Text(
                                    '\$${load.budget}',
                                    style: const TextStyle(
                                      color: AppTheme.amber,
                                      fontWeight: FontWeight.w900,
                                      fontSize: 18,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 14),
                      // Route: origin → destination, stacked
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: Row(
                          children: [
                            Column(
                              children: [
                                Icon(
                                  Icons.radio_button_checked,
                                  size: 14,
                                  color: accent,
                                ),
                                Container(
                                  width: 2,
                                  height: 18,
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 2,
                                  ),
                                  color: secondary.withValues(alpha: 0.35),
                                ),
                                const Icon(
                                  Icons.location_on,
                                  size: 16,
                                  color: AppTheme.amber,
                                ),
                              ],
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _routeLine(
                                    'From',
                                    load.origin,
                                    primary,
                                    secondary,
                                  ),
                                  const SizedBox(height: 12),
                                  _routeLine(
                                    'To',
                                    load.destination,
                                    primary,
                                    secondary,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (details.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final d in details)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: chipBg,
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: dark
                                        ? Colors.white12
                                        : AppTheme.border(context),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AppIcon(d.$1, size: 14, color: secondary),
                                    const SizedBox(width: 6),
                                    Flexible(child: Text(
                                      d.$2,
                                      style: TextStyle(
                                        color: primary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _routeLine(
    String label,
    String value,
    Color primary,
    Color secondary,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 38,
          child: Text(
            label,
            style: TextStyle(
              color: secondary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value.isEmpty ? '—' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: primary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Map button: a truck with how many are near, lit while the sheet is open.
class _TrucksButton extends StatelessWidget {
  final int count;
  final bool open;
  final VoidCallback onTap;
  const _TrucksButton({
    required this.count,
    required this.open,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$count trucks near you',
      child: Material(
        color: open ? AppTheme.lime : AppTheme.darkSurface,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black54,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 50,
            height: 50,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                TruckIcon(size: 26, color: open ? AppTheme.ink : AppTheme.lime),
                if (count > 0)
                  Positioned(
                    top: -4,
                    right: -4,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      transitionBuilder: (c, a) =>
                          ScaleTransition(scale: a, child: c),
                      child: Container(
                        key: ValueKey(count),
                        constraints: const BoxConstraints(minWidth: 20),
                        height: 20,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: AppTheme.amber,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppTheme.ink, width: 2),
                        ),
                        child: Text(
                          count > 99 ? '99+' : '$count',
                          style: const TextStyle(
                            fontFamily: 'Figtree',
                            color: AppTheme.ink,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Trucks near you": slides up, drag to make it taller or swipe down to
/// close. Nearest first; one short row per truck, so many fit.
class _DriversSheet extends StatelessWidget {
  final void Function(List<NearbyMarker>) onShowAll;
  final void Function(NearbyMarker) onPick;
  const _DriversSheet({
    required this.onShowAll,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final drivers =
        context
            .watch<MarketProvider>()
            .nearby
            .where((m) => m.type == 'driver')
            .toList()
          ..sort((a, b) => a.distanceKm.compareTo(b.distanceKm));
    final n = drivers.length;

    return DraggableScrollableSheet(
      initialChildSize: n == 0 ? 0.34 : (n <= 3 ? 0.42 : 0.55),
      minChildSize: 0.25,
      maxChildSize: 0.9,
      expand: false,
      snap: true,
      builder: (context, scroll) => Container(
        decoration: const BoxDecoration(
          color: AppTheme.darkSurface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: CustomScrollView(
          controller: scroll,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 12, 6),
                child: Column(
                  children: [
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Trucks near you',
                                style: TextStyle(
                                  fontFamily: 'Figtree',
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.lime,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(child: Text(
                                    n == 0
                                        ? 'Live · none right now'
                                        : 'Live · $n available '
                                              '${context.read<MarketProvider>().searchRangeShort}',
                                    style: const TextStyle(
                                      fontFamily: 'Figtree',
                                      color: Colors.white60,
                                      fontSize: 12.5,
                                    ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (n > 1)
                          TextButton.icon(
                            onPressed: () => onShowAll(drivers),
                            style: TextButton.styleFrom(
                              foregroundColor: AppTheme.lime,
                            ),
                            icon: const Icon(Icons.zoom_out_map_rounded, size: 18),
                            label: const Text(
                              'See all on map',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (n == 0)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(32, 8, 32, 32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Opacity(opacity: 0.5, child: TruckIcon(size: 48)),
                      SizedBox(height: 12),
                      Text(
                        'No trucks nearby at the moment',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        'Drivers appear here as soon as they start work '
                        'near you. Post a load and they will see it.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white60, fontSize: 13),
                      ),
                    ],
                  ),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  4,
                  12,
                  16 + MediaQuery.of(context).padding.bottom,
                ),
                sliver: SliverList.separated(
                  itemCount: n,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, i) => _DriverRow(
                    marker: drivers[i],
                    onTap: () => onPick(drivers[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// One truck in the sheet: its icon facing its direction, name and rating,
/// and how far away.
class _DriverRow extends StatelessWidget {
  final NearbyMarker marker;
  final VoidCallback onTap;
  const _DriverRow({required this.marker, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final name = marker.subtitle.startsWith('@')
        ? marker.subtitle.substring(1)
        : marker.subtitle;
    return Material(
      color: Colors.white.withValues(alpha: 0.04),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: AppTheme.lime.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(
                  child: SmoothTurn(
                    degrees:
                        marker.heading ?? MapTruck.turnsFor(marker.id) * 360,
                    child: const MapTruck(length: 34),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name.isEmpty ? 'Driver' : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Figtree',
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    RatingBadge(
                      average: marker.ratingAvg,
                      count: marker.ratingCount,
                      size: 12,
                      textColor: Colors.white70,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatMinutes(estimateDriveMinutes(marker.distanceKm)),
                    style: const TextStyle(
                      fontFamily: 'Figtree',
                      color: AppTheme.lime,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    '${formatKm(marker.distanceKm)} away',
                    style: const TextStyle(
                      fontFamily: 'Figtree',
                      color: Colors.white54,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white38,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NearbyLoadsOverlay extends StatelessWidget {
  final List<NearbyMarker> markers;
  final bool collapsed;
  final VoidCallback onToggleCollapsed;
  final void Function(NearbyMarker) onOpen;
  final void Function(NearbyMarker) onBid;
  final void Function(NearbyMarker) onClose;
  const _NearbyLoadsOverlay({
    required this.markers,
    required this.collapsed,
    required this.onToggleCollapsed,
    required this.onOpen,
    required this.onBid,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          child: collapsed
              ? const SizedBox(width: double.infinity)
              : ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.42,
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    itemCount: markers.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _NearbyLoadCard(
                      marker: markers[i],
                      onOpen: () => onOpen(markers[i]),
                      onBid: () => onBid(markers[i]),
                      onClose: () => onClose(markers[i]),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  /// "Live requests (3)" with a Hide / Show button.
  Widget _header() {
    final n = markers.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: AppTheme.darkSurface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            onTap: onToggleCollapsed,
            borderRadius: BorderRadius.circular(20),
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 7, 8, 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: _requestCoral.withValues(alpha: 0.5)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.bolt_rounded,
                    size: 15,
                    color: _requestCoral,
                  ),
                  const SizedBox(width: 4),
                  Flexible(child: Text(
                    n == 1
                        ? 'New request near you'
                        : '$n new requests near you',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 8),
                  Text(
                    collapsed ? 'Show' : 'Hide',
                    style: const TextStyle(
                      color: _requestCoral,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Icon(
                    collapsed
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: _requestCoral,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A shipper's live request, shown to online drivers on the home map: a
/// short card (what, where to, price) with one main action. Everything else
/// is one tap away in Details.
class _NearbyLoadCard extends StatelessWidget {
  final NearbyMarker marker;
  final VoidCallback onOpen;
  final VoidCallback onBid;
  final VoidCallback onClose;
  const _NearbyLoadCard({
    required this.marker,
    required this.onOpen,
    required this.onBid,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final pal = _Pal.of(context);
    final load = marker.load;
    final title = load?.title ?? marker.title;
    final image = marker.image ?? load?.image;
    final price = formatMoney(load?.budget);
    final route = load != null
        ? '${load.originCity}  →  ${load.destinationCity}'
        : marker.subtitle;
    final away =
        '${formatKm(marker.distanceKm)} away · '
        '${formatMinutes(estimateDriveMinutes(marker.distanceKm))}';

    return Material(
      color: const Color(0xFF1C1D21).withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      elevation: 6,
      shadowColor: Colors.black54,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: 46,
                      height: 46,
                      color: Colors.white,
                      child: image != null
                          ? Image.network(
                              image,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => const AppIcon(
                                Icons.inventory_2_rounded,
                                color: AppTheme.ink,
                              ),
                            )
                          : const AppIcon(
                              Icons.inventory_2_rounded,
                              color: AppTheme.ink,
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Figtree',
                            color: pal.text,
                            fontWeight: FontWeight.w700,
                            fontSize: 15.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          route,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: 'Figtree',
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          away,
                          style: TextStyle(
                            fontFamily: 'Figtree',
                            color: pal.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      // Hides this popup only; the load stays in Requests.
                      InkResponse(
                        onTap: onClose,
                        radius: 18,
                        child: Padding(
                          padding: const EdgeInsets.all(2),
                          child: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: pal.muted,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        price ?? 'Open price',
                        style: TextStyle(
                          fontFamily: 'Figtree',
                          color: AppTheme.amber,
                          fontWeight: FontWeight.w800,
                          fontSize: price != null ? 18 : 13,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: onOpen,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      textStyle: const TextStyle(
                        fontFamily: 'Figtree',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('Details'),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: onBid,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.lime,
                        foregroundColor: AppTheme.ink,
                        elevation: 0,
                        minimumSize: const Size(0, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        textStyle: const TextStyle(
                          fontFamily: 'Figtree',
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      child: const Text('Make an offer'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BidsOverlay extends StatelessWidget {
  final List<Bid> bids;
  final Function(Bid) onAccept;
  final Function(Bid) onDecline;

  /// "3.2 km away · 6 min to pickup" for a bid, or null if unknown.
  final String? Function(Bid) awayText;
  const _BidsOverlay({
    required this.bids,
    required this.onAccept,
    required this.onDecline,
    required this.awayText,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 176,
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              scrollDirection: Axis.horizontal,
              itemCount: bids.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (_, i) => _BidOfferCard(
                bid: bids[i],
                awayText: awayText(bids[i]),
                onAccept: () => onAccept(bids[i]),
                onDecline: () => onDecline(bids[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BidOfferCard extends StatelessWidget {
  final Bid bid;
  final String? awayText;
  final VoidCallback onAccept;
  final VoidCallback onDecline;
  const _BidOfferCard({
    required this.bid,
    required this.onAccept,
    required this.onDecline,
    this.awayText,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = bid.driver;
    return Container(
      width: 280,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppTheme.lime.withValues(alpha: 0.1),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: _Pal.of(context).tint,
                child: Text(
                  (d?.username ?? '?').characters.first.toUpperCase(),
                  style: const TextStyle(
                    color: AppTheme.lime,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '@${d?.username}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 13,
                      ),
                    ),
                    RatingBadge.fromText(
                      d?.ratingAvg,
                      d?.ratingCount,
                      size: 12,
                      textColor: _Pal.of(context).text,
                    ),
                  ],
                ),
              ),
              Text(
                '\$${bid.price}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.lime,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                awayText != null
                    ? Icons.near_me_rounded
                    : Icons.location_off_rounded,
                size: 14,
                color: awayText != null
                    ? AppTheme.amber
                    : _Pal.of(context).muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  awayText ?? 'Location not shared',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: awayText != null
                        ? _Pal.of(context).text
                        : _Pal.of(context).muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 1, thickness: 0.5),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: onDecline,
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(0, 36),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: const Text(
                    'Decline',
                    style: TextStyle(
                      color: Colors.redAccent,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  onPressed: onAccept,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.lime,
                    foregroundColor: AppTheme.ink,
                    elevation: 0,
                    minimumSize: const Size.fromHeight(36),
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: const Text(
                    'Accept',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionPanel extends StatelessWidget {
  final Widget child;
  const _ActionPanel({required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        // A little see-through, like the cards in it, so the map shows.
        color: theme.colorScheme.surface.withValues(alpha: 0.80),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 30,
            spreadRadius: 0,
            offset: const Offset(0, -10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                margin: const EdgeInsets.only(top: 14, bottom: 10),
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                child: child,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RequestTruckButton extends StatefulWidget {
  final VoidCallback onPressed;
  final bool isLoading;
  final bool isRequested;

  const _RequestTruckButton({
    required this.onPressed,
    required this.isLoading,
    required this.isRequested,
  });

  @override
  State<_RequestTruckButton> createState() => _RequestTruckButtonState();
}

/// Soft red that reads clearly on the dark surface without glaring.
const _cancelRed = Color(0xFFF08A8A);

class _RequestTruckButtonState extends State<_RequestTruckButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );
    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: 0.95,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => _controller.forward(),
      onTapUp: (_) => _controller.reverse(),
      onTapCancel: () => _controller.reverse(),
      child: ScaleTransition(
        scale: _scaleAnimation,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
          height: 56,
          decoration: BoxDecoration(
            // Searching: a quiet outlined button, so cancelling reads as a
            // deliberate secondary action rather than an alarm.
            color: widget.isRequested
                ? AppTheme.darkSurfaceHigh
                : AppTheme.lime,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: widget.isRequested
                  ? _cancelRed.withValues(alpha: 0.55)
                  : AppTheme.lime,
              width: 1.2,
            ),
            boxShadow: widget.isRequested
                ? null
                : [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.isLoading ? null : widget.onPressed,
              borderRadius: BorderRadius.circular(14),
              splashColor: (widget.isRequested ? _cancelRed : Colors.white)
                  .withValues(alpha: 0.12),
              highlightColor: Colors.transparent,
              child: Center(
                child: widget.isLoading
                    ? SizedBox(
                        height: 22,
                        width: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: widget.isRequested ? _cancelRed : AppTheme.ink,
                        ),
                      )
                    : AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Row(
                          key: ValueKey<bool>(widget.isRequested),
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            AppIcon(
                              widget.isRequested
                                  ? Icons.close_rounded
                                  : Icons.local_shipping_rounded,
                              color: widget.isRequested
                                  ? _cancelRed
                                  : AppTheme.ink,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Text(
                              widget.isRequested
                                  ? 'Cancel search'
                                  : 'Request a truck',
                              style: TextStyle(
                                color: widget.isRequested
                                    ? _cancelRed
                                    : AppTheme.ink,
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopCard extends StatelessWidget {
  final bool isDriver;
  final int count;

  /// Driver: sharing location right now (shown on shippers' maps).
  final bool online;
  const _TopCard({
    required this.isDriver,
    required this.count,
    this.online = false,
  });

  @override
  Widget build(BuildContext context) {
    final range = context.watch<MarketProvider>().searchRangeShort;
    return ValueListenableBuilder<bool>(
      valueListenable: WorkMode.atWork,
      builder: (context, atWork, _) {
        final off = isDriver && !atWork;
        final String title;
        final String sub;
        if (!isDriver) {
          title = 'Trucks near you';
          sub = '$count available $range';
        } else if (off) {
          title = "You're off work";
          sub = 'Hidden from shippers. No new requests.';
        } else {
          title = count == 0
              ? 'No loads near you yet'
              : (count == 1 ? '1 load near you' : '$count loads near you');
          sub = online
              ? 'At work · shippers can see you'
              : 'At work · finding your location…';
        }
        return AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: AppTheme.darkSurface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: !isDriver
                  ? Colors.transparent
                  : (off
                        ? Colors.white12
                        : AppTheme.lime.withValues(alpha: 0.45)),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: off
                      ? Colors.white.withValues(alpha: 0.06)
                      : _Pal.of(context).tint,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(
                  child: isDriver
                      ? (off
                            ? const Icon(
                                Icons.bedtime_rounded,
                                color: Colors.white60,
                                size: 24,
                              )
                            : const AppIcon(
                                Icons.inventory_2_rounded,
                                color: AppTheme.lime,
                                size: 24,
                              ))
                      : const AppIcon(
                          Icons.local_shipping_rounded,
                          color: AppTheme.lime,
                          size: 26,
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Figtree',
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 16.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Figtree',
                        color: off ? Colors.white54 : _Pal.of(context).muted,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (isDriver) ...[
                const SizedBox(width: 8),
                _WorkSwitch(atWork: atWork),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// "At work" on/off for drivers, with its label under the switch.
class _WorkSwitch extends StatelessWidget {
  final bool atWork;
  const _WorkSwitch({required this.atWork});

  Future<void> _toggle(BuildContext context) async {
    HapticFeedback.mediumImpact();
    final on = !atWork;
    if (!on) {
      // Going off work hides the driver; check it wasn't a slip.
      final sure = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: AppTheme.darkSurface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Stop working?',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Shippers won't see you on the map and you won't get new "
                  'requests. Your current trip (if any) carries on.',
                  style: TextStyle(color: Colors.white70, fontSize: 14.5),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppTheme.ink,
                    minimumSize: const Size.fromHeight(52),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: const Text(
                    'Go off work',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                  ),
                  child: const Text('Keep working'),
                ),
              ],
            ),
          ),
        ),
      );
      if (sure != true) return;
    }
    await WorkMode.set(on);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            on
                ? "You're at work. Shippers can see you now."
                : "You're off work. Rest well!",
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      toggled: atWork,
      label: 'At work',
      child: GestureDetector(
        onTap: () => _toggle(context),
        behavior: HitTestBehavior.opaque,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 58,
              height: 32,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: atWork ? AppTheme.lime : Colors.white24,
                borderRadius: BorderRadius.circular(20),
              ),
              child: AnimatedAlign(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutBack,
                alignment: atWork
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    color: atWork ? AppTheme.ink : Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    atWork ? Icons.power_settings_new_rounded : Icons.bedtime,
                    size: 15,
                    color: atWork ? AppTheme.lime : AppTheme.ink,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              atWork ? 'At work' : 'Off',
              style: TextStyle(
                fontFamily: 'Figtree',
                color: atWork ? AppTheme.lime : Colors.white60,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Applies the dark-map colour filter once to the whole tile layer, instead
/// of wrapping every tile in its own ColorFiltered (one offscreen layer per
/// tile, re-composited on every pan and location tick).
Widget _darkTiles(BuildContext context, Widget tiles) {
  final filter = AppTheme.mapColorFilter(context);
  if (filter == null) return tiles;
  return ColorFiltered(colorFilter: filter, child: tiles);
}

/// "You are here" marker with ripples that spread out and fade, always on.
/// Sized in screen pixels so it looks the same at any zoom. When searching or
/// online the ripples turn amber, go a little faster and reach further.
class _MyLocationMarker extends StatefulWidget {
  static const double size = 170;
  final bool active;
  const _MyLocationMarker({required this.active});

  @override
  State<_MyLocationMarker> createState() => _MyLocationMarkerState();
}

class _MyLocationMarkerState extends State<_MyLocationMarker>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  Duration get _period => widget.active
      ? const Duration(milliseconds: 2400)
      : const Duration(milliseconds: 3600);

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
      vsync: this,
      duration: _period,
      // Keep rippling even if the phone's "remove animations" setting is on.
      animationBehavior: AnimationBehavior.preserve,
    )..repeat();
  }

  @override
  void didUpdateWidget(covariant _MyLocationMarker old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active) {
      // Keep the current phase so the change doesn't visibly jump.
      final t = _c.value;
      _c.duration = _period;
      // Order matters: setting value stops the controller, so set the phase
      // first and then repeat from it. (The other way round froze the ripples
      // whenever you went online or started searching.)
      _c.value = t;
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.active ? AppTheme.amber : AppTheme.lime;
    return IgnorePointer(
      // Only the dot should feel tappable; ripples must not block the map.
      ignoring: true,
      child: RepaintBoundary(
        // Ripples repaint every frame; keep that repaint confined here.
        child: Stack(
          alignment: Alignment.center,
          children: [
            CustomPaint(
              size: const Size.square(_MyLocationMarker.size),
              painter: _RipplePainter(
                progress: _c,
                color: color,
                reach: widget.active ? 1.0 : 0.9,
              ),
            ),
            // Soft halo under the dot
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.22),
              ),
            ),
            // The dot itself
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: widget.active ? AppTheme.amber : AppTheme.lime,
                border: Border.all(color: Colors.white, width: 3),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.35),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RipplePainter extends CustomPainter {
  final Animation<double> progress;
  final Color color;

  /// Fraction of the marker radius the outermost ripple reaches.
  final double reach;
  static const int rings = 3;

  _RipplePainter({
    required this.progress,
    required this.color,
    required this.reach,
  }) : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const minR = 12.0;
    final maxR = size.width / 2 * reach;
    for (var i = 0; i < rings; i++) {
      // Stagger the rings evenly so one is always on its way out.
      final t = (progress.value + i / rings) % 1.0;
      final eased = Curves.easeOutCubic.transform(t);
      final r = minR + (maxR - minR) * eased;
      final fade = (1 - t) * (1 - t);

      canvas.drawCircle(
        center,
        r,
        Paint()..color = color.withValues(alpha: 0.16 * fade),
      );
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = color.withValues(alpha: 0.65 * fade),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RipplePainter old) =>
      old.color != color || old.reach != reach || old.progress != progress;
}

/// Shown on the driver's home map while they're on a trip, in place of live
/// requests (a driver takes one load at a time).
class _ActiveTripCard extends StatelessWidget {
  final Trip trip;
  final VoidCallback onOpen;
  const _ActiveTripCard({required this.trip, required this.onOpen});

  static const _green = AppTheme.lime;

  String get _step {
    switch (trip.status) {
      case 'assigned':
        return 'Head to the pickup';
      case 'picked_up':
        return 'Cargo picked up';
      case 'in_transit':
        return 'Delivering';
      default:
        return 'On a trip';
    }
  }

  @override
  Widget build(BuildContext context) {
    final load = trip.load;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        color: AppTheme.darkSurface,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: _green.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: _green.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'YOUR TRIP',
                        style: TextStyle(
                          color: _green,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(child: Text(
                      _step,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  load?.title ?? 'Trip #${trip.id}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (load != null) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const AppIcon(
                        Icons.inventory_2_rounded,
                        size: 14,
                        color: AppTheme.amber,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          load.origin,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Icon(Icons.flag_rounded, size: 14, color: _green),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          load.destination,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Finish this trip to take new loads.',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ),
                    ElevatedButton.icon(
                      onPressed: onOpen,
                      icon: const Icon(Icons.navigation_rounded, size: 18),
                      label: const Text('Open trip'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.lime,
                        foregroundColor: AppTheme.ink,
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontFamily: 'Figtree',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Map pin: a round badge (truck / load) with a small label under it
/// ("3.2 km · 6 min", or "$120 · 6 min" for a driver who sent an offer).
class _LabeledPin extends StatelessWidget {
  final double size;
  final Color color;
  final IconData icon;
  final String? image;
  final String? label;
  final bool highlighted;
  final VoidCallback? onTap;

  /// When set, rings ripple out from the badge in this colour.
  final Color? ripple;

  const _LabeledPin({
    required this.size,
    required this.color,
    required this.icon,
    this.image,
    this.label,
    this.highlighted = false,
    this.onTap,
    this.ripple,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Fixed to the badge's size. The column above gives unbounded
          // height, and an OverflowBox fills whatever it's given, so without
          // this the ripple box became infinitely tall (NaN offsets).
          SizedBox(
            width: size,
            height: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (ripple != null)
                  // Wider than the pin: centred on it, spilling outside.
                  OverflowBox(
                    minWidth: _PinRipple.size,
                    maxWidth: _PinRipple.size,
                    minHeight: _PinRipple.size,
                    maxHeight: _PinRipple.size,
                    child: _PinRipple(color: ripple!),
                  ),
                _badge(),
              ],
            ),
          ),
          if (label != null) ...[const SizedBox(height: 4), _labelChip()],
        ],
      ),
    );
  }

  Widget _badge() {
    final r = BorderRadius.circular(size * 0.28);
    if (image == null) {
      // White rounded square with a dark icon, as on ride-hailing maps.
      return Container(
        width: size * 0.85,
        height: size * 0.85,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: r,
          border: Border.all(
            color: highlighted ? color : Colors.black.withValues(alpha: 0.6),
            width: highlighted ? 3 : 2,
          ),
          boxShadow: [
            if (highlighted)
              BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 12),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(child: AppIcon(icon, color: AppTheme.ink, size: 28)),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppTheme.darkSurface,
        shape: BoxShape.circle,
        border: Border.all(color: color, width: highlighted ? 3 : 2),
        boxShadow: [
          if (highlighted)
            BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 12),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: image != null
          ? Image.network(
              image!,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => AppIcon(icon, color: color, size: 20),
            )
          : AppIcon(icon, color: color, size: 20),
    );
  }

  Widget _labelChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: highlighted
            ? AppTheme.amber
            : AppTheme.darkSurface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: highlighted ? AppTheme.amber : AppTheme.darkBorder,
        ),
      ),
      child: Text(
        label!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: highlighted ? AppTheme.ink : Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

/// Colour of the ripples on shippers' live requests (driver map).
const _requestCoral = Color(0xFFFF7A59);

/// Rings spreading out from a map pin and fading. Same look as the
/// driver's own location ripple, in a different colour.
class _PinRipple extends StatefulWidget {
  static const double size = 112;
  final Color color;
  const _PinRipple({required this.color});

  @override
  State<_PinRipple> createState() => _PinRippleState();
}

class _PinRippleState extends State<_PinRipple>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
    // Keep rippling even with the phone's "remove animations" setting on.
    animationBehavior: AnimationBehavior.preserve,
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // No RepaintBoundary: the pin moves with the map, so a separate layer
    // gets re-placed every frame anyway (Flutter flagged it as ineffective).
    return IgnorePointer(
      child: CustomPaint(
        size: const Size.square(_PinRipple.size),
        painter: _RipplePainter(progress: _c, color: widget.color, reach: 1),
      ),
    );
  }
}

/// The shipper's selected pickup point: a white square on the spot with a
/// dark callout above it ("Pickup point / Mbizi Street").
class _PickupPin extends StatelessWidget {
  static const double width = 220, height = 112, square = 44;
  final String place;
  const _PickupPin({required this.place});

  @override
  Widget build(BuildContext context) {
    final (city, details) = splitPlace(place);
    final where = details.isNotEmpty ? details : (city?.label ?? place);
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Container(
          constraints: const BoxConstraints(maxWidth: width),
          padding: const EdgeInsets.fromLTRB(12, 7, 8, 8),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1D21),
            borderRadius: BorderRadius.circular(10),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Pickup point',
                      style: TextStyle(
                        fontFamily: 'Figtree',
                        color: Colors.white60,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      where,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Figtree',
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                color: Colors.white,
                size: 20,
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: square,
          height: square,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.black, width: 2.5),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: const AppIcon(
            Icons.inventory_2_rounded,
            size: 22,
            color: AppTheme.ink,
          ),
        ),
      ],
    );
  }
}

/// A driver's truck on the map, seen from above, with an optional label
/// under it ("\$120 · ★4.8" for an offer).
class _TruckPin extends StatelessWidget {
  static const double box = 52, height = 80;
  final double degrees;
  final bool highlighted;
  final String? label;
  final VoidCallback? onTap;

  const _TruckPin({
    required this.degrees,
    this.highlighted = false,
    this.label,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: box,
            child: Center(
              child: SmoothTurn(
                degrees: degrees,
                child: MapTruck(
                  length: 44,
                  cab: highlighted ? AppTheme.amber : AppTheme.lime,
                ),
              ),
            ),
          ),
          if (label != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: highlighted ? AppTheme.amber : const Color(0xFF1C1D21),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                label!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'Figtree',
                  color: highlighted ? AppTheme.ink : Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Driver map: shows how many live requests there are and opens the list of
/// their locations.
class _LoadsFab extends StatelessWidget {
  final int count;
  final bool active;
  final VoidCallback onTap;
  const _LoadsFab({
    required this.count,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Load locations, $count',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: active
                ? _requestCoral
                : AppTheme.darkSurface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(14),
            elevation: 6,
            shadowColor: Colors.black54,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: active
                        ? _requestCoral
                        : _requestCoral.withValues(alpha: 0.5),
                  ),
                ),
                child: AppIcon(
                  active ? Icons.close_rounded : Icons.inventory_2_rounded,
                  color: active ? AppTheme.ink : _requestCoral,
                ),
              ),
            ),
          ),
          if (count > 0 && !active)
            Positioned(
              right: -6,
              top: -6,
              child: Container(
                constraints: const BoxConstraints(minWidth: 20),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  color: _requestCoral,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.darkBg, width: 2),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppTheme.ink,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A floating row of tappable load locations (nearest first). Tap one to
/// fly to it, tap it again to open the load.
class _LoadLocationsBar extends StatelessWidget {
  final List<NearbyMarker> loads;
  final int? selectedId;
  final void Function(NearbyMarker) onSelect;
  final VoidCallback onShowAll;

  const _LoadLocationsBar({
    required this.loads,
    required this.selectedId,
    required this.onSelect,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    if (loads.isEmpty) {
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.darkSurface.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.darkBorder),
          ),
          child: const Text(
            'No load requests near you right now',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
      );
    }
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: loads.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          if (i == 0) {
            return _chip(
              selected: false,
              onTap: onShowAll,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.zoom_out_map_rounded,
                    size: 18,
                    color: _requestCoral,
                  ),
                  SizedBox(width: 6),
                  Text(
                    'All',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            );
          }
          final m = loads[i - 1];
          final selected = m.id == selectedId;
          final place = m.load?.origin.trim().isNotEmpty == true
              ? m.load!.originCity
              : m.title;
          return _chip(
            selected: selected,
            onTap: () => onSelect(m),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.location_on_rounded,
                  size: 20,
                  color: selected ? AppTheme.ink : _requestCoral,
                ),
                const SizedBox(width: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        place,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected ? AppTheme.ink : Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      Text(
                        selected
                            ? 'Tap again to open'
                            : '${formatKm(m.distanceKm)} · '
                                  '${formatMinutes(estimateDriveMinutes(m.distanceKm))}',
                        style: TextStyle(
                          color: selected
                              ? AppTheme.ink.withValues(alpha: 0.8)
                              : Colors.white70,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 4),
                  const Icon(Icons.chevron_right_rounded, color: AppTheme.ink),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _chip({
    required bool selected,
    required VoidCallback onTap,
    required Widget child,
  }) {
    return Material(
      color: selected
          ? _requestCoral
          : AppTheme.darkSurface.withValues(alpha: 0.96),
      borderRadius: BorderRadius.circular(16),
      elevation: 6,
      shadowColor: Colors.black54,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? _requestCoral
                  : _requestCoral.withValues(alpha: 0.35),
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Square pen button beside "Request a truck": edit the selected load.
class _EditLoadButton extends StatelessWidget {
  final VoidCallback onTap;
  const _EditLoadButton({required this.onTap});

  static const _green = AppTheme.lime;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Edit load',
      child: Material(
        color: AppTheme.darkSurfaceHigh,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _green.withValues(alpha: 0.5)),
            ),
            child: const Icon(Icons.edit_rounded, color: _green, size: 24),
          ),
        ),
      ),
    );
  }
}
