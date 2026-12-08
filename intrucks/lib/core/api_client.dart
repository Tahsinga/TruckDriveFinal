import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'config.dart';

/// Single Dio instance shared across the app. Attaches the JWT access token,
/// and transparently refreshes it on a 401 then retries the request once.
class ApiClient {
  ApiClient._() {
    _dio = Dio(
      BaseOptions(
        baseUrl: AppConfig.effectiveDefaultApiBase,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 20),
        contentType: 'application/json',
      ),
    );

    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final path = options.path;
          // Attach token if not a public auth endpoint
          final publicAuthPaths = [
            '/auth/login/',
            '/auth/register/',
            '/auth/verify-email/',
            '/auth/resend-otp/',
            '/auth/forgot-password/',
            '/auth/reset-password/',
            '/auth/refresh/',
          ];

          final isPublicAuth = publicAuthPaths.any((p) => path.contains(p));
          final shouldAttachToken = !isPublicAuth;

          if (shouldAttachToken) {
            final token = await _storage.read(key: _accessKey);
            if (token != null) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          handler.next(options);
        },
        onError: (e, handler) async {
          final path = e.requestOptions.path;
          final isPublicAuth = [
            '/auth/login/',
            '/auth/register/',
            '/auth/verify-email/',
            '/auth/resend-otp/',
            '/auth/forgot-password/',
            '/auth/reset-password/',
            '/auth/refresh/',
          ].any((p) => path.contains(p));

          if (e.response?.statusCode == 401 && !isPublicAuth) {
            final refreshed = await _refresh();
            if (refreshed) {
              final token = await _storage.read(key: _accessKey);
              e.requestOptions.headers['Authorization'] = 'Bearer $token';
              final clone = await _dio.fetch(e.requestOptions);
              return handler.resolve(clone);
            }
          }
          handler.next(e);
        },
      ),
    );
  }

  static final ApiClient instance = ApiClient._();
  late final Dio _dio;
  Dio get dio => _dio;
  String get baseUrl => _dio.options.baseUrl;

  /// Resolves a relative media path into a full absolute URL.
  /// Public, no-login shipment tracking page for the given trip's code.
  String trackingUrl(String trackingCode) => resolveImageUrl('/track/$trackingCode/')!;

  String? resolveImageUrl(String? path) {
    if (path == null || path.isEmpty) return null;
    if (path.startsWith('http')) return path;

    // Remove /api from the end of the base URL if present to get the root
    var root = baseUrl;
    if (root.endsWith('/api')) {
      root = root.substring(0, root.length - 4);
    }
    // Ensure root doesn't end with / and path starts with /
    if (root.endsWith('/')) {
      root = root.substring(0, root.length - 1);
    }
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return '$root$normalizedPath';
  }

  static const _storage = FlutterSecureStorage();
  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';
  static const _apiBaseKey = 'api_base_url';

  Future<void> loadBaseUrl() async {
    final saved = await _storage.read(key: _apiBaseKey);
    setBaseUrl(saved ?? AppConfig.effectiveDefaultApiBase);
  }

  Future<bool> hasSavedBaseUrl() async =>
      (await _storage.read(key: _apiBaseKey)) != null;

  Future<void> saveBaseUrl(String value) async {
    final normalized = normalizeBaseUrl(value);
    await _storage.write(key: _apiBaseKey, value: normalized);
    setBaseUrl(normalized);
  }

  void setBaseUrl(String value) {
    _dio.options.baseUrl = normalizeBaseUrl(value);
  }

  Future<void> checkBaseUrl(String value) async {
    final probe = Dio(
      BaseOptions(
        baseUrl: normalizeBaseUrl(value),
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 8),
        contentType: 'application/json',
      ),
    );
    await probe.get('/');
  }

  String normalizeBaseUrl(String value) {
    var url = value.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (!url.endsWith('/api')) {
      url = '$url/api';
    }
    return url;
  }

  String extractErrorMessage(DioException e, String fallback) {
    final d = e.response?.data;
    if (d is Map && d.isNotEmpty) {
      final v = d.values.first;
      return v is List ? v.first.toString() : v.toString();
    }
    if (d is String && d.isNotEmpty && d.length < 100) return d;
    return fallback;
  }

  Future<void> saveTokens(String access, String refresh) async {
    await _storage.write(key: _accessKey, value: access);
    await _storage.write(key: _refreshKey, value: refresh);
  }

  Future<void> clearTokens() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }

  Future<bool> hasToken() async =>
      (await _storage.read(key: _accessKey)) != null;

  Future<String?> getAccessToken() async => _storage.read(key: _accessKey);

  /// Access token for non-Dio callers (WebSockets), refreshed first if it has
  /// expired. Dio requests refresh on a 401, but a WebSocket handshake with an
  /// expired token is just rejected, so sockets would retry forever with it.
  Future<String?> getFreshAccessToken() async {
    final token = await getAccessToken();
    if (token == null || !_isExpired(token)) return token;
    return await _refresh() ? getAccessToken() : null;
  }

  /// Reads the JWT `exp` claim locally (no network). Treats a token that
  /// expires within 30s as already expired. Unparseable -> not expired, so
  /// the server stays the judge.
  bool _isExpired(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return false;
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final exp = payload is Map ? payload['exp'] : null;
      if (exp is! num) return false;
      final expiry =
          DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000, isUtc: true);
      return DateTime.now()
          .toUtc()
          .add(const Duration(seconds: 30))
          .isAfter(expiry);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _refresh() async {
    final refresh = await _storage.read(key: _refreshKey);
    if (refresh == null) return false;
    try {
      final res = await _dio.post('/auth/refresh/', data: {'refresh': refresh});
      await _storage.write(key: _accessKey, value: res.data['access']);
      return true;
    } catch (_) {
      await clearTokens();
      return false;
    }
  }
}
