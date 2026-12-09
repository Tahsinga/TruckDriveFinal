import 'package:flutter/material.dart';

/// Three cargo boxes stacked on a pallet. Outlined, or solid when [filled].
class LoadsIcon extends StatelessWidget {
  final double size;
  final Color? color;
  final bool filled;

  const LoadsIcon({super.key, this.size = 24, this.color, this.filled = false});

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? Colors.white;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _LoadsPainter(c, filled)),
      ),
    );
  }
}

class _LoadsPainter extends CustomPainter {
  final Color color;
  final bool filled;

  _LoadsPainter(this.color, this.filled);

  @override
  void paint(Canvas canvas, Size size) {
    // Drawn on a 24 x 24 grid.
    final u = size.width / 24;
    canvas.scale(u);
    // A layer so the tape can be cut out of the solid boxes.
    canvas.saveLayer(const Rect.fromLTWH(0, 0, 24, 24), Paint());
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final solid = Paint()..color = color;

    // Boxes: two on the bottom row, one on top in the middle.
    const boxes = [
      Rect.fromLTWH(2.6, 11.4, 8.6, 7),
      Rect.fromLTWH(12.8, 11.4, 8.6, 7),
      Rect.fromLTWH(7.7, 2.8, 8.6, 7),
    ];
    for (final b in boxes) {
      final r = RRect.fromRectAndRadius(b.deflate(filled ? 0 : 0.75), const Radius.circular(1.2));
      if (filled) {
        canvas.drawRRect(r, solid);
        // Tape across the lid, cut out of the solid box.
        canvas.drawRect(
          Rect.fromLTWH(b.center.dx - 1, b.top, 2, 2.6),
          Paint()
            ..color = color
            ..blendMode = BlendMode.clear,
        );
      } else {
        canvas.drawRRect(r, line);
        canvas.drawLine(
          Offset(b.center.dx, b.top + 0.75),
          Offset(b.center.dx, b.top + 2.8),
          line,
        );
      }
    }

    // Pallet: a board with three feet.
    canvas.drawLine(const Offset(2, 19.9), const Offset(22, 19.9), line..strokeWidth = 1.7);
    for (final x in [3.4, 12.0, 20.6]) {
      canvas.drawLine(Offset(x, 20.2), Offset(x, 21.8), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LoadsPainter old) =>
      old.color != color || old.filled != filled;
}
