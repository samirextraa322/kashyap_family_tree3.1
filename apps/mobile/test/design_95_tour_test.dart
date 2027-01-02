// DESIGN-95: every main page as most people hold it (412x915, text 1.0), with a
// well-filled made-up family, and the empty pages of a new family of three.
// Everyone and the server are made up. Run with
// --dart-define=UI_SNAPSHOT_DIR=… for the pictures; DESIGN95_SCALE and
// DESIGN95_SMALL=true draw them at 320x640 with large words instead.
// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/my_requests_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/qr_show_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/gallery_api.dart';
import 'support/pictures.dart' show loadFonts, picture;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

const _scale = String.fromEnvironment('DESIGN95_SCALE', defaultValue: '1.0');
const _small = bool.fromEnvironment('DESIGN95_SMALL');

/// About forty made-up people around Maya.
const _more = <(String, String, String, bool)>[
  // id, Nepali first name, English first name, female
  ('hajurba', 'देवराज', 'Devraj', false), ('hajurama', 'लक्ष्मी', 'Laxmi', true),
  ('kaka', 'गोपाल', 'Gopal', false), ('kaki', 'सरला', 'Sarala', true),
  ('thulo', 'माधव', 'Madhav', false), ('phupu', 'शान्ता', 'Shanta', true),
  ('dai', 'सुरेश', 'Suresh', false), ('bhauju', 'रेखा', 'Rekha', true),
  ('bhai', 'विवेक', 'Bibek', false), ('bahini', 'अस्मिता', 'Asmita', true),
  ('c1', 'प्रकाश', 'Prakash', false), ('c2', 'सुनिता', 'Sunita', true),
  ('c3', 'दीपक', 'Deepak', false), ('c4', 'पूजा', 'Puja', true),
  ('c5', 'नवीन', 'Nabin', false), ('c6', 'सरिता', 'Sarita', true),
  ('c7', 'रमेश', 'Ramesh', false), ('c8', 'मीना', 'Mina', true),
  ('n1', 'आरव', 'Aarav', false), ('n2', 'आन्या', 'Aanya', true),
  ('n3', 'ईशान', 'Ishan', false), ('n4', 'सान्वी', 'Sanvi', true),
  ('n5', 'कृति', 'Kriti', true), ('n6', 'अर्जुन', 'Arjun', false),
  ('m1', 'हेम', 'Hem', false), ('m2', 'विमला', 'Bimala', true),
  ('m3', 'तारा', 'Tara', true), ('m4', 'भीम', 'Bhim', false),
];

const _withPhoto = {'p-maya', 'p-hari', 'p-sita', 'p-anil', 'p-krishna', 'p-dai'};

class _Fixture extends GalleryFixture {
  _Fixture({required super.nepali, required this.empty})
      : super(
            homeScenario: empty
                ? GalleryHomeScenario.feedNewUser
                : GalleryHomeScenario.feedNormal);
  final bool empty;

  String p(String en, String ne) => nepali ? ne : en;

  late final Map<String, Map<String, dynamic>> everyone = () {
    final all = <String, Map<String, dynamic>>{
      for (final e in super.peopleSummaries.entries)
        e.key: <String, dynamic>{...e.value}
    };
    for (final (id, ne, en, female) in _more) {
      all['p-$id'] = {
        'id': 'p-$id',
        'primaryNameNepali': '$ne अधिकारी',
        'primaryNameEnglish': '$en Adhikari',
        'gender': female ? 'FEMALE' : 'MALE',
        'livingStatus': id.startsWith('hajur') ? 'DECEASED' : 'LIVING',
        'generation': 4,
        'branchId': 'br-bhaktapur',
        'branchName': p('Bhaktapur branch', 'भक्तपुर शाखा'),
        'isClaimed': !female,
        'version': 1,
      };
    }
    for (final id in _withPhoto) {
      all[id]?['photoVersion'] = '1';
    }
    return all;
  }();

  Map<String, dynamic> node(String id,
      {List<Map<String, dynamic>> up = const [],
      List<Map<String, dynamic>> mates = const [],
      List<Map<String, dynamic>> kids = const []}) {
    final who = everyone['p-$id']!;
    return {
      'id': who['id'],
      'nameNepali': who['primaryNameNepali'],
      'nameEnglish': who['primaryNameEnglish'],
      'gender': who['gender'],
      'generation': who['generation'],
      'livingStatus': who['livingStatus'],
      'isClaimed': who['isClaimed'] == true,
      'photoVersion': who['photoVersion'],
      'spouses': mates,
      'children': kids,
      'ancestors': up,
      'hasMoreAncestors': false,
      'hasMoreDescendants': false,
    };
  }

  Map<String, dynamic> tree() => node('maya', up: [
        node('hari', up: [
          node('bishnu', up: [node('hajurba'), node('hajurama')], kids: [
            node('kaka', mates: [node('kaki')], kids: [node('c1'), node('c2')]),
            node('phupu', kids: [node('c3'), node('c4')]),
            node('thulo', kids: [node('c5'), node('c6')]),
          ]),
          node('devi'),
        ], kids: [
          node('dai', mates: [node('bhauju')], kids: [node('n1'), node('n2')]),
          node('bhai', kids: [node('n3')]),
          node('bahini'),
        ]),
        node('sita', up: [node('ram'), node('gita')], kids: [
          node('m2', kids: [node('c7'), node('c8')]),
        ]),
      ], mates: [
        node('anil')
      ], kids: [
        node('nisha'),
        node('rohan'),
      ]);

  @override
  Map<String, dynamic> get myProfile =>
      <String, dynamic>{...super.myProfile, 'personId': GalleryFixture.mePersonId,
        'person': <String, dynamic>{...personDetail(GalleryFixture.mePersonId), 'photoVersion': '1'}};

  @override
  Map<String, dynamic> get birthdaysResponse => empty
      ? const {'enabled': true, 'items': <Map<String, dynamic>>[]}
      : super.birthdaysResponse;

  List<Map<String, dynamic>> get events => empty
      ? const []
      : [
          ...allEvents,
          <String, dynamic>{
            ...gatheringEvent,
            'id': 'evt-bhoj',
            'title': p('Bibek’s send-off feast', 'विवेकको बिदाइ भोज'),
            'startsAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 40))
                .toIso8601String(),
            'solarDate': null,
            'location': p('Pokhara', 'पोखरा'),
            'myRsvp': null,
          },
        ];

  @override
  List<Map<String, dynamic>> get calendarEvents =>
      empty ? const [] : events.sublist(1);

  @override
  List<Map<String, dynamic>> get communityPosts {
    if (empty) return const [];
    final base = super.communityPosts;
    const more = [
      ('Dai’s new house', 'दाइको नयाँ घर', 'We moved into the new house in Lalitpur this week. Do come by for tea.', 'यो हप्ता हामी ललितपुरको नयाँ घरमा सर्‍यौँ। चिया खान आउनुहोला।', 'Suresh', 'सुरेश'),
      ('Asmita passed her exam', 'अस्मिताको परीक्षा उत्तीर्ण', 'Congratulations to our Asmita. Everyone at home is very happy.', 'हाम्री अस्मितालाई बधाई। घरमा सबै धेरै खुसी छन्।', 'Rekha', 'रेखा'),
      ('Seedlings for the garden', 'बगैँचाका बिरुवा', 'I have extra marigold and basil seedlings. Take some on Saturday.', 'मसँग बढी सयपत्री र तुलसीका बिरुवा छन्। शनिबार लैजानुहोस्।', 'Laxmi', 'लक्ष्मी'),
      ('Bus from Pokhara', 'पोखराबाट बस', 'The morning bus leaves at seven. Tell me if you need a seat.', 'बिहानको बस सात बजे छुट्छ। सिट चाहिए भन्नुहोला।', 'Gopal', 'गोपाल'),
      ('Old recipe book', 'पुरानो पकवान किताब', 'Found mother’s recipe notes while cleaning. I will scan them.', 'सफा गर्दा आमाको पकवानको टिपोट भेटियो। स्क्यान गरेर राख्छु।', 'Shanta', 'शान्ता'),
    ];
    return [
      ...base,
      for (final (i, m) in more.indexed)
        <String, dynamic>{
          ...base[1],
          'id': 'post-${i + 4}',
          'title': p(m.$1, m.$2),
          'content': p(m.$3, m.$4),
          'authorNameEnglish': '${m.$5} Adhikari',
          'authorNameNepali': '${m.$6} अधिकारी',
          'createdAt': DateTime.now()
              .toUtc()
              .subtract(Duration(days: 4 + i))
              .toIso8601String(),
          'likesCount': 3 + i,
          'commentsCount': i,
        },
    ];
  }

  @override
  List<Map<String, dynamic>> get conversations {
    if (empty) return const [];
    final base = super.conversations;
    return [
      ...base,
      for (final (i, who) in const [
        ('Bibek', 'विवेक', 'Did the photos reach you?', 'फोटोहरू आइपुगे?'),
        ('Asmita', 'अस्मिता', 'Thank you so much!', 'धेरै धन्यवाद!'),
      ].indexed)
        <String, dynamic>{
          ...base[1],
          'id': '4444444$i-4444-4444-8444-444444444444',
          'partnerNameEnglish': '${who.$1} Adhikari',
          'partnerNameNepali': '${who.$2} अधिकारी',
          'description': p(who.$3, who.$4),
          'unreadCount': i == 0 ? 4 : 0,
          'updatedAt': DateTime.now()
              .toUtc()
              .subtract(Duration(days: 2 + i))
              .toIso8601String(),
        },
    ];
  }

  @override
  List<Map<String, dynamic>> get notifications =>
      empty ? const [] : super.notifications;
}

class _World {
  _World(this.nepali, {required this.empty});
  final bool nepali, empty;
  late final fixture = _Fixture(nepali: nepali, empty: empty);
  final unanswered = <String>{};

  Map<String, String> get _admin => {
        'personId': GalleryFixture.mePersonId,
        'nameNepali': 'माया अधिकारी',
        'nameEnglish': 'Maya Adhikari',
        'role': 'ADMIN'
      };

  Map<String, dynamic> get _family => {
        'familyId': 'fam-1',
        'nameNepali': 'अधिकारी परिवार',
        'nameEnglish': 'Adhikari Family',
        'originPlace': nepali ? 'कास्की' : 'Kaski',
        'role': 'ADMIN',
        'isActive': true,
        'personId': GalleryFixture.mePersonId,
        'memberCount': empty ? 1 : 24,
        'peopleCount': empty ? 3 : 40,
        'canEdit': true,
        'canManageAdmins': true,
        'admins': [_admin],
      };

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final parts = request.url.pathSegments;
    if (path == '/auth/mfa/status') {
      return jsonResponse(
          {'required': false, 'verified': false, 'enrolled': false});
    }
    if (path == '/capabilities') {
      return jsonResponse({
        'familyCodes': true,
        'familiesStart': true,
        'familyCodeJoin': true,
        'qrJoin': true,
        'communityReels': false,
        'chatCalls': false,
        'bsConversionApproved': true,
      });
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'canStartFamily': false,
        'families': [_family]
      });
    }
    if (path == '/families/fam-1') return jsonResponse(_family);
    if (path == '/qr-join/codes') {
      return jsonResponse({
        'id': 'qr-1',
        'link': 'https://example.invalid/join#made-up-code-for-a-picture',
        'expiresInSeconds': 300
      });
    }
    if (path.startsWith('/qr-join/codes/')) {
      return jsonResponse({'status': 'OPEN'});
    }
    if (path == '/qr-join/joins') return jsonResponse({'joins': []});
    if (path == '/qr-join/me') return jsonResponse({});
    if (path == '/claims/to-decide' ||
        path == '/change-requests/to-decide' ||
        path == '/change-requests/to-confirm' ||
        path == '/claims/alone-decisions') {
      return jsonResponse([]);
    }
    if (path == '/change-requests/my-waiting') {
      return jsonResponse({'items': []});
    }
    if (path.endsWith('/join-requests') || path.contains('/admin/families/')) {
      return jsonResponse({'items': []});
    }
    if (path.startsWith('/genealogy/people/')) {
      final id = parts[2];
      if (parts.last == 'photo') {
        final n = id.hashCode % 3;
        return http.Response.bytes(
            File('assets/heritage/${[
              'window.jpg',
              'temple.jpg',
              'family.jpg'
            ][n]}')
                .readAsBytesSync(),
            200);
      }
      if (parts.last == 'tree') {
        if (empty) {
          return jsonResponse(fixture.node('maya',
              up: [fixture.node('hari'), fixture.node('sita')]));
        }
        return jsonResponse(fixture.tree());
      }
      if (parts.length == 3) {
        final detail = fixture.personDetail(id);
        return jsonResponse({
          ...detail,
          ...?fixture.everyone[id],
        });
      }
    }
    if (path == '/genealogy/search') {
      final query = (request.url.queryParameters['query'] ?? '').toLowerCase();
      final all = empty
          ? ['p-maya', 'p-hari', 'p-sita'].map((i) => fixture.everyone[i]!)
          : fixture.everyone.values;
      final items = all
          .where((p) =>
              '${p['primaryNameEnglish']} ${p['primaryNameNepali']}'
                  .toLowerCase()
                  .contains(query))
          .toList();
      return jsonResponse(
          {'items': items, 'total': items.length, 'page': 1, 'limit': 20});
    }
    if (path == '/calendar/events') return jsonResponse(fixture.calendarEvents);
    if (path == '/calendar/browse') {
      return jsonResponse({'items': fixture.events, 'nextBefore': null});
    }
    if (empty) {
      if (path == '/calendar/period') {
        return jsonResponse({
          'items': [],
          'nextBefore': null,
          'days': [],
          'undatedCount': 0,
          'period': {'label': '', 'source': 'BS', 'view': 'MONTH', 'date': ''}
        });
      }
      if (path == '/cultural/content/published' ||
          path == '/notifications/broadcasts') {
        return jsonResponse([]);
      }
    }
    final known = await GalleryApi.answer(fixture, request);
    if (known.statusCode == 404) unanswered.add('${request.method} $path');
    return known;
  }
}

class _Api extends GenealogyApiService {
  _Api(this.world)
      : super(
            sessionStore: GallerySessionStore(),
            chatOutboxStore: GalleryChatOutboxStore(),
            client: MockClient(world.answer)) {
    setAuthToken(galleryToken(GalleryFixture.meUserId));
  }
  final _World world;

  @override
  Future<ChatConnection> openChatConnection() async =>
      GalleryChatConnection(world.fixture.messagesFor);
}

class _Walk {
  _Walk(this.tester, this.tag);
  final WidgetTester tester;
  final String tag;

  Future<void> settle() async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> snap(String name) async {
    await settle();
    await tester.runAsync(() async {
      for (final element in find.byType(Image).evaluate().toList()) {
        await precacheImage((element.widget as Image).image, element,
            onError: (_, __) {});
      }
    });
    await settle();
    await picture(tester, '$tag-$name');
    final error = tester.takeException();
    if (error != null) debugPrint('D95 $tag $name EXCEPTION $error');
  }

  bool has(Finder f) => f.evaluate().isNotEmpty;

  Future<void> tap(Finder f) async {
    if (!has(f)) {
      debugPrint('D95 $tag MISSING $f');
      return;
    }
    await tester.tap(f.first, warnIfMissed: false);
    await settle();
  }

  Future<void> key(String value) => tap(find.byKey(Key(value)));

  Future<void> scroll(double by) async {
    final page = find.byWidgetPredicate((w) =>
        w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical);
    if (!has(page)) return;
    await tester.drag(page.hitTestable().first, Offset(0, -by),
        warnIfMissed: false);
    await settle();
  }

  NavigatorState get nav =>
      tester.state<NavigatorState>(find.byType(Navigator).first);

  Future<void> open(String name, Widget Function() page,
      {Future<void> Function()? then}) async {
    nav.push(MaterialPageRoute<void>(builder: (_) => page()));
    await snap(name);
    if (then != null) await then();
    nav.popUntil((route) => route.isFirst);
    await settle();
  }
}

Future<void> _tour(WidgetTester tester,
    {required String tag,
    required String language,
    required bool dark,
    bool empty = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize =
      _small ? const Size(320, 640) : const Size(412, 915);
  tester.view.padding = const FakeViewPadding(top: 32, bottom: 16);
  tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 16);
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = double.parse(_scale);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  debugDisableShadows = false;
  final world = _World(language == 'ne', empty: empty);
  final api = _Api(world);
  addTearDown(api.dispose);
  await tester.pumpWidget(RepaintBoundary(
      key: const Key('picture-capture'),
      child: KashyapApp(
          apiService: api,
          initialLocale: Locale(language),
          initialThemeMode: dark ? ThemeMode.dark : ThemeMode.light,
          saveLanguage: (_) async {},
          saveTheme: (_) async {})));
  final w = _Walk(tester, tag);
  await w.settle();
  final ne = language == 'ne';
  Finder tabKey(String tab) => find.byKey(ValueKey('tab-$tab'));

  await w.snap('01-home');
  if (!empty) {
    await w.scroll(600);
    await w.snap('02-home-scrolled');
    await w.scroll(650);
    await w.snap('03-home-lower');
  }
  await w.tap(tabKey('events'));
  await w.snap('04-events');
  if (!empty) {
    await w.tap(find.byKey(const ValueKey('events-view-switch')).hitTestable().evaluate().isEmpty
        ? find.byKey(const ValueKey('events-view-switch'))
        : find.descendant(
            of: find.byKey(const ValueKey('events-view-switch')),
            matching: find.byType(Text)).last);
    await w.snap('05-events-month');
  }
  await w.tap(tabKey('community'));
  await w.snap('10-community');
  await w.tap(tabKey('home'));
  await w.tap(find.byKey(const ValueKey('appbar-messages-button')));
  await w.snap('14-chats');
  if (!empty) {
    await w.tap(find.textContaining(ne ? 'पारिवारिक भेटघाट' : 'Family gathering'));
    await w.snap('15-chat');
  }
  w.nav.popUntil((route) => route.isFirst);
  await w.settle();

  if (!empty) {
    await w.open('06-event', () => CalendarEventDetailScreen(
        api: api, eventId: GalleryFixture.gatheringEventId));
    await w.tap(tabKey('events'));
    await w.key('events-add');
    await w.snap('07-event-new');
    await w.scroll(500);
    await w.snap('07b-event-new-lower');
    w.nav.popUntil((route) => route.isFirst);
    await w.settle();

    await w.tap(tabKey('tree'));
    await w.snap('08-tree');
    final zoomOut = find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.minus);
    for (var i = 0; i < 4 && w.has(zoomOut); i++) {
      await w.tap(zoomOut);
    }
    await w.snap('08b-tree-out');
    await w.tap(tabKey('home'));
    await w.open('09-person',
        () => PersonDetailScreen(personId: 'p-hari', apiService: api),
        then: () async {
      await w.scroll(600);
      await w.snap('09b-person-lower');
    });
    await w.open(
        '11-comments',
        () => CommunityCommentsScreen(
            api: api, post: world.fixture.communityPosts.first));
    await w.tap(tabKey('community'));
    await w.key('community-write');
    await w.snap('12-write-sheet');
    await w.key('community-write-post');
    await w.snap('13-write-post');
    w.nav.popUntil((route) => route.isFirst);
    await w.settle();

    await w.tap(tabKey('profile'));
    await w.snap('16-profile');
    await w.scroll(600);
    await w.snap('16b-profile-lower');
    await w.open('17-settings', () => SettingsScreen(api: api), then: () async {
      await w.scroll(700);
      await w.snap('17b-settings-lower');
    });
    await w.open('18-notices', () => NotificationInboxScreen(apiService: api));
    await w.tap(tabKey('home'));
    await w.key('home-search-button');
    await w.snap('19-search');
    final box = find.byKey(const Key('family-search-query'));
    if (w.has(box)) {
      await tester.enterText(
          find.descendant(of: box, matching: find.byType(EditableText)).evaluate().isEmpty
              ? box
              : find.descendant(of: box, matching: find.byType(EditableText)),
          ne ? 'अधि' : 'Adh');
      await tester.pump(const Duration(seconds: 1));
      await w.snap('19b-search-results');
    }
    w.nav.popUntil((route) => route.isFirst);
    await w.settle();
    await w.tap(tabKey('home'));
    await w.open('20-my-family', () => MyFamilyScreen(api: api, canInvite: true));
    await w.open('21-my-requests', () => MyRequestsScreen(api: api));
    await w.open('22-articles', () => CulturalContentScreen(apiService: api),
        then: () async {
      await w.tap(find.byKey(const ValueKey('culture-cult-1')));
      await w.snap('23-article');
    });
    await w.open('24-family', () => FamilyGroupScreen(api: api),
        then: () async {
      await w.scroll(600);
      await w.snap('24b-family-lower');
    });
    await w.open('25-qr',
        () => QrShowScreen(api: api, personId: 'p-nisha', name: ne ? 'निशा अधिकारी' : 'Nisha Adhikari'));
  }

  debugPrint('D95 $tag unanswered: ${world.unanswered.join(', ')}');
  debugDisableShadows = true;
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 6));
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  testWidgets('DESIGN-95: Nepali, light', (tester) async {
    await _tour(tester, tag: 'ne', language: 'ne', dark: false);
  });
  testWidgets('DESIGN-95: English, dark', (tester) async {
    await _tour(tester, tag: 'en', language: 'en', dark: true);
  });
  testWidgets('DESIGN-95: a new family of three, Nepali', (tester) async {
    await _tour(tester, tag: 'new-ne', language: 'ne', dark: false, empty: true);
  });
  testWidgets('DESIGN-95: a new family of three, English dark', (tester) async {
    await _tour(tester, tag: 'new-en', language: 'en', dark: true, empty: true);
  });
}
