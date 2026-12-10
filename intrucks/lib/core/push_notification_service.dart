import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';

import '../firebase_options.dart';
import '../main.dart' show navigatorKey;
import '../screens/calling_screen.dart';
import '../screens/notifications_screen.dart';
import 'api_client.dart';
import 'notification_service.dart';

/// Handles an FCM message delivered while the app is backgrounded or
/// terminated. Must stay a top-level function annotated `@pragma('vm:entry-point')`
/// -- FCM may run this in a fresh isolate that hasn't executed `main()`.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await NotificationService.init();
  await _showFromRemoteMessage(message, background: true);
}

/// Messages are sent data-only (see notifications/fcm.py) so the OS never
/// auto-displays anything -- we decide here, which also lets the foreground
/// case skip this if the WebSocket already showed the same notification.
///
/// Calls and accepted offers ring like a phone call. In the background the
/// notification itself plays the phone's ringtone; in the foreground the app
/// is already ringing (Ringer), so nothing more is shown.
Future<void> _showFromRemoteMessage(
  RemoteMessage message, {
  bool background = false,
}) async {
  final data = message.data;
  final type = data['type']?.toString();
  if (type == 'call_invite' || type == 'bid_accepted') {
    if (!background) return;
    final isCall = type == 'call_invite';
    await NotificationService.showRinging(
      id: isCall
          ? NotificationService.callNotificationId
          : NotificationService.jobNotificationId,
      title: isCall ? 'Incoming call' : 'You got the job!',
      body: isCall
          ? '${data['caller_name'] ?? 'Someone'} is calling you'
          : 'Can you still do "${data['load_title'] ?? 'the load'}"? Open to answer.',
      payload: jsonEncode(data),
      withSound: true,
    );
    return;
  }
  await NotificationService.showNotification(
    title: (data['title'] as String?) ?? 'innTruck',
    body: (data['body'] as String?) ?? '',
    payload: jsonEncode(data),
    important: isImportantFlag(data['important']),
  );
}

class PushNotificationService {
  PushNotificationService._();

  static final _messaging = FirebaseMessaging.instance;
  static bool _listenersAttached = false;

  /// True once Firebase actually initialized with a real project (see
  /// [bootstrapFirebase]). Stays false with the placeholder
  /// firebase_options.dart / missing google-services.json, in which case
  /// every method below no-ops instead of throwing.
  static bool available = false;

  /// Call once at app startup, before anything else touches Firebase.
  /// Swallows failures so a not-yet-configured Firebase project (placeholder
  /// firebase_options.dart, missing google-services.json) can't break app
  /// boot -- every other feature (WS notifications, calls, etc.) must keep
  /// working regardless.
  static Future<void> bootstrapFirebase() async {
    try {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
      available = true;
    } catch (e) {
      debugPrint('Firebase unavailable, push notifications disabled: $e');
      available = false;
    }
  }

  /// Call once the user is authenticated: requests permission, registers
  /// the device token with the backend, and attaches message listeners.
  static Future<void> init() async {
    if (!available) return;
    try {
      await _messaging.requestPermission();
      _attachListeners();

      final token = await _messaging.getToken();
      if (token != null) {
        await _registerToken(token);
      }
      _messaging.onTokenRefresh.listen(_registerToken);
    } catch (e) {
      debugPrint('Push notification init failed: $e');
    }
  }

  static void _attachListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;

    FirebaseMessaging.onMessage.listen(_showFromRemoteMessage);
    FirebaseMessaging.onMessageOpenedApp.listen(_handleTap);

    _messaging.getInitialMessage().then((message) {
      if (message != null) _handleTap(message);
    });
  }

  static Future<void> _handleTap(RemoteMessage message) async {
    _navigateForType(message.data['type']?.toString());
  }

  /// Shared with local-notification taps (see notification_service.dart),
  /// where the payload is the JSON string encoded in [_showFromRemoteMessage].
  static void handleNotificationTapPayload(String? payload) {
    if (payload == null) return;
    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      _navigateForType(data['type']?.toString());
    } catch (_) {
      // Not a payload we recognize -- nothing to deep-link to.
    }
  }

  static void _navigateForType(String? type) {
    final nav = navigatorKey.currentState;
    if (nav == null) return;

    if (type == 'call_invite') {
      nav.push(MaterialPageRoute(builder: (_) => const CallingScreen()));
      return;
    }
    // Every other type (bid_accepted, trip_*, load_posted, system, ...)
    // already has tap-through logic in NotificationsScreen -- reuse it
    // instead of re-deriving per-type navigation here.
    nav.push(MaterialPageRoute(builder: (_) => const NotificationsScreen()));
  }

  static Future<void> _registerToken(String token) async {
    try {
      await ApiClient.instance.dio.post(
        '/notifications/register-device/',
        data: {'token': token, 'platform': 'android'},
      );
    } catch (_) {
      // Best-effort -- retried on next app start or token refresh.
    }
  }

  /// Call on logout, while the auth token is still valid.
  static Future<void> unregisterToken() async {
    if (!available) return;
    try {
      final token = await _messaging.getToken();
      if (token == null) return;
      await ApiClient.instance.dio.post(
        '/notifications/unregister-device/',
        data: {'token': token},
      );
    } catch (_) {
      // Best-effort -- stale tokens self-clean server-side on next send.
    }
  }
}
