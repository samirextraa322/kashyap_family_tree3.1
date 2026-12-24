// The changed event pages at 320 px with 2x text, in both languages and looks.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

final _token =
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'guest'})))}.s';

Map<String, dynamic> _event([Map<String, dynamic> extra = const {}]) => {
      'id': 'event',
      'title': 'Fictional puja',
      'location': 'Fictional garden',
      'audienceScope': 'INVITED_ONLY',
      'lifecycleState': 'ACTIVE',
      'createdByUserId': 'host',
      'version': 2,
      'startsAt': '2027-01-02T16:15:00Z',
      'invitedBy': {
        'nameNepali': 'काल्पनिक आयोजक',
        'nameEnglish': 'Fictional Host'
      },
      ...extra,
    };

GenealogyApiService _api(Map<String, dynamic> event) {
  final api = ChatTestApi(
      FakeChatConnection(),
      MockClient((request) async => jsonResponse(
          request.url.path == '/calendar/events/event' ? event : [])))
    ..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  final changed = _event({
    'changes': {
      'startsAt': {
        'old': '2027-01-02T04:15:00Z',
        'new': '2027-01-02T16:15:00Z'
      },
    },
    'eventChat': {'id': 'c', 'title': 'Fictional puja', 'type': 'GROUP'},
  });
  final cancelled = _event({
    'lifecycleState': 'CANCELLED',
    'cancellationReason': 'The hall is closed'
  });

  for (final look in looks) {
    for (final (name, event) in [('changed', changed), ('cancelled', cancelled)]) {
      testWidgets('event $name ${look.name}', (tester) async {
        await pumpSmall(tester,
            CalendarEventDetailScreen(api: _api(event), eventId: 'event'),
            language: look.language, dark: look.dark, height: 1500);
        await tester.runAsync(() => precacheImage(
            const AssetImage('assets/heritage/window.jpg'),
            tester.element(find.byType(CalendarEventDetailScreen))));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await picture(tester, 'event-$name-${look.name}');
      });
    }

    testWidgets('choose people and cancel box ${look.name}', (tester) async {
      final ne = look.language == 'ne';
      await pumpSmall(
          tester,
          Builder(
              builder: (context) => Scaffold(
                      body: Column(children: [
                    TextButton(
                        onPressed: () =>
                            addCalendarEvent(context, _api(_event())),
                        child: const Text('add')),
                    TextButton(
                        onPressed: () => manageCalendarEvent(context,
                            _api(_event()), _event({'noticeCount': 2}),
                            cancel: true),
                        child: const Text('cancel')),
                  ]))),
          language: look.language,
          dark: look.dark,
          height: 900);
      await tester.tap(find.text('add'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const ValueKey('calendar-choose-people')));
      await tester.ensureVisible(
          find.text(ne ? 'सुरक्षित गर्नुहोस्' : 'Save'));
      await tester.tap(find.text(ne ? 'सुरक्षित गर्नुहोस्' : 'Save'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
          find.byKey(const ValueKey('calendar-choose-people')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'event-choose-${look.name}');
      await tester.tap(find.text(ne ? 'बन्द गर्नुहोस्' : 'Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('cancel'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'event-cancel-box-${look.name}');
    });
  }
}
