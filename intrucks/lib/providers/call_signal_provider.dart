import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/api_client.dart';

class IncomingCallInvite {
  final int fromUserId;
  final String fromUserName;
  final String? callId;
  final String callType;
  final String roomId;

  const IncomingCallInvite({
    required this.fromUserId,
    required this.fromUserName,
    required this.callId,
    required this.callType,
    required this.roomId,
  });

  String get key => '${callId ?? roomId}:$fromUserId';
}

class CallSignalProvider extends ChangeNotifier {
  final _api = ApiClient.instance;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;

  bool _connected = false;
  int? _userId;
  IncomingCallInvite? _pendingInvite;

  bool get isConnected => _connected;
  IncomingCallInvite? get pendingInvite => _pendingInvite;

  Future<void> connect(int userId) async {
    if (_connected && _userId == userId) return;

    await disconnect();
    _userId = userId;

    final apiUri = Uri.parse(_api.baseUrl);
    final wsScheme = apiUri.scheme == 'https' ? 'wss' : 'ws';
    final token = await _api.getFreshAccessToken();

    final wsUri = Uri(
      scheme: wsScheme,
      host: apiUri.host,
      port: apiUri.port, // always explicit: Dart reports port 0 for a portless wss:// URI
      path: '/ws/users/$userId/call/',
      queryParameters: token == null ? null : {'token': token},
    );

    try {
      final channel = WebSocketChannel.connect(wsUri);
      // Await the handshake so a failed connect lands in the catch below
      // instead of surfacing as an "Unhandled Exception", and so we only
      // report connected once the server actually accepted us.
      await channel.ready.timeout(const Duration(seconds: 10));
      if (_userId != userId) {
        channel.sink.close();
        return;
      }
      _channel = channel;
      _connected = true;
      notifyListeners();

      _subscription = channel.stream.listen(
        _onData,
        onDone: _onClosed,
        onError: (_) => _onClosed(),
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('Call signal WS connect failed: $e');
      _onClosed(); // marks disconnected and schedules the 3s retry
    }
  }

  Future<void> disconnect() async {
    await _subscription?.cancel();
    _subscription = null;

    await _channel?.sink.close();
    _channel = null;

    _connected = false;
    _userId = null;
    _pendingInvite = null;
    notifyListeners();
  }

  Future<void> rejectInvite(IncomingCallInvite invite) async {
    _sendSignal(
      action: 'call_reject',
      targetUserId: invite.fromUserId,
      callId: invite.callId,
      roomId: invite.roomId,
      callType: invite.callType,
    );
    clearPendingInvite(invite.key);
  }

  void clearPendingInvite(String inviteKey) {
    if (_pendingInvite?.key != inviteKey) return;
    _pendingInvite = null;
    notifyListeners();
  }

  void _onData(dynamic raw) {
    final data = raw is String ? raw : raw.toString();
    Map<String, dynamic> decoded;
    try {
      final parsed = jsonDecode(data);
      if (parsed is! Map<String, dynamic>) return;
      decoded = parsed;
    } catch (_) {
      return;
    }

    final action = decoded['action']?.toString();
    if (action == null || action == 'ack' || action == 'presence') return;

    if (action == 'call_invite') {
      final fromUserId = int.tryParse((decoded['fromUserId'] ?? '').toString());
      if (fromUserId == null) return;

      final rawName = decoded['fromUserName']?.toString().trim();
      final invite = IncomingCallInvite(
        fromUserId: fromUserId,
        fromUserName: (rawName == null || rawName.isEmpty)
            ? 'User #$fromUserId'
            : rawName,
        callId: decoded['callId']?.toString(),
        callType: (decoded['callType'] ?? 'audio').toString(),
        roomId: (decoded['roomId'] ?? '').toString(),
      );
      _pendingInvite = invite;
      notifyListeners();
      return;
    }

    // The caller hung up (or the call ended elsewhere) before it was
    // answered: drop the invite so the Answer/Decline popup closes.
    if (action == 'call_end' || action == 'call_reject') {
      final pending = _pendingInvite;
      if (pending == null) return;
      final from = int.tryParse((decoded['fromUserId'] ?? '').toString());
      final callId = decoded['callId']?.toString();
      final sameCall = from == pending.fromUserId &&
          (callId == null || pending.callId == null || callId == pending.callId);
      if (sameCall) {
        _pendingInvite = null;
        notifyListeners();
      }
    }
  }

  void _onClosed() {
    _connected = false;
    notifyListeners();
    final uid = _userId;
    if (uid == null) return;
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (_userId == uid && !_connected) {
        connect(uid);
      }
    });
  }

  void _sendSignal({
    required String action,
    required int targetUserId,
    required String? callId,
    required String roomId,
    required String callType,
  }) {
    final payload = {
      'action': action,
      'roomId': roomId,
      'targetUserId': targetUserId,
      'callId': callId,
      'callType': callType,
      'meta': <String, dynamic>{},
    };
    _channel?.sink.add(jsonEncode(payload));
  }
}
