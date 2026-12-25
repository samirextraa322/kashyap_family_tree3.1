import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/person_avatar.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

Map<String, dynamic> _relation(String id, String en, String ne, String gender) => {
      'id': 'link-$id',
      'personId': id,
      'parentType': 'BIOLOGICAL',
      'status': 'CURRENT',
      'person': {
        'id': id,
        'primaryNameEnglish': en,
        'primaryNameNepali': ne,
        'gender': gender,
      },
    };

GenealogyApiService _api({bool fail = false, bool alone = false}) {
  final api = GenealogyApiService(client: MockClient((request) async {
    return switch (request.url.path) {
      '/profile/me' => jsonResponse({'personId': 'me'}),
      '/genealogy/people/me' => fail
          ? jsonResponse({}, 500)
          : jsonResponse({
              'id': 'me',
              'primaryNameEnglish': 'Maya Example',
              'primaryNameNepali': 'माया नमुना',
              'gender': 'FEMALE',
              'parents': alone
                  ? []
                  : [_relation('father', 'Govinda Example', 'गोविन्द नमुना', 'MALE')],
              'spouses': [],
              'children': alone
                  ? []
                  : [_relation('child', 'Asha Example', 'आशा नमुना', 'FEMALE')],
            }),
      _ => jsonResponse({'items': []}),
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
  for (final (locale, name, role, add) in [
    ('en', 'Govinda', 'Father', 'Add relative'),
    ('ne', 'गोविन्द', 'बुबा', 'नातेदार थप्नुहोस्'),
  ]) {
    testWidgets('My family shows the closest relatives and Add relative ($locale)',
        (tester) async {
      await tester.pumpWidget(_app(MyFamilyScreen(api: _api()), locale));
      await tester.pumpAndSettle();
      expect(find.byType(PersonAvatar), findsNWidgets(2));
      expect(find.text(name), findsOneWidget);
      expect(find.text(role), findsOneWidget);
      expect(find.text(add), findsOneWidget);
      // The relatives stand above the links.
      expect(tester.getTopLeft(find.text(add)).dy,
          lessThan(tester.getTopLeft(find.byType(ListTile).first).dy));
      await tester.tap(find.byKey(const ValueKey('my-family-person-father')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PersonDetailScreen), findsOneWidget);
    });
  }

  testWidgets('with nobody recorded it says so and still offers Add relative',
      (tester) async {
    await tester.pumpWidget(_app(MyFamilyScreen(api: _api(alone: true)), 'en'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No relatives to show here'), findsOneWidget);
    await tester.tap(find.byKey(const Key('my-family-add-relative')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('a failed read is not called "no relatives"', (tester) async {
    await tester.pumpWidget(_app(MyFamilyScreen(api: _api(fail: true)), 'en'));
    await tester.pumpAndSettle();
    expect(find.text('We could not load your family just now.'), findsOneWidget);
    expect(find.textContaining('No relatives'), findsNothing);
    expect(find.text('Family connections'), findsOneWidget);
  });

  for (final look in looks) {
    testWidgets('fits a small phone ${look.name}', (tester) async {
      await loadFonts();
      await pumpSmall(tester, MyFamilyScreen(api: _api()),
          language: look.language, dark: look.dark, height: 1400);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await picture(tester, 'my-family-${look.name}');
    });
  }
}
