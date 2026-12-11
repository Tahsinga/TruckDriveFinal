import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../core/api_client.dart';
import '../core/theme.dart';
import '../providers/auth_provider.dart';
import '../widgets/call_widgets.dart';
import '../widgets/centered_scroll.dart';
import '../widgets/initials_avatar.dart';


/// 1:1 voice call over WebRTC, signalled through `/ws/users/{id}/call/`.
///
/// Order matters: the caller sends `call_invite`, then WAITS. The callee's
/// phone shows Answer/Decline; when they answer, this screen opens on their
/// side, connects, and sends `call_accept`. Only then does the caller send
/// the WebRTC offer. (Sending the offer straight away -- as this used to --
/// meant it reached the callee before their call screen existed, so it was
/// lost and calls never connected.)
class LiveVoiceCallScreen extends StatefulWidget {
  final int targetUserId;
  final String targetLabel;
  final bool isCaller;
  final String? existingCallId;

  const LiveVoiceCallScreen({
    super.key,
    required this.targetUserId,
    required this.targetLabel,
    required this.isCaller,
    this.existingCallId,
  });

  @override
  State<LiveVoiceCallScreen> createState() => _LiveVoiceCallScreenState();
}

enum _Phase { preparing, ringing, connecting, connected, ended }

class _LiveVoiceCallScreenState extends State<LiveVoiceCallScreen> {
  // Used if the backend can't be reached for its ICE server list.
  static const _fallbackIce = {
    'iceServers': [
      {
        'urls': ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'],
      },
    ],
  };
  static const _ringTimeout = Duration(seconds: 45);

  final _uuid = const Uuid();
  final _api = ApiClient.instance;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _socketSub;
  RTCPeerConnection? _pc;
  MediaStream? _localStream;

  _Phase _phase = _Phase.preparing;
  String _status = 'Preparing call…';
  bool _muted = false;
  bool _speakerOn = false;
  bool _hasTurn = false;

  String? _callId;
  String? _roomId;
  bool _offerSent = false;
  bool _remoteDescriptionSet = false;
  bool _endSent = false;
  bool _isDisposed = false;
  final List<RTCIceCandidate> _pendingIce = [];

  Timer? _ringTimer;
  Timer? _clock;
  DateTime? _connectedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    _isDisposed = true;
    // Leaving the screen any other way still hangs up for the other side.
    if (!_endSent && _channel != null) {
      _endSent = true;
      _rawSend('call_end');
    }
    _ringTimer?.cancel();
    _clock?.cancel();
    _socketSub?.cancel();
    _channel?.sink.close();
    _pc?.close();
    _pc?.dispose();
    _localStream?.getTracks().forEach((t) => t.stop());
    _localStream?.dispose();
    super.dispose();
  }

  // ---- Setup ------------------------------------------------------------

  Future<void> _bootstrap() async {
    final me = context.read<AuthProvider>().user;
    if (me == null) return _fail('You must be logged in.');

    if (!await _requestMicrophone()) {
      return _fail('Microphone permission is needed for calls.');
    }

    _callId = widget.existingCallId ?? _uuid.v4();
    _roomId = _stableRoomId(me.id, widget.targetUserId);

    try {
      final ice = await _loadIceServers();
      await _connectSocket(me.id);
      await _initPeerConnection(ice);
      if (_isDisposed) return;

      if (widget.isCaller) {
        // Ring them; the offer goes out when they answer (call_accept).
        _send('call_invite');
        _setPhase(_Phase.ringing, 'Calling…');
        _ringTimer = Timer(_ringTimeout, () {
          if (_phase == _Phase.ringing) _hangUp(status: 'No answer');
        });
      } else {
        // We answered on the incoming-call popup: tell the caller we're
        // ready, so they send the offer now that this screen is listening.
        _send('call_accept');
        _setPhase(_Phase.connecting, 'Connecting…');
      }
    } catch (e) {
      debugPrint('Call init error: $e');
      _fail('Could not start the call. Check your connection.');
    }
  }

  /// STUN/TURN from the backend (TURN is what makes calls work across mobile
  /// data and strict networks). Falls back to public STUN.
  Future<Map<String, dynamic>> _loadIceServers() async {
    try {
      final res = await _api.dio.get('/calling/ice-servers/');
      final servers = res.data['iceServers'];
      if (servers is List && servers.isNotEmpty) {
        _hasTurn = res.data['hasTurn'] == true;
        return {'iceServers': servers};
      }
    } catch (e) {
      debugPrint('ICE servers fetch failed, using STUN only: $e');
    }
    return Map<String, dynamic>.from(_fallbackIce);
  }

  Future<void> _connectSocket(int userId) async {
    final base = Uri.parse(_api.baseUrl);
    final token = await _api.getFreshAccessToken();
    final socket = WebSocketChannel.connect(Uri(
      scheme: base.scheme == 'https' ? 'wss' : 'ws',
      host: base.host,
      port: base.port, // always explicit: Dart reports port 0 for a portless wss:// URI
      path: '/ws/users/$userId/call/',
      queryParameters: token == null ? null : {'token': token},
    ));
    await socket.ready.timeout(const Duration(seconds: 10));
    _channel = socket;
    _socketSub = socket.stream.listen(
      (data) {
        if (!_isDisposed) _onSignal(data);
      },
      onDone: () {
        if (!_isDisposed && _phase != _Phase.ended && _phase != _Phase.connected) {
          _fail('Lost connection to the call server.');
        }
      },
      onError: (e) => debugPrint('Call socket error: $e'),
    );
  }

  Future<void> _initPeerConnection(Map<String, dynamic> ice) async {
    final stream = await navigator.mediaDevices.getUserMedia({
      'audio': {'echoCancellation': true, 'noiseSuppression': true, 'autoGainControl': true},
      'video': false,
    });
    final pc = await createPeerConnection(ice);
    for (final track in stream.getTracks()) {
      await pc.addTrack(track, stream);
    }

    pc.onIceCandidate = (c) {
      if (c.candidate == null || _isDisposed) return;
      _send('webrtc_ice', candidate: {
        'candidate': c.candidate,
        'sdpMid': c.sdpMid,
        'sdpMLineIndex': c.sdpMLineIndex,
      });
    };

    pc.onConnectionState = (state) {
      if (_isDisposed) return;
      switch (state) {
        case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
          _onConnected();
        case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
          if (_phase == _Phase.connected) _setStatus('Reconnecting…');
        case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
          _fail(_hasTurn
              ? 'Call failed. Check both phones have internet.'
              : "Couldn't connect. These networks need a TURN relay (see server setup).");
        default:
          break;
      }
    };

    _pc = pc;
    _localStream = stream;
  }

  void _onConnected() {
    if (_phase == _Phase.connected) {
      _setStatus('');
      return;
    }
    _ringTimer?.cancel();
    _connectedAt = DateTime.now();
    _clock?.cancel();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    Helper.setSpeakerphoneOn(_speakerOn);
    HapticFeedback.mediumImpact();
    _setPhase(_Phase.connected, '');
  }

  // ---- Signalling -----------------------------------------------------------

  Future<void> _sendOffer() async {
    final pc = _pc;
    if (pc == null || _offerSent) return;
    _offerSent = true;
    final offer = await pc.createOffer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': 0});
    await pc.setLocalDescription(offer);
    _send('webrtc_offer', sdp: {'type': offer.type, 'sdp': offer.sdp});
  }

  Future<void> _answer(Map<String, dynamic> offer) async {
    final pc = _pc;
    final sdp = offer['sdp']?.toString(), type = offer['type']?.toString();
    if (pc == null || sdp == null || type == null) return;
    try {
      await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
      _remoteDescriptionSet = true;
      await _flushIce();
      final answer = await pc.createAnswer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': 0});
      await pc.setLocalDescription(answer);
      _send('webrtc_answer', sdp: {'type': answer.type, 'sdp': answer.sdp});
    } catch (e) {
      debugPrint('Answer error: $e');
      _fail('Could not answer the call.');
    }
  }

  Future<void> _onSignal(dynamic raw) async {
    Map<String, dynamic> m;
    try {
      final decoded = jsonDecode(raw is String ? raw : raw.toString());
      if (decoded is! Map<String, dynamic>) return;
      m = decoded;
    } catch (_) {
      return;
    }
    final action = m['action']?.toString();
    if (action == null || action == 'presence') return;

    if (action == 'ack') {
      // The server may assign the call id on invite.
      final id = m['callId']?.toString();
      if (id != null && id.isNotEmpty) _callId = id;
      return;
    }
    if (action == 'error') {
      debugPrint('Call server error: ${m['detail']}');
      return;
    }
    // Only listen to the person we're calling.
    final from = int.tryParse('${m['fromUserId'] ?? ''}');
    if (from != null && from != widget.targetUserId) return;

    switch (action) {
      case 'call_ringing':
        if (_phase == _Phase.ringing) _setStatus('Ringing…');
      case 'call_accept':
        // They answered and their call screen is listening: send the offer.
        if (widget.isCaller) {
          _ringTimer?.cancel();
          _setPhase(_Phase.connecting, 'Connecting…');
          await _sendOffer();
        }
      case 'webrtc_offer':
        final sdp = (m['sdp'] as Map?)?.cast<String, dynamic>();
        if (sdp != null) await _answer(sdp);
      case 'webrtc_answer':
        final sdp = (m['sdp'] as Map?)?.cast<String, dynamic>();
        final pc = _pc;
        if (sdp == null || pc == null || _remoteDescriptionSet) return;
        try {
          await pc.setRemoteDescription(
              RTCSessionDescription(sdp['sdp']?.toString(), sdp['type']?.toString()));
          _remoteDescriptionSet = true;
          await _flushIce();
        } catch (e) {
          debugPrint('Remote answer error: $e');
        }
      case 'webrtc_ice':
        final c = (m['candidate'] as Map?)?.cast<String, dynamic>();
        if (c == null) return;
        final cand = RTCIceCandidate(
          c['candidate']?.toString(),
          c['sdpMid']?.toString(),
          c['sdpMLineIndex'] is int ? c['sdpMLineIndex'] as int : int.tryParse('${c['sdpMLineIndex']}'),
        );
        if (!_remoteDescriptionSet) {
          _pendingIce.add(cand); // too early; added once the description is set
        } else {
          try {
            await _pc?.addCandidate(cand);
          } catch (_) {}
        }
      case 'call_reject':
        _finish(widget.isCaller ? 'Call declined' : 'Call ended');
      case 'call_end':
        _finish('Call ended');
    }
  }

  Future<void> _flushIce() async {
    final pc = _pc;
    if (pc == null || !_remoteDescriptionSet) return;
    final queued = [..._pendingIce];
    _pendingIce.clear();
    for (final c in queued) {
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
  }

  void _send(String action, {Map<String, dynamic>? sdp, Map<String, dynamic>? candidate}) {
    if (_isDisposed) return;
    _rawSend(action, sdp: sdp, candidate: candidate);
  }

  void _rawSend(String action, {Map<String, dynamic>? sdp, Map<String, dynamic>? candidate}) {
    try {
      _channel?.sink.add(jsonEncode({
        'action': action,
        'roomId': _roomId,
        'targetUserId': widget.targetUserId,
        'callId': _callId,
        'callType': 'audio',
        'sdp': sdp,
        'candidate': candidate,
        'meta': const {},
      }));
    } catch (e) {
      debugPrint('Call send error: $e');
    }
  }

  // ---- Controls -----------------------------------------------------------

  void _toggleMute() {
    final stream = _localStream;
    if (stream == null) return;
    HapticFeedback.selectionClick();
    for (final t in stream.getAudioTracks()) {
      t.enabled = _muted; // flip
    }
    setState(() => _muted = !_muted);
  }

  Future<void> _toggleSpeaker() async {
    HapticFeedback.selectionClick();
    final on = !_speakerOn;
    await Helper.setSpeakerphoneOn(on);
    if (mounted) setState(() => _speakerOn = on);
  }

  void _hangUp({String status = 'Call ended'}) {
    if (!_endSent) {
      _endSent = true;
      _send('call_end');
    }
    _finish(status);
  }

  /// Show the final status briefly, then close.
  void _finish(String status) {
    if (_phase == _Phase.ended || _isDisposed) return;
    _ringTimer?.cancel();
    _clock?.cancel();
    _endSent = true; // the other side already knows, or we told them
    _setPhase(_Phase.ended, status);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  void _fail(String message) {
    if (_phase == _Phase.ended) return;
    if (!_endSent && _channel != null) {
      _endSent = true;
      _send('call_end');
    }
    _ringTimer?.cancel();
    _clock?.cancel();
    _setPhase(_Phase.ended, message);
  }

  void _setPhase(_Phase p, String status) {
    if (!mounted) return;
    setState(() {
      _phase = p;
      _status = status;
    });
  }

  void _setStatus(String s) {
    if (mounted) setState(() => _status = s);
  }

  String _stableRoomId(int a, int b) => 'voice-${a < b ? a : b}-${a < b ? b : a}';

  Future<bool> _requestMicrophone() async {
    final status = await Permission.microphone.request();
    if (status.isGranted) return true;
    if (status.isPermanentlyDenied) await openAppSettings();
    return false;
  }

  String get _elapsed {
    final start = _connectedAt;
    if (start == null) return '';
    final d = DateTime.now().difference(start);
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  // ---- UI -------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final live = _phase == _Phase.connected;
    final ended = _phase == _Phase.ended;
    final subtitle = live
        ? (_status.isEmpty ? _elapsed : _status)
        : _status;

    return PopScope(
      // The system back button hangs up instead of leaving a silent call.
      canPop: ended,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _hangUp();
      },
      child: Scaffold(
        body: Container(
          width: double.infinity,
          decoration: callBackground,
          child: SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.lock_rounded, size: 13, color: Colors.white54),
                    const SizedBox(width: 6),
                    Text(
                      live ? 'Voice call' : (widget.isCaller ? 'Outgoing call' : 'Incoming call'),
                      style: const TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ],
                ),
                Expanded(
                  child: CenteredScroll(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                CallPulse(
                  active: _phase == _Phase.ringing || _phase == _Phase.connecting,
                  child: InitialsAvatar(name: widget.targetLabel, size: 120),
                ),
                const SizedBox(height: 26),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    widget.targetLabel,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32),
                  child: Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: ended && _status != 'Call ended' ? AppTheme.amber : Colors.white70,
                      fontSize: 16,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                      ],
                    ),
                  ),
                ),
                if (ended)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 40),
                    child: CallRoundButton(
                      icon: Icons.close_rounded,
                      label: 'Close',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(28, 0, 28, 40),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        CallRoundButton(
                          icon: _speakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded,
                          label: 'Speaker',
                          active: _speakerOn,
                          onTap: _toggleSpeaker,
                        ),
                        CallRoundButton(
                          icon: Icons.call_end_rounded,
                          label: 'End',
                          color: callRed,
                          size: 74,
                          onTap: _hangUp,
                        ),
                        CallRoundButton(
                          icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                          label: _muted ? 'Unmute' : 'Mute',
                          active: _muted,
                          onTap: _toggleMute,
                        ),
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
