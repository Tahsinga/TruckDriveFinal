import 'dart:async';

import 'package:flutter/widgets.dart';

import '../providers/auth_provider.dart';
import '../providers/market_provider.dart';
import '../providers/notification_provider.dart';

/// Keeps trips and loads current while the app is open, so a delivery,
/// pickup, new bid or cancellation shows up on the other side straight
/// away, without restarting the app.
///
/// Re-fetches (quietly, no spinners) when:
///  - a live message about a trip, load or bid arrives;
///  - the live connection comes back (messages sent while it was down are
///    lost, so catch up);
///  - the app returns to the foreground.
class LiveSync with WidgetsBindingObserver {
  final MarketProvider market;
  final NotificationProvider notifications;

  /// To refresh my own rating when someone rates me.
  final AuthProvider? auth;
  StreamSubscription? _eventsSub;
  StreamSubscription? _connectedSub;
  Timer? _debounce;

  LiveSync({required this.market, required this.notifications, this.auth}) {
    _eventsSub = notifications.events.listen((n) {
      final d = n.data;
      if (d['type'] == 'rating' || d['type'] == 'verification') auth?.refreshMe();
      if (d.containsKey('trip_id') || d.containsKey('load_id') || d.containsKey('bid_id')) {
        _sync();
      }
    });
    _connectedSub = notifications.onConnected.listen((_) {
      _sync();
      auth?.refreshMe(); // e.g. a rating that arrived while disconnected
    });
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sync();
      auth?.refreshMe();
    }
  }

  /// Several messages often arrive together (e.g. delivered + proof of
  /// delivery); fold them into one refresh.
  void _sync() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), market.syncSilently);
  }

  void dispose() {
    _debounce?.cancel();
    _eventsSub?.cancel();
    _connectedSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }
}
