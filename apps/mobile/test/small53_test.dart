import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/screens/branches/branch_detail_screen.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/widgets/add_relative.dart';

import 'native_session_test.dart' show jsonResponse;
import 'start_family_test.dart' show family;
import 'start_right_test.dart' show Server;
import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);
  for (final look in looks) {
    testWidgets('NEXT-53 relative context ${look.name}', (tester) async {
      final api = Server().api();
      addTearDown(api.dispose);
      await pumpSmall(
          tester,
          Builder(
              builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => showAddRelative(context,
                            api: api,
                            personId: 'nisha',
                            personName:
                                look.language == 'ne' ? 'निशा' : 'Nisha',
                            type: 'ADD_PARENT'),
                        child: const Text('Open')),
                  )),
          language: look.language,
          dark: look.dark);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await picture(tester, 'relative-${look.name}');
      expect(
          find.textContaining(
              look.language == 'ne' ? 'निशाको' : "Nisha's parent"),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
    testWidgets('NEXT-53 privacy history ${look.name}', (tester) async {
      final changes = [
        for (final kind in ['MADE_PRIVATE', 'MADE_OPEN'])
          {
            'changeId': kind,
            'kind': kind,
            'branchNameEnglish': 'Example branch',
            'branchNameNepali': 'परीक्षण शाखा',
            'peopleCount': null,
            'byNameEnglish': 'Mina Example',
            'byNameNepali': 'मीना परीक्षण',
            'madeAt': '2026-12-20T06:00:00.000Z',
            'undoUntil': '',
            'canUndo': false,
          }
      ];
      final server = Server();
      server.on = (req) {
        if (req.url.path.endsWith('/branch-changes')) {
          return jsonResponse({'changes': changes});
        }
        if (req.url.path == '/family-branches/example') {
          return jsonResponse({
            'branchId': 'example',
            'familyId': 'family-1',
            'nameEnglish': 'Example branch',
            'nameNepali': 'परीक्षण शाखा',
            'isPrivate': false,
            'isMember': true,
            'canManage': true,
            'isAdmin': false,
            'peopleCount': 0,
            'version': 1,
            'admins': [],
            'members': [],
          });
        }
        return null;
      };
      final api = server.api();
      addTearDown(api.dispose);
      await pumpSmall(tester, BranchDetailScreen(api: api, branchId: 'example'),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      await tester
          .ensureVisible(find.byKey(const Key('branch-change-MADE_PRIVATE')));
      await tester.pumpAndSettle();
      await picture(tester, 'privacy-history-${look.name}');
      await tester
          .ensureVisible(find.byKey(const Key('branch-change-MADE_OPEN')));
      await tester.pumpAndSettle();
      await picture(tester, 'privacy-history-open-${look.name}');
      expect(
          find.textContaining(
              look.language == 'ne' ? 'निजी बनाइयो' : 'made private'),
          findsOneWidget);
      expect(
          find.textContaining(
              look.language == 'ne' ? 'खुला बनाइयो' : 'made open'),
          findsOneWidget);
      expect(find.textContaining(look.language == 'ne' ? '११:४५' : '11:45'),
          findsNWidgets(2));
      expect(
          find.textContaining(
              look.language == 'ne' ? 'मीना परीक्षण' : 'Mina Example'),
          findsNWidgets(2));
      expect(find.text('People hidden'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final relation in [
    (type: 'ADD_CHILD', label: 'child'),
    (type: 'ADD_SPOUSE', label: 'spouse'),
    (type: 'ADD_SIBLING', label: 'brother or sister'),
  ]) {
    testWidgets('NEXT-53 sheet names whose ${relation.label}', (tester) async {
      final api = Server().api();
      addTearDown(api.dispose);
      await pumpSmall(
          tester,
          Builder(
              builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => showAddRelative(context,
                            api: api,
                            personId: 'nisha',
                            personName: 'Nisha',
                            type: relation.type),
                        child: const Text('Open')),
                  )),
          language: 'en',
          dark: false);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.textContaining("Nisha's ${relation.label}"), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  for (final look in looks) {
    testWidgets(
        'NEXT-53 ancestor suggestions keep free search and choice ${look.name}',
        (tester) async {
      final server = Server();
      server.on = (req) {
        if (req.url.path.endsWith('/branch-ancestors')) {
          return jsonResponse({
            'ancestors': [
              {
                'personId': 'old',
                'nameNepali': 'जेठो परीक्षण',
                'nameEnglish': 'Older Example'
              },
              {
                'personId': 'young',
                'nameNepali': 'कान्छो परीक्षण',
                'nameEnglish': 'Younger Example'
              },
            ]
          });
        }
        if (req.url.path.endsWith('/branches/preview')) {
          return jsonResponse({'peopleCount': 3, 'byChild': []});
        }
        return null;
      };
      final api = server.api();
      addTearDown(api.dispose);
      await pumpSmall(
          tester,
          NewBranchScreen(
              api: api,
              family: Family.fromJson(
                  family(ne: 'परीक्षण परिवार', en: 'Example Family'))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'ancestor-suggestions-${look.name}');
      final older = look.language == 'ne' ? 'जेठो परीक्षण' : 'Older Example';
      final younger =
          look.language == 'ne' ? 'कान्छो परीक्षण' : 'Younger Example';
      expect(find.text(older), findsOneWidget);
      expect(tester.getTopLeft(find.text(older)).dy,
          lessThan(tester.getTopLeft(find.text(younger)).dy));
      expect(find.byKey(const Key('person-finder')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('person-finder')));
      await tester.pumpAndSettle();
      await picture(tester, 'ancestor-search-${look.name}');
      await tester.ensureVisible(find.text(younger));
      await tester.tap(find.text(younger));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const Key('new-branch-change-ancestor')), findsOneWidget);
      expect(find.text(younger), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
