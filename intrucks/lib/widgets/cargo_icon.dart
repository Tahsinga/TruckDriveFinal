import 'package:flutter/material.dart';

import '../core/theme.dart';

/// A modern load icon: a 3D parcel (top, left and right faces lit
/// differently) with a band of tape over the top and down the front.
/// [color] tints the parcel.
class CargoIcon extends StatelessWidget {
  final double size;
  final Color color;
  const CargoIcon({super.key, this.size = 24, this.color = AppTheme.amber});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _CargoPainter(color),
  );
}

class _CargoPainter extends CustomPainter {
  final Color color;
  const _CargoPainter(this.color);

  Color _shade(double dl) {
    final h = HSLColor.fromColor(color);
    return h.withLightness((h.lightness + dl).clamp(0.0, 1.0)).toColor();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    const t = Offset(12, 2.6), r = Offset(21.2, 7.2);
    const b = Offset(12, 11.8), l = Offset(2.8, 7.2);
    const down = Offset(0, 9.8);

    Path quad(Offset a, Offset c, Offset d, Offset e) => Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(c.dx, c.dy)
      ..lineTo(d.dx, d.dy)
      ..lineTo(e.dx, e.dy)
      ..close();

    final top = quad(t, r, b, l);
    final left = quad(l, b, b + down, l + down);
    final right = quad(b, r, r + down, b + down);

    // Soft shadow under the parcel.
    canvas.drawPath(
      quad(
        l + down,
        b + down,
        r + down,
        b + down - const Offset(0, 1.2),
      ).shift(const Offset(0, 0.8)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.25)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
    );

    canvas.drawPath(left, Paint()..color = _shade(-0.06));
    canvas.drawPath(right, Paint()..color = _shade(-0.2));
    canvas.drawPath(top, Paint()..color = _shade(0.12));

    // Tape: across the top and down the right face.
    Offset onTop(double u, double v) => t + (l - t) * u + (r - t) * v;
    Offset onRight(double u, double w) => r + (b - r) * u + down * w;
    const u0 = 0.40, u1 = 0.60;
    final tape = Paint()..color = Colors.white.withValues(alpha: 0.85);
    canvas.drawPath(
      quad(onTop(u0, 0), onTop(u1, 0), onTop(u1, 1), onTop(u0, 1)),
      tape,
    );
    canvas.drawPath(
      quad(onRight(u0, 0), onRight(u1, 0), onRight(u1, 1), onRight(u0, 1)),
      Paint()..color = Colors.white.withValues(alpha: 0.7),
    );

    // Crisp edges.
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.7
      ..strokeJoin = StrokeJoin.round
      ..color = _shade(-0.34).withValues(alpha: 0.6);
    final outline = Path()
      ..moveTo(t.dx, t.dy)
      ..lineTo(r.dx, r.dy)
      ..lineTo(r.dx, r.dy + down.dy)
      ..lineTo(b.dx, b.dy + down.dy)
      ..lineTo(l.dx, l.dy + down.dy)
      ..lineTo(l.dx, l.dy)
      ..close()
      ..moveTo(l.dx, l.dy)
      ..lineTo(b.dx, b.dy)
      ..lineTo(r.dx, r.dy)
      ..moveTo(b.dx, b.dy)
      ..lineTo(b.dx, b.dy + down.dy);
    canvas.drawPath(outline, edge);
  }

  @override
  bool shouldRepaint(_CargoPainter old) => old.color != color;
}
