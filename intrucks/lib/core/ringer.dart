import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_ringtone_player/flutter_ringtone_player.dart';

import 'notification_service.dart';

/// Rings with the phone's own ringtone (the one chosen in the phone's
/// sound settings), looping, for incoming calls and new jobs. It follows the
/// phone's ring volume and silent mode, and vibrates as well.
///
/// While ringing, the app may show over the lock screen and wake the
/// screen; that stops again with [stop]. If the app is in the background, a
/// full-screen notification brings it up.
///
/// One ring at a time. Rings stop by themselves after [maxRing] so a phone
/// left alone doesn't ring forever.
class Ringer {
  Ringer._();

  static const maxRing = Duration(minutes: 2);
  static const _lock = MethodChannel('inntruck/ringing');
  static final _player = FlutterRingtonePlayer();
  static Timer? _autoStop;
  static Timer? _buzz;
  static int? _notificationId;
  static bool _ringing = false;

  static bool get isRinging => _ringing;

  /// [notificationId], [title] and [body]: the full-screen notification
  /// shown if the app isn't on screen.
  static Future<void> start({
    required int notificationId,
    required String title,
    required String body,
    Duration? limit,
  }) async {
    _autoStop?.cancel();
    _autoStop = Timer(limit ?? maxRing, stop);
    if (_ringing) return;
    _ringing = true;
    _notificationId = notificationId;

    _setOverLockScreen(true);
    final onScreen =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    if (!onScreen) {
      await NotificationService.showRinging(
        id: notificationId,
        title: title,
        body: body,
      );
    }
    _buzz = Timer.periodic(
      const Duration(milliseconds: 1500),
      (_) => HapticFeedback.heavyImpact(),
    );
    try {
      await _player.playRingtone(looping: true, asAlarm: false);
    } catch (e) {
      debugPrint('Ringtone failed: $e');
    }
  }

  static Future<void> stop() async {
    _autoStop?.cancel();
    _autoStop = null;
    _buzz?.cancel();
    _buzz = null;
    if (!_ringing) return;
    _ringing = false;
    final id = _notificationId;
    _notificationId = null;
    _setOverLockScreen(false);
    if (id != null) await NotificationService.cancel(id);
    try {
      await _player.stop();
    } catch (_) {}
  }

  static void _setOverLockScreen(bool on) {
    if (defaultTargetPlatform != TargetPlatform.android || kIsWeb) return;
    _lock.invokeMethod('overLockScreen', {'on': on}).catchError((_) {});
  }
}
