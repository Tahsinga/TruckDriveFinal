import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../core/api_client.dart';
import '../core/config.dart';

enum ConnectionStatus { unknown, connected, disconnected }

class ConnectionProvider extends ChangeNotifier {
  final _api = ApiClient.instance;
  ConnectionStatus status = ConnectionStatus.unknown;
  String apiBase = '';
  String? error;
  bool loading = false;

  Future<void> bootstrap() async {
    if (AppConfig.isProduction) {
      // Release builds always point at the fixed production domain and
      // never show the "Connect Server" screen -- there's no UI in a
      // release build to change it, so gating on reachability here would
      // just strand users with no way out. Individual API calls still
      // surface their own errors if the domain is unreachable.
      _api.setBaseUrl(AppConfig.productionApiBase);
      apiBase = _api.baseUrl;
      status = ConnectionStatus.connected;
      notifyListeners();
      return;
    }

    await _api.loadBaseUrl();
    apiBase = _api.baseUrl;
    if (await _api.hasSavedBaseUrl()) {
      try {
        await _api.checkBaseUrl(apiBase);
        status = ConnectionStatus.connected;
      } catch (_) {
        status = ConnectionStatus.disconnected;
        error = 'Could not reach the saved server URL.';
      }
    } else {
      status = ConnectionStatus.disconnected;
    }
    notifyListeners();
  }

  Future<bool> connect(String value) async {
    loading = true;
    error = null;
    notifyListeners();

    try {
      await _api.checkBaseUrl(value);
      await _api.saveBaseUrl(value);
      apiBase = _api.baseUrl;
      status = ConnectionStatus.connected;
      loading = false;
      notifyListeners();
      return true;
    } on DioException catch (e) {
      loading = false;
      status = ConnectionStatus.disconnected;
      error = _message(e);
      notifyListeners();
      return false;
    } catch (_) {
      loading = false;
      status = ConnectionStatus.disconnected;
      error = 'Could not connect to the server';
      notifyListeners();
      return false;
    }
  }

  String normalize(String value) => _api.normalizeBaseUrl(value);

  String _message(DioException e) {
    if (e.response?.statusCode != null) {
      return 'Server responded with ${e.response!.statusCode}';
    }
    return 'Could not reach the server. Make sure Django is running on port 8000.';
  }
}