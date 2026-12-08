import 'package:flutter/material.dart';

import 'auth/auth_ui.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Brand.ink,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/welcome/mark.png',
              width: 150,
              height: 150,
              excludeFromSemantics: true,
            ),
            const SizedBox(height: 18),
            const BrandName(size: 44),
            const SizedBox(height: 12),
            const Text(
              'Loads and trucks, matched',
              style: TextStyle(
                fontFamily: 'Figtree',
                color: Brand.soft,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 34),
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                color: Brand.lime,
                strokeWidth: 3,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
