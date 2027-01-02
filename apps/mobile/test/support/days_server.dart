// A made-up family with a wedding of several days, following
// packages/contracts/src/event-days.ts. Everybody here is invented.
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';

import 'gallery_api.dart';

const me = 'user-me';

http.Response ok(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json; charset=utf-8'});

String isoDay(int fromToday) {
  final now = DateTime.now().toUtc().add(const Duration(minutes: 345));
  return DateTime.utc(now.year, now.month, now.day + fromToday)
      .toIso8601String()
      .substring(0, 10);
}

class DaysServer {
  DaysServer({this.on = true, this.manage = false});

  /// EVENT_DAYS_ENABLED.
  bool on;
  bool manage;

  /// Every request that is not a GET, with its body.
  final sent = <({String method, String path, Map<String, dynamic> body})>[];
  final asked = <String>[];

  /// Lets a test refuse or change an answer.
  http.Response? Function(http.Request request)? answer;

  int scheduleVersion = 3;

  static Map<String, dynamic> day(String id, int position, String ne, String en,
          int from,
          {String? time = '10:00',
          String? place,
          String? note,
          String? response = 'INVITED'}) =>
      {
        'id': id,
        'position': position,
        'nameNepali': ne,
        'nameEnglish': en,
        'date': isoDay(from),
        'solarDate': null,
        'time': time,
        'startsAt': '${isoDay(from)}T04:15:00.000Z',
        'place': place,
        'note': note,
        'isPast': from < 0,
        'version': 1,
        'myResponse': response,
        'myPartySize': null,
      };

  late List<Map<String, dynamic>> days = [
    day('d1', 1, 'स्वस्तिवाचन', 'Blessing', -1,
        place: 'काल्पनिक घर', response: 'GOING'),
    day('d2', 2, 'विवाह', 'Wedding', 2,
        time: '11:30',
        place: 'काल्पनिक भोज घर, ललितपुर',
        note: 'Please come in time for the photos.'),
    day('d3', 3, 'स्वागत भोज', 'Welcome feast', 3, time: null),
  ];

  Map<String, dynamic> get schedule => {
        'dayCount': days.length,
        'first': {'date': days.first['date'], 'solarDate': null},
        'last': {'date': days.last['date'], 'solarDate': null},
        'next': days.where((d) => d['isPast'] != true).firstOrNull,
      };

  Map<String, dynamic> get event => {
        'id': 'wedding',
        'createdByUserId': 'user-host',
        'title': 'आशा र दीपकको विवाह',
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'INVITED_ONLY',
        'lifecycleState': 'ACTIVE',
        'version': 2,
        'canManage': manage,
        // The first day's for apps that know one date; a single event to come.
        'startsAt': '${days[on ? 0 : 1]['date']}T04:15:00.000Z',
        'myRsvp': 'INVITED',
        if (on) 'schedule': schedule,
      };

  Map<String, dynamic> get detail => {
        ...event,
        if (on) 'days': days,
        if (on)
          'answerFor': [
            {
              'personId': 'p-hari',
              'displayName': 'Hari Kalpanik',
              'displayNameNepali': 'हरि काल्पनिक',
              'displayNameEnglish': 'Hari Kalpanik',
              'response': 'INVITED',
            }
          ],
      };

  Map<String, dynamic> get roster => {
        'eventId': 'wedding',
        'askPartySize': false,
        'days': [
          for (final d in days)
            {
              'dayId': d['id'],
              'counts': {'going': 1, 'maybe': 0, 'declined': 0, 'awaiting': 1},
              'people': [
                {
                  'personId': 'p-sita',
                  'userId': 'u-sita',
                  'displayName': 'Sita Kalpanik',
                  'response': 'GOING',
                  'hasApp': true,
                },
                {
                  'personId': 'p-hari',
                  'displayName': 'Hari Kalpanik',
                  'response': 'INVITED',
                  'hasApp': false,
                  'canAnswerFor': true,
                },
              ],
            }
        ],
      };

  static Map<String, dynamic> _template(
          String? id, String? key, String ne, String en, List<int> offsets,
          {bool canDelete = false}) =>
      {
        'id': id,
        if (key != null) 'key': key,
        'nameNepali': ne,
        'nameEnglish': en,
        'canDelete': canDelete,
        'days': [
          for (var i = 0; i < offsets.length; i++)
            {
              'nameNepali': 'चरण ${i + 1}',
              'nameEnglish': 'Part ${i + 1}',
              'offsetDays': offsets[i],
            }
        ],
      };

  Map<String, dynamic> get templates => {
        'builtIn': [
          _template(null, 'WEDDING_4_DAYS', '४ दिनको विवाह', 'Wedding, 4 days',
              [0, 1, 2, 3]),
          _template(null, 'WEDDING_2_DAYS', '२ दिनको विवाह', 'Wedding, 2 days',
              [0, 1]),
          _template(
              null, 'WEDDING_1_DAY', '१ दिनको विवाह', 'Wedding, 1 day', [0]),
          _template(null, 'BRATABANDHA', 'व्रतबन्ध', 'Bratabandha', [0, 1]),
          _template(null, 'EMPTY', 'खाली', 'Empty', [0]),
        ],
        'family': [
          _template('t1', null, 'हाम्रो घरको विवाह', 'Our house wedding', [0, 2],
              canDelete: true),
        ],
      };

  Future<http.Response> handle(http.Request request) async {
    final path = request.url.path;
    asked.add('${request.method} $path');
    if (request.method != 'GET') {
      sent.add((
        method: request.method,
        path: path,
        body: request.body.isEmpty
            ? <String, dynamic>{}
            : jsonDecode(request.body) as Map<String, dynamic>
      ));
    }
    final refused = answer?.call(request);
    if (refused != null) return refused;
    return switch ((request.method, path)) {
      ('GET', '/capabilities') => ok({'eventDays': on}),
      ('GET', '/calendar/events') => ok([event]),
      ('GET', '/calendar/events/wedding') => ok(detail),
      ('GET', '/calendar/events/wedding/days') => ok({
          'eventId': 'wedding',
          'canManage': true,
          'scheduleVersion': scheduleVersion,
          'days': days,
        }),
      ('PUT', '/calendar/events/wedding/days') =>
        ok({'eventId': 'wedding', 'canManage': true, 'days': days}),
      ('GET', '/calendar/events/wedding/days/roster') => ok(roster),
      ('GET', '/calendar/events/wedding/roster') => ok({
          'eventId': 'wedding',
          'people': [
            {'personId': 'p-sita', 'displayName': 'Sita Kalpanik', 'response': 'GOING'},
            {'personId': 'p-hari', 'displayName': 'Hari Kalpanik', 'response': 'INVITED'},
          ],
        }),
      ('GET', '/calendar/event-templates') => ok(templates),
      ('POST', '/calendar/event-templates') => ok(templates['family'][0], 201),
      ('POST', '/calendar/events') => ok({'id': 'wedding'}, 201),
      ('POST', _) when path.endsWith('/rsvp') =>
        ok({'success': true, 'myRsvp': 'GOING', 'days': []}),
      _ => ok(<Object>[]),
    };
  }

  GenealogyApiService api() => GenealogyApiService(
        client: MockClient(handle),
        sessionStore: GallerySessionStore(),
        chatOutboxStore: GalleryChatOutboxStore(),
        lastSeenStore: MemoryLastSeenStore(),
      )..setAuthToken(galleryToken(me));
}
