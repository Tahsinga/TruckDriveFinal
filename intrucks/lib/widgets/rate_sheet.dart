import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../providers/market_provider.dart';
import 'initials_avatar.dart';

const _star = Color(0xFFF5B301);
const _green = AppTheme.lime;

/// "How was the trip?" -- tap 1 to 5 stars, pick a few quick words, add an
/// optional note, send. Returns the stars given, or null if skipped.
Future<int?> showRateSheet(
  BuildContext context, {
  required int tripId,
  required String personName,
  String role = 'driver',
  String? heading,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    // Must be answered or skipped with "Not now" -- not dismissed by a stray tap.
    isDismissible: false,
    enableDrag: false,
    builder: (_) => _RateSheet(tripId: tripId, personName: personName, role: role, heading: heading),
  );
}

class _RateSheet extends StatefulWidget {
  final int tripId;
  final String personName;
  final String role;
  final String? heading;
  const _RateSheet({required this.tripId, required this.personName, required this.role, this.heading});

  @override
  State<_RateSheet> createState() => _RateSheetState();
}

class _RateSheetState extends State<_RateSheet> {
  int _score = 0;
  final Set<String> _tags = {};
  final _note = TextEditingController();
  bool _sending = false;
  String? _error;

  static const _words = ['', 'Poor', 'Not great', 'Okay', 'Good', 'Excellent'];
  static const _goodTags = ['On time', 'Careful with the cargo', 'Friendly', 'Kept me updated'];
  static const _badTags = ['Late', 'Cargo damaged', 'Rude', 'Hard to reach'];

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_score == 0) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final comment = [
      if (_tags.isNotEmpty) _tags.join(', '),
      if (_note.text.trim().isNotEmpty) _note.text.trim(),
    ].join('. ');
    final error = await context.read<MarketProvider>().rateTrip(
          widget.tripId,
          _score,
          comment: comment.length > 240 ? comment.substring(0, 240) : comment,
        );
    if (!mounted) return;
    if (error == null) {
      HapticFeedback.mediumImpact();
      Navigator.pop(context, _score);
    } else {
      setState(() {
        _sending = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tags = _score == 0 ? const <String>[] : (_score >= 4 ? _goodTags : _badTags);
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.darkSurface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 16),
              if (widget.heading != null) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.check_circle_rounded, color: _green, size: 18),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.heading!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: _green, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
              ],
              InitialsAvatar(name: widget.personName, size: 64),
              const SizedBox(height: 12),
              Text(
                'How was your ${widget.role}?',
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
              const SizedBox(height: 2),
              Text(
                widget.personName,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 18),
              // Stars
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 1; i <= 5; i++)
                    Semantics(
                      button: true,
                      label: '$i star${i == 1 ? '' : 's'}',
                      child: GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          setState(() {
                            _score = i;
                            _tags.clear();
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: AnimatedScale(
                            duration: const Duration(milliseconds: 150),
                            scale: i <= _score ? 1.12 : 1,
                            child: Icon(
                              i <= _score ? Icons.star_rounded : Icons.star_outline_rounded,
                              size: 46,
                              color: i <= _score ? _star : Colors.white38,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 22,
                child: Text(
                  _score == 0 ? 'Tap the stars' : _words[_score],
                  style: TextStyle(
                    color: _score == 0 ? Colors.white54 : _star,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (tags.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in tags)
                      FilterChip(
                        label: Text(t),
                        selected: _tags.contains(t),
                        onSelected: (on) => setState(() => on ? _tags.add(t) : _tags.remove(t)),
                        showCheckmark: false,
                        backgroundColor: AppTheme.darkSurfaceHigh,
                        selectedColor: _green.withValues(alpha: 0.22),
                        side: BorderSide(color: _tags.contains(t) ? _green : AppTheme.darkBorder),
                        labelStyle: TextStyle(
                          color: _tags.contains(t) ? _green : Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ],
              if (_score > 0) ...[
                const SizedBox(height: 14),
                TextField(
                  controller: _note,
                  maxLength: 160,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Anything to add? (optional)',
                    hintStyle: const TextStyle(color: Colors.white54),
                    filled: true,
                    fillColor: AppTheme.darkSurfaceHigh,
                    counterStyle: const TextStyle(color: Colors.white38),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.amber)),
              ],
              const SizedBox(height: 14),
              ElevatedButton(
                onPressed: _score == 0 || _sending ? null : _send,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.lime,
                  foregroundColor: AppTheme.ink,
                  disabledBackgroundColor: AppTheme.darkSurfaceHigh,
                  minimumSize: const Size.fromHeight(52),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  textStyle: const TextStyle(fontFamily: 'Figtree', fontSize: 16, fontWeight: FontWeight.w700),
                ),
                child: _sending
                    ? const SizedBox(
                        width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Send rating'),
              ),
              TextButton(
                onPressed: _sending ? null : () => Navigator.pop(context),
                child: const Text('Not now', style: TextStyle(color: Colors.white60)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
