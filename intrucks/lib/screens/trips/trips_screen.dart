import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/auth_provider.dart';
import '../../providers/market_provider.dart';
import '../../widgets/rate_sheet.dart';
import '../../widgets/rating_badge.dart';
import '../../widgets/status_pill.dart';
import 'trip_track_screen.dart';

class TripsScreen extends StatefulWidget {
  const TripsScreen({super.key});

  @override
  State<TripsScreen> createState() => _TripsScreenState();
}

class _TripsScreenState extends State<TripsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => context.read<MarketProvider>().fetchTrips(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final market = context.watch<MarketProvider>();
    final isDriver = context.watch<AuthProvider>().user?.isDriver ?? false;
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Trips'),
      ),
      body: RefreshIndicator(
        onRefresh: () => market.fetchTrips(),
        child: market.loading && market.trips.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : market.trips.isEmpty
            ? ListView(
                children: [
                  const SizedBox(height: 140),
                  Icon(Icons.route_outlined, size: 64, color: AppTheme.secondaryText(context)),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      'No trips yet.',
                      style: TextStyle(color: AppTheme.secondaryText(context)),
                    ),
                  ),
                ],
              )
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: market.trips.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, i) =>
                    _TripCard(trip: market.trips[i], isDriver: isDriver),
              ),
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  final Trip trip;
  final bool isDriver;
  const _TripCard({required this.trip, required this.isDriver});

  String? get _nextStatus {
    switch (trip.status) {
      case 'assigned':
        return 'picked_up';
      case 'picked_up':
        return 'in_transit';
      case 'in_transit':
        return 'delivered';
      default:
        return null;
    }
  }

  String _label(String s) =>
      {
        'picked_up': 'Mark picked up',
        'in_transit': 'Start transit',
        'delivered': 'Mark delivered',
      }[s] ??
      s;

  @override
  Widget build(BuildContext context) {
    final market = context.read<MarketProvider>();
    final load = trip.load;
    return Card(
      color: AppTheme.surface(context),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (load?.image != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(
                      load!.image!,
                      width: 44,
                      height: 44,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox(),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Text(
                    load?.title ?? 'Trip #${trip.id}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                StatusPill(trip.status),
              ],
            ),
            const SizedBox(height: 8),
            if (load != null)
              Row(
                children: [
                  Icon(Icons.route, size: 16, color: AppTheme.secondaryText(context)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${load.originCity} → ${load.destinationCity}',
                      style: TextStyle(color: AppTheme.secondaryText(context)),
                    ),
                  ),
                ],
              ),
            // Shippers: who's driving, with their rating.
            if (!isDriver && trip.bid?.driver != null) ...[
              const SizedBox(height: 6),
              Row(
                children: [
                  Icon(Icons.person_rounded, size: 16, color: AppTheme.secondaryText(context)),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      trip.bid!.driver!.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: AppTheme.primaryText(context), fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  RatingBadge.fromText(
                    trip.bid!.driver!.ratingAvg,
                    trip.bid!.driver!.ratingCount,
                    size: 12,
                    textColor: AppTheme.primaryText(context),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 4),
            if (trip.bid != null)
              Text(
                'Agreed: \$${trip.bid!.price}',
                style: const TextStyle(
                  color: AppTheme.lime,
                  fontWeight: FontWeight.w600,
                ),
              ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(46),
                    ),
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => TripTrackScreen(trip: trip),
                      ),
                    ),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Track'),
                  ),
                ),
                const SizedBox(width: 12),
                // Driver advances the trip; shipper completes it.
                if (isDriver && _nextStatus != null)
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                      ),
                      onPressed: () =>
                          market.updateTripStatus(trip.id, _nextStatus!),
                      child: Text(_label(_nextStatus!)),
                    ),
                  )
                else if (!isDriver && trip.status == 'delivered')
                  Expanded(
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                      ),
                      onPressed: () => market.completeTrip(trip.id),
                      child: const Text('Confirm & pay'),
                    ),
                  )
                else if (!isDriver &&
                    (trip.status == 'completed' || trip.status == 'delivered') &&
                    trip.myRating == null)
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                      ),
                      onPressed: () => _showRateDialog(context, market, trip.id),
                      icon: const Icon(Icons.star_outline),
                      label: const Text('Rate'),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showRateDialog(
    BuildContext context,
    MarketProvider market,
    int tripId,
  ) async {
    final d = trip.bid?.driver;
    final stars = await showRateSheet(
      context,
      tripId: tripId,
      personName: d == null ? 'your driver' : (d.username.isNotEmpty ? d.username : 'your driver'),
    );
    if (stars != null && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Thanks! You gave $stars star${stars == 1 ? '' : 's'}.')),
      );
    }
  }
}
