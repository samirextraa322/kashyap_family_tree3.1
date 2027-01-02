import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/chat_group_management_screen.dart';
import 'package:kashyap_mobile/screens/follow_manager_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

Map<String, dynamic> _person(String id, String name) => {
      'id': id,
      'primaryNameNepali': name,
      'primaryNameEnglish': name,
      'gender': 'OTHER',
      'livingStatus': 'LIVING',
      'isClaimed': true,
      'generation': 3,
    };

Widget _app(Widget home, {String locale = 'en'}) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void main() {
  testWidgets('a group is made by typing a name and tapping relatives',
      (tester) async {
    final searches = <String?>[];
    final api = GenealogyApiService(client: MockClient((request) async {
      expect(request.url.path, '/genealogy/search');
      searches.add(request.url.queryParameters['query']);
      return jsonResponse({
        'items': [_person('a', 'Asha Test'), _person('b', 'Bina Test')]
      });
    }));
    addTearDown(api.dispose);
    Map<String, dynamic>? result;
    await tester.pumpWidget(_app(Builder(
        builder: (context) => TextButton(
            onPressed: () async => result = await showDialog(
                context: context,
                builder: (_) => PrivateChatGroupDialog(api: api)),
            child: const Text('open')))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final create = find.byKey(const Key('group-create'));
    expect(tester.widget<FilledButton>(create).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('group-name')), ' Dashain ');
    final finder = find.byKey(const Key('person-finder'));
    await tester.enterText(finder, 'As');
    await tester.enterText(finder, 'Asha');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(searches, ['Asha'], reason: 'typing searches once, when it stops');

    await tester.tap(find.byKey(const Key('person-finder-a')));
    await tester.pumpAndSettle();
    // A choice empties the box, so the next name is typed afresh.
    await tester.enterText(finder, 'Bina');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-finder-b')));
    await tester.pumpAndSettle();
    expect(find.text('Create group (2 added)'), findsOneWidget);
    await tester.tap(find.descendant(
        of: find.widgetWithText(InputChip, 'Bina Test'),
        matching: find.byTooltip('Remove')));
    await tester.pumpAndSettle();
    expect(find.byType(InputChip), findsOneWidget);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(result, {
      'type': 'GROUP',
      'title': 'Dashain',
      'description': '',
      'memberPersonIds': ['a'],
    });
  });

  testWidgets('a found relative is followed with one tap', (tester) async {
    final posts = <String>[];
    var followed = false;
    final api = GenealogyApiService(client: MockClient((request) async {
      switch (request.url.path) {
        case '/genealogy/branches':
          return jsonResponse([]);
        case '/genealogy/search':
          return jsonResponse({
            'items': [_person('a', 'Asha Test')]
          });
        case '/notifications/follows':
          if (request.method == 'POST') {
            posts.add(request.body);
            followed = true;
            return jsonResponse({'id': 'f'});
          }
          return jsonResponse([
            if (followed) {'id': 'f', 'targetType': 'PERSON', 'personId': 'a'}
          ]);
      }
      return jsonResponse({'message': 'hidden'}, 404);
    }))
      ..setAuthToken('session');
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(FollowManagerScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('person-finder')), 'Asha');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('person-finder-a')));
    await tester.pumpAndSettle();
    expect(posts.single, contains('"personId":"a"'));
    expect(find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.done), findsOneWidget);
  });
}
