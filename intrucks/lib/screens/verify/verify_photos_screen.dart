import 'package:flutter/material.dart';

import '../../core/theme.dart';
import '../../core/truck_types.dart';
import '../../core/verification_api.dart';
import '../driver/add_vehicle_screen.dart';
import 'verify_hub_screen.dart' show faceKinds;
import 'verify_widgets.dart';

const _docTips = {
  'id_front': 'Lay your ID flat in good light. All four corners must show and the writing must be sharp.',
  'id_back': 'Turn the ID over. Keep all four corners in the photo.',
  'license_front': 'The side with your photo. Make sure the expiry date is readable.',
  'license_back': 'The side with the licence classes.',
  'proof_of_address': 'A recent utility bill, bank statement or letter with your name and address.',
  'police_clearance': 'A police clearance certificate, if you have one.',
  'company_certificate': 'Your company registration certificate (CR14, CR6 or similar).',
};

const _truckTips = {
  'front': 'Stand in front of the truck. The whole front and the number plate must show.',
  'back': 'Stand behind the truck. Show the whole back and the rear plate.',
  'left': 'Step back so the whole left side fits in the photo.',
  'right': 'Step back so the whole right side fits in the photo.',
  'cab': 'Inside the cab: the seats and dashboard.',
  'plate': 'Close up of the number plate. Every letter must be readable.',
  'tyres': 'A close up of the tyres so we can see their condition.',
  'registration': 'The registration book page with the plate number.',
  'insurance': 'Your insurance certificate or disc.',
};

/// ID (and licence) photos and optional documents.
class VerifyPhotosScreen extends StatefulWidget {
  const VerifyPhotosScreen({super.key});

  @override
  State<VerifyPhotosScreen> createState() => _VerifyPhotosScreenState();
}

class _VerifyPhotosScreenState extends State<VerifyPhotosScreen> {
  final _api = VerificationApi.instance;
  final Set<String> _busy = {};

  Future<void> _take(PhotoKind k, bool editable) async {
    if (!editable) return;
    final path = await pickPhoto(context, title: k.label, tip: _docTips[k.kind]);
    if (path == null || !mounted) return;
    setState(() => _busy.add(k.kind));
    try {
      await _api.uploadPhoto(k.kind, path);
    } catch (e) {
      if (mounted) showError(context, _api.errorOf(e, 'Upload failed. Try again.'));
    } finally {
      if (mounted) setState(() => _busy.remove(k.kind));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(title: const Text('ID documents')),
      body: ValueListenableBuilder<VerificationRecord?>(
        valueListenable: _api.record,
        builder: (context, r, _) {
          if (r == null) return const Center(child: CircularProgressIndicator());
          final kinds = r.photoKinds.where((k) => !faceKinds.contains(k.kind)).toList();
          final needed = kinds.where((k) => k.required).toList();
          final optional = kinds.where((k) => !k.required).toList();
          return ListView(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 30 + MediaQuery.of(context).padding.bottom),
            children: [
              Text(
                'Take clear photos of the real documents. No photocopies or screenshots.',
                style: TextStyle(height: 1.4, color: AppTheme.secondaryText(context)),
              ),
              const VerifySection('Required'),
              _grid(needed, r),
              if (optional.isNotEmpty) ...[
                const VerifySection('Optional',
                    subtitle: 'These help us approve you faster.'),
                _grid(optional, r),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _grid(List<PhotoKind> kinds, VerificationRecord r) {
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 14,
      crossAxisSpacing: 12,
      childAspectRatio: 0.98,
      children: [
        for (final k in kinds)
          PhotoTile(
            label: k.label,
            photo: r.photos[k.kind],
            required: k.required,
            busy: _busy.contains(k.kind),
            icon: Icons.credit_card_rounded,
            onTap: r.editable ? () => _take(k, r.editable) : null,
          ),
      ],
    );
  }
}

/// Photos of every truck: each side, the cab, the plate and the papers.
class VerifyTrucksScreen extends StatefulWidget {
  const VerifyTrucksScreen({super.key});

  @override
  State<VerifyTrucksScreen> createState() => _VerifyTrucksScreenState();
}

class _VerifyTrucksScreenState extends State<VerifyTrucksScreen> {
  final _api = VerificationApi.instance;
  final Set<String> _busy = {};

  Future<void> _take(VerifyTruck t, PhotoKind k) async {
    final path = await pickPhoto(context, title: '${t.plate} · ${k.label}', tip: _truckTips[k.kind]);
    if (path == null || !mounted) return;
    final id = '${t.id}/${k.kind}';
    setState(() => _busy.add(id));
    try {
      await _api.uploadTruckPhoto(t.id, k.kind, path);
    } catch (e) {
      if (mounted) showError(context, _api.errorOf(e, 'Upload failed. Try again.'));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _addTruck() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const AddVehicleScreen()));
    try {
      await _api.load();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(title: const Text('Truck photos')),
      body: ValueListenableBuilder<VerificationRecord?>(
        valueListenable: _api.record,
        builder: (context, r, _) {
          if (r == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 30 + MediaQuery.of(context).padding.bottom),
            children: [
              Text(
                'Photograph your truck in daylight so we can see its condition. Shippers trust trucks we have checked.',
                style: TextStyle(height: 1.4, color: AppTheme.secondaryText(context)),
              ),
              if (r.trucks.isEmpty) ...[
                const SizedBox(height: 28),
                Icon(Icons.local_shipping_rounded, size: 56, color: AppTheme.secondaryText(context)),
                const SizedBox(height: 10),
                Text('No truck yet',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTheme.primaryText(context))),
                const SizedBox(height: 4),
                Text('Add the truck you drive first.',
                    textAlign: TextAlign.center, style: TextStyle(color: AppTheme.secondaryText(context))),
              ],
              for (final t in r.trucks) ...[
                VerifySection(
                  t.plate,
                  subtitle: [truckTypeLabel(t.truckType), if (t.makeModel.isNotEmpty) t.makeModel].join(' · '),
                ),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.98,
                  children: [
                    for (final k in r.vehiclePhotoKinds)
                      PhotoTile(
                        label: k.label,
                        photo: t.photos[k.kind],
                        required: k.required,
                        busy: _busy.contains('${t.id}/${k.kind}'),
                        onTap: () => _take(t, k),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: _addTruck,
                icon: const Icon(Icons.add_rounded),
                label: Text(r.trucks.isEmpty ? 'Add my truck' : 'Add another truck'),
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              ),
            ],
          );
        },
      ),
    );
  }
}
