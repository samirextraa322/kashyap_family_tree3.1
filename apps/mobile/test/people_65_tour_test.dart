// PEOPLE-65: Bikram, 52, finds and puts right one fictional relative's record.
// One family of 120; each stop starts independently, as in EVENT-64.
// No real dates, calendar conversions or unverified kinship words are supplied.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;
import 'tree_cards_test.dart' show Family;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];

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
    )..setAuthToken(
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'bikram-account'})))}.s');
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
          {'personId': parent, 'parentType': 'BIOLOGICAL', 'person': summary(parent)},
    ],
    'spouses': <Object>[],
    'children': [
      for (final (parent, child) in family.parents)
        if (parent == id)
          {'personId': child, 'parentType': 'BIOLOGICAL', 'person': summary(child)},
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
        'confirmation': similar ? 'ADMIN' : 'RELATIVE',
        'similarPersonExists': similar,
      }, 201);
    }
    if (path == '/change-requests/my-waiting') {
      return jsonResponse(writes.isEmpty ? [] : [
        {
          'id': 'addition-65', 'type': 'ADD_CHILD', 'personId': 'hari',
          'name': {'ne': 'नवीन परीक्षण', 'en': 'Navin Test'},
          'gender': 'MALE', 'livingStatus': 'LIVING',
          'waitingFor': similar ? 'ADMIN' : 'RELATIVE',
          'canConfirm': similar ? [] : [
            {'personId': 'hari', 'name': {'ne': 'हरि परीक्षण', 'en': 'Hari Test'}},
          ],
        },
      ]);
    }
    if (path == '/genealogy/search') {
      final query = request.url.queryParameters['query'] ?? '';
      searches.add(query);
      final ids = query == 'Nobody' ? <String>[]
          : query == 'Hari' || query == 'हरि' ? ['hari', 'hari-two']
          : query.isEmpty ? ['bikram', 'hari', 'memory', 'sparse'] : ['hari'];
      return jsonResponse({'items': [for (final id in ids) person(id)]});
    }
    if (path.endsWith('/tree')) return family.answer(request);
    if (path == '/genealogy/people/hari/path') {
      return jsonResponse({'path': {
        'nodes': [{'personId': 'bikram'}, {'personId': 'parent'}, {'personId': 'hari'}],
        'steps': ['parent', 'child'], 'hops': 2,
      }});
    }
    if (path.startsWith('/genealogy/people/') && family.people.containsKey(request.url.pathSegments.last)) {
      return jsonResponse(person(request.url.pathSegments.last));
    }
    if (path.startsWith('/chat/reach/')) {
      return jsonResponse({'action': path.endsWith('/minor') ? 'NONE' : joined ? 'MESSAGE' : 'INVITE'});
    }
    if (path == '/profile/me') return jsonResponse({'personId': 'bikram'});
    if (path == '/families/mine') {
      return jsonResponse({'canStartFamily': false, 'families': [
        {'familyId': 'family-65', 'nameEnglish': 'Test family',
          'nameNepali': 'परीक्षण परिवार', 'role': 'MEMBER',
          'isActive': true, 'peopleCount': 120},
      ]});
    }
    // Keep all optional capabilities at their production default: off.
    if (path == '/capabilities') return jsonResponse({}, 404);
    return jsonResponse({}, 404);
  }
}

// Same person-like scrolling and pumping as EVENT-64.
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
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _key(WidgetTester tester, String key) => _tap(tester, find.byKey(ValueKey(key)));

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    final ne = look.language == 'ne';
    Future<void> show(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }
    Future<void> snap(WidgetTester tester, String step) async {
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }
    Future<void> detail(WidgetTester tester, _Journey story, [String id = 'hari']) =>
        show(tester, PersonDetailScreen(personId: id, viewerPersonId: 'bikram', apiService: story.api));
    Future<void> search(WidgetTester tester, _Journey story, String query) async {
      await show(tester, PersonSearchScreen(apiService: story.api));
      await _key(tester, 'home-search-button');
      await tester.enterText(find.byKey(const Key('family-search-query')), query);
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      expect(story.searches, contains(query));
    }
    Future<void> childForm(WidgetTester tester, _Journey story) async {
      await detail(tester, story);
      await _key(tester, 'person-add-relative');
      await _key(tester, 'add-child');
      await _key(tester, 'add-no-app');
      expect(find.byKey(const ValueKey('child-nepali-name')), findsOneWidget);
    }
    Future<void> fillChild(WidgetTester tester) async {
      await tester.enterText(find.byKey(const ValueKey('child-nepali-name')), 'नवीन परीक्षण');
      tester.testTextInput.hide();
      await _tap(tester, find.descendant(of: find.byKey(const ValueKey('child-gender')),
          matching: find.widgetWithText(ChoiceChip, ne ? 'पुरुष' : 'Male')));
      await _tap(tester, find.descendant(of: find.byKey(const ValueKey('child-living-status')),
          matching: find.widgetWithText(ChoiceChip, ne ? 'जीवित' : 'Living')));
    }
    Future<void> correction(WidgetTester tester, _Journey story) => show(tester,
        // This is the real destination of tree-suggest-<id>.
        ChangeRequestScreen(personId: 'hari', personName: ne ? 'हरि परीक्षण' : 'Hari Test', apiService: story.api));

    testWidgets('PEOPLE-65 01 Tree opens ${look.name}', (tester) async {
      final story = _Journey();
      expect(story.family.people.length, 120);
      await show(tester, ReadOnlyTreeScreen(asTab: true, rootPersonId: 'bikram', myPersonId: 'bikram', apiService: story.api));
      expect(find.byKey(const ValueKey('tree-menu')), findsOneWidget);
      await snap(tester, '01-tree');
    });
    testWidgets('PEOPLE-65 02 Nepali and English search ${look.name}', (tester) async {
      final story = _Journey();
      await search(tester, story, 'हरि परीक्षण');
      await snap(tester, '02-search-nepali');
      await tester.enterText(find.byKey(const Key('family-search-query')), 'Hari Test');
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      expect(story.searches, contains('Hari Test'));
      await snap(tester, '02-search-english');
    });
    testWidgets('PEOPLE-65 03 several share a name ${look.name}', (tester) async {
      await search(tester, _Journey(), 'Hari');
      expect(find.text(ne ? 'हरि परीक्षण' : 'Hari Test'), findsNWidgets(2));
      await snap(tester, '03-shared-name');
    });
    testWidgets('PEOPLE-65 04 nothing found and next action ${look.name}', (tester) async {
      await search(tester, _Journey(), 'Nobody');
      expect(find.text(ne ? 'मिल्दो नाम भेटिएन। अर्को हिज्जे वा आफन्तको नाम प्रयोग गर्नुहोस्।'
          : 'No matching records. Try another spelling or a relative’s name.'), findsOneWidget);
      await snap(tester, '04-no-match');
    });
    testWidgets('PEOPLE-65 05 living with account ${look.name}', (tester) async {
      await detail(tester, _Journey());
      expect(find.byKey(const Key('person-action-message')), findsOneWidget);
      await snap(tester, '05-living-account');
    });
    testWidgets('PEOPLE-65 06 deceased ${look.name}', (tester) async {
      await detail(tester, _Journey(), 'memory');
      expect(find.text(ne ? 'स्मृतिमा' : 'In loving memory'), findsOneWidget);
      await snap(tester, '06-deceased');
    });
    testWidgets('PEOPLE-65 07 almost nothing recorded ${look.name}', (tester) async {
      await detail(tester, _Journey(), 'sparse');
      await snap(tester, '07-little-known');
      await _key(tester, 'person-add-relative');
      await snap(tester, '07-add-known-family');
    });
    testWidgets('PEOPLE-65 08 how related ${look.name}', (tester) async {
      await detail(tester, _Journey());
      await _key(tester, 'person-action-relationship');
      expect(find.text(ne ? 'परिवारले पुष्टि गरेका सम्बन्धहरू।' : 'Through links your family has confirmed.'), findsOneWidget);
      await snap(tester, '08-relationship');
    });
    testWidgets('PEOPLE-65 09 add son empty and filled ${look.name}', (tester) async {
      await childForm(tester, _Journey());
      await snap(tester, '09-son-empty');
      await fillChild(tester);
      await snap(tester, '09-son-filled');
    });
    testWidgets('PEOPLE-65 10 birth picker year only ${look.name}', (tester) async {
      final story = _Journey();
      // MISSING: 10 ADD_CHILD has no birth-date field or year-only birth entry.
      // Show the actual correction picker without inventing a full birth date.
      await correction(tester, story);
      await _key(tester, 'edit-birth-date-pick');
      expect(find.byKey(const ValueKey('family-date-choose')), findsOneWidget);
      await snap(tester, '10-birth-picker');
    });
    testWidgets('PEOPLE-65 11 sent and who confirms ${look.name}', (tester) async {
      final story = _Journey();
      await childForm(tester, story);
      await fillChild(tester);
      await _key(tester, 'new-proposal-submit');
      expect(story.writes.single['type'], 'ADD_CHILD');
      expect(story.writes.single['targetPersonId'], 'hari');
      expect(story.writes.single['proposedChanges'], {
        'primaryNameNepali': 'नवीन परीक्षण', 'gender': 'MALE', 'livingStatus': 'LIVING',
      });
      expect(find.byKey(const ValueKey('added-waiting-for')), findsOneWidget);
      await snap(tester, '11-waiting-confirmation');
    });
    testWidgets('PEOPLE-65 12 correct spelling and receipt ${look.name}', (tester) async {
      final story = _Journey();
      await correction(tester, story);
      await _reach(tester, find.byKey(const ValueKey('edit-english-name')));
      await tester.enterText(find.byKey(const ValueKey('edit-english-name')), 'Hari Prasad Test');
      tester.testTextInput.hide();
      await _reach(tester, find.byKey(const ValueKey('edit-summary')));
      await Scrollable.ensureVisible(tester.element(find.byKey(const ValueKey('edit-summary'))), alignment: 0.5);
      await tester.pumpAndSettle();
      await snap(tester, '12-name-correction');
      await _key(tester, 'new-proposal-submit');
      expect(story.writes.single['type'], 'EDIT_PERSON');
      expect(story.writes.single['proposedChanges'], {'primaryNameEnglish': 'Hari Prasad Test'});
      expect(find.text(ne ? 'पठाइयो' : 'Sent'), findsOneWidget);
      await snap(tester, '12-correction-sent');
    });
    testWidgets('PEOPLE-65 13 add photo ${look.name}', (tester) async {
      // MISSING: 13 no relative-photo upload action on PersonDetailScreen.
      // Proof photos on a change request are not a person's profile photo.
      await detail(tester, _Journey());
      await snap(tester, '13-photo-action-missing');
    });
    testWidgets('PEOPLE-65 14 invite this person ${look.name}', (tester) async {
      // Same Hari before joining, rather than offering a second account.
      final story = _Journey()..joined = false;
      await detail(tester, story);
      await _key(tester, 'person-action-invite');
      // MISSING: 14 person-specific invitations are gated off by default;
      // the available action opens the general AccessInviteScreen.
      await snap(tester, '14-invite-to-join');
    });
    testWidgets('PEOPLE-65 15 same person entered twice ${look.name}', (tester) async {
      final story = _Journey()..similar = true;
      await childForm(tester, story);
      await fillChild(tester);
      await _key(tester, 'new-proposal-submit');
      expect(find.text(ne ? 'यस्तै नामको व्यक्ति वंशवृक्षमा पहिल्यै हुनुहुन्छ। त्यसैले यो व्यवस्थापकले जाँच्नेछन्।'
          : 'A similar person is already in the tree, so an admin will check this first.'), findsOneWidget);
      // MISSING: 15 no member flow to compare and merge two existing records.
      await snap(tester, '15-possible-duplicate');
    });
    testWidgets('PEOPLE-65 16 offline and refused ${look.name}', (tester) async {
      for (final offline in [true, false]) {
        final story = _Journey()..offline = offline..refused = true;
        await childForm(tester, story);
        await fillChild(tester);
        await _key(tester, 'new-proposal-submit');
        expect(story.writes.length, 1);
        expect(find.byKey(const ValueKey('proposal-done')), findsNothing);
        expect(tester.widget<TextField>(find.byKey(const ValueKey('child-nepali-name'))).controller!.text, 'नवीन परीक्षण');
        await snap(tester, offline ? '16-offline' : '16-refused');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      }
    });
    testWidgets('PEOPLE-65 17 child under eighteen ${look.name}', (tester) async {
      // Server's protected-minor answer, without guessing a birthday.
      await detail(tester, _Journey(), 'minor');
      expect(find.byKey(const Key('person-action-message')), findsNothing);
      expect(find.byKey(const Key('person-action-invite')), findsNothing);
      await snap(tester, '17-protected-child');
    });
  }
}
