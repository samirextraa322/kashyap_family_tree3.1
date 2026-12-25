import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/event_guests_row.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;

void main() {
  testWidgets('Guests opens with today\'s guests; adds and removes are sent',
      (tester) async {
    final posted = <String, Map<String, dynamic>>{};
    final api = GenealogyApiService(client: MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/roster')) {
        return jsonResponse({
          'eventId': 'e-1',
          'people': [
            {'personId': 'p-old', 'displayName': 'Old Guest', 'response': 'GOING'},
            {'personId': 'p-stay', 'displayName': 'Stay Guest', 'response': 'INVITED'},
          ],
        });
      }
      if (path == '/genealogy/search') {
        return jsonResponse({
          'items': [
            {
              'id': 'p-new',
              'primaryNameNepali': 'New Guest',
              'primaryNameEnglish': 'New Guest',
              'gender': 'OTHER',
              'livingStatus': 'LIVING',
              'generation': 3,
            }
          ]
        });
      }
      posted[path] = jsonDecode(request.body) as Map<String, dynamic>;
      if (path.endsWith('/preview')) {
        return jsonResponse(
            {'previewId': 'pv-1', 'selection': posted[path]!['audienceSelection']},
            201);
      }
      return jsonResponse({'added': 1, 'removed': 1}, 201);
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: EventGuestsRow(api: api, eventId: 'e-1'))));
    await tester.tap(find.byKey(const ValueKey('calendar-edit-guests')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Old Guest'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Stay Guest'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.widgetWithText(InputChip, 'Old Guest'),
        matching: find.byTooltip('Remove')));
    await tester.enterText(find.byKey(const Key('person-finder')), 'New');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-finder-p-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('guests-save')));
    await tester.pumpAndSettle();
    expect(posted['/calendar/events/preview']!['audienceSelection'], {
      'type': 'PEOPLE',
      'personIds': ['p-new']
    });
    expect(posted['/calendar/events/e-1/guests'], {
      'audienceSelection': {
        'type': 'PEOPLE',
        'personIds': ['p-new']
      },
      'audiencePreviewId': 'pv-1',
      'removePersonIds': ['p-old'],
    });
    expect(find.text('Guests saved.'), findsOneWidget);
  });
}
