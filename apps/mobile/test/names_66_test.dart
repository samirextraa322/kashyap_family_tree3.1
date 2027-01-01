// NAMES-66 regressions. Manager runs Flutter and old-code proof.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, pumpSmall;
import 'tree_cards_test.dart' show Family;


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
      if (id == 'hari') 'childOf': {'nameNepali': 'किरण परीक्षण', 'nameEnglish': 'Kiran Test'},
      if (id == 'hari-two') 'childOf': {'nameNepali': '', 'nameEnglish': 'Other Parent'},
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
void main() {
  test('NAMES-66 older server has no parent hint', () {
    expect(PersonSummary.fromJson({'id': 'fictional', 'primaryNameNepali': 'नमुना'}).childOf, isNull);
  });
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  for (final language in ['ne', 'en']) {
    for (final dark in [false, true]) {
      testWidgets('NAMES-66 parent under name $language dark=$dark 320px text 2', (tester) async {
        final semantics = tester.ensureSemantics();
        final story = _Journey();
        await pumpSmall(tester, PersonSearchScreen(apiService: story.api), language: language, dark: dark, scale: 2);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('home-search-button')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('family-search-query')), 'Hari');
        tester.testTextInput.hide();
        await tester.pumpAndSettle();
        final parent = language == 'ne' ? 'किरण परीक्षणको सन्तान' : 'Child of Kiran Test';
        expect(find.text(parent), findsOneWidget);
        expect(find.text(language == 'ne' ? 'Child of Kiran Test' : 'किरण परीक्षणको सन्तान'), findsNothing);
        expect(find.ancestor(of: find.text(parent), matching: find.byType(MergeSemantics)), findsWidgets);
        expect(find.bySemanticsLabel(RegExp(
          language == 'ne' ? 'हरि परीक्षण.*किरण परीक्षणको सन्तान' : 'Hari Test.*Child of Kiran Test',
          dotAll: true,
        )), findsWidgets);
        expect(tester.takeException(), isNull);
        final fallback = language == 'ne' ? 'Other Parentको सन्तान' : 'Child of Other Parent';
        for (var i = 0; i < 20 && find.text(fallback).evaluate().isEmpty; i++) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -150), warnIfMissed: false);
          await tester.pumpAndSettle();
        }
        expect(find.text(fallback), findsOneWidget);
        expect(tester.takeException(), isNull);
        semantics.dispose();
      });
    }
  }
}
