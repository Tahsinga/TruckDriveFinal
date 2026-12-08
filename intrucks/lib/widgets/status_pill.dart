import 'package:flutter/material.dart';

import '../core/theme.dart';

/// Coloured status pill used across loads, bids and trips.
class StatusPill extends StatelessWidget {
  final String status;
  const StatusPill(this.status, {super.key});

  Color get _bg {
    switch (status) {
      case 'open':
        return AppTheme.tealSurface;
      case 'assigned':
      case 'picked_up':
      case 'in_transit':
        return const Color(0xFFFAEEDA);
      case 'delivered':
      case 'completed':
        return const Color(0xFFEAF3DE);
      case 'cancelled':
      case 'rejected':
        return const Color(0xFFFCEBEB);
      default:
        return const Color(0xFFF1EFE8);
    }
  }

  Color get _fg {
    switch (status) {
      case 'open':
        return AppTheme.teal;
      case 'assigned':
      case 'picked_up':
      case 'in_transit':
        return AppTheme.amberDark;
      case 'delivered':
      case 'completed':
        return const Color(0xFF3B6D11);
      case 'cancelled':
      case 'rejected':
        return const Color(0xFFA32D2D);
      default:
        return AppTheme.slate;
    }
  }

  /// Dark mode: bright text on a faint tint of the same colour.
  Color get _darkFg {
    switch (status) {
      case 'open':
        return const Color(0xFF5DD3A8);
      case 'assigned':
      case 'picked_up':
      case 'in_transit':
        return AppTheme.amber;
      case 'delivered':
      case 'completed':
        return const Color(0xFF9BCB6B);
      case 'cancelled':
      case 'rejected':
        return const Color(0xFFF08A8A);
      default:
        return Colors.white70;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final fg = dark ? _darkFg : _fg;
    final bg = dark ? fg.withValues(alpha: 0.16) : _bg;
    final label = status.replaceAll('_', ' ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        label.isEmpty ? label : label[0].toUpperCase() + label.substring(1),
        style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: 12),
      ),
    );
  }
}
