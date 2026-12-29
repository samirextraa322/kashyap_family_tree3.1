import 'dart:io';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/read_only_tree_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'several_family_foundation_test.dart' as f;
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'tree_navigation_test.dart' show TreeApi, node;
import 'support/pictures.dart';
import 'native_session_test.dart' show jsonResponse;

Future<void> ownerDirectory(GenealogyApiService api) async {
  await api.familyPlaces.capability(true);
  await api.familyPlaces.acceptDirectory({'families': [
    {'familyId': f.a, 'personId': 'mira', 'nameEnglish': 'Karki family', 'nameNepali': 'कार्की परिवार', 'ownName': 'Mira Karki', 'ownNameNepali': 'मीरा कार्की', 'placeRole': 'OWNER', 'isActive': true},
    {'familyId': f.b, 'personId': 'mira-b', 'nameEnglish': 'Adhikari family', 'nameNepali': 'अधिकारी परिवार', 'ownName': 'Mira Adhikari', 'ownNameNepali': 'मीरा अधिकारी', 'placeRole': 'MEMBER'},
  ]});
}
void main() {
  setUpAll(loadFonts);
  for (final ne in [false, true]) {
    testWidgets('R14 owner 390x844 ${ne ? 'ne' : 'en'}', (tester) async {
      debugDisableShadows = false;
      try {
      final api = f.makeApi((request) async => jsonResponse(request.url.path.endsWith('/capabilities')
        ? {'severalFamilies': true}
        : request.url.path.endsWith('/profile/me')
          ? {'personId': 'mira', 'person': {'primaryNameEnglish': 'Mira Karki', 'primaryNameNepali': 'मीरा कार्की'}, 'privacy': {}}
          : {'items': []}));
      await ownerDirectory(api);
      final tree = TreeApi();
      addTearDown(tree.dispose);
      tree.familyPlaces.accountChanged('fictional');
      await ownerDirectory(tree);
      tree.response = (_) async => node(ne ? 'मीरा' : 'Mira',
        ancestors: [node(ne ? 'कमल' : 'Kamal'), node(ne ? 'सरीता' : 'Sarita')],
        spouses: [node(ne ? 'अनिल' : 'Anil')], children: [node(ne ? 'निरा' : 'Nira'), node(ne ? 'रोहन' : 'Rohan')]);
      final screens = <String, Widget>{
        'switch': ReadOnlyTreeScreen(apiService: tree, rootPersonId: 'mira', asTab: true, actions: const [Icon(Icons.chat_outlined)]),
        'tree': ReadOnlyTreeScreen(apiService: tree, rootPersonId: 'mira', asTab: true, actions: const [Icon(Icons.chat_outlined)]),
        'profile': Scaffold(body: MemberAccountScreen(api: api), bottomNavigationBar: HeritageNavigation(selected: AppTab.profile, onSelect: (_) {})),
        'join': EnterFamilyCodeScreen(api: api, initialCode: 'ADH7K4M9', initialPreview: const FamilyCodePreview(familyId: f.b, familyNameEnglish: 'Adhikari family', familyNameNepali: 'अधिकारी परिवार', peopleCount: 18, stage: 'OPEN')),
        'waiting': HalfApprovedShell(api: api, preserveExistingFamily: true, enablePolling: false,
          initialRequest: const FamilyCodeJoinRequest(id: 'fictional-request', familyId: f.b,
            familyNameEnglish: 'Adhikari family', familyNameNepali: 'अधिकारी परिवार',
            proposedName: 'Mira Adhikari', proposedNameLanguage: 'en',
            codeId: 'fictional-code', accountId: 'fictional-account', kind: 'ADD_SELF', status: FamilyCodeJoinStatus.waiting, createdAt: ''),
          initialTree: const FamilyCodeNamesTree(familyId: f.b, peopleCount: 0, nodes: []),
          initialPosts: const [], initialEvents: const [], onApproved: () {}, onEnded: (_) {}, onSignOut: () async {}),
      };
      for (final entry in screens.entries) {
        await tester.pumpWidget(const SizedBox.shrink());
        await pumpSmall(tester, Builder(builder: (context) => Theme(data: AppTheme.tabLook(Theme.of(context)), child: entry.value)), language: ne ? 'ne' : 'en', dark: ne, width: 390, height: 844, scale: 1);
        tester.view.devicePixelRatio = 2;
        tester.view.physicalSize = const Size(780, 1688);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pumpAndSettle();
        if (entry.key == 'switch') {
          await tester.tap(find.text(ne ? 'कार्की परिवार' : 'Karki family'));
          await tester.pumpAndSettle();
        }
        if (entry.key == 'profile') expect(find.text('We couldn’t open your profile.'), findsNothing);
        expect(tester.takeException(), isNull);
        if (pictureDir.isNotEmpty) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(find.byType(RepaintBoundary).first);
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await Directory(pictureDir).create(recursive: true);
            await File('$pictureDir/${entry.key}-${ne ? 'ne' : 'en'}.png').writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      }
      } finally { debugDisableShadows = true; }
    });
  }
}
