import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../widgets/rating_badge.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../screens/trips/trip_track_screen.dart';
import '../../widgets/status_pill.dart';
import '../../widgets/map_truck.dart';

class LoadBidsScreen extends StatefulWidget {
  final Load load;
  const LoadBidsScreen({super.key, required this.load});

  @override
  State<LoadBidsScreen> createState() => _LoadBidsScreenState();
}

class _LoadBidsScreenState extends State<LoadBidsScreen> {
  late Future<List<Bid>> _future;

  @override
  void initState() {
    super.initState();
    _future = context.read<MarketProvider>().fetchBidsForLoad(widget.load.id);
  }

  void _reload() => setState(
    () => _future = context.read<MarketProvider>().fetchBidsForLoad(
      widget.load.id,
    ),
  );

  Future<void> _accept(Bid bid) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Accept this bid?'),
        content: Text(
          'Award the trip to @${bid.driver?.username} for \$${bid.price}? '
          'All other bids will be declined.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(minimumSize: const Size(90, 44)),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Accept'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    if (!mounted) return;
    final trip = await context.read<MarketProvider>().acceptBid(bid.id);
    if (trip != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bid accepted — trip created and escrow opened.'),
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => TripTrackScreen(trip: trip)),
      );
    }
  }

  Future<void> _reject(Bid bid) async {
    final ok = await context.read<MarketProvider>().rejectBid(bid.id);
    if (ok && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Bid declined.')));
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final load = widget.load;
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Incoming Offers'),
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(70),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: AppTheme.surface(context),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.border(context)),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.softAccent(context),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: load.image != null
                      ? Image.network(
                          load.image!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const AppIcon(
                            Icons.inventory_2_outlined,
                            size: 20,
                            color: AppTheme.lime,
                          ),
                        )
                      : const AppIcon(
                          Icons.inventory_2_outlined,
                          size: 20,
                          color: AppTheme.lime,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        load.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: AppTheme.primaryText(context),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${load.originCity} → ${load.destinationCity}',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                ),
                StatusPill(load.status),
              ],
            ),
          ),
        ),
      ),
      body: FutureBuilder<List<Bid>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final allBids = snap.data ?? [];
          // Only show 'pending' bids so rejected/expired offers disappear completely
          final bids = allBids.where((b) => b.status == 'pending').toList();

          if (bids.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppTheme.surface(context),
                      shape: BoxShape.circle,
                      border: Border.all(color: AppTheme.border(context)),
                    ),
                    child: Icon(
                      Icons.gavel_outlined,
                      size: 48,
                      color: AppTheme.lime.withValues(alpha: 0.4),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Waiting for offers...',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Bids from nearby drivers will appear here.',
                    style: TextStyle(color: AppTheme.secondaryText(context)),
                  ),
                ],
              ),
            );
          }
          // Sort bids by ID descending to show newest at bottom if using reverse: true,
          // or just newest at top. "Going upwards" usually implies reverse: true (chat style).
          bids.sort((a, b) => a.id.compareTo(b.id));

          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.separated(
              reverse: true, // "Going upwards"
              padding: const EdgeInsets.all(16),
              itemCount: bids.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (_, i) => _BidCard(
                bid: bids[i],
                canAccept: load.status == 'open',
                onAccept: () => _accept(bids[i]),
                onReject: () => _reject(bids[i]),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BidCard extends StatelessWidget {
  final Bid bid;
  final bool canAccept;
  final VoidCallback onAccept;
  final VoidCallback onReject;
  const _BidCard({
    required this.bid,
    required this.canAccept,
    required this.onAccept,
    required this.onReject,
  });

  @override
  Widget build(BuildContext context) {
    final d = bid.driver;
    final v = bid.vehicle;
    final isPending = canAccept && bid.status == 'pending';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppTheme.border(context)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              if (v?.image != null)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.network(
                      v!.image!,
                      width: 50,
                      height: 50,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Text(
                          '\$${bid.price}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: AppTheme.lime,
                            fontSize: 17,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(child: Text(
                          '@${d?.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: AppTheme.primaryText(context),
                          ),
                        )),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        RatingBadge.fromText(
                          d?.ratingAvg,
                          d?.ratingCount,
                          size: 12,
                          textColor: AppTheme.primaryText(context),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Can be there in ${bid.etaHours}h${bid.note.isNotEmpty ? " · ${bid.note}" : ""}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: AppTheme.secondaryText(context), fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                    if (v != null)
                      Text(
                        'Truck: ${v.make} ${v.model} (${v.plateNumber}) · ${v.capacityTonnes}t',
                        style: const TextStyle(
                          color: AppTheme.lime,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                  ],
                ),
              ),
              if (isPending)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: onReject,
                      icon: const Icon(
                        Icons.close,
                        color: Colors.redAccent,
                        size: 20,
                      ),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                    const SizedBox(width: 16),
                    IconButton(
                      onPressed: onAccept,
                      icon: const Icon(
                        Icons.check_circle,
                        color: AppTheme.lime,
                        size: 24,
                      ),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                    ),
                  ],
                )
              else
                Text(
                  bid.status.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.lime,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
