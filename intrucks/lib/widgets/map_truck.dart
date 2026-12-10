import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'cargo_icon.dart';

/// A truck seen from above (cab and trailer, nose up) for the map, like the
/// little cars on ride-hailing maps. [turns] rotates it (0..1 = 0..360°).
class MapTruck extends StatelessWidget {
  /// Length of the truck; it is about 0.43 of that wide.
  final double length;
  final Color cab;
  final double turns;

  const MapTruck({
    super.key,
    this.length = 46,
    this.cab = AppTheme.lime,
    this.turns = 0,
  });

  /// A steady, natural-looking angle for a truck with no live heading, so
  /// the same truck always faces the same way.
  static double turnsFor(int id) => ((id * 137.508) % 360) / 360;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: turns * 2 * math.pi,
      child: CustomPaint(
        size: Size(length * 24 / 56, length),
        painter: _TruckPainter(cab),
      ),
    );
  }
}

class _TruckPainter extends CustomPainter {
  final Color cab;
  const _TruckPainter(this.cab);

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24 x 56 grid.
    final k = size.height / 56;
    canvas.scale(k);
    RRect rr(double l, double t, double r, double b, double rad) =>
        RRect.fromLTRBR(l, t, r, b, Radius.circular(rad));

    // Soft shadow under the whole truck.
    final shadow = Paint()
      ..color = Colors.black.withValues(alpha: 0.5)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2);
    canvas.drawRRect(rr(2.6, 2.4, 22.6, 56, 3.5), shadow);

    // Trailer: white box with a rounded roof and ribs.
    final trailer = rr(2, 17, 22, 55, 2.4);
    canvas.drawRRect(
      trailer,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFFC3C9D2), Color(0xFFFFFFFF), Color(0xFFD0D5DC)],
          stops: [0, 0.45, 1],
        ).createShader(trailer.outerRect),
    );
    final rib = Paint()
      ..color = Colors.black.withValues(alpha: 0.07)
      ..strokeWidth = 0.6;
    for (var y = 21.0; y < 54; y += 4.2) {
      canvas.drawLine(Offset(3, y), Offset(21, y), rib);
    }
    canvas.drawRRect(
      trailer,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = Colors.black.withValues(alpha: 0.25),
    );

    // Coupling between cab and trailer.
    canvas.drawRect(
      const Rect.fromLTRB(8.5, 13.5, 15.5, 17.5),
      Paint()..color = const Color(0xFF22262C),
    );

    // Mirrors.
    final mirror = Paint()..color = const Color(0xFF22262C);
    canvas.drawRRect(rr(0.4, 4.2, 3.4, 6.2, 0.8), mirror);
    canvas.drawRRect(rr(20.6, 4.2, 23.6, 6.2, 0.8), mirror);

    // Cab in the accent colour, lit from the left.
    final cabBox = RRect.fromLTRBAndCorners(
      3,
      0.8,
      21,
      15,
      topLeft: const Radius.circular(4.5),
      topRight: const Radius.circular(4.5),
      bottomLeft: const Radius.circular(1.6),
      bottomRight: const Radius.circular(1.6),
    );
    final hsl = HSLColor.fromColor(cab);
    canvas.drawRRect(
      cabBox,
      Paint()
        ..shader = LinearGradient(
          colors: [
            hsl.withLightness((hsl.lightness + 0.12).clamp(0, 1)).toColor(),
            cab,
            hsl.withLightness((hsl.lightness - 0.14).clamp(0, 1)).toColor(),
          ],
          stops: const [0, 0.5, 1],
        ).createShader(cabBox.outerRect),
    );
    canvas.drawRRect(
      cabBox,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..color = Colors.black.withValues(alpha: 0.3),
    );

    // Windscreen with a glint.
    final glass = RRect.fromLTRBAndCorners(
      5,
      3.4,
      19,
      7.6,
      topLeft: const Radius.circular(2.5),
      topRight: const Radius.circular(2.5),
      bottomLeft: const Radius.circular(1),
      bottomRight: const Radius.circular(1),
    );
    canvas.drawRRect(
      glass,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF5B6B80), Color(0xFF151A21)],
        ).createShader(glass.outerRect),
    );

    // Roof fairing.
    canvas.drawRRect(
      rr(6.5, 9, 17.5, 13.6, 1.6),
      Paint()..color = Colors.white.withValues(alpha: 0.22),
    );

    // Headlights.
    final light = Paint()..color = const Color(0xFFFFF4C2);
    canvas.drawCircle(const Offset(5.6, 1.9), 0.9, light);
    canvas.drawCircle(const Offset(18.4, 1.9), 0.9, light);
  }

  @override
  bool shouldRepaint(_TruckPainter old) => old.cab != cab;
}

/// The truck as a small icon, tilted 45° (nose up-right) so it fills an
/// icon's square. [color] paints the cab; the trailer stays white.
class TruckIcon extends StatelessWidget {
  final double size;
  final Color color;
  const TruckIcon({super.key, this.size = 24, this.color = AppTheme.lime});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: Center(
        child: OverflowBox(
          maxWidth: size * 1.6,
          maxHeight: size * 1.6,
          child: MapTruck(length: size * 1.32, cab: color, turns: 0.125),
        ),
      ),
    );
  }
}

/// Use instead of [Icon]: the flat truck icons become [TruckIcon] and the
/// flat box icons the 3D parcel [CargoIcon].
class AppIcon extends StatelessWidget {
  final IconData icon;
  final double? size;
  final Color? color;
  const AppIcon(this.icon, {super.key, this.size, this.color});

  /// The flat box icons, drawn as the 3D parcel ([CargoIcon]).
  static bool isCargo(IconData i) =>
      i == Icons.inventory_2 ||
      i == Icons.inventory_2_rounded ||
      i == Icons.inventory_2_outlined ||
      i == Icons.inventory_2_sharp ||
      i == Icons.inventory ||
      i == Icons.inventory_rounded ||
      i == Icons.inventory_outlined;

  static bool isTruck(IconData i) =>
      i == Icons.local_shipping ||
      i == Icons.local_shipping_rounded ||
      i == Icons.local_shipping_outlined ||
      i == Icons.local_shipping_sharp;

  @override
  Widget build(BuildContext context) {
    final s = size ?? IconTheme.of(context).size ?? 24;
    if (isCargo(icon)) {
      var c = color ?? IconTheme.of(context).color ?? AppTheme.amber;
      // Grey, white or black icon colours: the parcel stays amber.
      if (HSLColor.fromColor(c).saturation < 0.25) {
        c = AppTheme.amber.withValues(alpha: c.a);
      }
      final parcel = CargoIcon(size: s, color: c.withValues(alpha: 1));
      return c.a < 1 ? Opacity(opacity: c.a, child: parcel) : parcel;
    }
    if (!isTruck(icon)) return Icon(icon, size: size, color: color);
    var c = color ?? IconTheme.of(context).color ?? AppTheme.lime;
    // Grey or white icon colours would make a dull cab: use lime then.
    final hsl = HSLColor.fromColor(c);
    if (hsl.saturation < 0.25 && hsl.lightness >= 0.25) c = AppTheme.lime;
    final truck = TruckIcon(size: s, color: c.withValues(alpha: 1));
    // Faint icon colours (watermarks, disabled) fade the whole truck.
    return c.a < 1 ? Opacity(opacity: c.a, child: truck) : truck;
  }
}

/// Turns its child to [degrees] (from north) smoothly, always the short way
/// round (350° → 10° turns 20°, not back through 340°).
class SmoothTurn extends StatefulWidget {
  final double? degrees;
  final Duration duration;
  final Widget child;
  const SmoothTurn({
    super.key,
    required this.degrees,
    required this.child,
    this.duration = const Duration(milliseconds: 600),
  });

  @override
  State<SmoothTurn> createState() => _SmoothTurnState();
}

class _SmoothTurnState extends State<SmoothTurn> {
  /// Unwrapped turns (may go past 1 or below 0) so each step is short.
  double _turns = 0;

  @override
  void initState() {
    super.initState();
    _turns = (widget.degrees ?? 0) / 360;
  }

  @override
  void didUpdateWidget(SmoothTurn old) {
    super.didUpdateWidget(old);
    final d = widget.degrees;
    if (d == null) return;
    final target = d / 360;
    var delta = (target - _turns) % 1;
    if (delta > 0.5) delta -= 1;
    if (delta < -0.5) delta += 1;
    _turns += delta;
  }

  @override
  Widget build(BuildContext context) => AnimatedRotation(
    turns: _turns,
    duration: widget.duration,
    curve: Curves.easeOutCubic,
    child: widget.child,
  );
}
