import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../widgets/eta_picker.dart';
import '../../widgets/notification_badge.dart';
import '../shipper/load_detail_screen.dart';
import '../trips/trip_track_screen.dart';

class BrowseLoadsScreen extends StatefulWidget {
  const BrowseLoadsScreen({super.key});

  @override
  State<BrowseLoadsScreen> createState() => _BrowseLoadsScreenState();
}

const _accentGreen = Color(0xFF5DD3A8);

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

  Future<void> _openBidSheet(Load load) async {
    final priceC = TextEditingController(text: load.budget ?? '');
    int? etaHours;
    final noteC = TextEditingController();
    final formKey = GlobalKey<FormState>();
    int? selectedVehicleId;
    bool sending = false;

    InputDecoration deco(String label, IconData icon, {String? hint}) => InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Icon(icon, size: 20),
          filled: true,
          fillColor: AppTheme.darkSurfaceHigh,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppTheme.darkBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppTheme.darkBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: _accentGreen, width: 1.4),
          ),
        );

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final market = ctx.watch<MarketProvider>();
        return Container(
          decoration: const BoxDecoration(
            color: AppTheme.darkSurface,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 12,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: Form(
            key: formKey,
            child: StatefulBuilder(
              builder: (context, setSheetState) {
                return SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 4,
                            decoration: BoxDecoration(
                              color: Colors.white24,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Make an offer',
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    load.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: const Icon(Icons.close_rounded, color: Colors.white70),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        // Route summary
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.darkSurfaceHigh,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.darkBorder),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.alt_route_rounded, size: 18, color: _accentGreen),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  '${load.origin}  →  ${load.destination}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (load.budget != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                            decoration: BoxDecoration(
                              color: AppTheme.amber.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.amber.withValues(alpha: 0.35)),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        "Shipper's budget",
                                        style: TextStyle(fontSize: 12, color: Colors.white70),
                                      ),
                                      Text(
                                        '\$${load.budget}',
                                        style: const TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w900,
                                          color: AppTheme.amber,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton(
                                  onPressed: () => priceC.text = load.budget!,
                                  style: TextButton.styleFrom(foregroundColor: AppTheme.amber),
                                  child: const Text('Use this price',
                                      style: TextStyle(fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        if (market.vehicles.isNotEmpty) ...[
                          DropdownButtonFormField<int>(
                            initialValue: selectedVehicleId,
                            dropdownColor: AppTheme.darkSurfaceHigh,
                            decoration: deco('Truck', Icons.local_shipping_rounded),
                            items: market.vehicles
                                .map((v) => DropdownMenuItem(
                                      value: v.id,
                                      child: Text('${v.make} ${v.model} · ${v.plateNumber}',
                                          overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (val) => setSheetState(() => selectedVehicleId = val),
                            validator: (v) => v == null ? 'Choose the truck for this load' : null,
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: priceC,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          decoration: deco('Your price', Icons.attach_money_rounded),
                          validator: (v) {
                            final n = double.tryParse((v ?? '').trim());
                            return (n == null || n <= 0) ? 'Enter a price' : null;
                          },
                        ),
                        const SizedBox(height: 16),
                        EtaPickerField(onChanged: (h) => etaHours = h),
                        const SizedBox(height: 16),
                        TextFormField(
                          controller: noteC,
                          maxLines: 2,
                          style: const TextStyle(color: Colors.white),
                          decoration: deco('Note to shipper (optional)', Icons.edit_note_rounded,
                              hint: 'Experience, availability…'),
                        ),
                        const SizedBox(height: 20),
                        ElevatedButton.icon(
                          onPressed: sending
                              ? null
                              : () async {
                                  if (!formKey.currentState!.validate()) return;
                                  setSheetState(() => sending = true);
                                  final m = context.read<MarketProvider>();
                                  final messenger = ScaffoldMessenger.of(this.context);
                                  final ok = await m.placeBid(
                                    loadId: load.id,
                                    price: priceC.text.trim(),
                                    etaHours: etaHours!,
                                    note: noteC.text.trim(),
                                    vehicleId: selectedVehicleId,
                                  );
                                  if (!ctx.mounted) return;
                                  setSheetState(() => sending = false);
                                  if (ok) Navigator.pop(ctx);
                                  messenger.showSnackBar(
                                    SnackBar(
                                      content: Text(ok
                                          ? 'Offer sent to the shipper.'
                                          : (m.error ?? 'Could not send your offer.')),
                                      backgroundColor: ok ? AppTheme.teal : Colors.redAccent,
                                    ),
                                  );
                                },
                          icon: sending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded, size: 18),
                          label: Text(sending ? 'Sending…' : 'Send offer'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.teal,
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(54),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                            textStyle:
                                const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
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
            if (market.loading && all.isEmpty)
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
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _OpenLoadCard(
                        load: loads[index],
                        onBid: activeTrip == null ? () => _openBidSheet(loads[index]) : null,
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
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppTheme.teal, AppTheme.tealLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
      ),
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
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                          ),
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
            Icon(icon, size: 18, color: Colors.white.withValues(alpha: 0.85)),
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

class _OpenLoadCard extends StatelessWidget {
  final Load load;
  /// Null while the driver is on another trip (bidding disabled).
  final VoidCallback? onBid;
  final VoidCallback onOpen;

  /// Pinned loads stay at the top of the list (saved across restarts).
  final bool pinned;
  final VoidCallback onTogglePin;
  const _OpenLoadCard({
    required this.load,
    required this.onBid,
    required this.onOpen,
    required this.pinned,
    required this.onTogglePin,
  });

  static const _accent = Color(0xFF5DD3A8);

  String _pickup() {
    final raw = load.pickupDate.trim();
    if (raw.isEmpty) return 'Pickup: flexible';
    final d = DateTime.tryParse(raw);
    return d == null ? raw : DateFormat('EEE d MMM').format(d);
  }

  String? _distance() {
    final km = load.estimatedDistanceKm;
    if (km == null || km <= 0) return null;
    return km >= 100 ? '${km.round()} km' : '${km.toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.secondaryText(context);
    final text = AppTheme.primaryText(context);
    final shipper = load.shipper;
    final distance = _distance();

    final chips = <(IconData, String)>[
      (Icons.event_rounded, _pickup()),
      if (load.weightKg.trim().isNotEmpty) (Icons.scale_rounded, '${load.weightKg} kg'),
      if (load.requiredTruckType.trim().isNotEmpty)
        (Icons.local_shipping_rounded, load.requiredTruckType),
      if (distance != null) (Icons.straighten_rounded, distance),
      if (load.isMultiStop) (Icons.alt_route_rounded, '${load.stops.length} stops'),
    ];

    return Material(
      color: AppTheme.darkSurfaceHigh,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: pinned ? AppTheme.amber.withValues(alpha: 0.6) : AppTheme.darkBorder,
              width: pinned ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (load.image != null)
                Hero(
                  tag: 'load_image_${load.id}',
                  child: Image.network(
                    load.image!,
                    height: 150,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            load.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: text,
                              height: 1.25,
                            ),
                          ),
                          if (load.cargoType.trim().isNotEmpty) ...[
                            const SizedBox(height: 3),
                            Text(load.cargoType,
                                style: TextStyle(color: muted, fontSize: 13)),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        onTogglePin();
                      },
                      tooltip: pinned ? 'Unpin' : 'Pin to top',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        pinned ? Icons.push_pin_rounded : Icons.push_pin_outlined,
                        color: pinned ? AppTheme.amber : muted,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text('Budget', style: TextStyle(color: muted, fontSize: 11)),
                        Text(
                          load.budget != null ? '\$${load.budget}' : 'Open',
                          style: const TextStyle(
                            color: AppTheme.amber,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Route
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Row(
                  children: [
                    Column(
                      children: [
                        const Icon(Icons.radio_button_checked, size: 14, color: _accent),
                        Container(
                          width: 2,
                          height: 18,
                          margin: const EdgeInsets.symmetric(vertical: 2),
                          color: Colors.white24,
                        ),
                        const Icon(Icons.location_on, size: 16, color: AppTheme.amber),
                      ],
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _routeLine('From', load.origin, text, muted),
                          const SizedBox(height: 12),
                          _routeLine('To', load.destination, text, muted),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Detail chips
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in chips)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppTheme.darkBorder),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(c.$1, size: 14, color: muted),
                            const SizedBox(width: 6),
                            Text(
                              c.$2,
                              style: TextStyle(
                                color: text,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const Divider(height: 1, color: AppTheme.darkBorder),
              // Footer: shipper + bids, actions
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (shipper != null)
                            Row(
                              children: [
                                Icon(Icons.person_rounded, size: 14, color: muted),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    shipper.companyName?.trim().isNotEmpty == true
                                        ? shipper.companyName!
                                        : '@${shipper.username}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: text, fontSize: 12),
                                  ),
                                ),
                                if (shipper.isVerified) ...[
                                  const SizedBox(width: 4),
                                  const Icon(Icons.verified_rounded, size: 13, color: _accent),
                                ],
                              ],
                            ),
                          const SizedBox(height: 2),
                          Text(
                            load.bidCount == 1 ? '1 bid so far' : '${load.bidCount} bids so far',
                            style: TextStyle(color: muted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: onOpen,
                      style: TextButton.styleFrom(foregroundColor: _accent),
                      child: const Text('Details'),
                    ),
                    const SizedBox(width: 4),
                    ElevatedButton(
                      onPressed: onBid,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.teal,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        minimumSize: const Size(0, 40),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        textStyle: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      child: Text(onBid == null ? 'On a trip' : 'Bid now'),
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

  Widget _routeLine(String label, String value, Color text, Color muted) {
    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(label,
              style: TextStyle(color: muted, fontSize: 12, fontWeight: FontWeight.w500)),
        ),
        Expanded(
          child: Text(
            value.isEmpty ? '—' : value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: text, fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ],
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
            const Icon(Icons.local_shipping_rounded, color: AppTheme.amber),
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
