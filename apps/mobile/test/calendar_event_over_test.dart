import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';

void main() {
  test('an event is over only after its Nepal day ends', () {
    const event = {'startsAt': '2026-12-23T05:00:00.000Z'};
    bool over(String now) =>
        calendarEventIsOver(event, now: DateTime.parse(now));
    expect(over('2026-12-23T18:14:00Z'), isFalse); // 23:59 in Nepal
    expect(over('2026-12-23T18:16:00Z'), isTrue); // 00:01 the next day
    // 9 Poush 2083 is 24 December 2026.
    bool bsOver(String day) => calendarEventIsOver({'solarDate': day},
        now: DateTime.parse('2026-12-24T06:00:00Z'));
    expect(bsOver('2083-08-15'), isTrue);
    expect(bsOver('2083-09-09'), isFalse);
    expect(calendarEventIsOver(const {'solarDate': null}), isFalse);
  });

  testWidgets('a finished event says so and asks for no reply', (tester) async {
    Widget card(String start) => MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: CalendarEventCard(
                    event: {
                  'id': 'e1',
                  'title': 'Fictional lunch',
                  'eventType': 'GENERAL_EVENT',
                  'audienceScope': 'INVITED_ONLY',
                  'lifecycleState': 'ACTIVE',
                  'startsAt': start,
                },
                    blocked: false,
                    showReplies: true,
                    onOpen: () {},
                    onRsvp: (_) {},
                    onAction: (_) {}))));
    await tester.pumpWidget(card('2020-01-01T05:00:00.000Z'));
    expect(find.text('This event is over'), findsOneWidget);
    expect(find.text('Going'), findsNothing);
    await tester.pumpWidget(card('2999-01-01T05:00:00.000Z'));
    expect(find.text('This event is over'), findsNothing);
    expect(find.text('Going'), findsOneWidget);
  });
}
