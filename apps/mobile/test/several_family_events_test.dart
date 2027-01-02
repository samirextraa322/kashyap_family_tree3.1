import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/events/several_remembrance_screen.dart';
import 'package:kashyap_mobile/widgets/event_photos_section.dart';
import 'package:kashyap_mobile/screens/event_photo_viewer.dart';
import 'package:kashyap_mobile/screens/family_code_join/family_code_tree_view.dart';
import 'package:kashyap_mobile/screens/events/calendar_event_history_screen.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/family_events_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/several_events.dart';
import 'package:kashyap_mobile/services/unsent_words.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/family_places_view.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/stale_notice.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'calendar_composition_test.dart' show chooseDate;
import 'native_session_test.dart' show jsonResponse;
import 'several_family_foundation_test.dart' as f;
import 'support/pictures.dart';

final _fixedNow = DateTime.utc(2027, 1, 2, 3, 0);

Map<String, Object?> _directory({int count = 2}) => {
      'families': [
        if (count > 0)
          {
            'familyId': f.a,
            'personId': 'mira-a',
            'nameEnglish': 'Karki family',
            'nameNepali': 'कार्की परिवार',
            'ownName': 'Mira Karki',
            'ownNameNepali': 'मीरा कार्की',
            'placeRole': 'MEMBER',
            'visiblePeopleCount': 34,
            'isActive': true,
          },
        if (count > 1)
          {
            'familyId': f.b,
            'personId': 'mira-b',
            'nameEnglish': 'Adhikari family',
            'nameNepali': 'अधिकारी परिवार',
            'ownName': 'Mira Adhikari',
            'ownNameNepali': 'मीरा अधिकारी',
            'placeRole': 'MEMBER',
            'visiblePeopleCount': 18,
            'isActive': false,
          },
      ],
    };

Map<String, Object?> _meEventsAnswer({
  List<Map<String, Object?>>? items,
  String? nextCursor,
  bool eventsUnavailable = false,
  bool directoryUnavailable = false,
}) =>
    {
      'families': directoryUnavailable
          ? const []
          : [
              {
                'id': f.a,
                'nameEnglish': 'Karki family',
                'nameNepali': 'कार्की परिवार',
                'letter': 'K',
                'pictureUrl': null,
                'personId': 'mira-a',
                'ownName': 'Mira Karki',
                'rights': {
                  'membershipRole': 'MEMBER',
                  'roles': ['VERIFIED_MEMBER'],
                  'branchIds': [],
                },
              },
              {
                'id': f.b,
                'nameEnglish': 'Adhikari family',
                'nameNepali': 'अधिकारी परिवार',
                'letter': 'A',
                'pictureUrl': null,
                'personId': 'mira-b',
                'ownName': 'Mira Adhikari',
                'rights': {
                  'membershipRole': 'MEMBER',
                  'roles': ['VERIFIED_MEMBER'],
                  'branchIds': [],
                },
              },
            ],
      'events': {
        'status': eventsUnavailable ? 'unavailable' : 'available',
        'items': eventsUnavailable ? const [] : (items ?? _sampleItems()),
        'nextCursor': eventsUnavailable ? null : nextCursor,
      },
      'unavailable': [
        if (directoryUnavailable) 'families',
        if (eventsUnavailable) 'events',
      ],
    };

List<Map<String, Object?>> _sampleItems() => [
      {
        'id': 'ev-b-1',
        'familyId': f.b,
        'familyName': 'Adhikari family',
        'kind': 'EVENT',
        'date': '2027-01-02T12:15:00.000Z',
        'title': "Anil's birthday dinner",
        'location': 'Patan house',
        'lifecycleState': 'ACTIVE',
      },
      {
        'id': 'ev-a-1',
        'familyId': f.a,
        'familyName': 'Karki family',
        'kind': 'EVENT',
        'date': '2027-01-15T05:15:00.000Z',
        'title': 'Maghe Sankranti lunch',
        'location': 'Pokhara',
        'lifecycleState': 'ACTIVE',
      },
      {
        'id': 'ev-a-2',
        'familyId': f.a,
        'familyName': 'Karki family',
        'kind': 'EVENT',
        'date': '2027-02-04T03:45:00.000Z',
        'title': "Devendra's birthday blessing",
        'location': 'Lamjung',
        'lifecycleState': 'ACTIVE',
      },
      {
        'id': 'ev-b-2',
        'familyId': f.b,
        'familyName': 'Adhikari family',
        'kind': 'EVENT',
        'date': '2027-02-19T09:15:00.000Z',
        'title': 'Family photo afternoon',
        'location': 'Patan',
        'lifecycleState': 'ACTIVE',
      },
    ];

Future<void> _enableTwo(GenealogyApiService api) async {
  await api.familyPlaces.capability(true);
  await api.familyPlaces.acceptDirectory(_directory());
}

class _HeldWords extends MemoryUnsentWordsStore {
  Completer<void>? hold;
  @override
  Future<void> write(String value) async {
    await hold?.future;
    await super.write(value);
  }
}

void main() {
  setUpAll(loadFonts);

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  test('late aggregate response cannot cache old account data after sign-in changes',
      () async {
    final response = Completer<http.Response>();
    final asked = Completer<void>();
    final api = f.makeApi((request) {
      asked.complete();
      return response.future;
    });
    await _enableTwo(api);
    final loading = loadSeveralEvents(api,
        fromMonth: '2027-01', toMonth: '2027-02');
    await asked.future;
    api.setAuthToken('header.${base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'fictional-replacement-account',
    })))}.signature');
    response.complete(jsonResponse(_meEventsAnswer(items: _sampleItems())));
    final result = await loading;
    expect(result.page, isNull);
    expect(await loadSavedSeveralEvents(api,
        fromMonth: '2027-01', toMonth: '2027-02'), isNull);
  });

  for (final calendar in [false, true]) {
    testWidgets('remembrance day opens supplied details, not a person: calendar=$calendar',
        (tester) async {
      final calls = <http.Request>[];
      final api = f.makeApi((request) async {
        calls.add(request);
        if (request.url.path.endsWith('/me/events')) {
          return jsonResponse(_meEventsAnswer(items: [{
            'id': 'fictional-day-id', 'familyId': f.b,
            'familyName': 'Adhikari family', 'kind': 'REMEMBRANCE',
            'date': '2027-01-02', 'title': 'Fictional remembered relative',
            'location': 'Fictional meeting place',
          }]));
        }
        return jsonResponse({});
      });
      await _enableTwo(api);
      await pumpSmall(tester,
          calendar ? NepaliCalendarScreen(api: api, now: () => _fixedNow)
              : FamilyEventsScreen(api: api, now: () => _fixedNow),
          language: 'en', dark: false, width: 390, height: 844, scale: 1);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Fictional remembered relative'));
      await tester.tap(find.text('Fictional remembered relative'));
      await tester.pumpAndSettle();
      expect(find.byType(SeveralRemembranceScreen), findsOneWidget);
      expect(find.text('Fictional meeting place'), findsOneWidget);
      expect(calls.where((r) => r.url.path.contains('/genealogy/people/')), isEmpty);
      expect(api.familyPlaces.chosenFamilyId, f.a);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('other-family event album and full image retain source family',
      (tester) async {
    final calls = <http.Request>[];
    final api = f.makeApi((request) async {
      calls.add(request);
      if (request.url.path.endsWith('/photos')) {
        return jsonResponse({'items': [{
          'id': 'fictional-photo', 'status': 'READY',
          'canRemove': true, 'uploaderNameEnglish': 'Fictional member',
        }], 'nextBefore': null});
      }
      if (request.url.path.contains('/photos/')) {
        return http.Response.bytes(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII='),
          200, headers: {'content-type': 'image/png'});
      }
      if (request.url.path.endsWith('/calendar/events/ev-b')) {
        return jsonResponse({'id': 'ev-b', 'title': 'Fictional tea',
          'lifecycleState': 'ACTIVE', 'audienceScope': 'PRIVATE'});
      }
      return jsonResponse({});
    });
    await _enableTwo(api);
    await pumpSmall(tester, CalendarEventDetailScreen(
        api: api, eventId: 'ev-b', familyId: f.b),
        language: 'en', dark: false, width: 390, height: 844, scale: 1);
    await tester.pumpAndSettle();
    final album = tester.widget<EventPhotosSection>(find.byType(EventPhotosSection));
    expect(album.family?.familyId, f.b);
    await tester.ensureVisible(find.byKey(const ValueKey('event-photo-tile-fictional-photo')));
    await tester.tap(find.byKey(const ValueKey('event-photo-tile-fictional-photo')));
    await tester.pumpAndSettle();
    expect(find.byType(EventPhotoViewer), findsOneWidget);
    final photoCalls = calls.where((r) => r.url.path.contains('/photos')).toList();
    expect(photoCalls.length, greaterThanOrEqualTo(3));
    expect(photoCalls.every((r) => r.headers['x-family-id'] == f.b), isTrue);
    expect(api.familyPlaces.chosenFamilyId, f.a);
    expect(tester.takeException(), isNull);
  });

  testWidgets('other-family roster downloads people thumbnails in source family',
      (tester) async {
    final calls = <http.Request>[];
    final api = f.makeApi((request) async {
      calls.add(request);
      if (request.url.path.endsWith('/roster')) {
        return jsonResponse({'eventId': 'ev-b', 'people': [{
          'personId': 'fictional-guest', 'displayName': 'Fictional guest',
          'photoVersion': '1', 'response': 'GOING', 'hasApp': false,
        }]});
      }
      return http.Response('', 404);
    });
    await _enableTwo(api);
    await pumpSmall(tester, EventRosterScreen(api: api,
        event: const {'id': 'ev-b'}, family: api.captureFamilyFor(f.b)),
        language: 'en', dark: false, width: 390, height: 844, scale: 1);
    await tester.pumpAndSettle();
    final photo = calls.singleWhere((r) => r.url.path.contains('fictional-guest'));
    expect(photo.headers['x-family-id'], f.b);
    expect(api.familyPlaces.chosenFamilyId, f.a);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets('family tones match the switch sheet by id, dark=$dark',
        (tester) async {
      final api = f.makeApi((_) async => f.answer([]));
      await _enableTwo(api);
      late BuildContext viewContext;
      await pumpSmall(tester, Builder(builder: (context) {
        viewContext = context;
        return FamilyFilterChips(api: api, selectedFamilyId: f.b,
            onSelect: (_) {});
      }), language: 'en', dark: dark);
      final expected = faceToneFor(f.b, dark: dark);
      expect(familyTone(viewContext, api, f.b),
          (wash: expected.bg, ink: expected.ink));
      expect(tester.widget<Material>(find.byKey(
          const ValueKey('events-filter-${f.b}'))).color, expected.bg);
      final directory = _directory();
      directory['families'] = (directory['families'] as List).reversed.toList();
      await api.familyPlaces.acceptDirectory(directory);
      expect(familyTone(viewContext, api, f.b),
          (wash: expected.bg, ink: expected.ink));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('new post send button follows target family soft colour',
      (tester) async {
    final api = f.makeApi((request) async => jsonResponse(
        request.url.path == '/capabilities' ? {'severalFamilies': true} : {}));
    await _enableTwo(api);
    await pumpSmall(tester, CommunityPostEditor(api: api),
        language: 'en', dark: false, width: 390, height: 844, scale: 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('family-target-${f.b}')));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('new-post-send')));
    final tone = faceToneFor(f.b, dark: false);
    expect(button.style!.backgroundColor!.resolve({}), tone.bg);
    expect(button.style!.foregroundColor!.resolve({}), tone.ink);
  });

  testWidgets('slow draft storage cannot erase words typed after target switch',
      (tester) async {
    final words = _HeldWords();
    final api = f.makeApi((request) async => f.answer(
        request.url.path == '/capabilities' ? {'severalFamilies': true} : {}), words: words);
    await _enableTwo(api);
    await pumpSmall(tester, CommunityPostEditor(api: api),
        language: 'en', dark: false, width: 390, height: 844, scale: 1);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('new-post-content')),
        'Words for Karki');
    words.hold = Completer<void>();
    final hold = words.hold!;
    addTearDown(() { if (!hold.isCompleted) hold.complete(); });
    await tester.tap(find.byKey(const ValueKey('family-target-${f.b}')));
    await tester.pump();
    expect(find.text('Post to Adhikari family'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('new-post-content')),
        'Words for Adhikari');
    hold.complete();
    await tester.pumpAndSettle();
    expect(find.text('Words for Adhikari'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('family-target-${f.a}')));
    await tester.pumpAndSettle();
    expect(find.text('Words for Karki'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final route in ['history', 'roster']) {
    testWidgets('other-family $route requests retain the source family',
        (tester) async {
      final calls = <http.Request>[];
      final api = f.makeApi((request) async {
        calls.add(request);
        if (request.url.path.endsWith('/calendar/events/ev-b')) {
          return jsonResponse({
            'id': 'ev-b', 'title': 'Family tea', 'version': 1,
            'startsAt': '2027-01-04T05:00:00.000Z',
            'createdByUserId': 'fictional-account',
            'canManage': true, 'canViewRoster': true,
            'lifecycleState': 'ACTIVE', 'audienceScope': 'FAMILY',
          });
        }
        if (request.url.path.endsWith('/roster')) {
          return jsonResponse({'eventId': 'ev-b', 'people': []});
        }
        return jsonResponse([]);
      });
      await _enableTwo(api);
      final family = api.captureFamilyFor(f.b);
      await pumpSmall(tester,
          route == 'history'
              ? CalendarEventHistoryScreen(api: api, eventId: 'ev-b', family: family)
              : EventRosterScreen(api: api, event: const {'id': 'ev-b'}, family: family),
          language: 'en', dark: false, width: 390, height: 844, scale: 1);
      await tester.pumpAndSettle();
      final request = calls.singleWhere((r) => r.url.path.endsWith('/$route'));
      expect(request.headers['x-family-id'], f.b);
      expect(api.familyPlaces.chosenFamilyId, f.a);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'two families use /me/events, filter, page, change months, and open event in its own family without changing selection',
      (tester) async {
    final calls = <http.Request>[];
    final api = f.makeApi((request) async {
      calls.add(request);
      final path = request.url.path;
      if (path.endsWith('/me/events')) {
        final filter = request.headers['x-family-id'];
        final cursor = request.url.queryParameters['cursor'];
        final fromMonth = request.url.queryParameters['fromMonth'];
        if (fromMonth == '2027-02') {
          return jsonResponse(_meEventsAnswer(items: [
            {
              'id': 'ev-b-march',
              'familyId': f.b,
              'familyName': 'Adhikari family',
              'kind': 'EVENT',
              'date': '2027-03-05T06:00:00.000Z',
              'title': 'March tea',
              'lifecycleState': 'ACTIVE',
            }
          ]));
        }
        if (filter == f.b) {
          return jsonResponse(_meEventsAnswer(
            items: [
              _sampleItems().first,
            ],
          ));
        }
        if (cursor == 'page-2') {
          return jsonResponse(_meEventsAnswer(
            items: [
              _sampleItems().last,
            ],
          ));
        }
        return jsonResponse(_meEventsAnswer(
          items: _sampleItems().take(2).toList(),
          nextCursor: 'page-2',
        ));
      }
      if (path.endsWith('/calendar/events/ev-b-1')) {
        return f.answer({
          'id': 'ev-b-1',
          'title': "Anil's birthday dinner",
          'eventType': 'GENERAL_EVENT',
          'audienceScope': 'COMMUNITY',
          'version': 1,
          'lifecycleState': 'ACTIVE',
          'startsAt': '2027-01-02T12:15:00.000Z',
          'location': 'Patan house',
          'rsvpCounts': {'going': 1, 'maybe': 0, 'declined': 0},
        });
      }
      if (path.endsWith('/calendar/events/ev-b-1/photos')) {
        return f.answer({'items': []});
      }
      return f.answer({'items': []});
    });
    await _enableTwo(api);
    expect(api.familyPlaces.chosenFamilyId, f.a);

    await pumpSmall(
      tester,
      FamilyEventsScreen(api: api, now: () => _fixedNow),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();

    // First load: /me/events with months and NO x-family-id header.
    final initial =
        calls.where((r) => r.url.path.endsWith('/me/events')).single;
    expect(initial.url.queryParameters['fromMonth'], '2027-01');
    expect(initial.url.queryParameters['toMonth'], '2027-02');
    expect(initial.headers['x-family-id'], isNull);
    expect(find.byType(FamilyTag), findsNWidgets(2));
    expect(find.text("Anil's birthday dinner"), findsOneWidget);
    expect(find.text('Maghe Sankranti lunch'), findsOneWidget);
    expect(find.text('All (2)'), findsOneWidget);

    // Paging: Show more sends cursor and appends item.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('events-load-more')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('events-load-more')));
    await tester.pumpAndSettle();
    expect(
      calls.any((r) =>
          r.url.path.endsWith('/me/events') &&
          r.url.queryParameters['cursor'] == 'page-2' &&
          r.headers['x-family-id'] == null),
      isTrue,
    );
    expect(find.text('Family photo afternoon'), findsOneWidget);

    // Filter to Adhikari family (f.b): sends x-family-id: f.b.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('events-filter-${f.b}')),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const ValueKey('events-filter-${f.b}')));
    await tester.pumpAndSettle();
    expect(
      calls.any((r) =>
          r.url.path.endsWith('/me/events') &&
          r.headers['x-family-id'] == f.b &&
          r.url.queryParameters['cursor'] == null),
      isTrue,
    );
    expect(find.text("Anil's birthday dinner"), findsOneWidget);
    expect(find.text('Maghe Sankranti lunch'), findsNothing);

    // Open Adhikari's event: uses x-family-id: f.b, does NOT change chosenFamilyId (f.a).
    await tester.tap(find.text("Anil's birthday dinner"));
    await tester.pumpAndSettle();
    expect(find.byType(CalendarEventDetailScreen), findsOneWidget);
    expect(
      calls.any((r) =>
          r.url.path.endsWith('/calendar/events/ev-b-1') &&
          r.headers['x-family-id'] == f.b),
      isTrue,
    );
    expect(api.familyPlaces.chosenFamilyId, f.a);

    // Go back and shift month forward.
    Navigator.of(tester.element(find.byType(CalendarEventDetailScreen))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('events-month-next')));
    await tester.pumpAndSettle();
    expect(
      calls.any((r) =>
          r.url.path.endsWith('/me/events') &&
          r.url.queryParameters['fromMonth'] == '2027-02' &&
          r.url.queryParameters['toMonth'] == '2027-03'),
      isTrue,
    );
    expect(find.text('March tea'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failing events part and failing directory part use plain words',
      (tester) async {
    var mode = 'events';
    final api = f.makeApi((request) async {
      if (request.url.path.endsWith('/me/events')) {
        return jsonResponse(_meEventsAnswer(
          eventsUnavailable: mode == 'events',
          directoryUnavailable: mode == 'directory',
        ));
      }
      return f.answer({'items': []});
    });
    await _enableTwo(api);

    await pumpSmall(
      tester,
      FamilyEventsScreen(api: api, now: () => _fixedNow),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    expect(find.text('Events could not be loaded right now.'), findsOneWidget);
    expect(find.text('No family events in these months.'), findsNothing);

    mode = 'directory';
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(
        find.text('Your family list is temporarily unavailable.'), findsOneWidget);

    mode = 'ok';
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text("Anil's birthday dinner"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('calendar marks and agenda come from /me/events only',
      (tester) async {
    final calls = <http.Request>[];
    final api = f.makeApi((request) async {
      calls.add(request);
      if (request.url.path.endsWith('/me/events')) {
        return jsonResponse(_meEventsAnswer(items: [
          {
            'id': 'ev-b-1',
            'familyId': f.b,
            'familyName': 'Adhikari family',
            'kind': 'EVENT',
            'date': '2027-01-02T12:15:00.000Z',
            'title': "Anil's birthday dinner",
            'lifecycleState': 'ACTIVE',
          },
          {
            'id': 'rem-a-1',
            'familyId': f.a,
            'familyName': 'Karki family',
            'kind': 'REMEMBRANCE',
            'date': '2027-01-02',
            'title': 'Devendra Karki',
          },
        ]));
      }
      return f.answer({});
    });
    await _enableTwo(api);

    await pumpSmall(
      tester,
      NepaliCalendarScreen(api: api, now: () => _fixedNow),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();

    expect(
      calls.where((r) => r.url.path.contains('/calendar/period')),
      isEmpty,
    );
    expect(
      calls.where((r) => r.url.path.contains('/birthdays/upcoming')),
      isEmpty,
    );
    expect(calls.where((r) => r.url.path.endsWith('/me/events')), hasLength(1));
    expect(find.text("Anil's birthday dinner"), findsOneWidget);
    expect(find.text('Devendra Karki'), findsOneWidget);
    expect(find.text('Remembrance day'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'one family, capability off, and older server 404 keep exact legacy requests',
      (tester) async {
    for (final caseName in ['off', 'one', '404']) {
      final calls = <http.Request>[];
      final api = f.makeApi((request) async {
        calls.add(request);
        if (request.url.path.endsWith('/me/events')) {
          return http.Response(jsonEncode({'message': 'Not Found'}), 404);
        }
        if (request.url.path.endsWith('/life/birthdays/upcoming')) {
          return f.answer({'enabled': false, 'items': []});
        }
        if (request.url.path.endsWith('/calendar/events')) {
          return f.answer([
            {
              'id': 'legacy-1',
              'title': 'Legacy gathering',
              'eventType': 'GENERAL_EVENT',
              'audienceScope': 'COMMUNITY',
              'lifecycleState': 'ACTIVE',
              'startsAt': '2027-01-10T06:00:00.000Z',
            }
          ]);
        }
        return f.answer({});
      });
      if (caseName == 'off') {
        await api.familyPlaces.capability(false);
        await api.familyPlaces.acceptDirectory(_directory(count: 2));
      } else if (caseName == 'one') {
        await api.familyPlaces.capability(true);
        await api.familyPlaces.acceptDirectory(_directory(count: 1));
      } else {
        await _enableTwo(api);
      }

      await tester.pumpWidget(const SizedBox.shrink());
      await pumpSmall(
        tester,
        FamilyEventsScreen(api: api, now: () => _fixedNow),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      if (caseName != '404') {
        expect(calls.where((r) => r.url.path.endsWith('/me/events')), isEmpty,
            reason: caseName);
        expect(find.byType(FamilyFilterChips), findsNothing, reason: caseName);
        expect(find.byType(FamilyTag), findsNothing, reason: caseName);
      }
      expect(
        calls.any((r) =>
            r.url.path.endsWith('/calendar/events') &&
            r.headers['x-family-id'] == (caseName == '404' ? f.a : null)),
        isTrue,
        reason: caseName,
      );
      expect(
        calls.any((r) => r.url.path.endsWith('/life/birthdays/upcoming')),
        isTrue,
        reason: caseName,
      );
      expect(find.text('Legacy gathering'), findsOneWidget, reason: caseName);
    }
  });

  testWidgets('offline copy shows saved /me/events with StaleNotice',
      (tester) async {
    final seen = MemoryLastSeenStore();
    var online = true;
    final api = f.makeApi(
      (request) async {
        if (request.url.path.endsWith('/me/events')) {
          if (!online) return http.Response('offline', 503);
          return jsonResponse(_meEventsAnswer());
        }
        return f.answer({});
      },
      seen: seen,
    );
    await _enableTwo(api);

    await pumpSmall(
      tester,
      FamilyEventsScreen(api: api, now: () => _fixedNow),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    expect(find.text("Anil's birthday dinner"), findsOneWidget);

    online = false;
    final second = f.makeApi(
      (request) async => http.Response('offline', 503),
      seen: seen,
    );
    await _enableTwo(second);
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSmall(
      tester,
      FamilyEventsScreen(api: second, now: () => _fixedNow),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();
    expect(find.byType(StaleNotice), findsOneWidget);
    expect(find.text("Anil's birthday dinner"), findsOneWidget);
  });

  testWidgets(
      'new post keeps separate drafts per family, remembers last used, and sends to chosen family even after switching elsewhere',
      (tester) async {
    final words = MemoryUnsentWordsStore();
    final calls = <http.Request>[];
    final api = f.makeApi(
      (request) async {
        calls.add(request);
        if (request.url.path.endsWith('/capabilities')) {
          return f.answer({'severalFamilies': true});
        }
        if (request.url.path.endsWith('/community/audience')) {
          return f.answer({'canChooseRelatives': true});
        }
        if (request.url.path.endsWith('/community/posts') &&
            request.method == 'POST') {
          return f.answer({'id': 'post-1', 'version': 1, 'status': 'PUBLISHED'});
        }
        if (request.url.path.endsWith('/community/posts')) {
          return f.answer([]);
        }
        if (request.url.path.endsWith('/community/me')) {
          return f.answer({'state': 'ACTIVE', 'canPost': true});
        }
        return f.answer({});
      },
      words: words,
    );
    await _enableTwo(api);

    // Remember family B as the last used one before opening the composer.
    await rememberLastPostFamily(api, f.b);
    Map<String, dynamic>? popped;

    await pumpSmall(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              popped = await Navigator.push<Map<String, dynamic>>(
                context,
                MaterialPageRoute(
                  builder: (_) => CommunityPostEditor(api: api),
                ),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // Suggested family is B.
    expect(find.text('Post to Adhikari family'), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('new-post-content')), 'Draft for Adhikari');
    await tester.pump(const Duration(milliseconds: 500));

    // Switch target to Karki (A): draft for B stays in B, box clears for A.
    await tester.tap(find.byKey(const ValueKey('family-target-${f.a}')));
    await tester.pumpAndSettle();
    expect(find.text('Post to Karki family'), findsOneWidget);
    final boxAfterSwitch = tester
        .widget<TextFormField>(find.byKey(const ValueKey('new-post-content')));
    expect(boxAfterSwitch.controller?.text, isEmpty);

    // Switch back to Adhikari (B): draft for B comes back!
    await tester.tap(find.byKey(const ValueKey('family-target-${f.b}')));
    await tester.pumpAndSettle();
    expect(find.text('Post to Adhikari family'), findsOneWidget);
    expect(find.text('Draft for Adhikari'), findsOneWidget);

    // Submit -> popped result carries familyId f.b.
    await tester.tap(find.byKey(const ValueKey('new-post-send')));
    await tester.pumpAndSettle();
    expect(popped?['familyId'], f.b);
    expect(await loadLastPostFamily(api), f.b);

    // Now switch selected family to A before CommunityScreen sends the draft!
    await api.familyPlaces.choose(f.a);
    expect(api.familyPlaces.chosenFamilyId, f.a);

    await tester.pumpWidget(const SizedBox.shrink());
    await pumpSmall(
      tester,
      CommunityScreen(
        apiService: api,
        draft: popped,
        draftFamily: api.captureFamilyFor(f.a),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.pumpAndSettle();

    final postCall = calls
        .where((r) =>
            r.url.path.endsWith('/community/posts') && r.method == 'POST')
        .single;
    expect(postCall.headers['x-family-id'], f.b);
    final sentBody = jsonDecode(postCall.body) as Map<String, dynamic>;
    expect(sentBody.containsKey('familyId'), isFalse);
    expect(sentBody['content'], 'Draft for Adhikari');
  });

  testWidgets('new event suggests last used family and saves inside it',
      (tester) async {
    final calls = <http.Request>[];
    final api = f.makeApi((request) async {
      calls.add(request);
      if (request.url.path.endsWith('/calendar/events') &&
          request.method == 'POST') {
        return f.answer({'id': 'new-ev-b'});
      }
      // The form asks what the server can do (DAYS-116); a server with
      // several families on says so in the same answer.
      if (request.url.path.endsWith('/capabilities')) {
        return f.answer({'severalFamilies': true});
      }
      return f.answer([]);
    });
    await _enableTwo(api);
    await rememberLastPostFamily(api, f.b);

    String? createdId;
    String? createdFamily;
    await pumpSmall(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              createdId = await addCalendarEvent(
                context,
                api,
                onCreatedFamily: (fid) => createdFamily = fid,
              );
            },
            child: const Text('Add'),
          ),
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 844,
      scale: 1,
    );
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('family-target-picker')), findsOneWidget);
    final bTile = tester
        .widget<Semantics>(find.ancestor(
          of: find.byKey(const ValueKey('family-target-${f.b}')),
          matching: find.byType(Semantics),
        ).first);
    expect(bTile.properties.selected, isTrue);

    await tester.tap(find.byKey(const ValueKey('calendar-quick-puja')));
    await tester.pumpAndSettle();
    // Switch chosen family elsewhere while typing!
    await api.familyPlaces.choose(f.a);
    expect(api.familyPlaces.chosenFamilyId, f.a);

    await chooseDate(tester);
    final audienceOption =
        find.byKey(const ValueKey('calendar-private-event'));
    await tester.ensureVisible(audienceOption);
    await tester.tap(audienceOption);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    final createCall = calls
        .where((r) =>
            r.url.path.endsWith('/calendar/events') && r.method == 'POST')
        .single;
    expect(createCall.headers['x-family-id'], f.b);
    expect(createdId, 'new-ev-b');
    expect(createdFamily, f.b);
    expect(await loadLastPostFamily(api), f.b);
    expect(tester.takeException(), isNull);
  });

  for (final look in [
    (name: 'events-en', ne: false, dark: false, screen: 'events'),
    (name: 'events-ne', ne: true, dark: true, screen: 'events'),
    (name: 'newpost-en', ne: false, dark: false, screen: 'newpost'),
    (name: 'newpost-ne', ne: true, dark: true, screen: 'newpost'),
  ]) {
    testWidgets('render ${look.name} 390x844', (tester) async {
      debugDisableShadows = false;
      try {
        final api = f.makeApi((request) async {
          if (request.url.path.endsWith('/me/events')) {
            return jsonResponse(_meEventsAnswer());
          }
          if (request.url.path.endsWith('/community/audience')) {
            return jsonResponse({'canChooseRelatives': true});
          }
          return jsonResponse({'severalFamilies': true});
        });
        await _enableTwo(api);

        final widget = look.screen == 'events'
            ? Scaffold(
                body: FamilyEventsScreen(api: api, now: () => _fixedNow),
                bottomNavigationBar: HeritageNavigation(
                  selected: AppTab.events,
                  onSelect: (_) {},
                ),
              )
            : CommunityPostEditor(api: api);

        await pumpSmall(
          tester,
          Builder(
            builder: (context) => Theme(
              data: AppTheme.tabLook(Theme.of(context)),
              child: widget,
            ),
          ),
          language: look.ne ? 'ne' : 'en',
          dark: look.dark,
          width: 390,
          height: 844,
          scale: 1,
        );
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 1688);
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (pictureDir.isNotEmpty) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byType(RepaintBoundary).first);
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes =
                await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory(pictureDir).create(recursive: true);
            await File('$pictureDir/${look.name}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      } finally {
        debugDisableShadows = true;
      }
    });
  }

  for (final ne in [false, true]) {
    for (final dark in [false, true]) {
      testWidgets(
          'events & new post fit 320px at 200% text (${ne ? 'ne' : 'en'}, ${dark ? 'dark' : 'light'})',
          (tester) async {
        final api = f.makeApi((request) async {
          if (request.url.path.endsWith('/me/events')) {
            return jsonResponse(_meEventsAnswer());
          }
          if (request.url.path.endsWith('/community/audience')) {
            return jsonResponse({'canChooseRelatives': true});
          }
          return jsonResponse({'severalFamilies': true});
        });
        await _enableTwo(api);

        await pumpSmall(
          tester,
          FamilyEventsScreen(api: api, now: () => _fixedNow),
          language: ne ? 'ne' : 'en',
          dark: dark,
          width: 320,
          height: 640,
          scale: 2,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await pumpSmall(
          tester,
          CommunityPostEditor(api: api),
          language: ne ? 'ne' : 'en',
          dark: dark,
          width: 320,
          height: 640,
          scale: 2,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
