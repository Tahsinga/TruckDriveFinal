import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import '../models/models.dart';

class ProfilePage extends StatelessWidget {
  final AppUser? user;
  const ProfilePage({super.key, required this.user});

  @override
  Widget build(BuildContext context) {
    // We use the passed user, but could also watch AuthProvider for updates
    final currentUser = context.watch<AuthProvider>().user ?? user;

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
              borderRadius: BorderRadius.vertical(
                bottom: Radius.circular(12),
              ),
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
                      CircleAvatar(
                        radius: 50,
                        backgroundColor: AppTheme.amber,
                        child: Text(
                          (currentUser?.username ?? 'U')[0].toUpperCase(),
                          style: const TextStyle(
                            fontSize: 40,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.ink,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        currentUser?.username ?? 'Guest',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 22,
                        ),
                      ),
                      Text(
                        currentUser?.role.toUpperCase() ?? 'NO ROLE',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.8),
                          fontSize: 12,
                          letterSpacing: 1.2,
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
                  _sectionHeader(context, 'Personal Details'),
                  _detailCard(context, [
                    _detailItem(context, 'Username', currentUser?.username ?? 'N/A'),
                    _divider(context),
                    _detailItem(context, 'First Name', currentUser?.firstName ?? 'N/A'),
                    _divider(context),
                    _detailItem(context, 'Last Name', currentUser?.lastName ?? 'N/A'),
                    _divider(context),
                    _detailItem(context, 'Email', currentUser?.email ?? 'N/A', 
                      trailing: currentUser?.isEmailVerified == true 
                        ? const Icon(Icons.verified, color: Colors.blue, size: 16) 
                        : const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 16)),
                    _divider(context),
                    _detailItem(context, 'Phone', currentUser?.phone ?? 'N/A'),
                  ]),
                  const SizedBox(height: 24),
                  
                  _sectionHeader(context, 'Business & Reputation'),
                  _detailCard(context, [
                    _detailItem(context, 'Company Name', currentUser?.companyName ?? 'N/A'),
                    _divider(context),
                    // Real rating (this used to be hard-coded to 5.0).
                    _detailItem(
                      context,
                      'Rating',
                      (currentUser?.ratingCount ?? 0) == 0
                          ? 'No ratings yet'
                          : '${(double.tryParse('${currentUser?.ratingAvg}') ?? 0).toStringAsFixed(1)} ★',
                    ),
                    _divider(context),
                    _detailItem(context, 'Ratings received', '${currentUser?.ratingCount ?? 0}'),
                    _divider(context),
                    _detailItem(context, 'Verification Status', 
                      currentUser?.isVerified == true ? 'Verified Account ✅' : 'Pending Verification ⏳'),
                  ]),
                  const SizedBox(height: 24),

                  if (currentUser?.isDriver == true) ...[
                    _sectionHeader(context, 'Driver Documents'),
                    _detailCard(context, [
                      _detailItem(context, 'National ID Number', currentUser?.nationalIdNumber ?? 'N/A'),
                      _divider(context),
                      _detailItem(context, 'License Number', currentUser?.licenseNumber ?? 'N/A'),
                      _divider(context),
                      _detailItem(context, 'License Expiry', currentUser?.licenseExpiry ?? 'N/A'),
                    ]),
                    const SizedBox(height: 24),
                    
                    if (currentUser?.nationalIdImage != null || currentUser?.licenseImage != null) ...[
                      _sectionHeader(context, 'Document Images'),
                      Row(
                        children: [
                          if (currentUser?.nationalIdImage != null)
                            Expanded(
                              child: _imagePreview(context, 'National ID', currentUser!.nationalIdImage!),
                            ),
                          if (currentUser?.nationalIdImage != null && currentUser?.licenseImage != null)
                            const SizedBox(width: 16),
                          if (currentUser?.licenseImage != null)
                            Expanded(
                              child: _imagePreview(context, 'Driver License', currentUser!.licenseImage!),
                            ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ],

                  const SizedBox(height: 40),
                ],
              ),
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

  Widget _detailCard(BuildContext context, List<Widget> children) {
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
      // Transparent Material so the ListTiles' tap ripple shows on the card.
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
  }

  Widget _detailItem(BuildContext context, String label, String value, {Widget? trailing}) {
    return ListTile(
      title: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          color: AppTheme.secondaryText(context),
          fontWeight: FontWeight.w500,
        ),
      ),
      subtitle: Text(
        value,
        style: TextStyle(
          fontSize: 16,
          color: AppTheme.primaryText(context),
          fontWeight: FontWeight.w600,
        ),
      ),
      trailing: trailing,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
    );
  }

  Widget _divider(BuildContext context) => Divider(height: 1, color: AppTheme.border(context), indent: 20, endIndent: 20);

  Widget _imagePreview(BuildContext context, String label, String imageUrl) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 8),
          child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.secondaryText(context))),
        ),
        Container(
          height: 120,
          width: double.infinity,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.border(context)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.network(
              imageUrl,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => const Center(
                child: Icon(Icons.broken_image_outlined, color: Colors.grey),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
