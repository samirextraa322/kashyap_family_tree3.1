final _devanagari = RegExp('[\u0900-\u097F]');
final _latin = RegExp('[A-Za-z]');

/// Splits older inbox text shaped "नेपाली पाठ (English text)". Returns null for
/// anything else, so the whole text is shown unchanged.
({String ne, String en})? splitBilingual(String text) {
  final value = text.trim();
  if (!value.endsWith(')')) return null;
  var depth = 0;
  for (var i = value.length - 1; i >= 0; i--) {
    if (value[i] == ')') {
      depth++;
    } else if (value[i] == '(') {
      depth--;
      if (depth == 0) {
        final ne = value.substring(0, i).trim();
        final en = value.substring(i + 1, value.length - 1).trim();
        if (!_devanagari.hasMatch(ne) ||
            !_latin.hasMatch(en) ||
            _devanagari.hasMatch(en)) {
          return null;
        }
        return (ne: ne, en: en);
      }
    }
  }
  return null;
}

String notificationMessage(Map<dynamic, dynamic> notice,
    {required bool nepali}) {
  final chosen = notice[nepali ? 'messageNe' : 'messageEn'];
  if (chosen is String && chosen.trim().isNotEmpty) return chosen.trim();
  final legacy = notice['message']?.toString() ?? '';
  final parts = splitBilingual(legacy);
  if (parts == null) return legacy;
  return nepali ? parts.ne : parts.en;
}
