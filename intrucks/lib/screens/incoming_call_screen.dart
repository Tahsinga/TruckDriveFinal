import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/ringer.dart';
import '../providers/call_signal_provider.dart';
import '../widgets/call_widgets.dart';
import '../widgets/centered_scroll.dart';
import '../widgets/initials_avatar.dart';

/// Full-screen incoming call, in the same style as the call screen.
/// Swipe the green button up to answer; tap Decline to refuse.
///
/// Pops with `true` (answer), `false` (decline) or `null` if the caller hung
/// up before it was answered.
class IncomingCallScreen extends StatefulWidget {
  final IncomingCallInvite invite;
  const IncomingCallScreen({super.key, required this.invite});

  @override
  State<IncomingCallScreen> createState() => _IncomingCallScreenState();
}

class _IncomingCallScreenState extends State<IncomingCallScreen> {
  CallSignalProvider? _signals;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    // The ringtone and vibration come from Ringer (started in main.dart).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _signals = context.read<CallSignalProvider>()..addListener(_onSignals);
    });
  }

  @override
  void dispose() {
    _signals?.removeListener(_onSignals);
    super.dispose();
  }

  /// The caller hung up before we answered.
  void _onSignals() {
    if (_signals?.pendingInvite?.key != widget.invite.key) _close(null);
  }

  void _close(bool? answer) {
    if (_done || !mounted) return;
    _done = true;
    Ringer.stop();
    Navigator.of(context).pop(answer);
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.invite.fromUserName;
    return PopScope(
      // Back button declines rather than leaving the call hanging.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close(false);
      },
      child: Scaffold(
        body: Container(
          width: double.infinity,
          decoration: callBackground,
          child: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 24),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.lock_rounded, size: 13, color: Colors.white54),
                    SizedBox(width: 6),
                    Text('Incoming voice call', style: TextStyle(color: Colors.white54, fontSize: 13)),
                  ],
                ),
                Expanded(
                  child: CenteredScroll(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                CallPulse(active: true, child: InitialsAvatar(name: name, size: 120)),
                const SizedBox(height: 26),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    name,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
                const Text('is calling you…', style: TextStyle(color: Colors.white70, fontSize: 16)),
                      ],
                    ),
                  ),
                ),
                // Decline and Answer side by side, on one line.
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      CallRoundButton(
                        icon: Icons.call_end_rounded,
                        label: 'Decline',
                        color: callRed,
                        size: 72,
                        onTap: () => _close(false),
                      ),
                      SwipeToAnswer(onAnswer: () => _close(true)),
                    ],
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

/// A green phone button you drag up to answer. Let go early and it springs
/// back; drag past the line (or flick up) and the call is answered.
class SwipeToAnswer extends StatefulWidget {
  final VoidCallback onAnswer;
  const SwipeToAnswer({super.key, required this.onAnswer});

  @override
  State<SwipeToAnswer> createState() => _SwipeToAnswerState();
}

class _SwipeToAnswerState extends State<SwipeToAnswer> with TickerProviderStateMixin {
  static const double _track = 170; // how far up the button travels
  static const double _button = 72;
  static const double _label = 26; // room for "Swipe up to answer" below

  double _drag = 0; // 0 (rest) .. _track (answered)
  bool _answered = false;

  late final AnimationController _hint = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1300),
    animationBehavior: AnimationBehavior.preserve,
  )..repeat();

  late final AnimationController _spring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  )..addListener(() => setState(() => _drag = _springFrom * (1 - _spring.value)));
  double _springFrom = 0;

  @override
  void dispose() {
    _hint.dispose();
    _spring.dispose();
    super.dispose();
  }

  void _onUpdate(DragUpdateDetails d) {
    if (_answered) return;
    _spring.stop();
    setState(() => _drag = (_drag - d.delta.dy).clamp(0, _track));
  }

  void _onEnd(DragEndDetails d) {
    if (_answered) return;
    final flick = (d.primaryVelocity ?? 0) < -900;
    if (_drag > _track * 0.6 || flick) {
      _answered = true;
      HapticFeedback.mediumImpact();
      setState(() => _drag = _track);
      widget.onAnswer();
    } else {
      _springFrom = _drag;
      _spring.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _drag / _track; // progress 0..1
    return Semantics(
      button: true,
      label: 'Swipe up to answer',
      onTap: () {
        if (!_answered) {
          _answered = true;
          widget.onAnswer();
        }
      },
      child: SizedBox(
        height: _label + _track + _button + 8,
        width: 140,
        child: Stack(
          alignment: Alignment.bottomCenter,
          children: [
            // Track and moving chevrons (fade out as you drag).
            Positioned(
              bottom: _label + _button / 2,
              child: Opacity(
                opacity: (1 - t * 1.4).clamp(0, 1),
                child: AnimatedBuilder(
                  animation: _hint,
                  builder: (_, _) => Column(
                    children: [
                      for (var i = 0; i < 3; i++)
                        Opacity(
                          opacity: (((_hint.value * 3) - (2 - i)) % 3 < 1)
                              ? 0.95
                              : 0.25,
                          child: const Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white, size: 34),
                        ),
                      const SizedBox(height: _button / 2 + 8),
                    ],
                  ),
                ),
              ),
            ),
            // The button itself, following the finger.
            Positioned(
              bottom: _label + _drag,
              child: GestureDetector(
                onVerticalDragUpdate: _onUpdate,
                onVerticalDragEnd: _onEnd,
                child: Container(
                  width: _button,
                  height: _button,
                  decoration: BoxDecoration(
                    color: callGreen,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: callGreen.withValues(alpha: 0.35 + 0.4 * t),
                        blurRadius: 18 + 14 * t,
                        spreadRadius: 2 + 4 * t,
                      ),
                    ],
                  ),
                  child: Transform.rotate(
                    angle: -0.6 * t, // the handset tilts as you lift it
                    child: const Icon(Icons.call_rounded, color: Colors.white, size: 32),
                  ),
                ),
              ),
            ),
            // Label under the button.
            Positioned(
              bottom: 0,
              child: Opacity(
                opacity: (1 - t * 2).clamp(0, 1),
                child: const Text(
                  'Swipe up',
                  style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
