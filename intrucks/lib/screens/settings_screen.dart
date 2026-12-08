import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/auth_provider.dart';
import '../providers/market_provider.dart';
import '../providers/notification_provider.dart';
import '../core/theme.dart';
import 'auth/forgot_password_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final notificationProvider = context.watch<NotificationProvider>();

    return Scaffold(
      backgroundColor: AppTheme.background(context),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            expandedHeight: 200,
            pinned: true,
            backgroundColor: AppTheme.teal,
            foregroundColor: Colors.white,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(12)),
            ),
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(12),
                  ),
                  gradient: LinearGradient(
                    colors: [AppTheme.teal, AppTheme.tealLight],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(height: 40),
                      const Icon(
                        Icons.settings,
                        size: 60,
                        color: AppTheme.amber,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Settings',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 24,
                        ),
                      ),
                      Text(
                        'Manage your preferences',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 14,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionHeader(context, 'Security'),
                  _settingsCard(context, [
                    ListTile(
                      title: Text(
                        'Change Password',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      leading: const Icon(
                        Icons.lock_outline,
                        color: AppTheme.teal,
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () => _showChangePasswordDialog(context),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                    ),
                    _divider(context),
                    ListTile(
                      title: Text(
                        'Forgot Password',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      leading: const Icon(
                        Icons.help_outline,
                        color: AppTheme.teal,
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => ForgotPasswordScreen(),
                          ),
                        );
                      },
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  _sectionHeader(context, 'Search range'),
                  _settingsCard(context, [
                    Builder(
                      builder: (context) {
                        final market = context.watch<MarketProvider>();
                        final isDriver =
                            context.watch<AuthProvider>().user?.isDriver ??
                            false;
                        return ListTile(
                          title: Text(
                            isDriver ? 'Show loads from' : 'Show trucks from',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                          subtitle: Text(
                            'On the map${isDriver ? ' and in Requests' : ''}',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                          leading: const Icon(
                            Icons.radar_rounded,
                            color: AppTheme.teal,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                market.searchRangeLabel,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.tealLight,
                                ),
                              ),
                              const Icon(Icons.chevron_right, size: 20),
                            ],
                          ),
                          onTap: () => _pickSearchRange(context, isDriver),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 4,
                          ),
                        );
                      },
                    ),
                  ]),
                  const SizedBox(height: 24),
                  _sectionHeader(context, 'Notifications'),
                  _settingsCard(context, [
                    SwitchListTile(
                      title: Text(
                        'Push Notifications',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      subtitle: Text(
                        'Receive alerts about loads and bids',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                      secondary: Icon(
                        notificationProvider.notificationsEnabled
                            ? Icons.notifications_active
                            : Icons.notifications_off,
                        color: AppTheme.teal,
                      ),
                      value: notificationProvider.notificationsEnabled,
                      onChanged: (value) {
                        notificationProvider.setNotificationsEnabled(value);
                      },
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  _sectionHeader(context, 'About'),
                  _settingsCard(context, [
                    ListTile(
                      title: Text(
                        'App Version',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      trailing: const Text(
                        '1.0.0',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppTheme.teal,
                        ),
                      ),
                      leading: const Icon(
                        Icons.info_outline,
                        color: AppTheme.teal,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                    ),
                    _divider(context),
                    ListTile(
                      title: Text(
                        'Terms of Service',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      leading: const Icon(
                        Icons.description,
                        color: AppTheme.teal,
                      ),
                      trailing: const Icon(Icons.chevron_right, size: 20),
                      onTap: () {},
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 24),
                  _sectionHeader(context, 'Account'),
                  _settingsCard(context, [
                    ListTile(
                      title: const Text(
                        'Sign Out',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: Colors.redAccent,
                        ),
                      ),
                      leading: const Icon(
                        Icons.logout,
                        color: Colors.redAccent,
                      ),
                      onTap: () => _confirmSignOut(context),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 4,
                      ),
                    ),
                  ]),
                  const SizedBox(height: 40),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Pick how far away trucks / loads can be: town, nearby towns, region,
  /// country or anywhere in the world.
  void _pickSearchRange(BuildContext context, bool isDriver) {
    final market = context.read<MarketProvider>();
    // Work out (or refresh) the city and country names for the list.
    market.findMyPlace();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheet) => ListenableBuilder(
        listenable: market,
        builder: (_, _) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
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
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text(
                    isDriver ? 'Show me loads from' : 'Show me trucks from',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(
                    'Measured from where you are now.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 13,
                    ),
                  ),
                ),
                for (final r in MarketProvider.searchRanges)
                  ListTile(
                    leading: Icon(
                      r.$1 == market.searchRadiusKm
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      color: r.$1 == market.searchRadiusKm
                          ? AppTheme.tealLight
                          : Colors.white38,
                    ),
                    title: Text(
                      _rangeTitle(market, r.$1, r.$2),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: Text(
                      market.searchRangeDetail(r.$1),
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                      ),
                    ),
                    trailing: r.$1 < 0 && market.findingPlace
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.tealLight,
                            ),
                          )
                        : null,
                    onTap: () {
                      market.setSearchRadius(r.$1);
                      Navigator.pop(sheet);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// "My city · Harare" once the city is known.
  String _rangeTitle(MarketProvider market, double value, String title) {
    final place = value == MarketProvider.rangeMyCity
        ? market.myCity
        : value == MarketProvider.rangeMyCountry
        ? market.myCountry
        : null;
    return place == null ? title : '$title · ${place.name}';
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

  Widget _settingsCard(BuildContext context, List<Widget> children) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: AppTheme.isDark(context) ? 0.18 : 0.03,
            ),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // Transparent Material so the ListTiles' tap ripple shows on the card.
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  Widget _divider(BuildContext context) => Divider(
    height: 1,
    color: AppTheme.border(context),
    indent: 20,
    endIndent: 20,
  );

  Future<void> _confirmSignOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppTheme.surface(dialogContext),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: const Text('Sign out?'),
        content: const Text("You'll need to log in again to continue."),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Sign Out',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    await context.read<AuthProvider>().logout();
    if (!context.mounted) return;
    // SettingsScreen is pushed on top of HomeScreen -- logout() flips the
    // root (_Root in main.dart) over to WelcomeScreen underneath, but that's
    // invisible until this pushed route (and anything else on the stack)
    // is popped back to it.
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _showChangePasswordDialog(BuildContext context) {
    final oldPasswordController = TextEditingController();
    final newPasswordController = TextEditingController();
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppTheme.surface(context),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.softAccent(context),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.lock_reset_rounded,
                color: AppTheme.teal,
                size: 32,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Change Password',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 22,
                color: AppTheme.primaryText(context),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Please enter your current password and your new password to update security.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.secondaryText(context),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 24),
                TextFormField(
                  controller: oldPasswordController,
                  decoration: InputDecoration(
                    labelText: 'Old Password',
                    prefixIcon: const Icon(Icons.password_rounded, size: 20),
                    filled: true,
                    fillColor: AppTheme.surfaceHigh(context),
                  ),
                  obscureText: true,
                  validator: (v) => v!.isEmpty ? 'Required' : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: newPasswordController,
                  decoration: InputDecoration(
                    labelText: 'New Password',
                    prefixIcon: const Icon(
                      Icons.lock_outline_rounded,
                      size: 20,
                    ),
                    filled: true,
                    fillColor: AppTheme.surfaceHigh(context),
                  ),
                  obscureText: true,
                  validator: (v) => v!.length < 6 ? 'Min 6 characters' : null,
                ),
              ],
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    side: BorderSide(color: AppTheme.border(context)),
                  ),
                  child: Text(
                    'Cancel',
                    style: TextStyle(color: AppTheme.secondaryText(context)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final success = await context
                          .read<AuthProvider>()
                          .changePassword(
                            oldPasswordController.text,
                            newPasswordController.text,
                          );
                      if (context.mounted) {
                        Navigator.pop(context);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              success
                                  ? 'Password updated!'
                                  : 'Failed to update password',
                            ),
                            backgroundColor: success
                                ? AppTheme.teal
                                : Colors.redAccent,
                            behavior: SnackBarBehavior.floating,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    backgroundColor: AppTheme.teal,
                  ),
                  child: const Text('Update'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
