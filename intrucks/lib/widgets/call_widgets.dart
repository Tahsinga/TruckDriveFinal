import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'map_truck.dart';

/// Shared look for the call screens (outgoing/active call and incoming call).

const callGreen = Color(0xFF2ECC71);
const callRed = Color(0xFFE5484D);

/// Dark green-to-black backdrop used behind every call screen.
const callBackground = BoxDecoration(
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF1F3A12), AppTheme.darkBg],
  ),
);

class CallRoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;
  final bool active;
  final double size;

  const CallRoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.active = false,
    this.size = 62,
  });

  @override
  Widget build(BuildContext context) {
    final bg = color ?? (active ? Colors.white : Colors.white.withValues(alpha: 0.14));
    final fg = color != null ? Colors.white : (active ? AppTheme.ink : Colors.white);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: bg,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(width: size, height: size, child: AppIcon(icon, color: fg, size: size * 0.45)),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      ],
    );
  }
}

/// Soft rings around the avatar while ringing / connecting.
class CallPulse extends StatefulWidget {
  final bool active;
  final Widget child;
  const CallPulse({super.key, required this.active, required this.child});

  @override
  State<CallPulse> createState() => _CallPulseState();
}

class _CallPulseState extends State<CallPulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
    animationBehavior: AnimationBehavior.preserve,
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 220,
      height: 220,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (widget.active)
            AnimatedBuilder(
              animation: _c,
              builder: (_, _) {
                final t = _c.value;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    for (final offset in const [0.0, 0.5])
                      Builder(builder: (_) {
                        final p = (t + offset) % 1.0;
                        return Container(
                          width: 120 + 100 * p,
                          height: 120 + 100 * p,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: callGreen.withValues(alpha: 0.5 * (1 - p)),
                              width: 2,
                            ),
                          ),
                        );
                      }),
                  ],
                );
              },
            ),
          widget.child,
        ],
      ),
    );
  }
}
