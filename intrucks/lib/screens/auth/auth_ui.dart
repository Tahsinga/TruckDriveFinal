import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

/// Shared look of the opening pages (splash, welcome, login, sign up, email
/// code, password reset): black, lime and white, big headlines over photos.
class Brand {
  static const String name = 'innTruck';
  static const Color lime = AppTheme.lime;
  static const Color ink = AppTheme.ink;
  static const Color field = Color(0xFF191D17);
  static const Color line = Color(0xFF3B4237);
  static const Color soft = Color(0xFFC3CABD);

  /// Big titles: Figtree, the app's one font.
  static const TextStyle headline = TextStyle(
    fontFamily: 'Figtree',
    fontWeight: FontWeight.w800,
    fontSize: 34,
    height: 1.1,
    letterSpacing: -0.8,
    color: Colors.white,
  );

  /// The "innTruck" wordmark keeps its own heavy logo font.
  static const TextStyle wordmark = TextStyle(
    fontFamily: 'Archivo',
    fontWeight: FontWeight.w800,
    color: Colors.white,
  );

  static ThemeData theme(BuildContext context) {
    final base = Theme.of(context);
    OutlineInputBorder border(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: color, width: width),
        );
    const label = TextStyle(
      fontFamily: 'Figtree',
      fontSize: 16,
      fontWeight: FontWeight.w700,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    return base.copyWith(
      scaffoldBackgroundColor: ink,
      textTheme: base.textTheme.apply(fontFamily: 'Figtree'),
      colorScheme: base.colorScheme.copyWith(primary: lime, onPrimary: ink),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: lime,
        selectionHandleColor: lime,
        selectionColor: lime.withValues(alpha: 0.3),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: field,
        labelStyle: const TextStyle(color: soft),
        floatingLabelStyle: const TextStyle(color: Colors.white),
        prefixIconColor: soft,
        suffixIconColor: soft,
        errorStyle: const TextStyle(color: Colors.orangeAccent),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 17,
        ),
        border: border(line),
        enabledBorder: border(line),
        focusedBorder: border(lime, 1.8),
        errorBorder: border(Colors.orangeAccent),
        focusedErrorBorder: border(Colors.orangeAccent, 1.8),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: lime,
          foregroundColor: ink,
          disabledBackgroundColor: lime.withValues(alpha: 0.6),
          minimumSize: const Size.fromHeight(56),
          elevation: 0,
          shape: shape,
          textStyle: label,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(56),
          side: const BorderSide(color: Colors.white70, width: 1.6),
          shape: shape,
          textStyle: label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: lime,
          textStyle: label.copyWith(fontSize: 15),
        ),
      ),
    );
  }
}

/// The shield-and-truck mark with the name beside it.
class BrandLogo extends StatelessWidget {
  const BrandLogo({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/welcome/mark.png',
          width: size,
          height: size,
          excludeFromSemantics: true,
        ),
        SizedBox(width: size * 0.2),
        BrandName(size: size * 0.6),
      ],
    );
  }
}

class BrandName extends StatelessWidget {
  const BrandName({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      const TextSpan(
        text: 'inn',
        children: [
          TextSpan(
            text: 'Truck',
            style: TextStyle(color: Brand.lime),
          ),
        ],
      ),
      semanticsLabel: Brand.name,
      textScaler: TextScaler.noScaling,
      style: Brand.wordmark.copyWith(
        fontSize: size,
        height: 1,
        letterSpacing: -size * 0.035,
      ),
    );
  }
}

/// Photo that fades into the black page below it.
class FadedPhoto extends StatelessWidget {
  const FadedPhoto(this.name, {super.key});

  final String name;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/welcome/$name.jpg',
          fit: BoxFit.cover,
          excludeFromSemantics: true,
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xD90B0D0A),
                Color(0x1A0B0D0A),
                Color(0x330B0D0A),
                Brand.ink,
              ],
              stops: [0, 0.3, 0.6, 1],
            ),
          ),
        ),
      ],
    );
  }
}

/// Page with a photo header, a headline and a form below it.
class AuthPage extends StatelessWidget {
  const AuthPage({
    super.key,
    required this.photo,
    required this.title,
    required this.subtitle,
    required this.children,
    this.photoHeight = 290,
  });

  final String photo;
  final String title;
  final String subtitle;
  final double photoHeight;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: Brand.theme(context),
        child: Scaffold(
          backgroundColor: Brand.ink,
          body: SingleChildScrollView(
            child: Stack(
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: photoHeight + safe.top,
                  child: FadedPhoto(photo),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    24,
                    safe.top + 10,
                    24,
                    24 + safe.bottom,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 480),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Back',
                                onPressed: () => Navigator.maybePop(context),
                                style: IconButton.styleFrom(
                                  backgroundColor: Brand.ink.withValues(
                                    alpha: 0.6,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.arrow_back_rounded,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: BrandLogo(size: 40),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: photoHeight - 105),
                          Text(title, style: Brand.headline),
                          const SizedBox(height: 8),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              color: Brand.soft,
                              fontSize: 16,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 26),
                          ...children,
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Main lime button; shows a spinner while [loading].
class BrandButton extends StatelessWidget {
  const BrandButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.loading = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: loading ? null : onPressed,
      child: loading
          ? const SizedBox(
              height: 22,
              width: 22,
              child: CircularProgressIndicator(
                color: Brand.ink,
                strokeWidth: 2.4,
              ),
            )
          : Text(label),
    );
  }
}

/// Opens login directly above the welcome page, dropping anything between.
void goToLogin(BuildContext context) => Navigator.pushNamedAndRemoveUntil(
  context,
  '/login',
  (route) => route.isFirst,
);
