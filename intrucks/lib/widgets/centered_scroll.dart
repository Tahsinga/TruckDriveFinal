import 'package:flutter/material.dart';

/// Centres [child] in the space it's given, and scrolls when the phone is too
/// small (or the text too big) to show it all. Must get a bounded height, e.g.
/// inside an [Expanded].
class CenteredScroll extends StatelessWidget {
  const CenteredScroll({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      clipBehavior: Clip.none, // rings around a photo may pulse past the edge
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
        child: Center(child: child),
      ),
    ),
  );
}
