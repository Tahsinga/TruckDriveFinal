import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/verification_api.dart';
import '../core/work_mode.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../providers/auth_provider.dart';
import '../providers/market_provider.dart';
import '../widgets/home_nav_bar.dart';
import '../widgets/loads_icon.dart';
import '../widgets/rate_sheet.dart';
import 'calling_screen.dart';
import 'driver/browse_loads_screen.dart';
import '../providers/notification_provider.dart';
import 'map_screen.dart';
import 'messaging_screen.dart';
import 'my_ratings_screen.dart';
import 'shipper/my_loads_screen.dart';
import 'shipper/post_load_screen.dart';
import 'trips/trips_screen.dart';
import 'settings_screen.dart';
import 'verify/verify_hub_screen.dart';
import 'profile_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import '../widgets/map_truck.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  MarketProvider? _market;
  bool _ratingOpen = false;

  NotificationProvider? _notifs;
  bool _announcementOpen = false;
  final Set<int> _shownAnnouncements = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Count new chat messages for the Messages badge.
      _refreshUnread();
      // Announcements from innTruck pop up over the app: live ones as
      // they arrive, and any unread one sent while the app was closed.
      _notifs = context.read<NotificationProvider>()
        ..addListener(_maybeShowAnnouncement);
      _notifs!.fetchNotifications().then((_) => _maybeShowAnnouncement());
      // Shippers: pop up "rate your driver" as soon as a load is delivered.
      _market = context.read<MarketProvider>()..addListener(_maybeAskForRating);
      if (context.read<AuthProvider>().user?.isShipper ?? false) {
        _market!.refreshTripsSilently().then((_) => _maybeAskForRating());
      }
      ApiClient.verificationRequired.addListener(_askToVerify);
      _remindToVerify();
    });
  }

  bool _verifyAsked = false;

  /// Once per session, right after sign-in: unverified accounts are asked to
  /// finish verification (or told what to fix after a send-back).
  Future<void> _remindToVerify() async {
    final user = context.read<AuthProvider>().user;
    if (user == null || user.isVerified || user.role == 'admin') return;
    VerificationRecord r;
    try {
      r = await VerificationApi.instance.load();
    } catch (_) {
      return;
    }
    if (!mounted || r.isPending) return;
    if (r.isApproved) {
      context.read<AuthProvider>().refreshMe();
      return;
    }
    _showVerifySheet(
      title: r.isRejected ? 'Please fix your verification' : 'Verify your account',
      body: r.isRejected && r.rejectionReason.isNotEmpty
          ? r.rejectionReason
          : (user.isDriver
              ? 'To keep everyone safe, drivers are checked before they can take jobs. Add your details, a face scan, your ID, licence and truck photos.'
              : 'To keep everyone safe, shippers are checked before they can post loads. Add your details, a face scan and your ID.'),
    );
  }

  /// The server refused something because the account isn't verified yet.
  void _askToVerify() {
    if (!mounted) return;
    final r = VerificationApi.instance.record.value;
    _showVerifySheet(
      title: r?.isPending == true ? 'Your account is being checked' : 'Verify your account first',
      body: r?.isPending == true
          ? 'We are reviewing your details. You can do this as soon as you are approved. We will send you a notification.'
          : 'You need to be verified before you can do this. It takes about 10 minutes.',
      pending: r?.isPending == true,
    );
  }

  Future<void> _showVerifySheet({required String title, required String body, bool pending = false}) async {
    if (_verifyAsked) return;
    _verifyAsked = true;
    final go = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppTheme.surface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(pending ? Icons.hourglass_top_rounded : Icons.verified_user_rounded,
                  color: pending ? AppTheme.amber : AppTheme.lime, size: 52),
              const SizedBox(height: 12),
              Text(title,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800, color: AppTheme.primaryText(ctx))),
              const SizedBox(height: 8),
              Text(body,
                  textAlign: TextAlign.center,
                  style: TextStyle(height: 1.4, color: AppTheme.secondaryText(ctx))),
              const SizedBox(height: 20),
              if (!pending)
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                  child: const Text('Verify now', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(pending ? 'OK' : 'Later'),
              ),
            ],
          ),
        ),
      ),
    );
    _verifyAsked = false;
    if (go == true && mounted) {
      await Navigator.push(context, MaterialPageRoute(builder: (_) => const VerifyHubScreen()));
      if (mounted) context.read<AuthProvider>().refreshMe();
    }
  }

  @override
  void dispose() {
    _market?.removeListener(_maybeAskForRating);
    _notifs?.removeListener(_maybeShowAnnouncement);
    ApiClient.verificationRequired.removeListener(_askToVerify);
    super.dispose();
  }

  /// Shows the newest unread announcement (last 7 days) once; closing it
  /// marks it read, then the next one, if any, follows.
  Future<void> _maybeShowAnnouncement() async {
    final notifs = _notifs;
    if (notifs == null || _announcementOpen || !mounted) return;
    final since = DateTime.now().subtract(const Duration(days: 7));
    AppNotification? due;
    for (final n in notifs.notifications) {
      if (n.data['kind'] == 'announcement' &&
          !n.isRead &&
          n.createdAt.isAfter(since) &&
          !_shownAnnouncements.contains(n.id)) {
        due = n;
        break;
      }
    }
    if (due == null) return;
    _announcementOpen = true;
    _shownAnnouncements.add(due.id);
    final openChat = await showDialog<bool>(
      context: context,
      builder: (ctx) => _AnnouncementDialog(title: due!.title, message: due.message),
    );
    if (due.id > 0) notifs.markAsRead(due.id);
    _announcementOpen = false;
    if (!mounted) return;
    if (openChat == true) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => const Basic(preferredRoomName: 'TruckRequest Support'),
        ),
      );
      _refreshUnread();
    }
    _maybeShowAnnouncement();
  }

  /// When one of the shipper's trips has just been delivered and isn't rated
  /// yet, show the rating popup -- once per trip, ever (the trip page keeps a
  /// "Rate your driver" button for later). Trip updates arrive live, so this
  /// shows wherever the shipper is in the app. Old deliveries (more than a
  /// day ago) never pop up.
  Future<void> _maybeAskForRating() async {
    final market = _market;
    final isShipper = context.read<AuthProvider>().user?.isShipper ?? false;
    if (market == null || !isShipper || _ratingOpen || !mounted) return;

    final recent = DateTime.now().subtract(const Duration(days: 1));
    Trip? due;
    for (final t in market.trips) {
      final delivered = t.status == 'delivered' || t.status == 'completed';
      final justNow = t.deliveredAt != null && t.deliveredAt!.isAfter(recent);
      if (delivered && justNow && t.myRating == null && !market.wasAskedToRate(t.id)) {
        due = t;
        break;
      }
    }
    if (due == null) return;

    _ratingOpen = true;
    if (!await market.claimRatingPrompt(due.id) || !mounted) {
      _ratingOpen = false;
      return;
    }
    final d = due.bid?.driver;
    final fullName = [d?.firstName, d?.lastName]
        .where((p) => p != null && p.trim().isNotEmpty)
        .join(' ');
    final name = fullName.isNotEmpty ? fullName : (d?.username ?? 'your driver');
    final stars = await showRateSheet(
      context,
      tripId: due.id,
      personName: name,
      heading: '"${due.load?.title ?? 'Your load'}" was delivered',
    );
    _ratingOpen = false;
    if (!mounted) return;
    if (stars != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Thanks! You gave $name $stars star${stars == 1 ? '' : 's'}.')),
      );
    }
  }

  void _refreshUnread() {
    final id = context.read<AuthProvider>().user?.id;
    if (id != null) refreshChatUnreadTotal(id);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final user = auth.user;
    final isShipper = user?.isShipper ?? true;

    final pages = [
      const MapScreen(),
      isShipper ? const MyLoadsScreen() : const BrowseLoadsScreen(),
      _ProfilePage(user: user),
    ];

    return Scaffold(
      backgroundColor: AppTheme.background(context),
      // Let pages (the map especially) show through around the floating bar.
      // Pages get the bar's height as bottom padding via MediaQuery.
      extendBody: true,
      body: IndexedStack(index: _index, children: pages),
      floatingActionButton: (isShipper && _index == 1)
          ? FloatingActionButton.extended(
              backgroundColor: AppTheme.lime,
              foregroundColor: AppTheme.ink,
              elevation: 4,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(30),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PostLoadScreen()),
              ),
              icon: const Icon(Icons.add_rounded, weight: 700),
              label: const Text(
                'Post a Load',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                  letterSpacing: 0.2,
                ),
              ),
            )
          : null,
      bottomNavigationBar: ValueListenableBuilder<bool>(
        valueListenable: driverOnline,
        builder: (context, online, _) {
          // The bar's outline is green or red:
          //  - drivers: online (sharing location) and connected;
          //  - shippers: connected to the server, so offers and trip
          //    updates arrive live.
          final connected = context.watch<NotificationProvider>().isConnected;
          final ok = isShipper ? connected : (online && connected);
          // Left to right on the bar: loads, Home, Me.
          const order = [1, 0, 2];
          return ValueListenableBuilder<int>(
            valueListenable: chatUnreadTotal,
            builder: (context, unread, _) => HomeNavBar(
              items: [
                isShipper
                    ? HomeNavItem.custom(
                        (active, color) => LoadsIcon(size: 26, color: color, filled: active),
                        'My Loads',
                      )
                    : const HomeNavItem(Icons.explore_outlined, Icons.explore, 'Requests'),
                const HomeNavItem(Icons.home_outlined, Icons.home_rounded, 'Home'),
                HomeNavItem(
                  Icons.person_outline_rounded,
                  Icons.person_rounded,
                  'Me',
                  badge: unread,
                ),
              ],
              selected: order.indexOf(_index),
              onSelect: (tab) {
                final i = order[tab];
                setState(() => _index = i);
                if (i == 2) {
                  _refreshUnread(); // Me tab holds the Messages badge
                  context.read<AuthProvider>().refreshMe(); // latest rating
                }
              },
              online: ok,
              statusLabel: isShipper
                  ? (ok ? 'Connected' : 'No connection')
                  : (ok
                        ? 'At work'
                        : (WorkMode.atWork.value ? 'You are offline' : 'Off work')),
            ),
          );
        },
      ),
    );
  }
}

class _ProfilePage extends StatelessWidget {
  final dynamic user;
  const _ProfilePage({required this.user});

  Future<void> openSupport() async {
    final Uri whatsappUri = Uri.parse(
      "https://wa.me/263778211859?text=Hi%20TigerWeb%20Support,%20I%20need%20help%20\n\nMy account is ${user?.username ?? 'unknown'} and i am a ${user?.role ?? 'unknown'}.",
    );

    if (await canLaunchUrl(whatsappUri)) {
      await launchUrl(whatsappUri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(24, 80, 24, 40),
            decoration: AppTheme.photoHeader('truck', radius: 24),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 45,
                  backgroundColor: AppTheme.lime,
                  child: Text(
                    (user?.username != null && user!.username.isNotEmpty)
                        ? user!.username.substring(0, 1).toUpperCase()
                        : 'U',
                    style: const TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  user?.username ?? 'Guest',
                  style: AppTheme.headline,
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    user?.role?.toUpperCase() ?? 'NO ROLE',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                // Drivers: their rating from shippers, updated after each trip.
                if (user?.isDriver ?? false) ...[
                  const SizedBox(height: 12),
                  Material(
                    color: Colors.black.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const MyRatingsScreen()),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                        child: Builder(builder: (context) {
                          final avg = double.tryParse('${user?.ratingAvg}') ?? 0;
                          final count = user?.ratingCount ?? 0;
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (count > 0) ...[
                                StarRow(value: avg, size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  '${avg.toStringAsFixed(1)} · $count rating${count == 1 ? '' : 's'}',
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                                ),
                              ] else
                                const Text('No ratings yet',
                                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                              const SizedBox(width: 4),
                              const Icon(Icons.chevron_right_rounded, color: Colors.white70, size: 18),
                            ],
                          );
                        }),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: ListView(
              // Bottom inset keeps the last items clear of the nav bar.
              padding: EdgeInsets.fromLTRB(
                24,
                24,
                24,
                24 + MediaQuery.of(context).padding.bottom,
              ),
              children: [
                if (user != null && user.isVerified != true && user.role != 'admin') ...[
                  const _VerifyCard(),
                  const SizedBox(height: 24),
                ],
                _sectionHeader(context, 'Profile'),
                _profileCard(context, [
                  _profileItem(context, Icons.person_rounded, 'Profile details', () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ProfilePage(user: user),
                      ),
                    );
                  }),
                  _divider(context),
                  _profileItem(context, Icons.route_rounded, 'Trips history', () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TripsScreen()),
                    );
                  }),
                ]),
                const SizedBox(height: 24),
                _sectionHeader(context, 'Activity'),
                _profileCard(context, [
                  _profileItem(
                    context,
                    Icons.chat_bubble_rounded,
                    'Messages',
                    () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const Basic()),
                      );
                    },
                    // New messages, like a messenger's chat badge.
                    trailing: ValueListenableBuilder<int>(
                      valueListenable: chatUnreadTotal,
                      builder: (context, n, _) => n == 0
                          ? Icon(
                              Icons.chevron_right,
                              size: 20,
                              color: AppTheme.secondaryText(context).withValues(alpha: 0.45),
                            )
                          : Container(
                              constraints: const BoxConstraints(minWidth: 24),
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.lime,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                n > 99 ? '99+' : '$n',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppTheme.ink,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                    ),
                  ),
                  _divider(context),
                  _profileItem(context, Icons.call_rounded, 'Calls', () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const CallingScreen(),
                      ),
                    );
                  }),
                ]),
                const SizedBox(height: 24),
                _sectionHeader(context, 'Support'),
                _profileCard(context, [
                  _profileItem(context, Icons.settings_rounded, 'Settings', () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SettingsScreen(),
                      ),
                    );
                  }),
                  _divider(context),
                  _profileItem(
                    context,
                    Icons.message_rounded,
                    'Contact us on WhatsApp',
                    openSupport,
                  ),
                ]),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 12),
      child: Text(
        title.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: AppTheme.secondaryText(context),
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  Widget _profileCard(BuildContext context, List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: AppTheme.isDark(context) ? 0.18 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // ListTiles paint their ink on the nearest Material. Without one here
      // the card's background hid the tap ripple (and Flutter asserted).
      // Transparent Material keeps the card look; clipping keeps ripples
      // inside the rounded corners.
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  Widget _divider(BuildContext context) =>
      Divider(height: 1, color: AppTheme.border(context), indent: 20, endIndent: 20);

  Widget _profileItem(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap, {
    Widget? trailing,
    bool isDestructive = false,
  }) {
    final color = isDestructive ? Colors.redAccent : AppTheme.primaryText(context);
    return ListTile(
      onTap: onTap,
      leading: AppIcon(icon, color: AppTheme.lime, size: 22),
      title: Text(
        label,
        style: TextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 15,
          color: color,
        ),
      ),
      trailing:
          trailing ??
          Icon(Icons.chevron_right, size: 20, color: AppTheme.secondaryText(context).withValues(alpha: 0.45)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
    );
  }
}


class _AnnouncementDialog extends StatelessWidget {
  final String title;
  final String message;
  const _AnnouncementDialog({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    const amber = Color(0xFFFFB020);
    return Dialog(
      backgroundColor: AppTheme.darkSurface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: amber, width: 1.2),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: amber.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.campaign_rounded, color: amber),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'IMPORTANT · innTruck',
                    style: TextStyle(
                      color: amber,
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: SingleChildScrollView(
                child: Text(
                  message,
                  style: const TextStyle(color: Colors.white70, fontSize: 15, height: 1.4),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  style: TextButton.styleFrom(foregroundColor: Colors.white70),
                  child: const Text('Open in Messages'),
                ),
                const SizedBox(width: 4),
                FilledButton(
                  onPressed: () => Navigator.pop(context, false),
                  style: FilledButton.styleFrom(
                    backgroundColor: amber,
                    foregroundColor: AppTheme.ink,
                  ),
                  child: const Text('Got it'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}


/// "Verify my account" on the Me page until the account is approved.
class _VerifyCard extends StatelessWidget {
  const _VerifyCard();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VerificationRecord?>(
      valueListenable: VerificationApi.instance.record,
      builder: (context, r, _) {
        final pending = r?.isPending == true;
        final rejected = r?.isRejected == true;
        final color = pending ? AppTheme.amber : (rejected ? const Color(0xFFF47C74) : AppTheme.lime);
        return Material(
          color: color.withValues(alpha: 0.10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: color.withValues(alpha: 0.5)),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const VerifyHubScreen()),
              );
              if (context.mounted) context.read<AuthProvider>().refreshMe();
            },
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Icon(
                    pending
                        ? Icons.hourglass_top_rounded
                        : (rejected ? Icons.error_outline_rounded : Icons.verified_user_rounded),
                    color: color,
                    size: 32,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pending
                              ? 'Verification: waiting for review'
                              : (rejected ? 'Verification: please fix a few things' : 'Verify my account'),
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          pending
                              ? 'We will notify you when you are approved.'
                              : 'Needed before you can start working.',
                          style: TextStyle(fontSize: 13, color: AppTheme.secondaryText(context)),
                        ),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppTheme.secondaryText(context)),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
