/// The server sends both recorded names beside the older single one; show the
/// app's language, else what there is.
String? personNameIn(Map<dynamic, dynamic>? names, bool nepali,
    [Object? fallback]) {
  for (final value in [
    names?[nepali ? 'nameNepali' : 'nameEnglish'],
    fallback,
    names?[nepali ? 'nameEnglish' : 'nameNepali'],
  ]) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}
