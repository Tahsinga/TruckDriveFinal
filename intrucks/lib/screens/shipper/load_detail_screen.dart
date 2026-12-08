import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/auth_provider.dart';
import '../../services/route_service.dart';
import '../../widgets/full_screen_image.dart';
import '../../widgets/status_pill.dart';
import 'load_bids_screen.dart';

const _accent = Color(0xFF5DD3A8);
const _muted = Colors.white70;

/// Full details of a load, for drivers (with "Place a bid") and for the
/// shipper who owns it (with "View offers").
class LoadDetailScreen extends StatefulWidget {
  final Load load;

  /// Opens the bid sheet. Pass it from the driver's screens; when null the
  /// bid button is hidden.
  final VoidCallback? onBid;

  const LoadDetailScreen({super.key, required this.load, this.onBid});

  @override
  State<LoadDetailScreen> createState() => _LoadDetailScreenState();
}

class _LoadDetailScreenState extends State<LoadDetailScreen> {
  final NetworkTileProvider _tileProvider = NetworkTileProvider();
  List<LatLng> _routePoints = [];
  RouteInfo? _route;
  bool _loadingRoute = false;

  Load get load => widget.load;

  bool get _hasCoords =>
      load.originLat != null &&
      load.originLng != null &&
      load.destLat != null &&
      load.destLng != null;

  @override
  void initState() {
    super.initState();
    _fetchRoute();
  }

  Future<void> _fetchRoute() async {
    if (!_hasCoords) return;
    setState(() => _loadingRoute = true);
    try {
      final info = await RouteService.getRoute(
        LatLng(load.originLat!, load.originLng!),
        LatLng(load.destLat!, load.destLng!),
      );
      if (mounted) {
        setState(() {
          _route = info;
          _routePoints = info.points;
        });
      }
    } catch (e) {
      debugPrint('Error fetching route: $e');
    } finally {
      if (mounted) setState(() => _loadingRoute = false);
    }
  }

  String? get _distanceText {
    final km = load.estimatedDistanceKm ??
        (_route != null ? _route!.distanceMeters / 1000 : null);
    if (km == null || km <= 0) return null;
    return km >= 100 ? '${km.round()} km' : '${km.toStringAsFixed(1)} km';
  }

  String? get _durationText {
    final hours = load.estimatedDurationHours ??
        (_route != null ? _route!.durationSeconds / 3600 : null);
    if (hours == null || hours <= 0) return null;
    final h = hours.floor();
    final m = ((hours - h) * 60).round();
    if (h == 0) return '$m min';
    return m == 0 ? '$h h' : '$h h $m min';
  }

  String _pickupText() {
    final raw = load.pickupDate.trim();
    if (raw.isEmpty) return 'Not set';
    final d = DateTime.tryParse(raw);
    return d == null ? raw : DateFormat('EEE, d MMM yyyy').format(d);
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;
    final isDriver = user?.isDriver ?? false;
    final isOwner = user?.isShipper == true;
    final isOpen = load.status == 'open';

    final showBid = isDriver && isOpen && widget.onBid != null;
    final showOffers = isOwner && isOpen;

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      body: CustomScrollView(
        slivers: [
          _header(context),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                _summaryCard(),
                const SizedBox(height: 14),
                _factsGrid(),
                const SizedBox(height: 14),
                _routeCard(),
                if (_hasCoords) ...[
                  const SizedBox(height: 14),
                  _mapCard(),
                ],
                const SizedBox(height: 14),
                _section(
                  icon: Icons.notes_rounded,
                  title: 'Description',
                  child: Text(
                    load.description.trim().isNotEmpty
                        ? load.description.trim()
                        : 'No description provided.',
                    style: const TextStyle(color: _muted, fontSize: 14, height: 1.5),
                  ),
                ),
                if (load.shipper != null) ...[
                  const SizedBox(height: 14),
                  _shipperCard(load.shipper!),
                ],
              ]),
            ),
          ),
        ],
      ),
      bottomNavigationBar: (showBid || showOffers)
          ? _bottomBar(
              label: showBid ? 'Place a bid' : 'View offers (${load.bidCount})',
              showBudget: showBid,
              icon: showBid ? Icons.gavel_rounded : Icons.list_alt_rounded,
              onPressed: showBid
                  ? widget.onBid!
                  : () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => LoadBidsScreen(load: load)),
                      ),
            )
          : null,
    );
  }

  // ---- Header -------------------------------------------------------------

  Widget _header(BuildContext context) {
    final hasImage = load.image != null;
    return SliverAppBar(
      pinned: true,
      expandedHeight: hasImage ? 240 : 150,
      backgroundColor: AppTheme.darkSurface,
      surfaceTintColor: Colors.transparent,
      iconTheme: const IconThemeData(color: Colors.white),
      title: const Text(
        'Load details',
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 18),
      ),
      flexibleSpace: hasImage
          ? FlexibleSpaceBar(
              background: GestureDetector(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => FullScreenImage(
                      imageUrl: load.image!,
                      heroTag: 'load_image_${load.id}',
                    ),
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Hero(
                      tag: 'load_image_${load.id}',
                      child: Image.network(
                        load.image!,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Container(color: AppTheme.darkSurfaceHigh),
                      ),
                    ),
                    // Darken the top so the back button and title stay readable.
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0xAA000000), Colors.transparent, Color(0x66000000)],
                          stops: [0, 0.45, 1],
                        ),
                      ),
                    ),
                    Positioned(
                      right: 12,
                      bottom: 12,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.zoom_out_map_rounded, size: 14, color: Colors.white),
                            SizedBox(width: 6),
                            Text('Tap to view',
                                style: TextStyle(color: Colors.white, fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : FlexibleSpaceBar(
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    colors: [AppTheme.teal, AppTheme.tealLight],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Stack(
                  children: [
                    Positioned(
                      right: -30,
                      bottom: -40,
                      child: Icon(
                        Icons.local_shipping_rounded,
                        size: 170,
                        color: Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                    Positioned(
                      left: 20,
                      right: 20,
                      bottom: 18,
                      child: Row(
                        children: [
                          const Icon(Icons.alt_route_rounded, color: Colors.white70, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${load.origin}  →  ${load.destination}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  // ---- Sections -----------------------------------------------------------

  Widget _summaryCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusPill(load.status),
              const SizedBox(width: 8),
              if (load.cargoType.trim().isNotEmpty)
                Flexible(
                  child: Text(
                    load.cargoType,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _muted, fontSize: 13),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            load.title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text("Shipper's budget", style: TextStyle(color: _muted, fontSize: 12)),
                    const SizedBox(height: 2),
                    Text(
                      load.budget != null ? '\$${load.budget}' : 'Open to offers',
                      style: TextStyle(
                        color: AppTheme.amber,
                        fontSize: load.budget != null ? 28 : 18,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.gavel_rounded, size: 15, color: _accent),
                    const SizedBox(width: 6),
                    Text(
                      load.bidCount == 1 ? '1 bid so far' : '${load.bidCount} bids so far',
                      style: const TextStyle(
                        color: _accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _factsGrid() {
    final facts = <(IconData, String, String)>[
      (Icons.event_rounded, 'Pickup date', _pickupText()),
      (Icons.scale_rounded, 'Weight',
          load.weightKg.trim().isEmpty ? 'Not set' : '${load.weightKg} kg'),
      (Icons.local_shipping_rounded, 'Truck needed',
          load.requiredTruckType.trim().isEmpty ? 'Any' : load.requiredTruckType),
      (Icons.inventory_2_rounded, 'Cargo',
          load.cargoType.trim().isEmpty ? 'Not set' : load.cargoType),
      (Icons.straighten_rounded, 'Distance',
          _distanceText ?? (_loadingRoute ? 'Calculating…' : 'Unknown')),
      (Icons.schedule_rounded, 'Drive time',
          _durationText ?? (_loadingRoute ? 'Calculating…' : 'Unknown')),
    ];

    return LayoutBuilder(
      builder: (context, c) {
        final w = (c.maxWidth - 10) / 2;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final f in facts)
              SizedBox(
                width: w,
                child: _card(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: _accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(f.$1, size: 18, color: _accent),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(f.$2, style: const TextStyle(color: _muted, fontSize: 11)),
                            const SizedBox(height: 2),
                            Text(
                              f.$3,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _routeCard() {
    // Multi-stop loads list every stop; otherwise just pickup → drop-off.
    final stops = load.isMultiStop && load.stops.isNotEmpty
        ? load.stops
        : [
            LoadStop(stopType: 'pickup', label: load.origin),
            LoadStop(stopType: 'dropoff', label: load.destination),
          ];

    return _section(
      icon: Icons.alt_route_rounded,
      title: load.isMultiStop ? 'Route · ${stops.length} stops' : 'Route',
      child: Column(
        children: [
          for (var i = 0; i < stops.length; i++)
            _stopRow(stops[i], isFirst: i == 0, isLast: i == stops.length - 1),
        ],
      ),
    );
  }

  Widget _stopRow(LoadStop s, {required bool isFirst, required bool isLast}) {
    final color = s.isPickup ? _accent : AppTheme.amber;
    final details = [
      if (s.contactName.isNotEmpty) s.contactName,
      if (s.notes.isNotEmpty) s.notes,
    ];
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 24,
            child: Column(
              children: [
                Container(
                  width: 2,
                  height: 6,
                  color: isFirst ? Colors.transparent : Colors.white24,
                ),
                Icon(
                  s.isPickup ? Icons.radio_button_checked : Icons.location_on,
                  size: s.isPickup ? 16 : 18,
                  color: color,
                ),
                Expanded(
                  child: Container(
                    width: 2,
                    color: isLast ? Colors.transparent : Colors.white24,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(top: 4, bottom: isLast ? 0 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.isPickup ? 'PICKUP' : 'DROP-OFF',
                    style: TextStyle(
                      color: color,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    s.label.isEmpty ? '—' : s.label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (details.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(details.join(' · '),
                        style: const TextStyle(color: _muted, fontSize: 12)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mapCard() {
    final a = LatLng(load.originLat!, load.originLng!);
    final b = LatLng(load.destLat!, load.destLng!);
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        height: 220,
        decoration: BoxDecoration(
          border: Border.all(color: AppTheme.darkBorder),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Stack(
          children: [
            FlutterMap(
              options: MapOptions(
                backgroundColor: AppTheme.darkBg,
                initialCameraFit: a == b
                    ? null
                    : CameraFit.bounds(
                        bounds: LatLngBounds(a, b),
                        padding: const EdgeInsets.all(36),
                      ),
                initialCenter: a,
                initialZoom: 13,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                ),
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
                  ),
                ),
                if (_routePoints.isNotEmpty)
                  PolylineLayer(
                    polylines: [
                      Polyline(points: _routePoints, strokeWidth: 4, color: _accent),
                    ],
                  ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: a,
                      width: 36,
                      height: 36,
                      child: const Icon(Icons.radio_button_checked, color: _accent, size: 24),
                    ),
                    Marker(
                      point: b,
                      width: 40,
                      height: 40,
                      alignment: Alignment.topCenter,
                      child: const Icon(Icons.location_on, color: AppTheme.amber, size: 36),
                    ),
                  ],
                ),
              ],
            ),
            if (_loadingRoute)
              const Positioned(
                top: 10,
                right: 10,
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: _accent),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _shipperCard(AppUser s) {
    final name = [s.firstName, s.lastName]
        .where((p) => p != null && p.trim().isNotEmpty)
        .join(' ');
    final rating = double.tryParse(s.ratingAvg) ?? 0;
    return _section(
      icon: Icons.person_rounded,
      title: 'Shipper',
      child: Row(
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: AppTheme.teal,
            child: Text(
              (s.username.isNotEmpty ? s.username[0] : '?').toUpperCase(),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        name.isNotEmpty ? name : '@${s.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (s.isVerified) ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.verified_rounded, size: 16, color: _accent),
                    ],
                  ],
                ),
                if (s.companyName != null && s.companyName!.trim().isNotEmpty)
                  Text(s.companyName!, style: const TextStyle(color: _muted, fontSize: 13)),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.star_rounded, size: 16, color: AppTheme.amber),
                    const SizedBox(width: 4),
                    Text(
                      s.ratingCount > 0
                          ? '${rating.toStringAsFixed(1)} · ${s.ratingCount} reviews'
                          : 'No reviews yet',
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ---- Building blocks ----------------------------------------------------

  Widget _section({required IconData icon, required String title, required Widget child}) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: _accent),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget _card({required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppTheme.darkSurfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.darkBorder),
      ),
      child: child,
    );
  }

  Widget _bottomBar({
    required String label,
    required IconData icon,
    required VoidCallback onPressed,
    bool showBudget = false,
  }) {
    final button = ElevatedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 20),
      label: Text(label),
      style: ElevatedButton.styleFrom(
        backgroundColor: AppTheme.teal,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(54),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    );
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.darkSurface,
        border: Border(top: BorderSide(color: AppTheme.darkBorder)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: !showBudget
              ? button
              : Row(
                  children: [
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Budget', style: TextStyle(color: _muted, fontSize: 12)),
                        Text(
                          load.budget != null ? '\$${load.budget}' : 'Open',
                          style: const TextStyle(
                            color: AppTheme.amber,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(width: 16),
                    Expanded(child: button),
                  ],
                ),
        ),
      ),
    );
  }
}
