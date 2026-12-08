import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:truckrequest/providers/auth_provider.dart';
import 'package:truckrequest/screens/auth/login_screen.dart';
import 'package:truckrequest/screens/auth/register_screen.dart';
import 'package:truckrequest/screens/auth/welcome_screen.dart';

/// The opening pages without the rest of the app (no server or plugins).
Widget openingPages() => ChangeNotifierProvider(
  create: (_) => AuthProvider(),
  child: MaterialApp(
    theme: ThemeData.dark(),
    routes: {
      '/login': (_) => const LoginScreen(),
      '/register': (_) => const RegisterScreen(),
    },
    home: const WelcomeScreen(),
  ),
);

void main() {
  for (final size in const [Size(320, 560), Size(412, 915), Size(800, 360)]) {
    testWidgets('welcome, sign up and login fit and link up at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(openingPages());
      expect(find.text('Sign up'), findsOneWidget);

      await tester.tap(find.text('Sign up'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account.'), findsOneWidget);

      await tester.ensureVisible(find.text('Log in'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Log in'));
      await tester.pumpAndSettle();
      expect(find.text('Welcome back.'), findsOneWidget);

      // Back from login lands on the welcome page, not on sign up.
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Create your account.'), findsNothing);
      expect(find.byType(WelcomeScreen), findsOneWidget);
    });
  }
}
