import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/localization/member_name.dart';

void main() {
  const row = {
    'partnerName': 'सीता अधिकारी',
    'partnerNameNepali': 'सीता अधिकारी',
    'partnerNameEnglish': 'Sita Adhikari',
  };

  test('uses the chosen language', () {
    expect(memberName(row, 'partnerName', nepali: false), 'Sita Adhikari');
    expect(memberName(row, 'partnerName', nepali: true), 'सीता अधिकारी');
  });

  test('falls back to the name that exists', () {
    expect(memberName({'authorName': 'सीता', 'authorNameEnglish': ' '}, 'authorName', nepali: false), 'सीता');
    expect(memberName({'authorNameEnglish': 'Sita'}, 'authorName', nepali: true), 'Sita');
  });

  test('is null when the server withholds the name', () {
    expect(memberName({'authorName': null}, 'authorName', nepali: false), isNull);
    expect(memberName({}, 'authorName', nepali: true), isNull);
  });
}
