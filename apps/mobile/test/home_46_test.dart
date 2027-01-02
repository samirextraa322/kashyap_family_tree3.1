import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/home/elder_question_source.dart';
import 'package:kashyap_mobile/screens/home/home_feed_builder.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/home/home_feed_models.dart';
import 'package:kashyap_mobile/screens/home/tree_gap_store.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/elder_answers.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/messages_icon_button.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

/// Sun, 27 Dec 2026 10:00 NPT (12 Poush 2083).
final _now = DateTime.utc(2026, 12, 27, 4, 15);

String _jwt(String userId) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({'sub': userId})))}.signature';

class _NoSocketApi extends GenealogyApiService {
  _NoSocketApi({super.sessionStore, super.chatOutboxStore, super.client});

  @override
  Future<ChatConnection> openChatConnection() async =>
      throw StateError('No live chat socket in tests');
}

class _MemoryGapStore implements TreeGapDismissalStore {
  Map<String, int> data = {};

  @override
  Future<Map<String, int>> readDismissals() async => Map.of(data);

  @override
  Future<void> writeDismissals(Map<String, int> dismissals) async {
    data = Map.of(dismissals);
  }
}

class _FakeElderSource implements ElderQuestionSource {
  const _FakeElderSource(this.question);
  final ElderQuestion? question;

  @override
  Future<ElderQuestion?> fetchWeeklyQuestion() async => question;
}

class _FakeBackend {
  String role = 'OWNER';
  bool reviewsRequests = true;
  int peopleCount = 12;
  String firstName = 'Bina';
  int unread = 2;
  bool withEvents = true;
  bool withPosts = true;
  int postCount = 3;
  String? postsNextCursor;
  bool withClaims = true;
  bool withChanges = true;
  bool withFamily = true;
  bool withParents = true;
  bool withInvite = true;
  bool withCulture = true;
  int reviewCalls = 0;
  Completer<http.Response>? reviewGate;
  bool failReviews = false;
  bool testCodeJoins = false;
  int? reports94Status;

  GenealogyApiService api() {
    final svc = _NoSocketApi(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient(_handle),
    );
    svc.setAuthToken(_jwt('u-me'));
    return svc;
  }

  Future<http.Response> _handle(http.Request req) async {
    final path = req.url.path;
    if (reports94Status != null) {
      if (path == '/capabilities') {
        return jsonResponse({'familyDistantJoin':true});
      }
      if (path == '/me/open-reports') {
        return jsonResponse({'total':5,'items':[
          {'kind':'COMMENT','id':'comment','postId':'post-1'}
        ]}, reports94Status!);
      }
      if (path == '/distant-join/second-yes') {
        return jsonResponse([
          {'id':'d1','familyId':'fam-1','targetPersonId':'p1','inviterUserId':'other'}
        ]);
      }
    }
    if (path == '/capabilities' && testCodeJoins) {
      return jsonResponse({'familyCodeJoin': true});
    }
    if (path == '/family-code-join/admin/families/fam-1/requests' && testCodeJoins) {
      if (reviewGate != null) { return reviewGate!.future; }
      return jsonResponse({'items': []});
    }
    if (path == '/profile/me') {
      return jsonResponse({
        'id': 'u-me',
        'personId': 'p-me',
        'avatarAssetId': 'asset-me',
        'person': {
          'primaryNameEnglish': '$firstName Gurung',
          'primaryNameNepali': firstName == 'nisha' ? 'निशा गुरुङ' : 'बिना गुरुङ',
        },
        'personalProfile': {'fullName': '$firstName Gurung'},
      });
    }
    if (path == '/genealogy/people/p-me') {
      return jsonResponse({
        'id': 'p-me',
        'primaryNameEnglish': '$firstName Gurung',
        'primaryNameNepali': 'बिना गुरुङ',
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'parents': withParents
            ? [
                {
                  'id': 'rel-mom',
                  'targetPersonId': 'p-mom',
                  'person': {
                    'id': 'p-mom',
                    'primaryNameEnglish': 'Kamala Gurung',
                    'primaryNameNepali': 'कमला गुरुङ',
                    'gender': 'FEMALE',
                    'livingStatus': 'LIVING',
                  },
                },
                {
                  'id': 'rel-dad',
                  'targetPersonId': 'p-dad',
                  'person': {
                    'id': 'p-dad',
                    'primaryNameEnglish': 'Hari Gurung',
                    'primaryNameNepali': 'हरि गुरुङ',
                    'gender': 'MALE',
                    'livingStatus': 'LIVING',
                  },
                },
              ]
            : [],
        'spouses': withFamily
            ? [
                {
                  'id': 'rel-spouse',
                  'targetPersonId': 'p-spouse',
                  'person': {
                    'id': 'p-spouse',
                    'primaryNameEnglish': 'Suresh Thapa',
                    'primaryNameNepali': 'सुरेश थापा',
                    'gender': 'MALE',
                    'livingStatus': 'LIVING',
                  },
                },
              ]
            : [],
        'siblings': withFamily
            ? [
                {
                  'id': 'rel-sib',
                  'targetPersonId': 'p-sib',
                  'person': {
                    'id': 'p-sib',
                    'primaryNameEnglish': 'Prakash Gurung',
                    'primaryNameNepali': 'प्रकाश गुरुङ',
                    'gender': 'MALE',
                    'livingStatus': 'LIVING',
                  },
                },
              ]
            : [],
        'children': [],
      });
    }
    if (path == '/genealogy/people/p-me/tree') {
      return jsonResponse({
        'id': 'p-me',
        'nameEnglish': '$firstName Gurung',
        'nameNepali': 'बिना गुरुङ',
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'spouses': withFamily
            ? [
                {
                  'id': 'p-spouse',
                  'nameEnglish': 'Suresh Thapa',
                  'nameNepali': 'सुरेश थापा',
                  'gender': 'MALE',
                  'livingStatus': 'LIVING',
                  'ancestors': [],
                }
              ]
            : [],
        'ancestors': withParents
            ? [
                {
                  'id': 'p-mom',
                  'nameEnglish': 'Kamala Gurung',
                  'nameNepali': 'कमला गुरुङ',
                  'gender': 'FEMALE',
                  'livingStatus': 'LIVING',
                  'ancestors': [],
                },
                {
                  'id': 'p-dad',
                  'nameEnglish': 'Hari Gurung',
                  'nameNepali': 'हरि गुरुङ',
                  'gender': 'MALE',
                  'livingStatus': 'LIVING',
                  'ancestors': [],
                },
              ]
            : [],
        'children': [],
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'canStartFamily': false,
        'families': [
          {
            'familyId': 'fam-1',
            'nameEnglish': 'Gurung Family',
            'nameNepali': 'गुरुङ परिवार',
            'role': role,
            'isActive': true,
            'reviewsRequests': reviewsRequests,
            'peopleCount': peopleCount,
            'memberCount': 5,
            'canManageAdmins': role == 'OWNER',
            'canEdit': role != 'MEMBER',
          }
        ],
      });
    }
    if (path == '/claims/to-decide') {
      reviewCalls++;
      if (reviewGate != null && !testCodeJoins) { return reviewGate!.future; }
      if (failReviews) { return jsonResponse({}, 503); }
      return jsonResponse(withClaims
          ? [
              {
                'id': 'cl-1',
                'status': 'PENDING_TIER1',
                'claimantName': {'en': 'Maya Rai', 'ne': 'माया राई'},
                'personName': {'en': 'Maya Rai', 'ne': 'माया राई'},
              }
            ]
          : []);
    }
    if (path == '/change-requests/to-decide') {
      reviewCalls++;
      return jsonResponse(withChanges
          ? [
              {
                'id': 'ch-1',
                'type': 'ADD_CHILD',
                'status': 'PENDING',
                'requesterName': {'en': 'Hari Gurung', 'ne': 'हरि गुरुङ'},
                'personName': {'en': 'Rina Gurung', 'ne': 'रिना गुरुङ'},
              }
            ]
          : []);
    }
    if (path == '/change-requests/to-confirm') {
      return jsonResponse([]);
    }
    if (path == '/chat/conversations') {
      return jsonResponse([
        {'id': 'c-1', 'type': 'DIRECT', 'unreadCount': unread},
      ]);
    }
    if (path == '/chat/newly-joined') {
      return jsonResponse({'items': []});
    }
    if (path == '/invitations/relatives' || path == '/genealogy/invitations/relatives') {
      return jsonResponse({
        'enabled': withInvite,
        'relatives': withInvite
            ? [
                {
                  'personId': 'p-sib',
                  'nameEnglish': 'Prakash Gurung',
                  'nameNepali': 'प्रकाश गुरुङ',
                }
              ]
            : [],
        'replies': [],
      });
    }
    if (path == '/life/birthdays/upcoming') {
      return jsonResponse({
        'enabled': true,
        'items': withEvents
            ? [
                {
                  'personId': 'p-mom',
                  'displayName': 'Kamala Gurung',
                  'displayNameNepali': 'कमला गुरुङ',
                  'date': '2026-12-27',
                  'daysAway': 0,
                  'canMessage': true,
                }
              ]
            : [],
      });
    }
    if (path == '/calendar/events') {
      return jsonResponse(withEvents
          ? [
              {
                'id': 'ev-puja',
                'title': 'Family puja',
                'titleNepali': 'पारिवारिक पूजा',
                'startsAt': '2027-01-02T04:15:00Z',
                'isAllDay': false,
                'audienceScope': 'COMMUNITY',
                'lifecycleState': 'ACTIVE',
                'location': 'Family home',
                'myRsvp': 'INVITED',
                'version': 1,
              },
              {
                'id': 'ev-dinner',
                'title': 'Family dinner',
                'startsAt': '2027-01-05T12:15:00Z',
                'isAllDay': false,
                'audienceScope': 'COMMUNITY',
                'lifecycleState': 'ACTIVE',
                'myRsvp': 'INVITED',
                'version': 1,
              },
            ]
          : []);
    }
    if (path == '/community/posts') {
      final all = [
        {
          'id': 'post-1',
          'moderationStatus': 'PUBLISHED',
          'content': 'Clear winter morning walk above the village.',
          'authorNameEnglish': 'Hari Gurung',
          'authorNameNepali': 'हरि गुरुङ',
          'createdAt': '2026-12-27T02:15:00Z',
          'likesCount': 2,
          'commentsCount': 1,
          'isLiked': false,
        },
        {
          'id': 'post-2',
          'moderationStatus': 'PUBLISHED',
          'content': 'Warm tea in the morning sun.',
          'authorNameEnglish': 'Kamala Gurung',
          'authorNameNepali': 'कमला गुरुङ',
          'createdAt': '2026-12-26T08:00:00Z',
          'likesCount': 4,
          'commentsCount': 0,
          'isLiked': false,
        },
        {
          'id': 'post-3',
          'moderationStatus': 'PUBLISHED',
          'content': 'Older third post should not appear on Home.',
          'authorNameEnglish': 'Suresh Thapa',
          'authorNameNepali': 'सुरेश थापा',
          'createdAt': '2026-12-24T08:00:00Z',
          'likesCount': 1,
          'commentsCount': 0,
          'isLiked': false,
        },
      ];
      final limit = int.tryParse(req.url.queryParameters['limit'] ?? '');
      final available = withPosts ? all.take(postCount).toList() : <Map<String, dynamic>>[];
      final items = limit != null ? available.take(limit).toList() : available;
      final hasMore = postsNextCursor != null || available.length > items.length;
      return jsonResponse({
        'items': items,
        'nextCursor': hasMore ? (postsNextCursor ?? 'cursor-more') : null,
      });
    }
    if (path == '/cultural/content/published') {
      return jsonResponse(withCulture
          ? [
              {
                'id': 'art-1',
                'slug': 'carved-windows',
                'title_nepali': 'काष्ठकलाका झ्यालहरू',
                'title_english': 'Carved wooden windows',
                'content_nepali': 'नेपाली घरका झ्यालहरू काष्ठकलाका सुन्दर नमुना हुन्।',
                'content_english': 'Traditional wooden windows showcase fine craftsmanship.',
                'provenance': 'Community heritage',
                'version': 1,
              }
            ]
          : []);
    }
    if (path == '/cultural/content/questions/this-week') {
      return jsonResponse({
        'question': {
          'id': 'q-1',
          'textNepali': 'त्यसबेला एक ठाउँबाट अर्को ठाउँ कसरी जानुहुन्थ्यो?',
          'textEnglish': 'How did you travel from place to place in those days?',
        },
      });
    }
    if (path == '/elder-answers/elders') {
      return jsonResponse({
        'eldest': false,
        'answeredQuestionIds': [],
        'elders': [
          {
            'personId': 'p-dad',
            'nameEnglish': 'Hari',
            'nameNepali': 'हरि',
          }
        ],
        'others': [],
      });
    }
    if (path == '/genealogy/link-requests') {
      return jsonResponse({'incoming': [], 'outgoing': []});
    }
    if (path == '/notifications/broadcasts' || path == '/notifications') {
      return jsonResponse([]);
    }
    if (path == '/notifications/unread-count') {
      return jsonResponse({'count': 1});
    }
    if (path == '/shraddha/upcoming') {
      return jsonResponse({'enabled': false, 'items': []});
    }
    if (path == '/genealogy/search') {
      return jsonResponse([]);
    }
    if (path == '/chat/reach/p-mom') {
      return jsonResponse({'action': 'MESSAGE'});
    }
    if (path.startsWith('/community/audience')) {
      return jsonResponse({'audience': 'COMMUNITY', 'canChoose': false});
    }
    return jsonResponse({});
  }
}

Widget _wrap(
  Widget child, {
  String lang = 'en',
  bool dark = false,
  double width = 390,
  double textScale = 1.0,
}) {
  return MaterialApp(
    theme: AppTheme.forLanguage(Brightness.light, nepali: lang == 'ne'),
    darkTheme: AppTheme.forLanguage(Brightness.dark, nepali: lang == 'ne'),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    locale: Locale(lang),
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, c) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
      ),
      child: c!,
    ),
    home: child,
  );
}

void main() {
  group('Card of the day rules', () {
    test('stays steady within one Nepal day and rotates on next day', () {
      final morning = DateTime.utc(2026, 12, 27, 2, 0); // 07:45 NPT
      final night = DateTime.utc(2026, 12, 27, 17, 30); // 23:15 NPT
      final first = pickCardOfTheDay(
        now: morning,
        treePeopleCount: 12,
        hasElder: true,
        hasGrow: true,
        hasCulture: true,
      );
      final sameDay = pickCardOfTheDay(
        now: night,
        treePeopleCount: 12,
        hasElder: true,
        hasGrow: true,
        hasCulture: true,
      );
      expect(sameDay, first);

      final seen = <HomeCardOfDayKind>{};
      for (var d = 0; d < 3; d++) {
        seen.add(pickCardOfTheDay(
          now: morning.add(Duration(days: d)),
          treePeopleCount: 12,
          hasElder: true,
          hasGrow: true,
          hasCulture: true,
        )!);
      }
      expect(seen, {
        HomeCardOfDayKind.elder,
        HomeCardOfDayKind.grow,
        HomeCardOfDayKind.culture,
      });
    });

    test('unfinished tree of 3 or fewer people always gets grow', () {
      for (var d = 0; d < 10; d++) {
        expect(
          pickCardOfTheDay(
            now: _now.add(Duration(days: d)),
            treePeopleCount: 3,
            hasElder: true,
            hasGrow: true,
            hasCulture: true,
          ),
          HomeCardOfDayKind.grow,
        );
      }
    });

    test('culture article of the day stays steady within one Nepal day', () {
      final articles = [
        const CultureArticle(
          id: 'a1',
          titleNepali: 'कथा १',
          titleEnglish: 'Story 1',
          contentNepali: 'पा',
          provenance: 'p',
        ),
        const CultureArticle(
          id: 'a2',
          titleNepali: 'कथा २',
          titleEnglish: 'Story 2',
          contentNepali: 'पा',
          provenance: 'p',
        ),
      ];
      final a = pickCultureArticleOfTheDay(articles, DateTime.utc(2026, 12, 27, 2));
      final b = pickCultureArticleOfTheDay(articles, DateTime.utc(2026, 12, 27, 17));
      expect(a?.id, b?.id);
    });
  });

  for (final language in ['en', 'ne']) {
    for (final brightness in Brightness.values) {
      for (final codeJoins in [false, true]) {
        testWidgets('WEEK-60-05 review failure is an admin link only after failure '
            '$language ${brightness.name} codeJoins=$codeJoins', (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(320, 640);
          addTearDown(tester.view.reset);
          final gate = Completer<http.Response>();
          final backend = _FakeBackend()
            ..testCodeJoins = codeJoins
            ..role = 'OWNER'
            ..reviewsRequests = true
            ..reviewGate = gate;
          final api = backend.api();
          addTearDown(api.dispose);
          await api.lastSeen.put('/claims/to-decide?familyId=fam-1', []);
          await tester.pumpWidget(MaterialApp(
            locale: Locale(language),
            supportedLocales: const [Locale('en'), Locale('ne')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: AppTheme.forLanguage(brightness, nepali: language == 'ne'),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)), child: child!),
            home: PersonSearchScreen(apiService: api, now: () => _now),
          ));
          await tester.pumpAndSettle();
          final unavailable = find.byKey(const ValueKey('review-count-unavailable'));
          // A sleeping server is still pending, rather than a failed check.
          expect(unavailable, findsNothing);
          gate.complete(jsonResponse({}, 503));
          await tester.pumpAndSettle();
          expect(unavailable, findsOneWidget);
          expect(find.text(language == 'ne' ? 'अनुरोधहरू जाँच गर्न सकिएन' : 'Could not check requests'), findsOneWidget);
          expect(find.text('0 to review'), findsNothing);
          backend.reviewGate = null;
          await tester.ensureVisible(unavailable);
          await tester.tap(unavailable);
          await tester.pumpAndSettle();
          expect(find.byType(FamilyGroupScreen), findsOneWidget);
          Navigator.of(tester.element(find.byType(FamilyGroupScreen))).pop();
          await tester.pumpAndSettle();
          expect(unavailable, findsNothing);

          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          final memberBackend = _FakeBackend()..role = 'MEMBER'..reviewsRequests = false..failReviews = true;
          final memberApi = memberBackend.api();
          addTearDown(memberApi.dispose);
          await tester.pumpWidget(_wrap(PersonSearchScreen(apiService: memberApi, now: () => _now),
              lang: language, dark: brightness == Brightness.dark, textScale: 2));
          await tester.pumpAndSettle();
          expect(unavailable, findsNothing);
          expect(memberBackend.reviewCalls, 0);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        });
      }
    }
  }

  for (final language in ['en','ne']) {
    for (final status in [200,404,500]) {
      testWidgets('REPORTS-94 actual Home and queue agree ($language $status)', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320,640);
        addTearDown(tester.view.reset);
        final backend=_FakeBackend()..reports94Status=status;
        final api=backend.api();
        addTearDown(api.dispose);
        final total=status==200?8:3;
        final digits=language=='ne'?(total==8?'८':'३'):'$total';
        await tester.pumpWidget(_wrap(PersonSearchScreen(apiService:api,now:()=>_now),
          lang:language,width:320,textScale:2));
        await tester.pumpAndSettle();
        expect(find.text(language=='ne'?'$digits हेर्न बाँकी':'$total to review'),findsOneWidget);
        expect(tester.takeException(),isNull);
        await tester.pumpWidget(_wrap(Scaffold(body:SingleChildScrollView(
          child:ReviewSection(api:api,familyId:'fam-1'))),lang:language,width:320,textScale:2));
        await tester.pumpAndSettle();
        expect(find.text(language=='ne'?'हेर्न बाँकी ($digits)':'To review ($total)'),findsOneWidget);
        expect(find.text(language=='ne'?'रिपोर्ट गरिएका':'Reported'),status==200?findsOneWidget:findsNothing);
        expect(tester.takeException(),isNull);
      });
    }
  }

  group('Approved Home layout (HOME-46)', () {
    testWidgets(
      'block order, big BS date, 2 posts max, inline event reply, no unread row, Our roots last',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 2600);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final backend = _FakeBackend();
        final api = backend.api();
        addTearDown(api.dispose);

        await tester.pumpWidget(_wrap(PersonSearchScreen(apiService: api, now: () => _now)));
        await tester.pumpAndSettle();

        // Header top-right buttons: Search, Bell, Chat in exact order.
        final searchX = tester.getTopLeft(find.byKey(const ValueKey('home-search-button'))).dx;
        final bellX = tester.getTopLeft(find.byTooltip('Notifications')).dx;
        final chatX = tester.getTopLeft(find.byType(MessagesIconButton)).dx;
        expect(searchX, lessThan(bellX));
        expect(bellX, lessThan(chatX));

        // Unread count only at the top chat button; no unread row anywhere.
        expect(find.byKey(const ValueKey('messages-unread-badge')), findsOneWidget);
        expect(find.textContaining('unread chats'), findsNothing);

        // No mid-page search field while not searching.
        expect(find.byKey(const Key('family-search-query')), findsNothing);

        // To review shown for admin with waiting items.
        expect(find.byKey(const ValueKey('home-to-review')), findsOneWidget);
        expect(find.text('2 to review'), findsOneWidget);

        // No separate "Needs your reply" card for events; inline reply in Coming up.
        expect(find.byKey(const ValueKey('home-needs-reply')), findsNothing);
        expect(find.text('Needs your reply'), findsNothing);
        expect(find.byKey(const ValueKey('home-strip-reply-ev-puja')), findsOneWidget);

        // No repeated red Invite buttons in My family row.
        expect(find.byKey(const ValueKey('home-invite-p-sib')), findsNothing);

        // Family news shows newest 2 posts ONLY, with Share pill and NO composer.
        expect(find.byKey(const ValueKey('home-news-share')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-composer')), findsNothing);
        expect(find.byKey(const ValueKey('feed-item-post:post-1')), findsOneWidget);
        expect(find.byKey(const ValueKey('feed-item-post:post-2')), findsOneWidget);
        expect(find.byKey(const ValueKey('feed-item-post:post-3')), findsNothing);
        final seeAll = find.byKey(const ValueKey('home-see-all-news'));
        expect(seeAll, findsOneWidget);
        expect(find.text('See all family news'), findsOneWidget);
        expect(tester.getSize(seeAll).height, greaterThanOrEqualTo(48));
        final post2Bottom =
            tester.getBottomLeft(find.byKey(const ValueKey('feed-item-post:post-2'))).dy;
        final seeAllTop = tester.getTopLeft(seeAll).dy;
        expect(seeAllTop, greaterThanOrEqualTo(post2Bottom));

        // Exactly ONE card of the day and Our roots last.
        expect(find.byKey(const ValueKey('home-card-of-day')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-our-roots')), findsOneWidget);

        final reviewY = tester.getTopLeft(find.byKey(const ValueKey('home-to-review'))).dy;
        final upcomingY = tester.getTopLeft(find.byKey(const ValueKey('home-section-nextInFamily'))).dy;
        final familyY = tester.getTopLeft(find.byKey(const ValueKey('home-section-myFamily'))).dy;
        final newsY = tester.getTopLeft(find.byKey(const ValueKey('home-feed-top'))).dy;
        final cardY = tester.getTopLeft(find.byKey(const ValueKey('home-card-of-day'))).dy;
        final rootsY = tester.getTopLeft(find.byKey(const ValueKey('home-our-roots'))).dy;
        expect(reviewY, lessThan(upcomingY));
        expect(upcomingY, lessThan(familyY));
        expect(familyY, lessThan(newsY));
        expect(newsY, lessThan(seeAllTop));
        expect(seeAllTop, lessThan(cardY));
        expect(cardY, lessThan(rootsY));
      },
    );

    testWidgets('See all family news opens Community tab and hides with 2 or fewer posts',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 2400);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      // 3 posts (more exist): shown and switches to Community tab.
      final many = _FakeBackend()..postCount = 3;
      final apiMany = many.api();
      addTearDown(apiMany.dispose);
      await tester.pumpWidget(_wrap(PersonSearchScreen(
        key: const ValueKey('see-all-many'),
        apiService: apiMany,
        now: () => _now,
      )));
      await tester.pumpAndSettle();
      final seeAll = find.byKey(const ValueKey('home-see-all-news'));
      expect(seeAll, findsOneWidget);
      await tester.tap(seeAll);
      await tester.pumpAndSettle();
      expect(find.byType(CommunityScreen), findsOneWidget);

      // 2 posts: absent.
      final two = _FakeBackend()..postCount = 2;
      final apiTwo = two.api();
      addTearDown(apiTwo.dispose);
      await tester.pumpWidget(_wrap(PersonSearchScreen(
        key: const ValueKey('see-all-two'),
        apiService: apiTwo,
        now: () => _now,
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('feed-item-post:post-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('feed-item-post:post-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-see-all-news')), findsNothing);

      // 1 post: absent.
      final one = _FakeBackend()..postCount = 1;
      final apiOne = one.api();
      addTearDown(apiOne.dispose);
      await tester.pumpWidget(_wrap(PersonSearchScreen(
        key: const ValueKey('see-all-one'),
        apiService: apiOne,
        now: () => _now,
      )));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('home-see-all-news')), findsNothing);

      // Nepali label with >2 posts.
      final ne = _FakeBackend()..postCount = 3;
      final apiNe = ne.api();
      addTearDown(apiNe.dispose);
      await tester.pumpWidget(_wrap(
        PersonSearchScreen(
          key: const ValueKey('see-all-ne'),
          apiService: apiNe,
          now: () => _now,
        ),
        lang: 'ne',
      ));
      await tester.pumpAndSettle();
      expect(find.text('सबै पारिवारिक समाचार हेर्नुहोस्'), findsOneWidget);
    });

    testWidgets('chat at top with unread count and at zero, no unread row',
        (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        // Non-zero unread
        final b1 = _FakeBackend()..unread = 3;
        final api1 = b1.api();
        addTearDown(api1.dispose);
        await tester.pumpWidget(_wrap(PersonSearchScreen(
          key: const ValueKey('chat-nonzero'),
          apiService: api1,
        )));
        await tester.pumpAndSettle();
        expect(find.byType(MessagesIconButton), findsOneWidget);
        expect(find.byKey(const ValueKey('messages-unread-badge')), findsOneWidget);
        expect(tester.getSemantics(find.byType(MessagesIconButton)).label,
            'Messages, 3 unread');
        expect(find.textContaining('unread chats'), findsNothing);

        // Zero unread
        final b0 = _FakeBackend()..unread = 0;
        final api0 = b0.api();
        addTearDown(api0.dispose);
        await tester.pumpWidget(_wrap(PersonSearchScreen(
          key: const ValueKey('chat-zero'),
          apiService: api0,
        )));
        await tester.pumpAndSettle();
        expect(find.byType(MessagesIconButton), findsOneWidget);
        expect(find.byKey(const ValueKey('messages-unread-badge')), findsNothing);
        expect(tester.getSemantics(find.byType(MessagesIconButton)).label,
            'Messages');
        expect(find.textContaining('unread chats'), findsNothing);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('non-admin never calls review queue and sees no To review row',
        (tester) async {
      final backend = _FakeBackend()
        ..role = 'MEMBER'
        ..reviewsRequests = false;
      final api = backend.api();
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(Scaffold(
        body: SingleChildScrollView(
          child: HomeDashboard(
            api: api,
            now: () => _now,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
            treeGapStore: _MemoryGapStore(),
          ),
        ),
      )));
      await tester.pumpAndSettle();
      expect(backend.reviewCalls, 0);
      expect(find.byKey(const ValueKey('home-to-review')), findsNothing);
    });

    testWidgets('new user (<= 3 people, no posts, no events) gets composer and Grow your tree',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 2200);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      final backend = _FakeBackend()
        ..role = 'MEMBER'
        ..reviewsRequests = false
        ..peopleCount = 3
        ..withEvents = false
        ..withPosts = false
        ..withParents = false
        ..withFamily = false;
      final api = backend.api();
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(Scaffold(
        body: SingleChildScrollView(
          child: HomeDashboard(
            api: api,
            now: () => _now,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
            elderQuestionSource: const _FakeElderSource(ElderQuestion(
              id: 'q-1',
              questionEn: 'How did you travel?',
              questionNe: 'कसरी जानुहुन्थ्यो?',
              choices: ElderChoices(elders: [], others: [], eldest: false, answeredQuestionIds: {}),
            )),
            treeGapStore: _MemoryGapStore(),
          ),
        ),
      )));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('home-to-review')), findsNothing);
      expect(find.byKey(const ValueKey('home-upcoming-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-composer')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-card-of-day-grow')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-card-of-day-elder')), findsNothing);
      expect(find.byKey(const ValueKey('home-our-roots')), findsOneWidget);
    });

    testWidgets('shows the Bansaj mark instead of the greeting',
        (tester) async {
      final backend = _FakeBackend()..firstName = 'nisha';
      final api = backend.api();
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(Scaffold(
        body: SingleChildScrollView(
          child: HomeDashboard(
            api: api,
            now: () => _now,
            directory: const [],
            onPerson: (_) {},
            onTree: (_) {},
            onCalendar: () {},
            onNotices: () {},
            onCulture: () {},
            onProfile: () {},
            treeGapStore: _MemoryGapStore(),
          ),
        ),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Bansaj'), findsOneWidget);
      expect(find.byKey(const Key('home-greeting')), findsNothing);
    });

    for (final (lang, dark, width, scale, label) in [
      ('en', false, 390.0, 1.0, 'English light'),
      ('en', true, 390.0, 1.0, 'English dark'),
      ('ne', false, 390.0, 1.0, 'Nepali light'),
      ('ne', true, 390.0, 1.0, 'Nepali dark'),
      ('en', false, 320.0, 2.0, 'English 320px 2x text'),
      ('ne', true, 320.0, 2.0, 'Nepali dark 320px 2x text'),
    ]) {
      testWidgets('renders cleanly without overflow: $label', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 2400);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);

        final backend = _FakeBackend();
        final api = backend.api();
        addTearDown(api.dispose);

        await tester.pumpWidget(_wrap(
          PersonSearchScreen(apiService: api, now: () => _now),
          lang: lang,
          dark: dark,
          width: width,
          textScale: scale,
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('home-date')), findsOneWidget);
        if (lang == 'ne') {
          expect(find.text('आउने कार्यक्रम'), findsOneWidget);
        } else {
          expect(find.text('Coming up'), findsOneWidget);
        }
        final scrollable = find.byWidgetPredicate((w) =>
            w is Scrollable && w.axisDirection == AxisDirection.down);
        if (scrollable.evaluate().isNotEmpty) {
          await tester.scrollUntilVisible(
            find.byKey(const ValueKey('home-our-roots')),
            300,
            scrollable: scrollable.first,
          );
          await tester.pumpAndSettle();
        }
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('home-our-roots')), findsOneWidget);
      });
    }

    testWidgets('HomeToReviewCard hides when empty', (tester) async {
      await tester.pumpWidget(_wrap(Scaffold(
        body: HomeToReviewCard(items: const [], onTap: () {}),
      )));
      expect(find.byKey(const ValueKey('home-to-review')), findsNothing);
    });
  });
}
