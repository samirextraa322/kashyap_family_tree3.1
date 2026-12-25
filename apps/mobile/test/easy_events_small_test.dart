import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/events/event_roster.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:kashyap_mobile/widgets/birthday_wishes.dart';

import 'native_session_test.dart' show jsonResponse;

GenealogyApiService _api([Map<String, dynamic>? mfa]) =>
    GenealogyApiService(client: MockClient((request) async {
      if (request.url.path == '/auth/mfa/status') return jsonResponse(mfa ?? {});
      return jsonResponse({'message': 'no'}, 403);
    }))
      ..setAuthToken('mock-access');

void main() {
  test('the two new lock screen lines are recognised', () {
    expect(pushKindOf('कार्यक्रमको जवाफ दिनुहोस् / Please reply to a family event'),
        PushKind.eventReminder);
    expect(pushKindOf('कार्यक्रमका नयाँ फोटो / New event photos'),
        PushKind.eventPhotos);
  });

  testWidgets('a new-photos notice opens the event at its album',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final api = GenealogyApiService(client: MockClient((request) async {
      if (request.url.path.endsWith('/photos')) {
        return jsonResponse({'items': [], 'nextBefore': null});
      }
      return jsonResponse({
        'id': 'e-1',
        'title': 'Gathering',
        'audienceScope': 'INVITED_ONLY',
        'startsAt': '2999-11-10T04:15:00Z',
        'lifecycleState': 'ACTIVE',
        'description': List.filled(60, 'Bring a shawl.').join('\n'),
      });
    }))
      ..setAuthToken('mock-access');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(
        home: CalendarEventDetailScreen(
            api: api, eventId: 'e-1', showPhotos: true)));
    await tester.pumpAndSettle();
    final album = find.byKey(const ValueKey('event-photos-e-1'));
    expect(tester.getTopLeft(album).dy, lessThan(640));
  });

  test('an answer from before the time changed is read from the list', () {
    final roster = EventRoster.fromJson({
      'people': [
        {'displayName': 'Asha', 'response': 'GOING', 'answeredForOldTime': true},
        {'displayName': 'Bina', 'response': 'GOING'},
      ]
    });
    expect([for (final p in roster.people) p.answeredForOldTime], [true, false]);
  });

  testWidgets('My family does not offer "Following"', (tester) async {
    final api = _api();
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: MyFamilyScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Family connections'), findsOneWidget);
    expect(find.text('Following'), findsNothing);
  });

  for (final (name, status, shown) in [
    ('an ordinary member', {'eligible': false, 'enrolled': false}, false),
    ('an admin', {'eligible': true, 'enrolled': false}, true),
    ('someone already using it', {'eligible': false, 'enrolled': true}, true),
  ]) {
    testWidgets('"Extra sign-in check" for $name', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 2400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final api = _api(status);
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(api: api)));
      await tester.pumpAndSettle();
      expect(find.text('Extra sign-in check'),
          shown ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('wishes are not offered to someone who cannot be messaged',
      (tester) async {
    final api = _api();
    addTearDown(api.dispose);
    final items = parseUpcomingBirthdays({
      'enabled': true,
      'items': [
        {'personId': 'p-1', 'date': '2027-01-02', 'displayName': 'Asha Made-up', 'canMessage': true},
        {'personId': 'p-2', 'date': '2027-01-02', 'displayName': 'Bina Made-up', 'canMessage': false},
      ]
    }, now: DateTime.utc(2027, 1, 2, 6)).items;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      for (final item in items)
        BirthdayAction(api: api, item: item, isCurrent: () => true),
    ]))));
    await tester.pumpAndSettle();
    expect(find.text('Send wishes'), findsOneWidget);
    expect(find.text('See Bina'), findsOneWidget);
  });
}
