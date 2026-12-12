import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/id_number.dart';
import '../../core/theme.dart';
import '../../core/verification_api.dart';
import '../../providers/auth_provider.dart';
import 'verify_widgets.dart';

enum DetailsSection { personal, nextOfKin }

/// Personal details (with licence for drivers, business for shippers), or next of kin.
class VerifyDetailsScreen extends StatefulWidget {
  const VerifyDetailsScreen({super.key, required this.section});

  final DetailsSection section;

  @override
  State<VerifyDetailsScreen> createState() => _VerifyDetailsScreenState();
}

class _VerifyDetailsScreenState extends State<VerifyDetailsScreen> {
  final _api = VerificationApi.instance;
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _c = {};
  bool _saving = false;

  static const _genders = ['Male', 'Female'];
  static const _relations = ['Spouse', 'Parent', 'Brother', 'Sister', 'Child', 'Relative', 'Friend'];

  bool get _kin => widget.section == DetailsSection.nextOfKin;

  TextEditingController _ctl(String key) =>
      _c.putIfAbsent(key, () => TextEditingController(text: _api.record.value?.detail(key) ?? ''));

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final body = <String, dynamic>{};
    _c.forEach((k, c) {
      final v = c.text.trim();
      if (k == 'years_driving') {
        body[k] = v.isEmpty ? null : int.tryParse(v);
      } else if (k == 'date_of_birth' || k == 'license_expiry') {
        body[k] = v.isEmpty ? null : v;
      } else {
        body[k] = v;
      }
    });
    try {
      await _api.saveDetails(body);
      if (!mounted) return;
      context.read<AuthProvider>().refreshMe();
      Navigator.pop(context);
    } catch (e) {
      if (mounted) showError(context, _api.errorOf(e, 'Could not save. Try again.'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pickDate(String key, {required bool future}) async {
    final now = DateTime.now();
    final current = DateTime.tryParse(_ctl(key).text);
    final picked = await showDatePicker(
      context: context,
      initialDate: current ?? (future ? now.add(const Duration(days: 365)) : DateTime(now.year - 30)),
      firstDate: future ? DateTime(now.year - 1) : DateTime(now.year - 90),
      lastDate: future ? DateTime(now.year + 20) : DateTime(now.year - 16),
      helpText: future ? 'Licence expiry date' : 'Date of birth',
    );
    if (picked != null) {
      final s = '${picked.year.toString().padLeft(4, '0')}-'
          '${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
      setState(() => _ctl(key).text = s);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _api.record.value;
    final user = context.watch<AuthProvider>().user;
    final isDriver = user?.isDriver ?? false;
    final editable = r?.editable ?? true;
    final hasCompany = (r?.detail('company_name') ?? '').isNotEmpty;

    return Scaffold(
      backgroundColor: AppTheme.background(context),
      appBar: AppBar(title: Text(_kin ? 'Next of kin' : 'Personal details')),
      body: Form(
        key: _form,
        child: ListView(
          padding: EdgeInsets.fromLTRB(20, 4, 20, 30 + MediaQuery.of(context).padding.bottom),
          children: [
            if (!editable)
              const _Note('Your details are locked while they are reviewed or after approval. Contact support to change them.'),
            if (_kin) ...[
              Text(
                'Who should we contact if something happens to you on the road? Use someone who will answer the phone.',
                style: TextStyle(height: 1.4, color: AppTheme.secondaryText(context)),
              ),
              const SizedBox(height: 16),
              _field('next_of_kin_name', 'Full name', editable, required: true,
                  icon: Icons.person_rounded, caps: TextCapitalization.words),
              _chips('next_of_kin_relationship', 'Relationship to you', _relations, editable),
              _field('next_of_kin_phone', 'Phone number', editable, required: true,
                  icon: Icons.phone_rounded, keyboard: TextInputType.phone, phone: true),
              _field('next_of_kin_address', 'Home address (optional)', editable,
                  icon: Icons.home_rounded, caps: TextCapitalization.words),
            ] else ...[
              const VerifySection('About you', subtitle: 'Write your names exactly as they are on your ID.'),
              _field('first_name', 'First name(s)', editable, required: true,
                  icon: Icons.person_rounded, caps: TextCapitalization.words),
              _field('last_name', 'Surname', editable, required: true,
                  icon: Icons.person_outline_rounded, caps: TextCapitalization.words),
              _date('date_of_birth', 'Date of birth', editable, future: false),
              _chips('gender', 'Gender', _genders, editable, required: false),
              _field('national_id_number', 'National ID number', editable, required: true,
                  icon: Icons.badge_rounded, caps: TextCapitalization.characters,
                  hint: zimIdExample,
                  helper: 'Write it like $zimIdExample: no spaces, and leave out CIT or any letters after it.',
                  formatters: [ZimIdFormatter(active: () => isZimbabwe(_ctl('country').text))],
                  check: (t) => isZimbabwe(_ctl('country').text) && !zimIdPattern.hasMatch(t)
                      ? 'Write it like $zimIdExample'
                      : null),
              _field('phone', 'Phone number', editable, required: true,
                  icon: Icons.phone_rounded, keyboard: TextInputType.phone, phone: true),
              const VerifySection('Where you live'),
              _field('home_address', 'Home address', editable, required: true,
                  icon: Icons.home_rounded, caps: TextCapitalization.words),
              _field('city', 'City or town', editable, required: true,
                  icon: Icons.location_city_rounded, caps: TextCapitalization.words),
              _field('country', 'Country', editable, required: true,
                  icon: Icons.flag_rounded, caps: TextCapitalization.words),
              if (isDriver) ...[
                const VerifySection('Driver\'s licence'),
                _field('license_number', 'Licence number', editable, required: true,
                    icon: Icons.credit_card_rounded, caps: TextCapitalization.characters),
                _field('license_class', 'Licence class (e.g. Class 2)', editable, required: true,
                    icon: Icons.local_shipping_rounded, caps: TextCapitalization.characters),
                _date('license_expiry', 'Expiry date', editable, future: true),
                _field('years_driving', 'Years driving trucks (optional)', editable,
                    icon: Icons.timeline_rounded, keyboard: TextInputType.number),
              ] else ...[
                const VerifySection('Business (optional)',
                    subtitle: 'Fill this in if you send goods for a company.'),
                _field('company_name', 'Company name', editable,
                    icon: Icons.apartment_rounded, caps: TextCapitalization.words),
                if (hasCompany || _ctl('company_name').text.isNotEmpty) ...[
                  _field('company_reg_number', 'Company registration number', editable,
                      required: true, icon: Icons.numbers_rounded, caps: TextCapitalization.characters),
                  _field('company_address', 'Company address', editable,
                      icon: Icons.place_rounded, caps: TextCapitalization.words),
                ],
              ],
            ],
            if (editable) ...[
              const SizedBox(height: 24),
              SizedBox(
                height: 54,
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const SizedBox(
                          width: 20, height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.ink))
                      : const Text('Save', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _field(
    String key,
    String label,
    bool editable, {
    bool required = false,
    IconData? icon,
    TextInputType? keyboard,
    TextCapitalization caps = TextCapitalization.none,
    bool phone = false,
    String? hint,
    String? helper,
    List<TextInputFormatter>? formatters,
    String? Function(String text)? check,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _ctl(key),
        enabled: editable,
        keyboardType: keyboard,
        textCapitalization: caps,
        inputFormatters: formatters,
        onChanged: key == 'company_name' ? (_) => setState(() {}) : null,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          helperText: helper,
          helperMaxLines: 3,
          prefixIcon: icon == null ? null : Icon(icon),
        ),
        validator: (v) {
          final t = (v ?? '').trim();
          if (required && t.isEmpty) return 'Please fill this in';
          if (phone && t.isNotEmpty && t.replaceAll(RegExp(r'[^0-9]'), '').length < 9) {
            return 'Enter a full phone number';
          }
          if (check != null && t.isNotEmpty) return check(t);
          return null;
        },
      ),
    );
  }

  Widget _date(String key, String label, bool editable, {required bool future}) {
    final c = _ctl(key);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: c,
        readOnly: true,
        enabled: editable,
        onTap: () => _pickDate(key, future: future),
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.event_rounded),
          suffixIcon: const Icon(Icons.arrow_drop_down_rounded),
        ),
        validator: (v) {
          if ((v ?? '').isEmpty) return 'Pick a date';
          if (future) {
            final d = DateTime.tryParse(v!);
            if (d != null && d.isBefore(DateTime.now())) return 'This licence has expired';
          }
          return null;
        },
      ),
    );
  }

  Widget _chips(String key, String label, List<String> options, bool editable, {bool required = true}) {
    final c = _ctl(key);
    return FormField<String>(
      initialValue: c.text,
      validator: (_) => required && c.text.trim().isEmpty ? 'Choose one' : null,
      builder: (state) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.secondaryText(context))),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final o in options)
                  ChoiceChip(
                    label: Text(o),
                    selected: c.text == o,
                    selectedColor: AppTheme.lime,
                    labelStyle: TextStyle(
                      color: c.text == o ? AppTheme.ink : AppTheme.primaryText(context),
                      fontWeight: FontWeight.w600,
                    ),
                    onSelected: editable
                        ? (_) => setState(() {
                              c.text = o;
                              state.didChange(o);
                            })
                        : null,
                  ),
              ],
            ),
            if (state.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(state.errorText!, style: const TextStyle(color: Color(0xFFF47C74), fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.amber.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(Icons.lock_rounded, color: AppTheme.amber, size: 18),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: TextStyle(color: AppTheme.primaryText(context)))),
          ],
        ),
      );
}
