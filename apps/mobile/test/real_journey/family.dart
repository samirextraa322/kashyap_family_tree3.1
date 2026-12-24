// The made-up family and the steps that bring it into the tree.
import 'dart:math';

import 'support.dart';

/// Ram is first; Sita his wife; Hari and Gita their children; Bishnu his
/// father; Prakash his brother's son (Hari's cousin); Kamal a distant relative.
final ram = Phone('ram', 'रामप्रसाद नमुना', 'Ramprasad Namuna', '1975-03-02');
final sita = Phone('sita', 'सीतादेवी नमुना', 'Sitadevi Namuna', '1977-05-12',
    gender: 'FEMALE');
final hari = Phone('hari', 'हरिबहादुर नमुना', 'Haribahadur Namuna', '1999-01-20');
final gita = Phone('gita', 'गीताकुमारी नमुना', 'Gitakumari Namuna', '2001-07-08',
    gender: 'FEMALE');
final bishnu =
    Phone('bishnu', 'विष्णुप्रसाद नमुना', 'Bishnuprasad Namuna', '1950-02-11');
final prakash =
    Phone('prakash', 'प्रकाश नमुना', 'Prakash Namuna', '1998-09-30');
final kamal = Phone('kamal', 'कमल नमुना', 'Kamal Namuna', '1995-04-04');
final dorje = Phone('dorje', 'दोर्जे परीक्षण', 'Dorje Parikshan', '1990-06-06');

/// A stranger who was never given anything by the family.
final nabin = Phone('nabin', 'नबिन परीक्षण', 'Nabin Parikshan', '1992-08-08');
final admin = Phone('admin', 'परीक्षण प्रशासक', 'Test Admin', '1980-01-01');
final checker = Phone('checker', 'परीक्षण जाँचकर्ता', 'Test Checker', '1981-01-01');

/// The six relatives and the distant one.
final family = [ram, sita, hari, gita, bishnu, prakash];

late String branchId;

/// Person ids that have no account.
late String shyamId, harkaId, maniId;

String uuid() {
  final random = Random.secure();
  final b = List<int>.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// The admin website's "add a person".
Future<String> adminAdds(String ne, String en, String born,
    {String gender = 'MALE',
    String living = 'LIVING',
    List<String> parents = const []}) async {
  List<String> split(String name) => name.split(' ');
  final made = await admin.post('/genealogy/people', {
    'names': [
      {
        'language': 'ne',
        'firstName': split(ne).first,
        'lastName': split(ne).last,
        'fullName': ne,
        'isPrimary': true
      },
      {
        'language': 'en',
        'firstName': split(en).first,
        'lastName': split(en).last,
        'fullName': en,
        'isPrimary': false
      },
    ],
    'gender': gender,
    'livingStatus': living,
    'branchId': branchId,
    'generation': 3,
    'birthDateAd': born,
    'parentPersonIds': [
      for (final id in parents) {'personId': id, 'parentType': 'BIOLOGICAL'}
    ],
    'justificationReason': 'Made-up person for the journey test',
  }) as Map;
  return made['id'] as String;
}

/// The admin website invites [who] to be the person already in the tree.
Future<void> inviteAndRedeem(Phone who) async {
  final made = await admin.post('/person-invitations', {
    'creationKey': uuid(),
    'personId': who.personId,
    'recipient': {'channel': 'EMAIL', 'value': who.email},
    'reason': 'Made-up invitation for the journey test',
  }) as Map;
  final done = await who
      .post('/person-invitations/redeem', {'token': made['token']}) as Map;
  check('${who.key} is linked by the invitation',
      done['status'] == 'LINKED' && done['personId'] == who.personId, done);
}

/// The admin website's edit of one person.
Future<void> adminClearsMinorMark(String personId) async {
  final page = await admin.get('/genealogy/people/$personId') as Map;
  await admin.api.requestJson('/genealogy/people/$personId',
      method: 'PATCH',
      data: {
        'version': page['version'],
        'isMinorProtected': false,
        'justificationReason': 'Made-up adult, mark removed for the journey test',
      });
}
