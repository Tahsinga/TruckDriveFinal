/// One choice in a searchable drop-down (see SearchSelectField).
class PickOption {
  final String group;
  final String key;
  final String label;

  /// Extra words people may search by.
  final String keywords;

  const PickOption(this.group, this.key, this.label, this.keywords);

  bool matches(String query) {
    final text = '$group $label $keywords'.toLowerCase();
    return query.toLowerCase().split(RegExp(r'\s+')).every(text.contains);
  }
}
