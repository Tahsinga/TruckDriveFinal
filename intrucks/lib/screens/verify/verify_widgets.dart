import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme.dart';
import '../../core/verification_api.dart';

const faceKinds = ['face_front', 'face_left', 'face_right', 'face_up', 'face_down'];

/// One of my private photos, loaded with my login.
class SecureImage extends StatelessWidget {
  const SecureImage(this.url, {super.key, this.fit = BoxFit.cover});

  final String url;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: VerificationApi.instance.photoBytes(url),
      builder: (context, snap) {
        if (snap.hasData && snap.data!.isNotEmpty) {
          return Image.memory(
            snap.data!,
            fit: fit,
            cacheWidth: 700, // these are small tiles; full photos use a lot of memory
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const _DocGlyph(),
          );
        }
        if (snap.hasError) return const _DocGlyph();
        return const Center(
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        );
      },
    );
  }
}

/// A PDF or a photo that wouldn't decode: show a document glyph instead.
class _DocGlyph extends StatelessWidget {
  const _DocGlyph();

  @override
  Widget build(BuildContext context) => const Center(
        child: Icon(Icons.description_rounded, color: AppTheme.amber, size: 30),
      );
}

/// A tile for one requested photo: empty with a camera, or the photo with a tick.
class PhotoTile extends StatelessWidget {
  const PhotoTile({
    super.key,
    required this.label,
    required this.photo,
    required this.required,
    required this.onTap,
    this.busy = false,
    this.aspect = 4 / 3,
    this.icon = Icons.photo_camera_rounded,
  });

  final String label;
  final SentPhoto? photo;
  final bool required;
  final VoidCallback? onTap;
  final bool busy;
  final double aspect;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final done = photo != null;
    final border = done ? AppTheme.lime : AppTheme.border(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: aspect,
          child: Material(
            color: AppTheme.surfaceHigh(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: border, width: done ? 1.6 : 1),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: busy ? null : onTap,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (done) SecureImage(photo!.url),
                  if (!done)
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, color: AppTheme.lime, size: 28),
                          const SizedBox(height: 4),
                          Text(
                            required ? 'Tap to add' : 'Optional',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (done)
                    const Positioned(
                      top: 6,
                      right: 6,
                      child: CircleAvatar(
                        radius: 11,
                        backgroundColor: AppTheme.lime,
                        child: Icon(Icons.check_rounded, size: 15, color: AppTheme.ink),
                      ),
                    ),
                  if (busy)
                    const ColoredBox(
                      color: Color(0x99000000),
                      child: Center(child: CircularProgressIndicator(color: AppTheme.lime)),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppTheme.primaryText(context),
          ),
        ),
      ],
    );
  }
}

/// Photo tiles in columns. Each tile takes the height it needs, so a long label
/// or large text can't spill out the way it would in a fixed-height grid.
class PhotoGrid extends StatelessWidget {
  const PhotoGrid({super.key, required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  static const _gap = 12.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = ((box.maxWidth - _gap * (columns - 1)) / columns).floorToDouble();
      return Wrap(
        spacing: _gap,
        runSpacing: 14,
        children: [for (final c in children) SizedBox(width: width, child: c)],
      );
    },
  );
}

/// Ask: camera or gallery? Returns a path to a resized JPEG, or null.
Future<String?> pickPhoto(BuildContext context, {required String title, String? tip}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppTheme.surface(context),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppTheme.border(ctx),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(title,
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w700, color: AppTheme.primaryText(ctx))),
            if (tip != null) ...[
              const SizedBox(height: 6),
              Text(tip, style: TextStyle(color: AppTheme.secondaryText(ctx), height: 1.35)),
            ],
            const SizedBox(height: 14),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(
                backgroundColor: AppTheme.lime,
                child: Icon(Icons.photo_camera_rounded, color: AppTheme.ink),
              ),
              title: const Text('Take a photo', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: AppTheme.surfaceHigh(ctx),
                child: Icon(Icons.photo_library_rounded, color: AppTheme.primaryText(ctx)),
              ),
              title: const Text('Choose from gallery', style: TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    ),
  );
  if (source == null) return null;
  try {
    final file = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2200,
      maxHeight: 2200,
      imageQuality: 88,
    );
    return file?.path;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open the camera. Check the app\'s camera permission.')),
      );
    }
    return null;
  }
}

void showError(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

/// Section title used across the verification screens.
class VerifySection extends StatelessWidget {
  const VerifySection(this.title, {super.key, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.primaryText(context))),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle!,
                style: TextStyle(fontSize: 13, height: 1.35, color: AppTheme.secondaryText(context))),
          ],
        ],
      ),
    );
  }
}
