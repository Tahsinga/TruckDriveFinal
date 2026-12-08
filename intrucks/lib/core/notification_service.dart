import 'package:flutter/material.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// True for a notification/push flagged important by the server (messages
/// from the TruckRequest admin team). FCM data values arrive as strings.
bool isImportantFlag(Object? v) =>
    v == true || (v is String && (v.toLowerCase() == 'true' || v == '1'));

/// Runs when a notification is tapped while the app was fully terminated --
/// FCM/flutter_local_notifications may dispatch this in a fresh background
/// isolate, so it must stay top-level and not assume any app state exists.
/// [NotificationService.onNotificationTap] is only reliably set once the
/// main isolate has run, so a tap in that cold-start scenario can be missed;
/// this is a known limitation, not handled by persisting/replaying the tap.
@pragma('vm:entry-point')
void _onBackgroundNotificationTap(NotificationResponse response) {
  NotificationService.onNotificationTap?.call(response.payload);
}

class NotificationService {
  static final FlutterLocalNotificationsPlugin _notificationsPlugin =
      FlutterLocalNotificationsPlugin();

  /// Set by app startup code to deep-link when a notification is tapped.
  static void Function(String? payload)? onNotificationTap;

  static Future<void> init() async {
    const AndroidInitializationSettings androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings iosSettings =
        DarwinInitializationSettings(
          requestAlertPermission: true,
          requestBadgePermission: true,
          requestSoundPermission: true,
        );

    const InitializationSettings pluginSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _notificationsPlugin.initialize(
      settings: pluginSettings,
      onDidReceiveNotificationResponse: (response) {
        onNotificationTap?.call(response.payload);
      },
      onDidReceiveBackgroundNotificationResponse: _onBackgroundNotificationTap,
    );
  }

  static Future<void> showNotification({
    int id = 0,
    required String title,
    required String body,
    String? payload,
    bool important = false,
  }) async {
    if (important) {
      // Own channel so it can't be muted along with routine updates, and
      // the user can give it a distinct sound in system settings.
      await _notificationsPlugin.show(
        id: id,
        title: '⚠ $title',
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'important_messages',
            'Important messages',
            channelDescription:
                'Messages from the TruckRequest team that need your attention.',
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.message,
            color: const Color(0xFFFFB020),
            ticker: 'Important message',
            styleInformation: BigTextStyleInformation(body),
            showWhen: true,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentSound: true,
            presentBadge: true,
            interruptionLevel: InterruptionLevel.timeSensitive,
          ),
        ),
        payload: payload,
      );
      return;
    }

    const AndroidNotificationDetails androidPlatformChannelSpecifics =
        AndroidNotificationDetails(
          'high_importance_channel',
          'High Importance Notifications',
          importance: Importance.max,
          priority: Priority.high,
          showWhen: true,
        );

    const NotificationDetails platformChannelSpecifics = NotificationDetails(
      android: androidPlatformChannelSpecifics,
    );

    await _notificationsPlugin.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: platformChannelSpecifics,
      payload: payload,
    );
  }
}
