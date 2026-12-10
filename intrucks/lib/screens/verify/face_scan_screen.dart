import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/verification_api.dart';
import 'verify_widgets.dart';

class _Angle {
  final String kind;
  final String title;
  final String hint;
  final IconData icon;
  final Offset nudge; // which way the arrow points
  const _Angle(this.kind, this.title, this.hint, this.icon, this.nudge);
}

const _angles = [
  _Angle('face_front', 'Look straight at the camera', 'Keep your face inside the oval.',
      Icons.face_rounded, Offset.zero),
  _Angle('face_left', 'Turn your head to your left', 'Turn slowly until we see the side of your face.',
      Icons.arrow_back_rounded, Offset(-1, 0)),
  _Angle('face_right', 'Turn your head to your right', 'Turn slowly until we see the other side.',
      Icons.arrow_forward_rounded, Offset(1, 0)),
  _Angle('face_up', 'Lift your chin up', 'Look a little above the phone.',
      Icons.arrow_upward_rounded, Offset(0, -1)),
  _Angle('face_down', 'Lower your chin', 'Look a little below the phone.',
      Icons.arrow_downward_rounded, Offset(0, 1)),
];

/// A guided face scan: five angles, like taking fingerprints, so the team can
/// be sure who drives. Each photo is checked by the user before it is sent.
class FaceScanScreen extends StatefulWidget {
  const FaceScanScreen({super.key});

  @override
  State<FaceScanScreen> createState() => _FaceScanScreenState();
}

class _FaceScanScreenState extends State<FaceScanScreen> with WidgetsBindingObserver {
  final _api = VerificationApi.instance;
  CameraController? _cam;
  String? _camError;
  int _step = 0;
  int? _countdown;
  Timer? _timer;
  XFile? _shot;
  bool _uploading = false;
  bool _started = false;

  bool get _editable => _api.record.value?.editable ?? true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final have = _api.record.value?.photos ?? const {};
    final firstMissing = _angles.indexWhere((a) => !have.containsKey(a.kind));
    // All done already: show the summary; otherwise start at the first gap.
    _step = firstMissing < 0 ? _angles.length : firstMissing;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _cam?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final cam = _cam;
    if (cam == null) return;
    if (state == AppLifecycleState.inactive) {
      _cam = null;
      cam.dispose();
      if (mounted) setState(() {});
    } else if (state == AppLifecycleState.resumed && _started) {
      _openCamera();
    }
  }

  Future<void> _openCamera() async {
    setState(() => _camError = null);
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw CameraException('none', 'No camera');
      final front = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      final cam = CameraController(
        front,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await cam.initialize();
      if (!mounted) {
        cam.dispose();
        return;
      }
      setState(() => _cam = cam);
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() => _camError = e.code == 'CameraAccessDenied' || e.code.contains('Denied')
          ? 'innTruck needs the camera to scan your face. Allow camera access in your phone settings, then try again.'
          : 'The camera could not start. Close other camera apps and try again.');
    }
  }

  void _start([int? step]) {
    setState(() {
      _started = true;
      if (step != null) _step = step;
      _shot = null;
    });
    if (_cam == null) _openCamera();
  }

  /// 3, 2, 1, snap: the user can hold the pose instead of reaching for a button.
  void _capture() {
    if (_cam == null || _countdown != null) return;
    setState(() => _countdown = 3);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) async {
      if (!mounted) return t.cancel();
      if (_countdown! > 1) {
        setState(() => _countdown = _countdown! - 1);
        return;
      }
      t.cancel();
      setState(() => _countdown = null);
      try {
        final shot = await _cam!.takePicture();
        if (mounted) setState(() => _shot = shot);
      } catch (_) {
        if (mounted) showError(context, 'Could not take the photo. Try again.');
      }
    });
  }

  Future<void> _use() async {
    final shot = _shot;
    if (shot == null) return;
    setState(() => _uploading = true);
    try {
      final r = await _api.uploadPhoto(_angles[_step].kind, shot.path);
      if (!mounted) return;
      final next = _angles.indexWhere((a) => !r.photos.containsKey(a.kind));
      setState(() {
        _shot = null;
        _step = next < 0 ? _angles.length : next;
      });
      try {
        File(shot.path).deleteSync();
      } catch (_) {}
      if (next < 0) {
        _cam?.dispose();
        setState(() => _cam = null);
      }
    } catch (e) {
      if (mounted) showError(context, _api.errorOf(e, 'Upload failed. Check your connection and try again.'));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final done = _step >= _angles.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Face scan'),
      ),
      body: SafeArea(
        top: false,
        child: done
            ? _Summary(onRetake: _editable ? (i) => _start(i) : null)
            : !_started
                ? _Intro(onStart: _editable ? () => _start() : null)
                : _scanner(),
      ),
    );
  }

  Widget _scanner() {
    final angle = _angles[_step];
    return Column(
      children: [
        _Dots(step: _step),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
          child: Text(
            _shot == null ? angle.title : 'Is your face clear?',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            _shot == null ? angle.hint : 'Check it is sharp, bright and shows your whole face.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_shot != null)
                    Image.file(File(_shot!.path), fit: BoxFit.cover)
                  else if (_cam != null && _cam!.value.isInitialized)
                    _Preview(_cam!)
                  else
                    Center(
                      child: _camError == null
                          ? const CircularProgressIndicator(color: AppTheme.lime)
                          : Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_camError!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(color: Colors.white)),
                                  const SizedBox(height: 12),
                                  FilledButton(onPressed: _openCamera, child: const Text('Try again')),
                                ],
                              ),
                            ),
                    ),
                  if (_shot == null)
                    IgnorePointer(child: CustomPaint(painter: _OvalMask(ready: _cam != null))),
                  if (_shot == null && angle.nudge != Offset.zero)
                    IgnorePointer(child: _Nudge(angle: angle)),
                  if (_countdown != null)
                    Center(
                      child: Text('$_countdown',
                          style: const TextStyle(
                              color: AppTheme.lime, fontSize: 96, fontWeight: FontWeight.w800,
                              shadows: [Shadow(blurRadius: 20)])),
                    ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: _shot == null
              ? Column(
                  children: [
                    GestureDetector(
                      onTap: _capture,
                      child: Container(
                        width: 78,
                        height: 78,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                        ),
                        padding: const EdgeInsets.all(5),
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _countdown == null ? AppTheme.lime : Colors.white24,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text('Tap, then hold still. The photo is taken after 3 seconds.',
                        style: TextStyle(color: Colors.white60, fontSize: 12.5)),
                  ],
                )
              : Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _uploading ? null : () => setState(() => _shot = null),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retake'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white38),
                          minimumSize: const Size.fromHeight(52),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _uploading ? null : _use,
                        icon: _uploading
                            ? const SizedBox(
                                width: 18, height: 18,
                                child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.ink))
                            : const Icon(Icons.check_rounded),
                        label: const Text('Use photo'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Camera preview filling its box without stretching.
class _Preview extends StatelessWidget {
  const _Preview(this.cam);
  final CameraController cam;

  @override
  Widget build(BuildContext context) {
    final size = cam.value.previewSize;
    if (size == null) return CameraPreview(cam);
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        // previewSize is landscape; the phone is upright.
        width: size.height,
        height: size.width,
        child: CameraPreview(cam),
      ),
    );
  }
}

class _OvalMask extends CustomPainter {
  _OvalMask({required this.ready});
  final bool ready;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * 0.68;
    final h = w * 1.32;
    final oval = Rect.fromCenter(center: Offset(size.width / 2, size.height * 0.47), width: w, height: h);
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addOval(oval);
    canvas.drawPath(shade, Paint()..color = const Color(0xAA000000));
    canvas.drawOval(
      oval,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = ready ? AppTheme.lime : Colors.white38,
    );
  }

  @override
  bool shouldRepaint(_OvalMask old) => old.ready != ready;
}

/// A pulsing arrow on the side the user should turn towards.
class _Nudge extends StatefulWidget {
  const _Nudge({required this.angle});
  final _Angle angle;

  @override
  State<_Nudge> createState() => _NudgeState();
}

class _NudgeState extends State<_Nudge> with SingleTickerProviderStateMixin {
  late final AnimationController _a =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.angle.nudge;
    // The preview is a mirror: "turn to your left" means the face moves to
    // the left of the screen, so the arrow sits on that side.
    final align = Alignment(n.dx * 0.86, n.dy == 0 ? 0 : n.dy * 0.9);
    return AnimatedBuilder(
      animation: _a,
      builder: (_, child) => Align(
        alignment: align,
        child: Transform.translate(offset: n * (10 * _a.value), child: child),
      ),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: const BoxDecoration(color: AppTheme.lime, shape: BoxShape.circle),
        child: Icon(widget.angle.icon, color: AppTheme.ink, size: 30),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.step});
  final int step;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < _angles.length; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: i == step ? 26 : 10,
              height: 10,
              decoration: BoxDecoration(
                color: i <= step ? AppTheme.lime : Colors.white24,
                borderRadius: BorderRadius.circular(5),
              ),
            ),
        ],
      ),
    );
  }
}

class _Intro extends StatelessWidget {
  const _Intro({required this.onStart});
  final VoidCallback? onStart;

  @override
  Widget build(BuildContext context) {
    Widget tip(IconData i, String t) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: AppTheme.lime.withValues(alpha: 0.15),
                child: Icon(i, color: AppTheme.lime, size: 21),
              ),
              const SizedBox(width: 14),
              Expanded(child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 15))),
            ],
          ),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      children: [
        const Icon(Icons.face_retouching_natural_rounded, color: AppTheme.lime, size: 72),
        const SizedBox(height: 16),
        const Text(
          'We take 5 photos of your face',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        const Text(
          'Straight, left, right, up and down. This proves you are a real person and that you are the person on the ID.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white70, height: 1.4),
        ),
        const SizedBox(height: 28),
        tip(Icons.wb_sunny_rounded, 'Stand in good light, facing a window or a lamp.'),
        tip(Icons.no_photography_rounded, 'Take off your hat, cap and sunglasses.'),
        tip(Icons.person_rounded, 'Only you in the photo. No filters.'),
        tip(Icons.timer_rounded, 'Tap the button and hold still: the photo is taken after 3 seconds.'),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: onStart,
          icon: const Icon(Icons.photo_camera_front_rounded),
          label: const Text('Start face scan', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
        ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.onRetake});
  final void Function(int index)? onRetake;

  @override
  Widget build(BuildContext context) {
    final photos = VerificationApi.instance.record.value?.photos ?? const {};
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
      children: [
        const Icon(Icons.verified_rounded, color: AppTheme.lime, size: 56),
        const SizedBox(height: 10),
        const Text('Face scan done',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(
          onRetake == null ? 'These photos are with our team.' : 'Tap any photo to take it again.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white70),
        ),
        const SizedBox(height: 20),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 10,
          childAspectRatio: 0.62,
          children: [
            for (var i = 0; i < _angles.length; i++)
              PhotoTile(
                label: _angles[i].title.replaceFirst('your head ', ''),
                photo: photos[_angles[i].kind],
                required: true,
                aspect: 3 / 4,
                icon: Icons.face_rounded,
                onTap: onRetake == null ? null : () => onRetake!(i),
              ),
          ],
        ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    );
  }
}
