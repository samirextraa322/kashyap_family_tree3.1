import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/kinship_path_sheet.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';

import 'native_session_test.dart' show jsonResponse;

Map<String, dynamic> _person(String id, String name,
        {List<Object> children = const [], String? photo}) =>
    {
      'id': id,
      'primaryNameEnglish': name,
      'primaryNameNepali': name,
      'gender': 'FEMALE',
      'photoVersion': photo,
      'children': children,
    };

GenealogyApiService _api() {
  final api = GenealogyApiService(client: MockClient((request) async {
    return switch (request.url.path) {
      '/genealogy/people/parent' => jsonResponse(_person('parent', 'Govinda Example',
          children: [
            {
              'id': 'link',
              'personId': 'me',
              'person': _person('me', 'Maya Example'),
            }
          ])),
      '/genealogy/people/me' =>
        jsonResponse(_person('me', 'Maya Example', photo: 'v1')),
      '/genealogy/people/parent/path' => jsonResponse({
          'path': {
            'nodes': [
              {'personId': 'me'},
              {'personId': 'parent'}
            ],
            'steps': ['parent'],
            'hops': 1,
          }
        }),
      _ => jsonResponse({}, 404),
    };
  }))
    ..setAuthToken(
        'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'account'})))}.x');
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget home, String locale) => MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void main() {
  for (final (locale, you) in [('en', 'You'), ('ne', 'तपाईं')]) {
    testWidgets('on a relative’s page the reader’s own row says You ($locale)',
        (tester) async {
      tester.view.physicalSize = const Size(400, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(
          PersonDetailScreen(
              personId: 'parent', apiService: _api(), viewerPersonId: 'me'),
          locale));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(ListTile), matching: find.text(you)),
          findsOneWidget);
    });
  }

  testWidgets('"How are we related?" asks for the reader’s own photo',
      (tester) async {
    final api = _api();
    await tester.pumpWidget(_app(
        Scaffold(
            body: KinshipPathSheet(
                api: api,
                targetPersonId: 'parent',
                targetDisplayName: 'Govinda Example',
                onOpenFamilyConnections: () {})),
        'en'));
    await tester.pumpAndSettle();
    final mine = tester.widget<PersonAvatar>(find.byType(PersonAvatar).first);
    expect((mine.personId, mine.photoVersion), ('me', 'v1'));
    // Letters come from the name, not from "You".
    expect(mine.name, 'Maya Example');
    expect(find.text('You'), findsOneWidget);
  });
}
