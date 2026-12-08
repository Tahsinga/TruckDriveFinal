import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../core/theme.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../services/route_service.dart';
import 'location_picker_screen.dart';

const truckTypes = [
  'flatbed',
  'tipper',
  'box',
  'tanker',
  'refrigerated',
  'lowbed',
  'curtain',
];

/// Editable draft of one LoadStop while the form is open.
class _StopDraft {
  final TextEditingController label;
  String stopType;
  double? lat;
  double? lng;

  _StopDraft({required this.stopType, String label = '', this.lat, this.lng})
    : label = TextEditingController(text: label);

  factory _StopDraft.fromLoadStop(LoadStop s) => _StopDraft(
    stopType: s.stopType,
    label: s.label,
    lat: s.lat,
    lng: s.lng,
  );

  void dispose() => label.dispose();
}

class PostLoadScreen extends StatefulWidget {
  final Load? existingLoad;
  const PostLoadScreen({super.key, this.existingLoad});

  bool get isEditing => existingLoad != null;

  @override
  State<PostLoadScreen> createState() => _PostLoadScreenState();
}

class _PostLoadScreenState extends State<PostLoadScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _cargo = TextEditingController();
  final _weight = TextEditingController();
  final _origin = TextEditingController();
  final _dest = TextEditingController();
  final _budget = TextEditingController();
  final _desc = TextEditingController();

  String _truck = 'flatbed';
  DateTime _pickup = DateTime.now().add(const Duration(days: 1));
  double? _originLat, _originLng;
  double? _destLat, _destLng;
  bool _saving = false;
  XFile? _imageFile;
  final ImagePicker _picker = ImagePicker();

  double? _estDistanceKm;
  bool _loadingRoute = false;
  String? _existingImageUrl;

  bool _multiStop = false;
  final List<_StopDraft> _stopDrafts = [];

  @override
  void initState() {
    super.initState();
    final load = widget.existingLoad;
    if (load != null) {
      _title.text = load.title;
      _cargo.text = load.cargoType;
      _weight.text = load.weightKg.toString();
      _origin.text = load.origin;
      _dest.text = load.destination;
      _budget.text = load.budget?.toString() ?? '';
      _desc.text = load.description;
      _truck = load.requiredTruckType;
      _originLat = load.originLat;
      _originLng = load.originLng;
      _destLat = load.destLat;
      _destLng = load.destLng;
      _existingImageUrl = load.image;
      if (load.pickupDate.isNotEmpty) {
        final parsed = DateTime.tryParse(load.pickupDate);
        if (parsed != null) _pickup = parsed;
      }
      if (load.isMultiStop && load.stops.isNotEmpty) {
        _multiStop = true;
        _stopDrafts.addAll(load.stops.map(_StopDraft.fromLoadStop));
      }
      if (_originLat != null && _destLat != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _updateRoute());
      }
    }
  }

  void _addStop() {
    setState(() {
      // Inserted just before the last stop, which always stays the final
      // drop-off -- new stops are additional waypoints along the way.
      final insertIndex = _stopDrafts.isEmpty ? 0 : _stopDrafts.length - 1;
      _stopDrafts.insert(insertIndex, _StopDraft(stopType: 'dropoff'));
    });
  }

  void _removeStop(int index) {
    // The first (pickup) and last (drop-off) stops anchor the route and
    // can't be removed, only edited -- keeps the pickup-first/dropoff-last
    // rule satisfied by construction instead of needing re-validation.
    if (index == 0 || index == _stopDrafts.length - 1) return;
    setState(() {
      _stopDrafts[index].dispose();
      _stopDrafts.removeAt(index);
    });
  }

  void _toggleMultiStop(bool value) {
    setState(() {
      _multiStop = value;
      if (value && _stopDrafts.isEmpty) {
        // Seed from whatever single origin/destination was already entered
        // so switching the toggle doesn't lose data.
        _stopDrafts.add(
          _StopDraft(
            stopType: 'pickup',
            label: _origin.text,
            lat: _originLat,
            lng: _originLng,
          ),
        );
        _stopDrafts.add(
          _StopDraft(
            stopType: 'dropoff',
            label: _dest.text,
            lat: _destLat,
            lng: _destLng,
          ),
        );
      }
    });
    _updateRoute();
  }

  Future<void> _pickStopLocation(int index) async {
    final draft = _stopDrafts[index];
    final result = await Navigator.push<LatLng?>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          title: draft.stopType == 'pickup'
              ? 'Pick pickup location'
              : 'Pick drop-off location',
          isPickup: draft.stopType == 'pickup',
          initialLocation: draft.lat != null && draft.lng != null
              ? LatLng(draft.lat!, draft.lng!)
              : null,
        ),
      ),
    );
    if (result == null) return;
    setState(() {
      draft.lat = result.latitude;
      draft.lng = result.longitude;
      if (draft.label.text.trim().isEmpty) {
        draft.label.text = draft.stopType == 'pickup'
            ? 'Pickup location selected'
            : 'Drop-off location selected';
      }
    });
    _updateRoute();
  }

  Future<void> _updateRoute() async {
    LatLng? start;
    LatLng? end;
    if (_multiStop) {
      if (_stopDrafts.length >= 2) {
        final first = _stopDrafts.first;
        final last = _stopDrafts.last;
        if (first.lat != null && last.lat != null) {
          start = LatLng(first.lat!, first.lng!);
          end = LatLng(last.lat!, last.lng!);
        }
      }
    } else if (_originLat != null && _destLat != null) {
      start = LatLng(_originLat!, _originLng!);
      end = LatLng(_destLat!, _destLng!);
    }

    if (start == null || end == null) {
      setState(() => _estDistanceKm = null);
      return;
    }

    setState(() => _loadingRoute = true);
    try {
      final info = await RouteService.getRoute(start, end);
      setState(() {
        _estDistanceKm = info.distanceMeters / 1000;
        _loadingRoute = false;
      });
    } catch (e) {
      setState(() => _loadingRoute = false);
      debugPrint('Route error: $e');
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _cargo, _weight, _origin, _dest, _budget, _desc]) {
      c.dispose();
    }
    for (final s in _stopDrafts) {
      s.dispose();
    }
    super.dispose();
  }

  Future<void> _pickLocation(bool isOrigin) async {
    final result = await Navigator.push<LatLng?>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          title: isOrigin ? 'Pick pickup location' : 'Pick drop-off location',
          isPickup: isOrigin,
          initialLocation: isOrigin && _originLat != null && _originLng != null
              ? LatLng(_originLat!, _originLng!)
              : !isOrigin && _destLat != null && _destLng != null
              ? LatLng(_destLat!, _destLng!)
              : null,
          fixedPoint: isOrigin
              ? (_destLat != null ? LatLng(_destLat!, _destLng!) : null)
              : (_originLat != null ? LatLng(_originLat!, _originLng!) : null),
        ),
      ),
    );

    if (result == null) return;
    setState(() {
      if (isOrigin) {
        _originLat = result.latitude;
        _originLng = result.longitude;
        _origin.text = 'Pickup location selected';
      } else {
        _destLat = result.latitude;
        _destLng = result.longitude;
        _dest.text = 'Drop-off location selected';
      }
    });
    _updateRoute();
  }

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

    final pickedFile = await _picker.pickImage(
      source: source,
      imageQuality: 70,
      maxWidth: 1000,
    );
    if (pickedFile != null) {
      setState(() => _imageFile = pickedFile);
    }
  }

  /// Mirrors the backend's validation (LoadSerializer.validate_stops) so the
  /// shipper gets an immediate message instead of a round-trip 400.
  String? _stopsValidationError() {
    if (!_multiStop) return null;
    if (_stopDrafts.length < 2) {
      return 'A route needs at least two stops (one pickup, one drop-off).';
    }
    if (_stopDrafts.first.stopType != 'pickup') {
      return 'The first stop must be a pickup.';
    }
    if (_stopDrafts.last.stopType != 'dropoff') {
      return 'The last stop must be a drop-off.';
    }
    for (final s in _stopDrafts) {
      if (s.label.text.trim().isEmpty || s.lat == null || s.lng == null) {
        return 'Every stop needs a location — pick it on the map.';
      }
    }
    return null;
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (_imageFile == null && _existingImageUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload a photo of the load'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    final stopsError = _stopsValidationError();
    if (stopsError != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(stopsError), backgroundColor: Colors.redAccent),
      );
      return;
    }
    setState(() => _saving = true);
    final market = context.read<MarketProvider>();

    final payload = {
      'title': _title.text.trim(),
      'cargo_type': _cargo.text.trim(),
      'weight_kg': _weight.text.trim(),
      'required_truck_type': _truck,
      // When multi-stop, origin/destination/lat-lng are derived server-side
      // from the first/last stop (see LoadSerializer._sync_stops) -- these
      // are just placeholders so the required-field validation upstream
      // doesn't complain; they get overwritten immediately.
      'origin': _multiStop ? _stopDrafts.first.label.text.trim() : _origin.text.trim(),
      'destination': _multiStop ? _stopDrafts.last.label.text.trim() : _dest.text.trim(),
      'pickup_date': DateFormat('yyyy-MM-dd').format(_pickup),
      if (!_multiStop && _originLat != null) 'origin_lat': _originLat,
      if (!_multiStop && _originLng != null) 'origin_lng': _originLng,
      if (!_multiStop && _destLat != null) 'dest_lat': _destLat,
      if (!_multiStop && _destLng != null) 'dest_lng': _destLng,
      if (_budget.text.trim().isNotEmpty) 'budget': _budget.text.trim(),
      'description': _desc.text.trim(),
      if (_imageFile != null) 'image': _imageFile!.path,
      if (_estDistanceKm != null)
        'estimated_distance_km': double.parse(_estDistanceKm!.toStringAsFixed(2)),
      // Sent as a JSON string, not a raw list -- every load post goes
      // through Dio's multipart FormData (a photo is required), and
      // multipart has no native way to carry a list of objects. The
      // backend's LoadSerializer.to_internal_value decodes this back into
      // a list either way (multipart or plain JSON).
      if (_multiStop)
        'stops': jsonEncode(
          _stopDrafts
              .map(
                (s) => {
                  'stop_type': s.stopType,
                  'label': s.label.text.trim(),
                  if (s.lat != null) 'lat': s.lat,
                  if (s.lng != null) 'lng': s.lng,
                },
              )
              .toList(),
        ),
    };

    bool ok;
    if (widget.isEditing) {
      ok = await market.updateLoad(widget.existingLoad!.id, payload);
    } else {
      ok = await market.postLoad(payload);
    }

    setState(() => _saving = false);
    if (ok && mounted) {
      Navigator.pop(context);
    } else if (mounted && market.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(market.error!),
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(title: Text(widget.isEditing ? 'Edit load' : 'Post a load')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _field(_title, 'Title', 'e.g. Maize to Bulawayo'),
                _field(_cargo, 'Cargo type', 'e.g. Grain, cement, steel'),
                _field(
                  _weight,
                  'Weight (kg)',
                  'e.g. 28000',
                  keyboard: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                ),
                const SizedBox(height: 8),
                Text(
                  'Truck type required',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppTheme.secondaryText(context),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: truckTypes
                      .map(
                        (t) => ChoiceChip(
                          label: Text(t),
                          selected: _truck == t,
                          onSelected: (_) => setState(() => _truck = t),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _multiStop,
                  onChanged: _toggleMultiStop,
                  title: const Text('Multiple stops'),
                  subtitle: const Text(
                    'Add extra pickup/drop-off points along the route',
                  ),
                ),
                const SizedBox(height: 8),
                if (!_multiStop) ...[
                  _field(_origin, 'Pickup (origin)', 'e.g. Harare'),
                  OutlinedButton.icon(
                    onPressed: () => _pickLocation(true),
                    icon: Icon(
                      _originLat == null
                          ? Icons.add_location_alt_outlined
                          : Icons.check_circle,
                      color: _originLat == null ? AppTheme.teal : Colors.green,
                    ),
                    label: Text(
                      _originLat == null
                          ? 'Select pickup on map'
                          : 'Pickup location selected',
                    ),
                  ),
                  const SizedBox(height: 16),
                  _field(_dest, 'Drop-off (destination)', 'e.g. Bulawayo'),
                  OutlinedButton.icon(
                    onPressed: () => _pickLocation(false),
                    icon: Icon(
                      _destLat == null
                          ? Icons.add_location_alt_outlined
                          : Icons.check_circle,
                      color: _destLat == null ? AppTheme.teal : Colors.green,
                    ),
                    label: Text(
                      _destLat == null
                          ? 'Select drop-off on map'
                          : 'Drop-off location selected',
                    ),
                  ),
                ] else
                  _buildStopsEditor(),
                const SizedBox(height: 16),
                if (_loadingRoute) ...[
                  const LinearProgressIndicator(minHeight: 2),
                  const SizedBox(height: 16),
                ],
                const SizedBox(height: 4),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event, color: AppTheme.teal),
                  title: const Text('Pickup date'),
                  subtitle: Text(DateFormat('EEE, d MMM yyyy').format(_pickup)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: _pickup,
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 120)),
                    );
                    if (d != null) setState(() => _pickup = d);
                  },
                ),
                // Drivers see this price on the live request card.
                _field(
                  _budget,
                  'Price you will pay (\$)',
                  'e.g. 800',
                  keyboard: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
                  ],
                ),
                _field(
                  _desc,
                  'Notes (optional)',
                  'Any special handling',
                  required: false,
                  maxLines: 3,
                ),
                const SizedBox(height: 8),
                Text(
                  'Load Photo (Required)',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppTheme.secondaryText(context),
                  ),
                ),
                const SizedBox(height: 8),
                InkWell(
                  onTap: _pickImage,
                  child: Container(
                    height: 180,
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: AppTheme.surface(context),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: (_imageFile == null && _existingImageUrl == null)
                            ? AppTheme.border(context)
                            : AppTheme.teal,
                        width: (_imageFile == null && _existingImageUrl == null) ? 1 : 2,
                      ),
                    ),
                    child: (_imageFile != null || _existingImageUrl != null)
                        ? Stack(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: _imageFile != null
                                  ? Image.file(
                                      File(_imageFile!.path),
                                      width: double.infinity,
                                      height: 180,
                                      fit: BoxFit.cover,
                                    )
                                  : Image.network(
                                      _existingImageUrl!,
                                      width: double.infinity,
                                      height: 180,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const Center(
                                        child: Icon(Icons.broken_image, color: Colors.grey),
                                      ),
                                    ),
                              ),
                              Positioned(
                                top: 8,
                                right: 8,
                                child: IconButton.filled(
                                  onPressed: () =>
                                      setState(() {
                                        _imageFile = null;
                                        _existingImageUrl = null;
                                      }),
                                  icon: const Icon(Icons.close),
                                  style: IconButton.styleFrom(
                                    backgroundColor: Colors.black54,
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_a_photo_outlined,
                                size: 40,
                                color: AppTheme.teal.withValues(alpha: 0.5),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                'Tap to take or upload a photo',
                                style: TextStyle(
                                  color: AppTheme.secondaryText(context),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? const SizedBox(
                          height: 22,
                          width: 22,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2.5,
                          ),
                        )
                      : Text(widget.isEditing ? 'Save changes' : 'Post load & collect bids'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStopsEditor() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < _stopDrafts.length; i++) _stopRow(i),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: _addStop,
          icon: const Icon(Icons.add),
          label: const Text('Add stop'),
        ),
      ],
    );
  }

  Widget _stopRow(int index) {
    final draft = _stopDrafts[index];
    final isFirst = index == 0;
    final isLast = index == _stopDrafts.length - 1;
    final isPickup = draft.stopType == 'pickup';
    final hasLocation = draft.lat != null && draft.lng != null;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.surface(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.border(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 12,
                backgroundColor: AppTheme.softAccent(context),
                child: Text(
                  '${index + 1}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.teal,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (isFirst || isLast)
                Chip(
                  label: Text(isPickup ? 'Pickup' : 'Drop-off'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
              else
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'pickup', label: Text('Pickup')),
                    ButtonSegment(value: 'dropoff', label: Text('Drop-off')),
                  ],
                  selected: {draft.stopType},
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    visualDensity: VisualDensity.compact,
                  ),
                  onSelectionChanged: (value) {
                    if (value.isEmpty) return;
                    setState(() => draft.stopType = value.first);
                  },
                ),
              const Spacer(),
              if (!isFirst && !isLast)
                IconButton(
                  onPressed: () => _removeStop(index),
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'Remove stop',
                  color: AppTheme.secondaryText(context),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            controller: draft.label,
            decoration: const InputDecoration(
              labelText: 'Address / description',
              hintText: 'e.g. Warehouse, 12 Samora Machel Ave',
            ),
            validator: (v) => (v == null || v.trim().isEmpty)
                ? 'Required'
                : null,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _pickStopLocation(index),
            icon: Icon(
              hasLocation ? Icons.check_circle : Icons.add_location_alt_outlined,
              color: hasLocation ? Colors.green : AppTheme.teal,
              size: 18,
            ),
            label: Text(hasLocation ? 'Location set' : 'Pick on map'),
          ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController c,
    String label,
    String hint, {
    TextInputType? keyboard,
    bool required = true,
    int maxLines = 1,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: TextFormField(
        controller: c,
        keyboardType: keyboard,
        maxLines: maxLines,
        inputFormatters: inputFormatters,
        decoration: InputDecoration(labelText: label, hintText: hint),
        validator: required
            ? (v) {
                if (v == null || v.trim().isEmpty) return '$label is required';
                // Number fields must be a real amount above zero.
                if (keyboard != null &&
                    keyboard != TextInputType.text &&
                    keyboard.decimal == true &&
                    (double.tryParse(v.trim()) ?? 0) <= 0) {
                  return 'Enter an amount above 0';
                }
                return null;
              }
            : null,
      ),
    );
  }
}
