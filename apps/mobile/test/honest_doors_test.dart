// HONEST-DOORS: every button leads where it says. Made-up family only.
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_events_screen.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/screens/past_events_screen.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/gallery_api.dart' show galleryToken;
import 'support/pictures.dart';
import 'dart:convert';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'chat_outbox_test.dart' show conversation, MemoryChatOutboxStore;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'support/fake_voice_audio.dart';

final _now = DateTime.utc(2026, 12, 24, 6);
DateTime _clock() => _now;

Map<String, dynamic> _event(String id, String title, int days,
        {String? rsvp}) =>
    {
      'id': id,
      'title': title,
      'eventType': 'GENERAL_EVENT',
      'audienceScope': 'INVITED_ONLY',
      'lifecycleState': 'ACTIVE',
      'version': 1,
      'createdByUserId': 'somebody-else',
      'startsAt': _now.add(Duration(days: days)).toIso8601String(),
      if (rsvp != null) 'myRsvp': rsvp,
    };

/// A server that answers the paths given and nothing else.
GenealogyApiService _api(Map<String, Object? Function()> answers) {
  final api = GenealogyApiService(chatOutboxStore: MemoryChatOutboxStore(), client: MockClient((request) async {
    final path = request.url.path.replaceFirst(RegExp(r'^.*?/api(/v1)?'), '');
    final key = request.url.query.isEmpty ? path : '$path?${request.url.query}';
    final answer = answers[key] ?? answers[path];
    return answer == null
        ? jsonResponse({}, 404)
        : jsonResponse(answer() ?? {});
  }))
    ..setAuthToken(galleryToken('me'));
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget home, {String language = 'en'}) => MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

Widget _home(GenealogyApiService api) => Scaffold(
    body: SingleChildScrollView(
        child: HomeDashboard(
      api: api,
      now: _clock,
      directory: const [],
      onPerson: (_) {},
      onTree: (_) {},
      onCalendar: () {},
      onNotices: () {},
      onCulture: () {},
      onProfile: () {},
      onViewVerification: () {},
    )));

void _tall(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 2400);
  addTearDown(tester.view.reset);
}

void main() {
  group('events', () {
    testWidgets('Home asks for a reply however far away, and never says '
        'there are no dates while one waits', (tester) async {
      _tall(tester);
      final api = _api({
        '/profile/me': () => {'personId': 'me-person'},
        '/calendar/events': () => [_event('far', 'Far wedding', 75)],
      });
      await tester.pumpWidget(_app(_home(api)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-next-reply-far')), findsOneWidget);
      expect(find.textContaining('Far wedding'), findsWidgets);
      expect(find.textContaining('No family dates'), findsNothing);
    });

    testWidgets('Upcoming goes past 30 days under Later and ends at Past events',
        (tester) async {
      _tall(tester);
      final api = _api({
        '/calendar/events': () => [
              _event('old', 'Old picnic', -9),
              _event('older', 'Older picnic', -400),
              _event('far', 'Far wedding', 75),
            ],
        '/calendar/events?when=past': () => [
              _event('old', 'Old picnic', -9),
              _event('older', 'Older picnic', -400),
            ],
      });
      await tester.pumpWidget(
          _app(FamilyEventsScreen(api: api, now: _clock)));
      await tester.pumpAndSettle();
      expect(find.text('Later'), findsOneWidget);
      expect(find.text('Far wedding'), findsOneWidget);
      expect(find.text('Old picnic'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('events-past')));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Old picnic')).dy,
          lessThan(tester.getTopLeft(find.text('Older picnic')).dy));
      // A year is named, since these can be long ago.
      expect(find.textContaining('2025'), findsWidgets);
    });
  });

  group('message button', () {
    Future<void> open(WidgetTester tester, String? action,
        {bool claimed = true, String language = 'en'}) async {
      _tall(tester);
      final api = _api({
        '/genealogy/people/p-2': () => {
              'id': 'p-2',
              'primaryNameNepali': 'सीता',
              'primaryNameEnglish': 'Sita Test',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
              'isClaimed': claimed,
            },
        if (action != null) '/chat/reach/p-2': () => {'action': action},
      });
      await tester.pumpWidget(_app(
          PersonDetailScreen(personId: 'p-2', apiService: api),
          language: language));
      await tester.pumpAndSettle();
    }

    final buttons = {
      'MESSAGE': 'person-action-message',
      'BIRTH_DATE': 'person-action-birth-date',
      'INVITE': 'person-action-invite',
      'NONE': null,
    };
    for (final entry in buttons.entries) {
      testWidgets('${entry.key} shows exactly that button', (tester) async {
        await open(tester, entry.key, claimed: entry.key != 'INVITE');
        for (final key in buttons.values.whereType<String>()) {
          expect(find.byKey(Key(key)),
              key == entry.value ? findsOneWidget : findsNothing,
              reason: key);
        }
      });
    }
  });

  group('ask an elder', () {
    Future<void> home(WidgetTester tester, Object? choices,
        {String language = 'en'}) async {
      _tall(tester);
      final api = _api({
        '/profile/me': () => {'personId': 'me-person'},
        '/genealogy/people/me-person': () => {
              'id': 'me-person',
              'primaryNameEnglish': 'Me Person',
              'primaryNameNepali': 'म',
              'gender': 'FEMALE',
              'livingStatus': 'LIVING',
              'parents': [
                {
                  'relationshipId': 'r-par',
                  'role': 'BIOLOGICAL',
                  'person': {
                    'id': 'p-par',
                    'primaryNameEnglish': 'Parent One',
                    'primaryNameNepali': 'आमाबुबा',
                    'gender': 'FEMALE',
                    'livingStatus': 'LIVING',
                  },
                },
              ],
            },
        '/calendar/events': () => <Object>[],
        '/community/posts': () => {'items': <Object>[]},
        '/cultural/content/questions/this-week': () => {
              'question': {
                'id': 'q-1',
                'textNepali': 'विद्यालय कस्तो थियो?',
                'textEnglish': 'What was school like?',
              }
            },
        if (choices != null) '/elder-answers/elders': () => choices,
      });
      // The feed, where the card lives, is the lazy layout the app uses.
      await tester.pumpWidget(_app(
          Scaffold(
              body: HomeDashboard(
            api: api,
            useSliverList: true,
            now: _clock,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
          )),
          language: language));
      await tester.pumpAndSettle();
    }

    Map<String, Object> person(String id, String en, String ne) =>
        {'personId': id, 'nameEnglish': en, 'nameNepali': ne};

    testWidgets('the button names the elder the server put first, and someone '
        'else can be chosen', (tester) async {
      await home(tester, {
        'eldest': false,
        'elders': [
          person('g', 'Hajuraama Devi', 'हजुरआमा देवी'),
          person('p', 'Parent One', 'आमाबुबा एक'),
        ],
        'others': [person('s', 'Sibling Two', 'दुई')],
      });
      expect(find.text('Ask Hajuraama Devi'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('elder-someone-else')));
      await tester.pumpAndSettle();
      expect(find.text('Parent One'), findsOneWidget);
      expect(find.text('Sibling Two'), findsOneWidget);
    });

    testWidgets('nobody to message: ask at home without unrelated Invite family button', (tester) async {
      await home(tester,
          {'eldest': false, 'elders': <Object>[], 'others': <Object>[]});
      expect(find.textContaining('What was school like?'), findsOneWidget);
      expect(find.text('Ask at home tonight'), findsOneWidget);
      expect(find.byKey(const ValueKey('elder-someone-else')), findsNothing);
      expect(find.byKey(const ValueKey('elder-invite')), findsNothing);
      expect(find.text('Invite family'), findsNothing);
    });

    testWidgets('the eldest is asked to tell a story', (tester) async {
      await home(tester, {
        'eldest': true,
        'elders': <Object>[],
        'others': [person('c', 'Child One', 'एक')],
      });
      expect(find.text('Tell a story'), findsWidgets);
      expect(find.textContaining('Ask an elder'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('elder-ask-q-1')));
      await tester.pumpAndSettle();
      expect(find.text('Child One'), findsOneWidget);
    });
  });

  group('add a relative', () {
    testWidgets('opens with the spouse among the choices, no keyboard and no birth or adoptive',
        (tester) async {
      _tall(tester);
      final api = _api({
        '/genealogy/link-requests': () => <dynamic>[],
      });
      addTearDown(api.dispose);
      await tester.pumpWidget(_app(
          LinkRequestCreateScreen(api: api, ownPersonId: 'p-me')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('link-add-spouse')), findsOneWidget);
      expect(
          tester.widget<TextField>(find.byKey(const Key('link-search'))).autofocus,
          isFalse);
      expect(find.byKey(const Key('link-role-biological')), findsNothing);
      await tester.tap(find.byKey(const Key('link-more')));
      await tester.pumpAndSettle();
      // Birth is still what is sent unless somebody changes it.
      expect(
          tester.widget<ChoiceChip>(find.byKey(const Key('link-role-biological'))).selected,
          isTrue);
    });
  });

  group('dates and small phones', () {
    Future<void> events(WidgetTester tester) async {
      final api = _api({
        '/calendar/events': () => [_event('w', 'Wedding', 20)],
      });
      await tester.pumpWidget(_app(FamilyEventsScreen(api: api, now: _clock)));
      await tester.pumpAndSettle();
    }

    testWidgets('a date tile shows the Nepali day and the line the Western one',
        (tester) async {
      _tall(tester);
      addTearDown(resetPhoneOffset);
      phoneOffsetAt = (_) => const Duration(minutes: 345);
      await events(tester);
      final ad = _now.add(const Duration(days: 20));
      final bs = BsDay.fromAd(ad)!;
      final tile = tester.widget<DateTile>(find.byType(DateTile));
      expect(tile.day, '${bs.day}');
      expect(find.textContaining('${ad.day} Jan'), findsOneWidget);
    });

    testWidgets('no second time line on a phone set to Nepal time', (tester) async {
      _tall(tester);
      addTearDown(resetPhoneOffset);
      phoneOffsetAt = (_) => const Duration(minutes: 345);
      await events(tester);
      expect(find.textContaining('Your time'), findsNothing);
      expect(find.textContaining('Nepal\u00A0time'), findsNothing);
    });

    testWidgets('large words on a narrow phone keep Add event at bottom right',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await events(tester);
      final add = find.byKey(const ValueKey('events-add'));
      expect(add.hitTestable(), findsOneWidget);
      final at = tester.getRect(add);
      expect(at.right, closeTo(320 - 16, 1));
      expect(tester.takeException(), isNull);
    });
  });

  // The changed pages at 320 px with 2x text, light and dark, both languages.
  group('small phone pictures', () {
    setUpAll(loadFonts);
    Map<String, Object? Function()> family() => {
          '/profile/me': () => {'personId': 'me-person'},
          '/genealogy/people/me-person': () => {
                'id': 'me-person',
                'primaryNameEnglish': 'Me Person',
                'primaryNameNepali': 'म',
                'gender': 'FEMALE',
                'livingStatus': 'LIVING',
                'parents': [
                  {
                    'relationshipId': 'r-par',
                    'role': 'BIOLOGICAL',
                    'person': {
                      'id': 'p-par',
                      'primaryNameEnglish': 'Parent One',
                      'primaryNameNepali': 'आमाबुबा',
                      'gender': 'FEMALE',
                      'livingStatus': 'LIVING',
                    },
                  },
                ],
              },
          '/genealogy/people/p-2': () => {
                'id': 'p-2',
                'primaryNameNepali': 'सीता देवी',
                'primaryNameEnglish': 'Sita Devi',
                'gender': 'FEMALE',
                'livingStatus': 'LIVING',
                'isClaimed': true,
              },
          '/chat/reach/p-2': () => {'action': 'BIRTH_DATE'},
          '/calendar/events': () => [
                _event('w', 'Wedding at Ram’s house', 75),
              ],
          '/calendar/events?when=past': () => [
                _event('old', 'Old picnic', -9),
                _event('older', 'Older picnic', -400),
              ],
          '/community/posts': () => {'items': <Object>[]},
          '/cultural/content/questions/this-week': () => {
                'question': {
                  'id': 'q-1',
                  'textNepali': 'विद्यालय कस्तो थियो?',
                  'textEnglish': 'What was school like?',
                }
              },
          '/elder-answers/elders': () => {
                'eldest': false,
                'elders': [
                  {
                    'personId': 'g',
                    'nameEnglish': 'Hajuraama Devi',
                    'nameNepali': 'हजुरआमा देवी'
                  }
                ],
                'others': <Object>[],
              },
        };
    for (final look in looks) {
      Future<void> shot(WidgetTester tester, String name, Widget page,
          {Finder? scrollTo}) async {
        await pumpSmall(tester, page, language: look.language, dark: look.dark);
        await tester.pumpAndSettle();
        if (scrollTo != null) {
          await tester.scrollUntilVisible(scrollTo, 200,
              scrollable: find.byType(Scrollable).first);
          // Near the foot, so what belongs above the button is in the picture.
          await Scrollable.ensureVisible(tester.element(scrollTo), alignment: 0.85);
          await tester.pumpAndSettle();
        }
        await picture(tester, '$name-${look.name}');
        expect(tester.takeException(), isNull);
      }

      testWidgets('events, past events and a person, ${look.name}',
          (tester) async {
        final api = _api(family());
        await shot(tester, 'events', FamilyEventsScreen(api: api, now: _clock));
        await shot(tester, 'past', PastEventsScreen(api: api));
        await shot(tester, 'person',
            PersonDetailScreen(personId: 'p-2', apiService: api),
            scrollTo: find.byKey(const Key('person-action-birth-date')));
        await shot(tester, 'add-relative',
            LinkRequestCreateScreen(api: api, ownPersonId: 'me-person'));
      });

      testWidgets('ask an elder, ${look.name}', (tester) async {
        final api = _api(family());
        await shot(
            tester,
            'elder',
            Scaffold(
                body: HomeDashboard(
              api: api,
              useSliverList: true,
              now: _clock,
              directory: const [],
              onPerson: (_) {},
              onTree: (_) {},
              onCalendar: () {},
              onNotices: () {},
              onCulture: () {},
              onProfile: () {},
            )),
            scrollTo: find.byKey(const ValueKey('elder-someone-else')));
      });
    }
  });

  testWidgets('after "Tell a story" only new own words are offered to be kept',
      (tester) async {
    _tall(tester);
    Map<String, Object?> mine(int sequence, String words) => {
          'id': 'm-$sequence',
          'senderUserId': 'me',
          'sequence': sequence,
          'content': words,
          'isDeleted': false,
          'readByUserIds': <String>[],
          'deliveredToUserIds': <String>[],
        };
    final chat = FakeChatConnection();
    Object? decided;
    final api = ChatTestApi(chat, MockClient((request) async {
      if (request.url.path.endsWith('/elder-answers/m-2/decide')) {
        decided = jsonDecode(request.body);
        return jsonResponse({'id': 'kept'}, 201);
      }
      return jsonResponse({});
    }))
      ..setAuthToken(galleryToken('me'));
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(ChatConversationScreen(
      api: api,
      conversation: const {
        'id': conversation,
        'type': 'DIRECT',
        'partnerName': 'Child One',
        'isParticipant': true
      },
      userId: 'me',
      storyQuestionId: 'q-1',
      storyQuestion: 'What was school like?',
      voiceAudio: FakeVoiceAudio(),
    )));
    await tester.pump();
    void arrive(List<Object> messages) => chat.events.add({
          'type': 'snapshot',
          'conversationId': conversation,
          'typingUserIds': <String>[],
          'messages': messages,
        });
    arrive([mine(1, 'Said before')]);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('composer-story-question')), findsOneWidget);
    expect(find.text('Keep this for the family?'), findsNothing);
    arrive([mine(1, 'Said before'), mine(2, 'We walked to school')]);
    await tester.pumpAndSettle();
    expect(find.text('Keep this for the family?'), findsOneWidget);
    // Nothing is kept until they choose.
    expect(decided, isNull);
    await tester.tap(find.byKey(const Key('elder-keep-relatives')));
    await tester.pumpAndSettle();
    expect(decided, {'audience': 'RELATIVES', 'questionId': 'q-1'});
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 5));
  });
}
