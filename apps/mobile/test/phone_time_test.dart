import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';

void main() {
  tearDown(resetPhoneOffset);

  test('summer time is taken for the day of the event, not for today', () {
    // New York's rule for 2027: UTC-4 from 14 March to 7 November.
    phoneOffsetAt = (instant) => Duration(
        hours: instant.isAfter(DateTime.utc(2027, 3, 14, 7)) &&
                instant.isBefore(DateTime.utc(2027, 11, 7, 6))
            ? -4
            : -5);
    expect(phoneTimeText('2027-01-02T04:15:00Z', nepali: false),
        '17 Poush · Fri 1 Jan, 11:15\u00A0PM');
    expect(phoneTimeText('2027-06-02T04:15:00Z', nepali: false),
        'Wed 2 Jun, 12:15\u00A0AM');
  });

  test('the phone\'s own zone rules are what is used', () {
    final instant = DateTime.utc(2027, 1, 2, 4, 15);
    final mine = instant.toLocal();
    final line = yourTimeLine(instant.toIso8601String(), nepali: false);
    if (mine.timeZoneOffset == const Duration(hours: 5, minutes: 45)) {
      expect(line, isNull);
    } else {
      final wall = DateTime.utc(
          mine.year, mine.month, mine.day, mine.hour, mine.minute);
      expect(line, contains(friendlyClock(wall, nepali: false)));
      expect(line, contains(' ${mine.day} '));
    }
  });

  test('Nepali words and digits, one language only', () {
    phoneOffsetAt = (_) => const Duration(hours: 1);
    expect(yourTimeLine('2027-01-02T22:30:00Z', nepali: true),
        'तपाईंको स्थानीय समय: १८ पुस · शनि २ जनवरी, राति\u00A0११:३०');
    expect(yourTimeLine('2027-01-02T22:30:00Z', nepali: true, mine: true),
        'मेरो स्थानीय समय: १८ पुस · शनि २ जनवरी, राति\u00A0११:३०');
    expect(yourTimeLine('2027-01-02T22:30:00Z', nepali: true),
        isNot(contains('UTC')));
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
    expect(yourTimeLine('2027-01-02T22:30:00Z', nepali: true), isNull);
  });

  test('nothing for a plain date, an all-day event or a bad value', () {
    phoneOffsetAt = (_) => const Duration(hours: 1);
    expect(yourTimeLine('2027-01-02', nepali: false), isNull);
    expect(yourTimeLine('2027-01-02T22:30:00Z', nepali: false, allDay: true),
        isNull);
    expect(yourTimeLine(null, nepali: false), isNull);
  });
}
