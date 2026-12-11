import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../providers/auth_provider.dart';
import 'auth_ui.dart';

class VerifyEmailScreen extends StatefulWidget {
  const VerifyEmailScreen({
    super.key,
    this.initialEmail,
    this.username,
    this.password,
  });

  final String? initialEmail;

  /// Straight from sign-up: used to sign in once the code is accepted, so the
  /// person goes right on to their face scan and documents.
  final String? username;
  final String? password;

  @override
  State<VerifyEmailScreen> createState() => _VerifyEmailScreenState();
}

class _VerifyEmailScreenState extends State<VerifyEmailScreen> {
  final _email = TextEditingController();
  final _otp = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void initState() {
    super.initState();
    if (widget.initialEmail != null) {
      _email.text = widget.initialEmail!;
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _otp.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    FocusScope.of(context).unfocus();
    if (!_form.currentState!.validate()) return;
    final auth = context.read<AuthProvider>();
    final ok = await auth.verifyEmailOtp(
      email: _email.text.trim(),
      otpCode: _otp.text.trim(),
    );
    if (!mounted) return;

    if (ok) {
      final username = widget.username, password = widget.password;
      if (username != null && password != null) {
        final signedIn = await auth.login(username, password);
        if (!mounted) return;
        if (signedIn) {
          Navigator.popUntil(context, (route) => route.isFirst);
          return;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Email verified. You can sign in now.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      goToLogin(context);
      return;
    }

    if (auth.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(auth.error!),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _resend() async {
    final formOk =
        _email.text.trim().isNotEmpty &&
        RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());
    if (!formOk) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a valid email first.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final auth = context.read<AuthProvider>();
    final ok = await auth.resendOtp(email: _email.text.trim());
    if (!mounted) return;

    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Verification code resent.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (auth.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(auth.error!),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    return Form(
      key: _form,
      child: AuthPage(
        photo: 'track',
        title: 'Check your email.',
        subtitle: 'Enter the 6-digit code we sent you.',
        children: [
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email address',
              prefixIcon: Icon(Icons.email_outlined, size: 21),
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) return 'Required';
              if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(v.trim())) {
                return 'Enter a valid email';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _otp,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: const InputDecoration(
              labelText: '6-digit code',
              prefixIcon: Icon(Icons.pin_outlined, size: 21),
              counterText: '',
            ),
            validator: (v) {
              if (v == null || v.trim().isEmpty) return 'Required';
              if (v.trim().length != 6) return 'Enter the 6-digit code';
              return null;
            },
          ),
          const SizedBox(height: 24),
          BrandButton(
            label: 'Verify email',
            loading: auth.loading,
            onPressed: _verify,
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: auth.loading ? null : _resend,
            child: const Text('Send the code again'),
          ),
          TextButton(
            onPressed: () => goToLogin(context),
            style: TextButton.styleFrom(foregroundColor: Brand.soft),
            child: const Text('Back to login'),
          ),
        ],
      ),
    );
  }
}
