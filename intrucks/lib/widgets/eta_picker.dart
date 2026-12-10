import 'package:flutter/material.dart';

import '../core/theme.dart';
import 'map_truck.dart';

/// Lets a driver choose when they'll reach the pickup instead of typing
/// hours. Shows quick options (1h, 2h…) and a "Pick a time" clock picker.
/// The form value is whole hours from now (what the bid API expects),
/// rounded up and at least 1.
class EtaPickerField extends FormField<int> {
  EtaPickerField({
    super.key,
    super.onSaved,
    ValueChanged<int?>? onChanged,
    String label = 'When can you reach the pickup?',
  }) : super(
          validator: (v) => v == null ? 'Choose when you can be at the pickup' : null,
          builder: (state) => _EtaPicker(
            state: state,
            label: label,
            onChanged: onChanged,
          ),
        );
}

class _EtaPicker extends StatefulWidget {
  final FormFieldState<int> state;
  final String label;
  final ValueChanged<int?>? onChanged;
  const _EtaPicker({required this.state, required this.label, this.onChanged});

  @override
  State<_EtaPicker> createState() => _EtaPickerState();
}

class _EtaPickerState extends State<_EtaPicker> {
  static const _accent = AppTheme.lime;
  static const _quick = [1, 2, 3, 6, 12, 24];

  /// The exact arrival time the driver picked (null when a quick option or
  /// nothing is chosen).
  DateTime? _arrival;

  void _set(int hours, {DateTime? arrival}) {
    setState(() => _arrival = arrival);
    widget.state.didChange(hours);
    widget.onChanged?.call(hours);
  }

  Future<void> _pickTime() async {
    final now = DateTime.now();
    final initial = TimeOfDay.fromDateTime(
      _arrival ?? now.add(Duration(hours: widget.state.value ?? 2)),
    );
    final t = await showTimePicker(
      context: context,
      initialTime: initial,
      helpText: 'ARRIVAL AT PICKUP',
    );
    if (t == null) return;

    var arrival = DateTime(now.year, now.month, now.day, t.hour, t.minute);
    // A time earlier than now means tomorrow.
    if (!arrival.isAfter(now)) arrival = arrival.add(const Duration(days: 1));
    final minutes = arrival.difference(now).inMinutes;
    final hours = ((minutes + 59) ~/ 60).clamp(1, 48);
    _set(hours, arrival: arrival);
  }

  String _clock(DateTime d) =>
      MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(d));

  String _summary(int hours) {
    final at = _arrival ?? DateTime.now().add(Duration(hours: hours));
    final day = at.day != DateTime.now().day ? ' tomorrow' : '';
    return 'At the pickup by ${_clock(at)}$day · about ${hours == 1 ? '1 hour' : '$hours hours'}';
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.state.value;
    final error = widget.state.errorText;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final h in _quick)
              _option(
                label: h < 24 ? 'In ${h}h' : 'Tomorrow',
                selected: _arrival == null && value == h,
                onTap: () => _set(h),
              ),
            _option(
              label: _arrival != null ? _clock(_arrival!) : 'Pick a time',
              icon: Icons.schedule_rounded,
              selected: _arrival != null,
              onTap: _pickTime,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (value != null)
          Row(
            children: [
              const Icon(Icons.check_circle_rounded, size: 15, color: _accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _summary(value),
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          )
        else if (error != null)
          Text(error, style: TextStyle(color: Colors.red.shade300, fontSize: 12)),
      ],
    );
  }

  Widget _option({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? _accent : AppTheme.darkSurfaceHigh,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? _accent : AppTheme.darkBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AppIcon(icon, size: 16, color: selected ? AppTheme.ink : Colors.white70),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: selected ? AppTheme.ink : Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
