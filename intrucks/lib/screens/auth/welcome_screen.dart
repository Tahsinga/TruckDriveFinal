import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'auth_ui.dart';

/// First page for anyone who is not logged in.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  /// Photo, question, answer, explanation.
  static const _slides = [
    (
      'load',
      'Got a load?\n',
      'Find a truck.',
      'Post your load and compare offers from drivers.',
    ),
    (
      'truck',
      'Got a truck?\n',
      'Find a load.',
      'See loads near you and send your offer.',
    ),
    (
      'track',
      'On the road?\n',
      'Track it live.',
      'Follow the trip on the map until it is delivered.',
    ),
  ];

  final _pages = PageController();
  Timer? _timer;
  int _page = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final slide in _slides) {
      precacheImage(AssetImage('assets/welcome/${slide.$1}.jpg'), context);
    }
    _restartTimer();
  }

  /// Moves on every few seconds, and starts counting again after a swipe.
  void _restartTimer() {
    _timer?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) return;
    _timer = Timer(const Duration(seconds: 5), () {
      if (!mounted || !_pages.hasClients) return;
      // Hold still while login or sign up is open on top.
      if (ModalRoute.of(context)?.isCurrent == false) {
        _restartTimer();
        return;
      }
      _pages.animateToPage(
        (_page + 1) % _slides.length,
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Theme(
        data: Brand.theme(context),
        child: Scaffold(
          backgroundColor: Brand.ink,
          body: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: PageView.builder(
                      controller: _pages,
                      itemCount: _slides.length,
                      onPageChanged: (i) {
                        setState(() => _page = i);
                        _restartTimer();
                      },
                      itemBuilder: (_, i) => _slide(i),
                    ),
                  ),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              for (var i = 0; i < _slides.length; i++)
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 300),
                                  width: i == _page ? 30 : 10,
                                  height: 5,
                                  margin: const EdgeInsets.only(right: 6),
                                  decoration: BoxDecoration(
                                    color: i == _page
                                        ? Brand.lime
                                        : Colors.white38,
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 22),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () =>
                                      Navigator.pushNamed(context, '/register'),
                                  child: const Text('Sign up'),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () =>
                                      Navigator.pushNamed(context, '/login'),
                                  child: const Text('Log in'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const Positioned(
                top: 0,
                left: 24,
                child: SafeArea(
                  child: Padding(
                    padding: EdgeInsets.only(top: 14),
                    child: BrandLogo(size: 50),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slide(int i) {
    final (photo, question, answer, text) = _slides[i];
    return Stack(
      children: [
        Positioned.fill(bottom: 70, child: FadedPhoto(photo)),
        Positioned.fill(
          // Clear of the logo; shrinks on short screens or very large text.
          top: MediaQuery.paddingOf(context).top + 74,
          left: 24,
          right: 24,
          child: LayoutBuilder(
            builder: (_, box) => FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.bottomLeft,
              child: SizedBox(
                width: box.maxWidth,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: question,
                        children: [
                          TextSpan(
                            text: answer,
                            style: const TextStyle(color: Brand.lime),
                          ),
                        ],
                      ),
                      style: Brand.headline.copyWith(
                        fontSize: 44,
                        letterSpacing: -1.2,
                        height: 1,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      text,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
