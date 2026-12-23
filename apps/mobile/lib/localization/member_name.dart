/// A member's name in the chosen language, from the API's `<field>`, `<field>Nepali` and `<field>English`.
/// Null when the server withholds the name.
String? memberName(Map<dynamic, dynamic> row, String field, {required bool nepali}) {
  for (final key in [
    nepali ? '${field}Nepali' : '${field}English',
    field,
    nepali ? '${field}English' : '${field}Nepali',
  ]) {
    final value = row[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}
