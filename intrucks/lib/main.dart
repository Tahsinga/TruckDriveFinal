import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';

import 'core/theme.dart';
import 'core/notification_service.dart';
import 'core/push_notification_service.dart';
import 'core/live_sync.dart';
import 'providers/auth_provider.dart';
import 'providers/call_signal_provider.dart';
import 'providers/connection_provider.dart';
import 'providers/market_provider.dart';
import 'providers/messaging_provider.dart';
import 'providers/notification_provider.dart';
import 'providers/theme_provider.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/forgot_password_screen.dart';
import 'screens/auth/register_screen.dart';
import 'screens/auth/verify_email_screen.dart';
import 'screens/connection_screen.dart';
import 'screens/home_screen.dart';
import 'screens/incoming_call_screen.dart';
import 'screens/live_voice_call_screen.dart';
import 'screens/splash_screen.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await PushNotificationService.bootstrapFirebase();

  await NotificationService.init();
  NotificationService.onNotificationTap =
      PushNotificationService.handleNotificationTapPayload;
  runApp(const FreightApp());

  // Ask for permissions after the first frame. Awaiting these before runApp
  // left the user staring at a blank native window (and on Android 11+ the
  // "Allow all the time" request opens system settings) until they answered.
  WidgetsBinding.instance.addPostFrameCallback((_) => _requestStartupPermissions());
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
        ChangeNotifierProvider(
          create: (_) => ConnectionProvider()..bootstrap(),
        ),
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => MarketProvider()),
        ChangeNotifierProvider(create: (_) => MessagingProvider()),
        ChangeNotifierProvider(create: (_) => NotificationProvider()),
        ChangeNotifierProvider(create: (_) => CallSignalProvider()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ],
      child: Consumer<ThemeProvider>(
        builder: (context, themeProvider, child) {
          return MaterialApp(
            navigatorKey: navigatorKey,
            debugShowCheckedModeBanner: false,
            title: 'TruckRequest',
            // The app is dark-mode only.
            theme: AppTheme.dark(themeProvider.primaryColor),
            darkTheme: AppTheme.dark(themeProvider.primaryColor),
            themeMode: ThemeMode.dark,
            routes: {
              '/register': (_) => const RegisterScreen(),
              '/verify-email': (_) => const VerifyEmailScreen(),
              '/forgot-password': (_) => const ForgotPasswordScreen(),
            },
            home: const _Root(),
          );
        },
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

  @override
  void dispose() {
    _liveSync?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connection = context.watch<ConnectionProvider>();
    final auth = context.watch<AuthProvider>();
    final callSignals = context.watch<CallSignalProvider>();

    if (connection.status == ConnectionStatus.unknown) {
      return const SplashScreen();
    }

    if (connection.status == ConnectionStatus.disconnected) {
      return const ConnectionScreen();
    }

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
      AuthStatus.authenticated => const HomeScreen(),
      AuthStatus.unauthenticated => const LoginScreen(),
    };
  }

  Future<void> _showIncomingCallDialog(IncomingCallInvite invite) async {
    if (!mounted) return;

    final callSignals = context.read<CallSignalProvider>();

    // Full-screen incoming call (swipe up to answer). It closes itself with
    // `null` if the caller hangs up first.
    final accepted = await Navigator.of(context).push<bool>(
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => IncomingCallScreen(invite: invite),
        transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
      ),
    );

    _showingIncomingDialog = false;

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
          transitionsBuilder: (_, anim, _, child) => FadeTransition(opacity: anim, child: child),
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
