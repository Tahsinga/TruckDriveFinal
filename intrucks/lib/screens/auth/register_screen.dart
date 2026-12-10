import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import 'auth_ui.dart';
import 'verify_email_screen.dart';
import '../../widgets/map_truck.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _user = TextEditingController();
  final _firstName = TextEditingController();
  final _lastName = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _phone = TextEditingController();
  final _company = TextEditingController();
  final _nationalIdNum = TextEditingController();
  final _licenseNum = TextEditingController();
  DateTime? _licenseExpiry;
  final _form = GlobalKey<FormState>();
  String _role = 'shipper';
  bool _obscure = true;

  XFile? _nationalId;
  XFile? _license;
  final _picker = ImagePicker();

  bool get _isDriver => _role == 'driver';

  @override
  void dispose() {
    _user.dispose();
    _firstName.dispose();
    _lastName.dispose();
    _email.dispose();
    _pass.dispose();
    _phone.dispose();
    _company.dispose();
    _nationalIdNum.dispose();
    _licenseNum.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    if (!_form.currentState!.validate()) return;

    if (_isDriver && (_nationalId == null || _license == null)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('National ID and License pictures are required'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final auth = context.read<AuthProvider>();
    final ok = await auth.register(
      username: _user.text.trim(),
      firstName: _firstName.text.trim(),
      lastName: _lastName.text.trim(),
      email: _email.text.trim(),
      password: _pass.text,
      role: _role,
      phone: _phone.text.trim(),
      companyName: _company.text.trim(),
      nationalIdNumber: _nationalIdNum.text.trim(),
      nationalIdPath: _nationalId?.path,
      licenseNumber: _licenseNum.text.trim(),
      licensePath: _license?.path,
      licenseExpiry: _licenseExpiry != null
          ? DateFormat('yyyy-MM-dd').format(_licenseExpiry!)
          : null,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Account created. Enter the OTP from your email.'),
        ),
      );
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => VerifyEmailScreen(initialEmail: _email.text.trim()),
        ),
      );
    } else if (mounted && auth.error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(auth.error!)));
    }
  }

  Future<void> _pickDoc(bool isId) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

    if (source == null) return;
    final file = await _picker.pickImage(source: source, imageQuality: 60);
    if (file != null) {
      setState(() {
        if (isId) {
          _nationalId = file;
        } else {
          _license = file;
        }
      });
    }
  }

  Future<void> _pickExpiry() async {
    final d = await showDatePicker(
      context: context,
      initialDate:
          _licenseExpiry ?? DateTime.now().add(const Duration(days: 365)),
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 3650)),
    );
    if (d != null) setState(() => _licenseExpiry = d);
  }

  Widget _field(
    TextEditingController c,
    String label,
    IconData icon, {
    TextInputType? keyboard,
    String? Function(String?)? validator,
    bool obscure = false,
    Widget? suffix,
    TextCapitalization caps = TextCapitalization.none,
  }) {
    return TextFormField(
      controller: c,
      keyboardType: keyboard,
      obscureText: obscure,
      textCapitalization: caps,
      textInputAction: TextInputAction.next,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: AppIcon(icon, size: 20),
        suffixIcon: suffix,
      ),
      validator: validator,
    );
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Required' : null;

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return Form(
      key: _form,
      child: AuthPage(
        photo: 'register',
        photoHeight: 240,
        title: 'Create your account.',
        subtitle: 'Join ${Brand.name} and get freight moving.',
        children: [
          _RoleToggle(role: _role, onChanged: (r) => setState(() => _role = r)),
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: Row(
              key: ValueKey(_role),
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: Colors.white.withValues(alpha: 0.7),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    _isDriver
                        ? 'Find loads near you and earn on every trip.'
                        : 'Post loads, compare offers and track deliveries.',
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withValues(alpha: 0.75),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),
          const _SectionLabel('Personal details'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _field(
                  _firstName,
                  'First name',
                  Icons.badge_outlined,
                  caps: TextCapitalization.words,
                  validator: _required,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _field(
                  _lastName,
                  'Last name',
                  Icons.badge_outlined,
                  caps: TextCapitalization.words,
                  validator: _required,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _field(
            _phone,
            'Phone',
            Icons.phone_outlined,
            keyboard: TextInputType.phone,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            child: _isDriver
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _field(
                      _company,
                      'Company (optional)',
                      Icons.business_outlined,
                      caps: TextCapitalization.words,
                    ),
                  ),
          ),
          const SizedBox(height: 24),
          const _SectionLabel('Account'),
          _field(
            _user,
            'Username',
            Icons.alternate_email_rounded,
            validator: _required,
          ),
          const SizedBox(height: 12),
          _field(
            _email,
            'Email',
            Icons.email_outlined,
            keyboard: TextInputType.emailAddress,
            validator: (v) {
              if (v == null || v.trim().isEmpty) return 'Required';
              if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim())) {
                return 'Enter a valid email';
              }
              return null;
            },
          ),
          const SizedBox(height: 12),
          _field(
            _pass,
            'Password',
            Icons.lock_outline_rounded,
            obscure: _obscure,
            suffix: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(
                _obscure
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                color: Colors.white70,
                size: 20,
              ),
            ),
            validator: (v) =>
                (v == null || v.length < 6) ? 'Min 6 characters' : null,
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
            alignment: Alignment.topCenter,
            child: _isDriver
                ? _driverSection()
                : const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 28),
          BrandButton(
            label: _isDriver ? 'Sign up as driver' : 'Sign up as shipper',
            loading: auth.loading,
            onPressed: _submit,
          ),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Already have an account?',
                style: TextStyle(color: Brand.soft, fontSize: 15),
              ),
              TextButton(
                onPressed: () => goToLogin(context),
                child: const Text('Log in'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _driverSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        const _SectionLabel('Driver verification'),
        _field(
          _nationalIdNum,
          'National ID number',
          Icons.credit_card_outlined,
          validator: (v) => _isDriver ? _required(v) : null,
        ),
        const SizedBox(height: 12),
        _field(
          _licenseNum,
          'License number',
          Icons.drive_eta_outlined,
          validator: (v) => _isDriver ? _required(v) : null,
        ),
        const SizedBox(height: 12),
        InkWell(
          onTap: _pickExpiry,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.event_outlined,
                  size: 20,
                  color: Colors.white70,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _licenseExpiry != null
                        ? 'Expires ${DateFormat('d MMM yyyy').format(_licenseExpiry!)}'
                        : 'License expiry date',
                    style: TextStyle(
                      color: _licenseExpiry != null
                          ? Colors.white
                          : Colors.white70,
                      fontSize: 15,
                    ),
                  ),
                ),
                const Icon(
                  Icons.calendar_month_rounded,
                  size: 20,
                  color: Colors.white70,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _DocTile(
                label: 'National ID',
                icon: Icons.badge_outlined,
                file: _nationalId,
                onTap: () => _pickDoc(true),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _DocTile(
                label: 'Driver license',
                icon: Icons.card_membership_outlined,
                file: _license,
                onTap: () => _pickDoc(false),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12, left: 2),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
          color: Colors.white.withValues(alpha: 0.65),
        ),
      ),
    );
  }
}

/// Sliding pill toggle: a lime thumb glides between Shipper and Driver.
class _RoleToggle extends StatelessWidget {
  final String role;
  final ValueChanged<String> onChanged;
  const _RoleToggle({required this.role, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final isDriver = role == 'driver';
    return Container(
      height: 56,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: Brand.field,
        border: Border.all(color: Brand.line),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: isDriver ? Alignment.centerRight : Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: Brand.lime,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.15),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              _option(
                'shipper',
                'Shipper',
                Icons.inventory_2_outlined,
                !isDriver,
              ),
              _option(
                'driver',
                'Driver',
                Icons.local_shipping_outlined,
                isDriver,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _option(String value, String label, IconData icon, bool selected) {
    final color = selected ? Brand.ink : Colors.white;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(value),
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 200),
            style: TextStyle(
              fontFamily: 'Figtree',
              color: color,
              fontSize: 15,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIcon(icon, size: 20, color: color),
                  const SizedBox(width: 8),
                  Text(label),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DocTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final XFile? file;
  final VoidCallback onTap;
  const _DocTile({
    required this.label,
    required this.icon,
    required this.file,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final done = file != null;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 130,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: done ? Colors.white : Colors.white.withValues(alpha: 0.25),
            width: done ? 1.6 : 1,
          ),
        ),
        child: done
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.file(File(file!.path), fit: BoxFit.cover),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.65),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 10,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle,
                          color: Brand.lime,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.edit,
                        color: Colors.white,
                        size: 14,
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    child: AppIcon(icon, color: Colors.white, size: 24),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tap to add photo',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
