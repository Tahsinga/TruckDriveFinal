import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/id_number.dart';
import '../../core/theme.dart';
import '../../core/verification_api.dart';
import '../../providers/auth_provider.dart';
import 'face_scan_screen.dart';
import 'verify_details_screen.dart';
import 'verify_photos_screen.dart';
import 'verify_widgets.dart';

/// What everyone sees until an admin approves them: the steps to send their
/// face, documents and details, then a waiting screen. The app's root shows
/// the home screen instead as soon as the account is verified.
class VerifyHubScreen extends StatefulWidget {
  const VerifyHubScreen({super.key});

  @override
  State<VerifyHubScreen> createState() => _VerifyHubScreenState();
}

class _VerifyHubScreenState extends State<VerifyHubScreen>
    with WidgetsBindingObserver {
  final _api = VerificationApi.instance;
  String? _error;
  bool _sending = false;
  bool _toldWhatToPrepare = false;

  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    // While waiting, notice the admin's answer even if the live notification
    // is missed.
    // Faster while the first check runs: its answer takes seconds.
    _poll = Timer.periodic(const Duration(seconds: 5), (t) {
      final r = _api.record.value;
      if (r == null || !r.isPending) return;
      if (r.aiState == 'checking' || t.tick % 6 == 0) _load();
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _load();
  }

  Future<void> _logout() async {
    final auth = context.read<AuthProvider>();
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Log out?'),
        content: const Text('What you have sent so far is saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Log out')),
        ],
      ),
    );
    if (yes == true) await auth.logout();
  }

  Future<void> _load() async {
    if (!mounted) return;
    if (_error != null) setState(() => _error = null);
    try {
      final r = await _api.load();
      if (!r.editable && mounted) context.read<AuthProvider>().refreshMe();
      // Signed in but nothing sent yet: say so, and what to have at hand.
      if (r.status == 'not_submitted' && !_toldWhatToPrepare && mounted) {
        _toldWhatToPrepare = true;
        final isDriver = context.read<AuthProvider>().user?.isDriver ?? false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) showGetReady(context, isDriver: isDriver);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _api.errorOf(e, 'Could not load. Check your connection.'));
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    if (mounted) _load();
  }

  Future<void> _send() async {
    setState(() => _sending = true);
    try {
      await _api.submit();
    } catch (e) {
      if (mounted) showError(context, _api.errorOf(e, 'Could not send. Try again.'));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _fix() async {
    setState(() => _sending = true);
    try {
      await _api.fix();
    } catch (e) {
      if (mounted) showError(context, _api.errorOf(e, 'Could not open your details. Try again.'));
      await _load();
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDriver = context.watch<AuthProvider>().user?.isDriver ?? false;
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Verify my account'),
        actions: [
          IconButton(
            tooltip: 'Log out',
            onPressed: _logout,
            icon: const Icon(Icons.logout_rounded),
          ),
        ],
      ),
      body: ValueListenableBuilder<VerificationRecord?>(
        valueListenable: _api.record,
        builder: (context, r, _) {
          if (r == null) {
            return Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!, textAlign: TextAlign.center),
                          const SizedBox(height: 12),
                          FilledButton(onPressed: _load, child: const Text('Try again')),
                        ],
                      ),
                    ),
            );
          }
          if (!r.editable) {
            return _Waiting(record: r, onCheck: _load, onFix: _sending ? null : _fix);
          }
          final steps = _steps(r, isDriver);
          final done = steps.where((s) => s.done).length;
          return RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 32 + MediaQuery.of(context).padding.bottom),
              children: [
                _StatusCard(record: r, done: done, total: steps.length),
                const SizedBox(height: 18),
                for (var i = 0; i < steps.length; i++)
                  _StepTile(
                    number: i + 1,
                    step: steps[i],
                    onTap: () => _open(steps[i].screen),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.lock_rounded, size: 16, color: AppTheme.lime),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isDriver
                            ? 'Only innTruck staff can see your photos and documents. Google\'s AI may help us check them.'
                            : 'Only innTruck staff can see your photos and documents. When you send them, Google\'s AI checks them first.',
                        style: TextStyle(fontSize: 12.5, color: AppTheme.secondaryText(context)),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                  SizedBox(
                    height: 54,
                    child: FilledButton.icon(
                      onPressed: r.canSubmit && !_sending ? _send : null,
                      icon: _sending
                          ? const SizedBox(
                              width: 18, height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.ink))
                          : const Icon(Icons.send_rounded),
                      label: Text(
                        r.canSubmit
                            ? (r.isRejected ? 'Send again for review' : 'Send for review')
                            : 'Finish all steps to send',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  List<_Step> _steps(VerificationRecord r, bool isDriver) {
    bool filled(List<String> keys) => keys.every((k) => r.detail(k).trim().isNotEmpty);
    final personalKeys = [
      'first_name', 'last_name', 'phone', 'date_of_birth', 'national_id_number',
      'home_address', 'city', 'country',
      if (isDriver) ...['license_number', 'license_class', 'license_expiry'],
      if (!isDriver && r.detail('company_name').isNotEmpty) 'company_reg_number',
    ];
    final kinKeys = ['next_of_kin_name', 'next_of_kin_relationship', 'next_of_kin_phone'];
    final faces = faceKinds.where(r.photos.containsKey).length;
    final docKinds = r.photoKinds.where((k) => k.required && !faceKinds.contains(k.kind)).toList();
    final docsDone = docKinds.where((k) => r.photos.containsKey(k.kind)).length;
    final truckKinds = r.vehiclePhotoKinds.where((k) => k.required).toList();
    final trucksDone = r.trucks.isNotEmpty &&
        r.trucks.every((t) => truckKinds.every((k) => t.photos.containsKey(k.kind)));

    return [
      _Step(
        icon: Icons.badge_rounded,
        title: 'Personal details',
        subtitle: isDriver ? 'Name, date of birth, address and licence' : 'Name, date of birth and address',
        done: filled(personalKeys),
        screen: const VerifyDetailsScreen(section: DetailsSection.personal),
      ),
      _Step(
        icon: Icons.family_restroom_rounded,
        title: 'Next of kin',
        subtitle: 'Someone we can call in an emergency',
        done: filled(kinKeys),
        screen: const VerifyDetailsScreen(section: DetailsSection.nextOfKin),
      ),
      _Step(
        icon: Icons.face_retouching_natural_rounded,
        title: 'Face scan',
        subtitle: faces == 5 ? 'All 5 angles taken' : '$faces of 5 angles taken',
        done: faces == 5,
        screen: const FaceScanScreen(),
      ),
      _Step(
        icon: Icons.credit_card_rounded,
        title: isDriver ? 'ID and driver\'s licence' : 'ID documents',
        subtitle: '$docsDone of ${docKinds.length} photos',
        done: docKinds.isNotEmpty && docsDone == docKinds.length,
        screen: const VerifyPhotosScreen(),
      ),
      if (r.needsVehicle)
        _Step(
          icon: Icons.local_shipping_rounded,
          title: 'Truck photos',
          subtitle: r.trucks.isEmpty
              ? 'Add your truck, then photograph it'
              : 'Every side, the cab and the papers',
          done: trucksDone,
          screen: const VerifyTrucksScreen(),
        ),
    ];
  }
}

class _Step {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool done;
  final Widget screen;
  const _Step({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.done,
    required this.screen,
  });
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.record, required this.done, required this.total});

  final VerificationRecord record;
  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    final r = record;
    late final Color color;
    late final IconData icon;
    late final String title;
    late final String body;
    if (r.isRejected) {
      color = const Color(0xFFF47C74);
      icon = Icons.error_outline_rounded;
      title = 'Please fix a few things';
      body = r.rejectionReason.isEmpty ? 'Check your details and send again.' : r.rejectionReason;
    } else {
      color = AppTheme.lime;
      icon = Icons.shield_rounded;
      title = 'Show us who you are';
      body = 'Before you can post loads or take jobs, we need to know who you are. It takes about 10 minutes.';
    }
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Text(title,
                    style: TextStyle(
                        fontSize: 19, fontWeight: FontWeight.w800, color: AppTheme.primaryText(context))),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(body, style: TextStyle(height: 1.4, color: AppTheme.secondaryText(context))),
          ...[
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: total == 0 ? 0 : done / total,
                minHeight: 8,
                color: AppTheme.lime,
                backgroundColor: AppTheme.border(context),
              ),
            ),
            const SizedBox(height: 6),
            Text('$done of $total steps done',
                style: TextStyle(fontSize: 12.5, color: AppTheme.secondaryText(context))),
          ],
        ],
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({required this.number, required this.step, required this.onTap});

  final int number;
  final _Step step;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppTheme.surface(context),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: step.done ? AppTheme.lime.withValues(alpha: 0.5) : AppTheme.border(context)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: step.done ? AppTheme.lime : AppTheme.softAccent(context),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(step.done ? Icons.check_rounded : step.icon,
                      color: step.done ? AppTheme.ink : AppTheme.lime),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('$number. ${step.title}',
                          style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryText(context))),
                      const SizedBox(height: 2),
                      Text(step.subtitle,
                          style: TextStyle(fontSize: 13, color: AppTheme.secondaryText(context))),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded,
                    color: AppTheme.secondaryText(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Everything is sent: nothing to do but wait for an admin's answer.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.record, required this.onCheck, required this.onFix});

  final VerificationRecord record;
  final Future<void> Function() onCheck;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final email = context.watch<AuthProvider>().user?.email ?? '';
    Widget line(IconData icon, String text, {required bool done, bool now = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(
            children: [
              Icon(icon,
                  color: done ? AppTheme.lime : (now ? AppTheme.amber : AppTheme.secondaryText(context))),
              const SizedBox(width: 14),
              Expanded(
                child: Text(text,
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: now ? FontWeight.w700 : FontWeight.w400,
                        color: done || now
                            ? AppTheme.primaryText(context)
                            : AppTheme.secondaryText(context))),
              ),
            ],
          ),
        );
    return RefreshIndicator(
      onRefresh: onCheck,
      child: ListView(
        padding: EdgeInsets.fromLTRB(24, 36, 24, 32 + MediaQuery.of(context).padding.bottom),
        children: [
          Center(
            child: Container(
              width: 104,
              height: 104,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppTheme.amber.withValues(alpha: 0.14),
              ),
              child: const Icon(Icons.hourglass_top_rounded, color: AppTheme.amber, size: 52),
            ),
          ),
          const SizedBox(height: 22),
          Text('We are checking your details',
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w700, color: AppTheme.primaryText(context))),
          const SizedBox(height: 10),
          Text(
            email.isEmpty
                ? 'Someone on our team is making sure it is really you. The app opens as soon as you are approved.'
                : 'Someone on our team is making sure it is really you. We will email $email, and the app opens as soon as you are approved.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, height: 1.45, color: AppTheme.secondaryText(context)),
          ),
          const SizedBox(height: 26),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.surface(context),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppTheme.border(context)),
            ),
            child: Column(
              children: [
                line(Icons.check_circle_rounded, 'Details and photos sent', done: true),
                line(Icons.hourglass_top_rounded, 'Our team checks them',
                    done: record.isApproved, now: record.isPending),
                line(Icons.lock_open_rounded, 'You start using innTruck', done: false),
              ],
            ),
          ),
          if (record.aiState.isNotEmpty) ...[
            const SizedBox(height: 16),
            _FirstCheck(record: record, onFix: onFix),
          ],
          const SizedBox(height: 24),
          OutlinedButton.icon(
            onPressed: onCheck,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Check now'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          ),
        ],
      ),
    );
  }
}

/// What the automatic first check of a shipper's documents found.
class _FirstCheck extends StatelessWidget {
  const _FirstCheck({required this.record, required this.onFix});

  final VerificationRecord record;
  final VoidCallback? onFix;

  @override
  Widget build(BuildContext context) {
    final checking = record.aiState == 'checking';
    final issues = record.aiState == 'issues';
    final color = issues ? AppTheme.amber : AppTheme.lime;
    final body = TextStyle(fontSize: 14, height: 1.4, color: AppTheme.secondaryText(context));
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (checking)
                const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: AppTheme.lime),
                )
              else
                Icon(issues ? Icons.error_outline_rounded : Icons.verified_rounded, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  checking
                      ? 'Checking your documents now'
                      : issues
                      ? 'Please check a few things'
                      : 'Your documents look good',
                  style: TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryText(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (checking)
            Text('This takes about a minute.', style: body)
          else if (!issues)
            Text("The first check found no problems. Our team will now confirm it's you.", style: body)
          else ...[
            for (final item in record.aiItems)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('•  $item', style: body),
              ),
            const SizedBox(height: 4),
            FilledButton.icon(
              onPressed: onFix,
              icon: const Icon(Icons.edit_rounded),
              label: const Text('Fix and send again'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
            ),
            const SizedBox(height: 10),
            Text(
              "Sure everything is right? You don't need to do anything. Our team will look at it.",
              style: body,
            ),
          ],
        ],
      ),
    );
  }
}

/// Shown when someone who isn't verified yet signs in: why they can't use the
/// app yet, and what to have ready so the steps go quickly.
Future<void> showGetReady(BuildContext context, {required bool isDriver}) {
  final items = <(IconData, String, String)>[
    (Icons.badge_rounded, 'Your national ID card',
        'You will photograph both sides and type the number like $zimIdExample.'),
    (Icons.face_retouching_natural_rounded, 'Good light for a face scan',
        'Five quick photos of your face. Take off hats and dark glasses.'),
    if (isDriver)
      (Icons.credit_card_rounded, 'Your driver\'s licence',
          'Both sides, plus its number, class and expiry date.'),
    if (isDriver)
      (Icons.local_shipping_rounded, 'Your truck',
          'Photos of the front, back, both sides, cab, number plate and registration book.'),
    (Icons.contact_phone_rounded, 'A next of kin',
        'The name and phone number of someone we can call in an emergency.'),
  ];
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppTheme.surface(context),
    builder: (ctx) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.88),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Row(
                children: [
                  Icon(Icons.hourglass_top_rounded, color: AppTheme.amber, size: 28),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text('Your account isn\'t verified yet',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                isDriver
                    ? 'Before you can take jobs, we need to check who you are. Have these ready and it takes about 10 minutes:'
                    : 'Before you can post loads, we need to check who you are. Have these ready and it takes about 10 minutes:',
                style: TextStyle(height: 1.4, color: AppTheme.secondaryText(ctx)),
              ),
              const SizedBox(height: 16),
              for (final (icon, title, body) in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: AppTheme.lime.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(icon, color: AppTheme.lime, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                            const SizedBox(height: 2),
                            Text(body,
                                style: TextStyle(height: 1.35, fontSize: 13.5, color: AppTheme.secondaryText(ctx))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              Text(
                isDriver
                    ? 'When you send everything, our team checks it and you are told as soon as you are approved.'
                    : 'When you send everything, it is checked straight away. If all is clear, you are approved in a minute or two.',
                style: TextStyle(height: 1.4, fontSize: 13, color: AppTheme.secondaryText(ctx)),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('I\'m ready', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
