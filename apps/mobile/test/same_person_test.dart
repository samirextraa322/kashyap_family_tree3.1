// LEFT-70: adding somebody a search did not find, and "these two may be the
// same person". Every name is made up.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

class _Story {
  _Story({this.member = true, this.outcome = 'SENT', this.fail = false}) {
    api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient(_answer),
    )..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({
            'sub': 'me-account'
          })))}.s');
    addTearDown(api.dispose);
  }

  final bool member, fail;
  final String outcome;
  late final GenealogyApiService api;
  final reports = <Map<String, dynamic>>[];

  static const names = {
    'me': ('मीरा परीक्षण', 'Mira Test'),
    'hari': ('हरिप्रसाद परीक्षण अधिकारी', 'Hariprasad Testadhikari'),
    'copy': ('हरि परीक्षण', 'Hari Test'),
    'far': ('टाढा परीक्षण', 'Far Test'),
    'parent': ('किरण परीक्षण', 'Kiran Test'),
  };

  Map<String, dynamic> summary(String id) => {
        'id': id,
        'primaryNameNepali': names[id]!.$1,
        'primaryNameEnglish': names[id]!.$2,
        'gender': 'MALE',
        'livingStatus': 'LIVING',
        'generation': 3,
        'birthYearBs': 2030,
        'isClaimed': false,
        if (id == 'far') 'nameOnly': true,
      };

  Map<String, dynamic> person(String id) => {
        ...summary(id),
        'parents': [
          if (id != 'parent')
            {
              'personId': 'parent',
              'parentType': 'BIOLOGICAL',
              'person': summary('parent'),
            },
        ],
        'spouses': <Object>[],
        'children': <Object>[],
        'siblings': <Object>[],
      };

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    if (path == '/genealogy/duplicates/reports') {
      reports.add(jsonDecode(request.body) as Map<String, dynamic>);
      if (fail) {
        return jsonResponse(
            {'errorCode': 'PERSON_NOT_FOUND', 'message': 'Person not found'},
            404);
      }
      return jsonResponse({'outcome': outcome});
    }
    if (path == '/genealogy/search') {
      final query = request.url.queryParameters['query'] ?? '';
      final ids = query == 'Navin' || query == 'नवीन'
          ? <String>[]
          : query == 'Far'
              ? ['far']
              : ['hari', 'copy'];
      return jsonResponse({
        'items': [for (final id in ids) summary(id)],
        'total': ids.length,
      });
    }
    if (path.startsWith('/genealogy/people/')) {
      final id = path.split('/').last;
      if (names.containsKey(id)) return jsonResponse(person(id));
    }
    if (path == '/profile/me') {
      return jsonResponse(member ? {'personId': 'me'} : <String, Object>{});
    }
    return jsonResponse({}, 404);
  }
}

Finder _key(String key) => find.byKey(Key(key));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 200,
        scrollable: find.byType(Scrollable).first);
  }
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
  await tester.tap(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.enterText(field, text);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final (language, dark, scale) in [
    ('ne', false, 2.0),
    ('en', true, 2.0),
    ('ne', true, 1.0),
    ('en', false, 1.0),
  ]) {
    final look = '$language ${dark ? 'dark' : 'light'} $scale';
    final ne = language == 'ne';

    Future<void> show(WidgetTester tester, Widget home,
        {double width = 320}) async {
      await pumpSmall(tester, home,
          language: language, dark: dark, scale: scale, width: width);
      await tester.pumpAndSettle();
    }

    testWidgets(
        'LEFT-70 a search with nobody leads to adding through a relative $look',
        (tester) async {
      final story = _Story();
      await show(tester, PersonSearchScreen(apiService: story.api));
      await _tap(tester, _key('home-search-button'));
      final typed = ne ? 'नवीन' : 'Navin';
      await _type(tester, _key('family-search-query'), typed);
      await picture(tester, '1-nobody-$language-${dark ? 'dark' : 'light'}');
      expect(tester.takeException(), isNull);
      await _tap(tester, _key('family-search-add'));
      await picture(tester, '2-whose-$language-${dark ? 'dark' : 'light'}');
      await _type(tester, _key('person-finder'), 'Hari');
      await _tap(tester, _key('person-finder-hari'));
      // The usual sheet, then the usual form with the name already in it.
      await _tap(tester, find.byKey(const ValueKey('add-child')));
      await _tap(tester, find.byKey(const ValueKey('add-no-app')));
      final form = tester.widget<ChangeRequestScreen>(
          find.byType(ChangeRequestScreen));
      expect(form.personId, 'hari');
      expect(form.newName, typed);
      expect(
          find.byWidgetPredicate((w) =>
              w is TextField && w.controller?.text == typed),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('LEFT-70 somebody not in the tree is not offered it $look',
        (tester) async {
      final story = _Story(member: false);
      await show(tester, PersonSearchScreen(apiService: story.api));
      await _tap(tester, _key('home-search-button'));
      await _type(
          tester, _key('family-search-query'), ne ? 'नवीन' : 'Navin');
      expect(_key('family-search-add'), findsNothing);
    });

    Future<void> toConfirm(WidgetTester tester, _Story story,
        {double width = 320}) async {
      await show(tester,
          PersonDetailScreen(personId: 'hari', apiService: story.api),
          width: width);
      await _tap(tester, _key('person-menu'));
      await picture(tester, '3-menu-$language-${dark ? 'dark' : 'light'}');
      await _tap(tester,
          find.text(ne ? 'यो र अर्को एउटै व्यक्ति हुन सक्छ…' : 'May be the same person as…'));
      await _type(tester, _key('person-finder'), 'Hari');
      // The page's own person cannot be chosen.
      expect(
          tester
              .widget<ListTile>(_key('person-finder-hari'))
              .onTap,
          isNull);
      await _tap(tester, _key('person-finder-copy'));
    }

    testWidgets('LEFT-70 both are shown, sent once, and receipted $look',
        (tester) async {
      final story = _Story();
      await toConfirm(tester, story);
      expect(story.reports, isEmpty);
      expect(find.byKey(const ValueKey('same-person-hari')), findsOneWidget);
      await picture(tester, '4-both-$language-${dark ? 'dark' : 'light'}');
      expect(find.text(ne ? 'हरि परीक्षण' : 'Hari Test'), findsWidgets);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(_key('same-person-note'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.enterText(_key('same-person-note'), '  Same house  ');
      await picture(tester, '5-note-$language-${dark ? 'dark' : 'light'}');
      await _tap(tester, _key('same-person-send'));
      await picture(tester, '6-receipt-$language-${dark ? 'dark' : 'light'}');
      expect(story.reports, [
        {'personAId': 'hari', 'personBId': 'copy', 'note': 'Same house'}
      ]);
      expect(
          find.text(ne
              ? 'परिवारका व्यवस्थापकलाई पठाइयो। उहाँले जाँच्नुहुनेछ। अहिले केही बदलिएको छैन।'
              : 'Sent to the family admin, who will check. Nothing has changed yet.'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await _tap(tester, _key('same-person-done'));
      expect(find.byType(PersonDetailScreen), findsOneWidget);
    });

    testWidgets('LEFT-70 an earlier report is said truly $look',
        (tester) async {
      final story = _Story(outcome: 'ALREADY_CHECKED');
      await toConfirm(tester, story);
      await _tap(tester, _key('same-person-send'));
      expect(story.reports.single.containsKey('note'), isFalse);
      expect(
          find.text(ne
              ? 'परिवारका व्यवस्थापकले यी दुईलाई पहिले नै जाँचिसक्नुभएको छ। केही पठाइएन।'
              : 'The family admin has already checked these two. Nothing was sent.'),
          findsOneWidget);
    });

    testWidgets('LEFT-70 a refusal keeps the note and gives no receipt $look',
        (tester) async {
      final story = _Story(fail: true);
      await toConfirm(tester, story);
      await tester.scrollUntilVisible(_key('same-person-note'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.enterText(_key('same-person-note'), 'Same house');
      await _tap(tester, _key('same-person-send'));
      expect(_key('same-person-receipt'), findsNothing);
      expect(find.text('Same house'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('LEFT-70 the two stand side by side where there is room',
      (tester) async {
    final story = _Story();
    await pumpSmall(
        tester, PersonDetailScreen(personId: 'hari', apiService: story.api),
        language: 'en', dark: false, scale: 1, width: 360);
    await tester.pumpAndSettle();
    await _tap(tester, _key('person-menu'));
    await _tap(tester, find.text('May be the same person as…'));
    await _type(tester, _key('person-finder'), 'Hari');
    await _tap(tester, _key('person-finder-copy'));
    final first = tester.getTopLeft(find.byKey(const ValueKey('same-person-hari')));
    final second = tester.getTopLeft(find.byKey(const ValueKey('same-person-copy')));
    expect(first.dy, second.dy);
    expect(first.dx, lessThan(second.dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('LEFT-70 no menu when signed out', (tester) async {
    final story = _Story();
    story.api.setAuthToken(null);
    await pumpSmall(
        tester, PersonDetailScreen(personId: 'hari', apiService: story.api),
        language: 'en', dark: false);
    await tester.pumpAndSettle();
    expect(_key('person-menu'), findsNothing);
  });
}
