import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/calendar_time.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/chat_outbox.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';
import 'package:kashyap_mobile/services/session_store.dart';

/// Fixed clock (24 Dec 2026, 11:45 NPT) for screens that accept a clock override.
final DateTime galleryNow = DateTime.utc(2026, 12, 24, 6);

/// Which upcoming-date scenario the Home tab renders.
enum GalleryHomeScenario {
  birthdayTomorrow,
  quietEvent,
  empty,
  feedNormal,
  feedFewRelatives,
  feedNothingHappening,
  feedNewUser,
  feedWeakInternet,
}

/// Unsigned fictional token whose `sub` matches [GalleryFixture.meUserId].
String galleryToken(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

http.Response _json(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

class GallerySessionStore implements SessionStore {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async {
    _value = value;
  }

  @override
  Future<void> clear() async {
    _value = null;
  }
}

class GalleryChatOutboxStore implements ChatOutboxStore {
  String? _value;

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async {
    _value = value;
  }

  @override
  Future<void> clear() async {
    _value = null;
  }
}

class GalleryChatConnection implements ChatConnection {
  GalleryChatConnection(this._messagesFor);

  final List<Map<String, dynamic>> Function(String conversationId) _messagesFor;
  late final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>(
    onListen: () {
      scheduleMicrotask(() {
        if (!_controller.isClosed) {
          _controller.add({'type': 'authenticated'});
        }
      });
    },
  );
  bool _closed = false;

  @override
  Stream<Map<String, dynamic>> get frames => _controller.stream;

  @override
  int? get closeCode => _closed ? 1000 : null;

  @override
  void send(Map<String, dynamic> frame) {
    if (_closed || _controller.isClosed) {
      return;
    }
    if (frame['type'] == 'subscribe') {
      final id = frame['conversationId'];
      if (id is String) {
        _controller.add({
          'type': 'snapshot',
          'conversationId': id,
          'typingUserIds': <String>[],
          'messages': _messagesFor(id),
        });
      }
    }
  }

  @override
  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    if (!_controller.isClosed) {
      await _controller.close();
    }
  }
}

/// Shared fictional family data in both English and Nepali.
class GalleryFixture {
  GalleryFixture({
    required this.nepali,
    this.homeScenario = GalleryHomeScenario.birthdayTomorrow,
  });

  final bool nepali;
  final GalleryHomeScenario homeScenario;

  /// Pictures for the event album; without them the album section stays away.
  List<Uint8List> eventPhotos = const [];

  static const String meUserId = 'user-maya';
  static const String mePersonId = 'p-maya';
  static const String hariPersonId = 'p-hari';
  static const String bishnuPersonId = 'p-bishnu';
  static const String gatheringEventId = 'evt-gathering';

  /// Fictional answers: 12 going, 3 maybe, 1 can't, 2 not replied.
  Map<String, dynamic> eventRoster(String eventId) {
    Map<String, dynamic> row(String en, String ne, String response,
            {bool hasApp = true, String? by}) =>
        {
          'displayName': en == 'Member' ? 'Member' : _pick(en, ne),
          'response': response,
          'hasApp': hasApp,
          'proxyByName': by,
        };
    return {
      'eventId': eventId,
      'people': [
        row('Anil Adhikari', 'अनिल अधिकारी', 'GOING'),
        row('Bimala Adhikari', 'बिमला अधिकारी', 'GOING',
            hasApp: false, by: _pick('Hari Adhikari', 'हरि अधिकारी')),
        row('Hari Adhikari', 'हरि अधिकारी', 'GOING'),
        for (var i = 1; i <= 8; i++)
          row('Sample Relative $i', 'नमुना आफन्त $i', 'GOING'),
        row('Member', 'Member', 'GOING'),
        row('Gita Adhikari', 'गीता अधिकारी', 'MAYBE'),
        row('Kamala Adhikari', 'कमला अधिकारी', 'MAYBE', by: 'Member'),
        row('Maya Adhikari', 'माया अधिकारी', 'MAYBE'),
        row('Ram Adhikari', 'राम अधिकारी', 'DECLINED'),
        row('Sita Adhikari', 'सीता अधिकारी', 'INVITED', hasApp: false),
        row('Member', 'Member', 'INVITED'),
      ],
    };
  }

  static const String groupConversationId =
      '22222222-2222-4222-8222-222222222222';
  static const String hariConversationId =
      '11111111-1111-4111-8111-111111111111';
  static const String krishnaConversationId =
      '33333333-3333-4333-8333-333333333333';

  String _pick(String en, String ne) => nepali ? ne : en;

  DateTime get _today => nepalTodayDate();

  DateTime _adDay(int offsetDays) => _today.add(Duration(days: offsetDays));

  String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String? _bsIso(DateTime ad) => BsDay.fromAd(ad)?.iso;

  String _utcInstant(int offsetDays, {int hour = 10, int minute = 0}) {
    final day = _adDay(offsetDays);
    final wall = DateTime.utc(day.year, day.month, day.day, hour, minute);
    return nepalWallTimeToUtc(wall).toIso8601String();
  }

  String _pastInstant(Duration ago) =>
      DateTime.now().toUtc().subtract(ago).toIso8601String();

  String get _branchName => _pick('Bhaktapur branch', 'भक्तपुर शाखा');

  Map<String, dynamic> _summary({
    required String id,
    required String ne,
    required String en,
    required String gender,
    required int generation,
    bool deceased = false,
    bool claimed = false,
    String? claimedByUserId,
  }) =>
      {
        'id': id,
        'primaryNameNepali': ne,
        'primaryNameEnglish': en,
        'gender': gender,
        'livingStatus': deceased ? 'DECEASED' : 'LIVING',
        'generation': generation,
        'branchId': 'br-bhaktapur',
        'branchName': _branchName,
        'isClaimed': claimed,
        if (claimedByUserId != null) 'claimedByUserId': claimedByUserId,
        'version': 1,
      };

  late final Map<String, Map<String, dynamic>> peopleSummaries = {
    'p-maya': _summary(
      id: 'p-maya',
      ne: 'माया अधिकारी',
      en: 'Maya Adhikari',
      gender: 'FEMALE',
      generation: 4,
      claimed: true,
      claimedByUserId: meUserId,
    ),
    'p-hari': _summary(
      id: 'p-hari',
      ne: 'हरि अधिकारी',
      en: 'Hari Adhikari',
      gender: 'MALE',
      generation: 3,
      claimed: true,
      claimedByUserId: 'user-hari',
    ),
    'p-sita': _summary(
      id: 'p-sita',
      ne: 'सीता अधिकारी',
      en: 'Sita Adhikari',
      gender: 'FEMALE',
      generation: 3,
      claimed: true,
      claimedByUserId: 'user-sita',
    ),
    'p-bishnu': _summary(
      id: 'p-bishnu',
      ne: 'विष्णु अधिकारी',
      en: 'Bishnu Adhikari',
      gender: 'MALE',
      generation: 2,
      deceased: true,
    ),
    'p-devi': _summary(
      id: 'p-devi',
      ne: 'देवी अधिकारी',
      en: 'Devi Adhikari',
      gender: 'FEMALE',
      generation: 2,
    ),
    'p-ram': _summary(
      id: 'p-ram',
      ne: 'राम अधिकारी',
      en: 'Ram Adhikari',
      gender: 'MALE',
      generation: 2,
    ),
    'p-gita': _summary(
      id: 'p-gita',
      ne: 'गीता अधिकारी',
      en: 'Gita Adhikari',
      gender: 'FEMALE',
      generation: 2,
    ),
    'p-anil': _summary(
      id: 'p-anil',
      ne: 'अनिल अधिकारी',
      en: 'Anil Adhikari',
      gender: 'MALE',
      generation: 4,
      claimed: true,
      claimedByUserId: 'user-anil',
    ),
    'p-nisha': _summary(
      id: 'p-nisha',
      ne: 'निशा अधिकारी',
      en: 'Nisha Adhikari',
      gender: 'FEMALE',
      generation: 5,
    ),
    'p-rohan': _summary(
      id: 'p-rohan',
      ne: 'रोहन अधिकारी',
      en: 'Rohan Adhikari',
      gender: 'MALE',
      generation: 5,
    ),
    'p-krishna': _summary(
      id: 'p-krishna',
      ne: 'कृष्ण अधिकारी',
      en: 'Krishna Adhikari',
      gender: 'MALE',
      generation: 4,
      claimed: true,
      claimedByUserId: 'user-krishna',
    ),
  };

  Map<String, dynamic> _rel(String relId, String personId, {String? key}) {
    final target = peopleSummaries[personId]!;
    return {
      'id': relId,
      if (key == 'spouse') 'spousePersonId': personId else 'personId': personId,
      if (key == 'spouse') 'status': 'CURRENT' else 'parentType': 'BIOLOGICAL',
      'person': target,
    };
  }

  Map<String, dynamic> personDetail(String id) {
    final base = peopleSummaries[id] ?? peopleSummaries[mePersonId]!;
    final birthBs = switch (id) {
      'p-maya' => _bsIso(DateTime.utc(1992, 5, 14)),
      'p-hari' => _bsIso(DateTime.utc(1964, 12, 25)),
      'p-sita' => _bsIso(DateTime.utc(1967, 8, 10)),
      'p-bishnu' => _bsIso(DateTime.utc(1944, 4, 15)),
      'p-devi' => _bsIso(DateTime.utc(1946, 1, 10)),
      _ => null,
    };
    final deathBs = id == 'p-bishnu'
        ? _bsIso(DateTime.utc(2015, 7, 28))
        : null;

    final parents = switch (id) {
      'p-maya' => [
          _rel('rel-m-h', 'p-hari'),
          _rel('rel-m-s', 'p-sita'),
        ],
      'p-hari' => [
          _rel('rel-h-b', 'p-bishnu'),
          _rel('rel-h-d', 'p-devi'),
        ],
      'p-sita' => [
          _rel('rel-s-r', 'p-ram'),
          _rel('rel-s-g', 'p-gita'),
        ],
      'p-nisha' => [_rel('rel-n-m', 'p-maya'), _rel('rel-n-a', 'p-anil')],
      'p-rohan' => [_rel('rel-ro-m', 'p-maya'), _rel('rel-ro-a', 'p-anil')],
      _ => <Map<String, dynamic>>[],
    };
    if (homeScenario == GalleryHomeScenario.feedFewRelatives &&
        id == mePersonId) {
      return {
        ...base,
        'birthDateBs': birthBs,
        'deathDateBs': deathBs,
        'parents': [
          _rel('rel-m-h', 'p-hari'),
          _rel('rel-m-s', 'p-sita'),
        ],
        'spouses': [_rel('sp-m-a', 'p-anil', key: 'spouse')],
        'children': const <Map<String, dynamic>>[],
      };
    }
    final spouses = switch (id) {
      'p-maya' => [_rel('sp-m-a', 'p-anil', key: 'spouse')],
      'p-anil' => [_rel('sp-a-m', 'p-maya', key: 'spouse')],
      'p-hari' => [_rel('sp-h-s', 'p-sita', key: 'spouse')],
      'p-sita' => [_rel('sp-s-h', 'p-hari', key: 'spouse')],
      'p-bishnu' => [_rel('sp-b-d', 'p-devi', key: 'spouse')],
      'p-devi' => [_rel('sp-d-b', 'p-bishnu', key: 'spouse')],
      'p-ram' => [_rel('sp-r-g', 'p-gita', key: 'spouse')],
      'p-gita' => [_rel('sp-g-r', 'p-ram', key: 'spouse')],
      _ => <Map<String, dynamic>>[],
    };
    final children = switch (id) {
      'p-maya' => [
          _rel('ch-m-n', 'p-nisha'),
          _rel('ch-m-ro', 'p-rohan'),
        ],
      'p-anil' => [
          _rel('ch-a-n', 'p-nisha'),
          _rel('ch-a-ro', 'p-rohan'),
        ],
      'p-hari' => [_rel('ch-h-m', 'p-maya')],
      'p-sita' => [_rel('ch-s-m', 'p-maya')],
      'p-bishnu' => [_rel('ch-b-h', 'p-hari')],
      'p-devi' => [_rel('ch-d-h', 'p-hari')],
      'p-ram' => [_rel('ch-r-s', 'p-sita')],
      'p-gita' => [_rel('ch-g-s', 'p-sita')],
      _ => <Map<String, dynamic>>[],
    };

    return {
      ...base,
      'names': <Map<String, dynamic>>[],
      if (birthBs != null) 'birthDateBs': birthBs,
      if (deathBs != null) 'deathDateBs': deathBs,
      'birthPlace': _pick('Bhaktapur', 'भक्तपुर'),
      'moolGhar': _pick('Bhaktapur old house', 'भक्तपुरको पुरानो घर'),
      'gotra': _pick('Kashyap', 'कश्यप'),
      'currentAddress': _pick('Lalitpur, Nepal', 'ललितपुर, नेपाल'),
      'occupation': _pick(
        id == 'p-bishnu' ? 'Retired teacher' : 'Engineer',
        id == 'p-bishnu' ? 'अवकाशप्राप्त शिक्षक' : 'इन्जिनियर',
      ),
      'education': _pick('Bachelor of Arts', 'स्नातक'),
      'biography': _pick(
        'Fictional family record for visual review.',
        'डिजाइन समीक्षाको लागि काल्पनिक पारिवारिक विवरण।',
      ),
      'parents': parents,
      'spouses': spouses,
      'children': children,
    };
  }

  Map<String, dynamic> _treeNode(
    String id, {
    List<Map<String, dynamic>> ancestors = const [],
    List<Map<String, dynamic>> spouses = const [],
    List<Map<String, dynamic>> children = const [],
  }) {
    final p = peopleSummaries[id]!;
    return {
      'id': p['id'],
      'nameNepali': p['primaryNameNepali'],
      'nameEnglish': p['primaryNameEnglish'],
      'gender': p['gender'],
      'generation': p['generation'],
      'livingStatus': p['livingStatus'],
      'isClaimed': p['isClaimed'] == true,
      'spouses': spouses,
      'children': children,
      'ancestors': ancestors,
      'hasMoreAncestors': false,
      'hasMoreDescendants': false,
    };
  }

  Map<String, dynamic> treeFor(String id) {
    if (id == mePersonId) {
      return _treeNode(
        'p-maya',
        ancestors: [
          _treeNode(
            'p-hari',
            ancestors: [
              _treeNode('p-bishnu'),
              _treeNode('p-devi'),
            ],
          ),
          _treeNode(
            'p-sita',
            ancestors: [
              _treeNode('p-ram'),
              _treeNode('p-gita'),
            ],
          ),
        ],
        spouses: [_treeNode('p-anil')],
        children: [
          _treeNode('p-nisha'),
          _treeNode('p-rohan'),
        ],
      );
    }
    return _treeNode(id);
  }

  Map<String, dynamic> get onboardingProfile => {
        'id': meUserId,
        'userId': meUserId,
        'personId': null,
        'avatarAssetId': null,
        'personalProfile': {
          'fullName': _pick('Maya Adhikari', 'माया अधिकारी'),
          'nameLanguage': nepali ? 'ne' : 'en',
          'birthDate': const {'calendar': 'AD', 'value': '1992-05-14'},
          'fatherName': _pick('Hari Adhikari', 'हरि अधिकारी'),
          'motherName': _pick('Sita Adhikari', 'सीता अधिकारी'),
        },
        'onboarding': const {
          'required': true,
          'completed': false,
          'familyStatus': 'UNLINKED',
        },
      };

  Map<String, dynamic> get myProfile => {
        'id': meUserId,
        'userId': meUserId,
        'personId':
            homeScenario == GalleryHomeScenario.feedNewUser ? null : mePersonId,
        'avatarAssetId': null,
        'phoneNumber': '+9779800000001',
        'isPhoneVerified': true,
        'roles': const ['MEMBER'],
        'person': homeScenario == GalleryHomeScenario.feedNewUser
            ? null
            : personDetail(mePersonId),
        'personalProfile': {
          'fullName': _pick('Maya Adhikari', 'माया अधिकारी'),
          'nameLanguage': nepali ? 'ne' : 'en',
          'birthDate': const {'calendar': 'AD', 'value': '1992-05-14'},
        },
        'privacy': const {
          'profileVisibility': 'VERIFIED_COMMUNITY',
          'contactVisibility': 'IMMEDIATE_FAMILY',
          'dobVisibility': 'RELATIVES',
          'addressVisibility': 'PRIVATE',
          'showInFamilyLine': false,
        },
        'onboarding': const {
          'required': true,
          'completed': true,
          'familyStatus': 'LINKED',
        },
      };

  Map<String, dynamic> get gatheringEvent => {
        'id': gatheringEventId,
        'title': _pick('Family gathering', 'पारिवारिक भेटघाट'),
        'description': _pick(
          'Lunch together at the old house. Bring old family photos if you have any.',
          'पुरानो घरमा सँगै खाना खाने कार्यक्रम। पुराना पारिवारिक तस्बिर भए ल्याउनुहोला।',
        ),
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'COMMUNITY',
        'lifecycleState': 'ACTIVE',
        'startsAt': _utcInstant(9, hour: 10, minute: 0),
        'solarDate': _bsIso(_adDay(9)),
        'isAllDay': false,
        'location': _pick(
          'Adhikari house, Bhaktapur',
          'अधिकारी निवास, भक्तपुर',
        ),
        'myRsvp': 'GOING',
        'rsvpCounts': const {
          'going': 12,
          'maybe': 3,
          'declined': 1,
          'awaiting': 2,
        },
        'canManage': true,
        'canMessageOrganizer': false,
        'version': 1,
      };

  Map<String, dynamic> get _lunchEvent => {
        'id': 'evt-lunch',
        'title': _pick('Family lunch', 'पारिवारिक दिवाभोज'),
        'description': _pick(
          'Quiet lunch with parents and children.',
          'आमाबुबा र नानीहरूसँग सामान्य दिवाभोज।',
        ),
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'COMMUNITY',
        'lifecycleState': 'ACTIVE',
        'startsAt': _utcInstant(2, hour: 11, minute: 0),
        'solarDate': _bsIso(_adDay(2)),
        'isAllDay': false,
        'location': _pick('Bhaktapur', 'भक्तपुर'),
        'myRsvp': 'GOING',
        'rsvpCounts': const {'going': 6, 'maybe': 1, 'declined': 0},
        'canManage': true,
        'version': 1,
      };

  Map<String, dynamic> get _pujaEvent => {
        'id': 'evt-puja',
        'title': _pick('Puja at Ram’s home', 'रामको घरमा पूजा'),
        'description': _pick(
          'Evening gathering with tea afterwards.',
          'साँझको पूजा र त्यसपछि चियापान।',
        ),
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'COMMUNITY',
        'lifecycleState': 'ACTIVE',
        'startsAt': _utcInstant(23, hour: 19, minute: 0),
        'solarDate': _bsIso(_adDay(23)),
        'isAllDay': false,
        'location': _pick('Kirtipur', 'कीर्तिपुर'),
        'myRsvp': null,
        'rsvpCounts': const {'going': 9, 'maybe': 4, 'declined': 0},
        'canManage': false,
        'canMessageOrganizer': true,
        'version': 1,
      };

  Map<String, dynamic> get _schoolEvent => {
        'id': 'evt-school',
        'title': _pick('Rohan’s school day', 'रोहनको विद्यालय दिवस'),
        'description': _pick(
          'Annual program at the school hall.',
          'विद्यालयको सभाहलमा वार्षिक कार्यक्रम।',
        ),
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'COMMUNITY',
        'lifecycleState': 'ACTIVE',
        'startsAt': _utcInstant(29, hour: 13, minute: 0),
        'solarDate': _bsIso(_adDay(29)),
        'isAllDay': false,
        'location': _pick('Lalitpur', 'ललितपुर'),
        'myRsvp': 'MAYBE',
        'rsvpCounts': const {'going': 4, 'maybe': 2, 'declined': 0},
        'canManage': false,
        'version': 1,
      };

  Map<String, dynamic> get _todayAgendaEvent => {
        'id': 'evt-today',
        'title': _pick('Evening tea call', 'साँझको चिया र कुराकानी'),
        'description': _pick(
          'Short check-in before the weekend gathering.',
          'भेटघाटअघिको छोटो पारिवारिक कुराकानी।',
        ),
        'eventType': 'COMMUNITY_MEETING',
        'audienceScope': 'COMMUNITY',
        'lifecycleState': 'ACTIVE',
        'startsAt': _utcInstant(0, hour: 17, minute: 30),
        'solarDate': _bsIso(_adDay(0)),
        'isAllDay': false,
        'location': _pick('Family group', 'पारिवारिक समूह'),
        'myRsvp': 'GOING',
        'canManage': true,
        'version': 1,
      };

  List<Map<String, dynamic>> get calendarEvents => switch (homeScenario) {
        GalleryHomeScenario.empty ||
        GalleryHomeScenario.feedNothingHappening ||
        GalleryHomeScenario.feedNewUser =>
          <Map<String, dynamic>>[],
        GalleryHomeScenario.feedFewRelatives => [_pujaEvent],
        GalleryHomeScenario.quietEvent => [
            gatheringEvent,
            _pujaEvent,
            _schoolEvent,
          ],
        GalleryHomeScenario.birthdayTomorrow ||
        GalleryHomeScenario.feedNormal ||
        GalleryHomeScenario.feedWeakInternet =>
          [
            _lunchEvent,
            gatheringEvent,
            _pujaEvent,
            _schoolEvent,
          ],
      };

  List<Map<String, dynamic>> get allEvents => [
        _todayAgendaEvent,
        _lunchEvent,
        gatheringEvent,
        _pujaEvent,
        _schoolEvent,
      ];

  Map<String, dynamic> get birthdaysResponse => switch (homeScenario) {
        GalleryHomeScenario.birthdayTomorrow ||
        GalleryHomeScenario.feedNormal ||
        GalleryHomeScenario.feedWeakInternet =>
          {
            'enabled': true,
            'items': [
              {
                'personId': 'p-hari',
                'displayName': _pick('Hari Adhikari', 'हरि अधिकारी'),
                'date': _ymd(_adDay(1)),
                'daysAway': 1,
              },
              {
                'personId': 'p-devi',
                'displayName': _pick('Devi Adhikari', 'देवी अधिकारी'),
                'date': _ymd(_adDay(17)),
                'daysAway': 17,
              },
            ],
          },
        _ => const {
            'enabled': true,
            'items': <Map<String, dynamic>>[],
          },
      };

  List<Map<String, dynamic>> get broadcasts => switch (homeScenario) {
        GalleryHomeScenario.empty ||
        GalleryHomeScenario.feedNothingHappening ||
        GalleryHomeScenario.feedNewUser =>
          <Map<String, dynamic>>[],
        _ => [
            {
              'id': 'bc-1',
              'title': _pick(
                'Photos for the family archive',
                'पारिवारिक अभिलेखका लागि तस्बिरहरू',
              ),
              'body': _pick(
                'Share scanned photos before the gathering in Bhaktapur.',
                'भक्तपुरको भेटघाटअघि पुराना तस्बिर साझा गर्नुहोला।',
              ),
              'content': _pick(
                'Share scanned photos before the gathering in Bhaktapur.',
                'भक्तपुरको भेटघाटअघि पुराना तस्बिर साझा गर्नुहोला।',
              ),
              'publishedAt': _pastInstant(const Duration(hours: 6)),
              'createdAt': _pastInstant(const Duration(hours: 6)),
              'channel': 'IN_APP',
              'status': 'SENT',
            },
          ],
      };

  List<Map<String, dynamic>> get cultureArticles => switch (homeScenario) {
        GalleryHomeScenario.feedNormal ||
        GalleryHomeScenario.feedFewRelatives ||
        GalleryHomeScenario.feedNothingHappening ||
        GalleryHomeScenario.feedNewUser ||
        GalleryHomeScenario.feedWeakInternet =>
          [
            {
              'id': 'cult-1',
              'title_nepali': 'पहाडको पुरानो मन्दिर',
              'title_english': 'A temple on the hill',
              'content_nepali':
                  'यो काल्पनिक कथा परिवारका पुराना अभिलेखबाट राखिएको हो।',
              'content_english':
                  'A fictional story kept from the family archive about morning walks to the hill temple.',
              'provenance': _pick('Family archive', 'पारिवारिक अभिलेख'),
              'has_picture': true,
              'picture_description':
                  _pick('A temple on a hill', 'डाँडाको मन्दिर'),
              'picture_credit': _pick('Family archive', 'पारिवारिक अभिलेख'),
              'published_at': _pastInstant(const Duration(days: 2)),
            },
            {
              'id': 'cult-2',
              'title_nepali': 'पुराना घरका बुट्टेदार झ्याल',
              'title_english': 'The carved windows of old houses',
              'content_nepali':
                  'पुराना काठका झ्याल र तिनको सम्झनाको काल्पनिक विवरण।',
              'content_english':
                  'A fictional note about carved wooden windows and family memories around them.',
              'provenance': _pick('Elder notes', 'जेष्ठका टिपोट'),
              'published_at': _pastInstant(const Duration(days: 5)),
            },
          ],
        _ => const <Map<String, dynamic>>[],
      };

  bool offline = false;

  List<Map<String, dynamic>> get communityPosts => switch (homeScenario) {
        GalleryHomeScenario.feedNothingHappening ||
        GalleryHomeScenario.feedNewUser =>
          const <Map<String, dynamic>>[],
        GalleryHomeScenario.feedFewRelatives => [
            {
              'id': 'post-1',
              'title': _pick('Morning walk to the temple', 'बिहानको मन्दिर यात्रा'),
              'content': _pick(
                'Morning walk to the temple before the family comes home.',
                'परिवार घर आइपुग्नुअघि बिहान मन्दिरतर्फको शान्त हिँडाइ।',
              ),
              'authorNameEnglish': 'Hari Adhikari',
              'authorNameNepali': 'हरि अधिकारी',
              'createdAt': _pastInstant(const Duration(hours: 2)),
              'category': 'GENERAL',
              'moderationStatus': 'PUBLISHED',
              'isLiked': true,
              'likesCount': 5,
              'commentsCount': 1,
              'commentsEnabled': true,
              'canModerate': false,
              'canEdit': false,
              'canDelete': false,
              'version': 1,
            },
          ],
        _ => [
        {
          'id': 'post-1',
          'title': _pick('Morning walk to the temple', 'बिहानको मन्दिर यात्रा'),
          'content': _pick(
            'Morning walk to the temple before the family comes home.',
            'परिवार घर आइपुग्नुअघि बिहान मन्दिरतर्फको शान्त हिँडाइ।',
          ),
          'authorNameEnglish': 'Krishna Adhikari',
          'authorNameNepali': 'कृष्ण अधिकारी',
          'createdAt': _pastInstant(const Duration(hours: 2)),
          'category': 'GENERAL',
          'moderationStatus': 'PUBLISHED',
          'isLiked': true,
          'likesCount': 24,
          'commentsCount': 6,
          'commentsEnabled': true,
          'media': {'assetId': 'post-photo-1'},
          'canModerate': false,
          'canEdit': false,
          'canDelete': false,
          'version': 1,
        },
        {
          'id': 'post-2',
          'title': _pick('Old Bhaktapur photos', 'भक्तपुर घरका पुराना तस्बिर'),
          'content': _pick(
            'Does anyone have old photos from the Bhaktapur house? Please bring them along.',
            'कसैसँग भक्तपुरको पुरानो घरका तस्बिर छन् कि? भेटघाटमा ल्याउनुहोला।',
          ),
          'authorNameEnglish': 'Sita Adhikari',
          'authorNameNepali': 'सीता अधिकारी',
          'createdAt': _pastInstant(const Duration(days: 1)),
          'category': 'MEMORY',
          'moderationStatus': 'PUBLISHED',
          'isLiked': false,
          'likesCount': 11,
          'commentsCount': 9,
          'commentsEnabled': true,
          'canModerate': false,
          'canEdit': false,
          'canDelete': false,
          'version': 1,
        },
        {
          'id': 'post-3',
          'title': _pick('Sel roti plans', 'सेल रोटीको तयारी'),
          'content': _pick(
            'Anil and I will arrive early on Saturday to help prepare lunch and tea.',
            'खाना र चियाको तयारीमा सघाउन अनिल र म शनिबार छिट्टै आइपुग्नेछौँ।',
          ),
          'authorNameEnglish': 'Maya Adhikari',
          'authorNameNepali': 'माया अधिकारी',
          'createdAt': _pastInstant(const Duration(days: 3)),
          'category': 'GENERAL',
          'moderationStatus': 'PUBLISHED',
          'isLiked': false,
          'likesCount': 8,
          'commentsCount': 3,
          'commentsEnabled': true,
          'canModerate': false,
          'canEdit': true,
          'canDelete': true,
          'version': 1,
        },
      ],
      };

  Map<String, dynamic> get groupConversation => {
        'id': groupConversationId,
        'title': _pick('Family gathering', 'पारिवारिक भेटघाट'),
        'description': _pick(
          'Saturday lunch and ride sharing',
          'शनिबारको खाना र यात्रा सल्लाह',
        ),
        'type': 'GROUP',
        'memberCount': 12,
        'isParticipant': true,
        'unreadCount': 2,
        'updatedAt': _pastInstant(const Duration(minutes: 18)),
      };

  List<Map<String, dynamic>> get conversations => [
        groupConversation,
        {
          'id': hariConversationId,
          'type': 'DIRECT',
          'partnerNameEnglish': 'Hari Adhikari',
          'partnerNameNepali': 'हरि अधिकारी',
          'description': _pick(
            'See you tomorrow evening!',
            'भोलि साँझ भेटौँला!',
          ),
          'isParticipant': true,
          'unreadCount': 1,
          'updatedAt': _pastInstant(const Duration(hours: 2)),
        },
        {
          'id': krishnaConversationId,
          'type': 'DIRECT',
          'partnerNameEnglish': 'Krishna Adhikari',
          'partnerNameNepali': 'कृष्ण अधिकारी',
          'description': _pick(
            'I have three free seats.',
            'मसँग तीन सिट खाली छन्।',
          ),
          'isParticipant': true,
          'unreadCount': 0,
          'updatedAt': _pastInstant(const Duration(days: 1)),
        },
      ];

  List<Map<String, dynamic>> messagesFor(String conversationId) {
    if (conversationId != groupConversationId) {
      return [
        {
          'id': 'm-dm-1',
          'senderUserId': 'user-hari',
        'senderNameNepali': 'हरि अधिकारी',
        'senderNameEnglish': 'Hari Adhikari',
          'sequence': 1,
          'content': _pick(
            'Looking forward to seeing everyone this week.',
            'यो हप्ता सबैलाई भेट्न उत्सुक छु।',
          ),
          'isDeleted': false,
          'readByUserIds': const ['user-hari', meUserId],
          'deliveredToUserIds': const ['user-hari', meUserId],
          'createdAt': _pastInstant(const Duration(hours: 2)),
        },
      ];
    }
    return [
      {
        'id': 'm-g-1',
        'senderUserId': 'user-hari',
        'senderNameNepali': 'हरि अधिकारी',
        'senderNameEnglish': 'Hari Adhikari',
        'sequence': 1,
        'content': _pick(
          'Who can bring people from Pokhara?',
          'पोखराबाट आउनेहरूलाई कसले ल्याउन सक्नुहुन्छ?',
        ),
        'isDeleted': false,
        'readByUserIds': const ['user-hari', 'user-krishna', meUserId],
        'deliveredToUserIds': const ['user-hari', 'user-krishna', meUserId],
        'createdAt': _pastInstant(const Duration(hours: 1, minutes: 30)),
      },
      {
        'id': 'm-g-2',
        'senderUserId': 'user-krishna',
        'senderNameNepali': 'कृष्ण अधिकारी',
        'senderNameEnglish': 'Krishna Adhikari',
        'sequence': 2,
        'content': _pick(
          'I have three free seats. Leaving Friday morning.',
          'मसँग तीन सिट खाली छन्। शुक्रबार बिहान निस्कँदैछु।',
        ),
        'isDeleted': false,
        'readByUserIds': const ['user-krishna', meUserId],
        'deliveredToUserIds': const ['user-krishna', meUserId],
        'createdAt': _pastInstant(const Duration(hours: 1, minutes: 20)),
      },
      {
        'id': 'm-g-3',
        'senderUserId': meUserId,
        'sequence': 3,
        'content': _pick(
          'Nisha and I will come with you!',
          'निशा र म तपाईंसँगै आउनेछौँ!',
        ),
        'isDeleted': false,
        'readByUserIds': const [meUserId, 'user-krishna', 'user-sita'],
        'deliveredToUserIds': const [meUserId, 'user-krishna', 'user-sita'],
        'createdAt': _pastInstant(const Duration(hours: 1, minutes: 10)),
      },
      {
        'id': 'm-g-4',
        'senderUserId': 'user-sita',
        'senderNameNepali': 'सीता अधिकारी',
        'senderNameEnglish': 'Sita Adhikari',
        'sequence': 4,
        'content': '',
        'isDeleted': false,
        'readByUserIds': const ['user-sita', meUserId],
        'deliveredToUserIds': const ['user-sita', meUserId],
        'createdAt': _pastInstant(const Duration(minutes: 40)),
        'eventCard': {
          'eventId': gatheringEventId,
          'available': true,
          'title': _pick('Family gathering', 'पारिवारिक भेटघाट'),
          'startsAt': _utcInstant(9, hour: 10, minute: 0),
          'solarDate': _bsIso(_adDay(9)),
          'isAllDay': false,
          'location': _pick('Bhaktapur', 'भक्तपुर'),
          'myRsvp': 'GOING',
          'eventType': 'GENERAL_EVENT',
          'lifecycleState': 'ACTIVE',
        },
      },
      {
        'id': 'm-g-5',
        'senderUserId': meUserId,
        'sequence': 5,
        'content': _pick(
          'Yes, I will bring oranges and tea.',
          'हुन्छ, म सुन्तला र चिया लिएर आउनेछु।',
        ),
        'isDeleted': false,
        'readByUserIds': const [meUserId],
        'deliveredToUserIds': const [meUserId, 'user-sita'],
        'createdAt': _pastInstant(const Duration(minutes: 18)),
      },
    ];
  }

  List<Map<String, dynamic>> get notifications => [
        {
          'id': 'notif-1',
          'category': 'EVENT',
          'subject': _pick('Family gathering', 'पारिवारिक भेटघाट'),
          'messageEn': 'Sita shared the event details in the group chat.',
          'messageNe': 'सीताले समूह कुराकानीमा कार्यक्रमको विवरण साझा गर्नुभयो।',
          'destination': '/chat',
          'readAt': null,
          'createdAt': _pastInstant(const Duration(minutes: 40)),
        },
        {
          'id': 'notif-2',
          'category': 'COMMUNITY',
          'subject': _pick('New community post', 'नयाँ समुदाय पोस्ट'),
          'messageEn': 'Krishna posted a new family update.',
          'messageNe': 'कृष्णले नयाँ पारिवारिक समाचार राख्नुभयो।',
          'destination': '/community',
          'readAt': null,
          'createdAt': _pastInstant(const Duration(hours: 2)),
        },
        {
          'id': 'notif-3',
          'category': 'BROADCAST',
          'subject': _pick('Family announcement', 'पारिवारिक सूचना'),
          'messageEn': 'Share scanned photos before the Bhaktapur gathering.',
          'messageNe': 'भक्तपुरको भेटघाटअघि पुराना तस्बिर साझा गर्नुहोला।',
          'destination': '/broadcasts',
          'broadcastId': 'bc-1',
          'readAt': _pastInstant(const Duration(hours: 4)),
          'createdAt': _pastInstant(const Duration(hours: 6)),
        },
        {
          'id': 'notif-4',
          'subject': _pick('Family connections', 'पारिवारिक सम्बन्ध'),
          'messageEn': 'Your family link request is waiting for confirmation.',
          'messageNe': 'तपाईंको पारिवारिक सम्बन्ध अनुरोध पुष्टिको पर्खाइमा छ।',
          'destination': '/link-requests',
          'readAt': _pastInstant(const Duration(days: 1)),
          'createdAt': _pastInstant(const Duration(days: 2)),
        },
      ];

  List<Map<String, dynamic>> get invites => [
        {
          'id': 'inv-1',
          'destinationHint': 'r***@example.com',
          'status': 'issued',
          'expiresAt': _utcInstant(14, hour: 12, minute: 0),
        },
        {
          'id': 'inv-2',
          'destinationHint': 'a***@example.com',
          'status': 'used',
          'expiresAt': _utcInstant(-5, hour: 12, minute: 0),
        },
        {
          'id': 'inv-3',
          'destinationHint': 'k***@example.com',
          'status': 'revoked',
          'expiresAt': _utcInstant(3, hour: 12, minute: 0),
        },
      ];

  Map<String, dynamic> get linkRequests => {
        'incoming': [
          {
            'id': 'lr-in-1',
            'parentPersonId': mePersonId,
            'childPersonId': 'p-nisha',
            'childName': null,
            'viewerSide': 'parent',
            'parentRole': 'BIOLOGICAL',
            'status': 'proposed',
            'parentAcceptedAt': null,
            'childAcceptedAt': _pastInstant(const Duration(hours: 5)),
          },
        ],
        'outgoing': [
          {
            'id': 'lr-out-1',
            'parentPersonId': 'p-hari',
            'childPersonId': mePersonId,
            'childName': null,
            'viewerSide': 'child',
            'parentRole': 'BIOLOGICAL',
            'status': 'half_accepted',
            'parentAcceptedAt': null,
            'childAcceptedAt': _pastInstant(const Duration(days: 1)),
          },
          {
            'id': 'lr-out-2',
            'parentPersonId': mePersonId,
            'childPersonId': 'p-rohan',
            'childName': null,
            'viewerSide': 'parent',
            'parentRole': 'BIOLOGICAL',
            'status': 'committed',
            'parentAcceptedAt': _pastInstant(const Duration(days: 10)),
            'childAcceptedAt': _pastInstant(const Duration(days: 9)),
          },
        ],
      };

  Map<String, dynamic> calendarPeriod(Uri uri) {
    final source = uri.queryParameters['source'] ?? 'BS';
    final view = uri.queryParameters['view'] ?? 'DAY';
    final requestedDate = uri.queryParameters['date'] ?? '';
    final todayAd = _ymd(_adDay(0));
    final todayBs = _bsIso(_adDay(0)) ?? '';

    final datedEvents = <(int, Map<String, dynamic>)>[
      (0, _todayAgendaEvent),
      (2, _lunchEvent),
      (9, gatheringEvent),
      (23, _pujaEvent),
      (29, _schoolEvent),
    ];

    if (view == 'DAY') {
      final matches = <Map<String, dynamic>>[];
      for (final (offset, event) in datedEvents) {
        final ad = _adDay(offset);
        final bsMatch = _bsIso(ad) == requestedDate;
        final adMatch = _ymd(ad) == requestedDate;
        if ((source == 'BS' && bsMatch) || (source == 'AD' && adMatch)) {
          matches.add({...event, 'displayDate': requestedDate});
        }
      }
      if (matches.isEmpty &&
          (requestedDate == todayBs || requestedDate == todayAd)) {
        matches.add({..._todayAgendaEvent, 'displayDate': requestedDate});
      }
      return {
        'items': matches,
        'nextBefore': null,
        'days': const <Map<String, dynamic>>[],
        'undatedCount': 0,
        'period': {
          'label': _pick('Family calendar', 'पारिवारिक पात्रो'),
          'source': source,
          'view': view,
          'date': requestedDate,
        },
      };
    }

    final days = <Map<String, dynamic>>[];
    for (final (offset, _) in datedEvents) {
      final ad = _adDay(offset);
      final dateStr = source == 'BS' ? _bsIso(ad) : _ymd(ad);
      if (dateStr != null) {
        days.add({
          'date': dateStr,
          'day': source == 'BS' ? (BsDay.fromAd(ad)?.day ?? ad.day) : ad.day,
          'count': 1,
        });
      }
    }
    return {
      'items': const <Map<String, dynamic>>[],
      'nextBefore': null,
      'days': days,
      'undatedCount': 0,
      'period': {
        'label': _pick('Family calendar', 'पारिवारिक पात्रो'),
        'source': source,
        'view': view,
        'date': requestedDate,
      },
    };
  }
}

/// Fictional [GenealogyApiService] backed by [MockClient] and an in-memory chat socket.
class GalleryApi extends GenealogyApiService {
  GalleryApi({
    required this.fixture,
    bool signedIn = true,
  }) : super(
          sessionStore: GallerySessionStore(),
          chatOutboxStore: GalleryChatOutboxStore(),
          client: MockClient((request) => _route(fixture, request)),
        ) {
    if (signedIn) {
      setAuthToken(galleryToken(GalleryFixture.meUserId));
    }
  }

  final GalleryFixture fixture;

  @override
  Future<Capabilities> capabilities() async =>
      const Capabilities(bsConversionApproved: true);

  @override
  Future<ChatConnection> openChatConnection() async =>
      GalleryChatConnection(fixture.messagesFor);

  /// The fictional family's answer, for a server that adds its own first steps.
  static Future<http.Response> answer(
          GalleryFixture fixture, http.Request request) =>
      _route(fixture, request);

  static Future<http.Response> _route(
    GalleryFixture fixture,
    http.Request request,
  ) async {
    if (fixture.offline) {
      throw http.ClientException('Offline gallery mode');
    }
    final method = request.method;
    final path = request.url.path;

    if (path == '/auth/email/request' || path == '/auth/otp/request') {
      return _json({
        'otpSessionId': 'gallery-otp-session',
        'cooldownSeconds': 60,
        'expiresInSeconds': 300,
      });
    }
    if (path == '/claims/disputes/mine') {
      return _json({'items': const <Object>[], 'nextCursor': null});
    }
    if (path == '/capabilities') {
      return _json({
        'communityReels': false,
        'chatCalls': false,
        'bsConversionApproved': true,
      });
    }
    if (path == '/our-roots') {
      return _json({
        'linked': true,
        'vansha': {
          'personId': fixture.myProfile['personId'],
          'gotra': fixture._pick('Kashyap', 'कश्यप'),
          'gotraConfirmed': true,
          'branchNepali': 'कास्की शाखा',
          'branchEnglish': 'Kaski branch',
          'people': 12,
          'generations': 4,
        },
        'topics': <Object>[],
      });
    }
    if (path == '/profile/me') {
      return _json(fixture.myProfile);
    }
    if (path == '/profile/privacy' || path == '/profile/profile') {
      return _json(fixture.myProfile);
    }
    if (path == '/genealogy/search') {
      final query = (request.url.queryParameters['query'] ?? '').toLowerCase();
      final items = fixture.peopleSummaries.values.where((p) {
        if (query.isEmpty) {
          return true;
        }
        final combined =
            '${p['primaryNameEnglish']} ${p['primaryNameNepali']}'.toLowerCase();
        return combined.contains(query);
      }).toList();
      return _json({
        'items': items,
        'total': items.length,
        'page': 1,
        'limit': 20,
      });
    }
    if (path == '/genealogy/branches') {
      return _json([
        {
          'id': 'br-bhaktapur',
          'nameNepali': 'भक्तपुर शाखा',
          'nameEnglish': 'Bhaktapur branch',
        },
      ]);
    }
    if (path == '/genealogy/link-requests') {
      return _json(fixture.linkRequests);
    }
    if (path.startsWith('/genealogy/link-requests/') && method == 'POST') {
      return _json({'success': true});
    }
    if (path.startsWith('/genealogy/people/')) {
      final segments = request.url.pathSegments;
      final personId = segments[2];
      if (path.endsWith('/tree')) {
        return _json(fixture.treeFor(personId));
      }
      if (path.endsWith('/path')) {
        return _json({
          'path': {
            'nodes': const [
              {'personId': GalleryFixture.mePersonId},
              {'personId': GalleryFixture.hariPersonId},
              {'personId': 'p-devi'},
            ],
            'steps': const ['parent', 'parent'],
            'hops': 2,
          },
        });
      }
      if (path.endsWith('/memorial')) {
        return _json({
          'personId': personId,
          'livingStatus': 'DECEASED',
          'deathDateAd': null,
          'deathDateBs': '2072-04-12',
          'biography': fixture.nepali
              ? 'उहाँले गाउँमा पहिलो पुस्तकालय खोल्नुभयो र हरेक शनिबार परिवारलाई सँगै खाना खान बोलाउनुहुन्थ्यो।'
              : 'He opened the first library in the village and called the whole family for lunch every Saturday.',
          'deathTithi': {
            'text': fixture.nepali ? 'साउन शुक्ल द्वादशी' : 'Shrawan Shukla Dwadashi',
            'source': 'FAMILY_KNOWLEDGE',
            'verified': true,
            'verifiedAt': '2026-10-01T00:00:00Z',
          },
          'createdAt': '2026-10-01T00:00:00Z',
        });
      }
      return _json(fixture.personDetail(personId));
    }
    if (path == '/claims/mine') {
      if (fixture.homeScenario == GalleryHomeScenario.feedNewUser) {
        return _json({'items': const <Object>[], 'nextCursor': null});
      }
      return _json({
        'items': [
          {'id': '6f0c3b1e-1111-4222-8333-444455556666', 'status': 'PENDING_TIER1', 'targetPersonName': 'Maya Adhikari'},
        ],
        'nextCursor': null,
      });
    }
    if (path == '/claims/claim-corr-1') {
      return _json({
        'id': 'claim-corr-1',
        'claimantUserId': GalleryFixture.meUserId,
        'status': 'CORRECTION_REQUESTED',
        'version': 2,
        'relationshipDescription': fixture.nepali
            ? 'हरि अधिकारी मेरो बुबा हुनुहुन्छ।'
            : 'Hari Adhikari is my father.',
        'correctionRequestNotes': fixture.nepali
            ? 'कृपया आफ्नो पूरा नाम र परिवारको नाता स्पष्ट लेख्नुहोस्।'
            : 'Please write your full name and how you are related to the family.',
      });
    }
    if (path == '/auth/sessions') {
      return _json({
        'items': [
          for (final current in [true, false])
            {
              'id': 'session-$current',
              'isCurrent': current,
              'platform': 'android',
              'deviceInfo': {'platform': 'android', 'deviceId': 'x'},
              'authenticatedAt': '2026-12-20T04:15:00Z',
              'expiresAt': '2027-01-20T04:15:00Z',
            },
        ],
        'nextCursor': null,
      });
    }
    if (path == '/notifications/follows') {
      return _json([
        {'id': 'f1', 'targetType': 'PERSON', 'personId': 'p-hari'},
        {'id': 'f2', 'targetType': 'IMMEDIATE_FAMILY'},
      ]);
    }
    if (path == '/map/households') {
      return _json({
        'data': [
          {'title': 'Bhaktapur', 'district': 'Bhaktapur', 'municipality': 'Bhaktapur', 'approxLatitude': 27.7, 'approxLongitude': 85.4, 'totalHouseholds': 4},
          {'title': 'Kaski', 'district': 'Kaski', 'municipality': 'Pokhara', 'approxLatitude': 28.2, 'approxLongitude': 84.0, 'totalHouseholds': 2},
        ],
      });
    }
    if (path == '/map/mine') {
      return http.Response('null', 200, headers: {'content-type': 'application/json'});
    }
    if (path == '/change-requests') {
      return _json([
        for (final status in ['PENDING', 'APPROVED'])
          {
            'id': '7a0c3b1e-1111-4222-8333-44445555$status',
            'requesterUserId': GalleryFixture.meUserId,
            'type': 'ADD_CHILD',
            'status': status,
            'createdAt': '2026-12-20T04:15:00Z',
            'targetPersonId': 'p-hari',
            'proposedChanges': <String, dynamic>{},
          },
      ]);
    }
    if (path == '/me/policies') {
      return _json({
        'documents': [
          {
            'id': 'rule-1',
            'version': 1,
            'contentHash': 'sample',
            'titleEn': 'How we use your family details',
            'titleNe': 'तपाईंको पारिवारिक विवरण कसरी प्रयोग हुन्छ',
            'bodyEn': 'Only your family can see your details.',
            'bodyNe': 'तपाईंको विवरण परिवारले मात्र देख्छन्।',
          },
        ],
      });
    }
    if (path == '/notifications/broadcasts') {
      return _json([
        {
          'id': '6f0c3b1e-1111-4222-8333-444455556666',
          'title': 'Family gathering place has changed',
          'createdAt': '2026-12-20T04:15:00Z',
        },
      ]);
    }
    if (path == '/life/birthdays/upcoming') {
      return _json(fixture.birthdaysResponse);
    }
    if (path == '/calendar/events') {
      return _json(fixture.calendarEvents);
    }
    if (path == '/calendar/events/preview') {
      return _json({
        'previewId': 'preview',
        'selection': {'type': 'DEFAULT'},
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 10))
            .toIso8601String(),
        'recipientCount': 3,
        'unclaimedPersonCount': 2,
        'recipients': [
          {'userId': 'u1', 'personId': 'p-hari', 'name': 'हरि अधिकारी'},
          {'userId': 'u2', 'personId': 'p-gita', 'name': 'गीता अधिकारी'},
          {'userId': 'u3', 'personId': 'p-ram', 'name': 'राम अधिकारी'},
        ],
      });
    }
    if (path == '/calendar/period') {
      return _json(fixture.calendarPeriod(request.url));
    }
    if (path == '/calendar/browse') {
      return _json({'items': fixture.allEvents, 'nextBefore': null});
    }
    if (path == '/calendar/recurrences') {
      return _json(const <Map<String, dynamic>>[]);
    }
    if (path.startsWith('/calendar/events/')) {
      final eventId = request.url.pathSegments[2];
      if (request.url.pathSegments.last == 'roster') {
        return _json(fixture.eventRoster(eventId));
      }
      if (request.url.pathSegments.contains('photos') &&
          fixture.eventPhotos.isNotEmpty) {
        final last = request.url.pathSegments.last;
        if (last != 'photos') {
          return http.Response.bytes(
              fixture.eventPhotos[int.parse(last) % fixture.eventPhotos.length],
              200);
        }
        return _json({
          'items': [
            for (var i = 0; i < 4; i++)
              {
                'id': '$i',
                'createdAt': DateTime.now().toUtc().toIso8601String(),
                'uploaderNameNepali': 'हरि अधिकारी',
                'uploaderNameEnglish': 'Hari Adhikari',
                'status': i == 0 ? 'PROCESSING' : 'READY',
                'canRemove': i == 1,
              },
          ],
          'nextBefore': null,
        });
      }
      if (request.url.pathSegments.contains('photos')) {
        return _json({'message': 'none'}, 404);
      }
      if (path.endsWith('/history')) {
        return _json([
          {
            'version': 2,
            'action': 'CALENDAR_EVENT_UPDATED',
            'createdAt': DateTime.now().toUtc().toIso8601String(),
          },
          {
            'version': 1,
            'action': 'CALENDAR_EVENT_CREATED',
            'createdAt': DateTime.now()
                .toUtc()
                .subtract(const Duration(days: 2))
                .toIso8601String(),
          },
        ]);
      }
      if (path.endsWith('/rsvp') && method == 'POST') {
        return _json({'success': true, 'myRsvp': 'GOING'});
      }
      final event = fixture.allEvents.firstWhere(
        (e) => e['id'] == eventId,
        orElse: () => fixture.gatheringEvent,
      );
      return _json(event);
    }
    if (path == '/notifications/broadcasts') {
      return _json(fixture.broadcasts);
    }
    if (path == '/notifications') {
      return _json({'items': fixture.notifications, 'nextCursor': null});
    }
    if (path.startsWith('/notifications/') && method == 'POST') {
      return _json({'success': true});
    }
    if (path == '/notifications/preferences') {
      return _json(const {
        'inAppEnabled': true,
        'workflowEnabled': true,
        'chatEnabled': true,
        'familyEventsEnabled': true,
      });
    }
    if (path.endsWith('/comments/browse')) {
      return _json({
        'items': [
          {
            'id': 'c-1',
            'authorNameNepali': 'हरि अधिकारी',
            'authorNameEnglish': 'Hari Adhikari',
            'content': fixture.nepali
                ? 'मसँग हजुरबुबाको एउटा तस्बिर छ, शनिबार ल्याउँछु।'
                : 'I have one of grandfather. I will bring it on Saturday.',
            'createdAt': '2026-12-23T10:00:00Z',
            'canRemove': false,
          },
          {
            'id': 'c-2',
            'authorNameNepali': 'सीता अधिकारी',
            'authorNameEnglish': 'Sita Adhikari',
            'content': fixture.nepali ? 'धेरै राम्रो!' : 'Wonderful!',
            'createdAt': '2026-12-23T08:00:00Z',
            'canRemove': true,
          },
        ],
        'nextBefore': null,
      });
    }
    if (path.startsWith('/community/posts/') && path.contains('/media/')) {
      return http.Response.bytes(
          File('assets/heritage/window.jpg').readAsBytesSync(), 200);
    }
    if (path.endsWith('/comment-reports')) {
      return _json({
        'items': [
          {
            'sequence': 1,
            'commentId': 'c-1',
            'content': fixture.nepali
                ? 'शनिबार भेटघाटमा म पुरानो तस्बिर ल्याउँछु।'
                : 'I will bring an old photo on Saturday.',
            'category': 'OTHER',
            'reason': fixture.nepali
                ? 'यो गलत ठाउँमा राखिएको छ।'
                : 'Posted in the wrong place.',
            'status': 'OPEN',
            'removed': false,
            'canRestore': false,
            'moderationVersion': 1,
          },
        ],
        'nextBefore': null,
      });
    }
    if (path == '/community/posts') {
      return _json(fixture.communityPosts);
    }
    if (path == '/chat/conversations') {
      return _json(fixture.conversations);
    }
    if (path == '/chat/conversations/${GalleryFixture.groupConversationId}') {
      return _json({
        'id': GalleryFixture.groupConversationId,
        'title': fixture.nepali ? 'पारिवारिक भेटघाट' : 'Family gathering',
        'description': fixture.nepali
            ? 'शनिबारको खाना र यात्रा सल्लाह।'
            : 'Saturday lunch and ride sharing.',
        'myRole': 'OWNER',
        'isOwner': true,
        'canManage': true,
        'memberCount': 3,
        'version': 1,
        'members': [
          {
            'userId': GalleryFixture.meUserId,
            'name': fixture.nepali ? 'माया अधिकारी' : 'Maya Adhikari',
            'role': 'OWNER',
          },
          {
            'userId': 'user-hari',
            'name': fixture.nepali ? 'हरि अधिकारी' : 'Hari Adhikari',
            'role': 'ADMIN',
          },
          {
            'userId': 'user-sita',
            'name': fixture.nepali ? 'सीता अधिकारी' : 'Sita Adhikari',
            'role': 'MEMBER',
          },
        ],
      });
    }
    if (path.startsWith('/chat/conversations/') && path.endsWith('/messages')) {
      final id = request.url.pathSegments[2];
      return _json(fixture.messagesFor(id));
    }
    if (path == '/auth/access-invites/mine') {
      return _json({'items': fixture.invites, 'nextCursor': null});
    }
    if (path == '/cultural/content/published/cult-1/picture') {
      return http.Response.bytes(
          File('assets/heritage/temple.jpg').readAsBytesSync(), 200);
    }
    if (path == '/cultural/content/published') {
      return _json(fixture.cultureArticles);
    }
    return _json({'message': 'Unmocked gallery route: $method $path'}, 404);
  }
}
