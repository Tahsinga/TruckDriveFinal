import 'dart:async';
import 'dart:convert';
import 'dart:math' show min;
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/api_client.dart';
import '../core/notification_service.dart';

class AppNotification {
// ... (rest of class remains same)
  final int id;
  final String title;
  final String message;
  final String type;
  final Map<String, dynamic> data;
  final DateTime createdAt;
  bool isRead;

  AppNotification({
    required this.id,
    required this.title,
    required this.message,
    required this.type,
    required this.data,
    required this.createdAt,
    this.isRead = false,
  });

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    return AppNotification(
      id: json['id'] ?? 0,
      title: json['title'] ?? '',
      message: json['message'] ?? '',
      type: json['type'] ?? 'system',
      data: json['data'] ?? {},
      createdAt: DateTime.tryParse(json['created_at'] ?? '')?.toLocal() ?? DateTime.now(),
      isRead: json['is_read'] ?? false,
    );
  }
}

class NotificationProvider extends ChangeNotifier with WidgetsBindingObserver {
  final _api = ApiClient.instance;
  final _storage = const FlutterSecureStorage();
  List<AppNotification> _notifications = [];
  WebSocketChannel? _channel;
  StreamSubscription? _subscription;
  bool _connected = false;
  bool _connecting = false;
  bool _shouldReconnect = false;
  int? _userId;
  int _retryAttempt = 0;
  Timer? _reconnectTimer;
  bool _notificationsEnabled = true;

  /// Every live message as it arrives, so data screens can refresh
  /// themselves (see LiveSync) instead of waiting for a restart.
  final _events = StreamController<AppNotification>.broadcast();
  Stream<AppNotification> get events => _events.stream;

  /// Fires each time the socket (re)connects. Messages sent while we were
  /// disconnected are lost, so listeners re-fetch on this.
  final _connectedEvents = StreamController<void>.broadcast();
  Stream<void> get onConnected => _connectedEvents.stream;

  List<AppNotification> get notifications => _notifications;
  int get unreadCount => _notifications.where((n) => !n.isRead).length;
  bool get isConnected => _connected;
  bool get notificationsEnabled => _notificationsEnabled;

  NotificationProvider() {
    WidgetsBinding.instance.addObserver(this);
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final val = await _storage.read(key: 'notifications_enabled');
    if (val != null) {
      _notificationsEnabled = val == 'true';
      notifyListeners();
    }
  }

  Future<void> setNotificationsEnabled(bool value) async {
    if (value) {
      // Ask for permission when turning ON
      final status = await Permission.notification.request();
      if (status != PermissionStatus.granted) {
        return; // Don't enable if permission denied
      }
    }
    _notificationsEnabled = value;
    await _storage.write(key: 'notifications_enabled', value: value.toString());
    notifyListeners();
  }

  Future<void> fetchNotifications() async {
    try {
      final res = await _api.dio.get('/notifications/');
      final rawData = res.data;
      final List<dynamic> list;
      if (rawData is List) {
        list = rawData;
      } else if (rawData is Map && rawData.containsKey('results')) {
        list = rawData['results'] as List;
      } else {
        list = [];
      }
      _notifications = list.map((e) => AppNotification.fromJson(e)).toList();
      notifyListeners();
    } catch (e) {
      debugPrint('Error fetching notifications: $e');
    }
  }

  Future<void> connect(int userId) async {
    _userId = userId;
    _shouldReconnect = true;
    _reconnectTimer?.cancel();
    // A second call while a handshake is in flight used to open a duplicate
    // socket; only one connection attempt may run at a time.
    if (_connected || _connecting) return;
    _connecting = true;

    try {
      final apiUri = Uri.parse(_api.baseUrl);
      final wsScheme = apiUri.scheme == 'https' ? 'wss' : 'ws';
      // Refresh an expired JWT first: the server rejects (403) a handshake
      // with an expired token, which previously looped forever.
      final token = await _api.getFreshAccessToken();
      final wsUri = Uri(
        scheme: wsScheme,
        host: apiUri.host,
        port: apiUri.port, // always explicit: Dart reports port 0 for a portless wss:// URI
        path: '/ws/notifications/',
        queryParameters: token == null ? null : {'token': token},
      );

      final channel = WebSocketChannel.connect(wsUri);
      await channel.ready.timeout(const Duration(seconds: 10));

      // Logged out (or switched user) while the handshake was in flight.
      if (!_shouldReconnect || _userId != userId) {
        channel.sink.close();
        _connecting = false;
        return;
      }

      _channel = channel;
      _connecting = false;
      _connected = true;
      _retryAttempt = 0;
      notifyListeners();
      _connectedEvents.add(null);

      _subscription = channel.stream.listen(
        _onMessage,
        onError: (Object err) {
          debugPrint('WS Error: $err');
          _handleDrop();
        },
        onDone: _handleDrop,
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('WS Connect failed: $e');
      _connecting = false;
      _handleDrop();
    }
  }

  void _onMessage(dynamic data) {
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      final notif = AppNotification.fromJson(decoded);
      _notifications.insert(0, notif);
      _events.add(notif);

      // Show local notification only if enabled
      if (_notificationsEnabled) {
        NotificationService.showNotification(
          id: notif.id,
          title: notif.title,
          body: notif.message,
          important: isImportantFlag(notif.data['important']),
        );
      }

      notifyListeners();
    } catch (e) {
      // One malformed frame must not kill the listener.
      debugPrint('WS bad message: $e');
    }
  }

  void _handleDrop() {
    _subscription?.cancel();
    _subscription = null;
    _channel = null;
    _connected = false;
    notifyListeners();
    _scheduleReconnect();
  }

  /// Exponential backoff: 1s, 2s, 4s, 8s, 16s, then every 30s. A blip
  /// reconnects almost instantly instead of always waiting a fixed 5s.
  void _scheduleReconnect() {
    final userId = _userId;
    if (!_shouldReconnect || userId == null) return;
    _reconnectTimer?.cancel();
    final seconds = min(30, 1 << min(_retryAttempt, 5));
    _retryAttempt++;
    _reconnectTimer = Timer(Duration(seconds: seconds), () => connect(userId));
  }

  /// Phone sleep / app switch silently kills sockets. On resume, reconnect
  /// right away rather than waiting out the backoff.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _shouldReconnect &&
        !_connected &&
        _userId != null) {
      _retryAttempt = 0;
      connect(_userId!);
    }
  }

  void disconnect() {
    _shouldReconnect = false;
    _userId = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _subscription?.cancel();
    _subscription = null;
    _channel?.sink.close();
    _channel = null;
    _connected = false;
    _connecting = false;
    _retryAttempt = 0;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    disconnect();
    _events.close();
    _connectedEvents.close();
    super.dispose();
  }

  Future<void> markAsRead(int id) async {
    try {
      await _api.dio.post('/notifications/$id/read/');
      final idx = _notifications.indexWhere((n) => n.id == id);
      if (idx != -1) {
        _notifications[idx].isRead = true;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Error marking notification as read: $e');
    }
  }

  Future<void> markAllAsRead() async {
    try {
      await _api.dio.post('/notifications/mark_all_read/');
      for (var n in _notifications) {
        n.isRead = true;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Error marking all notifications as read: $e');
    }
  }
}
