import 'package:flutter/material.dart';

import '../core/pick_option.dart';
import '../core/theme.dart';
import 'map_truck.dart';

/// Required drop-down that opens a searchable list. Starts empty when
/// [value] is ''.
class SearchSelectField extends StatelessWidget {
  final String label;
  final String hint;
  final String searchHint;
  final String notFound;
  final IconData icon;
  final List<PickOption> options;
  final String value;
  final ValueChanged<String> onChanged;
  final bool enabled;

  const SearchSelectField({
    super.key,
    required this.label,
    required this.hint,
    required this.searchHint,
    required this.notFound,
    required this.icon,
    required this.options,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  Future<void> _open(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppTheme.surface(context),
      builder: (_) => _SearchSheet(
        selected: value,
        options: options,
        searchHint: searchHint,
        notFound: notFound,
      ),
    );
    if (picked != null && context.mounted) onChanged(picked);
  }

  String get _text {
    for (final o in options) {
      if (o.key == value) return o.label;
    }
    return value;
  }

  @override
  Widget build(BuildContext context) {
    return FormField<String>(
      validator: (_) => value.isEmpty ? hint : null,
      builder: (field) => Semantics(
        button: true,
        enabled: enabled,
        child: InkWell(
          onTap: enabled ? () => _open(context) : null,
          borderRadius: BorderRadius.circular(12),
          child: InputDecorator(
            decoration: InputDecoration(
              enabled: enabled,
              labelText: label,
              hintText: hint,
              floatingLabelBehavior: FloatingLabelBehavior.always,
              errorText: value.isEmpty ? field.errorText : null,
              prefixIcon: AppIcon(icon),
              suffixIcon: const Icon(Icons.keyboard_arrow_down_rounded),
            ),
            isEmpty: value.isEmpty,
            child: Text(_text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      ),
    );
  }
}

class _SearchSheet extends StatefulWidget {
  final String selected;
  final List<PickOption> options;
  final String searchHint;
  final String notFound;

  const _SearchSheet({
    required this.selected,
    required this.options,
    required this.searchHint,
    required this.notFound,
  });

  @override
  State<_SearchSheet> createState() => _SearchSheetState();
}

class _SearchSheetState extends State<_SearchSheet> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim();
    final found = widget.options.where((t) => t.matches(query)).toList();
    final rows = <Widget>[];
    String? group;
    for (final t in found) {
      if (t.group != group) {
        group = t.group;
        if (t.group.isNotEmpty) {
          rows.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(
                t.group,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.secondaryText(context),
                ),
              ),
            ),
          );
        }
      }
      final selected = t.key == widget.selected;
      rows.add(
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(t.label),
          selected: selected,
          selectedColor: AppTheme.lime,
          trailing: selected ? const Icon(Icons.check_rounded) : null,
          onTap: () => Navigator.pop(context, t.key),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.85,
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: widget.searchHint,
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                ),
              ),
              Expanded(
                child: found.isEmpty
                    ? Center(
                        child: Text(
                          widget.notFound,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: AppTheme.secondaryText(context)),
                        ),
                      )
                    : ListView(padding: const EdgeInsets.only(bottom: 20), children: rows),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
