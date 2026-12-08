import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import '../widgets/initials_avatar.dart';

const _star = Color(0xFFF5B301);

/// Row of 5 stars for an average like 4.3 (whole, half and empty stars).
class StarRow extends StatelessWidget {
  final double value;
  final double size;
  const StarRow({super.key, required this.value, this.size = 18});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 1; i <= 5; i++)
          Icon(
            value >= i
                ? Icons.star_rounded
                : (value >= i - 0.5 ? Icons.star_half_rounded : Icons.star_outline_rounded),
            size: size,
            color: value >= i - 0.5 ? _star : Colors.white30,
          ),
      ],
    );
  }
}

/// My rating: the average, how many of each star, and what people said.
class MyRatingsScreen extends StatefulWidget {
  const MyRatingsScreen({super.key});

  @override
  State<MyRatingsScreen> createState() => _MyRatingsScreenState();
}

class _MyRatingsScreenState extends State<MyRatingsScreen> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await ApiClient.instance.dio.get('/ratings/mine/');
      if (!mounted) return;
      setState(() {
        _data = (res.data as Map).cast<String, dynamic>();
        _error = null;
      });
      // Keep the Me page in step with what's shown here.
      context.read<AuthProvider>().refreshMe();
    } catch (_) {
      if (mounted) setState(() => _error = "Couldn't load your ratings. Pull down to try again.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.darkSurface,
        title: const Text('My rating'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: d == null
            ? ListView(
                children: [
                  const SizedBox(height: 120),
                  Center(
                    child: _error == null
                        ? const CircularProgressIndicator()
                        : Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(_error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.white70)),
                          ),
                  ),
                ],
              )
            : _content(d),
      ),
    );
  }

  Widget _content(Map<String, dynamic> d) {
    final avg = (d['average'] as num?)?.toDouble() ?? 0;
    final count = (d['count'] as num?)?.toInt() ?? 0;
    final stars = (d['stars'] as Map?)?.cast<String, dynamic>() ?? const {};
    final reviews = (d['reviews'] as List? ?? const []).cast<Map>();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        // Summary
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: AppTheme.darkSurfaceHigh,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.darkBorder),
          ),
          child: count == 0
              ? const Column(
                  children: [
                    Icon(Icons.star_outline_rounded, size: 48, color: Colors.white30),
                    SizedBox(height: 8),
                    Text('No ratings yet',
                        style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
                    SizedBox(height: 4),
                    Text('Shippers rate you after each delivery.',
                        style: TextStyle(color: Colors.white60)),
                  ],
                )
              : Row(
                  children: [
                    Column(
                      children: [
                        Text(avg.toStringAsFixed(1),
                            style: const TextStyle(
                                color: Colors.white, fontSize: 44, fontWeight: FontWeight.w800)),
                        StarRow(value: avg),
                        const SizedBox(height: 4),
                        Text(count == 1 ? '1 rating' : '$count ratings',
                            style: const TextStyle(color: Colors.white60, fontSize: 12)),
                      ],
                    ),
                    const SizedBox(width: 20),
                    // How many of each star
                    Expanded(
                      child: Column(
                        children: [
                          for (var s = 5; s >= 1; s--)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 14,
                                    child: Text('$s',
                                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                  ),
                                  const Icon(Icons.star_rounded, size: 12, color: _star),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: count == 0
                                            ? 0
                                            : ((stars['$s'] as num?)?.toDouble() ?? 0) / count,
                                        minHeight: 7,
                                        color: _star,
                                        backgroundColor: Colors.white12,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  SizedBox(
                                    width: 22,
                                    child: Text('${stars['$s'] ?? 0}',
                                        textAlign: TextAlign.end,
                                        style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
        if (reviews.isNotEmpty) ...[
          const SizedBox(height: 20),
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 8),
            child: Text('WHAT PEOPLE SAID',
                style: TextStyle(color: Colors.white54, fontSize: 12, letterSpacing: 1, fontWeight: FontWeight.w700)),
          ),
          for (final r in reviews) _review(r.cast<String, dynamic>()),
        ],
      ],
    );
  }

  Widget _review(Map<String, dynamic> r) {
    final score = (r['score'] as num?)?.toInt() ?? 0;
    final when = DateTime.tryParse('${r['created_at']}');
    final comment = '${r['comment'] ?? ''}'.trim();
    final from = '${r['from'] ?? 'Someone'}';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.darkSurfaceHigh,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.darkBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InitialsAvatar(name: from, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(from, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
                    if ('${r['load'] ?? ''}'.isNotEmpty)
                      Text('${r['load']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  StarRow(value: score.toDouble(), size: 15),
                  if (when != null)
                    Text(DateFormat('d MMM yyyy').format(when.toLocal()),
                        style: const TextStyle(color: Colors.white38, fontSize: 11)),
                ],
              ),
            ],
          ),
          if (comment.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(comment, style: const TextStyle(color: Colors.white70, height: 1.4)),
          ],
        ],
      ),
    );
  }
}
