import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/events/answer_for_sheet.dart';
import 'package:kashyap_mobile/screens/events/event_roster_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;

String _token() =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'member'})))}.signature';

Map<String, dynamic> _futureEvent([Map<String, dynamic> extra = const {}]) => {
      'id': 'evt-1',
      'title': 'Puja at Ram’s home',
      'description': 'Fictional family puja',
      'location': 'Ram’s courtyard',
      'audienceScope': 'INVITED_ONLY',
      'lifecycleState': 'ACTIVE',
      'version': 1,
      'startsAt':
          DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String(),
      'myRsvp': 'GOING',
      'rsvpCounts': {'going': 1, 'maybe': 0, 'declined': 0, 'awaiting': 1},
      ...extra,
    };

Map<String, dynamic> _laxmi([Map<String, dynamic> extra = const {}]) => {
      'personId': 'p-laxmi',
      'displayName': 'Laxmi',
      'displayNameEnglish': 'Laxmi',
      'displayNameNepali': 'लक्ष्मी',
      'photoVersion': null,
      'response': 'INVITED',
      'proxyBy': null,
      'proxyByName': null,
      'proxyByNameEnglish': null,
      'proxyByNameNepali': null,
      'answeredByMe': false,
      'isCloseRelative': true,
      ...extra,
    };

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void _smallPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

GenealogyApiService _makeApi(
    Future<http.Response> Function(http.Request request) handler) {
  final api = ChatTestApi(FakeChatConnection(), MockClient(handler))
    ..setAuthToken(_token());
  addTearDown(api.dispose);
  return api;
}

void main() {
  testWidgets(
      'event page shows quiet Answer for someone row only when list is non-empty, not cancelled or over',
      (tester) async {
    final emptyApi = _makeApi((r) async => jsonResponse(_futureEvent({'answerFor': []})));
    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: emptyApi, eventId: 'evt-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-answer-for-row')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    final cancelledApi = _makeApi((r) async => jsonResponse(
        _futureEvent({'lifecycleState': 'CANCELLED', 'answerFor': [_laxmi()]})));
    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: cancelledApi, eventId: 'evt-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-answer-for-row')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    final pastApi = _makeApi((r) async => jsonResponse(_futureEvent({
          'startsAt': DateTime.now()
              .toUtc()
              .subtract(const Duration(days: 3))
              .toIso8601String(),
          'answerFor': [_laxmi()],
        })));
    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: pastApi, eventId: 'evt-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-answer-for-row')), findsNothing);
  });

  testWidgets(
      'sheet saves at once with onBehalfOfPersonId, uses neutral wording without gendered terms, and supports one-tap change',
      (tester) async {
    var current = _futureEvent({'answerFor': [_laxmi()], 'answerForTotal': 1});
    final sent = <Map<String, dynamic>>[];
    final api = _makeApi((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/rsvp')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sent.add(body);
        current = _futureEvent({
          'answerFor': [
            _laxmi({
              'response': body['response'],
              'proxyBy': 'member',
              'answeredByMe': true,
            }),
          ],
          'answerForTotal': 1,
        });
        return jsonResponse({'success': true, 'myRsvp': body['response']});
      }
      return jsonResponse(current);
    });

    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: api, eventId: 'evt-1')));
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('detail-answer-for-row'));
    expect(row, findsOneWidget);
    final ownReplyY =
        tester.getTopLeft(find.byKey(const ValueKey('detail-rsvp-GOING'))).dy;
    expect(tester.getTopLeft(row).dy, greaterThan(ownReplyY));

    await tester.tap(row);
    await tester.pumpAndSettle();

    expect(
      find.text('Laxmi does not use the app. You can answer for Laxmi.'),
      findsOneWidget,
    );
    expect(find.textContaining(RegExp(r'\bher\b')), findsNothing);
    expect(find.textContaining('grandmother'), findsNothing);
    expect(find.text('Not replied yet'), findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-GOING')));
    await tester.pumpAndSettle();

    expect(sent, [
      {'response': 'GOING', 'onBehalfOfPersonId': 'p-laxmi'},
    ]);
    expect(find.text('Answered by you'), findsOneWidget);
    expect(find.text('Saved'), findsOneWidget);

    // One-tap change to Maybe.
    await tester
        .tap(find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-MAYBE')));
    await tester.pumpAndSettle();
    expect(sent.last, {'response': 'MAYBE', 'onBehalfOfPersonId': 'p-laxmi'});
    expect(
      tester
          .widget<ChoiceChip>(
              find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-MAYBE')))
          .selected,
      isTrue,
    );
  });

  testWidgets('double tap sends only one request while save is in flight',
      (tester) async {
    final gate = Completer<http.Response>();
    var calls = 0;
    final api = _makeApi((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/rsvp')) {
        calls++;
        return gate.future;
      }
      return jsonResponse(_futureEvent({'answerFor': [_laxmi()]}));
    });

    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: api, eventId: 'evt-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-answer-for-row')));
    await tester.pumpAndSettle();

    final going = find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-GOING'));
    await tester.tap(going);
    await tester.pump();
    await tester.tap(going, warnIfMissed: false);
    await tester.pump();
    expect(calls, 1);

    gate.complete(jsonResponse({'success': true, 'myRsvp': 'GOING'}));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'handles person joined meanwhile (409), cancelled (409), event changed, and offline honestly',
      (tester) async {
    var mode = 'joined';
    final api = _makeApi((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/rsvp')) {
        if (mode == 'joined') {
          return http.Response(
            jsonEncode({'message': 'This person uses the app and answers for themselves'}),
            409,
            headers: {'content-type': 'application/json'},
          );
        }
        if (mode == 'cancelled') {
          return http.Response(
            jsonEncode({'message': 'Event is cancelled'}),
            409,
            headers: {'content-type': 'application/json'},
          );
        }
        if (mode == 'offline') {
          throw const SocketException('No network');
        }
        return jsonResponse({'success': true, 'myRsvp': 'GOING'});
      }
      if (mode == 'joined-after') {
        return jsonResponse(_futureEvent({'answerFor': []}));
      }
      if (mode == 'cancelled-after') {
        return jsonResponse(
            _futureEvent({'lifecycleState': 'CANCELLED', 'answerFor': [_laxmi()]}));
      }
      if (mode == 'changed-after') {
        return jsonResponse(_futureEvent({
          'version': 2,
          'answerFor': [_laxmi({'response': 'GOING', 'answeredByMe': true, 'proxyBy': 'member'})],
        }));
      }
      return jsonResponse(_futureEvent({'answerFor': [_laxmi()]}));
    });

    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: api, eventId: 'evt-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('detail-answer-for-row')));
    await tester.pumpAndSettle();

    // Person joined meanwhile.
    mode = 'joined';
    await tester.tap(find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-GOING')));
    await tester.pumpAndSettle();
    expect(
      find.text('This person now uses the app and answers for themselves.'),
      findsOneWidget,
    );

    // Event changed (version bumped after save).
    mode = 'changed-after';
    await tester.tap(find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-GOING')));
    await tester.pumpAndSettle();
    expect(
      find.text('Saved. This event changed; showing the latest details.'),
      findsOneWidget,
    );

    // Offline.
    mode = 'offline';
    await tester.tap(find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-MAYBE')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-for-notice')), findsOneWidget);

    // Event cancelled.
    mode = 'cancelled';
    await tester.tap(find.byKey(const ValueKey('answer-for-p-laxmi-rsvp-MAYBE')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('answer-for-notice')), findsOneWidget);
  });

  testWidgets('claimed invitee sees who answered before they joined',
      (tester) async {
    var event = _futureEvent({
      'myRsvp': 'MAYBE',
      'myRsvpProxyBy': 'hari-id',
      'myRsvpProxyByName': 'Hari',
      'myRsvpProxyByNameEnglish': 'Hari',
      'myRsvpProxyByNameNepali': 'हरि',
      'answerFor': [],
    });
    final api = _makeApi((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/rsvp')) {
        event = _futureEvent({'myRsvp': 'GOING', 'answerFor': []});
        return jsonResponse({'success': true, 'myRsvp': 'GOING'});
      }
      return jsonResponse(event);
    });

    await tester.pumpWidget(
        _app(CalendarEventDetailScreen(api: api, eventId: 'evt-1')));
    await tester.pumpAndSettle();
    expect(
      find.text('Hari answered Maybe for you. Tap to change it.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('detail-rsvp-GOING')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('detail-own-proxy-note')), findsNothing);
  });

  testWidgets('sheet shows guest list button when organizer has more than 50',
      (tester) async {
    final targets = [ProxyTarget.fromJson(_laxmi())];
    var openedRoster = false;
    await tester.pumpWidget(_app(Scaffold(
      body: AnswerForSheet(
        api: _makeApi((_) async => jsonResponse({})),
        targets: targets,
        total: 53,
        onAnswer: (id, r) async => (
          targets: targets,
          total: 53,
          over: false,
          cancelled: false,
          notice: null,
          isError: false,
        ),
        onOpenRoster: () => openedRoster = true,
      ),
    )));
    await tester.pumpAndSettle();
    expect(
      find.text('Showing 1 person. Open the guest list to search everyone.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('answer-for-open-roster')));
    await tester.pumpAndSettle();
    expect(openedRoster, isTrue);
  });

  testWidgets('guest list renders inline answer buttons only for canAnswerFor rows',
      (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = _makeApi((req) async {
      if (req.method == 'POST' && req.url.path.endsWith('/rsvp')) {
        sent.add(jsonDecode(req.body) as Map<String, dynamic>);
        return jsonResponse({'success': true, 'myRsvp': 'GOING'});
      }
      if (req.url.path.endsWith('/roster')) {
        return jsonResponse({
          'eventId': 'evt-1',
          'counts': {'going': 0, 'maybe': 0, 'declined': 0, 'notGoing': 0, 'awaiting': 2, 'total': 2},
          'groups': [],
          'people': [
            {
              'personId': 'p-laxmi',
              'userId': null,
              'displayName': 'Laxmi',
              'displayNameEnglish': 'Laxmi',
              'displayNameNepali': 'लक्ष्मी',
              'response': 'INVITED',
              'hasApp': false,
              'marker': 'no app',
              'proxyBy': null,
              'proxyByName': null,
              'canAnswerFor': true,
              'answeredByMe': false,
              'answeredByLabel': null,
              'respondedAt': null,
            },
            {
              'personId': 'p-other',
              'userId': null,
              'displayName': 'Bishnu',
              'response': 'INVITED',
              'hasApp': false,
              'marker': 'no app',
              'proxyBy': null,
              'proxyByName': null,
              'canAnswerFor': false,
              'answeredByMe': false,
              'answeredByLabel': null,
              'respondedAt': null,
            },
          ],
        });
      }
      return jsonResponse(_futureEvent());
    });

    await tester.pumpWidget(
        _app(EventRosterScreen(api: api, event: _futureEvent())));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('roster-answer-row-p-laxmi')), findsOneWidget);
    expect(find.byKey(const ValueKey('roster-answer-row-p-other')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('roster-rsvp-p-laxmi-GOING')));
    await tester.pumpAndSettle();
    expect(sent, [
      {'response': 'GOING', 'onBehalfOfPersonId': 'p-laxmi'},
    ]);
  });

  testWidgets(
      'Home Needs your reply includes close relative only, never organizer whole list',
      (tester) async {
    final soon = DateTime.now().toUtc().add(const Duration(days: 2));
    final parsed = parseUpcomingEvents([
      {
        'id': 'evt-puja',
        'title': 'Puja at Ram’s home',
        'audienceScope': 'INVITED_ONLY',
        'lifecycleState': 'ACTIVE',
        'startsAt': soon.toIso8601String(),
        'myRsvp': 'GOING',
        'answerFor': [
          _laxmi(),
          _laxmi({
            'personId': 'p-cousin',
            'displayName': 'Cousin',
            'displayNameEnglish': 'Cousin',
            'isCloseRelative': false,
          }),
          _laxmi({
            'personId': 'p-answered',
            'displayName': 'Done Relative',
            'displayNameEnglish': 'Done Relative',
            'response': 'GOING',
            'isCloseRelative': true,
          }),
        ],
      },
    ]);
    expect(parsed.single.pendingProxyInvites.map((p) => p.personId), ['p-laxmi']);

    final api = _makeApi((req) async {
      final path = req.url.path;
      if (path == '/profile/me') {
        return jsonResponse({'personId': 'me', 'avatarAssetId': null});
      }
      if (path == '/calendar/events') {
        return jsonResponse([
          {
            'id': 'evt-puja',
            'title': 'Puja at Ram’s home',
            'audienceScope': 'INVITED_ONLY',
            'lifecycleState': 'ACTIVE',
            'startsAt': soon.toIso8601String(),
            'myRsvp': 'GOING',
            'answerFor': [_laxmi()],
          },
        ]);
      }
      if (path.startsWith('/life/birthdays')) {
        return jsonResponse({'enabled': false, 'items': []});
      }
      if (path == '/genealogy/link-requests') return jsonResponse([]);
      if (path == '/genealogy/family') return jsonResponse([]);
      return jsonResponse({});
    });

    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(
        child: HomeDashboard(
          api: api,
          directory: const [],
          treeGapStore: MemoryTreeGapDismissalStore(),
          onPerson: (_) {},
          onTree: (_) {},
          onCalendar: () {},
          onNotices: () {},
          onCulture: () {},
          onProfile: () {},
        ),
      ),
    )));
    await tester.pumpAndSettle();

    expect(find.text('Laxmi: Puja at Ram’s home'), findsOneWidget);
    expect(find.textContaining('Cousin'), findsNothing);
    expect(find.textContaining('Done Relative'), findsNothing);
  });

  for (final locale in ['en', 'ne']) {
    testWidgets(
        'Not now sits inside Add your photo card and fits 320px at 2x ($locale)',
        (tester) async {
      _smallPhone(tester);
      var laterTapped = false;
      await tester.pumpWidget(_app(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: HomeNextStep.photo(
              name: 'Fictional Laxmi',
              onPressed: () {},
              onLater: () => laterTapped = true,
            ),
          ),
        ),
        locale: locale,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final card = find.byKey(const Key('home-next-photo'));
      final later = find.byKey(const Key('home-next-later'));
      expect(find.descendant(of: card, matching: later), findsOneWidget);

      await tester.tap(later);
      expect(laterTapped, isTrue);
    });
  }
}
