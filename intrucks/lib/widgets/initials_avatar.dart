import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Circular avatar showing a person's initials on a themed background,
/// used wherever we don't have a real profile photo (calling, messaging).
/// The background color is derived from the name/id so the same person
/// always gets the same color across the app.
class InitialsAvatar extends StatelessWidget {
  final String name;
  final double size;
  final bool online;

  const InitialsAvatar({
    super.key,
    required this.name,
    this.size = 44,
    this.online = false,
  });

  String get _initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      return parts.first.characters.take(2).toString().toUpperCase();
    }
    final first = parts.first.characters.take(1).toString();
    final last = parts.last.characters.take(1).toString();
    return (first + last).toUpperCase();
  }

  Color get _background {
    const palette = [
      AppTheme.teal,
      AppTheme.tealLight,
      AppTheme.amberDark,
      Color(0xFF3D6FB4),
      Color(0xFF8452B0),
      Color(0xFFC0562E),
    ];
    final hash = name.trim().toLowerCase().codeUnits.fold<int>(
      0,
      (acc, c) => acc + c,
    );
    return palette[hash % palette.length];
  }

  @override
  Widget build(BuildContext context) {
    final avatar = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: _background, shape: BoxShape.circle),
      child: Text(
        _initials,
        style: TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: size * 0.38,
        ),
      ),
    );

    if (!online) return avatar;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        avatar,
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: size * 0.28,
            height: size * 0.28,
            decoration: BoxDecoration(
              color: const Color(0xFF2ECC71),
              shape: BoxShape.circle,
              border: Border.all(
                color: AppTheme.background(context),
                width: 2,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
