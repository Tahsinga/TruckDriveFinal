import 'package:flutter/services.dart';

/// Zimbabwean national ID numbers are written one way: 58-2007337V67.
final zimIdPattern = RegExp(r'^\d{2}-\d{6,7}[A-Z]\d{2}$');

const zimIdExample = '58-2007337V67';

/// Writes a Zimbabwean ID number as 58-2007337V67 while it is typed: capitals,
/// no spaces, a dash after the first two digits. [active] lets it step aside
/// for other countries' IDs.
class ZimIdFormatter extends TextInputFormatter {
  ZimIdFormatter({required this.active});

  final bool Function() active;
  static final _keep = RegExp(r'[0-9A-Za-z]');

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!active()) return newValue;
    final raw = newValue.text;
    final cursor = newValue.selection.isValid ? newValue.selection.end.clamp(0, raw.length) : raw.length;
    var before = 0; // letters and digits before the cursor
    final flat = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      if (!_keep.hasMatch(raw[i])) continue;
      if (flat.length == 12) break;
      flat.write(raw[i].toUpperCase());
      if (i < cursor) before++;
    }
    final f = flat.toString();
    final dash = f.length > 2 && RegExp(r'^\d{2}').hasMatch(f);
    final text = dash ? '${f.substring(0, 2)}-${f.substring(2)}' : f;
    var offset = before.clamp(0, f.length);
    if (dash && offset > 2) offset++;
    return TextEditingValue(text: text, selection: TextSelection.collapsed(offset: offset));
  }
}

/// True for Zimbabwe, or while no country has been typed yet.
bool isZimbabwe(String country) {
  final c = country.trim().toLowerCase();
  return c.isEmpty || c.contains('zim');
}
