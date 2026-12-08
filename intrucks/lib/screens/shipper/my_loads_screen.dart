import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../widgets/status_pill.dart';
import 'load_bids_screen.dart';
import 'post_load_screen.dart';
import '../trips/trip_track_screen.dart';

/// Brighter green used for accents in dark mode (teal is too dim on dark grey).
const _darkAccent = Color(0xFF5DD3A8);

Color _accentOf(BuildContext context) =>
    AppTheme.isDark(context) ? _darkAccent : AppTheme.teal;

class MyLoadsScreen extends StatefulWidget {
  const MyLoadsScreen({super.key});

  @override
  State<MyLoadsScreen> createState() => _MyLoadsScreenState();
}

class _MyLoadsScreenState extends State<MyLoadsScreen> {
  String _filter = 'all';

  static const _inProgress = {'assigned', 'picked_up', 'in_transit'};
  static const _done = {'delivered', 'completed'};

  bool _matches(Load l) {
    switch (_filter) {
      case 'open':
        return l.status == 'open';
      case 'progress':
        return _inProgress.contains(l.status);
      case 'done':
        return _done.contains(l.status);
      default:
        return true;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  /// Loads plus their trips, so assigned loads can open live tracking.
  Future<void> _refresh() async {
    final market = context.read<MarketProvider>();
    await Future.wait([market.fetchLoads(), market.refreshTripsSilently()]);
  }

  @override
  Widget build(BuildContext context) {
    final market = context.watch<MarketProvider>();
    final all = market.loads.where((l) => l.status != 'cancelled').toList();
    final visibleLoads = all.where(_matches).toList();
    final openCount = all.where((l) => l.status == 'open').length;
    final progressCount = all
        .where((l) => _inProgress.contains(l.status))
        .length;
    final doneCount = all.where((l) => _done.contains(l.status)).length;

    return Scaffold(
      backgroundColor: AppTheme.background(context),
      body: RefreshIndicator(
        color: AppTheme.teal,
        onRefresh: _refresh,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverToBoxAdapter(
              child: _Header(
                total: all.length,
                open: openCount,
                inProgress: progressCount,
                done: doneCount,
                loading: market.loading,
                onRefresh: _refresh,
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 60,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                  children: [
                    _FilterChip(
                      'All',
                      all.length,
                      _filter == 'all',
                      () => setState(() => _filter = 'all'),
                    ),
                    _FilterChip(
                      'Open',
                      openCount,
                      _filter == 'open',
                      () => setState(() => _filter = 'open'),
                    ),
                    _FilterChip(
                      'In progress',
                      progressCount,
                      _filter == 'progress',
                      () => setState(() => _filter = 'progress'),
                    ),
                    _FilterChip(
                      'Delivered',
                      doneCount,
                      _filter == 'done',
                      () => setState(() => _filter = 'done'),
                    ),
                  ],
                ),
              ),
            ),
            if (market.error != null && all.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyState(
                  icon: Icons.cloud_off_rounded,
                  title: 'Could not load your loads',
                  message: market.error!,
                  actionLabel: 'Try again',
                  onAction: _refresh,
                ),
              )
            else if (market.loading && all.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: CircularProgressIndicator(color: AppTheme.teal),
                ),
              )
            else if (visibleLoads.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: _EmptyState(
                  icon: Icons.inventory_2_outlined,
                  title: all.isEmpty ? 'No loads posted yet' : 'Nothing here',
                  message: all.isEmpty
                      ? 'Tap "Post a Load" to start moving your cargo.'
                      : 'No loads match this filter.',
                ),
              )
            else
              SliverPadding(
                // Bottom padding keeps the last card clear of the Post a Load button.
                padding: EdgeInsets.fromLTRB(
                  16,
                  10,
                  16,
                  // Nav bar height + room for the Post a Load button.
                  80 + MediaQuery.of(context).padding.bottom,
                ),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, index) => Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: _LoadCard(
                        load: visibleLoads[index],
                        trip: market.tripForLoad(visibleLoads[index].id),
                      ),
                    ),
                    childCount: visibleLoads.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final int total, open, inProgress, done;
  final bool loading;
  final VoidCallback onRefresh;
  const _Header({
    required this.total,
    required this.open,
    required this.inProgress,
    required this.done,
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
          padding: const EdgeInsets.fromLTRB(20, 12, 12, 20),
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
                          'My Loads',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          total == 1 ? '1 shipment' : '$total shipments',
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
                      disabledBackgroundColor: Colors.white.withValues(
                        alpha: 0.15,
                      ),
                    ),
                    icon: loading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(
                            Icons.refresh_rounded,
                            color: Colors.white,
                          ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  _Stat('Open', open, Icons.campaign_outlined),
                  const SizedBox(width: 10),
                  _Stat(
                    'In progress',
                    inProgress,
                    Icons.local_shipping_outlined,
                  ),
                  const SizedBox(width: 10),
                  _Stat('Delivered', done, Icons.task_alt_rounded),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final int value;
  final IconData icon;
  const _Stat(this.label, this.value, this.icon);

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
              '$value',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.8),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  const _FilterChip(this.label, this.count, this.selected, this.onTap);

  @override
  Widget build(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final accent = _accentOf(context);
    final selectedText = dark ? AppTheme.ink : Colors.white;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? accent : AppTheme.surface(context),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected ? accent : AppTheme.border(context),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected
                      ? selectedText
                      : AppTheme.primaryText(context),
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: dark ? 0.45 : 0.25)
                      : AppTheme.softAccent(context),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: selected ? selectedText : accent,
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

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 110),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AppTheme.softAccent(context),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 48, color: _accentOf(context)),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppTheme.primaryText(context),
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppTheme.secondaryText(context),
              height: 1.4,
            ),
          ),
          if (actionLabel != null) ...[
            const SizedBox(height: 18),
            OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(minimumSize: const Size(140, 44)),
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _LoadCard extends StatelessWidget {
  final Load load;

  /// The trip running this load (once a bid was accepted), if known.
  final Trip? trip;
  const _LoadCard({required this.load, this.trip});

  /// A driver is assigned and the trip isn't finished yet.
  bool get _tripLive =>
      trip != null &&
      trip!.status != 'completed' &&
      trip!.status != 'cancelled';

  /// Open loads go to their offers; once a driver is assigned, to the live
  /// tracking page (fetching the trip first if it isn't loaded yet).
  Future<void> _open(BuildContext context) async {
    if (load.status == 'open') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => LoadBidsScreen(load: load)),
      );
      return;
    }
    final market = context.read<MarketProvider>();
    var t = trip ?? market.tripForLoad(load.id);
    if (t == null) {
      await market.refreshTripsSilently();
      t = market.tripForLoad(load.id);
    }
    if (!context.mounted) return;
    final found = t;
    Navigator.push(
      context,
      MaterialPageRoute(
        // No trip on record (shouldn't happen): fall back to the offers.
        builder: (_) => found != null
            ? TripTrackScreen(trip: found)
            : LoadBidsScreen(load: load),
      ),
    );
  }

  bool get _canEditOrCancel => load.status == 'open';

  Future<void> _edit(BuildContext context) async {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => PostLoadScreen(existingLoad: load)),
    );
  }

  Future<void> _confirmCancel(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel this load?'),
        content: Text(
          'This will cancel "${load.title}" and it will no longer be visible to drivers. '
          'This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep load'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
            child: const Text('Cancel load'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final market = context.read<MarketProvider>();
    final ok = await market.cancelLoad(load.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? 'Load cancelled.' : (market.error ?? 'Could not cancel load.'),
        ),
        backgroundColor: ok ? null : Colors.redAccent,
      ),
    );
  }

  Color _statusColor(bool dark) {
    switch (load.status) {
      case 'open':
        return dark ? _darkAccent : AppTheme.teal;
      case 'assigned':
      case 'picked_up':
      case 'in_transit':
        return AppTheme.amber;
      case 'delivered':
      case 'completed':
        return dark ? const Color(0xFF9BCB6B) : const Color(0xFF3B6D11);
      default:
        return AppTheme.slate;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final text = AppTheme.primaryText(context);
    final muted = AppTheme.secondaryText(context);
    final accent = _accentOf(context);

    final details = <(IconData, String)>[
      if (load.weightKg.trim().isNotEmpty)
        (Icons.scale_outlined, '${load.weightKg} kg'),
      if (load.requiredTruckType.trim().isNotEmpty)
        (Icons.local_shipping_outlined, load.requiredTruckType),
      if (load.pickupDate.trim().isNotEmpty)
        (Icons.event_outlined, load.pickupDate),
    ];

    return Material(
      color: dark ? AppTheme.darkSurfaceHigh : Colors.white,
      borderRadius: BorderRadius.circular(18),
      elevation: dark ? 0 : 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.15),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(context),
        child: Container(
          // Coloured left edge shows the status at a glance.
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(color: _statusColor(dark), width: 4),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Image, title, status + cargo type, menu
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 4, 0),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        width: 52,
                        height: 52,
                        color: AppTheme.softAccent(context),
                        child: load.image != null
                            ? Image.network(
                                load.image!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, _, _) => Icon(
                                  Icons.inventory_2_rounded,
                                  color: accent,
                                ),
                              )
                            : Icon(Icons.inventory_2_rounded, color: accent),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            load.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: text,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              StatusPill(load.status),
                              if (load.cargoType.trim().isNotEmpty) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    load.cargoType,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (_canEditOrCancel)
                      PopupMenuButton<String>(
                        icon: Icon(Icons.more_vert, color: muted),
                        onSelected: (value) {
                          if (value == 'edit') {
                            _edit(context);
                          } else if (value == 'cancel') {
                            _confirmCancel(context);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'edit',
                            child: ListTile(
                              leading: Icon(Icons.edit_outlined),
                              title: Text('Edit load'),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'cancel',
                            child: ListTile(
                              leading: Icon(
                                Icons.cancel_outlined,
                                color: Colors.redAccent,
                              ),
                              title: Text(
                                'Cancel load',
                                style: TextStyle(color: Colors.redAccent),
                              ),
                              contentPadding: EdgeInsets.zero,
                            ),
                          ),
                        ],
                      )
                    else
                      const SizedBox(width: 12),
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
                        Icon(
                          Icons.radio_button_checked,
                          size: 14,
                          color: accent,
                        ),
                        Container(
                          width: 2,
                          height: 18,
                          margin: const EdgeInsets.symmetric(vertical: 2),
                          color: muted.withValues(alpha: 0.3),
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
                          _routeLine('From', load.origin, text, muted),
                          const SizedBox(height: 12),
                          _routeLine('To', load.destination, text, muted),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Weight / truck / pickup chips
              if (details.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: Wrap(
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
                            color: dark
                                ? Colors.white.withValues(alpha: 0.06)
                                : AppTheme.bg,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: AppTheme.border(context)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(d.$1, size: 14, color: muted),
                              const SizedBox(width: 6),
                              Text(
                                d.$2,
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
              Divider(height: 1, color: AppTheme.border(context)),
              // Budget + bids
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 12, 12),
                child: Row(
                  children: [
                    if (load.budget != null)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Budget',
                            style: TextStyle(color: muted, fontSize: 11),
                          ),
                          Text(
                            '\$${load.budget}',
                            style: const TextStyle(
                              color: AppTheme.amber,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      )
                    else
                      Text(
                        'No budget set',
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                    const Spacer(),
                    if (_tripLive)
                      ElevatedButton.icon(
                        onPressed: () => _open(context),
                        icon: const _LiveDot(),
                        label: const Text('Track trip'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.teal,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 38),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          textStyle: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.softAccent(context),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              trip != null
                                  ? Icons.receipt_long_rounded
                                  : Icons.gavel_rounded,
                              size: 15,
                              color: accent,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              trip != null
                                  ? 'View trip'
                                  : (load.bidCount == 1
                                        ? '1 bid'
                                        : '${load.bidCount} bids'),
                              style: TextStyle(
                                color: accent,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 18,
                              color: accent,
                            ),
                          ],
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

  Widget _routeLine(String label, String value, Color text, Color muted) {
    return Row(
      children: [
        SizedBox(
          width: 40,
          child: Text(
            label,
            style: TextStyle(
              color: muted,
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
              color: text,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// Small pulsing dot marking a trip that's live right now.
class _LiveDot extends StatefulWidget {
  const _LiveDot();

  @override
  State<_LiveDot> createState() => _LiveDotState();
}

class _LiveDotState extends State<_LiveDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1).animate(_c),
      child: Container(
        width: 9,
        height: 9,
        decoration: const BoxDecoration(
          color: Color(0xFF2ECC71),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
