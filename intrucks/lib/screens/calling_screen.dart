import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import '../widgets/initials_avatar.dart';
import 'live_voice_call_screen.dart';

class CallingScreen extends StatefulWidget {
  const CallingScreen({super.key});

  @override
  State<CallingScreen> createState() => _CallingScreenState();
}

class _CallingScreenState extends State<CallingScreen> {
  final _api = ApiClient.instance;
  final _calleeController = TextEditingController();

  final List<String> _statusFilters = const [
    'all',
    'missed',
    'accepted',
    'rejected',
    'ended',
  ];

  List<_CallSessionVm> _sessions = const [];
  List<_ContactVm> _contacts = const [];
  String _statusFilter = 'all';
  int? _selectedContactId;
  bool _loading = true;
  bool _loadingContacts = false;
  bool _creatingCall = false;
  String? _error;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadSessions();
      _loadContacts();
    });
  }

  @override
  void dispose() {
    _calleeController.dispose();
    super.dispose();
  }

  Future<void> _loadSessions() async {
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final query = <String, dynamic>{};
      if (_statusFilter != 'all') {
        query['status'] = _statusFilter;
      }

      final response = await _api.dio.get(
        '/calling/sessions/',
        queryParameters: query,
      );

      final rawData = response.data;
      final List<dynamic> listData;
      if (rawData is List) {
        listData = rawData;
      } else if (rawData is Map<String, dynamic> &&
          rawData['results'] is List) {
        listData = rawData['results'] as List<dynamic>;
      } else {
        listData = const [];
      }

      final sessions = listData
          .whereType<Map<String, dynamic>>()
          .map(_CallSessionVm.fromJson)
          .toList();

      if (!mounted) return;
      setState(() {
        _sessions = sessions;
      });
    } on DioException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _dioMessage(e, fallback: "Couldn't load your calls");
        _loading = false;
      });
    } finally {
      if (mounted && _loading) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  Future<void> _createCall() async {
    final authUser = context.read<AuthProvider>().user;
    final calleeRaw = _calleeController.text.trim();
    final calleeId = int.tryParse(calleeRaw);

    if (authUser == null) {
      _showBar('Please log in to make calls.');
      return;
    }
    if (calleeId == null) {
      _showBar('Choose who to call.');
      return;
    }
    if (calleeId == authUser.id) {
      _showBar("You can't call yourself.");
      return;
    }

    setState(() => _creatingCall = true);
    try {
      final response = await _api.dio.post(
        '/calling/sessions/',
        data: {
          'caller_id': authUser.id,
          'callee_id': calleeId,
          // Only audio calls are actually implemented (LiveVoiceCallScreen
          // is audio-only) -- video used to be selectable here too, which
          // just created a CallSession row that nothing ever connected,
          // rang, or ended. Hardcoding this until video is real.
          'call_type': 'audio',
        },
      );

      final sessionData = response.data is Map<String, dynamic>
          ? response.data as Map<String, dynamic>
          : const <String, dynamic>{};
      final created = _CallSessionVm.fromJson(sessionData);

      if (!mounted) return;
      _calleeController.clear();
      _showBar('Calling…');
      await _loadSessions();

      if (created.callee.id > 0) {
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => LiveVoiceCallScreen(
              targetUserId: created.callee.id,
              targetLabel: created.callee.username.isNotEmpty
                  ? created.callee.username
                  : 'Someone',
              isCaller: true,
              existingCallId: created.callId,
            ),
          ),
        );
      }
    } on DioException catch (e) {
      _showBar(_dioMessage(e, fallback: "Couldn't start the call"));
    } finally {
      if (mounted) {
        setState(() => _creatingCall = false);
      }
    }
  }

  Future<void> _loadContacts() async {
    final authUser = context.read<AuthProvider>().user;
    if (authUser == null || !mounted) {
      if (mounted) {
        setState(() {
          _contacts = const [];
          _selectedContactId = null;
        });
      }
      return;
    }

    setState(() => _loadingContacts = true);

    try {
      final response = await _api.dio.get('/user/${authUser.id}/contacts');
      final raw = response.data;
      final List<dynamic> data = raw is List ? raw : const [];
      final contacts = data
          .whereType<Map>()
          .map((e) => _ContactVm.fromJson(e.cast<String, dynamic>()))
          .where((c) => c.id > 0)
          .toList();

      if (!mounted) return;
      setState(() {
        _contacts = contacts;
        if (_selectedContactId != null &&
            !_contacts.any((c) => c.id == _selectedContactId)) {
          _selectedContactId = null;
        }
      });
    } on DioException {
      if (!mounted) return;
      setState(() {
        _contacts = const [];
        _selectedContactId = null;
      });
    } finally {
      if (mounted) {
        setState(() => _loadingContacts = false);
      }
    }
  }

  Future<void> _sessionAction({
    required int id,
    required String action,
    required String success,
  }) async {
    try {
      await _api.dio.post('/calling/sessions/$id/$action/');
      if (!mounted) return;
      _showBar(success);
      await _loadSessions();
    } on DioException catch (e) {
      _showBar(_dioMessage(e, fallback: 'Something went wrong. Try again.'));
    }
  }

  String _dioMessage(DioException e, {required String fallback}) {
    final data = e.response?.data;
    if (data is Map) {
      if (data['detail'] != null) return data['detail'].toString();
      if (data.isNotEmpty) {
        final value = data.values.first;
        if (value is List && value.isNotEmpty) {
          return value.first.toString();
        }
        return value.toString();
      }
    }
    return fallback;
  }

  void _showBar(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AuthProvider>().user;

    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Calls'),
        actions: [
          IconButton(
            tooltip: 'Refresh calls',
            onPressed: _loading ? null : _loadSessions,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadSessions,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            children: [
              _buildDialPanel(userId: user?.id),
              const SizedBox(height: 12),
              _buildFilterRow(),
              const SizedBox(height: 14),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 40),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                _ErrorTile(message: _error!, onRetry: _loadSessions)
              else if (_sessions.isEmpty)
                const _EmptyTile()
              else
                ..._sessions.map(
                  (session) => _buildSessionTile(session, user?.id),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _callContact(_ContactVm contact) async {
    _calleeController.text = contact.id.toString();
    setState(() => _selectedContactId = contact.id);
    await _createCall();
  }

  Widget _buildDialPanel({required int? userId}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF0F6E56), Color(0xFF1D9E75)],
        ),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Start a call',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            userId == null
                ? 'Log in to place a call.'
                : 'Tap a person to call them.',
            style: const TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 14),
          if (_loadingContacts)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: SizedBox(
                height: 20,
                width: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white70,
                ),
              ),
            )
          else if (_contacts.isEmpty)
            const Text(
              'No one to call yet. People you work with on a load will show here.',
              style: TextStyle(color: Colors.white70, fontSize: 13),
            )
          else
            SizedBox(
              height: 78,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _contacts.length,
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final contact = _contacts[index];
                  return GestureDetector(
                    onTap: _creatingCall ? null : () => _callContact(contact),
                    child: SizedBox(
                      width: 60,
                      child: Column(
                        children: [
                          InitialsAvatar(name: contact.label, size: 48),
                          const SizedBox(height: 4),
                          Text(
                            contact.label.split(' ').first,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),

        ],
      ),
    );
  }

  Widget _buildFilterRow() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: _statusFilters.map((status) {
          final selected = _statusFilter == status;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(plainCallStatus(status)),
              selected: selected,
              onSelected: (_) {
                setState(() => _statusFilter = status);
                _loadSessions();
              },
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildSessionTile(_CallSessionVm session, int? userId) {
    final isCaller = userId != null && session.caller.id == userId;
    final counterpart = isCaller ? session.callee : session.caller;
    final canAcceptOrReject =
        !isCaller &&
        (session.status == 'initiated' || session.status == 'ringing');
    final canEnd = session.status == 'accepted';
    final canJoinVoice = session.callType == 'audio' && counterpart.id > 0;

    final counterpartName = counterpart.username.isEmpty
        ? 'Someone'
        : counterpart.username;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    InitialsAvatar(name: counterpartName, size: 42),
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: AppTheme.surface(context),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppTheme.surface(context),
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          isCaller ? Icons.call_made : Icons.call_received,
                          size: 11,
                          color: AppTheme.teal,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        counterpartName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isCaller ? 'You called' : 'Called you',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                ),
                _StatusBadge(label: session.status),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _MetaPill(
                  icon: Icons.schedule,
                  text: _formatTime(session.createdAt),
                ),
                _MetaPill(
                  icon: Icons.timer_outlined,
                  text: _durationText(session),
                ),
                if (session.endedBy != null)
                  _MetaPill(
                    icon: Icons.stop_circle_outlined,
                    text: 'Ended by ${session.endedBy!.username}',
                  ),
              ],
            ),
            if (canAcceptOrReject || canEnd) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  if (canAcceptOrReject)
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _sessionAction(
                          id: session.id,
                          action: 'accept',
                          success: 'Answered',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.teal,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.call),
                        label: const Text('Answer'),
                      ),
                    ),
                  if (canAcceptOrReject) const SizedBox(width: 8),
                  if (canAcceptOrReject)
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _sessionAction(
                          id: session.id,
                          action: 'reject',
                          success: 'Declined',
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                        ),
                        icon: const Icon(Icons.call_end),
                        label: const Text('Decline'),
                      ),
                    ),
                  if (canEnd)
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _sessionAction(
                          id: session.id,
                          action: 'end',
                          success: 'Call ended',
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.ink,
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.call_end),
                        label: const Text('Hang up'),
                      ),
                    ),
                ],
              ),
            ],
            if (canJoinVoice) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        // A fresh call to this person (rings them), rather
                        // than re-joining the old session.
                        builder: (_) => LiveVoiceCallScreen(
                          targetUserId: counterpart.id,
                          targetLabel: counterpart.username.isEmpty
                              ? 'Someone'
                              : counterpart.username,
                          isCaller: true,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.call_rounded),
                  label: const Text('Call'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatTime(DateTime time) {
    return DateFormat('dd MMM, HH:mm').format(time.toLocal());
  }

  String _durationText(_CallSessionVm session) {
    final started = session.startedAt;
    if (started == null) return 'Not answered';

    final end = session.endedAt ?? DateTime.now().toUtc();
    final duration = end.difference(started);
    if (duration.isNegative) return '—';

    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    final hours = duration.inHours;

    if (hours > 0) {
      return '${hours}h ${minutes % 60}m';
    }
    return '${minutes}m ${seconds}s';
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;

  const _StatusBadge({required this.label});

  Color _color() {
    return switch (label) {
      'accepted' => AppTheme.teal,
      'initiated' || 'ringing' => AppTheme.amberDark,
      'ended' || 'rejected' || 'missed' || 'failed' => AppTheme.slate,
      _ => AppTheme.slate,
    };
  }

  @override
  Widget build(BuildContext context) {
    final color = _color();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        plainCallStatus(label),
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  final IconData icon;
  final String text;

  const _MetaPill({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceHigh(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppTheme.secondaryText(context)),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(fontSize: 12, color: AppTheme.secondaryText(context)),
          ),
        ],
      ),
    );
  }
}

class _ErrorTile extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorTile({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Colors.red.shade100),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Could not load calls',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: Colors.redAccent,
            ),
          ),
          const SizedBox(height: 6),
          Text(message, style: TextStyle(color: AppTheme.primaryText(context))),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}

class _EmptyTile extends StatelessWidget {
  const _EmptyTile();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.border(context)),
      ),
      child: Column(
        children: [
          Icon(Icons.history_toggle_off, size: 30, color: AppTheme.secondaryText(context)),
          const SizedBox(height: 8),
          Text(
            'No calls yet',
            style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.primaryText(context)),
          ),
          const SizedBox(height: 4),
          Text(
            'Tap a person above to call them.',
            style: TextStyle(color: AppTheme.secondaryText(context)),
          ),
        ],
      ),
    );
  }
}

class _CallSessionVm {
  final int id;
  final String? callId;
  final _CallUserVm caller;
  final _CallUserVm callee;
  final _CallUserVm? endedBy;
  final String callType;
  final String status;
  final DateTime createdAt;
  final DateTime? startedAt;
  final DateTime? endedAt;

  const _CallSessionVm({
    required this.id,
    required this.callId,
    required this.caller,
    required this.callee,
    required this.callType,
    required this.status,
    required this.createdAt,
    required this.startedAt,
    required this.endedAt,
    required this.endedBy,
  });

  bool get isActive =>
      status == 'initiated' || status == 'ringing' || status == 'accepted';

  factory _CallSessionVm.fromJson(Map<String, dynamic> j) => _CallSessionVm(
    id: j['id'] as int? ?? 0,
    callId: (j['call_id'] ?? '').toString().trim().isEmpty
        ? null
        : (j['call_id'] ?? '').toString(),
    caller: _CallUserVm.fromJson(
      (j['caller'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    callee: _CallUserVm.fromJson(
      (j['callee'] as Map?)?.cast<String, dynamic>() ?? const {},
    ),
    endedBy: j['ended_by'] is Map<String, dynamic>
        ? _CallUserVm.fromJson(j['ended_by'] as Map<String, dynamic>)
        : null,
    callType: (j['call_type'] ?? 'audio').toString(),
    status: (j['status'] ?? 'initiated').toString(),
    createdAt:
        DateTime.tryParse((j['created_at'] ?? '').toString())?.toUtc() ??
        DateTime.now().toUtc(),
    startedAt: DateTime.tryParse((j['started_at'] ?? '').toString())?.toUtc(),
    endedAt: DateTime.tryParse((j['ended_at'] ?? '').toString())?.toUtc(),
  );
}

class _CallUserVm {
  final int id;
  final String username;

  const _CallUserVm({required this.id, required this.username});

  factory _CallUserVm.fromJson(Map<String, dynamic> j) => _CallUserVm(
    id: j['id'] as int? ?? 0,
    username: (j['username'] ?? '').toString(),
  );
}

class _ContactVm {
  final int id;
  final String label;

  const _ContactVm({required this.id, required this.label});

  factory _ContactVm.fromJson(Map<String, dynamic> json) {
    final user =
        (json['user'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final id =
        user['id'] as int? ?? int.tryParse((user['id'] ?? '').toString()) ?? 0;
    final username = (user['username'] ?? '').toString().trim();
    final first = (user['first_name'] ?? '').toString().trim();
    final last = (user['last_name'] ?? '').toString().trim();
    final fullName = ('$first $last').trim();
    final displayName = fullName.isNotEmpty
        ? fullName
        : (username.isNotEmpty ? username : 'Someone');
    final label = username.isNotEmpty
        ? '$displayName (@$username)'
        : displayName;

    return _ContactVm(id: id, label: label);
  }
}

/// Call states in everyday words.
String plainCallStatus(String status) {
  switch (status) {
    case 'all':
      return 'All';
    case 'initiated':
      return 'Calling';
    case 'ringing':
      return 'Ringing';
    case 'accepted':
      return 'Answered';
    case 'ended':
      return 'Ended';
    case 'rejected':
      return 'Declined';
    case 'missed':
      return 'Missed';
    case 'failed':
      return "Didn't connect";
    default:
      return status;
  }
}
