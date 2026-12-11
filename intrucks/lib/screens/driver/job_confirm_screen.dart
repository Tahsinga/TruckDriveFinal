import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../core/ringer.dart';
import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../widgets/call_widgets.dart';
import '../../widgets/centered_scroll.dart';
import '../../widgets/map_truck.dart';
import '../../widgets/offer_sheet.dart' show formatMoney;

/// Shown (and ringing) when a shipper accepts the driver's offer: "You got
/// the job! Can you still come?" Yes tells the shipper the driver is on the
/// way; No hands the load back to the shipper to choose someone else.
///
/// Pops with true (coming), false (can't come) or null (the trip went away,
/// e.g. the shipper cancelled).
class JobConfirmScreen extends StatefulWidget {
  final Trip trip;
  const JobConfirmScreen({super.key, required this.trip});

  @override
  State<JobConfirmScreen> createState() => _JobConfirmScreenState();
}

class _JobConfirmScreenState extends State<JobConfirmScreen> {
  bool _busy = false;
  bool _silenced = false;
  MarketProvider? _market;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _market = context.read<MarketProvider>()..addListener(_onMarket);
    });
  }

  @override
  void dispose() {
    _market?.removeListener(_onMarket);
    Ringer.stop();
    super.dispose();
  }

  /// The shipper cancelled (or the trip changed) while it was ringing.
  void _onMarket() {
    final still = _market!.trips.any(
      (t) => t.id == widget.trip.id && t.status == 'assigned',
    );
    if (!still && mounted && !_busy) {
      Ringer.stop();
      Navigator.of(context).pop();
    }
  }

  void _silence() {
    HapticFeedback.selectionClick();
    Ringer.stop();
    setState(() => _silenced = true);
  }

  Future<void> _yes() async {
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    final err = await context.read<MarketProvider>().confirmTrip(
      widget.trip.id,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      _snack(err);
      return;
    }
    Ringer.stop();
    Navigator.of(context).pop(true);
  }

  Future<void> _no() async {
    HapticFeedback.selectionClick();
    final sure = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                "Can't make it?",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'The shipper will be told straight away and can choose '
                'another driver. This job will be gone for you.',
                style: TextStyle(color: Colors.white70, fontSize: 14.5),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(
                  backgroundColor: callRed,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  "Yes, I can't come",
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Go back'),
              ),
            ],
          ),
        ),
      ),
    );
    if (sure != true || !mounted) return;
    setState(() => _busy = true);
    final err = await context.read<MarketProvider>().declineTrip(
      widget.trip.id,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      _snack(err);
      return;
    }
    Ringer.stop();
    Navigator.of(context).pop(false);
  }

  void _snack(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), backgroundColor: Colors.redAccent),
  );

  @override
  Widget build(BuildContext context) {
    final load = widget.trip.load;
    final price = formatMoney(widget.trip.bid?.price ?? load?.budget);
    final shipper = load?.shipper;
    final who = shipper == null
        ? null
        : (shipper.companyName?.trim().isNotEmpty == true
              ? shipper.companyName!
              : shipper.username);
    final pickup = DateTime.tryParse(load?.pickupDate ?? '');

    return PopScope(
      // An answer is needed: back doesn't dismiss it.
      canPop: false,
      child: Scaffold(
        body: Container(
          width: double.infinity,
          decoration: callBackground,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: _silenced ? null : _silence,
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                        disabledForegroundColor: Colors.white38,
                      ),
                      icon: Icon(
                        _silenced
                            ? Icons.notifications_off_rounded
                            : Icons.volume_off_rounded,
                        size: 18,
                      ),
                      label: Text(_silenced ? 'Silenced' : 'Silence'),
                    ),
                  ),
                  Expanded(
                    child: CenteredScroll(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                  CallPulse(
                    active: !_silenced,
                    child: Container(
                      width: 116,
                      height: 116,
                      decoration: BoxDecoration(
                        color: AppTheme.lime.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppTheme.lime.withValues(alpha: 0.5),
                          width: 2,
                        ),
                      ),
                      child: const Center(child: TruckIcon(size: 62)),
                    ),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'You got the job!',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    who == null
                        ? 'The shipper accepted your offer.'
                        : '$who accepted your offer.',
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 15),
                  ),
                  const SizedBox(height: 22),
                  // What and where.
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                load?.title ?? 'Your load',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            if (price != null)
                              Text(
                                price,
                                style: const TextStyle(
                                  color: AppTheme.lime,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                          ],
                        ),
                        if (load != null) ...[
                          const SizedBox(height: 10),
                          _line(
                            Icons.radio_button_checked,
                            AppTheme.lime,
                            load.origin,
                          ),
                          const SizedBox(height: 6),
                          _line(
                            Icons.location_on_rounded,
                            AppTheme.amber,
                            load.destination,
                          ),
                        ],
                        if (pickup != null) ...[
                          const SizedBox(height: 6),
                          _line(
                            Icons.event_rounded,
                            Colors.white60,
                            'Pickup ${DateFormat('EEE d MMM').format(pickup)}',
                          ),
                        ],
                      ],
                    ),
                  ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Can you still come?',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _busy ? null : _no,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: callRed, width: 1.5),
                            minimumSize: const Size.fromHeight(58),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: const Text(
                            "No, I can't",
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: FilledButton(
                          onPressed: _busy ? null : _yes,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.lime,
                            foregroundColor: AppTheme.ink,
                            minimumSize: const Size.fromHeight(58),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.4,
                                    color: AppTheme.ink,
                                  ),
                                )
                              : const Text(
                                  "Yes, I'm coming",
                                  style: TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _line(IconData icon, Color color, String text) => Row(
    children: [
      AppIcon(icon, size: 15, color: color),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text.isEmpty ? '—' : text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 14),
        ),
      ),
    ],
  );
}
