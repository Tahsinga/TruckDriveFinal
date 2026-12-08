import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../core/api_client.dart';

class ChatRoomSummary {
  final String roomId;
  final String name;
  final List<String> memberNames;

  /// "ADMIN" for a chat the TruckRequest team opened with this user.
  final String type;

  bool get isAdminChat => type == 'ADMIN';

  const ChatRoomSummary({
    required this.roomId,
    required this.name,
    this.memberNames = const [],
    this.type = 'DM',
  });

  factory ChatRoomSummary.fromJson(Map<String, dynamic> json) {
    final rawMembers = (json['member'] as List?) ?? const [];
    final members = rawMembers
        .whereType<Map>()
        .map((e) => e['username']?.toString() ?? '')
        .where((name) => name.isNotEmpty)
        .toList();

    final roomId = json['roomId']?.toString() ?? '';
    final displayName = json['name']?.toString().trim().isNotEmpty == true
        ? json['name'].toString().trim()
        : (members.isNotEmpty ? members.join(', ') : 'Room $roomId');

    return ChatRoomSummary(
      roomId: roomId,
      name: displayName,
      memberNames: members,
      type: json['type']?.toString() ?? 'DM',
    );
  }
}

class StoredChatMessage {
  final String id;
  final String roomId;
  final String authorId;
  final String authorName;
  final String text;
  final DateTime createdAt;

  /// Ticks (from the server): reached the other person's app / read.
  final DateTime? deliveredAt;
  final DateTime? readAt;

  /// Deleted for everyone: shown as "This message was deleted".
  final bool deleted;

  /// Sent by the TruckRequest admin team: shown with an IMPORTANT banner.
  final bool important;

  const StoredChatMessage({
    required this.id,
    required this.roomId,
    required this.authorId,
    required this.authorName,
    required this.text,
    required this.createdAt,
    this.deliveredAt,
    this.readAt,
    this.deleted = false,
    this.important = false,
  });

  StoredChatMessage asDeleted() => StoredChatMessage(
        id: id,
        roomId: roomId,
        authorId: authorId,
        authorName: authorName,
        text: '',
        createdAt: createdAt,
        deliveredAt: deliveredAt,
        readAt: readAt,
        deleted: true,
        important: important,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'roomId': roomId,
    'authorId': authorId,
    'authorName': authorName,
    'text': text,
    'createdAt': createdAt.toUtc().toIso8601String(),
    if (deliveredAt != null) 'deliveredAt': deliveredAt!.toUtc().toIso8601String(),
    if (readAt != null) 'readAt': readAt!.toUtc().toIso8601String(),
    if (deleted) 'deleted': true,
    if (important) 'important': true,
  };

  factory StoredChatMessage.fromJson(Map<String, dynamic> json) {
    return StoredChatMessage(
      id: json['id']?.toString() ?? '',
      roomId: json['roomId']?.toString() ?? '',
      authorId: json['authorId']?.toString() ?? 'unknown',
      authorName: json['authorName']?.toString() ?? 'Unknown',
      text: json['text']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      deliveredAt: DateTime.tryParse(json['deliveredAt']?.toString() ?? '')?.toUtc(),
      readAt: DateTime.tryParse(json['readAt']?.toString() ?? '')?.toUtc(),
      deleted: json['deleted'] == true,
      important: json['important'] == true,
    );
  }
}

class MessagingService {
  MessagingService({ApiClient? apiClient})
    : _api = apiClient ?? ApiClient.instance;

  final ApiClient _api;
  static const _storage = FlutterSecureStorage();
  static const _messagesPath = '/messaging/chats';

  String _cacheKey(int userId, String roomId) => 'chat:$userId:$roomId';
  String _lastRoomKey(int userId) => 'chat:last_room:$userId';
  String _lastReadKey(int userId, String roomId) => 'chat:last_read:$userId:$roomId';
  String _unreadInitKey(int userId) => 'chat:unread_init:$userId';

  // ---- Unread counts ------------------------------------------------------
  // Each chat remembers when it was last read; messages from others after
  // that are "new", including ones that arrived while the app was closed.

  Future<void> markRead({required int userId, required String roomId, DateTime? at}) async {
    if (roomId.trim().isEmpty) return;
    await _storage.write(
      key: _lastReadKey(userId, roomId),
      value: (at ?? DateTime.now()).toUtc().toIso8601String(),
    );
  }

  /// New messages in [messages] (a chat's history) for this user.
  Future<int> countUnread({
    required int userId,
    required String roomId,
    required List<StoredChatMessage> messages,
  }) async {
    var last = DateTime.tryParse(await _storage.read(key: _lastReadKey(userId, roomId)) ?? '');
    if (last == null) {
      // The first time unread counts run, treat existing history as read so
      // old chats don't all light up. Chats seen after that count in full.
      final initialised = await _storage.read(key: _unreadInitKey(userId)) == '1';
      if (!initialised) {
        if (messages.isNotEmpty) {
          await markRead(userId: userId, roomId: roomId, at: messages.last.createdAt);
        }
        return 0;
      }
      last = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    }
    final me = '$userId';
    return messages.where((m) => m.authorId != me && m.createdAt.isAfter(last!)).length;
  }

  Future<void> markUnreadInitialised({required int userId}) =>
      _storage.write(key: _unreadInitKey(userId), value: '1');

  /// New messages across all chats (for the badge outside the chat page).
  Future<int> totalUnread({required int userId}) async {
    var total = 0;
    for (final room in await fetchRooms(userId: userId)) {
      final history = await loadMessages(userId: userId, roomId: room.roomId);
      total += await countUnread(userId: userId, roomId: room.roomId, messages: history);
    }
    await markUnreadInitialised(userId: userId);
    return total;
  }

  Future<void> saveLastActiveRoom({
    required int userId,
    required String roomId,
  }) async {
    if (roomId.trim().isEmpty) return;
    await _storage.write(key: _lastRoomKey(userId), value: roomId);
  }

  Future<String?> loadLastActiveRoom({required int userId}) async {
    return _storage.read(key: _lastRoomKey(userId));
  }

  Future<List<ChatRoomSummary>> fetchRooms({required int userId}) async {
    try {
      final response = await _api.dio.get('/messaging/users/$userId/chats');
      final rawList = response.data is List
          ? response.data as List
          : (response.data['results'] as List? ?? const []);

      return rawList
          .whereType<Map>()
          .map((e) => ChatRoomSummary.fromJson(e.cast<String, dynamic>()))
          .where((room) => room.roomId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<StoredChatMessage>> loadMessages({
    required int userId,
    required String roomId,
  }) async {
    final local = await _loadLocal(userId: userId, roomId: roomId);

    List<StoredChatMessage> remote = const [];
    try {
      final response = await _api.dio.get('$_messagesPath/$roomId/messages');
      remote = _parseRemoteMessages(response.data, roomId);
    } catch (_) {
      // Fall back to local cache when API is unavailable or endpoint is missing.
    }

    if (remote.isNotEmpty) {
      final merged = _dedupeById([...local, ...remote]);
      await _saveLocal(userId: userId, roomId: roomId, messages: merged);
      return merged;
    }

    return local;
  }

  List<StoredChatMessage> _parseRemoteMessages(dynamic payload, String roomId) {
    final rawList = payload is List
        ? payload
        : (payload['results'] as List? ?? const []);

    return rawList
        .whereType<Map>()
        .map((e) => _fromApiMap(e.cast<String, dynamic>(), roomId))
        .where((m) => m.text.isNotEmpty || m.deleted)
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// Delete messages "for me" (hidden on my side only) or "for everyone"
  /// (my own messages; both sides see "This message was deleted").
  /// Returns false if the server refused.
  Future<bool> deleteMessages({
    required int userId,
    required String roomId,
    required List<String> keys,
    required bool forEveryone,
  }) async {
    try {
      await _api.dio.post(
        '$_messagesPath/$roomId/delete',
        data: {'keys': keys, 'scope': forEveryone ? 'everyone' : 'me'},
      );
    } catch (_) {
      return false;
    }
    final wanted = keys.toSet();
    final local = await _loadLocal(userId: userId, roomId: roomId);
    final next = forEveryone
        ? [for (final m in local) wanted.contains(m.id) ? m.asDeleted() : m]
        : local.where((m) => !wanted.contains(m.id)).toList();
    await _saveLocal(userId: userId, roomId: roomId, messages: next);
    return true;
  }

  /// The other person deleted messages for everyone.
  Future<void> markDeletedLocally({
    required int userId,
    required String roomId,
    required List<String> keys,
  }) async {
    final wanted = keys.toSet();
    final local = await _loadLocal(userId: userId, roomId: roomId);
    await _saveLocal(
      userId: userId,
      roomId: roomId,
      messages: [for (final m in local) wanted.contains(m.id) ? m.asDeleted() : m],
    );
  }

  Future<void> persistOutgoing({
    required int userId,
    required String roomId,
    required StoredChatMessage message,
  }) async {
    await _appendLocal(userId: userId, roomId: roomId, message: message);
  }

  Future<void> persistIncoming({
    required int userId,
    required String roomId,
    required StoredChatMessage message,
  }) async {
    await _appendLocal(userId: userId, roomId: roomId, message: message);
  }

  StoredChatMessage _fromApiMap(Map<String, dynamic> map, String roomId) {
    final authorName =
        map['username']?.toString() ??
        map['author_name']?.toString() ??
        map['author_username']?.toString() ??
        'Unknown';

    // "key" is the id the sender's app gave the message, so the server copy
    // replaces the local one instead of showing it twice.
    final key = map['key']?.toString();
    final clientId = map['client_id']?.toString();
    return StoredChatMessage(
      id: (key != null && key.isNotEmpty)
          ? key
          : (clientId != null && clientId.isNotEmpty)
              ? clientId
              : map['id']?.toString() ?? map['client_message_id']?.toString() ?? '',
      roomId: map['room_id']?.toString() ?? roomId,
      authorId:
          map['user']?.toString() ?? map['author_id']?.toString() ?? 'unknown',
      authorName: authorName,
      text: map['message']?.toString() ?? map['text']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      deliveredAt: DateTime.tryParse(map['delivered_at']?.toString() ?? '')?.toUtc(),
      readAt: DateTime.tryParse(map['read_at']?.toString() ?? '')?.toUtc(),
      deleted: map['deleted_at'] != null,
      important: map['is_important'] == true,
    );
  }

  Future<List<StoredChatMessage>> _loadLocal({
    required int userId,
    required String roomId,
  }) async {
    final raw = await _storage.read(key: _cacheKey(userId, roomId));
    if (raw == null || raw.isEmpty) return const [];

    try {
      final parsed = jsonDecode(raw);
      if (parsed is! List) return const [];
      return parsed
          .whereType<Map>()
          .map((e) => StoredChatMessage.fromJson(e.cast<String, dynamic>()))
          .where((m) => m.id.isNotEmpty && (m.text.isNotEmpty || m.deleted))
          .toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    } catch (_) {
      return const [];
    }
  }

  Future<void> _appendLocal({
    required int userId,
    required String roomId,
    required StoredChatMessage message,
  }) async {
    final list = await _loadLocal(userId: userId, roomId: roomId);
    final next = _dedupeById([...list, message]);
    await _saveLocal(userId: userId, roomId: roomId, messages: next);
  }

  Future<void> _saveLocal({
    required int userId,
    required String roomId,
    required List<StoredChatMessage> messages,
  }) async {
    final capped = [...messages]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final trimmed = capped.length > 200
        ? capped.sublist(capped.length - 200)
        : capped;
    final raw = jsonEncode(trimmed.map((m) => m.toJson()).toList());
    await _storage.write(key: _cacheKey(userId, roomId), value: raw);
  }

  List<StoredChatMessage> _dedupeById(List<StoredChatMessage> source) {
    final byId = <String, StoredChatMessage>{};
    for (final msg in source) {
      if (msg.id.isEmpty) continue;
      byId[msg.id] = msg;
    }
    final values = byId.values.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return values;
  }
}
