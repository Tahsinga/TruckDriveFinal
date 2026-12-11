import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
// Only DateFormat: intl's own TextDirection would hide Flutter's.
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import '../services/messaging_service.dart';
import '../widgets/initials_avatar.dart';
import '../widgets/map_truck.dart';

// Chat palette (dark).
const _chatBg = AppTheme.darkBg;
const _outgoing = Color(0xFF2A5516);
const _incoming = AppTheme.darkSurfaceHigh;
const _accent = AppTheme.lime;
const _timeOut = Color(0xFFCBDDBF);
const _timeIn = Color(0xFF9CA495);

/// Total new chat messages, for badges outside the chat page (Profile ▸
/// Messages). Updated by the chat page, and by [refreshChatUnreadTotal].
final ValueNotifier<int> chatUnreadTotal = ValueNotifier<int>(0);

/// Recount new messages across all chats (e.g. when Home opens).
Future<void> refreshChatUnreadTotal(int userId) async {
  try {
    chatUnreadTotal.value = await MessagingService().totalUnread(
      userId: userId,
    );
  } catch (_) {}
}

/// Messaging: a chat list, and a conversation view with message bubbles,
/// day separators, sent ticks and "typing…". On a phone you go list → chat
/// (back returns to the list); on wide screens both show side by side.
class Basic extends StatefulWidget {
  final String? preferredRoomId;
  final String? preferredRoomName;

  const Basic({super.key, this.preferredRoomId, this.preferredRoomName});

  @override
  BasicState createState() => BasicState();
}

/// Ticks on my own messages: 🕒 waiting, ✓ sent, ✓✓ delivered, blue ✓✓ read.
enum _Tick { pending, sent, delivered, read }

_Tick _maxTick(_Tick a, _Tick b) => a.index >= b.index ? a : b;

class _Msg {
  final String id;
  final String authorId;
  final String text;
  final DateTime createdAt;
  final _Tick tick;

  /// Deleted for everyone: shows a placeholder instead of the text.
  final bool deleted;

  /// From the innTruck admin team: shown with an IMPORTANT banner.
  final bool important;

  const _Msg({
    required this.id,
    required this.authorId,
    required this.text,
    required this.createdAt,
    this.tick = _Tick.sent,
    this.deleted = false,
    this.important = false,
  });

  _Msg withTick(_Tick t) => _Msg(
    id: id,
    authorId: authorId,
    text: text,
    createdAt: createdAt,
    tick: t,
    deleted: deleted,
    important: important,
  );

  _Msg asDeleted() => _Msg(
    id: id,
    authorId: authorId,
    text: '',
    createdAt: createdAt,
    tick: tick,
    deleted: true,
    important: important,
  );
}

const _deletedByMe = 'You deleted this message';
const _deletedByThem = 'This message was deleted';

class BasicState extends State<Basic> {
  final _messagingService = MessagingService();
  final _searchController = TextEditingController();
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  final _inputFocus = FocusNode();
  final _uuid = const Uuid();
  final Map<String, String> _userNames = {};
  final Set<String> _seenMessageIds = {};

  /// Messages of the open chat, oldest first.
  List<_Msg> _messages = [];
  List<_RoomItem> _rooms = const [];
  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSubscription;
  bool _connected = false;
  bool _loadingRooms = false;
  String? _activeRoomId;
  String _searchQuery = '';
  bool _isDisposed = false;
  bool _hasText = false;

  /// Messages picked with a long-press (for delete / copy).
  final Set<String> _selected = {};
  bool get _selecting => _selected.isNotEmpty;

  // "typing…": who's typing in which room, cleared after a few seconds.
  final Map<String, String> _typingInRoom = {};
  final Map<String, Timer> _typingTimers = {};
  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _connectSocket();
      await _loadRooms();
    });
    _searchController.addListener(() {
      if (!mounted) return;
      setState(
        () => _searchQuery = _searchController.text.trim().toLowerCase(),
      );
    });
    _inputController.addListener(() {
      final has = _inputController.text.trim().isNotEmpty;
      if (has != _hasText && mounted) setState(() => _hasText = has);
      if (has) _sendTyping();
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _searchController.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    _inputFocus.dispose();
    for (final t in _typingTimers.values) {
      t.cancel();
    }
    _socketSubscription?.cancel();
    _channel?.sink.close();
    super.dispose();
  }

  String get _myId => '${context.read<AuthProvider>().user?.id ?? 'guest'}';

  // ---- Connection & data ----------------------------------------------------

  Future<void> _connectSocket() async {
    if (!mounted || _isDisposed) return;
    final user = context.read<AuthProvider>().user;
    if (user == null) return;

    try {
      // The chat consumer rejects anonymous sockets (close 4003).
      final token = await ApiClient.instance.getFreshAccessToken();
      final wsUri = _buildWsUri(user.id, token);

      await _socketSubscription?.cancel();
      _socketSubscription = null;
      _channel?.sink.close();

      final channel = WebSocketChannel.connect(wsUri);
      await channel.ready.timeout(const Duration(seconds: 10));
      if (!mounted || _isDisposed) {
        channel.sink.close();
        return;
      }
      setState(() {
        _channel = channel;
        _connected = true;
      });
      _socketSubscription = channel.stream.listen(
        _onSocketData,
        onError: (_) {
          if (mounted && !_isDisposed) setState(() => _connected = false);
        },
        onDone: () {
          if (mounted && !_isDisposed) setState(() => _connected = false);
        },
      );
    } catch (_) {
      if (mounted && !_isDisposed) setState(() => _connected = false);
    }
    await _loadHistoryIfPossible();
    _resendPending();
  }

  Uri _buildWsUri(int userId, String? token) {
    final apiUri = Uri.parse(ApiClient.instance.baseUrl);
    return Uri(
      scheme: apiUri.scheme == 'https' ? 'wss' : 'ws',
      host: apiUri.host,
      port: apiUri
          .port, // always explicit: Dart reports port 0 for a portless wss:// URI
      path: '/ws/users/$userId/chat/',
      queryParameters: token == null ? null : {'token': token},
    );
  }

  Future<void> _loadRooms() async {
    if (!mounted || _isDisposed) return;
    final user = context.read<AuthProvider>().user;
    if (user == null) return;

    setState(() => _loadingRooms = true);
    final rooms = await _messagingService.fetchRooms(userId: user.id);
    final mapped = rooms
        .map(
          (room) => _RoomItem(
            roomId: room.roomId,
            name: room.name,
            // The other people in the chat (not me) name the conversation;
            // the admin team's chat is the pinned "innTruck Support".
            support: room.isAdminChat,
            people: room.isAdminChat
                ? const []
                : room.memberNames.where((n) => n != user.username).toList(),
            subtitle: '',
          ),
        )
        .toList();
    if (!mounted || _isDisposed) return;
    setState(() {
      _rooms = mapped;
      _loadingRooms = false;
    });

    // Fill in each chat's last message and how many messages are new.
    for (final r in mapped) {
      final history = await _messagingService.loadMessages(
        userId: user.id,
        roomId: r.roomId,
      );
      final unread = r.roomId == _activeRoomId
          ? 0
          : await _messagingService.countUnread(
              userId: user.id,
              roomId: r.roomId,
              messages: history,
            );
      if (!mounted || _isDisposed || history.isEmpty) continue;
      _updateRoom(
        r.roomId,
        (room) => room.copyWith(
          subtitle: history.last.deleted
              ? (history.last.authorId == '${user.id}'
                    ? _deletedByMe
                    : _deletedByThem)
              : history.last.text,
          lastFromMe: history.last.authorId == '${user.id}',
          lastTick: history.last.readAt != null
              ? _Tick.read
              : (history.last.deliveredAt != null
                    ? _Tick.delivered
                    : _Tick.sent),
          updatedAt: history.last.createdAt,
          unreadCount: unread,
        ),
      );
    }
    await _messagingService.markUnreadInitialised(userId: user.id);
    _sortRooms();

    // Open a chat straight away only when one was asked for (e.g. from a
    // trip); otherwise phones start on the chat list, like a messenger.
    String? preferred = widget.preferredRoomId;
    if (preferred != null && !mapped.any((r) => r.roomId == preferred)) {
      preferred = null;
    }
    if (preferred == null &&
        (widget.preferredRoomName?.trim().isNotEmpty ?? false)) {
      final target = widget.preferredRoomName!.trim().toLowerCase();
      for (final r in mapped) {
        if (r.name.trim().toLowerCase() == target) {
          preferred = r.roomId;
          break;
        }
      }
    }
    if (preferred != null && _activeRoomId == null) await _openRoom(preferred);
  }

  Future<void> _loadHistoryIfPossible() async {
    if (!mounted || _isDisposed) return;
    final user = context.read<AuthProvider>().user;
    final roomId = _activeRoomId;
    if (user == null || roomId == null || roomId.isEmpty) return;

    final history = await _messagingService.loadMessages(
      userId: user.id,
      roomId: roomId,
    );
    if (!mounted || _isDisposed || roomId != _activeRoomId) return;
    for (final item in history) {
      _userNames[item.authorId] = item.authorName;
      _addMessage(
        _Msg(
          id: item.id,
          authorId: item.authorId,
          createdAt: item.createdAt,
          text: item.text,
          tick: item.readAt != null
              ? _Tick.read
              : (item.deliveredAt != null ? _Tick.delivered : _Tick.sent),
          deleted: item.deleted,
          important: item.important,
        ),
        scroll: false,
      );
    }
    // We're looking at this chat: their messages are now read.
    _sendReceipt('read', roomId);
  }

  /// Tell the other side their messages reached us ("delivered") or that
  /// we've seen them ("read"). No keys = everything in the room.
  void _sendReceipt(String status, String roomId, {List<String>? keys}) {
    if (!_connected || _channel == null) return;
    _channel!.sink.add(
      jsonEncode({'action': status, 'roomId': roomId, 'keys': ?keys}),
    );
  }

  /// Apply ticks the server sent for my messages.
  void _applyReceipt(String roomId, _Tick tick, List<String> keys) {
    final wanted = keys.toSet();
    if (roomId == _activeRoomId) {
      setState(() {
        _messages = [
          for (final m in _messages)
            wanted.contains(m.id) && m.authorId == _myId
                ? m.withTick(_maxTick(m.tick, tick))
                : m,
        ];
      });
    }
    // The chat list shows the tick of my last message.
    _updateRoom(
      roomId,
      (r) =>
          r.lastFromMe ? r.copyWith(lastTick: _maxTick(r.lastTick, tick)) : r,
    );
  }

  /// Messages written while offline go out once we're connected again.
  void _resendPending() {
    if (!mounted || _isDisposed) return; // left the screen while connecting
    final roomId = _activeRoomId;
    final user = context.read<AuthProvider>().user;
    if (roomId == null || user == null || !_connected || _channel == null) {
      return;
    }
    var any = false;
    final next = <_Msg>[];
    for (final m in _messages) {
      if (m.authorId == _myId && m.tick == _Tick.pending) {
        _channel!.sink.add(
          jsonEncode({
            'action': 'message',
            'roomId': roomId,
            'user': user.id,
            'username': user.username,
            'message': m.text,
            'clientMessageId': m.id,
          }),
        );
        next.add(m.withTick(_Tick.sent));
        any = true;
      } else {
        next.add(m);
      }
    }
    if (any) setState(() => _messages = next);
  }

  Future<void> _openRoom(String roomId) async {
    if (!mounted || _isDisposed) return;
    final user = context.read<AuthProvider>().user;
    _seenMessageIds.clear();
    setState(() {
      _activeRoomId = roomId;
      _messages = [];
      _selected.clear();
    });
    _updateRoom(roomId, (r) => r.copyWith(unreadCount: 0));
    _publishUnread();
    if (user != null) {
      await _messagingService.saveLastActiveRoom(
        userId: user.id,
        roomId: roomId,
      );
      await _messagingService.markRead(userId: user.id, roomId: roomId);
    }
    await _loadHistoryIfPossible();
  }

  void _closeRoom() {
    _inputFocus.unfocus();
    final user = context.read<AuthProvider>().user;
    final roomId = _activeRoomId;
    if (user != null && roomId != null) {
      _messagingService.markRead(userId: user.id, roomId: roomId);
    }
    setState(() {
      _activeRoomId = null;
      _selected.clear();
    });
  }

  void _onSocketData(dynamic raw) {
    if (!mounted || _isDisposed) return;
    Map<String, dynamic> decoded;
    try {
      final parsed = jsonDecode(raw is String ? raw : raw.toString());
      if (parsed is! Map<String, dynamic>) return;
      decoded = parsed;
    } catch (_) {
      return;
    }

    final action = decoded['action']?.toString();
    final roomId = decoded['roomId']?.toString();

    if (action == 'room_added') {
      // e.g. the admin team just opened a chat with us: show it in the list.
      _loadRooms();
      return;
    }
    if (action == 'typing') {
      final who = decoded['user']?.toString();
      if (roomId == null || who == null || who == _myId) return;
      _showTyping(roomId, decoded['username']?.toString() ?? 'Someone');
      return;
    }
    if (action == 'sent') {
      // Server saved my message: at least one tick.
      final key = (decoded['clientMessageId'] ?? decoded['id'])?.toString();
      if (roomId != null && key != null) {
        _applyReceipt(roomId, _Tick.sent, [key]);
      }
      return;
    }
    if (action == 'receipt') {
      if (roomId == null || decoded['by']?.toString() == _myId) return;
      final keys = (decoded['keys'] as List? ?? const [])
          .map((k) => '$k')
          .toList();
      final tick = decoded['status'] == 'read' ? _Tick.read : _Tick.delivered;
      if (keys.isNotEmpty) _applyReceipt(roomId, tick, keys);
      return;
    }
    if (action == 'deleted') {
      final keys = (decoded['keys'] as List? ?? const [])
          .map((k) => '$k')
          .toList();
      if (roomId == null || keys.isEmpty) return;
      _applyDeleted(roomId, keys);
      final user = context.read<AuthProvider>().user;
      if (user != null) {
        _messagingService.markDeletedLocally(
          userId: user.id,
          roomId: roomId,
          keys: keys,
        );
      }
      return;
    }
    if (action != 'message') return;

    final text = decoded['message']?.toString();
    if (text == null || text.isEmpty) return;
    final authorId = decoded['user']?.toString() ?? 'server';
    final authorName = decoded['username']?.toString();
    if (authorName != null && authorName.isNotEmpty) {
      _userNames[authorId] = authorName;
    }
    if (roomId != null) _clearTyping(roomId);

    final msg = _Msg(
      id:
          decoded['id']?.toString() ??
          decoded['clientMessageId']?.toString() ??
          _uuid.v4(),
      authorId: authorId,
      createdAt:
          DateTime.tryParse(decoded['createdAt']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      text: text,
      important: decoded['important'] == true,
    );

    final isActive = roomId != null && roomId == _activeRoomId;
    // A chat we don't list yet: refresh so it gets its real name.
    final unknownRoom = roomId != null && !_rooms.any((r) => r.roomId == roomId);
    // Let the sender know: read if this chat is open, else delivered.
    if (roomId != null && authorId != _myId) {
      _sendReceipt(isActive ? 'read' : 'delivered', roomId, keys: [msg.id]);
    }
    _upsertRoomPreview(
      roomId: roomId ?? 'unknown',
      latestText: msg.text,
      fromMe: authorId == _myId,
      updatedAt: msg.createdAt,
      bumpUnread: !isActive,
    );
    if (unknownRoom) _loadRooms();
    if (!isActive) return;
    _addMessage(msg);

    final user = context.read<AuthProvider>().user;
    if (user != null) {
      _messagingService.markRead(userId: user.id, roomId: roomId);
      _messagingService.persistIncoming(
        userId: user.id,
        roomId: roomId,
        message: StoredChatMessage(
          id: msg.id,
          roomId: roomId,
          authorId: msg.authorId,
          authorName: _userNames[msg.authorId] ?? 'User ${msg.authorId}',
          text: msg.text,
          createdAt: msg.createdAt,
          important: msg.important,
        ),
      );
    }
  }

  Future<void> _send() async {
    final user = context.read<AuthProvider>().user;
    final roomId = _activeRoomId;
    final text = _inputController.text.trim();
    if (user == null || roomId == null || text.isEmpty) return;

    HapticFeedback.lightImpact();
    _inputController.clear();
    final live = _connected && _channel != null;
    final msg = _Msg(
      id: _uuid.v4(),
      authorId: '${user.id}',
      createdAt: DateTime.now().toUtc(),
      text: text,
      tick: live ? _Tick.sent : _Tick.pending,
    );
    _userNames['${user.id}'] = user.username;
    _addMessage(msg);
    _upsertRoomPreview(
      roomId: roomId,
      latestText: text,
      fromMe: true,
      updatedAt: msg.createdAt,
      bumpUnread: false,
    );

    if (live) {
      _channel!.sink.add(
        jsonEncode({
          'action': 'message',
          'roomId': roomId,
          'user': user.id,
          'username': user.username,
          'message': text,
          'clientMessageId': msg.id,
        }),
      );
    }
    await _messagingService.persistOutgoing(
      userId: user.id,
      roomId: roomId,
      message: StoredChatMessage(
        id: msg.id,
        roomId: roomId,
        authorId: msg.authorId,
        authorName: user.username,
        text: text,
        createdAt: msg.createdAt,
      ),
    );
  }

  void _toggleSelect(_Msg m) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_selected.remove(m.id)) _selected.add(m.id);
    });
  }

  void _applyDeleted(String roomId, List<String> keys) {
    final wanted = keys.toSet();
    if (roomId == _activeRoomId) {
      setState(() {
        _messages = [
          for (final m in _messages) wanted.contains(m.id) ? m.asDeleted() : m,
        ];
        _selected.removeAll(wanted);
      });
    }
    _refreshPreview(roomId);
  }

  /// After deleting, the chat list shows whatever is now the last message.
  void _refreshPreview(String roomId) {
    if (roomId != _activeRoomId) return;
    final last = _messages.isEmpty ? null : _messages.last;
    _updateRoom(
      roomId,
      (r) => r.copyWith(
        subtitle: last == null
            ? ''
            : last.deleted
            ? (last.authorId == _myId ? _deletedByMe : _deletedByThem)
            : last.text,
        lastFromMe: last?.authorId == _myId,
      ),
    );
  }

  void _copySelected() {
    final text = _messages
        .where((m) => _selected.contains(m.id) && !m.deleted)
        .map((m) => m.text)
        .join('\n');
    if (text.isEmpty) return;
    Clipboard.setData(ClipboardData(text: text));
    setState(() => _selected.clear());
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)),
    );
  }

  Future<void> _deleteSelected() async {
    final roomId = _activeRoomId;
    final user = context.read<AuthProvider>().user;
    if (roomId == null || user == null || _selected.isEmpty) return;

    final picked = _messages.where((m) => _selected.contains(m.id)).toList();
    final n = picked.length;
    // "For everyone" only when every picked message is mine and not
    // already deleted.
    final canEveryone = picked.every((m) => m.authorId == _myId && !m.deleted);

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.darkSurfaceHigh,
        title: Text(
          n == 1 ? 'Delete message?' : 'Delete $n messages?',
          style: const TextStyle(color: Colors.white, fontSize: 18),
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actionsOverflowButtonSpacing: 4,
        actions: [
          if (canEveryone)
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'everyone'),
              style: TextButton.styleFrom(foregroundColor: _accent),
              child: const Text('Delete for everyone'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'me'),
            style: TextButton.styleFrom(foregroundColor: _accent),
            child: const Text('Delete for me'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;

    final keys = picked.map((m) => m.id).toList();
    final everyone = choice == 'everyone';
    final previous = _messages;
    // Update straight away; undo if the server says no.
    setState(() {
      _messages = everyone
          ? [for (final m in _messages) keys.contains(m.id) ? m.asDeleted() : m]
          : _messages.where((m) => !keys.contains(m.id)).toList();
      _selected.clear();
    });
    if (!everyone) _seenMessageIds.removeAll(keys);
    _refreshPreview(roomId);

    final ok = await _messagingService.deleteMessages(
      userId: user.id,
      roomId: roomId,
      keys: keys,
      forEveryone: everyone,
    );
    if (!ok && mounted) {
      setState(() => _messages = previous);
      _refreshPreview(roomId);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Couldn't delete. Check your connection."),
        ),
      );
    }
  }

  /// Tell the other side we're typing (at most every 3 seconds).
  void _sendTyping() {
    final roomId = _activeRoomId;
    final user = context.read<AuthProvider>().user;
    if (!_connected || _channel == null || roomId == null || user == null) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastTypingSent) < const Duration(seconds: 3)) return;
    _lastTypingSent = now;
    _channel!.sink.add(
      jsonEncode({
        'action': 'typing',
        'roomId': roomId,
        'user': user.id,
        'username': user.username,
      }),
    );
  }

  void _showTyping(String roomId, String name) {
    _typingTimers[roomId]?.cancel();
    setState(() => _typingInRoom[roomId] = name);
    _typingTimers[roomId] = Timer(
      const Duration(seconds: 4),
      () => _clearTyping(roomId),
    );
  }

  void _clearTyping(String roomId) {
    _typingTimers.remove(roomId)?.cancel();
    if (mounted && _typingInRoom.containsKey(roomId)) {
      setState(() => _typingInRoom.remove(roomId));
    }
  }

  void _addMessage(_Msg m, {bool scroll = true}) {
    if (!mounted || _isDisposed || _seenMessageIds.contains(m.id)) return;
    _seenMessageIds.add(m.id);
    setState(() {
      _messages = [..._messages, m]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    });
    if (scroll) {
      // The list is reversed: offset 0 is the newest message.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  void _updateRoom(String roomId, _RoomItem Function(_RoomItem) change) {
    if (!mounted) return;
    setState(() {
      _rooms = [for (final r in _rooms) r.roomId == roomId ? change(r) : r];
    });
  }

  void _sortRooms() {
    if (!mounted) return;
    _publishUnread();
    setState(() {
      _rooms = [..._rooms]
        ..sort((a, b) {
          // innTruck Support is pinned to the top.
          if (a.support != b.support) return a.support ? -1 : 1;
          // Then chats with new messages.
          final ua = a.unreadCount > 0, ub = b.unreadCount > 0;
          if (ua != ub) return ua ? -1 : 1;
          final ta = a.updatedAt, tb = b.updatedAt;
          if (ta == null && tb == null) return 0;
          if (ta == null) return 1;
          if (tb == null) return -1;
          return tb.compareTo(ta);
        });
    });
  }

  void _upsertRoomPreview({
    required String roomId,
    required String latestText,
    required bool fromMe,
    required DateTime updatedAt,
    required bool bumpUnread,
  }) {
    if (!mounted || _isDisposed || roomId.isEmpty || roomId == 'unknown') {
      return;
    }
    final idx = _rooms.indexWhere((r) => r.roomId == roomId);
    final current = idx == -1
        ? _RoomItem(
            roomId: roomId,
            name: 'Chat',
            people: const [],
            subtitle: '',
          )
        : _rooms[idx];
    final updated = current.copyWith(
      subtitle: latestText,
      lastFromMe: fromMe,
      lastTick: fromMe ? _Tick.sent : null,
      updatedAt: updatedAt,
      unreadCount: bumpUnread ? current.unreadCount + 1 : current.unreadCount,
    );
    final next = [..._rooms];
    if (idx != -1) next.removeAt(idx);
    // Newest chat goes first, but below the pinned Support chat.
    final firstUnpinned = updated.support ? 0 : next.indexWhere((r) => !r.support);
    next.insert(firstUnpinned == -1 ? next.length : firstUnpinned, updated);
    setState(() => _rooms = next);
    _sortRooms();
  }

  int get _totalUnread => _rooms.fold(0, (sum, r) => sum + r.unreadCount);

  /// Share the total with badges elsewhere (after this frame, so listeners
  /// aren't rebuilt mid-build).
  void _publishUnread() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isDisposed) chatUnreadTotal.value = _totalUnread;
    });
  }

  // ---- Formatting -------------------------------------------------------

  String _clock(DateTime d) => DateFormat('HH:mm').format(d.toLocal());

  /// Chat list time: "14:05" today, "Yesterday", weekday this week, else date.
  String _listTime(DateTime? d) {
    if (d == null) return '';
    final l = d.toLocal();
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(l.year, l.month, l.day)).inDays;
    if (days == 0) return _clock(d);
    if (days == 1) return 'Yesterday';
    if (days < 7) return DateFormat('EEEE').format(l);
    return DateFormat('dd/MM/yyyy').format(l);
  }

  /// Day separator label inside a chat.
  String _dayLabel(DateTime d) {
    final l = d.toLocal();
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(l.year, l.month, l.day)).inDays;
    if (days == 0) return 'Today';
    if (days == 1) return 'Yesterday';
    if (days < 7) return DateFormat('EEEE').format(l);
    return DateFormat('d MMMM yyyy').format(l);
  }

  bool _sameDay(DateTime a, DateTime b) {
    final x = a.toLocal(), y = b.toLocal();
    return x.year == y.year && x.month == y.month && x.day == y.day;
  }

  _RoomItem? get _activeRoom {
    for (final r in _rooms) {
      if (r.roomId == _activeRoomId) return r;
    }
    return null;
  }

  List<_RoomItem> get _filteredRooms {
    if (_searchQuery.isEmpty) return _rooms;
    return _rooms
        .where(
          (r) =>
              r.title.toLowerCase().contains(_searchQuery) ||
              r.name.toLowerCase().contains(_searchQuery) ||
              r.subtitle.toLowerCase().contains(_searchQuery),
        )
        .toList();
  }

  // ---- Build --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final wide = c.maxWidth >= 900;
        if (wide) {
          return Scaffold(
            backgroundColor: AppTheme.darkBg,
            body: Row(
              children: [
                SizedBox(width: 380, child: _chatList(showBack: true)),
                const VerticalDivider(width: 1, color: AppTheme.darkBorder),
                Expanded(
                  child: _activeRoomId == null
                      ? _emptyConversation()
                      : _conversation(showBack: false),
                ),
              ],
            ),
          );
        }
        return PopScope(
          // Back from a chat returns to the list instead of leaving.
          canPop: _activeRoomId == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _activeRoomId != null) _closeRoom();
          },
          child: _activeRoomId == null
              ? _chatList(showBack: true)
              : _conversation(showBack: true),
        );
      },
    );
  }

  // ---- Chat list ----------------------------------------------------------

  Widget _chatList({required bool showBack}) {
    final rooms = _filteredRooms;
    return Scaffold(
      backgroundColor: AppTheme.darkBg,
      appBar: AppBar(
        backgroundColor: AppTheme.darkSurface,
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: showBack,
        titleSpacing: showBack ? 0 : 16,
        title: Row(
          children: [
            const Text(
              'Chats',
              style: TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_totalUnread > 0) ...[
              const SizedBox(width: 10),
              _CountBadge(count: _totalUnread),
            ],
          ],
        ),
        actions: [
          _ConnectionDot(connected: _connected),
          IconButton(
            tooltip: 'Refresh',
            onPressed: () async {
              await _connectSocket();
              await _loadRooms();
            },
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: AppTheme.darkSurface,
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: TextField(
              controller: _searchController,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Search',
                hintStyle: const TextStyle(color: Colors.white54),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: Colors.white54,
                ),
                suffixIcon: _searchQuery.isEmpty
                    ? null
                    : IconButton(
                        onPressed: _searchController.clear,
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white54,
                        ),
                      ),
                filled: true,
                fillColor: AppTheme.darkSurfaceHigh,
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: const BorderSide(color: _accent),
                ),
              ),
            ),
          ),
          if (_loadingRooms)
            const LinearProgressIndicator(
              minHeight: 2,
              color: _accent,
              backgroundColor: Colors.transparent,
            ),
          Expanded(
            child: rooms.isEmpty
                ? _emptyList()
                : ListView.builder(
                    itemCount: rooms.length,
                    itemBuilder: (_, i) => _chatRow(rooms[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _emptyList() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.chat_bubble_outline_rounded,
              size: 56,
              color: _accent.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 14),
            Text(
              _searchQuery.isEmpty
                  ? 'No chats yet'
                  : 'No chats match "$_searchQuery"',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (_searchQuery.isEmpty) ...[
              const SizedBox(height: 6),
              const Text(
                'A chat opens with the other side once a bid is accepted.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chatRow(_RoomItem r) {
    final selected = r.roomId == _activeRoomId;
    final typing = _typingInRoom[r.roomId];
    final unread = r.unreadCount > 0;
    return Material(
      color: selected ? AppTheme.darkSurfaceHigh : Colors.transparent,
      child: InkWell(
        onTap: () => _openRoom(r.roomId),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              r.support
                  ? const _SupportAvatar(size: 50)
                  : InitialsAvatar(name: r.title, size: 50),
              const SizedBox(width: 14),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.only(bottom: 10),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: AppTheme.darkBorder,
                        width: 0.6,
                      ),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              r.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: unread
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                          if (r.support) ...[
                            const Icon(
                              Icons.push_pin,
                              size: 14,
                              color: Colors.white54,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Text(
                            _listTime(r.updatedAt),
                            style: TextStyle(
                              fontSize: 12,
                              color: unread ? _accent : Colors.white54,
                              fontWeight: unread
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (typing == null &&
                              r.lastFromMe &&
                              r.subtitle.isNotEmpty) ...[
                            _TickIcon(
                              tick: r.lastTick,
                              size: 16,
                              plain: Colors.white54,
                            ),
                            const SizedBox(width: 3),
                          ],
                          Expanded(
                            child: Text(
                              typing != null
                                  ? 'typing…'
                                  : (r.subtitle.isNotEmpty
                                        ? r.subtitle
                                        : r.name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: unread && typing == null
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: typing != null
                                    ? _accent
                                    : (unread ? Colors.white : Colors.white60),
                                fontStyle: r.subtitle.isEmpty && typing == null
                                    ? FontStyle.italic
                                    : FontStyle.normal,
                              ),
                            ),
                          ),
                          if (unread)
                            Container(
                              margin: const EdgeInsets.only(left: 8),
                              constraints: const BoxConstraints(minWidth: 22),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _accent,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Text(
                                r.unreadCount > 99 ? '99+' : '${r.unreadCount}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: AppTheme.ink,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- Conversation -------------------------------------------------------

  Widget _emptyConversation() {
    return Container(
      color: _chatBg,
      alignment: Alignment.center,
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.forum_outlined, size: 64, color: Colors.white24),
          SizedBox(height: 12),
          Text(
            'Choose a chat to start messaging',
            style: TextStyle(color: Colors.white54),
          ),
        ],
      ),
    );
  }

  Widget _conversation({required bool showBack}) {
    final room = _activeRoom;
    final title = room?.title ?? 'Chat';
    final typing = _typingInRoom[_activeRoomId];
    final status = typing != null
        ? 'typing…'
        : (_connected ? 'online' : 'connecting…');

    return PopScope(
      // Back first clears a selection, like a messenger.
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) setState(() => _selected.clear());
      },
      child: Scaffold(
        backgroundColor: _chatBg,
        appBar: _selecting
            ? _selectionBar()
            : AppBar(
                backgroundColor: AppTheme.darkSurface,
                surfaceTintColor: Colors.transparent,
                leadingWidth: showBack ? 40 : 0,
                leading: showBack
                    ? IconButton(
                        padding: EdgeInsets.zero,
                        onPressed: _closeRoom,
                        icon: const Icon(
                          Icons.arrow_back_rounded,
                          color: Colors.white,
                        ),
                      )
                    : const SizedBox.shrink(),
                titleSpacing: showBack ? 0 : 16,
                title: Row(
                  children: [
                    (room?.support ?? false)
                        ? const _SupportAvatar(size: 38)
                        : InitialsAvatar(name: title, size: 38),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            status,
                            maxLines: 1,
                            style: TextStyle(
                              color: typing != null ? _accent : Colors.white60,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
        body: Column(
          children: [
            // What the chat is about (the load), under the header.
            if (room != null && !room.support && room.name.isNotEmpty && room.name != title)
              Container(
                width: double.infinity,
                color: AppTheme.darkSurface,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Row(
                  children: [
                    const AppIcon(
                      Icons.inventory_2_outlined,
                      size: 14,
                      color: Colors.white54,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        room.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: CustomPaint(
                painter: const _WallpaperPainter(),
                // Own layer, so scrolling doesn't repaint the wallpaper.
                child: RepaintBoundary(child: _messageList()),
              ),
            ),
            _inputBar(),
          ],
        ),
      ),
    );
  }

  PreferredSizeWidget _selectionBar() {
    final canCopy = _messages.any(
      (m) => _selected.contains(m.id) && !m.deleted,
    );
    return AppBar(
      backgroundColor: AppTheme.darkSurfaceHigh,
      surfaceTintColor: Colors.transparent,
      leading: IconButton(
        tooltip: 'Cancel',
        onPressed: () => setState(() => _selected.clear()),
        icon: const Icon(Icons.close_rounded, color: Colors.white),
      ),
      title: Text(
        '${_selected.length}',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
      actions: [
        if (canCopy)
          IconButton(
            tooltip: 'Copy',
            onPressed: _copySelected,
            icon: const Icon(Icons.copy_rounded, color: Colors.white),
          ),
        IconButton(
          tooltip: 'Delete',
          onPressed: _deleteSelected,
          icon: const Icon(Icons.delete_outline_rounded, color: Colors.white),
        ),
      ],
    );
  }

  Widget _messageList() {
    final me = _myId;
    if (_messages.isEmpty) {
      return Center(
        child: Container(
          margin: const EdgeInsets.all(24),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.darkSurface.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Text(
            'No messages yet. Say hello 👋',
            style: TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
      );
    }
    // Reversed so it starts at the newest message, like a messenger.
    return ListView.builder(
      controller: _scrollController,
      reverse: true,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      itemCount: _messages.length,
      itemBuilder: (_, rev) {
        final i = _messages.length - 1 - rev;
        final m = _messages[i];
        final prev = i > 0 ? _messages[i - 1] : null;
        final mine = m.authorId == me;
        final newDay = prev == null || !_sameDay(prev.createdAt, m.createdAt);
        // A tail on the first bubble of each run from the same person.
        final firstOfRun = newDay || prev.authorId != m.authorId;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (newDay) _DayChip(label: _dayLabel(m.createdAt)),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onLongPress: () => _toggleSelect(m),
              onTap: _selecting ? () => _toggleSelect(m) : null,
              child: Container(
                // Selected rows get a tinted band across the screen.
                color: _selected.contains(m.id)
                    ? _accent.withValues(alpha: 0.18)
                    : Colors.transparent,
                child: _Bubble(
                  text: m.deleted
                      ? (mine ? _deletedByMe : _deletedByThem)
                      : m.text,
                  time: _clock(m.createdAt),
                  mine: mine,
                  tail: firstOfRun,
                  tick: m.tick,
                  deleted: m.deleted,
                  important: m.important && !mine,
                  topGap: firstOfRun && !newDay ? 8 : 2,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _inputBar() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: AppTheme.darkSurfaceHigh,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: TextField(
                  controller: _inputController,
                  focusNode: _inputFocus,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                  cursorColor: _accent,
                  decoration: const InputDecoration(
                    hintText: 'Message',
                    hintStyle: TextStyle(color: Colors.white54),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            AnimatedScale(
              duration: const Duration(milliseconds: 150),
              scale: _hasText ? 1 : 0.92,
              child: Material(
                color: _hasText ? AppTheme.lime : AppTheme.darkSurfaceHigh,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _hasText ? _send : null,
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(
                      Icons.send_rounded,
                      size: 22,
                      color: _hasText ? AppTheme.ink : Colors.white38,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---- Pieces ---------------------------------------------------------------

class _RoomItem {
  final String roomId;

  /// The room's own name (usually the load it's about).
  final String name;

  /// Other people in the chat (not me).
  final List<String> people;
  final String subtitle;
  final bool lastFromMe;
  final _Tick lastTick;
  final DateTime? updatedAt;
  final int unreadCount;

  /// The pinned "innTruck Support" chat (admin messages, announcements).
  final bool support;

  const _RoomItem({
    required this.roomId,
    required this.name,
    required this.people,
    required this.subtitle,
    this.support = false,
    this.lastFromMe = false,
    this.lastTick = _Tick.sent,
    this.updatedAt,
    this.unreadCount = 0,
  });

  /// Shown as the chat's name: the other person, else the room name.
  String get title => support
      ? 'innTruck Support'
      : (people.isNotEmpty ? people.join(', ') : (name.isNotEmpty ? name : 'Chat'));

  _RoomItem copyWith({
    String? subtitle,
    bool? lastFromMe,
    _Tick? lastTick,
    DateTime? updatedAt,
    int? unreadCount,
  }) {
    return _RoomItem(
      roomId: roomId,
      name: name,
      people: people,
      support: support,
      subtitle: subtitle ?? this.subtitle,
      lastFromMe: lastFromMe ?? this.lastFromMe,
      lastTick: lastTick ?? this.lastTick,
      updatedAt: updatedAt ?? this.updatedAt,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}

class _Bubble extends StatelessWidget {
  final String text;
  final String time;
  final bool mine;
  final bool tail;
  final _Tick tick;
  final double topGap;
  final bool deleted;

  /// From the innTruck admin team: amber outline + IMPORTANT label.
  final bool important;

  const _Bubble({
    required this.text,
    required this.time,
    required this.mine,
    required this.tail,
    required this.tick,
    required this.topGap,
    this.deleted = false,
    this.important = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = mine ? _outgoing : _incoming;
    final r = const Radius.circular(12);
    final radius = BorderRadius.only(
      topLeft: !mine && tail ? Radius.zero : r,
      topRight: mine && tail ? Radius.zero : r,
      bottomLeft: r,
      bottomRight: r,
    );
    final maxW = MediaQuery.of(context).size.width * 0.78;

    return Padding(
      padding: EdgeInsets.only(top: topGap),
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: CustomPaint(
          painter: tail ? _TailPainter(color: color, mine: mine) : null,
          child: Container(
            constraints: BoxConstraints(maxWidth: maxW),
            margin: EdgeInsets.only(left: mine ? 0 : 8, right: mine ? 8 : 0),
            padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
            decoration: BoxDecoration(
              color: color,
              borderRadius: radius,
              border: important && !deleted
                  ? Border.all(color: _important, width: 1.4)
                  : null,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.25),
                  blurRadius: 1,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            // Time (and tick) tucked in at the bottom-right, after the text.
            child: Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 8,
              children: [
                if (important && !deleted)
                  const _ImportantLabel(),
                if (deleted)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.block_rounded,
                        size: 15,
                        color: Colors.white54,
                      ),
                      const SizedBox(width: 6),
                      Flexible(child: Text(
                        text,
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 14,
                          fontStyle: FontStyle.italic,
                          height: 1.3,
                        ), maxLines: 1, overflow: TextOverflow.ellipsis)),
                    ],
                  )
                else
                  Text(
                    text,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      height: 1.3,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        time,
                        style: TextStyle(
                          color: mine ? _timeOut : _timeIn,
                          fontSize: 11,
                        ),
                      ),
                      if (mine && !deleted) ...[
                        const SizedBox(width: 3),
                        _TickIcon(tick: tick, size: 15),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Amber used for messages from the admin team.
const _important = Color(0xFFFFB020);

/// "IMPORTANT · innTruck" line at the top of an admin message. Takes the
/// full bubble width so the text always starts on the next line.
class _ImportantLabel extends StatelessWidget {
  const _ImportantLabel();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: double.infinity,
      child: Padding(
        padding: EdgeInsets.only(bottom: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.priority_high_rounded, size: 15, color: _important),
            SizedBox(width: 4),
            Flexible(
              child: Text(
                'IMPORTANT · innTruck',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _important,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The little pointed corner on the first bubble of a run.
class _TailPainter extends CustomPainter {
  final Color color;
  final bool mine;
  const _TailPainter({required this.color, required this.mine});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = color;
    final path = Path();
    if (mine) {
      final x = size.width - 8; // bubble's right edge (margin 8)
      path
        ..moveTo(x - 2, 0)
        ..lineTo(x + 8, 0)
        ..quadraticBezierTo(x + 2, 4, x, 12)
        ..close();
    } else {
      const x = 8.0; // bubble's left edge (margin 8)
      path
        ..moveTo(x + 2, 0)
        ..lineTo(x - 8, 0)
        ..quadraticBezierTo(x - 2, 4, x, 12)
        ..close();
    }
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant _TailPainter old) =>
      old.color != color || old.mine != mine;
}

class _DayChip extends StatelessWidget {
  final String label;
  const _DayChip({required this.label});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: AppTheme.darkSurfaceHigh,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: const TextStyle(color: Colors.white70, fontSize: 12),
        ),
      ),
    );
  }
}

/// Faint repeating pattern behind the messages.
class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter();

  static const _icons = [
    Icons.local_shipping_outlined,
    Icons.inventory_2_outlined,
    Icons.chat_bubble_outline_rounded,
    Icons.location_on_outlined,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    const step = 64.0;
    var n = 0;
    for (double y = 12; y < size.height; y += step) {
      final shift = ((y / step).floor() % 2) * step / 2;
      for (double x = 12 + shift; x < size.width; x += step) {
        final icon = _icons[n++ % _icons.length];
        final tp = TextPainter(
          text: TextSpan(
            text: String.fromCharCode(icon.codePoint),
            style: TextStyle(
              fontSize: 22,
              fontFamily: icon.fontFamily,
              package: icon.fontPackage,
              color: Colors.white.withValues(alpha: 0.035),
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x, y));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WallpaperPainter old) => false;
}

class _ConnectionDot extends StatelessWidget {
  final bool connected;
  const _ConnectionDot({required this.connected});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: connected ? 'Connected' : 'Reconnecting…',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Icon(
          connected ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
          size: 20,
          color: connected ? _accent : AppTheme.amber,
        ),
      ),
    );
  }
}

/// Round green count, e.g. next to "Chats".
class _CountBadge extends StatelessWidget {
  final int count;
  const _CountBadge({required this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 24),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: _accent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        count > 99 ? '99+' : '$count',
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: AppTheme.ink,
          fontSize: 13,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// 🕒 / ✓ / ✓✓ / blue ✓✓.
class _TickIcon extends StatelessWidget {
  static const _readBlue = Color(0xFF53BDEB);
  final _Tick tick;
  final double size;
  final Color plain;
  const _TickIcon({
    required this.tick,
    required this.size,
    this.plain = _timeOut,
  });

  @override
  Widget build(BuildContext context) {
    switch (tick) {
      case _Tick.pending:
        return Icon(Icons.schedule_rounded, size: size - 2, color: plain);
      case _Tick.sent:
        return Icon(Icons.done_rounded, size: size, color: plain);
      case _Tick.delivered:
        return Icon(Icons.done_all_rounded, size: size, color: plain);
      case _Tick.read:
        return Icon(Icons.done_all_rounded, size: size, color: _readBlue);
    }
  }
}


/// Avatar for the pinned innTruck Support chat.
class _SupportAvatar extends StatelessWidget {
  final double size;
  const _SupportAvatar({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.leaf,
      ),
      child: Icon(Icons.support_agent, color: Colors.white, size: size * 0.56),
    );
  }
}
