// CULTURE-70: Sita, 38, looks for a reason to stay on an ordinary day.
// Fictional answers only. Dates come from BsDay's generated conversion table.
// MISSING: 05 the calendar has no festival/tithi layer or festival-day data.
// MISSING: 10 Our roots has member contributions, no admin editor of gotra/origin.
// MISSING: 11 Official notices has no read/unread state or read tracking.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/household_map_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/official_notices_screen.dart';
import 'package:kashyap_mobile/screens/our_roots_screen.dart';
import 'package:kashyap_mobile/screens/past_events_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/bs_calendar.dart';
import 'package:kashyap_mobile/services/family_book/book_files.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'support/book_families.dart';
import 'support/gallery_api.dart';
import 'support/our_roots_api.dart';
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];
const _notice = '11111111-1111-4111-8111-111111111170';

class _Family extends GalleryFixture {
  _Family({required super.nepali, required bool empty, this.admin = false})
      : super(homeScenario: empty ? GalleryHomeScenario.feedNothingHappening : GalleryHomeScenario.feedNormal);

  final bool admin;

  @override
  Map<String, dynamic> personDetail(String id) {
    final row = super.personDetail(id);
    // No invented vital dates, ritual data or kinship labels in this tour.
    row.remove('birthDateBs');
    row.remove('deathDateBs');
    if (id == GalleryFixture.mePersonId) {
      row['primaryNameEnglish'] = 'Sita Test';
      row['primaryNameNepali'] = 'सीता परीक्षण';
    }
    row['gotra'] = null;
    return row;
  }

  @override
  Map<String, dynamic> get myProfile => {
    ...super.myProfile,
    'roles': ['MEMBER', if (admin) 'CENTRAL_ADMIN'],
    'personalProfile': {
      'fullName': nepali ? 'सीता परीक्षण' : 'Sita Test',
      'nameLanguage': nepali ? 'ne' : 'en',
    },
  };
}

class _OfflineBook extends BookApi {
  _OfflineBook() : super(smallFamily());

  @override
  Future<TreeNode> getTree(String id, {int ancestors = 2, int descendants = 2}) async =>
      throw http.ClientException('Offline');
}

class _Journey extends OurRootsApi {
  _Journey({required bool ne, this.empty = false, bool admin = false})
      : super(fixture: _Family(nepali: ne, empty: empty, admin: admin), scene: empty ? RootsScene.empty : RootsScene.full) {
    this.picture = File('assets/heritage/window.jpg').readAsBytesSync();
    addTearDown(dispose);
  }
  final bool empty;
  final today = BsDay.today()!;
  String get title => fixture.nepali ? 'नमुना पारिवारिक भेटघाट' : 'Sample family gathering';
  Map<String, dynamic> event(BsDay day, [int number = 0]) => {
    'id': 'culture-event-$number', 'title': '$title ${number + 1}',
    'eventType': 'GENERAL_EVENT', 'lifecycleState': 'ACTIVE',
    'solarDate': day.iso, 'startsAt': day.ad!.toIso8601String(),
    'isAllDay': true, 'audienceScope': 'COMMUNITY', 'myRsvp': 'GOING',
  };
  Map<String, dynamic> get notice => {
    'id': _notice, 'title': fixture.nepali ? 'नमुना पुस्तकालय सूचना' : 'Sample library notice',
    'body': fixture.nepali ? 'परिवारका पुराना फोटो लिएर आउनुहोस्।' : 'Bring old family photographs.',
    'createdAt': today.ad!.toIso8601String(),
  };

  @override
  Future<Map<String, dynamic>> getMyProfile() async {
    if (fixture.offline) throw http.ClientException('Offline');
    return fixture.myProfile;
  }

  @override
  Future<PersonDetail> getPerson(String id) async {
    if (fixture.offline) throw http.ClientException('Offline');
    return PersonDetail.fromJson(fixture.personDetail(id));
  }

  @override
  Future<dynamic> requestJsonLarge(String path, {String? boundAccountId}) =>
      requestJson(path, boundAccountId: boundAccountId);

  @override
  Future<dynamic> requestJson(String path, {String method = 'GET', Map<String, dynamic>? data, String? boundAccountId}) async {
    if (fixture.offline) throw http.ClientException('Offline');
    final uri = Uri.parse(path);
    switch (uri.path) {
      case '/auth/mfa/status': return {'enabled': false};
      case '/profile/me': return fixture.myProfile;
      case '/families/mine': return {'families': [], 'canStartFamily': false};
      case '/claims/mine':
      case '/notifications': return {'items': [], 'nextCursor': null};
      case '/genealogy/link-requests':
      case '/link-requests': return {'incoming': [], 'outgoing': []};
      case '/change-requests/to-confirm':
      case '/distant-join/second-yes':
      case '/chat/newly-joined':
      case '/life/shraddha/upcoming': return [];
      case '/life/birthdays/upcoming': return {'enabled': true, 'items': [], 'undatedCount': 0};
      case '/elder-answers/home': return {'items': []};
      case '/elder-answers/topics': return {'items': []};
      case '/cultural/content/questions/this-week': return null;
      case '/calendar/period':
        final date = uri.queryParameters['source'] == 'BS' ? today.iso : today.ad!.toIso8601String().substring(0, 10);
        return {
          'days': [if (!empty && uri.queryParameters['view'] == 'MONTH') {'date': date, 'count': 1}],
          'items': [if (!empty && uri.queryParameters['view'] == 'DAY' && uri.queryParameters['date'] == date) event(today)],
        };
      case '/calendar/events':
        if (empty) return [];
        if (uri.queryParameters['when'] == 'past') {
          return [for (var i = 1; i <= 4; i++) event(BsDay.fromAd(today.ad!.subtract(Duration(days: i)))!, i)];
        }
        return [event(BsDay.fromAd(today.ad!.add(const Duration(days: 2)))!)];
      case '/community/posts':
        final posts = empty ? <Object>[] : fixture.communityPosts;
        return uri.queryParameters.containsKey('limit') ? {'items': posts, 'nextCursor': null} : posts;
      case '/notifications/broadcasts': return empty ? [] : [notice];
      case '/notifications/broadcasts/$_notice': return notice;
      case '/map/households': return {'data': [if (!empty) {'id': 'sample-area', 'title': 'Sample locality', 'district': 'Sample district', 'municipality': 'Sample municipality', 'approxLatitude': 28.2, 'approxLongitude': 84.0, 'totalHouseholds': 3}]};
      case '/map/mine': return null;
      case '/our-roots':
        final raw = Map<String, dynamic>.from(await super.requestJson(path) as Map);
        // Only neutral fictional family testimony; no invented cultural rules.
        raw['topics'] = [for (final topic in ['KULDEVTA', 'VILLAGE', 'PRAVAR', 'CUSTOMS', 'SURNAME']) {
          'topic': topic, 'waiting': <Object>[], 'texts': [if (!empty && topic == 'VILLAGE') {
            'id': 'sample-origin', 'scope': 'BRANCH', 'text': fixture.nepali ? 'नमुना पुरानो घरको सम्झना।' : 'A fictional memory of the old house.',
            'toldBy': 'Sita Test', 'writerEnglish': 'Sita Test', 'writerNepali': 'सीता परीक्षण',
            'writtenAt': today.ad!.toIso8601String(), 'mine': false,
          }],
        }];
        return raw;
      case '/cultural/content/published':
        final rows = await super.requestJson(path) as List;
        return [for (final row in rows) {...Map<String, dynamic>.from(row as Map),
          'published_at': today.ad!.toIso8601String(),
          'content_english': List.filled(18, 'A fictional memory of the old house and its photographs.').join('\n\n'),
          'content_nepali': List.filled(18, 'नमुना पुरानो घर र फोटोको सम्झना।').join('\n\n'),
        }];
    }
    if (uri.path.endsWith('/memorial')) {
      return {
      'personId': GalleryFixture.bishnuPersonId, 'livingStatus': 'DECEASED',
      'deathDateAd': null, 'deathDateBs': null, 'deathTithi': null,
      'biography': fixture.nepali ? 'नमुना पारिवारिक सम्झना।' : 'A fictional family memory.',
      'createdAt': today.ad!.toIso8601String(),
    };
    }
    if (uri.path.endsWith('/photos')) return {'items': [], 'nextBefore': null};
    return super.requestJson(path, method: method, data: data, boundAccountId: boundAccountId);
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    // The last one that goes up and down, not the book's own pages.
    await tester.drag(find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical).last,
      const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) { await tester.pump(const Duration(milliseconds: 100)); }
}
Future<void> _key(WidgetTester tester, String key) => _tap(tester, find.byKey(ValueKey(key)));
Future<void> _end(WidgetTester tester) async {
  final scroll = find.byWidgetPredicate((widget) => widget is Scrollable &&
      (widget.axisDirection == AxisDirection.down || widget.axisDirection == AxisDirection.up)).last;
  for (var i = 0; i < 35; i++) {
    final state = tester.state<ScrollableState>(scroll);
    if (state.position.pixels >= state.position.maxScrollExtent) break;
    await tester.drag(scroll, const Offset(0, -420), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    final ne = look.language == 'ne';
    _Journey story({bool empty = false}) => _Journey(ne: ne, empty: empty);
    Future<void> show(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }
    Future<void> snap(WidgetTester tester, String step) async {
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }
    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    }
    Future<void> calendar(WidgetTester tester, _Journey s) => show(tester, NepaliCalendarScreen(api: s));

    testWidgets('CULTURE-70 01 quiet Home ${look.name}', (tester) async {
      final s = story(empty: true);
      await show(tester, PersonSearchScreen(apiService: s));
      expect(find.byType(PersonSearchScreen), findsOneWidget);
      await snap(tester, '01-home-quiet');
      await close(tester);
    });
    testWidgets('CULTURE-70 02 busy Home to end ${look.name}', (tester) async {
      await show(tester, PersonSearchScreen(apiService: story()));
      await snap(tester, '02-home-busy');
      await _end(tester);
      await snap(tester, '02-home-busy-end');
      await close(tester);
    });
    testWidgets('CULTURE-70 03 calendar this month ${look.name}', (tester) async {
      final s = story();
      await calendar(tester, s);
      expect(find.byKey(ValueKey('bs-calendar-day-${s.today.iso}')), findsOneWidget);
      await snap(tester, '03-calendar-month');
      await close(tester);
    });
    testWidgets('CULTURE-70 04 another month and Today ${look.name}', (tester) async {
      final s = story();
      await calendar(tester, s);
      await _tap(tester, find.byTooltip(ne ? 'अर्को महिना' : 'Next month'));
      await snap(tester, '04-calendar-next-month');
      await _tap(tester, find.text(ne ? 'आज' : 'Today'));
      expect(find.byKey(ValueKey('bs-calendar-day-${s.today.iso}')), findsOneWidget);
      await snap(tester, '04-calendar-today');
      await close(tester);
    });
    testWidgets('CULTURE-70 05 family event MISSING festival layer ${look.name}', (tester) async {
      final s = story();
      await calendar(tester, s);
      await _end(tester);
      expect(find.text('${s.title} 1'), findsOneWidget);
      await snap(tester, '05-day-family-event-missing-festival');
      await close(tester);
    });
    testWidgets('CULTURE-70 06 day with nothing ${look.name}', (tester) async {
      final s = story(empty: true);
      await calendar(tester, s);
      await _end(tester);
      expect(find.text(ne ? 'यस दिन कुनै पारिवारिक कार्यक्रम छैन।' : 'No family events for this day.'), findsOneWidget);
      await snap(tester, '06-day-empty');
      await close(tester);
    });
    testWidgets('CULTURE-70 07 past events none and several ${look.name}', (tester) async {
      for (final empty in [true, false]) {
        await show(tester, PastEventsScreen(api: story(empty: empty)));
        if (empty) {
          expect(find.text(ne ? 'अहिलेसम्म कुनै कार्यक्रम बितेको छैन।' : 'No past events yet.'), findsOneWidget);
        } else {
          expect(find.byKey(const ValueKey('past-event-culture-event-1')), findsOneWidget);
        }
        await snap(tester, '07-past-${empty ? 'empty' : 'several'}');
        await close(tester);
      }
    });
    testWidgets('CULTURE-70 08 culture list empty and filled ${look.name}', (tester) async {
      for (final empty in [true, false]) {
        await show(tester, CulturalContentScreen(apiService: story(empty: empty)));
        expect(find.byKey(const ValueKey('culture-learn-gotra')), empty ? findsNothing : findsOneWidget);
        if (empty) {
          expect(find.text(ne
            ? 'परिवारको संस्कृति र इतिहासका लेख यहाँ आउनेछन्। अहिले कुनै लेख छैन।'
            : 'Stories about your family’s culture and history will appear here. There are none yet.'), findsOneWidget);
        }
        await snap(tester, '08-culture-${empty ? 'empty' : 'filled'}');
        await close(tester);
      }
    });
    testWidgets('CULTURE-70 09 article photo to end ${look.name}', (tester) async {
      await show(tester, CulturalContentScreen(apiService: story()));
      await _key(tester, 'culture-learn-gotra');
      expect(find.byType(HomeCultureArticleSheet), findsOneWidget);
      await snap(tester, '09-article-photo');
      await _end(tester);
      await snap(tester, '09-article-end');
      await close(tester);
    });
    testWidgets('CULTURE-70 10 roots MISSING admin editing ${look.name}', (tester) async {
      for (final empty in [true, false]) {
        await show(tester, OurRootsScreen(api: story(empty: empty)));
        expect(find.byKey(const Key('roots-gotra')), findsOneWidget);
        await snap(tester, '10-roots-${empty ? 'empty' : 'filled'}');
        await close(tester);
      }
      // The admin's available action is the same governed contribution form.
      await show(tester, OurRootsScreen(api: _Journey(ne: ne, empty: true, admin: true)));
      await _key(tester, 'roots-write-VILLAGE');
      await tester.enterText(find.byKey(const Key('roots-text')), ne ? 'नमुना पुरानो घरको सम्झना।' : 'A fictional memory of the old house.');
      tester.testTextInput.hide();
      await snap(tester, '10-roots-admin-contribution-missing-editor');
      await close(tester);
    });
    testWidgets('CULTURE-70 11 notices MISSING read unread ${look.name}', (tester) async {
      final empty = story(empty: true);
      await show(tester, OfficialNoticesScreen(apiService: empty));
      expect(find.text(ne ? 'अहिले कुनै सूचना छैन।' : 'No official notices available.'), findsOneWidget);
      await snap(tester, '11-notices-empty');
      await close(tester);
      final s = story();
      await show(tester, OfficialNoticesScreen(apiService: s));
      await snap(tester, '11-notices-list-missing-unread');
      await _tap(tester, find.text(s.notice['title'] as String));
      expect(find.text(s.notice['body'] as String), findsOneWidget);
      await snap(tester, '11-notice-open-missing-read-state');
      await close(tester);
    });
    testWidgets('CULTURE-70 12 book first dense page and sharing ${look.name}', (tester) async {
      const channel = MethodChannel('test/culture70-book');
      final dir = Directory.systemTemp.createTempSync('culture70-book');
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'newFile') return '${dir.path}/book.pdf';
        if (call.method == 'share') expect(File('${dir.path}/book.pdf').readAsBytesSync().take(5), [37, 80, 68, 70, 45]);
        return null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
        dir.deleteSync(recursive: true);
      });
      final api = BookApi(largeFamily());
      addTearDown(api.dispose);
      await show(tester, FamilyBookScreen(apiService: api, focusId: 'p0', files: const BookFiles(channel), loaderPause: Duration.zero,
        renderPage: (_) async => (Uint8List(4 * 4 * 4), 4, 4)));
      await tester.ensureVisible(find.byKey(const ValueKey('book-preview')));
      await tester.pumpAndSettle();
      await snap(tester, '12-book-first-page');
      // Page 2 is the summary; page 3 begins the actual family entries.
      for (var i = 0; i < 2; i++) {
        await tester.drag(find.byKey(const ValueKey('book-preview')), const Offset(-270, 0));
        await tester.pumpAndSettle();
      }
      await snap(tester, '12-book-many-people');
      await _key(tester, 'book-share');
      await tester.runAsync(() async {
        for (var i = 0; i < 400 && !calls.contains('share'); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump(const Duration(milliseconds: 25));
        }
      });
      await tester.pumpAndSettle();
      expect(calls, containsAllInOrder(['newFile', 'share']));
      await snap(tester, '12-book-shared');
      await close(tester);
    });
    testWidgets('CULTURE-70 13 household map empty and filled ${look.name}', (tester) async {
      for (final empty in [true, false]) {
        await show(tester, HouseholdMapScreen(apiService: story(empty: empty)));
        expect(find.text('Sample locality'), empty ? findsNothing : findsOneWidget);
        await snap(tester, '13-map-${empty ? 'empty' : 'filled'}');
        await close(tester);
      }
    });
    testWidgets('CULTURE-70 14 deceased relative today ${look.name}', (tester) async {
      await show(tester, PersonDetailScreen(personId: GalleryFixture.bishnuPersonId, apiService: story()));
      await snap(tester, '14-deceased-person');
      await _key(tester, 'person-action-memorial');
      await snap(tester, '14-memorial');
      await close(tester);
    });
    testWidgets('CULTURE-70 15 my family ${look.name}', (tester) async {
      await show(tester, MyFamilyScreen(api: story()));
      await snap(tester, '15-my-family');
      await _end(tester);
      await snap(tester, '15-my-family-end');
      await close(tester);
    });
    testWidgets('CULTURE-70 16 no internet calendar article book ${look.name}', (tester) async {
      final s = story()..fixture.offline = true;
      await calendar(tester, s);
      await _end(tester);
      expect(find.text(ne ? 'कार्यक्रम लोड गर्न सकिएन।' : 'Could not load family events.'), findsOneWidget);
      await snap(tester, '16-calendar-offline');
      await close(tester);
      final article = story();
      await show(tester, CulturalContentScreen(apiService: article));
      // Load the list online, then lose internet before opening the photo.
      article.fixture.offline = true;
      await _key(tester, 'culture-learn-gotra');
      await snap(tester, '16-article-offline');
      await _end(tester);
      await snap(tester, '16-article-offline-end');
      await close(tester);
      final book = _OfflineBook();
      addTearDown(book.dispose);
      await show(tester, FamilyBookScreen(apiService: book, focusId: 'm', loaderPause: Duration.zero));
      expect(find.byKey(const ValueKey('book-preview')), findsNothing);
      await snap(tester, '16-book-offline');
      await close(tester);
    });
  }
}
