import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'core/ringer.dart';
import 'core/theme.dart';
import 'core/notification_service.dart';
import 'core/push_notification_service.dart';
import 'core/live_sync.dart';
import 'providers/auth_provider.dart';
import 'providers/call_signal_provider.dart';
import 'providers/market_provider.dart';
import 'providers/messaging_provider.dart';
import 'providers/notification_provider.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/forgot_password_screen.dart';
import 'screens/auth/register_screen.dart';
import 'screens/auth/verify_email_screen.dart';
import 'screens/auth/welcome_screen.dart';
import 'screens/home_screen.dart';
import 'screens/verify/verify_hub_screen.dart';
import 'screens/incoming_call_screen.dart';
import 'screens/driver/job_confirm_screen.dart';
import 'screens/trips/trip_track_screen.dart';
import 'models/models.dart';
import 'screens/live_voice_call_screen.dart';
import 'screens/splash_screen.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Neither may hold up the first frame: if one hangs (it can when Android
  // restarts the app in the background), the user only sees a black window.
  await PushNotificationService.bootstrapFirebase().timeout(
    const Duration(seconds: 5),
    onTimeout: () {},
  );
  await NotificationService.init().timeout(
    const Duration(seconds: 5),
    onTimeout: () {},
  );
  NotificationService.onNotificationTap =
      PushNotificationService.handleNotificationTapPayload;
  runApp(const FreightApp());

  // Ask for permissions after the first frame. Awaiting these before runApp
  // left the user staring at a blank native window (and on Android 11+ the
  // "Allow all the time" request opens system settings) until they answered.
  WidgetsBinding.instance.addPostFrameCallback(
    (_) => _requestStartupPermissions(),
  );
}

Future<void> _requestStartupPermissions() async {
  await Permission.location.request();
  // Location is only used while the app is open, so no "Allow all the
  // time" request. Messages and alerts still arrive in the background
  // through push notifications.
  await Permission.notification.request();
}

class FreightApp extends StatelessWidget {
  const FreightApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => MarketProvider()),
        ChangeNotifierProvider(create: (_) => MessagingProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(create: (_) => CallSignalProvider()),
      ],
      child: MaterialApp(
        navigatorKey: navigatorKey,
        debugShowCheckedModeBanner: false,
        title: 'innTruck',
        // The app is dark-mode only.
        theme: AppTheme.dark(AppTheme.lime),
        themeMode: ThemeMode.dark,
        // Text follows the phone's size setting up to 1.3x, which every screen
        // is tested to fit (test/overflow_test.dart).
        builder: (context, child) => MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: child!,
        ),
        routes: {
          '/login': (_) => const LoginScreen(),
          '/register': (_) => const RegisterScreen(),
          '/verify-email': (_) => const VerifyEmailScreen(),
          '/forgot-password': (_) => const ForgotPasswordScreen(),
        },
        home: const _Root(),
      ),
    );
  }
}

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  bool _authBootstrapStarted = false;
  int? _notificationsConnectedForUserId;
  int? _callSignalsConnectedForUserId;
  String? _handledInviteKey;
  bool _showingIncomingDialog = false;

  /// Refreshes trips/loads on live events, reconnects and app resume.
  LiveSync? _liveSync;

  /// Watched for jobs that need the driver's answer.
  MarketProvider? _market;
  bool _showingJob = false;
  int? _jobShownForTripId;

  @override
  void dispose() {
    _liveSync?.dispose();
    _market?.removeListener(_checkJob);
    super.dispose();
  }

  /// A shipper accepted this driver's offer: ring and ask "Can you still
  /// come?" until they answer.
  void _checkJob() {
    final market = _market;
    if (market == null || _showingJob || _showingIncomingDialog) return;
    final auth = context.read<AuthProvider>();
    if (auth.status != AuthStatus.authenticated ||
        !(auth.user?.isDriver ?? false)) {
      return;
    }
    final trip = market.tripAwaitingAnswer;
    if (trip == null || trip.id == _jobShownForTripId) return;
    _showingJob = true;
    _jobShownForTripId = trip.id;
    WidgetsBinding.instance.addPostFrameCallback((_) => _showJob(trip));
  }

  Future<void> _showJob(Trip trip) async {
    final nav = navigatorKey.currentState;
    if (!mounted || nav == null) {
      _showingJob = false;
      return;
    }
    unawaited(
      Ringer.start(
        notificationId: NotificationService.jobNotificationId,
        title: 'You got the job!',
        body: 'Can you still do "${trip.load?.title ?? 'the load'}"? Tap to answer.',
        // Rings longer than a call; the screen stays until answered.
        limit: const Duration(minutes: 5),
      ),
    );
    final coming = await nav.push<bool>(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => JobConfirmScreen(trip: trip),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
    await Ringer.stop();
    _showingJob = false;
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(nav.context);
    if (coming == true) {
      messenger?.showSnackBar(
        const SnackBar(content: Text("Great! The shipper knows you're coming.")),
      );
      final current = _market?.trips.where((t) => t.id == trip.id);
      unawaited(
        nav.push(
          MaterialPageRoute(
            builder: (_) => TripTrackScreen(
              trip: (current != null && current.isNotEmpty) ? current.first : trip,
            ),
          ),
        ),
      );
    } else if (coming == false) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Okay. The shipper was told and can choose another driver.'),
        ),
      );
    }
    // Another job may have come in meanwhile.
    _checkJob();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final callSignals = context.watch<CallSignalProvider>();

    if (auth.status == AuthStatus.unknown) {
      if (!_authBootstrapStarted) {
        _authBootstrapStarted = true;
        context.read<AuthProvider>().bootstrap();
      }
      return const SplashScreen();
    }

    if (auth.status == AuthStatus.authenticated && auth.user != null) {
      final userId = auth.user!.id;
      if (_notificationsConnectedForUserId != userId) {
        _notificationsConnectedForUserId = userId;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          context.read<NotificationProvider>().connect(userId);
          _market ??= context.read<MarketProvider>()..addListener(_checkJob);
          _checkJob();
          _liveSync ??= LiveSync(
            market: context.read<MarketProvider>(),
            notifications: context.read<NotificationProvider>(),
            auth: context.read<AuthProvider>(),
          );
          PushNotificationService.init();
        });
      }
      if (_callSignalsConnectedForUserId != userId) {
        _callSignalsConnectedForUserId = userId;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          context.read<CallSignalProvider>().connect(userId);
        });
      }
    } else if (_notificationsConnectedForUserId != null) {
      _notificationsConnectedForUserId = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        context.read<NotificationProvider>().disconnect();
      });
      if (_callSignalsConnectedForUserId != null) {
        _callSignalsConnectedForUserId = null;
        _handledInviteKey = null;
        _showingIncomingDialog = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          context.read<CallSignalProvider>().disconnect();
        });
      }
    }

    final incomingInvite = callSignals.pendingInvite;
    final inviteKey = incomingInvite?.key;
    if (incomingInvite != null &&
        inviteKey != null &&
        inviteKey != _handledInviteKey &&
        !_showingIncomingDialog &&
        auth.status == AuthStatus.authenticated) {
      _showingIncomingDialog = true;
      _handledInviteKey = inviteKey;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showIncomingCallDialog(incomingInvite);
      });
    }

    return switch (auth.status) {
      AuthStatus.unknown => const SplashScreen(),
      // Nobody gets into the app until an admin has checked who they are.
      AuthStatus.authenticated =>
        (auth.user?.isVerified ?? false) || auth.user?.role == 'admin'
            ? const HomeScreen()
            : const VerifyHubScreen(),
      AuthStatus.unauthenticated => const WelcomeScreen(),
    };
  }

  Future<void> _showIncomingCallDialog(IncomingCallInvite invite) async {
    if (!mounted) return;

    final callSignals = context.read<CallSignalProvider>();

    // Ring with the phone's own ringtone until answered, declined or the
    // caller hangs up. If the app is in the background, a full-screen
    // notification brings it up.
    unawaited(
      Ringer.start(
        notificationId: NotificationService.callNotificationId,
        title: 'Incoming call',
        body: '${invite.fromUserName} is calling you',
      ),
    );

    // Full-screen incoming call (swipe up to answer). It closes itself with
    // `null` if the caller hangs up first.
    final accepted = await Navigator.of(context).push<bool>(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => IncomingCallScreen(invite: invite),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );

    await Ringer.stop();
    _showingIncomingDialog = false;
    _checkJob(); // a job that came in during the call

    if (!mounted) return;
    // Closed because the caller hung up: nothing to answer or decline.
    if (accepted == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Missed call from ${invite.fromUserName}')),
      );
      return;
    }
    if (accepted == true) {
      callSignals.clearPendingInvite(invite.key);
      await Navigator.of(context).push(
        // Fade straight from the incoming screen into the call.
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 200),
          transitionsBuilder: (_, anim, _, child) =>
              FadeTransition(opacity: anim, child: child),
          pageBuilder: (_, _, _) => LiveVoiceCallScreen(
            targetUserId: invite.fromUserId,
            targetLabel: invite.fromUserName,
            isCaller: false,
            existingCallId: invite.callId,
          ),
        ),
      );
      return;
    }

    await callSignals.rejectInvite(invite);
  }
}
