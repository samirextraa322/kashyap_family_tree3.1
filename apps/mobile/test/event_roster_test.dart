import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;

Map<String, dynamic> _row(String name, String response,
        {bool hasApp = true, String? by}) =>
    {
      'displayName': name,
      'response': response,
      'hasApp': hasApp,
      'proxyByName': by,
    };

final _people = [
  _row('Fictional Asha', 'GOING'),
  _row('Member', 'GOING'),
  _row('Fictional Bina', 'GOING', hasApp: false, by: 'Fictional Asha'),
  _row('Fictional Chet', 'MAYBE', by: 'Member'),
  _row('Fictional Devi', 'DECLINED'),
  _row('Fictional Esha', 'INVITED', hasApp: false),
];

class _Server {
  _Server({
    this.canManage = true,
    this.startsAt = '2999-11-10T04:15:00Z',
    List<Map<String, dynamic>>? people,
    this.recurring,
    this.rosterStatus = 200,
  }) : people = people ?? _people;

  final bool canManage;
  final String startsAt;
  final List<Map<String, dynamic>> people;
  final String? recurring;
  int rosterStatus;
  int rosterReads = 0;

  late final api = GenealogyApiService(client: MockClient((request) async {
    if (request.url.path.endsWith('/roster')) {
      rosterReads++;
      if (rosterStatus != 200) {
        return jsonResponse({'message': 'raw server words'}, rosterStatus);
      }
      return jsonResponse({'eventId': 'event', 'people': people});
    }
    if (request.url.path.endsWith('/photos')) return jsonResponse([]);
    return jsonResponse({
      'id': 'event',
      'title': 'Fictional gathering',
      'audienceScope': 'INVITED_ONLY',
      'canManage': canManage,
      'recurrenceRuleId': recurring,
      'startsAt': startsAt,
      'lifecycleState': 'ACTIVE',
      'rsvpCounts': {'going': 3, 'maybe': 1, 'declined': 1, 'awaiting': 1},
    });
  }))
    ..setAuthToken('mock');
}

Future<void> _open(WidgetTester tester, _Server server,
    {String code = 'en', Size size = const Size(400, 1600), double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(server.api.dispose);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(code),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: CalendarEventDetailScreen(api: server.api, eventId: 'event'),
  ));
  await tester.pumpAndSettle();
}

final _card = find.byKey(const ValueKey('detail-roster'));

Future<void> _openList(WidgetTester tester) async {
  await tester.scrollUntilVisible(_card, 150,
      scrollable: find.byType(Scrollable).first);
  await tester.ensureVisible(_card);
  await tester.pumpAndSettle();
  await tester.tap(_card);
  await tester.pumpAndSettle();
}

/// Records what the app writes to the clipboard.
List<String> _clipboard(WidgetTester tester) {
  final copied = <String>[];
  tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied.add((call.arguments as Map)['text'] as String);
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.platform, null));
  return copied;
}

void main() {
  testWidgets('a manager sees the card, then everyone grouped with honest hints',
      (tester) async {
    final copied = _clipboard(tester);
    await _open(tester, _Server());
    expect(find.text('Who’s coming'), findsOneWidget);
    expect(find.text('people are coming'), findsOneWidget);
    expect(find.text('1 maybe · 1 can’t come · 1 not replied'), findsOneWidget);
    await _openList(tester);

    expect(find.byType(EventRosterScreen), findsOneWidget);
    double top(String text) => tester.getTopLeft(find.text(text)).dy;
    expect(top('Going · 3'), lessThan(top('Maybe · 1')));
    expect(top('Maybe · 1'), lessThan(top('Not replied · 1')));
    expect(top('Not replied · 1'), lessThan(top('Can’t come · 1')));
    expect(find.text('Member'), findsOneWidget);
    expect(find.text('Answered by Fictional Asha'), findsOneWidget);
    expect(find.text('Answered by another member'), findsOneWidget);
    expect(find.text('Not on the app yet'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('roster-search')), findsNothing);
    expect(copied, isEmpty, reason: 'nothing is copied until asked');

    await tester.tap(find.byKey(const ValueKey('roster-copy')));
    await tester.pumpAndSettle();
    expect(copied.single, startsWith('*Fictional gathering*\n'));
    expect(
        copied.single,
        contains('*Going (3)*\n1. Fictional Asha\n2. Fictional Bina\n'
            '+ 1 more (name not shown)\n'));
    expect(copied.single, contains('*Can’t come (1)*\n1. Fictional Devi'));
    expect(copied.single, isNot(contains('Member')));

    await tester.tap(find.byKey(const ValueKey('roster-filter-maybe')));
    await tester.pumpAndSettle();
    expect(find.text('Fictional Chet'), findsOneWidget);
    expect(find.text('Fictional Asha'), findsNothing);
  });

  testWidgets('Nepali page and copied text use one language', (tester) async {
    final copied = _clipboard(tester);
    await _open(tester, _Server(), code: 'ne');
    expect(find.text('को-को आउँदै हुनुहुन्छ'), findsOneWidget);
    await _openList(tester);
    expect(find.text('आउने · ३'), findsOneWidget);
    expect(find.text('सदस्य'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('roster-copy')));
    await tester.pumpAndSettle();
    expect(copied.single, contains('*आउने (३)*\n१. Fictional Asha'));
    expect(copied.single, isNot(contains('Going')));
  });

  testWidgets('others and yearly events get no card and no roster request',
      (tester) async {
    for (final server in [
      _Server(canManage: false),
      _Server(recurring: 'rule'),
    ]) {
      await _open(tester, server);
      expect(_card, findsNothing);
      expect(server.rosterReads, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('a refused list hides the card; a failure offers a retry',
      (tester) async {
    await _open(tester, _Server(rosterStatus: 404));
    expect(_card, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());

    final server = _Server(rosterStatus: 500);
    await _open(tester, server);
    expect(find.text('Could not load the list. Tap to try again.'),
        findsOneWidget);
    expect(find.textContaining('raw server words'), findsNothing);
    server.rosterStatus = 200;
    await tester.tap(_card);
    await tester.pumpAndSettle();
    expect(find.text('people are coming'), findsOneWidget);

    // Pulling to refresh keeps the list when the connection fails.
    await _openList(tester);
    server.rosterStatus = 500;
    await tester.fling(find.text('Going · 3'), const Offset(0, 500), 1000);
    await tester.pumpAndSettle();
    expect(find.text('Fictional Asha'), findsOneWidget);
    expect(find.text('Could not refresh. Showing the earlier list.'),
        findsOneWidget);
  });

  testWidgets('a finished event uses past words and does not nag',
      (tester) async {
    await _open(tester, _Server(startsAt: '2020-01-10T04:15:00Z'));
    expect(find.text('Who said they would come'), findsOneWidget);
    await _openList(tester);
    expect(find.text('Said going · 3'), findsOneWidget);
    expect(find.text('Did not reply · 1'), findsOneWidget);
    expect(find.text('Not on the app yet'), findsNothing);
  });

  testWidgets('a long list can be searched, at large text on a small phone',
      (tester) async {
    await _open(
        tester,
        _Server(people: [
          for (var i = 0; i < 20; i++) _row('Fictional Person $i', 'GOING'),
          _row('Fictional Zed', 'MAYBE'),
        ]),
        size: const Size(320, 640),
        scale: 2);
    await _openList(tester);
    final search = find.byKey(const ValueKey('roster-search'));
    await tester.scrollUntilVisible(search, 150,
        scrollable: find.byType(Scrollable).last);
    await tester.enterText(search, 'zed');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Fictional Zed'), 150,
        scrollable: find.byType(Scrollable).last);
    expect(find.text('Fictional Person 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
