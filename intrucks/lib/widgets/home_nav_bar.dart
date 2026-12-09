import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/theme.dart';

class HomeNavItem {
  final IconData? icon;
  final IconData? activeIcon;

  /// Draws a custom icon instead of [icon] / [activeIcon].
  final Widget Function(bool active, Color color)? iconBuilder;
  final String label;

  /// Unread count shown on the icon; hidden at 0.
  final int badge;

  const HomeNavItem(this.icon, this.activeIcon, this.label, {this.badge = 0})
    : iconBuilder = null;

  const HomeNavItem.custom(this.iconBuilder, this.label, {this.badge = 0})
    : icon = null,
      activeIcon = null;
}

/// Floating bottom bar. A lime highlight slides to the chosen tab, and the
/// outline shows whether the user is online (green) or not (red).
class HomeNavBar extends StatelessWidget {
  final List<HomeNavItem> items;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool online;
  final String statusLabel;

  const HomeNavBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelect,
    required this.online,
    required this.statusLabel,
  });

  static const _green = Color(0xFF2ECC71);
  static const _red = Color(0xFFE5484D);

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      // Fades the page out behind the bar so its content doesn't clash.
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppTheme.ink.withValues(alpha: 0), AppTheme.ink.withValues(alpha: 0.9)],
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Align(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Semantics(
                container: true,
                label: statusLabel,
                child: TweenAnimationBuilder<Color?>(
                  tween: ColorTween(end: online ? _green : _red),
                  duration: const Duration(milliseconds: 400),
                  builder: (_, color, child) => Container(
                    height: 72,
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: AppTheme.darkSurface,
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(color: color!, width: 1.5),
                      boxShadow: [
                        BoxShadow(color: color.withValues(alpha: 0.28), blurRadius: 14),
                        const BoxShadow(
                          color: Colors.black54,
                          blurRadius: 20,
                          offset: Offset(0, 8),
                        ),
                      ],
                    ),
                    child: child,
                  ),
                  child: Stack(
                    children: [
                      AnimatedAlign(
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment(
                          items.length < 2 ? 0 : 2 * selected / (items.length - 1) - 1,
                          0,
                        ),
                        child: FractionallySizedBox(
                          widthFactor: 1 / items.length,
                          heightFactor: 1,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: AppTheme.lime,
                              borderRadius: BorderRadius.circular(21),
                            ),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (var i = 0; i < items.length; i++)
                            Expanded(child: _tab(items[i], i == selected, () => onSelect(i))),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tab(HomeNavItem item, bool active, VoidCallback onTap) {
    final color = active ? AppTheme.ink : Colors.white70;
    return Semantics(
      button: true,
      selected: active,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(21),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox.expand(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Badge(
                  isLabelVisible: item.badge > 0,
                  offset: const Offset(10, -4),
                  label: Text(
                    item.badge > 99 ? '99+' : '${item.badge}',
                    textScaler: TextScaler.noScaling,
                  ),
                  backgroundColor: _red,
                  textColor: Colors.white,
                  child:
                      item.iconBuilder?.call(active, color) ??
                      Icon(active ? item.activeIcon : item.icon, size: 25, color: color),
                ),
                const SizedBox(height: 3),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      item.label,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: 'Figtree',
                        fontSize: 12.5,
                        color: color,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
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
