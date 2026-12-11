import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/verification_api.dart';
import '../core/push_notification_service.dart';
import '../models/models.dart';

enum AuthStatus { unknown, authenticated, unauthenticated }

class AuthProvider extends ChangeNotifier {
  final _api = ApiClient.instance;
  AuthStatus status = AuthStatus.unknown;
  AppUser? user;
  String? error;
  bool loading = false;
  bool _bootstrapping = false;

  /// Reload my own profile (e.g. after someone rated me) without touching
  /// the login state.
  Future<void> refreshMe() async {
    try {
      final res = await _api.dio.get('/auth/me/');
      user = _normalizeUser(AppUser.fromJson(res.data));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> bootstrap() async {
    if (_bootstrapping || status != AuthStatus.unknown) return;
    _bootstrapping = true;
    if (await _api.hasToken()) {
      try {
        final res = await _api.dio.get('/auth/me/');
        user = _normalizeUser(AppUser.fromJson(res.data));
        status = AuthStatus.authenticated;
      } catch (_) {
        status = AuthStatus.unauthenticated;
      }
    } else {
      status = AuthStatus.unauthenticated;
    }
    _bootstrapping = false;
    notifyListeners();
  }

  AppUser _normalizeUser(AppUser u) {
    return AppUser(
      id: u.id,
      username: u.username,
      firstName: u.firstName,
      lastName: u.lastName,
      email: u.email,
      role: u.role,
      companyName: u.companyName,
      ratingAvg: u.ratingAvg,
      ratingCount: u.ratingCount,
      isVerified: u.isVerified,
      isEmailVerified: u.isEmailVerified,
      phone: u.phone,
      nationalIdNumber: u.nationalIdNumber,
      nationalIdImage: _api.resolveImageUrl(u.nationalIdImage),
      licenseNumber: u.licenseNumber,
      licenseImage: _api.resolveImageUrl(u.licenseImage),
      licenseExpiry: u.licenseExpiry,
    );
  }

  Future<bool> login(String username, String password) async {
    _begin();
    try {
      final res = await _api.dio.post(
        '/auth/login/',
        data: {'username': username, 'password': password},
      );
      await _api.saveTokens(res.data['access'], res.data['refresh']);
      user = _normalizeUser(AppUser.fromJson(res.data['user']));
      status = AuthStatus.authenticated;
      _end();
      return true;
    } on DioException catch (e) {
      _fail(_api.extractErrorMessage(e, 'Invalid username or password'));
      return false;
    }
  }

  Future<bool> register({
    required String username,
    required String firstName,
    required String lastName,
    required String email,
    required String password,
    required String role,
    String? phone,
    String? companyName,
    String? nationalIdNumber,
    String? nationalIdPath,
    String? licenseNumber,
    String? licensePath,
    String? licenseExpiry,
  }) async {
    _begin();
    try {
      final normalizedEmail = email.trim().toLowerCase();
      final data = {
        'username': username,
        'first_name': firstName,
        'last_name': lastName,
        'email': normalizedEmail,
        'password': password,
        'role': role,
        'phone': phone,
        'company_name': companyName,
        'national_id_number': nationalIdNumber,
        'license_number': licenseNumber,
        'license_expiry': licenseExpiry,
      }..removeWhere((_, v) => v == null); // the server refuses nulls

      dynamic payload = data;
      if (nationalIdPath != null || licensePath != null) {
        final map = Map<String, dynamic>.from(data);
        if (nationalIdPath != null) {
          map['national_id_image'] = await MultipartFile.fromFile(
            nationalIdPath,
          );
        }
        if (licensePath != null) {
          map['license_image'] = await MultipartFile.fromFile(licensePath);
        }
        payload = FormData.fromMap(map);
      }

      await _api.dio.post('/auth/register/', data: payload);
      _end();
      return true;
    } on DioException catch (e) {
      _fail(_api.extractErrorMessage(e, 'Could not register'));
      return false;
    }
  }

  Future<bool> verifyEmailOtp({
    required String email,
    required String otpCode,
  }) async {
    _begin();
    try {
      final normalizedEmail = email.trim().toLowerCase();
      await _api.dio.post(
        '/auth/verify-email/',
        data: {'email': normalizedEmail, 'otp_code': otpCode.trim()},
      );
      _end();
      return true;
    } on DioException catch (e) {
      _fail(_api.extractErrorMessage(e, 'Could not verify email'));
      return false;
    }
  }

  Future<bool> resendOtp({required String email}) async {
    _begin();
    try {
      final normalizedEmail = email.trim().toLowerCase();
      await _api.dio.post(
        '/auth/resend-otp/',
        data: {'email': normalizedEmail},
      );
      _end();
      return true;
    } on DioException catch (e) {
      _fail(_api.extractErrorMessage(e, 'Could not resend code'));
      return false;
    }
  }

  Future<bool> requestPasswordReset({required String email}) async {
    _begin();
    try {
      final normalizedEmail = email.trim().toLowerCase();
      await _api.dio.post(
        '/auth/forgot-password/',
        data: {'email': normalizedEmail},
      );
      _end();
      return true;
    } on DioException catch (e) {
      _fail(_api.extractErrorMessage(e, 'Could not request password reset'));
      return false;
    }
  }

  Future<bool> changePassword(String oldPassword, String newPassword) async {
    _begin();
    try {
      await _api.dio.post(
        '/auth/change-password/',
        data: {'old_password': oldPassword, 'new_password': newPassword},
      );
      _end();
      return true;
    } on DioException catch (e) {
      _fail(_api.extractErrorMessage(e, 'Could not change password'));
      return false;
    }
  }

  Future<void> logout() async {
    // Needs a valid bearer token, so unregister before clearing it.
    await PushNotificationService.unregisterToken();
    await _api.clearTokens();
    VerificationApi.instance.clear();
    user = null;
    status = AuthStatus.unauthenticated;
    notifyListeners();
  }

  void _begin() {
    loading = true;
    error = null;
    notifyListeners();
  }

  void _end() {
    loading = false;
    notifyListeners();
  }

  void _fail(String m) {
    loading = false;
    error = m;
    notifyListeners();
  }
}

