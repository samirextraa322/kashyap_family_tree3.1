import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/memorial/shraddha_data.dart';
import 'package:kashyap_mobile/screens/memorial/shraddha_section.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/native_push_inbox_router.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: const {'content-type': 'application/json; charset=utf-8'});

/// A made-up server: what it holds is what the page shows.
class _Server {
  bool enabled = true;
  bool remember = false;
  bool canManage = true;
  bool waiting = true;
  Map<String, dynamic>? day;
  int? failWith;
  String errorCode = '';
  final calls = <String>[];
  int asked = 0;
  final bodies = <Map<String, dynamic>>[];

  GenealogyApiService api() {
    final api = GenealogyApiService(
      baseUrl: 'http://test',
      client: MockClient((request) async {
        final path = request.url.path;
        if (path == '/capabilities') {
          asked++;
          return _json({'shraddhaReminders': enabled});
        }
        if (!path.startsWith('/life/shraddha')) return _json({});
        calls.add('${request.method} $path');
        if (request.body.isNotEmpty) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bodies.add(body);
          if (failWith != null) {
            return _json({'errorCode': errorCode, 'message': 'x'}, failWith!);
          }
          if (body['remember'] != null) remember = body['remember'] as bool;
          if (body['response'] != null) day!['myReply'] = body['response'];
        }
        return _json({
          'available': true,
          'remember': remember,
          'canManage': canManage,
          'waiting': remember && day == null && waiting,
          'day': remember ? day : null,
        });
      }),
    );
    api.setAuthToken('header.eyJzdWIiOiJ2aWV3ZXIifQ.signature');
    addTearDown(api.dispose);
    return api;
  }
}

Map<String, dynamic> _day({String calendar = 'BS'}) => {
      'id': 'day-1',
      'version': 3,
      'calendar': calendar,
      'dateBs': calendar == 'BS' ? '2083-09-14' : null,
      'dateAd': '2026-12-29',
      'daysAway': 5,
      'time': '10:30',
      'place': 'Made-up house',
      'audience': 'CLOSE',
      'canReply': true,
      'replies': {'going': 2, 'maybe': 0, 'declined': 0},
    };

Future<void> _pump(WidgetTester tester, GenealogyApiService api,
    {String language = 'en',
    bool dark = false,
    double width = 390,
    double scale = 1}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: dark ? AppTheme.dark : AppTheme.theme,
    locale: Locale(language),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ShraddhaSection(
            api: api, personId: 'p-1', name: 'Made-up Person'),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows nothing while the server switch is off', (tester) async {
    final server = _Server()..enabled = false;
    await _pump(tester, server.api());
    expect(find.byKey(const Key('shraddha-section')), findsNothing);
    expect(server.calls, isEmpty);
  });

  testWidgets('is off until switched on, then says the date is not given',
      (tester) async {
    final server = _Server();
    await _pump(tester, server.api());
    expect(find.text('Remember every year'), findsOneWidget);
    expect(find.byKey(const Key('shraddha-waiting')), findsNothing);
    await tester.tap(find.byKey(const Key('shraddha-remember')));
    await tester.pumpAndSettle();
    expect(server.bodies.single, {'remember': true});
    expect(find.text('Date not given yet'), findsOneWidget);
    expect(find.byKey(const Key('shraddha-enter')), findsOneWidget);
  });

  testWidgets('a relative who cannot manage sees only what is for them',
      (tester) async {
    final server = _Server()..canManage = false;
    await _pump(tester, server.api());
    expect(find.byKey(const Key('shraddha-section')), findsNothing);
    server.remember = true;
    await tester.pumpWidget(const SizedBox.shrink());
    await _pump(tester, server.api());
    expect(find.text('Date not given yet'), findsOneWidget);
    expect(find.byKey(const Key('shraddha-remember')), findsNothing);
    expect(find.byKey(const Key('shraddha-enter')), findsNothing);
  });

  testWidgets('shows the day as typed, one language, and sends a reply',
      (tester) async {
    final server = _Server()
      ..remember = true
      ..day = _day();
    await _pump(tester, server.api());
    expect(find.text('In memory of Made-up Person'), findsOneWidget);
    // The Nepali day the relative used; no AD date beside it.
    expect(find.textContaining('2083'), findsOneWidget);
    expect(find.textContaining('2026'), findsNothing);
    expect(find.text('2 going'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('shraddha-reply-MAYBE')));
    await tester.pumpAndSettle();
    expect(server.bodies.single, {'response': 'MAYBE'});

    await _pump(tester, server.api(), language: 'ne');
    expect(find.text('Made-up Personको सम्झनामा'), findsOneWidget);
    expect(find.text('जानेछु'), findsOneWidget);
    expect(find.text('Going'), findsNothing);
  });

  testWidgets('an AD day stays in AD', (tester) async {
    final server = _Server()
      ..remember = true
      ..day = _day(calendar: 'AD');
    await _pump(tester, server.api());
    expect(find.textContaining('2026'), findsOneWidget);
    expect(find.textContaining('2083'), findsNothing);
  });

  testWidgets('a correction keeps the typed day and sends the version',
      (tester) async {
    final server = _Server()
      ..remember = true
      ..day = _day();
    await _pump(tester, server.api());
    await tester.tap(find.byKey(const Key('shraddha-correct')));
    await tester.pumpAndSettle();
    expect(
        find.text(
            'Enter the day your family chooses. If you use a calendar or guide, check with them first.'),
        findsOneWidget);
    await tester.enterText(
        find.byKey(const Key('shraddha-place')), 'Another made-up place');
    await tester.ensureVisible(find.byKey(const Key('shraddha-save')));
    await tester.tap(find.byKey(const Key('shraddha-save')));
    await tester.pumpAndSettle();
    expect(server.calls, contains('PUT /life/shraddha/days/day-1'));
    expect(server.bodies.single, {
      'calendar': 'BS',
      'date': '2083-09-14',
      'time': '10:30',
      'place': 'Another made-up place',
      'note': '',
      'audience': 'CLOSE',
      'version': 3,
    });
  });

  testWidgets('a new entry needs a day: nothing is suggested', (tester) async {
    final server = _Server()..remember = true;
    await _pump(tester, server.api());
    await tester.tap(find.byKey(const Key('shraddha-enter')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('shraddha-save')));
    await tester.tap(find.byKey(const Key('shraddha-save')));
    await tester.pumpAndSettle();
    expect(find.text('Choose the day first.'), findsOneWidget);
    expect(server.bodies, isEmpty);
  });

  testWidgets('says so when another relative was first', (tester) async {
    final server = _Server()
      ..remember = true
      ..day = _day()
      ..failWith = 409
      ..errorCode = 'SHRADDHA_CHANGED_MEANWHILE';
    await _pump(tester, server.api());
    await tester.tap(find.byKey(const Key('shraddha-correct')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('shraddha-save')));
    await tester.tap(find.byKey(const Key('shraddha-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('just changed this'), findsOneWidget);
  });

  testWidgets('fits 320 px with text twice the size, dark, in both languages',
      (tester) async {
    for (final language in ['en', 'ne']) {
      final server = _Server()
        ..remember = true
        ..day = _day();
      await _pump(tester, server.api(),
          language: language, dark: true, width: 320, scale: 2);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('shraddha-correct')));
      await tester.tap(find.byKey(const Key('shraddha-correct')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  test('while off, asking again costs one capabilities request and no more',
      () async {
    final server = _Server()..enabled = false;
    final api = server.api();
    for (var i = 0; i < 3; i++) {
      expect(await api.shraddhaUpcoming(), isEmpty);
    }
    expect(server.asked, 1);
    expect(server.calls, isEmpty);
  });

  test('the remembrance push line is recognised', () {
    expect(
        pushKindOf(
            'परिवारमा सम्झनाको दिन आउँदै छ / A family remembrance is coming up'),
        PushKind.remembrance);
  });

  testWidgets('remember switch uses theme active colours instead of muted track',
      (tester) async {
    final server = _Server()..remember = true;
    await _pump(tester, server.api());
    final tile =
        tester.widget<SwitchListTile>(find.byKey(const Key('shraddha-remember')));
    expect(tile.value, isTrue);
    expect(tile.activeThumbColor, isNull);
    expect(tile.activeTrackColor, isNull);
  });
}
