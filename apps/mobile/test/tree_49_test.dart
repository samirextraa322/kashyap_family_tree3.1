import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/models/tree_node.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/tree_graph.dart';
import 'package:kashyap_mobile/screens/tree_layout.dart';
import 'package:kashyap_mobile/screens/tree_look_helpers.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';
import 'tree_cards_test.dart' show Family;

TreeNode _node(
  String id, {
  String ne = 'परिवार',
  String en = 'Test',
  Gender gender = Gender.other,
  LivingStatus status = LivingStatus.living,
  List<TreeNode> ancestors = const [],
  List<TreeNode> spouses = const [],
  List<TreeNode> children = const [],
  int? hiddenAncestors = 0,
  int? hiddenChildren = 0,
  bool hasMoreAncestors = false,
  bool hasMoreDescendants = false,
  bool nameOnly = false,
}) =>
    TreeNode(
      id: id,
      nameNepali: ne,
      nameEnglish: en,
      gender: gender,
      livingStatus: status,
      ancestors: ancestors,
      spouses: spouses,
      children: children,
      hiddenAncestors: hiddenAncestors,
      hiddenChildren: hiddenChildren,
      hasMoreAncestors: hasMoreAncestors,
      hasMoreDescendants: hasMoreDescendants,
      nameOnly: nameOnly,
    );

void main() {
  test('sideways, every line to a child touches the round faces', () {
    const root = TreeSpot('me', kids: [
      TreeKid(TreeSpot('tall')),
      TreeKid(TreeSpot('short')),
      TreeKid(TreeSpot('memory')),
    ], parents: [
      TreeSpot('father')
    ]);
    // Words under a face make cards of different heights.
    const cells = {
      'me': TreeCell(150, face: 88),
      'father': TreeCell(120, face: 80),
      'tall': TreeCell(170, face: 72),
      'short': TreeCell(110, face: 72),
      'memory': TreeCell(140, face: 72),
    };
    final plan = layoutTreeSideways(root, cells);
    final down =
        plan.lines.where((l) => l.kind == TreeLineKind.descent).toList();
    expect(down, isNotEmpty);
    for (final line in down) {
      final drawn = touchFacesSideways(line, plan);
      for (final (at, id) in [
        (drawn.points.first, line.from.single),
        (drawn.points.last, line.to),
      ]) {
        final card = plan.cards[id]!;
        final face = cells[id]!.face;
        final middle = Offset(card.center.dx, card.top + face / 2);
        expect((at - middle).distance, closeTo(face / 2, .01),
            reason: '${line.from} to ${line.to} at $id');
      }
      for (var i = 1; i < drawn.points.length; i++) {
        final piece = drawn.points[i] - drawn.points[i - 1];
        expect(piece.distance, greaterThan(0));
        expect(piece.dx.abs() < .01 || piece.dy.abs() < .51, isTrue);
      }
    }
  });

  setUpAll(loadFonts);

  group('Generation band labels', () {
    test('English and Nepali for self and another centre', () {
      expect(
          generationBandLabel(-4,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          '4 generations up');
      expect(
          generationBandLabel(-3,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Great-grandparents');
      expect(
          generationBandLabel(-2,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Grandparents');
      expect(
          generationBandLabel(-1,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Parents');
      expect(
          generationBandLabel(0,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Your generation');
      expect(
          generationBandLabel(0,
              nepali: false, isSelf: false, focusName: 'Hari Gurung'),
          "Hari's generation");
      expect(
          generationBandLabel(1,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Children');
      expect(
          generationBandLabel(2,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Grandchildren');
      expect(
          generationBandLabel(3,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          'Great-grandchildren');
      expect(
          generationBandLabel(5,
              nepali: false, isSelf: true, focusName: 'Bina Gurung'),
          '5 generations down');

      expect(
          generationBandLabel(-4,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          '४ पुस्ता माथि');
      expect(
          generationBandLabel(-3,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'बराजु-बज्यै');
      expect(
          generationBandLabel(-2,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'हजुरबुबा-हजुरआमा');
      expect(
          generationBandLabel(-1,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'आमाबुबा');
      expect(
          generationBandLabel(0,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'तपाईंको पुस्ता');
      expect(
          generationBandLabel(0,
              nepali: true, isSelf: false, focusName: 'हरि गुरुङ'),
          'हरिको पुस्ता');
      expect(
          generationBandLabel(1,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'छोराछोरी');
      expect(
          generationBandLabel(2,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'नातिनातिना');
      expect(
          generationBandLabel(3,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          'पनातिपनातिना');
      expect(
          generationBandLabel(4,
              nepali: true, isSelf: true, focusName: 'बिना गुरुङ'),
          '४ पुस्ता तल');
    });
  });

  group('Empty places rules', () {
    test('missing parent wording obeys recorded gender strictly', () {
      expect(missingParentLabel([Gender.male], nepali: false), 'Add mother');
      expect(missingParentLabel([Gender.female], nepali: false), 'Add father');
      expect(missingParentLabel([Gender.other], nepali: false), 'Add parent');
      expect(missingParentLabel([], nepali: false), 'Add parent');

      expect(missingParentLabel([Gender.male], nepali: true), 'आमा थप्नुहोस्');
      expect(missingParentLabel([Gender.female], nepali: true), 'बुबा थप्नुहोस्');
      expect(missingParentLabel([Gender.other], nepali: true), 'आमाबुबा थप्नुहोस्');
      expect(missingParentLabel([], nepali: true), 'आमाबुबा थप्नुहोस्');
    });

    test('isKnownUnder18 checks minor flag, AD date, AD year, BS year', () {
      final now = DateTime(2026, 12, 27);
      PersonDetail detail({
        bool minor = false,
        String? dobAd,
        int? yearAd,
        int? yearBs,
      }) =>
          PersonDetail(
            id: 'me',
            primaryNameNepali: 'म',
            gender: Gender.other,
            livingStatus: LivingStatus.living,
            isMinorProtected: minor,
            birthDateAd: dobAd,
            birthYearAd: yearAd,
            birthYearBs: yearBs,
          );
      expect(isKnownUnder18(null, now), isFalse);
      expect(isKnownUnder18(detail(), now), isFalse);
      expect(isKnownUnder18(detail(minor: true), now), isTrue);
      expect(isKnownUnder18(detail(dobAd: '2010-05-01'), now), isTrue);
      expect(isKnownUnder18(detail(dobAd: '2000-05-01'), now), isFalse);
      expect(isKnownUnder18(detail(yearAd: 2015), now), isTrue);
      expect(isKnownUnder18(detail(yearAd: 1995), now), isFalse);
      expect(isKnownUnder18(detail(yearBs: 2070), now), isTrue);
      expect(isKnownUnder18(detail(yearBs: 2050), now), isFalse);
    });

    test('enforces every show/hide rule for empty places', () {
      List<MissingPlaceKind> kinds({
        TreeNode? root,
        String? myPersonId = 'me',
        bool canAdd = true,
        bool forPicture = false,
        int realPeopleShown = 2,
        String direction = 'All',
        bool knownUnder18 = false,
        int drawnSiblingsCount = 0,
        bool anyParentHasHiddenSiblings = false,
        Set<String> waitingTypesOnRoot = const {},
      }) =>
          computeMissingPlaces(
            root: root ?? _node('me', ancestors: [_node('dad', gender: Gender.male)]),
            myPersonId: myPersonId,
            canAdd: canAdd,
            forPicture: forPicture,
            nepali: false,
            realPeopleShown: realPeopleShown,
            direction: direction,
            knownUnder18: knownUnder18,
            drawnSiblingsCount: drawnSiblingsCount,
            anyParentHasHiddenSiblings: anyParentHasHiddenSiblings,
            waitingTypesOnRoot: waitingTypesOnRoot,
          ).map((m) => m.kind).toList();

      // New user with 1 parent: all 4 places shown.
      expect(kinds(), [
        MissingPlaceKind.parent,
        MissingPlaceKind.sibling,
        MissingPlaceKind.spouse,
        MissingPlaceKind.child,
      ]);

      // Not for another person's tree, not without permission, not in picture.
      expect(kinds(myPersonId: 'other'), isEmpty);
      expect(kinds(canAdd: false), isEmpty);
      expect(kinds(forPicture: true), isEmpty);

      // Family > 12: ONLY missing parent stays.
      expect(kinds(realPeopleShown: 13), [MissingPlaceKind.parent]);

      // Hidden people reported by server: never claim nobody is recorded.
      expect(
        kinds(root: _node('me', hiddenAncestors: 1)),
        isNot(contains(MissingPlaceKind.parent)),
      );
      expect(
        kinds(root: _node('me', hasMoreAncestors: true)),
        isNot(contains(MissingPlaceKind.parent)),
      );
      expect(
        kinds(anyParentHasHiddenSiblings: true),
        isNot(contains(MissingPlaceKind.sibling)),
      );
      expect(
        kinds(root: _node('me', hiddenChildren: 2)),
        isNot(contains(MissingPlaceKind.child)),
      );
      expect(
        kinds(root: _node('me', hasMoreDescendants: true)),
        isNot(contains(MissingPlaceKind.child)),
      );

      // Under 18: never spouse or child.
      final minorKinds = kinds(knownUnder18: true);
      expect(minorKinds, isNot(contains(MissingPlaceKind.spouse)));
      expect(minorKinds, isNot(contains(MissingPlaceKind.child)));
      expect(minorKinds, contains(MissingPlaceKind.parent));
      expect(minorKinds, contains(MissingPlaceKind.sibling));

      // Already recorded spouse/child/sibling: omitted.
      expect(
        kinds(
          root: _node('me', spouses: [_node('s')]),
          drawnSiblingsCount: 1,
        ),
        [MissingPlaceKind.parent, MissingPlaceKind.child],
      );
      expect(
        kinds(root: _node('me', children: [_node('c')])),
        isNot(contains(MissingPlaceKind.child)),
      );

      // Already waiting addition of that type: omitted.
      expect(
        kinds(waitingTypesOnRoot: {'ADD_PARENT', 'ADD_SPOUSE', 'ADD_CHILD'}),
        [MissingPlaceKind.sibling],
      );
    });
  });

  group('Pure layout: couple ring & parentage truth', () {
    test('child line starts from couple ring ONLY when both are recorded parents', () {
      const root = TreeSpot(
        'me',
        parents: [TreeSpot('dad'), TreeSpot('mum')],
        parentPair: true,
        mates: [TreeMate('spouse')],
        siblings: [
          TreeSibling(TreeSpot('full_sis'), parentIndices: [0, 1]),
          TreeSibling(TreeSpot('half_sis'), parentIndices: [0]),
        ],
        kids: [
          TreeKid(TreeSpot('our_kid'), mate: 0),
          TreeKid(TreeSpot('my_kid')),
        ],
      );
      final cells = {
        for (final id in treeOrder(root)) id: const TreeCell(110, face: 60),
      };
      final plan = layoutTree(root, cells, width: 104, gap: 16, bandHead: 26);

      final parentRing = plan.rings.singleWhere((r) => r.a == 'dad' && r.b == 'mum');
      final spouseRing =
          plan.rings.singleWhere((r) => r.a == 'me' && r.b == 'spouse');

      TreeLine lineTo(String id) => plan.lines.singleWhere((l) => l.to == id);
      expect(lineTo('me').from, ['dad', 'mum']);
      expect(lineTo('me').points.first, parentRing.center);

      // Full sister: from couple ring.
      expect(lineTo('full_sis').from, ['dad', 'mum']);
      expect(lineTo('full_sis').points.first, parentRing.center);

      // Half-sister: from dad ONLY, never the couple ring.
      expect(lineTo('half_sis').from, ['dad']);
      expect(lineTo('half_sis').points.first, plan.cards['dad']!.bottomCenter);

      // Couple's child: from spouse ring.
      expect(lineTo('our_kid').from, ['me', 'spouse']);
      expect(lineTo('our_kid').points.first, spouseRing.center);

      // Single-parent child: from me ONLY, never the spouse ring.
      expect(lineTo('my_kid').from, ['me']);
      expect(lineTo('my_kid').points.first, plan.cards['me']!.bottomCenter);
    });

    test('one known parent never draws a fake ring', () {
      const root = TreeSpot(
        'me',
        parents: [TreeSpot('mum')],
        parentPair: false,
      );
      final cells = {
        for (final id in treeOrder(root)) id: const TreeCell(110, face: 60),
      };
      final plan = layoutTree(root, cells, width: 104, gap: 16, bandHead: 26);
      expect(plan.rings, isEmpty);
      final toMe = plan.lines.singleWhere((l) => l.to == 'me');
      expect(toMe.from, ['mum']);
      expect(toMe.points.first, plan.cards['mum']!.bottomCenter);
    });

    test('two spouses each get their own ring and children', () {
      const root = TreeSpot(
        'me',
        mates: [TreeMate('s1'), TreeMate('s2')],
        kids: [
          TreeKid(TreeSpot('k1'), mate: 0),
          TreeKid(TreeSpot('k2'), mate: 1),
        ],
      );
      final cells = {
        for (final id in treeOrder(root)) id: const TreeCell(110, face: 60),
      };
      final plan = layoutTree(root, cells, width: 104, gap: 16, bandHead: 26);
      expect(plan.rings, hasLength(2));
      final r1 = plan.rings.singleWhere((r) => r.b == 's1');
      final r2 = plan.rings.singleWhere((r) => r.b == 's2');
      expect(plan.lines.singleWhere((l) => l.to == 'k1').from, ['me', 's1']);
      expect(plan.lines.singleWhere((l) => l.to == 'k1').points.first, r1.center);
      expect(plan.lines.singleWhere((l) => l.to == 'k2').from, ['me', 's2']);
      expect(plan.lines.singleWhere((l) => l.to == 'k2').points.first, r2.center);
    });
  });

  group('Real screen: sister visible, empty places tap, 320px 2x', () {
    GenealogyApiService mockApi(Family family, {Map<String, Object?>? meJson, Map<String, Object?>? familiesJson}) {
      return GenealogyApiService(
        client: MockClient((req) async {
          if (req.url.path == '/families/mine') {
            return jsonResponse(familiesJson ??
                {
                  'canStartFamily': false,
                  'families': [
                    {
                      'familyId': 'f1',
                      'nameEnglish': 'Gurung family',
                      'nameNepali': 'गुरुङ परिवार',
                      'role': 'OWNER',
                      'isActive': true,
                      'peopleCount': family.people.length,
                    }
                  ],
                });
          }
          if (req.url.path == '/genealogy/people/${family.me}' && meJson != null) {
            return jsonResponse(meJson);
          }
          if (req.url.path.startsWith('/genealogy/people/') &&
              !req.url.path.endsWith('/tree')) {
            final id = req.url.pathSegments.last;
            final p = family.people[id];
            if (p != null) {
              return jsonResponse({
                ...p,
                'spouses': [
                  for (final (a, b) in family.couples)
                    if (a == id)
                      {'spousePersonId': b}
                    else if (b == id)
                      {'spousePersonId': a}
                ],
                'parents': [],
                'children': [],
                'siblings': [],
              });
            }
          }
          return family.answer(req);
        }),
      )..setAuthToken(
          'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u1'})))}.y');
    }

    testWidgets('sister is visible without a tap and "+1 more child" disappears',
        (tester) async {
      final f = Family('bina')
        ..add('bina', 'बिना गुरुङ', 'Bina Gurung', gender: 'FEMALE')
        ..add('sis', 'प्रकाशी गुरुङ', 'Prakashi Gurung', gender: 'FEMALE')
        ..add('dad', 'हरि गुरुङ', 'Hari Gurung', gender: 'MALE')
        ..add('mum', 'कमला गुरुङ', 'Kamala Gurung', gender: 'FEMALE')
        ..marry('dad', 'mum')
        ..child('bina', ['dad', 'mum'])
        ..child('sis', ['dad', 'mum']);
      final api = mockApi(f);
      addTearDown(api.dispose);
      await pumpSmall(
        tester,
        ReadOnlyTreeScreen(
          asTab: true,
          rootPersonId: 'bina',
          myPersonId: 'bina',
          apiService: api,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      // Sister is drawn immediately with no tap!
      expect(find.byKey(const ValueKey('tree-node-sis')), findsOneWidget);
      expect(find.text('Prakashi Gurung'), findsOneWidget);
      // No "+1 more" chip under dad or mum!
      expect(find.byKey(const ValueKey('tree-more-down-dad')), findsNothing);
      expect(find.byKey(const ValueKey('tree-more-down-mum')), findsNothing);
      // Compact header shows family name · count.
      expect(find.text('Gurung family · 4 people'), findsOneWidget);
      // Round red + FAB is 56x56.
      final fabSize = tester.getSize(find.byKey(const ValueKey('tree-add')));
      expect(fabSize, const Size(56, 56));
    });

    testWidgets('tapping Add mother empty place opens add relative sheet preselected',
        (tester) async {
      final f = Family('rina')
        ..add('rina', 'रिना राई', 'Rina Rai', gender: 'FEMALE')
        ..add('mohan', 'मोहन राई', 'Mohan Rai', gender: 'MALE')
        ..child('rina', ['mohan']);
      final api = mockApi(f);
      addTearDown(api.dispose);
      await pumpSmall(
        tester,
        ReadOnlyTreeScreen(
          asTab: true,
          rootPersonId: 'rina',
          myPersonId: 'rina',
          apiService: api,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      final addMother = find.byKey(const ValueKey('tree-add-place-parent'));
      expect(addMother, findsOneWidget);
      expect(find.text('Add mother'), findsOneWidget);
      await tester.tap(addMother);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await picture(tester, 'tree-relative-context');
      // It is her own tree, so the question is about "your mother".
      expect(find.text('Does your mother use the app?'), findsOneWidget);
    });

    testWidgets('nothing overlaps or throws at 320px with 2x text (en & ne)',
        (tester) async {
      for (final lang in ['en', 'ne']) {
        final f = Family('bina')
          ..add('bina', 'बिना गुरुङ', 'Bina Gurung', gender: 'FEMALE')
          ..add('suresh', 'सुरेश थापा', 'Suresh Thapa', gender: 'MALE')
          ..add('dad', 'हरि गुरुङ', 'Hari Gurung', gender: 'MALE')
          ..add('mum', 'कमला गुरुङ', 'Kamala Gurung', gender: 'FEMALE')
          ..add('sis', 'प्रकाशी गुरुङ', 'Prakashi Gurung', gender: 'FEMALE')
          ..add('rina', 'रिना', 'Rina', gender: 'FEMALE')
          ..marry('dad', 'mum')
          ..marry('bina', 'suresh')
          ..child('bina', ['dad', 'mum'])
          ..child('sis', ['dad', 'mum'])
          ..child('rina', ['bina', 'suresh']);
        final api = mockApi(f);
        addTearDown(api.dispose);
        await pumpSmall(
          tester,
          ReadOnlyTreeScreen(
            asTab: true,
            rootPersonId: 'bina',
            myPersonId: 'bina',
            apiService: api,
          ),
          language: lang,
          dark: lang == 'ne',
          width: 320,
          height: 640,
          scale: 2,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: lang);

        final plan =
            tester.renderObject<RenderTreeCanvas>(find.byType(TreeCanvas)).plan;
        final ids = plan.cards.keys.toList();
        for (var i = 0; i < ids.length; i++) {
          for (var j = i + 1; j < ids.length; j++) {
            expect(
              plan.cards[ids[i]]!.overlaps(plan.cards[ids[j]]!),
              isFalse,
              reason: '$lang: ${ids[i]} overlaps ${ids[j]}',
            );
          }
        }
      }
    });
  });

  group('Second round regressions', () {
    test('Truth of lines: recorded links are solid; only empty/waiting are dotted', () {
      // Mohan (recorded) + Add mother (empty) -> Rina (recorded) + Add sibling (empty)
      // Rina + Add spouse (empty) -> Add child (empty)
      const root = TreeSpot(
        'rina',
        parents: [
          TreeSpot('mohan'),
          TreeSpot('add_mother', waiting: true),
        ],
        parentPair: true,
        mates: [TreeMate('add_spouse', waiting: true)],
        siblings: [
          TreeSibling(TreeSpot('add_sib', waiting: true),
              parentIndices: [0, 1], waiting: true),
          TreeSibling(TreeSpot('real_sis'), parentIndices: [0]),
        ],
        kids: [
          TreeKid(TreeSpot('add_child', waiting: true), mate: 0),
        ],
      );
      final cells = {
        for (final id in treeOrder(root)) id: const TreeCell(100, face: 64),
      };
      final plan = layoutTree(root, cells, width: 104, gap: 16, bandHead: 34);
      final ring = plan.rings.singleWhere((r) => r.a == 'mohan' && r.b == 'add_mother');
      expect(ring.waiting, isFalse);

      // Mohan -> ring: SOLID
      final mohanToRing = plan.lines.singleWhere((l) =>
          l.kind == TreeLineKind.couple &&
          l.from.single == 'mohan' &&
          l.to == 'add_mother' &&
          l.points.last == ring.center);
      expect(mohanToRing.waiting, isFalse);

      // ring -> Add mother: DOTTED
      final ringToAddMother = plan.lines.singleWhere((l) =>
          l.kind == TreeLineKind.couple &&
          l.from.single == 'mohan' &&
          l.to == 'add_mother' &&
          l.points.first == ring.center);
      expect(ringToAddMother.waiting, isTrue);

      // ring -> Rina: SOLID
      expect(plan.lines.singleWhere((l) => l.to == 'rina').waiting, isFalse);
      // Mohan -> real sister: SOLID
      expect(plan.lines.singleWhere((l) => l.to == 'real_sis').waiting, isFalse);
      // ring -> Add brother or sister: DOTTED
      expect(plan.lines.singleWhere((l) => l.to == 'add_sib').waiting, isTrue);
      // Rina -> Add spouse: DOTTED
      expect(plan.lines.singleWhere((l) => l.to == 'add_spouse').waiting, isTrue);
      // ring -> Add child: DOTTED
      expect(plan.lines.singleWhere((l) => l.to == 'add_child').waiting, isTrue);
    });

    test('Multi-row Children band covers Kid0 through Kid7', () {
      final root = TreeSpot(
        'bina',
        mates: const [TreeMate('suresh')],
        kids: [
          for (var i = 0; i < 8; i++) TreeKid(TreeSpot('k$i'), mate: 0),
        ],
      );
      final cells = {
        for (final id in treeOrder(root)) id: const TreeCell(90, face: 60),
      };
      final plan = layoutTree(root, cells, width: 104, gap: 16, bandHead: 34);
      final kidsBand = plan.bands.singleWhere((b) => b.delta == 1);
      for (var i = 0; i < 8; i++) {
        final r = plan.cards['k$i']!;
        expect(r.top, greaterThanOrEqualTo(kidsBand.start + 8));
        expect(r.bottom, lessThanOrEqualTo(kidsBand.end - 8));
      }
      final gen0Band = plan.bands.singleWhere((b) => b.delta == 0);
      expect(kidsBand.start - gen0Band.end, greaterThanOrEqualTo(8));
    });

    test('Single grandparent line stays inside words-to-card range without gap', () {
      const root = TreeSpot(
        'bina',
        parents: [
          TreeSpot('hari', parents: [TreeSpot('dhan'), TreeSpot('maiti')], parentPair: true),
          TreeSpot('kamala', parents: [TreeSpot('karna')]),
        ],
        parentPair: true,
      );
      final cells = {
        'dhan': const TreeCell(126, face: 56), // has "In memory"
        'maiti': const TreeCell(126, face: 56), // has "In memory"
        'karna': const TreeCell(96, face: 56), // shorter — no "In memory"
        'hari': const TreeCell(104, face: 68),
        'kamala': const TreeCell(104, face: 68),
        'bina': const TreeCell(120, face: 76),
      };
      final plan = layoutTree(root, cells, width: 104, gap: 16, bandHead: 34);
      final karnaCard = plan.cards['karna']!;
      final karnaLine = plan.lines.singleWhere(
          (l) => l.from.length == 1 && l.from.single == 'karna' && l.to == 'kamala');
      expect(karnaCard.height, 126);
      expect(plan.cells['karna']!.card, 96);
      // Verify the line starts straight down from Karna's bottom center.
      expect(karnaLine.points.first.dx, karnaCard.center.dx);
      // And that the gap between Grandparents and Parents is clear (>= 8 px).
      final gpBand = plan.bands.singleWhere((b) => b.delta == -2);
      final pBand = plan.bands.singleWhere((b) => b.delta == -1);
      expect(pBand.start - gpBand.end, greaterThanOrEqualTo(8));
    });

    testWidgets('Find-me hides when I am in view and fades in when panned or zoomed away',
        (tester) async {
      final f = Family('bina')
        ..add('bina', 'बिना गुरुङ', 'Bina Gurung', gender: 'FEMALE')
        ..add('suresh', 'सुरेश थापा', 'Suresh Thapa', gender: 'MALE')
        ..marry('bina', 'suresh');
      final api = GenealogyApiService(
        client: MockClient((req) => f.answer(req)),
      )..setAuthToken(
          'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'u1'})))}.y');
      addTearDown(api.dispose);
      await pumpSmall(
        tester,
        ReadOnlyTreeScreen(
          asTab: true,
          rootPersonId: 'bina',
          myPersonId: 'bina',
          apiService: api,
        ),
        language: 'en',
        dark: false,
        width: 390,
        height: 844,
        scale: 1,
      );
      await tester.pumpAndSettle();

      final findMe = find.byKey(const ValueKey('tree-find-me'));
      double opacityOf() => tester
          .widget<AnimatedOpacity>(
              find.ancestor(of: findMe, matching: find.byType(AnimatedOpacity)))
          .opacity;
      bool excludedOf() => tester
          .widget<ExcludeSemantics>(find
              .ancestor(of: findMe, matching: find.byType(ExcludeSemantics))
              .first)
          .excluding;

      // On opening, I am in view at readable scale -> hidden & excluded from SR.
      expect(opacityOf(), 0);
      expect(excludedOf(), isTrue);

      // Zoom out below readable scale -> shown & reachable by SR.
      final viewer =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      final controller = viewer.transformationController!;
      controller.value = Matrix4.identity()..scaleByDouble(0.45, 0.45, 0.45, 1);
      await tester.pumpAndSettle();
      expect(opacityOf(), 1);
      expect(excludedOf(), isFalse);

      // Pan far away at readable scale -> still shown.
      controller.value = Matrix4.identity()
        ..translateByDouble(-600, -600, 0, 1)
        ..scaleByDouble(1, 1, 1, 1);
      await tester.pumpAndSettle();
      expect(opacityOf(), 1);
      expect(excludedOf(), isFalse);

      // Tapping find-me brings me back into view -> hidden again.
      await tester.tap(findMe);
      await tester.pumpAndSettle();
      expect(opacityOf(), 0);
      expect(excludedOf(), isTrue);

      // Extra pan room at bottom and right lets users move clear of +.
      final margin = viewer.boundaryMargin;
      expect(margin.right, greaterThan(margin.left));
      expect(margin.bottom, greaterThan(margin.top));
    });
  });
}
