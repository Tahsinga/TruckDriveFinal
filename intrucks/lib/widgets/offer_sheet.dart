import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../models/models.dart';
import '../providers/market_provider.dart';
import 'eta_picker.dart';
import 'map_truck.dart';

/// "$4,000" / "$850.50", or null for no or zero price.
String? formatMoney(String? raw) {
  final v = double.tryParse(raw ?? '');
  if (v == null || v <= 0) return null;
  final whole = v == v.roundToDouble();
  final s = whole ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  final parts = s.split('.');
  final digits = parts[0].replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return '\$$digits${parts.length > 1 ? '.${parts[1]}' : ''}';
}

/// The driver's offer on a load: one price (starting at the shipper's
/// budget), when they can reach the pickup, and one send button. Returns
/// true when the offer was sent; the load then leaves the live-request popup
/// on the map and stays in Requests, marked "Offer sent".
Future<bool> showOfferSheet(BuildContext context, Load load) async {
  final sent = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _OfferSheet(load: load),
  );
  if (sent == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Offer sent. You can follow it in Requests.'),
        backgroundColor: AppTheme.leaf,
      ),
    );
  }
  return sent == true;
}

class _OfferSheet extends StatefulWidget {
  final Load load;
  const _OfferSheet({required this.load});

  @override
  State<_OfferSheet> createState() => _OfferSheetState();
}

class _OfferSheetState extends State<_OfferSheet> {
  final _form = GlobalKey<FormState>();
  late final _price = TextEditingController(text: _budgetText);
  final _note = TextEditingController();
  int? _eta;
  int? _vehicleId;
  bool _sending = false;
  bool _showNote = false;

  double? get _budget {
    final v = double.tryParse(widget.load.budget ?? '');
    return v != null && v > 0 ? v : null;
  }

  String get _budgetText {
    final b = _budget;
    if (b == null) return '';
    return b == b.roundToDouble() ? b.toStringAsFixed(0) : b.toString();
  }

  double? get _priceValue => double.tryParse(_price.text.trim());

  bool get _isBudget {
    final b = _budget, p = _priceValue;
    return b != null && p != null && (p - b).abs() < 0.005;
  }

  void _setPrice(double v) {
    HapticFeedback.selectionClick();
    final t = v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
    setState(() => _price.text = t);
  }

  @override
  void dispose() {
    _price.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _sending = true);
    final market = context.read<MarketProvider>();
    final vehicles = market.vehicles;
    final ok = await market.placeBid(
      loadId: widget.load.id,
      price: _price.text.trim(),
      etaHours: _eta!,
      note: _note.text.trim(),
      vehicleId: _vehicleId ?? (vehicles.length == 1 ? vehicles.first.id : null),
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      Navigator.pop(context, true);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(market.error ?? 'Could not send your offer.'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final load = widget.load;
    final vehicles = context.watch<MarketProvider>().vehicles;
    final budget = _budget;
    final p = _priceValue;
    final money = formatMoney(_price.text.trim());

    String? diffText;
    if (budget != null && p != null && !_isBudget) {
      final d = (p - budget) / budget * 100;
      diffText = '${d.abs().round()}% ${d > 0 ? 'above' : 'below'} the budget';
    }

    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.darkSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // Title + route
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Your offer',
                            style: TextStyle(
                              fontFamily: 'Figtree',
                              color: Colors.white,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${load.originCity}  →  ${load.destinationCity}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontFamily: 'Figtree',
                              color: Colors.white60,
                              fontSize: 13.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(context, false),
                      icon: const Icon(Icons.close_rounded, color: Colors.white60),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                // Price
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  decoration: BoxDecoration(
                    color: AppTheme.darkSurfaceHigh,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppTheme.darkBorder),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        budget != null
                            ? "Shipper's budget ${formatMoney(load.budget)}"
                            : 'The shipper set no price: name yours',
                        style: const TextStyle(
                          fontFamily: 'Figtree',
                          color: Colors.white60,
                          fontSize: 12.5,
                        ),
                      ),
                      TextFormField(
                        controller: _price,
                        onChanged: (_) => setState(() {}),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                        style: const TextStyle(
                          fontFamily: 'Figtree',
                          color: Colors.white,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                        ),
                        decoration: const InputDecoration(
                          prefixText: '\$ ',
                          prefixStyle: TextStyle(
                            fontFamily: 'Figtree',
                            color: AppTheme.lime,
                            fontSize: 34,
                            fontWeight: FontWeight.w800,
                          ),
                          hintText: '0',
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(vertical: 6),
                        ),
                        validator: (v) {
                          final n = double.tryParse((v ?? '').trim());
                          return (n == null || n <= 0) ? 'Enter your price' : null;
                        },
                      ),
                      if (budget != null) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _QuickPrice(
                              label: 'Budget',
                              selected: _isBudget,
                              onTap: () => _setPrice(budget),
                            ),
                            for (final pct in const [5, 10, 20])
                              _QuickPrice(
                                label: '+$pct%',
                                selected:
                                    p != null &&
                                    (p - (budget * (100 + pct) / 100).roundToDouble())
                                            .abs() <
                                        0.005,
                                onTap: () => _setPrice(
                                  (budget * (100 + pct) / 100).roundToDouble(),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _isBudget
                              ? 'You accept the shipper\'s price.'
                              : (diffText ?? ''),
                          style: TextStyle(
                            fontFamily: 'Figtree',
                            color: _isBudget ? AppTheme.lime : AppTheme.amber,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                if (vehicles.length > 1) ...[
                  DropdownButtonFormField<int>(
                    initialValue: _vehicleId,
                    dropdownColor: AppTheme.darkSurfaceHigh,
                    decoration: const InputDecoration(
                      labelText: 'Truck for this load',
                      prefixIcon: AppIcon(Icons.local_shipping_rounded, size: 20),
                    ),
                    items: [
                      for (final v in vehicles)
                        DropdownMenuItem(
                          value: v.id,
                          child: Text(
                            '${v.make} ${v.model} · ${v.plateNumber}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (v) => setState(() => _vehicleId = v),
                    validator: (v) => v == null ? 'Choose a truck' : null,
                  ),
                  const SizedBox(height: 16),
                ],

                EtaPickerField(onChanged: (h) => _eta = h),
                const SizedBox(height: 8),

                // Optional note, tucked away until wanted.
                if (_showNote)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: TextFormField(
                      controller: _note,
                      maxLines: 2,
                      autofocus: true,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Note to the shipper',
                        hintText: 'Experience, availability…',
                      ),
                    ),
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(() => _showNote = true),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white70,
                        padding: EdgeInsets.zero,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Add a note'),
                    ),
                  ),
                const SizedBox(height: 14),

                ElevatedButton(
                  onPressed: _sending ? null : _send,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.lime,
                    foregroundColor: AppTheme.ink,
                    disabledBackgroundColor: AppTheme.lime.withValues(alpha: 0.5),
                    minimumSize: const Size.fromHeight(56),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                    textStyle: const TextStyle(
                      fontFamily: 'Figtree',
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  child: _sending
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.4,
                            color: AppTheme.ink,
                          ),
                        )
                      : Text(
                          money == null
                              ? 'Send offer'
                              : (_isBudget
                                    ? 'Accept for $money'
                                    : 'Send offer · $money'),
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

class _QuickPrice extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _QuickPrice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppTheme.lime : Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'Figtree',
              color: selected ? AppTheme.ink : Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}
