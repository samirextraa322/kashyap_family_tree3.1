// PEOPLE-65 regressions. Manager runs these and old-code proof; no Flutter run here.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, pumpSmall;
import 'tree_cards_test.dart' show Family;

import 'package:kashyap_mobile/widgets/add_relative.dart';

class _Journey {
  _Journey() {
    family
      ..add('bikram', 'बिक्रम परीक्षण', 'Bikram Test', gender: 'MALE')
      ..add('parent', 'किरण परीक्षण', 'Kiran Test')
      ..add('hari', 'हरि परीक्षण', 'Hari Test', gender: 'MALE')
      ..add('memory', 'दीप परीक्षण', 'Deep Test', memory: true)
      ..add('sparse', 'आशा परीक्षण', 'Asha Test')
      ..add('minor', 'सानु परीक्षण', 'Sanu Test')
      ..add('hari-two', 'हरि परीक्षण', 'Hari Test')
      ..child('bikram', ['parent'])
      ..child('hari', ['parent'])
      ..child('hari-two', ['parent'])
      ..child('memory', ['parent'])
      ..child('sparse', ['hari'])
      ..child('minor', ['hari']);
    for (var i = 0; family.people.length < 120; i++) {
      family
        ..add('relative-$i', 'परीक्षण सदस्य $i', 'Test relative $i')
        ..child('relative-$i', [i == 0 ? 'hari-two' : 'relative-${i - 1}']);
    }
    api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient(_answer),
    )..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({
            'sub': 'bikram-account'
          })))}.s');
    addTearDown(api.dispose);
  }

  final family = Family('bikram');
  late final GenealogyApiService api;
  bool offline = false, refused = false, similar = false;
  bool joined = true;
  final searches = <String>[];
  final writes = <Map<String, dynamic>>[];

  // PersonDetail/PersonSummary use primaryName*, unlike TreeNode's name*.
  Map<String, dynamic> summary(String id) {
    final p = family.people[id]!;
    return {
      'id': id,
      'primaryNameNepali': p['nameNepali'],
      'primaryNameEnglish': p['nameEnglish'],
      'gender': p['gender'],
      'livingStatus': p['livingStatus'],
      if (id != 'sparse') 'generation': p['generation'],
      'isClaimed': id == 'hari' && joined,
      if (id == 'hari' && joined) 'claimedByUserId': 'hari-account',
      'isMinorProtected': id == 'minor',
    };
  }

  Map<String, dynamic> person(String id) => {
        ...summary(id),
        'parents': [
          for (final (parent, child) in family.parents)
            if (child == id)
              {
                'personId': parent,
                'parentType': 'BIOLOGICAL',
                'person': summary(parent)
              },
        ],
        'spouses': <Object>[],
        'children': [
          for (final (parent, child) in family.parents)
            if (parent == id)
              {
                'personId': child,
                'parentType': 'BIOLOGICAL',
                'person': summary(child)
              },
        ],
        'siblings': <Object>[],
      };

  Future<http.Response> _answer(http.Request request) async {
    final path = request.url.path;
    if (path == '/change-requests' && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      writes.add(body);
      if (offline) throw http.ClientException('offline');
      if (refused) return jsonResponse({}, 403);
      return jsonResponse({
        'id': 'addition-65',
        'status': 'PENDING',
        if (body['type'] != 'EDIT_PERSON')
          'confirmation': similar ? 'ADMIN' : 'RELATIVE',
        'similarPersonExists': similar,
      }, 201);
    }
    if (path == '/change-requests/my-waiting') {
      return jsonResponse(writes.isEmpty
          ? []
          : [
              {
                'id': 'addition-65',
                'type': 'ADD_CHILD',
                'personId': 'hari',
                'name': {'ne': 'नवीन परीक्षण', 'en': 'Navin Test'},
                'gender': 'MALE',
                'livingStatus': 'LIVING',
                'waitingFor': similar ? 'ADMIN' : 'RELATIVE',
                'canConfirm': similar
                    ? []
                    : [
                        {
                          'personId': 'hari',
                          'name': {'ne': 'हरि परीक्षण', 'en': 'Hari Test'}
                        },
                      ],
              },
            ]);
    }
    if (path == '/genealogy/search') {
      final query = request.url.queryParameters['query'] ?? '';
      searches.add(query);
      final ids = query == 'Nobody'
          ? <String>[]
          : query == 'Hari' || query == 'हरि'
              ? ['hari', 'hari-two']
              : query.isEmpty
                  ? ['bikram', 'hari', 'memory', 'sparse']
                  : ['hari'];
      return jsonResponse({
        'items': [for (final id in ids) person(id)]
      });
    }
    if (path.endsWith('/tree')) return family.answer(request);
    if (path == '/genealogy/people/hari/path') {
      return jsonResponse({
        'path': {
          'nodes': [
            {'personId': 'bikram'},
            {'personId': 'parent'},
            {'personId': 'hari'}
          ],
          'steps': ['parent', 'child'],
          'hops': 2,
        }
      });
    }
    if (path.startsWith('/genealogy/people/') &&
        family.people.containsKey(request.url.pathSegments.last)) {
      return jsonResponse(person(request.url.pathSegments.last));
    }
    if (path.startsWith('/chat/reach/')) {
      return jsonResponse({
        'action': path.endsWith('/minor')
            ? 'NONE'
            : joined
                ? 'MESSAGE'
                : 'INVITE'
      });
    }
    if (path == '/profile/me') return jsonResponse({'personId': 'bikram'});
    if (path == '/families/mine') {
      return jsonResponse({
        'canStartFamily': false,
        'families': [
          {
            'familyId': 'family-65',
            'nameEnglish': 'Test family',
            'nameNepali': 'परीक्षण परिवार',
            'role': 'MEMBER',
            'isActive': true,
            'peopleCount': 120
          },
        ]
      });
    }
    // Keep all optional capabilities at their production default: off.
    if (path == '/capabilities') return jsonResponse({}, 404);
    return jsonResponse({}, 404);
  }
}

/// Long pages build their rows late: scroll until it is there, like a person.
Future<void> _reach(WidgetTester tester, Finder target) async {
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    final list = find.byType(Scrollable);
    if (list.evaluate().isEmpty) return;
    await tester.drag(list.first, const Offset(0, -180), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  // A field that still has the cursor scrolls the page back to itself.
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await _reach(tester, target);
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final language in ['ne', 'en']) {
    for (final dark in [false, true]) {
      for (final scale in [1.6, 2.0]) {
        final ne = language == 'ne';
        final look = '$language ${dark ? "dark" : "light"} $scale';
        Future<void> show(WidgetTester tester, Widget page) async {
          await pumpSmall(tester, page,
              language: language, dark: dark, scale: scale);
          await tester.pumpAndSettle();
        }

        Future<void> search(WidgetTester tester, _Journey story) async {
          await show(tester, PersonSearchScreen(apiService: story.api));
          await _tap(tester, _key('home-search-button'));
          await tester.enterText(_key('family-search-query'), 'Hari');
          tester.testTextInput.hide();
          await tester.pumpAndSettle();
        }

        Future<void> child(WidgetTester tester, _Journey story) => show(
            tester,
            ChangeRequestScreen(
                personId: 'hari',
                personName: ne ? 'हरि परीक्षण' : 'Hari Test',
                initialType: 'ADD_CHILD',
                apiService: story.api));
        Future<void> fill(WidgetTester tester) async {
          await tester.enterText(_key('child-nepali-name'), 'नवीन परीक्षण');
          tester.testTextInput.hide();
          await _tap(
              tester,
              find.descendant(
                  of: _key('child-gender'),
                  matching:
                      find.widgetWithText(ChoiceChip, ne ? 'पुरुष' : 'Male')));
        }

        Future<void> status(WidgetTester tester, String label) => _tap(
            tester,
            find.descendant(
                of: _key('child-living-status'),
                matching: find.widgetWithText(ChoiceChip, label)));
        Future<void> detail(WidgetTester tester, _Journey story,
                [String id = 'hari']) =>
            show(
                tester,
                PersonDetailScreen(
                    personId: id,
                    viewerPersonId: 'bikram',
                    apiService: story.api));

        testWidgets(
            'PEOPLE-65-01 search gives names room and labels tree action $look',
            (tester) async {
          await search(tester, _Journey());
          final title = find.text(ne ? 'हरि परीक्षण' : 'Hari Test').first;
          final photo = find.descendant(
              of: _key('people-result-hari'), matching: find.byType(PersonAvatar));
          expect(tester.getBottomLeft(photo).dy,
              lessThanOrEqualTo(tester.getTopLeft(title).dy));
          final action = _key('search-tree-hari');
          expect(
              find.descendant(
                  of: action,
                  matching: find
                      .text(ne ? 'वंशवृक्षमा हेर्नुहोस्' : 'Show in the tree')),
              findsOneWidget);
          expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
          expect(tester.takeException(), isNull);
        });
        testWidgets('PEOPLE-65-02 search uses the chosen language $look',
            (tester) async {
          await search(tester, _Journey());
          expect(find.text(ne ? 'Hari Test' : 'हरि परीक्षण'), findsNothing);
          expect(find.text(ne ? 'हरि परीक्षण' : 'Hari Test'), findsNWidgets(2));
        });
        testWidgets('PEOPLE-65-03 relative picker names whose family $look',
            (tester) async {
          final story = _Journey();
          await show(
              tester,
              Scaffold(
                  body: Builder(
                      builder: (context) => TextButton(
                          onPressed: () => showAddRelative(context,
                              api: story.api,
                              personId: 'hari',
                              personName: ne ? 'हरि परीक्षण' : 'Hari Test'),
                          child: const Text('open')))));
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(
              find.text(ne
                  ? 'हरि परीक्षणको नातेदार थप्नुहोस्'
                  : 'Add a relative of Hari Test'),
              findsOneWidget);
          expect(_key('add-close-family'), findsNothing);
          expect(_key('add-child'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
        testWidgets('PEOPLE-65-03 for oneself no name is missing $look',
            (tester) async {
          final story = _Journey();
          await show(
              tester,
              Scaffold(
                  body: Builder(
                      builder: (context) => TextButton(
                          onPressed: () => showAddRelative(context,
                              api: story.api,
                              personId: 'me',
                              personName: '',
                              isMe: true),
                          child: const Text('open')))));
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          expect(find.text(ne ? 'आफ्नो नातेदार थप्नुहोस्' : 'Add your relative'),
              findsOneWidget);
        });
        testWidgets(
            'PEOPLE-65-04 child living status is asked and sent without guessing $look',
            (tester) async {
          for (final value in ['DECEASED', 'UNKNOWN', 'LIVING']) {
            final story = _Journey();
            await child(tester, story);
            await fill(tester);
            await _tap(tester, _key('new-proposal-submit'));
            expect(story.writes, isEmpty);
            await status(
                tester,
                value == 'DECEASED'
                    ? (ne ? 'दिवंगत' : 'Passed away')
                    : value == 'UNKNOWN'
                        ? (ne ? 'थाहा छैन' : 'Not sure')
                        : (ne ? 'जीवित' : 'Living'));
            await _tap(tester, _key('new-proposal-submit'));
            expect(
                (story.writes.single['proposedChanges'] as Map)['livingStatus'],
                value);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          }
        });
        testWidgets(
            'PEOPLE-65-05 long field labels stay visible before typing $look',
            (tester) async {
          await child(tester, _Journey());
          final label = find.text(
              ne ? 'अंग्रेजीमा नाम (ऐच्छिक)' : 'Name in English (optional)');
          expect(label, findsOneWidget);
          await _tap(tester, label);
          final text = tester.widget<Text>(label);
          expect(text.maxLines, isNull);
          expect(text.overflow, isNull);
          final reason = tester.widget<TextField>(_key('new-proposal-reason'));
          expect(reason.maxLines, 4);
          expect(
              find.text(ne
                  ? 'समीक्षकलाई टिप्पणी (ऐच्छिक)'
                  : 'Note for the reviewer (optional)'),
              findsOneWidget);
          expect(reason.decoration!.labelText, isNull);
          expect(tester.takeException(), isNull);
        });
        testWidgets(
            'PEOPLE-65-06 receipt explains reviewers and conditional approval $look',
            (tester) async {
          final story = _Journey();
          await child(tester, story);
          await fill(tester);
          // Let this regression reach the old receipt independently of repair 04.
          if (_key('child-living-status').evaluate().isNotEmpty) {
            await status(tester, ne ? 'जीवित' : 'Living');
          }
          await _tap(tester, _key('new-proposal-submit'));
          expect(
              find.text(ne
                  ? 'त्यतिन्जेल तपाईंको वंशवृक्षमा थोप्ले घेराभित्र देखिन्छ। पुष्टि गर्ने नातेदार र व्यवस्थापकले मात्र अनुरोध देख्छन्।'
                  : 'Until then they show in your tree in a dotted ring. Only relatives who can confirm, and admins, see the request.'),
              findsOneWidget);
          final correction = _Journey();
          await tester.pumpWidget(const SizedBox.shrink());
          await show(
              tester,
              ChangeRequestScreen(
                  personId: 'hari',
                  personName: 'Hari Test',
                  apiService: correction.api));
          await _reach(tester, _key('edit-english-name'));
          await tester.enterText(_key('edit-english-name'), 'Hari Prasad Test');
          tester.testTextInput.hide();
          await _tap(tester, _key('new-proposal-submit'));
          expect(
              find.text(ne
                  ? 'व्यवस्थापकले जाँच्न बाँकी छ। स्वीकृत भएमा मात्र वंशवृक्ष बदलिन्छ।'
                  : 'Waiting for an admin to check. The tree changes only if approved.'),
              findsOneWidget);
        });
        testWidgets(
            'PEOPLE-65-07 messaging stays a button with words, never for a child or the dead $look',
            (tester) async {
          await detail(tester, _Journey());
          final action = _key('person-action-message');
          expect(
              find.descendant(
                  of: action, matching: find.text(ne ? 'सन्देश' : 'Message')),
              findsOneWidget);
          for (final id in ['minor', 'memory']) {
            await tester.pumpWidget(const SizedBox.shrink());
            await detail(tester, _Journey(), id);
            expect(action, findsNothing);
          }
        });
        testWidgets('PEOPLE-65-08 correct the relative from their page $look',
            (tester) async {
          final story = _Journey();
          await detail(tester, story);
          await _tap(tester, _key('person-fix-details'));
          expect(find.byType(ChangeRequestScreen), findsOneWidget);
          await _reach(tester, _key('edit-english-name'));
          await tester.enterText(_key('edit-english-name'), 'Hari Prasad Test');
          tester.testTextInput.hide();
          await _tap(tester, _key('new-proposal-submit'));
          expect(story.writes.single['targetPersonId'], 'hari');
          expect(story.writes.single['type'], 'EDIT_PERSON');
          expect(story.writes.single['proposedChanges'],
              {'primaryNameEnglish': 'Hari Prasad Test'});
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
