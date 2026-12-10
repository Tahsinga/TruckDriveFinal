import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../core/work_mode.dart';
import '../../core/truck_types.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../widgets/notification_badge.dart';
import '../../widgets/offer_sheet.dart';
import '../shipper/load_detail_screen.dart';
import '../trips/trip_track_screen.dart';
import '../../widgets/map_truck.dart';

class BrowseLoadsScreen extends StatefulWidget {
  const BrowseLoadsScreen({super.key});

  @override
  State<BrowseLoadsScreen> createState() => _BrowseLoadsScreenState();
}

const _accentGreen = AppTheme.lime;

enum _Sort { newest, budget, pickup }

class _BrowseLoadsScreenState extends State<BrowseLoadsScreen> {
  String _filter = 'all'; // all | pinned | match | budget
  _Sort _sort = _Sort.newest;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<MarketProvider>().fetchLoads(status: 'open');
      context.read<MarketProvider>().fetchVehicles();
      context.read<MarketProvider>().refreshTripsSilently();
    });
  }

  Future<void> _refresh() async {
    final market = context.read<MarketProvider>();
    await Future.wait([
      market.fetchLoads(status: 'open'),
      market.fetchVehicles(),
      market.refreshTripsSilently(),
    ]);
  }

  bool _matchesTruck(Load l, Set<String> myTypes) {
    final need = l.requiredTruckType.trim().toLowerCase();
    if (need.isEmpty || need == 'any') return myTypes.isNotEmpty;
    return myTypes.contains(need);
  }

  double _budgetOf(Load l) => double.tryParse(l.budget ?? '') ?? -1;

  void _openDetails(Load load) {
    final busy = context.read<MarketProvider>().activeTrip != null;
    Navigator.push(
      context,
      MaterialPageRoute(
        // Busy drivers can look at loads but not bid.
        builder: (_) => LoadDetailScreen(load: load, onBid: busy ? null : () => _openBidSheet(load)),
      ),
    );
  }

  Future<void> _openBidSheet(Load load) => showOfferSheet(context, load);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: WorkMode.atWork,
    builder: (context, atWork, _) => _build(context, atWork),
  );

  Widget _build(BuildContext context, bool atWork) {
    final market = context.watch<MarketProvider>();
    final activeTrip = market.activeTrip;
    // Only loads within the search range chosen in Settings.
    final all = market.loads
        .where((l) => l.status == 'open' && l.isSearching && market.inSearchRange(l))
        .toList();
    final myTypes = market.vehicles
        .map((v) => v.truckType.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toSet();

    final matchCount = all.where((l) => _matchesTruck(l, myTypes)).length;
    final budgetCount = all.where((l) => l.budget != null).length;
    final pinnedCount = all.where((l) => market.isPinned(l.id)).length;
    final topBudget = all.map(_budgetOf).fold<double>(-1, (a, b) => b > a ? b : a);

    final filtered = all.where((l) {
      switch (_filter) {
        case 'pinned':
          return market.isPinned(l.id);
        case 'match':
          return _matchesTruck(l, myTypes);
        case 'budget':
          return l.budget != null;
        default:
          return true;
      }
    }).toList();
    switch (_sort) {
      case _Sort.budget:
        filtered.sort((a, b) => _budgetOf(b).compareTo(_budgetOf(a)));
      case _Sort.pickup:
        filtered.sort((a, b) {
          final da = DateTime.tryParse(a.pickupDate) ?? DateTime(9999);
          final db = DateTime.tryParse(b.pickupDate) ?? DateTime(9999);
          return da.compareTo(db);
        });
      case _Sort.newest:
        filtered.sort((a, b) => b.id.compareTo(a.id));
    }
    // Pinned loads first, each group keeping the chosen sort order.
    final loads = [
      ...filtered.where((l) => market.isPinned(l.id)),
      ...filtered.where((l) => !market.isPinned(l.id)),
    ];

    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      body: RefreshIndicator(
        color: _accentGreen,
        backgroundColor: AppTheme.darkSurfaceHigh,
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: _RequestsHeader(
                total: all.length,
                matching: matchCount,
                topBudget: topBudget > 0 ? topBudget : null,
                hasVehicles: myTypes.isNotEmpty,
                loading: market.loading,
                onRefresh: _refresh,
              ),
            ),
            if (activeTrip != null)
              SliverToBoxAdapter(
                child: _BusyBanner(
                  trip: activeTrip,
                  onOpen: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => TripTrackScreen(trip: activeTrip)),
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _Chip('All', all.length, _filter == 'all',
                                () => setState(() => _filter = 'all')),
                            if (pinnedCount > 0 || _filter == 'pinned')
                              _Chip('Pinned', pinnedCount, _filter == 'pinned',
                                  () => setState(() => _filter = 'pinned')),
                            if (myTypes.isNotEmpty)
                              _Chip('Fits my truck', matchCount, _filter == 'match',
                                  () => setState(() => _filter = 'match')),
                            _Chip('Has budget', budgetCount, _filter == 'budget',
                                () => setState(() => _filter = 'budget')),
                          ],
                        ),
                      ),
                    ),
                    PopupMenuButton<_Sort>(
                      tooltip: 'Sort',
                      initialValue: _sort,
                      color: AppTheme.darkSurfaceHigh,
                      onSelected: (s) => setState(() => _sort = s),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: _Sort.newest, child: Text('Newest first')),
                        PopupMenuItem(value: _Sort.budget, child: Text('Highest budget')),
                        PopupMenuItem(value: _Sort.pickup, child: Text('Pickup soonest')),
                      ],
                      icon: const Icon(Icons.sort_rounded, color: Colors.white70),
                    ),
                  ],
                ),
              ),
            ),
            if (!atWork)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: _OffWorkPanel(),
              )
            else if (market.loading && all.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator(color: _accentGreen)),
              )
            else if (loads.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _RequestsEmpty(
                  filtered: all.isNotEmpty,
                  onShowAll: () => setState(() => _filter = 'all'),
                ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  24 + MediaQuery.of(context).padding.bottom,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _OpenLoadCard(
                        load: loads[index],
                        offered: market.hasOffered(loads[index].id),
                        onOpen: () => _openDetails(loads[index]),
                        pinned: market.isPinned(loads[index].id),
                        onTogglePin: () => market.togglePin(loads[index].id),
                      ),
                    ),
                    childCount: loads.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _RequestsHeader extends StatelessWidget {
  final int total;
  final int matching;
  final double? topBudget;
  final bool hasVehicles;
  final bool loading;
  final Future<void> Function() onRefresh;
  const _RequestsHeader({
    required this.total,
    required this.matching,
    required this.topBudget,
    required this.hasVehicles,
    required this.loading,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.photoHeader('register', radius: 24),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 8, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Requests',
                          style: AppTheme.headline,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          total == 1
                              ? '1 shipper is looking for a truck'
                              : '$total shippers are looking for a truck',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.8),
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: loading ? null : onRefresh,
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.15),
                      disabledBackgroundColor: Colors.white.withValues(alpha: 0.15),
                    ),
                    icon: loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.refresh_rounded, color: Colors.white),
                  ),
                  const NotificationBadge(color: Colors.white),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _HeaderStat('Open requests', '$total', Icons.campaign_outlined),
                  const SizedBox(width: 10),
                  _HeaderStat(
                    'Fit my truck',
                    hasVehicles ? '$matching' : '—',
                    Icons.local_shipping_outlined,
                  ),
                  const SizedBox(width: 10),
                  _HeaderStat(
                    'Top budget',
                    topBudget == null ? '—' : '\$${topBudget!.toStringAsFixed(0)}',
                    Icons.payments_outlined,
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

class _HeaderStat extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  const _HeaderStat(this.label, this.value, this.icon);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppIcon(icon, size: 18, color: Colors.white.withValues(alpha: 0.85)),
            const SizedBox(height: 6),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  const _Chip(this.label, this.count, this.selected, this.onTap);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? _accentGreen : AppTheme.darkSurfaceHigh,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: selected ? _accentGreen : AppTheme.darkBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected ? AppTheme.ink : Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.45)
                      : _accentGreen.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: selected ? AppTheme.ink : _accentGreen,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RequestsEmpty extends StatelessWidget {
  final bool filtered;
  final VoidCallback onShowAll;
  const _RequestsEmpty({required this.filtered, required this.onShowAll});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 48),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: _accentGreen.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Icon(
              filtered ? Icons.filter_alt_off_rounded : Icons.search_off_rounded,
              size: 46,
              color: _accentGreen,
            ),
          ),
          const SizedBox(height: 20),
          Text(
            filtered ? 'No requests match this filter' : 'No open requests right now',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            filtered
                ? 'Try another filter to see more loads.'
                : "We'll notify you as soon as a shipper requests a truck. Pull down to refresh.",
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, height: 1.4),
          ),
          if (filtered) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onShowAll,
              style: OutlinedButton.styleFrom(
                foregroundColor: _accentGreen,
                side: const BorderSide(color: _accentGreen),
                minimumSize: const Size(140, 44),
              ),
              child: const Text('Show all'),
            ),
          ],
        ],
      ),
    );
  }
}

/// A request in the list, kept short: what, where, when and the price.
/// "View" (or a tap anywhere) opens the full details, where the driver
/// makes an offer.
class _OpenLoadCard extends StatelessWidget {
  final Load load;

  /// This driver already sent an offer on it.
  final bool offered;
  final VoidCallback onOpen;

  /// Pinned loads stay at the top of the list (saved across restarts).
  final bool pinned;
  final VoidCallback onTogglePin;
  const _OpenLoadCard({
    required this.load,
    required this.offered,
    required this.onOpen,
    required this.pinned,
    required this.onTogglePin,
  });

  String _meta() {
    final parts = <String>[];
    final d = DateTime.tryParse(load.pickupDate.trim());
    parts.add(d != null ? DateFormat('EEE d MMM').format(d) : 'Flexible date');
    if (load.requiredTruckType.trim().isNotEmpty) {
      parts.add(truckTypeLabel(load.requiredTruckType));
    }
    final km = load.estimatedDistanceKm;
    if (km != null && km > 0) {
      parts.add(km >= 100 ? '${km.round()} km' : '${km.toStringAsFixed(1)} km');
    }
    if (load.isMultiStop) parts.add('${load.stops.length} stops');
    return parts.join('  ·  ');
  }

  @override
  Widget build(BuildContext context) {
    const muted = Colors.white60;
    final shipper = load.shipper;
    final price = formatMoney(load.budget);
    final who = shipper == null
        ? null
        : (shipper.companyName?.trim().isNotEmpty == true
            ? shipper.companyName!
            : '@${shipper.username}');
    final offers = load.bidCount == 1 ? '1 offer' : '${load.bidCount} offers';

    return Material(
      color: AppTheme.darkSurfaceHigh,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: pinned
                  ? AppTheme.amber.withValues(alpha: 0.6)
                  : AppTheme.darkBorder,
              width: pinned ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Hero(
                    tag: 'load_image_${load.id}',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 52,
                        height: 52,
                        color: Colors.white.withValues(alpha: 0.06),
                        child: load.image != null
                            ? Image.network(
                                load.image!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => const AppIcon(
                                  Icons.inventory_2_rounded,
                                  color: AppTheme.amber,
                                ),
                              )
                            : const AppIcon(
                                Icons.inventory_2_rounded,
                                color: AppTheme.amber,
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          load.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${load.originCity}  →  ${load.destinationCity}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _meta(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        price ?? 'Open',
                        style: const TextStyle(
                          color: AppTheme.amber,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      InkResponse(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onTogglePin();
                        },
                        radius: 20,
                        child: Padding(
                          padding: const EdgeInsets.only(top: 8, left: 8),
                          child: Icon(
                            pinned
                                ? Icons.push_pin_rounded
                                : Icons.push_pin_outlined,
                            color: pinned ? AppTheme.amber : muted,
                            size: 19,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      who == null ? offers : '$who  ·  $offers',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: muted, fontSize: 12),
                    ),
                  ),
                  if (offered)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: AppTheme.lime.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: AppTheme.lime,
                          ),
                          SizedBox(width: 4),
                          Text(
                            'Offer sent',
                            style: TextStyle(
                              color: AppTheme.lime,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  SizedBox(
                    height: 34,
                    child: FilledButton.tonal(
                      onPressed: onOpen,
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.09),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.only(left: 14, right: 8),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(
                          fontFamily: 'Figtree',
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('View'),
                          Icon(Icons.chevron_right_rounded, size: 18),
                        ],
                      ),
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

/// Tells a driver on a trip why they can't bid right now.
class _BusyBanner extends StatelessWidget {
  final Trip trip;
  final VoidCallback onOpen;
  const _BusyBanner({required this.trip, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        decoration: BoxDecoration(
          color: AppTheme.amber.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.amber.withValues(alpha: 0.45)),
        ),
        child: Row(
          children: [
            const AppIcon(Icons.local_shipping_rounded, color: AppTheme.amber),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "You're on a trip",
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Deliver "${trip.load?.title ?? 'your current load'}" to bid on new requests.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ),
            TextButton(
              onPressed: onOpen,
              style: TextButton.styleFrom(foregroundColor: AppTheme.amber),
              child: const Text('Open trip', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Requests while the driver is off work: nothing to see, one button back.
class _OffWorkPanel extends StatelessWidget {
  const _OffWorkPanel();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.bedtime_rounded,
              size: 40,
              color: Colors.white60,
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            "You're off work",
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            "Shippers can't see you and no new requests come in. "
            'Switch on when you are ready to drive.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white60, fontSize: 14, height: 1.4),
          ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: () {
              HapticFeedback.mediumImpact();
              WorkMode.set(true);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.lime,
              foregroundColor: AppTheme.ink,
              minimumSize: const Size(200, 50),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.power_settings_new_rounded),
            label: const Text(
              'Start work',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}
