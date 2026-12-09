import 'package:flutter/material.dart';

import '../core/truck_types.dart';
import 'search_select_field.dart';

class TruckTypeField extends StatelessWidget {
  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  const TruckTypeField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => SearchSelectField(
    label: label,
    hint: 'Select a truck type',
    searchHint: 'Search truck types',
    notFound: 'No truck type found. Try another word.',
    icon: Icons.local_shipping_outlined,
    options: truckTypes,
    value: value,
    onChanged: onChanged,
  );
}
