import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../core/theme.dart';
import '../providers/notification_provider.dart';
import 'shipper/load_bids_screen.dart';
import 'trips/trip_track_screen.dart';
import '../providers/market_provider.dart';
import '../widgets/map_truck.dart';

class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<NotificationProvider>().fetchNotifications();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(
            onPressed: () => context.read<NotificationProvider>().markAllAsRead(),
            child: const Text('Mark all read', style: TextStyle(color: AppTheme.lime)),
          ),
        ],
      ),
      body: Consumer<NotificationProvider>(
        builder: (context, provider, child) {
          if (provider.notifications.isEmpty) {
            return _buildEmpty(context);
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: provider.notifications.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              final n = provider.notifications[index];
              return _NotificationCard(notification: n);
            },
          );
        },
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.notifications_none, size: 64, color: AppTheme.secondaryText(context).withValues(alpha: 0.3)),
          const SizedBox(height: 16),
          Text(
            'No notifications yet',
            style: TextStyle(color: AppTheme.secondaryText(context), fontSize: 16),
          ),
        ],
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  final AppNotification notification;
  const _NotificationCard({required this.notification});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => _handleTap(context),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: notification.isRead ? AppTheme.surface(context) : AppTheme.softAccent(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: notification.isRead ? AppTheme.border(context) : AppTheme.lime.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildIcon(),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          notification.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: notification.isRead ? FontWeight.w600 : FontWeight.w800,
                            fontSize: 15,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        DateFormat('HH:mm').format(notification.createdAt),
                        style: TextStyle(fontSize: 11, color: AppTheme.secondaryText(context)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    notification.message,
                    style: TextStyle(color: AppTheme.secondaryText(context), fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildIcon() {
    IconData iconData;
    Color color;
    switch (notification.type) {
      case 'load_posted':
        iconData = Icons.inventory_2_outlined;
        color = Colors.orange;
        break;
      case 'bid_placed':
        iconData = Icons.gavel_outlined;
        color = AppTheme.lime;
        break;
      case 'bid_accepted':
        iconData = Icons.check_circle_outline;
        color = Colors.green;
        break;
      case 'trip_started':
        iconData = Icons.local_shipping_outlined;
        color = Colors.blue;
        break;
      case 'trip_completed':
        iconData = Icons.home_outlined;
        color = Colors.purple;
        break;
      default:
        iconData = Icons.notifications_none;
        color = AppTheme.slate;
    }
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        shape: BoxShape.circle,
      ),
      child: AppIcon(iconData, color: color, size: 20),
    );
  }

  void _handleTap(BuildContext context) async {
    context.read<NotificationProvider>().markAsRead(notification.id);
    
    final market = context.read<MarketProvider>();
    final data = notification.data;

    if (notification.type == 'load_posted' && data['load_id'] != null) {
      // For drivers
      final load = await market.fetchLoad(data['load_id']);
      if (load != null && context.mounted) {
        // Since we don't have easy access to the BrowseLoadsScreen's bid sheet logic here
        // We could just navigate to the Find Loads tab or a detail screen if implemented.
        // For now, let's just go back to home find loads.
      }
    } else if (notification.type == 'bid_placed' && data['load_id'] != null) {
      // For shippers
      final load = await market.fetchLoad(data['load_id']);
      if (load != null && context.mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => LoadBidsScreen(load: load)));
      }
    } else if ((notification.type == 'bid_accepted' || notification.type.contains('trip')) && data['trip_id'] != null) {
      // For both
      await market.fetchTrips();
      final trip = market.trips.firstWhere((t) => t.id == data['trip_id']);
      if (context.mounted) {
        Navigator.push(context, MaterialPageRoute(builder: (_) => TripTrackScreen(trip: trip)));
      }
    }
  }
}
