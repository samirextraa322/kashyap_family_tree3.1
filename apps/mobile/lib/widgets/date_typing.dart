import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/friendly_time.dart';

/// Lets people type a date as plain numbers. "20400514", "2040/5/14" and
/// "२०४०-५-१४" all become "2040-05-14", the form the server expects.
class DateTypingFormatter extends TextInputFormatter {
  const DateTypingFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final latin = newValue.text.replaceAllMapped(RegExp('[०-९]'),
        (match) => '०१२३४५६७८९'.indexOf(match[0]!).toString());
    final atEnd = !newValue.selection.isValid ||
        newValue.selection.end == newValue.text.length;
    // Leave corrections in the middle alone, so the cursor never jumps.
    if (!atEnd) return newValue.copyWith(text: latin);
    final growing = newValue.text.length > oldValue.text.length;
    final parts = latin.split(RegExp('[^0-9]+'));
    final digits = StringBuffer();
    for (var i = 0; i < parts.length; i++) {
      final finished = i < parts.length - 1;
      // "2040-5-" means May, not the start of a two-digit month.
      digits.write(growing && finished && i > 0 && parts[i].length == 1
          ? '0${parts[i]}'
          : parts[i]);
    }
    var all = digits.toString();
    if (all.length > 8) all = all.substring(0, 8);
    // A dash typed after the year or the month stays: when it vanished, the box looked as if it
    // took a year and nothing more.
    final dash = growing &&
        parts.length > 1 &&
        parts.last.isEmpty &&
        (all.length == 4 || all.length == 6);
    final text = [
      all.substring(0, all.length.clamp(0, 4)),
      if (all.length > 4) all.substring(4, all.length.clamp(4, 6)),
      if (all.length > 6) all.substring(6),
      if (dash) '',
    ].join('-');
    return TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

const dateTyping = [DateTypingFormatter()];

/// What was typed, without a dash that nothing follows yet: "2040-" is the year 2040.
String typedDate(String text) => text.trim().replaceFirst(RegExp(r'-+$'), '');

/// A whole typed date that could be a real day.
bool validBirthDate(String value, String calendar) {
  final parts = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(value);
  if (parts == null) return false;
  final month = int.parse(parts[2]!), day = int.parse(parts[3]!);
  if (month < 1 || month > 12 || day < 1 || day > 32) return false;
  if (calendar == 'BS') return true;
  final date = DateTime.utc(int.parse(parts[1]!), month, day);
  return date.month == month && date.day == day;
}

/// How to type a date, shown while the box is empty.
String dateTypingHint(BuildContext context, {required bool bs}) => bs
    ? context.launchText(
        ne: 'साल महिना गते, जस्तै २०४० ०५ १४',
        en: 'Year month day, like 2040 05 14')
    : context.launchText(
        ne: 'साल महिना दिन, जस्तै १९८३ ०८ ३०',
        en: 'Year month day, like 1983 08 30');

/// The typed date in words, or null until it is a whole date.
String? typedDateInWords(BuildContext context, String typed,
    {required bool bs}) {
  final value = typed.trim();
  if (bs) {
    final words = context.bsText(value);
    return words == value ? null : words;
  }
  return friendlyDateOnly(value,
      nepali: context.usesNepali, includeYear: true);
}

/// Spells out the typed date under its box, so a slip is easy to notice.
class TypedDateWords extends StatelessWidget {
  const TypedDateWords(this.controller, {super.key, required this.bs});

  final TextEditingController controller;
  final bool bs;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, value, _) {
          final words = typedDateInWords(context, value.text, bs: bs);
          return words == null
              ? const SizedBox.shrink()
              : Text(words, key: const Key('typed-date-words'));
        },
      );
}
