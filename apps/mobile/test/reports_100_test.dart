// REPORTS-100: reports of an event, an event photo and a chat message decided
// on the phone. Fictional fixtures.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/reported_thing_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/open_reports.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'reports_94_test.dart' show press, reveal, show, write;
import 'support/fake_voice_audio.dart';

/// A 1 x 1 picture.
final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

class _Server {
  _Server(this.kind);
  final String kind;

  /// An older server: no `id`, and none of the new fields.
  bool older = false;
  bool decided = false, quicker = false, noPicture = false;
  bool mayOpen = true, mayCancel = true, own = false, deleted = false;
  int reports = 1;

  /// Removed or cancelled after the page was read: "keep" is refused.
  bool goneMeanwhile = false;
  final asked = <String>[];
  String? mime;
  final writes = <String>[];

  OpenReport get report => OpenReport(
      kind, const {'EVENT': 'e1', 'EVENT_PHOTO': 'p1'}[kind] ?? 'm1', null,
      reviewId: 'r0', eventId: kind == 'CHAT_MESSAGE' ? null : 'e1');

  List<Map<String, dynamic>> _content() => [
        for (var i = 0; i < reports; i++)
          {
            'id': 'r$i',
            'targetType': kind,
            'targetId': report.id,
            'eventId': 'e1',
            'eventTitle': 'Made-up gathering',
            'reason': 'Made-up reason $i',
            'status': decided ? 'DISMISSED' : 'OPEN',
            'createdAt': '2027-01-01T11:00:00.000Z',
            if (!older) 'ownContent': own,
          },
        // The older server sends everything it has.
        if (older)
          {
            'id': 'other',
            'targetType': 'EVENT',
            'targetId': 'e2',
            'eventId': 'e2',
            'eventTitle': 'Another made-up event',
            'reason': 'Unrelated made-up reason',
            'status': 'OPEN',
            'createdAt': '2027-01-01T11:00:00.000Z',
          },
      ];

  List<Map<String, dynamic>> _chat() => [
        for (var i = 0; i < reports; i++)
          {
            'id': 'r$i',
            'reason': 'Made-up reason $i',
            'status': decided ? 'DISMISSED' : 'OPEN',
            'createdAt': '2027-01-01T11:00:00.000Z',
            'content': deleted ? '' : 'Made-up unkind words',
            'isDeleted': deleted,
            'hasAttachment': mime != null,
            if (!older) ...{
              'messageId': 'm1',
              'ownMessage': own,
              'chatType': 'GROUP',
              'senderNameNepali': 'हरि परीक्षण',
              'senderNameEnglish': 'Hari Test',
              if (mime != null)
                'attachment': {'mimeType': mime, 'durationSeconds': 4},
            },
          },
      ];

  GenealogyApiService api() {
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        client: MockClient((http.Request request) async {
          final path = request.url.path;
          final get = request.method == 'GET';
          if (!get) writes.add('$path ${request.body}');
          if (path == '/me/open-reports') {
            expect(request.url.queryParameters['phone'], '1');
            return jsonResponse({
              'total': decided ? 0 : 1,
              'items': [
                if (!decided)
                  {
                    'kind': kind,
                    'id': report.id,
                    'reviewId': 'r0',
                    'eventId': report.eventId,
                    'postId': null,
                    'reportCount': reports,
                  }
              ]
            });
          }
          if (path == '/claims/to-decide' ||
              path == '/change-requests/to-decide') {
            return jsonResponse([]);
          }
          if (path == '/calendar/content-reports') {
            return jsonResponse({'items': _content()});
          }
          if (path == '/chat/reports') return jsonResponse(_chat());
          if (path.endsWith('/resolve')) {
            asked.add(request.url.query);
            if (goneMeanwhile && request.url.query == 'keep=1') {
              if (kind == 'CHAT_MESSAGE') deleted = true;
              return jsonResponse({'errorCode': 'CONTENT_ALREADY_REMOVED'}, 409);
            }
            if (quicker) {
              decided = true;
              return jsonResponse(
                  {'message': 'This report has already been resolved'}, 409);
            }
            if (path.contains('/r${reports - 1}/')) decided = true;
            return jsonResponse({'success': true}, 201);
          }
          if (path == '/calendar/events/e1') {
            if (!mayOpen) return jsonResponse({'message': 'Not found'}, 404);
            return jsonResponse({
              'id': 'e1',
              'title': 'Made-up gathering',
              'startsAt': '2027-02-01T04:15:00.000Z',
              'location': 'Made-up hall',
              'createdByUserId': 'other',
              'invitedBy': {
                'nameNepali': 'सीता परीक्षण',
                'nameEnglish': 'Sita Test'
              },
              'audienceScope': 'INVITED_ONLY',
              'lifecycleState': 'ACTIVE',
              'canManage': mayCancel,
              'noticeCount': 7,
              'version': 3,
            });
          }
          if (path == '/calendar/events/e1/cancel') {
            return jsonResponse({'id': 'e1'}, 201);
          }
          if (path.endsWith('/photos/p1') || path.endsWith('/attachment')) {
            if (noPicture) return jsonResponse({'message': 'Not found'}, 404);
            return http.Response.bytes(
                Uint8List.fromList(
                    (mime ?? 'image/png').startsWith('image/') ? _png : [1, 2]),
                200);
          }
          return jsonResponse({'message': 'Not found'}, 404);
        }))
      ..setAuthToken(
          'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.s');
    addTearDown(api.dispose);
    return api;
  }
}

Future<void> _settlePicture(WidgetTester tester) async {
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)));
  await tester.pumpAndSettle();
}

Future<_Server> _open(WidgetTester tester, _Server server, String language,
    {FakeVoiceAudio? voice}) async {
  await show(
      tester,
      ReportedThingScreen(
          api: server.api(), report: server.report, voiceAudio: voice),
      language,
      scroll: false);
  await _settlePicture(tester);
  return server;
}

Future<void> _send(WidgetTester tester) async {
  await write(tester, 'Made-up note');
  await press(tester, find.byKey(const Key('post-review-send')));
}

bool _enabled(WidgetTester tester, Key key) =>
    tester.widget<ButtonStyleButton>(find.byKey(key)).onPressed != null;

void main() {
  for (final language in ['en', 'ne']) {
    final ne = language == 'ne';
    String words(String nepali, String english) => ne ? nepali : english;

    testWidgets('REPORTS-100 every kind is a row that opens ($language)',
        (tester) async {
      for (final kind in ['EVENT', 'EVENT_PHOTO', 'CHAT_MESSAGE']) {
        await show(
            tester,
            ReviewSection(api: _Server(kind).api(), familyId: 'fam-1'),
            language);
        expect(find.byKey(const Key('review-report-website')), findsNothing);
        expect(
            find.textContaining(words('एडमिन वेबसाइट', 'admin website')),
            findsNothing);
        await press(
            tester,
            find.byKey(Key(
                'review-report-$kind-${_Server(kind).report.id}')));
        await _settlePicture(tester);
        expect(find.byKey(const Key('reported-thing')), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'REPORTS-100 keeps an event from the list and says so ($language)',
        (tester) async {
      final server = _Server('EVENT')..reports = 2;
      await show(tester,
          ReviewSection(api: server.api(), familyId: 'fam-1'), language);
      await press(tester, find.byKey(const Key('review-report-EVENT-e1')));
      expect(find.textContaining('Made-up hall'), findsOneWidget);
      expect(find.textContaining(words('सीता परीक्षण', 'Sita Test')),
          findsOneWidget);
      await reveal(tester, find.text('Made-up reason 1'));
      await press(tester, find.byKey(const Key('thing-keep')));
      expect(
          find.textContaining(words('कार्यक्रम जस्ताको तस्तै रहन्छ',
              'The event stays as it is')),
          findsOneWidget);
      expect(server.writes, isEmpty);
      await _send(tester);
      final body =
          jsonEncode({'decision': 'DISMISSED', 'notes': 'Made-up note'});
      expect(server.writes, [
        '/calendar/content-reports/r0/resolve $body',
        '/calendar/content-reports/r1/resolve $body',
      ]);
      expect(find.byKey(const Key('review-report-EVENT-e1')), findsNothing);
      expect(
          tester.widget<Text>(find.byKey(const Key('review-said'))).data,
          words('कार्यक्रम राखियो। रिपोर्ट बन्द भयो।',
              'The event stays. The report is closed.'));
    });

    testWidgets('REPORTS-100 cancels an event, without telling why ($language)',
        (tester) async {
      final server = await _open(tester, _Server('EVENT'), language);
      await reveal(
          tester,
          find.text(words('रद्द गरेको कार्यक्रम फेरि फर्काउन मिल्दैन।',
              'A cancelled event cannot be brought back.')));
      await press(tester, find.byKey(const Key('thing-remove')));
      expect(
          find.textContaining(
              words('७ जनालाई खबर जान्छ', '7 people are told')),
          findsOneWidget);
      await _send(tester);
      expect(server.writes, [
        '/calendar/events/e1/cancel ${jsonEncode({'version': 3})}',
        '/calendar/content-reports/r0/resolve ${jsonEncode({
              'decision': 'ACTIONED',
              'notes': 'Made-up note'
            })}',
      ]);
    });

    testWidgets(
        'REPORTS-100 offers no cancel to one who may not cancel ($language)',
        (tester) async {
      final server =
          await _open(tester, _Server('EVENT')..mayCancel = false, language);
      expect(find.byKey(const Key('thing-remove')), findsNothing);
      await press(tester, find.byKey(const Key('thing-close')));
      expect(
          find.textContaining(words('कार्यक्रम जस्ताको तस्तै रहन्छ',
              'The event stays as it is')),
          findsOneWidget);
      await _send(tester);
      expect(server.writes.single, contains('"ACTIONED"'));
    });

    testWidgets(
        'REPORTS-100 shows no date or place of an event not open to them ($language)',
        (tester) async {
      await _open(tester, _Server('EVENT')..mayOpen = false, language);
      expect(find.text('Made-up gathering'), findsOneWidget);
      expect(find.byKey(const Key('thing-open-event')), findsNothing);
      expect(find.textContaining('Made-up hall'), findsNothing);
      await reveal(tester, find.byKey(const Key('thing-keep')));
      expect(find.byKey(const Key('thing-remove')), findsNothing);
    });

    testWidgets('REPORTS-100 keeps a photo only once it was seen ($language)',
        (tester) async {
      final server = await _open(
          tester, _Server('EVENT_PHOTO')..noPicture = true, language);
      await reveal(tester, find.byKey(const Key('thing-no-picture')));
      await reveal(tester, find.byKey(const Key('thing-keep')));
      expect(_enabled(tester, const Key('thing-keep')), isFalse);
      // Taking it away needs no look.
      expect(_enabled(tester, const Key('thing-remove')), isTrue);
      server.noPicture = false;
      await _open(tester, server, language);
      await reveal(tester, find.byKey(const Key('thing-picture')), up: true);
      await reveal(tester, find.byKey(const Key('thing-keep')));
      expect(_enabled(tester, const Key('thing-keep')), isTrue);
      await press(tester, find.byKey(const Key('thing-remove')));
      expect(
          find.textContaining(words('सबैका लागि हट्छ', 'for everybody')),
          findsOneWidget);
      await _send(tester);
      expect(server.writes.single, contains('"ACTIONED"'));
    });

    testWidgets('REPORTS-100 their own photo may only be removed ($language)',
        (tester) async {
      await _open(tester, _Server('EVENT_PHOTO')..own = true, language);
      await reveal(tester, find.byKey(const Key('thing-remove')));
      expect(find.byKey(const Key('thing-keep')), findsNothing);
      expect(find.byKey(const Key('thing-own')), findsOneWidget);
    });

    testWidgets('REPORTS-100 removes a message and names its chat ($language)',
        (tester) async {
      final server = await _open(tester, _Server('CHAT_MESSAGE'), language);
      expect(find.text('Made-up unkind words'), findsOneWidget);
      expect(find.textContaining(words('हरि परीक्षण', 'Hari Test')),
          findsOneWidget);
      expect(find.text(words('समूहको कुराकानी', 'A group chat')),
          findsOneWidget);
      await press(tester, find.byKey(const Key('thing-remove')));
      expect(
          find.textContaining(
              words('फिर्ता ल्याउन मिल्दैन', 'cannot be brought back')),
          findsOneWidget);
      await _send(tester);
      expect(server.writes, [
        '/chat/reports/r0/resolve ${jsonEncode({
              'decision': 'REMOVED',
              'note': 'Made-up note'
            })}'
      ]);
    });

    testWidgets('REPORTS-100 a voice message is heard before keep ($language)',
        (tester) async {
      final voice = FakeVoiceAudio();
      await _open(tester, _Server('CHAT_MESSAGE')..mime = 'audio/mp4', language,
          voice: voice);
      await reveal(tester, find.byKey(const Key('thing-keep')));
      expect(_enabled(tester, const Key('thing-keep')), isFalse);
      await reveal(tester, find.byKey(const Key('thing-voice')), up: true);
      await tester.tap(find.byKey(const Key('thing-voice')));
      // The progress timer never settles.
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(voice.calls, contains('play 2'));
      await tester.scrollUntilVisible(find.byKey(const Key('thing-keep')), 120,
          scrollable: find.byType(Scrollable).last);
      expect(_enabled(tester, const Key('thing-keep')), isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('REPORTS-100 a file is saved to be looked at first ($language)',
        (tester) async {
      final saved = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('kashyap/chat_attachments'), (call) async {
        saved.add(call.method);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('kashyap/chat_attachments'), null));
      await _open(tester,
          _Server('CHAT_MESSAGE')..mime = 'application/pdf', language);
      await press(tester, find.byKey(const Key('thing-file')));
      expect(saved, ['save']);
      await reveal(tester, find.byKey(const Key('thing-keep')));
      expect(_enabled(tester, const Key('thing-keep')), isTrue);
    });

    testWidgets('REPORTS-100 own or removed message ($language)',
        (tester) async {
      await _open(tester, _Server('CHAT_MESSAGE')..own = true, language);
      await reveal(tester, find.byKey(const Key('thing-own')));
      expect(find.byKey(const Key('thing-keep')), findsNothing);
      expect(find.byKey(const Key('thing-remove')), findsNothing);
      final server =
          await _open(tester, _Server('CHAT_MESSAGE')..deleted = true, language);
      await press(tester, find.byKey(const Key('thing-close')));
      await _send(tester);
      expect(server.writes.single, contains('"DISMISSED"'));
    });

    testWidgets('REPORTS-100 decided before or meanwhile ($language)',
        (tester) async {
      await _open(tester, _Server('EVENT')..decided = true, language);
      expect(find.byKey(const Key('thing-decided')), findsOneWidget);
      // Another admin is quicker while the reason is written.
      final server = await _open(tester, _Server('CHAT_MESSAGE'), language);
      await press(tester, find.byKey(const Key('thing-remove')));
      server.quicker = true;
      await _send(tester);
      expect(find.byKey(const Key('thing-decided')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final kind in ['CHAT_MESSAGE', 'EVENT_PHOTO', 'EVENT']) {
      testWidgets('FIX-106 keep on $kind removed meanwhile ($language)',
          (tester) async {
        // The event is not open to this admin, so the page cannot tell itself.
        final server = await _open(tester,
            _Server(kind)..mayOpen = kind != 'EVENT', language);
        await press(tester, find.byKey(const Key('thing-keep')));
        server.goneMeanwhile = true;
        await _send(tester);
        await reveal(tester, find.byKey(const Key('thing-refused')), up: true);
        expect(
            find.textContaining(words('राख्ने निर्णय भएन', 'was not kept')),
            findsOneWidget);
        await reveal(tester, find.byKey(const Key('thing-close')));
        expect(find.byKey(const Key('thing-keep')), findsNothing);
        await press(tester, find.byKey(const Key('thing-close')));
        await _send(tester);
        expect(server.asked, ['keep=1', '']);
        expect(server.writes.last,
            contains(kind == 'CHAT_MESSAGE' ? '"DISMISSED"' : '"ACTIONED"'));
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('REPORTS-100 an older server is still understood ($language)',
        (tester) async {
      await _open(tester, _Server('EVENT')..older = true, language);
      await reveal(tester, find.text('Made-up reason 0'));
      expect(find.text('Unrelated made-up reason'), findsNothing);
      await _open(tester, _Server('CHAT_MESSAGE')..older = true, language);
      expect(find.text('Made-up unkind words'), findsOneWidget);
      expect(find.textContaining(words('पठाउने', 'Sent by')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
