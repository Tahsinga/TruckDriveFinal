import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../../core/cities.dart';
import '../../core/theme.dart';
import '../../widgets/search_select_field.dart';
import '../../widgets/truck_type_field.dart';
import '../../models/models.dart';
import '../../providers/market_provider.dart';
import '../../services/route_service.dart';
import 'location_picker_screen.dart';

/// Editable draft of one place on the route while the form is open: a
/// country and city, a description of the exact spot, and optionally a pin on the map.
class _StopDraft {
  String stopType;
  String country = '';
  City? city;
  final TextEditingController details;
  double? pinLat;
  double? pinLng;

  _StopDraft({required this.stopType}) : details = TextEditingController();

  factory _StopDraft.from(String stopType, String place, double? lat, double? lng) {
    final (city, details) = splitPlace(place);
    final draft = _StopDraft(stopType: stopType)
      ..country = city?.country ?? ''
      ..city = city;
    // Text older versions of the app filled in by themselves.
    if (details != 'Pickup location selected' && details != 'Drop-off location selected') {
      draft.details.text = details;
    }
    // The city centre is only a stand-in, not a pin the shipper chose.
    if (city == null || lat != city.lat || lng != city.lng) {
      draft.pinLat = lat;
      draft.pinLng = lng;
    }
    return draft;
  }

  bool get isPickup => stopType == 'pickup';
  bool get hasPin => pinLat != null && pinLng != null;
  LatLng? get pin => hasPin ? LatLng(pinLat!, pinLng!) : null;
  LatLng? get cityCenter => city == null ? null : LatLng(city!.lat, city!.lng);

  /// The pin if there is one, otherwise the middle of the city.
  LatLng? get point => pin ?? cityCenter;

  /// Only read once the form is valid, so a city is chosen.
  String get place => joinPlace(city!, details.text);

  void dispose() => details.dispose();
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
  final _budget = TextEditingController();
  final _desc = TextEditingController();

  String _truck = '';
  DateTime _pickup = DateTime.now().add(const Duration(days: 1));
  bool _saving = false;
  XFile? _imageFile;
  final ImagePicker _picker = ImagePicker();

  double? _estDistanceKm;
  bool _loadingRoute = false;
  int _routeRequest = 0;
  String? _existingImageUrl;

  bool _multiStop = false;

  /// First is the pickup, last the drop-off; any in between are only used
  /// when [_multiStop] is on.
  final List<_StopDraft> _stopDrafts = [];

  @override
  void initState() {
    super.initState();
    final load = widget.existingLoad;
    if (load != null) {
      _title.text = load.title;
      _cargo.text = load.cargoType;
      _weight.text = load.weightKg.toString();
      _budget.text = load.budget?.toString() ?? '';
      _desc.text = load.description;
      _truck = load.requiredTruckType;
      _existingImageUrl = load.image;
      if (load.pickupDate.isNotEmpty) {
        final parsed = DateTime.tryParse(load.pickupDate);
        if (parsed != null) _pickup = parsed;
      }
      if (load.isMultiStop && load.stops.isNotEmpty) {
        _multiStop = true;
        _stopDrafts.addAll(
          load.stops.map((s) => _StopDraft.from(s.stopType, s.label, s.lat, s.lng)),
        );
      } else {
        _stopDrafts.addAll([
          _StopDraft.from('pickup', load.origin, load.originLat, load.originLng),
          _StopDraft.from('dropoff', load.destination, load.destLat, load.destLng),
        ]);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateRoute());
    } else {
      _stopDrafts.addAll([
        _StopDraft(stopType: 'pickup'),
        _StopDraft(stopType: 'dropoff'),
      ]);
    }
  }

  void _addStop() {
    setState(() {
      // Inserted just before the last stop, which always stays the final
      // drop-off -- new stops are additional waypoints along the way.
      _stopDrafts.insert(_stopDrafts.length - 1, _StopDraft(stopType: 'dropoff'));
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

  Future<void> _pickOnMap(_StopDraft draft) async {
    // Show the other end of the trip while choosing the pickup or drop-off.
    final other = draft == _stopDrafts.first
        ? _stopDrafts.last
        : draft == _stopDrafts.last
        ? _stopDrafts.first
        : null;
    final result = await Navigator.push<LatLng?>(
      context,
      MaterialPageRoute(
        builder: (_) => LocationPickerScreen(
          title: draft.isPickup ? 'Pick pickup location' : 'Pick drop-off location',
          isPickup: draft.isPickup,
          initialLocation: draft.pin,
          cityCenter: draft.cityCenter,
          fixedPoint: other?.point,
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      draft.pinLat = result.latitude;
      draft.pinLng = result.longitude;
    });
    _updateRoute();
  }

  Future<void> _updateRoute() async {
    final start = _stopDrafts.first.point;
    final end = _stopDrafts.last.point;
    final request = ++_routeRequest;
    if (start == null || end == null) {
      setState(() {
        _estDistanceKm = null;
        _loadingRoute = false;
      });
      return;
    }

    setState(() => _loadingRoute = true);
    try {
      final info = await RouteService.getRoute(start, end);
      // A newer choice may have replaced this one while it loaded.
      if (!mounted || request != _routeRequest) return;
      setState(() {
        _estDistanceKm = info.distanceMeters / 1000;
        _loadingRoute = false;
      });
    } catch (e) {
      if (!mounted || request != _routeRequest) return;
      setState(() {
        _estDistanceKm = null;
        _loadingRoute = false;
      });
      debugPrint('Route error: $e');
    }
  }

  @override
  void dispose() {
    for (final c in [_title, _cargo, _weight, _budget, _desc]) {
      c.dispose();
    }
    for (final s in _stopDrafts) {
      s.dispose();
    }
    super.dispose();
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

  Future<void> _submit() async {
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      // The button is at the bottom, so bring the missing field into view.
      Scrollable.ensureVisible(
        invalid.first.context,
        alignment: 0.1,
        duration: const Duration(milliseconds: 300),
      );
      return;
    }
    if (_imageFile == null && _existingImageUrl == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please upload a photo of the load'),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    setState(() => _saving = true);
    final market = context.read<MarketProvider>();

    final from = _stopDrafts.first, to = _stopDrafts.last;
    final payload = {
      'title': _title.text.trim(),
      'cargo_type': _cargo.text.trim(),
      'weight_kg': _weight.text.trim(),
      'required_truck_type': _truck,
      // For multi-stop loads the server sets these again from the stops.
      'origin': from.place,
      'destination': to.place,
      'pickup_date': DateFormat('yyyy-MM-dd').format(_pickup),
      'origin_lat': from.point!.latitude,
      'origin_lng': from.point!.longitude,
      'dest_lat': to.point!.latitude,
      'dest_lng': to.point!.longitude,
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
                  'label': s.place,
                  'lat': s.point!.latitude,
                  'lng': s.point!.longitude,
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
                TruckTypeField(
                  label: 'Truck type required',
                  value: _truck,
                  onChanged: (t) => setState(() => _truck = t),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _multiStop,
                  onChanged: (v) => setState(() => _multiStop = v),
                  title: const Text('Multiple stops'),
                  subtitle: const Text(
                    'Add extra pickup/drop-off points along the route',
                  ),
                ),
                const SizedBox(height: 16),
                if (!_multiStop) ...[
                  _placeEditor(_stopDrafts.first),
                  const SizedBox(height: 24),
                  _placeEditor(_stopDrafts.last),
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
                  leading: const Icon(Icons.event, color: AppTheme.lime),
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
                            : AppTheme.lime,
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
                                color: AppTheme.lime.withValues(alpha: 0.5),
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

    return Container(
      key: ObjectKey(draft),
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
                    color: AppTheme.lime,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: isFirst || isLast
                ? Chip(
                  label: Text(draft.isPickup ? 'Pickup' : 'Drop-off'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                )
                : SegmentedButton<String>(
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
                  ),
                ),
              ),
              if (!isFirst && !isLast)
                IconButton(
                  onPressed: () => _removeStop(index),
                  icon: const Icon(Icons.close, size: 20),
                  tooltip: 'Remove stop',
                  color: AppTheme.secondaryText(context),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _placeEditor(draft),
        ],
      ),
    );
  }

  /// Country, city, description of the exact spot, and an optional map pin.
  Widget _placeEditor(_StopDraft draft) {
    final name = draft.isPickup ? 'Pickup' : 'Drop-off';
    return Column(
      key: ObjectKey(draft),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SearchSelectField(
          label: '$name country',
          hint: 'Select a country',
          searchHint: 'Search countries',
          notFound: 'No country found. Try another word.',
          icon: Icons.public_rounded,
          options: countries,
          value: draft.country,
          onChanged: (country) {
            if (country == draft.country) return;
            setState(() {
              if (draft.city != null) draft.pinLat = draft.pinLng = null;
              draft.country = country;
              draft.city = null;
            });
            _updateRoute();
          },
        ),
        const SizedBox(height: 18),
        SearchSelectField(
          label: '$name city',
          hint: draft.country.isEmpty ? 'Select the country first' : 'Select a city or town',
          enabled: draft.country.isNotEmpty,
          searchHint: 'Search cities and towns',
          notFound: 'No city found. Choose the nearest town.',
          icon: Icons.location_city_rounded,
          options: cities.where((c) => c.country == draft.country).toList(),
          value: draft.city?.key ?? '',
          onChanged: (name) {
            final city = cityByName(name);
            if (city == draft.city) return;
            setState(() {
              // A pin set for another city no longer applies. Older loads
              // have a pin but no city yet, so those keep theirs.
              if (draft.city != null) draft.pinLat = draft.pinLng = null;
              draft.city = city;
            });
            _updateRoute();
          },
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: draft.details,
          minLines: 2,
          maxLines: 3,
          maxLength: 120,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: draft.isPickup
                ? 'Describe the pickup place'
                : 'Describe the drop-off place',
            hintText: draft.isPickup
                ? 'e.g. GMB depot, Aspindale, use gate 3'
                : 'e.g. Warehouse 5, Belmont, next to the garage',
            alignLabelWithHint: true,
          ),
          validator: (v) {
            final text = v?.trim() ?? '';
            if (text.isEmpty) return 'Describe the place so the driver can find it';
            if (text.length > 120) return 'Use 120 letters or fewer';
            return null;
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _pickOnMap(draft),
          icon: Icon(
            draft.hasPin ? Icons.check_circle : Icons.add_location_alt_outlined,
            color: draft.hasPin ? AppTheme.lime : Colors.white70,
          ),
          label: Text(draft.hasPin ? '$name set on map' : 'Set on map (optional)'),
        ),
      ],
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
