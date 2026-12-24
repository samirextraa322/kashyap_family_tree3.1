import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kashyap_mobile/localization/calendar_labels.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/session_store.dart';

import 'm4_live_api_device_test.dart'
    show
        api,
        childId,
        completeFirstProfile,
        phone,
        press,
        reviewerLogin,
        rootId,
        search,
        until;

/// Links the signed-in member to a fictional record through the real reviews.
Future<void> _joinTree(String member) async {
  final claim = await api('/claims', token: member, data: {
    'targetPersonId': rootId,
    'relationshipDescription': 'Fictional host of a family lunch',
    'statementOfTruth': true,
  });
  await api('/claims/${claim['id']}/tier1-review',
      token: await reviewerLogin('+9779800000002'),
      data: {'decision': 'VOUCHED', 'notes': 'Fictional first review'});
  await api('/claims/${claim['id']}/tier2-review',
      token: await reviewerLogin('+9779800000001'),
      data: {'decision': 'APPROVED', 'notes': 'Fictional final review'});
}

/// Fictional data only: invites one relative by name, saves the event and
/// opens the phone's real share sheet with the drawn card.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Invites a chosen relative and shares the saved event',
      (tester) async {
    await SecureSessionStore().clear();
    final service = GenealogyApiService();
    addTearDown(service.dispose);
    await tester.pumpWidget(KashyapApp(apiService: service));
    await until(tester, find.byKey(const Key('sign-in-phone')));
    await tester.enterText(find.byKey(const Key('sign-in-phone')), phone);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await until(tester, find.byKey(const Key('sign-in-code')));
    final otp =
        await api('/auth/test-otp?phoneNumber=${Uri.encodeComponent(phone)}');
    await tester.enterText(
        find.byKey(const Key('sign-in-code')), otp['otp'] as String);
    await press(tester, find.byKey(const Key('sign-in-submit')));
    await completeFirstProfile(tester, service, 'Fictional host');

    String? created;
    addCalendarEvent(
            tester.element(find.byType(PersonSearchScreen)), service)
        .then((id) => created = id);
    await until(tester, find.byKey(const ValueKey('calendar-title')));
    await tester.enterText(
        find.byKey(const ValueKey('calendar-title')), 'Fictional family lunch');
    await tester.enterText(
        find.byKey(const ValueKey('calendar-location')), 'Fictional house');
    await press(tester, find.byKey(const ValueKey('calendar-datetime')));
    final choose = find.byKey(const ValueKey('family-date-choose'));
    await until(tester, choose);
    await press(tester, choose);
    await until(tester, find.text('OK'));
    await press(tester, find.text('OK'));

    await press(
        tester, find.byKey(const ValueKey('calendar-audience-invited')));
    await until(tester, find.byKey(const Key('audience-PEOPLE')));
    await press(tester, find.byKey(const Key('audience-PEOPLE')));
    await until(tester, find.byKey(const Key('person-finder')));
    await tester.enterText(find.byKey(const Key('person-finder')), search);
    final relative = find.byKey(const Key('person-finder-$childId'));
    await until(tester, relative);
    await press(tester, relative);
    await press(tester, find.byKey(const Key('audience-check')));
    // Someone who is not in the tree yet is told what to do, never a code.
    await until(tester, find.textContaining('First add yourself'));
    await _joinTree(service.authToken!);
    await press(tester, find.byKey(const Key('audience-check')));
    await until(tester, find.byKey(const Key('audience-use')));
    // The seeded relative has no account, so only the card can reach them.
    expect(find.textContaining('WhatsApp'), findsOneWidget);
    await press(tester, find.byKey(const Key('audience-use')));
    await until(
        tester, find.widgetWithText(FilledButton, calendarLabels()['save']!));
    await press(
        tester, find.widgetWithText(FilledButton, calendarLabels()['save']!));

    await until(tester, find.text('Event saved. Tell your family.'));
    final share = find.byKey(const ValueKey('event-card-share-button'));
    final before = DateTime.now();
    await press(tester, share);
    // The card is drawn, saved and handed to Android; then our sheet closes.
    final deadline = before.add(const Duration(seconds: 20));
    while (share.evaluate().isNotEmpty && DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byKey(const ValueKey('event-card-status')), findsNothing,
        reason: 'The picture itself must be shared, not the text fallback');
    expect(share, findsNothing);
    expect(created, isNotNull);
    final event =
        await api('/calendar/events/$created', token: service.authToken) as Map;
    expect(event['audienceScope'], 'INVITED_ONLY');
    expect(event['location'], 'Fictional house');
    debugPrint('[INVITE SHARE] sheet open');
    // Long enough for a runner to photograph the share sheet.
    await Future<void>.delayed(const Duration(seconds: 6));
    await SystemChannels.platform.invokeMethod<void>('SystemNavigator.pop');
  }, timeout: const Timeout(Duration(minutes: 4)));
}
