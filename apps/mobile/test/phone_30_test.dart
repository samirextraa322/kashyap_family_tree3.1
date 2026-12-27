import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_card.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/social_membership.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/services/waiting_additions.dart';
import 'package:kashyap_mobile/widgets/newcomer_home.dart';
import 'package:kashyap_mobile/widgets/family_date_tile.dart';
import 'package:kashyap_mobile/widgets/waiting_person.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

// Regression tests for faults found on a real phone (round 30). Fictional data only.

const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';

typedef _Handler = FutureOr<http.Response?> Function(http.Request request);

GenealogyApiService _api(
  Map<String, Object?> answers, {
  List<String>? posts,
  _Handler? on,
}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient((request) async {
      final special = await on?.call(request);
      if (special != null) return special;
      if (request.method != 'GET') {
        posts?.add(request.url.path);
        if (request.url.path.startsWith('/chat')) {
          return jsonResponse({
            'id': 'c-1',
            'type': 'DIRECT',
            'partnerName': {'en': 'Govinda Fictional', 'ne': 'गोविन्द काल्पनिक'},
          });
        }
        return jsonResponse({'status': 'ASKED'});
      }
      final path = request.url.path;
      final key = '$path${request.url.hasQuery ? '?${request.url.query}' : ''}';
      final answer = answers[key] ?? answers[path];
      return answer == null
          ? jsonResponse({'message': 'no'}, 404)
          : jsonResponse(answer);
    }),
  )..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Future<void> _settle(WidgetTester tester, {int ticks = 8}) async {
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Map<String, Object?> _person(String id, String ne, String en) => {
      'id': id,
      'nameNepali': ne,
      'nameEnglish': en,
      'primaryNameNepali': ne,
      'primaryNameEnglish': en,
      'gender': 'MALE',
      'livingStatus': 'LIVING',
    };

Map<String, Object?> _waitingRow({
  String id = 'w-1',
  String type = 'ADD_PARENT',
  String personId = 'p-me',
  String ne = 'सरिता अधिकारी (काल्पनिक)',
  String en = 'Sarita Adhikari (Fictional)',
  String waitingFor = 'ADMIN',
  List<Map<String, Object?>> canConfirm = const [],
  List<Map<String, Object?>> canAsk = const [
    {
      'personId': 'p-dad',
      'name': {'en': 'Govinda Fictional', 'ne': 'गोविन्द काल्पनिक'},
    },
  ],
}) =>
    {
      'id': id,
      'type': type,
      'personId': personId,
      'name': {'ne': ne, 'en': en},
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
      'waitingFor': waitingFor,
      'canConfirm': canConfirm,
      'canAsk': canAsk,
    };

Map<String, Object?> _changeRow({
  String id = 'w-1',
  String type = 'ADD_PARENT',
  String status = 'PENDING',
  String confirmation = 'ADMIN',
  String ne = 'सरिता अधिकारी (काल्पनिक)',
  String en = 'Sarita Adhikari (Fictional)',
}) =>
    {
      'id': id,
      'requesterUserId': 'u-1',
      'type': type,
      'status': status,
      'confirmation': confirmation,
      'proposedChanges': {
        'primaryNameNepali': ne,
        'primaryNameEnglish': en,
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
      },
      'createdAt': '2026-12-26T10:13:00.000Z',
    };

Map<String, Object?> _toConfirmRow(String id, String ne, String en) => {
      'id': id,
      'group': 1,
      'type': 'ADD_CHILD',
      'requesterName': {'en': 'Maya Fictional', 'ne': 'माया काल्पनिक'},
      'personName': {'en': en, 'ne': ne},
      'targetName': {'en': 'Maya Fictional', 'ne': 'माया काल्पनिक'},
      'gender': 'MALE',
      'livingStatus': 'LIVING',
    };

FamilyDateItem _eventItem({
  required String id,
  required String createdByUserId,
  String? myRsvp,
}) =>
    FamilyDateItem(
      kind: FamilyDateKind.event,
      id: id,
      title: 'Test v30 tea',
      nepalDateYmd: '2026-12-27',
      daysAway: 1,
      startsAt: '2026-12-27T04:15:00.000Z',
      myRsvp: myRsvp,
      rawEvent: {
        'id': id,
        'title': 'Test v30 tea',
        'createdByUserId': createdByUserId,
        'startsAt': '2026-12-27T04:15:00.000Z',
        'audienceScope': 'FAMILY',
        'myRsvp': myRsvp,
      },
    );

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
  });

  // ---------------------------------------------------------------------------
  // A (fault 2): Nepali tree cuts off top and bottom cards; find-me brings the
  // whole close family into view between the header and "Add relative".
  // ---------------------------------------------------------------------------
  for (final scale in [1.0, 1.3]) {
    testWidgets(
        'A: Nepali tree find-me fits close family inside viewport at $scale x',
        (tester) async {
      final api = _api({
        '/genealogy/people/p-me/tree': {
          ..._person('p-me', 'माया अधिकारी (काल्पनिक)', 'Maya Adhikari'),
          'ancestors': [
            {
              ..._person(
                  'p-dad',
                  'गोविन्द बहादुर अधिकारी काल्पनिक',
                  'Govinda Bahadur Adhikari Fictional'),
              'ancestors': [
                {
                  ..._person(
                      'p-gp',
                      'हरि प्रसाद अधिकारी काल्पनिक',
                      'Hari Prasad Adhikari Fictional'),
                  'livingStatus': 'DECEASED',
                  'hasMoreAncestors': true,
                  'hiddenAncestors': 1,
                }
              ],
              'hasMoreDescendants': true,
              'hiddenChildren': 1,
            }
          ],
          'spouses': [],
          'children': [],
        },
        '/change-requests/my-waiting': [
          _waitingRow(
            id: 'w-mom',
            type: 'ADD_PARENT',
            ne: 'सरिता देवी अधिकारी काल्पनिक',
            en: 'Sarita Devi Adhikari Fictional',
          ),
          _waitingRow(
            id: 'w-spouse',
            type: 'ADD_SPOUSE',
            ne: 'टेस्ट जीवनसाथी लामो नाम काल्पनिक',
            en: 'Test Spouse Long Name',
            waitingFor: 'RELATIVE',
            canConfirm: const [
              {
                'personId': 'p-dad',
                'name': {
                  'en': 'Govinda Fictional',
                  'ne': 'गोविन्द अधिकारी (काल्पनिक)',
                },
              }
            ],
            canAsk: const [],
          ),
          _waitingRow(
            id: 'w-child',
            type: 'ADD_CHILD',
            ne: 'टेस्ट बच्चा लामो नाम काल्पनिक',
            en: 'Test Child Long Name',
          ),
        ],
      });

      await pumpSmall(
        tester,
        ReadOnlyTreeScreen(
          rootPersonId: 'p-me',
          myPersonId: 'p-me',
          apiService: api,
          asTab: true,
        ),
        language: 'ne',
        dark: false,
        width: 412,
        height: 860,
        scale: scale,
      );
      await _settle(tester, ticks: 12);
      expect(tester.takeException(), isNull);

      // Pan away so "find me" appears, then tap it to bring close family back.
      final viewer =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      viewer.transformationController!.value = Matrix4.identity()
        ..translateByDouble(-600, -600, 0, 1);
      await _settle(tester, ticks: 6);
      await tester.tap(find.byKey(const ValueKey('tree-find-me')));
      await _settle(tester, ticks: 10);
      expect(tester.takeException(), isNull);

      final viewport = tester.getRect(find.byType(InteractiveViewer));
      final addBar = tester.getRect(find.byKey(const ValueKey('tree-add')));
      expect(addBar.width, 56);
      expect(addBar.height, 56);
      expect(addBar.bottom, lessThanOrEqualTo(viewport.bottom + 0.5));

      for (final key in const [
        'tree-node-p-me',
        'tree-node-p-dad',
        'tree-waiting-w-mom',
        'tree-waiting-w-spouse',
        'tree-waiting-w-child',
      ]) {
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        expect(viewport.inflate(1).contains(rect.topLeft), isTrue,
            reason: '$key topLeft $rect outside $viewport');
        expect(viewport.inflate(1).contains(rect.bottomRight), isTrue,
            reason: '$key bottomRight $rect outside $viewport');
      }
    });
  }

  // ---------------------------------------------------------------------------
  // B (fault 3): Creator is never asked to reply to their own event.
  // ---------------------------------------------------------------------------
  for (final (lang, yourEvent, reply, notAnswered) in [
    ('en', 'Your event', 'Reply', 'Your reply: Not answered'),
    ('ne', 'तपाईंको कार्यक्रम', 'जवाफ दिनुहोस्', 'तपाईंको जवाफ: जवाफ दिइएको छैन'),
  ]) {
    testWidgets('B: own event shows "$yourEvent" and no Reply ($lang)',
        (tester) async {
      final api = _api({});
      await pumpSmall(
        tester,
        Scaffold(
          body: FamilyDateTile(
            api: api,
            item: _eventItem(id: 'e-1', createdByUserId: 'u-1'),
            isCurrent: () => true,
            showReply: true,
          ),
        ),
        language: lang,
        dark: false,
        width: 390,
        height: 400,
        scale: 1,
      );
      await _settle(tester);
      expect(find.text(yourEvent), findsOneWidget);
      expect(find.text(reply), findsNothing);
      expect(find.bySemanticsLabel(notAnswered), findsNothing);

      // Earlier answer on own event may still be shown.
      await pumpSmall(
        tester,
        Scaffold(
          body: FamilyDateTile(
            api: api,
            item: _eventItem(
                id: 'e-2', createdByUserId: 'u-1', myRsvp: 'DECLINED'),
            isCurrent: () => true,
            showReply: true,
          ),
        ),
        language: lang,
        dark: false,
        width: 390,
        height: 400,
        scale: 1,
      );
      await _settle(tester);
      expect(find.text(lang == 'ne' ? 'जान सक्दिन' : 'Declined'), findsOneWidget);
      expect(find.text(reply), findsNothing);
    });
  }

  testWidgets('B: CalendarEventCard and detail screen show Your event',
      (tester) async {
    final event = {
      'id': 'e-1',
      'title': 'Test v30 tea',
      'createdByUserId': 'u-1',
      'startsAt': '2026-12-27T04:15:00.000Z',
      'audienceScope': 'FAMILY',
      'lifecycleState': 'ACTIVE',
      'eventType': 'GENERAL_EVENT',
      'canManage': true,
    };
    await pumpSmall(
      tester,
      Scaffold(
        body: CalendarEventCard(
          event: event,
          onOpen: () {},
          onRsvp: (_) {},
          onAction: (_) {},
          blocked: false,
          showReplies: false,
          isOwnEvent: true,
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 500,
      scale: 1,
    );
    await _settle(tester);
    expect(find.text('Your event'), findsOneWidget);
    expect(find.text('Going'), findsNothing);

    final api = _api({'/calendar/events/e-1': event});
    await pumpSmall(
      tester,
      CalendarEventDetailScreen(api: api, eventId: 'e-1'),
      language: 'ne',
      dark: false,
      width: 390,
      height: 800,
      scale: 1,
    );
    await _settle(tester);
    expect(find.text('तपाईंको कार्यक्रम'), findsOneWidget);
    expect(find.text('जानेछु'), findsNothing);
  });

  // ---------------------------------------------------------------------------
  // C (fault 4): "My family" stays still on Home (en and ne) when the dates
  // were seen before on this phone, and when nothing at all is coming.
  // ---------------------------------------------------------------------------
  for (final (lang, familyTitle) in [
    ('en', 'My family'),
    ('ne', 'मेरो परिवार'),
  ]) {
    for (final (hasEvent, seenBefore) in [
      (true, true),
      (false, true),
      (false, false),
    ]) {
      testWidgets(
          'C: Home does not jump while loading ($lang, event=$hasEvent, seen before=$seenBefore)',
          (tester) async {
        var gate = Completer<void>();
        final api = _api(
          {
            '/profile/me': {
              'personId': 'p-1',
              'person': {
                'primaryNameNepali': 'माया काल्पनिक',
                'primaryNameEnglish': 'Maya Fictional',
              },
            },
            '/change-requests/to-confirm': [],
            '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
          },
          on: (request) async {
            if (request.url.path == '/calendar/events') {
              await gate.future;
              return jsonResponse(hasEvent
                  ? [
                      {
                        'id': 'e-1',
                        'title': 'Test family lunch',
                        'createdByUserId': 'u-2',
                        'startsAt': '2026-12-27T05:15:00.000Z',
                        'audienceScope': 'FAMILY',
                        'lifecycleState': 'ACTIVE',
                        'myRsvp': 'DECLINED',
                      }
                    ]
                  : []);
            }
            if (request.url.path == '/life/birthdays/upcoming') {
              await gate.future;
              return jsonResponse({'enabled': false, 'items': []});
            }
            return null;
          },
        );
        if (seenBefore) {
          gate.complete();
          await loadUpcomingFamilyDates(api,
              now: DateTime.utc(2026, 12, 26, 12));
          gate = Completer<void>();
        }
        await pumpSmall(
          tester,
          Scaffold(
            body: HomeDashboard(
              api: api,
              directory: const [],
              useSliverList: true,
              now: () => DateTime.utc(2026, 12, 26, 12),
              onPerson: (_) {},
              onTree: (_) {},
              onCalendar: () {},
              onNotices: () {},
              onCulture: () {},
              onProfile: () {},
            ),
          ),
          language: lang,
          dark: true,
          width: 412,
          height: 900,
          scale: 1,
        );
        await _settle(tester, ticks: 4);
        // What was seen before stands there while the answer is on its way.
        expect(find.text('Test family lunch'),
            hasEvent ? findsOneWidget : findsNothing);
        final before = tester.getTopLeft(find.text(familyTitle)).dy;

        gate.complete();
        await _settle(tester, ticks: 10);
        final after = tester.getTopLeft(find.text(familyTitle)).dy;
        expect((after - before).abs(), lessThanOrEqualTo(2.0),
            reason: 'My family jumped from $before to $after');
        if (!hasEvent) {
          expect(
              tester
                  .getSize(find.byKey(const ValueKey('home-upcoming-empty')))
                  .height,
              lessThan(90));
        }
      });
    }
  }

  testWidgets('the ways to join show when the server does not answer',
      (tester) async {
    await pumpSmall(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: NewcomerHome(
              api: _api({}), onCalendar: () {}, onProfile: () {}),
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 1600,
      scale: 1,
    );
    await _settle(tester);
    expect(
        tester
            .widget<Visibility>(find.byKey(const Key('newcomer-ask-room')))
            .visible,
        isTrue);
  });

  // ---------------------------------------------------------------------------
  // D (fault 6, app part): Remind confirms, marks "Reminded" / "सम्झाइयो",
  // never opens chat by itself, and shows repeated-reminder answers plainly.
  // ---------------------------------------------------------------------------
  testWidgets(
      'D: waiting sheet Remind sends without opening chat; Message is optional',
      (tester) async {
    final posts = <String>[];
    final api = _api({
      '/profile/me': {'id': 'u-1'}
    }, posts: posts);
    final item = WaitingAddition.parse(_waitingRow())!;
    final all = WaitingAdditions([item]);
    await pumpSmall(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showWaitingPerson(context, api: api, item: item, all: all),
            child: const Text('Open'),
          ),
        ),
      ),
      language: 'en',
      dark: false,
      width: 390,
      height: 800,
      scale: 1,
    );
    await tester.tap(find.text('Open'));
    await _settle(tester);

    await tester.tap(find.byKey(const ValueKey('waiting-remind-p-dad')));
    await _settle(tester);
    expect(posts, ['/change-requests/w-1/ask-relatives']);
    expect(find.byType(ChatConversationScreen), findsNothing);
    expect(find.text('Reminder sent to Govinda Fictional.'), findsOneWidget);
    expect(find.text('Reminded'), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('waiting-remind-p-dad')))
          .onTap,
      isNull,
    );

    // Writing a message is a separate optional button.
    await tester.tap(find.byKey(const ValueKey('waiting-message-p-dad')));
    await _settle(tester);
    expect(find.byType(ChatConversationScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  for (final (code, expected, stillEnabled) in [
    (
      'REMIND_TOO_SOON',
      'You already reminded them today. You can remind them again tomorrow.',
      false,
    ),
    (
      'REMIND_LIMIT',
      'This request has already been reminded three times.',
      false,
    ),
    (
      'REMINDER_QUIET_HOURS',
      'Reminders are not sent at night. You can send it after 7:00 AM Nepal time.',
      true,
    ),
  ]) {
    testWidgets('D: repeated reminder answer $code shown in plain words',
        (tester) async {
      final api = _api(
        {
          '/change-requests/w-1': _changeRow(),
          '/change-requests/my-waiting': [_waitingRow()],
        },
        on: (request) {
          if (request.url.path == '/change-requests/w-1/ask-relatives') {
            return jsonResponse({'errorCode': code, 'message': 'server'}, 409);
          }
          return null;
        },
      );
      await pumpSmall(
        tester,
        MyChangeRequestsScreen(api: api, initialId: 'w-1'),
        language: 'en',
        dark: false,
        width: 390,
        height: 800,
        scale: 1,
      );
      await _settle(tester);
      final remind = find.byKey(const ValueKey('request-remind-p-dad'));
      await tester.ensureVisible(remind);
      await tester.tap(remind);
      await _settle(tester);
      expect(find.text(expected), findsOneWidget);
      expect(find.byType(ChatConversationScreen), findsNothing);
      final button = tester.widget<OutlinedButton>(remind);
      expect(button.onPressed != null, stillEnabled);
      if (!stillEnabled) {
        expect(find.text('Reminded'), findsOneWidget);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // E (fault 8, app part): Sign-in status bar icons are dark over the pale sky
  // in both light and dark modes.
  // ---------------------------------------------------------------------------
  for (final dark in [false, true]) {
    testWidgets('E: sign-in status bar uses dark icons (dark=$dark)',
        (tester) async {
      final api = _api({});
      await pumpSmall(
        tester,
        SignInScreen(
          apiService: api,
          onSignedIn: () {},
          passwordSignIn: true,
        ),
        language: 'en',
        dark: dark,
        width: 412,
        height: 900,
        scale: 1,
      );
      await _settle(tester);
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find
            .descendant(
              of: find.byType(SignInScreen),
              matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
            )
            .first,
      );
      expect(region.value.statusBarIconBrightness, Brightness.dark);
      expect(region.value.statusBarBrightness, Brightness.light);
    });
  }

  // ---------------------------------------------------------------------------
  // F (fault 9): Confirm list starts with nobody ticked; button disabled until
  // someone is ticked, then names the count.
  // ---------------------------------------------------------------------------
  testWidgets('F: confirm additions starts unticked and disables button',
      (tester) async {
    final api = _api({
      '/profile/me': {'personId': 'p-1'},
      '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
      '/change-requests/to-confirm': [
        _toConfirmRow('a', 'टेस्ट एक', 'Test One'),
        _toConfirmRow('b', 'टेस्ट दुई', 'Test Two'),
      ],
    });
    await pumpSmall(
      tester,
      LinkRequestsScreen(api: api),
      language: 'en',
      dark: false,
      width: 390,
      height: 860,
      scale: 1,
    );
    await _settle(tester);

    expect(
      tester.widget<CheckboxListTile>(find.byKey(const Key('add-tick-a'))).value,
      isFalse,
    );
    expect(
      tester.widget<CheckboxListTile>(find.byKey(const Key('add-tick-b'))).value,
      isFalse,
    );
    expect(find.text('Choose people first'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('add-many-a'))).onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const Key('add-tick-a')));
    await _settle(tester);
    expect(find.text('1 is right'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('add-many-a'))).onPressed,
      isNotNull,
    );

    await tester.tap(find.byKey(const Key('add-tick-b')));
    await _settle(tester);
    expect(find.text('All 2 are right'), findsOneWidget);
  });

  // ---------------------------------------------------------------------------
  // G (fault 10): WaitingScreen matches MyChangeRequestsScreen wording;
  // newcomer SocialMembershipCard uses plain words in English and Nepali.
  // ---------------------------------------------------------------------------
  testWidgets(
      'G: WaitingScreen and MyChangeRequestsScreen use the same status words',
      (tester) async {
    final api = _api({
      '/newcomers/waiting': {'items': []},
      '/change-requests': [_changeRow(id: 'w-anon')],
      '/change-requests/w-anon': _changeRow(id: 'w-anon'),
      '/change-requests/my-waiting': [
        _waitingRow(id: 'w-anon', canAsk: const []),
      ],
      '/genealogy/link-requests': {'incoming': [], 'outgoing': []},
      '/claims/mine': [],
    });
    await pumpSmall(
      tester,
      WaitingScreen(api: api),
      language: 'en',
      dark: false,
      width: 390,
      height: 800,
      scale: 1,
    );
    await _settle(tester);
    expect(find.text('Waiting for a family admin'), findsOneWidget);
    expect(find.text('Waiting for review'), findsNothing);
  });

  for (final (lang, title, body, refresh) in [
    (
      'en',
      'Join your family',
      'Find your family, or use an invitation from a relative.',
      'Check again',
    ),
    (
      'ne',
      'आफ्नो परिवारमा जोडिनुहोस्',
      'आफ्नो परिवार खोज्नुहोस्, वा आफन्तले पठाउनुभएको निमन्त्रणा प्रयोग गर्नुहोस्।',
      'फेरि हेर्नुहोस्',
    ),
  ]) {
    testWidgets('G: newcomer card uses plain words ($lang)', (tester) async {
      final api = _api({});
      await pumpSmall(
        tester,
        Scaffold(
          body: SocialMembershipCard(
            api: api,
            access: SocialAccess.unlinked,
            purpose: 'Family chat',
            onRefresh: () async {},
            onFindFamily: () {},
          ),
        ),
        language: lang,
        dark: false,
        width: 390,
        height: 600,
        scale: 1,
      );
      await _settle(tester);
      expect(find.text(title), findsOneWidget);
      expect(find.text(body), findsOneWidget);
      expect(find.text(refresh), findsOneWidget);
      expect(find.textContaining('lineage'), findsNothing);
      expect(find.textContaining('link your record'), findsNothing);
      expect(find.text('Check access again'), findsNothing);
    });
  }
}
