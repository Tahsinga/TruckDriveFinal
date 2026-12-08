import 'package:flutter/material.dart';

const ratingStarColor = Color(0xFFF5B301);

/// "★ 4.5 (12)" -- or "★ New" for someone with no ratings yet.
class RatingBadge extends StatelessWidget {
  final double average;
  final int count;
  final double size;
  final Color textColor;

  const RatingBadge({
    super.key,
    required this.average,
    required this.count,
    this.size = 13,
    this.textColor = Colors.white,
  });

  /// From the API's text average (e.g. "4.50").
  factory RatingBadge.fromText(String? average, int? count,
      {Key? key, double size = 13, Color textColor = Colors.white}) {
    return RatingBadge(
      key: key,
      average: double.tryParse(average ?? '') ?? 0,
      count: count ?? 0,
      size: size,
      textColor: textColor,
    );
  }

  /// Short form for map labels: "★4.5" or "★New".
  static String short(double average, int count) =>
      count > 0 ? '★${average.toStringAsFixed(1)}' : '★New';

  @override
  Widget build(BuildContext context) {
    final rated = count > 0;
    return Semantics(
      label: rated ? 'Rated ${average.toStringAsFixed(1)} from $count ratings' : 'New, no ratings yet',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.star_rounded, size: size + 3, color: rated ? ratingStarColor : Colors.white38),
          const SizedBox(width: 3),
          Text(
            rated ? average.toStringAsFixed(1) : 'New',
            style: TextStyle(color: textColor, fontSize: size, fontWeight: FontWeight.w700),
          ),
          if (rated) ...[
            const SizedBox(width: 3),
            Text('($count)', style: TextStyle(color: textColor.withValues(alpha: 0.6), fontSize: size - 1)),
          ],
        ],
      ),
    );
  }
}
