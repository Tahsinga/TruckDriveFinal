import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:signature/signature.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';

class CompleteTripScreen extends StatefulWidget {
  final Trip trip;
  const CompleteTripScreen({super.key, required this.trip});

  @override
  State<CompleteTripScreen> createState() => _CompleteTripScreenState();
}

class _CompleteTripScreenState extends State<CompleteTripScreen> {
  final _receivedBy = TextEditingController();
  final _notes = TextEditingController();
  final SignatureController _signatureController = SignatureController(
    penStrokeWidth: 2,
    penColor: Colors.black,
    exportBackgroundColor: Colors.white,
  );
  File? _photo;
  bool _loading = false;

  Future<void> _pickPhoto() async {
    final picker = ImagePicker();
    final img = await picker.pickImage(source: ImageSource.camera, imageQuality: 50);
    if (img != null) {
      setState(() => _photo = File(img.path));
    }
  }

  Future<void> _submit() async {
    if (_receivedBy.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter who received the cargo')),
      );
      return;
    }

    setState(() => _loading = true);

    try {
      String? sigPath;
      if (_signatureController.isNotEmpty) {
        final Uint8List? sigData = await _signatureController.toPngBytes();
        if (sigData != null) {
          final tempDir = await getTemporaryDirectory();
          final file = File('${tempDir.path}/sig_${widget.trip.id}.png');
          await file.writeAsBytes(sigData);
          sigPath = file.path;
        }
      }

      if (!mounted) return;
      final market = context.read<MarketProvider>();
      final ok = await market.uploadPod(
        tripId: widget.trip.id,
        photoPath: _photo?.path,
        signaturePath: sigPath,
        receivedBy: _receivedBy.text.trim(),
        notes: _notes.text.trim(),
      );

      if (ok && mounted) {
        await market.updateTripStatus(widget.trip.id, 'delivered');
        if (mounted) {
          Navigator.pop(context, true);
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _receivedBy.dispose();
    _notes.dispose();
    _signatureController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(
        title: const Text('Complete Delivery'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Cargo Photo (Optional)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.primaryText(context)),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: _pickPhoto,
              child: Container(
                height: 180,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppTheme.surfaceHigh(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.border(context)),
                ),
                child: _photo != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(_photo!, fit: BoxFit.cover),
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.camera_alt_outlined, size: 48, color: AppTheme.secondaryText(context)),
                          const SizedBox(height: 8),
                          Text('Tap to take a photo', style: TextStyle(color: AppTheme.secondaryText(context))),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Receiver Signature',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppTheme.primaryText(context)),
            ),
            const SizedBox(height: 12),
            Container(
              height: 150,
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.border(context)),
              ),
              child: Signature(
                controller: _signatureController,
                height: 150,
                backgroundColor: Colors.white,
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => _signatureController.clear(),
                child: const Text('Clear Signature'),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _receivedBy,
              decoration: const InputDecoration(
                labelText: 'Received By (Name)',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _notes,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes (Optional)',
                prefixIcon: Icon(Icons.notes),
              ),
            ),
            const SizedBox(height: 32),
            ElevatedButton(
              onPressed: _loading ? null : _submit,
              child: _loading
                  ? const CircularProgressIndicator(color: Colors.white)
                  : const Text('Confirm Delivery & Upload POD'),
            ),
          ],
        ),
      ),
    );
  }
}
