import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../providers/market_provider.dart';

const _truckTypes = [
  'flatbed',
  'tipper',
  'box',
  'tanker',
  'refrigerated',
  'lowbed',
  'curtain',
];

class AddVehicleScreen extends StatefulWidget {
  const AddVehicleScreen({super.key});

  @override
  State<AddVehicleScreen> createState() => _AddVehicleScreenState();
}

class _AddVehicleScreenState extends State<AddVehicleScreen> {
  final _form = GlobalKey<FormState>();
  final _plate = TextEditingController();
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _capacity = TextEditingController();
  String _type = 'flatbed';
  XFile? _image;
  bool _saving = false;
  final _picker = ImagePicker();

  Future<void> _pickImage() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );

    if (source == null) return;
    final file = await _picker.pickImage(source: source, imageQuality: 70);
    if (file != null) setState(() => _image = file);
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final ok = await context.read<MarketProvider>().postVehicle({
      'plate_number': _plate.text.trim(),
      'make': _make.text.trim(),
      'model': _model.text.trim(),
      'truck_type': _type,
      'capacity_tonnes': _capacity.text.trim(),
      if (_image != null) 'image': _image!.path,
    });
    setState(() => _saving = false);
    if (ok && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(title: const Text('Add a Truck')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Truck Photo',
                  style: TextStyle(fontWeight: FontWeight.w600, color: AppTheme.secondaryText(context))),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: _pickImage,
                child: Container(
                  height: 180,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppTheme.surface(context),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppTheme.border(context)),
                  ),
                  child: _image != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Image.file(File(_image!.path), fit: BoxFit.cover),
                        )
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add_a_photo_outlined,
                                size: 40, color: AppTheme.teal.withValues(alpha: 0.5)),
                            const SizedBox(height: 8),
                            Text('Tap to add photo', style: TextStyle(color: AppTheme.secondaryText(context))),
                          ],
                        ),
                ),
              ),
              const SizedBox(height: 24),
              _field(_plate, 'Plate Number', 'e.g. ABC 1234'),
              _field(_make, 'Make', 'e.g. Volvo, Scania'),
              _field(_model, 'Model', 'e.g. FH16, R450'),
              _field(_capacity, 'Capacity (tonnes)', 'e.g. 28', keyboard: TextInputType.number),
              const SizedBox(height: 8),
              Text('Truck Type',
                  style: TextStyle(fontWeight: FontWeight.w600, color: AppTheme.secondaryText(context))),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _truckTypes
                    .map((t) => ChoiceChip(
                          label: Text(t),
                          selected: _type == t,
                          onSelected: (_) => setState(() => _type = t),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 32),
              ElevatedButton(
                onPressed: _saving ? null : _submit,
                child: _saving
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text('Register Truck'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String label, String hint,
      {TextInputType? keyboard}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: c,
        keyboardType: keyboard,
        decoration: InputDecoration(labelText: label, hintText: hint),
        validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
      ),
    );
  }
}
