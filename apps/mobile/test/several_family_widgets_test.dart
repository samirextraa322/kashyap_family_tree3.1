import 'package:kashyap_mobile/screens/family_code_join/family_code_tree_view.dart';
import 'native_session_test.dart' show jsonResponse;
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'tree_navigation_test.dart' show TreeApi, node;
import 'package:kashyap_mobile/models/tree_node.dart';
import 'dart:async';
import 'package:kashyap_mobile/services/family_places.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/widgets/family_places_view.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'several_family_foundation_test.dart' as foundation;
import 'support/pictures.dart';
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

class SlowSelectionStore extends MemoryFamilyPlacesStore {
  Completer<void>? pending;
  @override
  Future<void> write(String value) async {
    await pending?.future;
    await super.write(value);
  }
}

FamilyCodeJoinRequest request(
        [FamilyCodeJoinStatus status = FamilyCodeJoinStatus.waiting]) =>
    FamilyCodeJoinRequest(
      id: 'fictional-request',
      familyId: foundation.b,
      familyNameEnglish: 'Hill family',
      familyNameNepali: 'पहाड परिवार',
      codeId: 'fictional-code',
      accountId: 'fictional-account',
      kind: 'ADD_SELF',
      status: status,
      createdAt: '',
    );

Widget waiting(GenealogyApiService api,
        {FamilyCodeJoinStatus status = FamilyCodeJoinStatus.waiting}) =>
    HalfApprovedShell(
      api: api,
      initialRequest: request(status),
      preserveExistingFamily: true,
      initialTree: const FamilyCodeNamesTree(
          familyId: foundation.b,
          familyNameEnglish: 'Hill family',
          familyNameNepali: 'पहाड परिवार',
          peopleCount: 0,
          nodes: []),
      initialPosts: const [],
      initialEvents: const [],
      enablePolling: false,
      onApproved: () {},
      onEnded: (_) {},
      onSignOut: () async {},
    );

void main() {
  setUpAll(loadFonts);
  Future<void> directory(GenealogyApiService api, int count) async {
    await api.familyPlaces.capability(true);
    await api.familyPlaces.acceptDirectory({
      'families': [
        {
          'familyId': foundation.a,
          'personId': 'fictional-a',
          'nameEnglish': 'River family',
          'nameNepali': 'नदी परिवार',
          'ownName': 'Mira Karki',
          'ownNameNepali': 'मीरा कार्की',
          'placeRole': 'OWNER',
          'isActive': true
        },
        if (count > 1)
          {
            'familyId': foundation.b,
            'personId': 'fictional-b',
            'nameEnglish': 'Hill family',
            'nameNepali': 'पहाड परिवार'
          },
      ]
    });
  }

  testWidgets('R14 server own name role and quiet action rows', (tester) async {
    final api = foundation.makeApi((_) async => foundation.answer({}));
    await directory(api, 2);
    await pumpSmall(
        tester, Scaffold(body: FamilyPlacesView(api: api, profile: true)),
        language: 'en', dark: false, scale: 1);
    expect(find.text('You are Mira Karki · Owner'), findsOneWidget);
    expect(find.textContaining('unavailable'), findsNothing);
    expect(find.text('Leave family'), findsNothing);
    expect(find.widgetWithText(TextButton, 'Join another'), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('Open now'), findsOneWidget);
    expect(find.text('Start a family'), findsNothing);
  });

  testWidgets('R14 waiting card has gold dashed circle and server people count',
      (tester) async {
    final api = foundation.makeApi((_) async => foundation.answer({}));
    await directory(api, 2);
    await api.familyPlaces.acceptDirectory({
      'families': [
        {
          'familyId': foundation.a,
          'nameEnglish': 'River family',
          'isActive': true,
          'visiblePeopleCount': 34
        },
        {
          'familyId': foundation.b,
          'nameEnglish': 'Hill family',
          'placeRole': 'WAITING',
          'ownName': 'Anita Rai',
          'visiblePeopleCount': 18
        },
      ]
    });
    await pumpSmall(tester, Scaffold(body: FamilyPlacesView(api: api)),
        language: 'en', dark: false, scale: 1);
    expect(find.text('Open now'), findsOneWidget);
    expect(find.text('Waiting'), findsOneWidget);
    expect(find.text('34 people'), findsOneWidget);
    expect(find.text('You are Anita Rai · 18 people'), findsOneWidget);
    expect(find.textContaining('Anita Rai · Waiting'), findsNothing);
    expect(find.text('H'), findsOneWidget);
    expect(find.text('HF'), findsNothing);
    expect(
        tester
            .widget<FamilyCodeFaceCircle>(find.byType(FamilyCodeFaceCircle))
            .waiting,
        isTrue);
  });

  for (final look in looks) {
    testWidgets('R16 waiting has one label and one family letter ${look.name}',
        (tester) async {
      final api = foundation.makeApi((_) async => foundation.answer({}));
      await api.familyPlaces.capability(true);
      await api.familyPlaces.acceptDirectory({
        'families': [
          {
            'familyId': foundation.a,
            'nameEnglish': 'Karki family',
            'nameNepali': 'कार्की परिवार',
            'isActive': true,
          },
          {
            'familyId': foundation.b,
            'nameEnglish': 'Anita family',
            'nameNepali': 'अनिता परिवार',
            'ownName': 'Anita Rai',
            'ownNameNepali': 'अनिता राई',
            'placeRole': 'WAITING',
            'visiblePeopleCount': 18,
          },
        ],
      });
      await pumpSmall(tester, Scaffold(body: FamilyPlacesView(api: api)),
          language: look.language, dark: look.dark);
      final nepali = look.language == 'ne';
      expect(find.text(nepali ? 'पर्खँदै' : 'Waiting'), findsOneWidget);
      expect(find.textContaining(nepali ? 'अनिता राई' : 'Anita Rai'),
          findsOneWidget);
      expect(find.text(nepali ? 'अ' : 'A'), findsOneWidget);
      expect(find.text('AF'), findsNothing);
      expect(find.text('K'), nepali ? findsNothing : findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('R14 family picture removal is in owner menu only',
      (tester) async {
    final calls = <String>[];
    final api = foundation.makeApi((request) async {
      calls.add('${request.method} ${request.url.path}');
      return foundation.answer(request.method == 'DELETE'
          ? {'removed': true}
          : {
              'families': [
                {
                  'familyId': foundation.a,
                  'personId': 'fictional-a',
                  'nameEnglish': 'River family',
                  'placeRole': 'OWNER'
                },
                {
                  'familyId': foundation.b,
                  'personId': 'fictional-b',
                  'nameEnglish': 'Hill family',
                  'placeRole': 'MEMBER'
                },
              ]
            });
    });
    await directory(api, 2);
    await api.familyPlaces.acceptDirectory({
      'families': [
        {
          'familyId': foundation.a,
          'personId': 'fictional-a',
          'nameEnglish': 'River family',
          'placeRole': 'OWNER',
          'pictureUrl': '/families/${foundation.a}/picture?assetId=fictional'
        },
        {
          'familyId': foundation.b,
          'personId': 'fictional-b',
          'nameEnglish': 'Hill family',
          'placeRole': 'MEMBER'
        },
      ]
    });
    await pumpSmall(
        tester, Scaffold(body: FamilyPlacesView(api: api, profile: true)),
        language: 'en', dark: false, scale: 1);
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.moreAcross).last);
    await tester.pumpAndSettle();
    expect(find.text('Family photo'), findsNothing);
    Navigator.pop(tester.element(find.text('Leave family')));
    await tester.pumpAndSettle();
    await tester.tap(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.moreAcross).first);
    await tester.pumpAndSettle();
    expect(find.text('Family photo'), findsOneWidget);
    await tester.tap(find.text('Remove photo'));
    await tester.pumpAndSettle();
    expect(calls, contains('DELETE /families/${foundation.a}/picture'));
    expect(api.familyPlaces.places.first.photoUrl, isNull);
  });

  testWidgets('R14 long Tree family title stays one line beside arrow',
      (tester) async {
    final api = foundation.makeApi((_) async => foundation.answer({}));
    await directory(api, 2);
    await api.familyPlaces.acceptDirectory({
      'families': [
        {
          'familyId': foundation.a,
          'nameEnglish': 'A very long fictional family name across the hills'
        },
        {'familyId': foundation.b, 'nameEnglish': 'Hill family'},
      ]
    });
    await pumpSmall(
        tester,
        Scaffold(
            body: SizedBox(
                width: 180,
                child: FamilyPlaceTitle(api: api, legacy: const Text('Tree')))),
        language: 'en',
        dark: false,
        scale: 1);
    final title = tester.widget<Text>(
        find.text('A very long fictional family name across the hills'));
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
  });

  testWidgets('R14 one family keeps legacy title; join is capability gated',
      (tester) async {
    final api = foundation.makeApi((_) async => foundation.answer({}));
    await pumpSmall(
        tester,
        Scaffold(
            body:
                FamilyPlaceTitle(api: api, legacy: const Text('Family tree'))),
        language: 'en',
        dark: false);
    expect(find.text('Family tree'), findsOneWidget);
    expect(find.byType(TextButton), findsNothing);
    await directory(api, 1);
    await tester.pump();
    expect(find.text('Family tree'), findsOneWidget);
    await pumpSmall(
        tester, Scaffold(body: FamilyPlacesView(api: api, profile: true)),
        language: 'en', dark: false);
    expect(find.text('Join another'), findsOneWidget);
    expect(find.text('My families'), findsOneWidget);
    expect(find.text('Start a family'), findsNothing);
  });
  testWidgets('R14 switch while selection is saving disables further actions',
      (tester) async {
    final store = SlowSelectionStore();
    final api = foundation.makeApi((_) async => foundation.answer({}),
        selection: store);
    await directory(api, 2);
    store.pending = Completer<void>();
    await pumpSmall(
        tester,
        Scaffold(
            body: SingleChildScrollView(
                child: FamilyPlacesView(api: api, profile: true))),
        language: 'en',
        dark: false,
        scale: 1);
    await tester.tap(find.text('Hill family'));
    await tester.pump();
    expect(find.text('Please wait…'), findsOneWidget);
    expect(
        tester
            .widget<PopupMenuButton<String>>(
                find.byType(PopupMenuButton<String>).first)
            .enabled,
        isFalse);
    store.pending!.complete();
    await tester.pumpAndSettle();
    expect(api.familyPlaces.chosenFamilyId, foundation.b);
  });
  testWidgets('R14 Tree title switches without removing menu or chat',
      (tester) async {
    final api = TreeApi();
    addTearDown(api.dispose);
    api.familyPlaces.accountChanged('fictional');
    await directory(api, 2);
    await pumpSmall(
        tester,
        ReadOnlyTreeScreen(
            apiService: api,
            rootPersonId: 'root',
            asTab: true,
            actions: const [Icon(Icons.chat_outlined, semanticLabel: 'Chat')]),
        language: 'en',
        dark: false,
        scale: 1);
    await tester.pumpAndSettle();
    expect(find.text('River family'), findsOneWidget);
    expect(find.byKey(const ValueKey('tree-menu')), findsOneWidget);
    expect(find.bySemanticsLabel('Chat'), findsOneWidget);
    await tester.tap(find.text('River family'));
    await tester.pumpAndSettle();
    expect(find.text('Hill family'), findsOneWidget);
    await tester.tap(find.text('Hill family'));
    await tester.pumpAndSettle();
    expect(api.familyPlaces.chosenFamilyId, foundation.b);
    expect(find.text('Hill family'), findsOneWidget);
  });
  testWidgets('R14 switch reloads Tree using the chosen place person',
      (tester) async {
    final api = TreeApi();
    addTearDown(api.dispose);
    api.familyPlaces.accountChanged('fictional');
    await directory(api, 2);
    final pending = Completer<TreeNode>();
    api.response =
        (id) async => id == 'fictional-a' ? await pending.future : node(id);
    await pumpSmall(tester, PersonSearchScreen(apiService: api),
        language: 'en', dark: false, scale: 1);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tree').last);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ReadOnlyTreeScreen>(find.byType(ReadOnlyTreeScreen))
            .rootPersonId,
        'fictional-a');
    await api.familyPlaces.choose(foundation.b);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ReadOnlyTreeScreen>(find.byType(ReadOnlyTreeScreen))
            .rootPersonId,
        'fictional-b');
    expect(api.calls.last.id, 'fictional-b');
    pending.complete(node('late-old-family'));
    await tester.pumpAndSettle();
    expect(find.text('late-old-family'), findsNothing);
  });
  testWidgets(
      'R14 joining second place reveals switch without changing selection',
      (tester) async {
    final api = foundation.makeApi((_) async => foundation.answer({}));
    await directory(api, 1);
    await pumpSmall(
        tester,
        Scaffold(
            body:
                FamilyPlaceTitle(api: api, legacy: const Text('Family tree'))),
        language: 'en',
        dark: false);
    expect(find.text('Family tree'), findsOneWidget);
    await directory(api, 2);
    await tester.pumpAndSettle();
    expect(find.text('River family'), findsOneWidget);
    expect(api.familyPlaces.chosenFamilyId, foundation.a);
  });
  for (final look in looks) {
    testWidgets('R14 two families ${look.name} 200 percent', (tester) async {
      final api = foundation.makeApi((_) async => foundation.answer({}));
      await directory(api, 2);
      final treeApi = TreeApi();
      addTearDown(treeApi.dispose);
      treeApi.familyPlaces.accountChanged('fictional');
      await directory(treeApi, 2);
      treeApi.response =
          (_) async => node(look.language == 'ne' ? 'नदी' : 'River');
      await pumpSmall(
          tester,
          ReadOnlyTreeScreen(
              apiService: treeApi,
              rootPersonId: 'fictional-a',
              asTab: true,
              actions: const [
                Icon(Icons.chat_outlined, semanticLabel: 'Chat')
              ]),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'r14-tree-${look.name}');
      await pumpSmall(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: FamilyPlacesView(api: api, profile: true)))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      expect(find.text(look.language == 'ne' ? 'नदी परिवार' : 'River family'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
      await picture(tester, 'r14-profile-${look.name}');
      await pumpSmall(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: FamilyPlacesView(api: api)))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'r14-switch-${look.name}');
      await pumpSmall(tester, EnterFamilyCodeScreen(api: api),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'r14-join-${look.name}');
      await pumpSmall(tester, waiting(api),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'r14-waiting-${look.name}');

      await pumpSmall(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: FamilyPlacesView(api: api, profile: true))),
          language: look.language,
          dark: look.dark);

      await tester.ensureVisible(
          find.text(look.language == 'ne' ? 'पहाड परिवार' : 'Hill family'));
      await tester.tap(
          find.text(look.language == 'ne' ? 'पहाड परिवार' : 'Hill family'));
      await tester.pumpAndSettle();
      expect(api.familyPlaces.chosenFamilyId, foundation.b);
    });
  }
  for (final refused in [false, true]) {
    testWidgets('R14 leave owner refusal $refused', (tester) async {
      final api = foundation.makeApi((_) async => foundation.answer(
          refused ? {'errorCode': 'FAMILY_HAND_OVER_FIRST'} : {'success': true},
          refused ? 409 : 200));
      await directory(api, 2);
      await pumpSmall(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: FamilyPlacesView(api: api, profile: true))),
          language: 'en',
          dark: false,
          scale: 1);
      expect(find.text('Leave family'), findsNothing);
      await tester.tap(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.moreAcross).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Leave family').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('Your posts stay'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave family').last);
      await tester.pumpAndSettle();
      if (refused) {
        expect(
            find.text('First make somebody else the owner.'), findsOneWidget);
        expect(api.familyPlaces.places.length, 2);
      } else {
        expect(api.familyPlaces.contains(foundation.a), isFalse);
      }
    });
  }
  testWidgets(
      'R14 ended second-family request preserves existing family copies',
      (tester) async {
    final api = foundation.makeApi((_) async => foundation.answer({}));
    await directory(api, 1);
    await api.lastSeen.put('/community/posts', ['fictional saved post']);
    await pumpSmall(tester, waiting(api, status: FamilyCodeJoinStatus.declined),
        language: 'en', dark: false, scale: 1);
    await tester.pumpAndSettle();
    expect((await api.lastSeen.get('/community/posts'))?.value,
        ['fictional saved post']);
    expect(api.familyPlaces.chosenFamilyId, foundation.a);
  });
  testWidgets('R14 join reopens an existing waiting request', (tester) async {
    final api = foundation.makeApi((_) async => jsonResponse({
          'items': [
            {
              'id': 'fictional-request',
              'familyId': foundation.b,
              'familyNameEnglish': 'Hill family',
              'familyNameNepali': 'पहाड परिवार',
              'codeId': 'fictional-code',
              'accountId': 'fictional-account',
              'kind': 'ADD_SELF',
              'status': 'WAITING',
              'createdAt': '',
            }
          ]
        }));
    await directory(api, 1);
    await pumpSmall(
        tester, Scaffold(body: FamilyPlacesView(api: api, profile: true)),
        language: 'en', dark: false, scale: 1);
    await tester.tap(find.text('Join another'));
    await tester.pumpAndSettle();
    expect(find.byType(HalfApprovedShell), findsOneWidget);
    expect(find.byType(EnterFamilyCodeScreen), findsNothing);
    expect(api.familyPlaces.chosenFamilyId, foundation.a);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('R14 existing member opens existing code and QR join flow',
      (tester) async {
    final api = foundation.makeApi((request) async => foundation
        .answer({}, request.url.path == '/families/mine' ? 403 : 200));
    await directory(api, 1);
    await pumpSmall(
        tester, Scaffold(body: FamilyPlacesView(api: api, profile: true)),
        language: 'en', dark: false, scale: 1);
    await tester.tap(find.text('Join another'));
    await tester.pumpAndSettle();
    expect(find.byType(EnterFamilyCodeScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(EnterFamilyCodeScreen)))
        .pop(request());
    await tester.pumpAndSettle();
    expect(find.byType(HalfApprovedShell), findsOneWidget);
    expect(api.familyPlaces.chosenFamilyId, foundation.a);
    tester
        .widget<HalfApprovedShell>(find.byType(HalfApprovedShell))
        .onApproved();
    await tester.pumpAndSettle();
    expect(find.byType(HalfApprovedShell), findsNothing);
    expect(find.text('You do not have permission to do this.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
