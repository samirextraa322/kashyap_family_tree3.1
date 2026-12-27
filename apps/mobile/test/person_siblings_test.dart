import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/home_dashboard.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/services/close_family.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/relation_to_me.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart';

Map<String, dynamic> _link(String id, String en, String ne, String gender,
        {bool spouse = false}) =>
    {
      'id': 'link-$id',
      if (spouse) 'spousePersonId': id else 'personId': id,
      if (spouse) 'status': 'CURRENT' else 'parentType': 'BIOLOGICAL',
      'person': {
        'id': id,
        'primaryNameEnglish': en,
        'primaryNameNepali': ne,
        'gender': gender,
        'livingStatus': 'LIVING',
      },
    };

Map<String, dynamic> _meJson({bool includeSiblings = true}) => {
      'id': 'me',
      'primaryNameEnglish': 'Maya Example',
      'primaryNameNepali': 'माया नमुना',
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
      'parents': [
        _link('parent-1', 'Govinda Example', 'गोविन्द नमुना', 'MALE'),
      ],
      'spouses': [
        _link('spouse-1', 'Bikram Example', 'विक्रम नमुना', 'MALE', spouse: true),
      ],
      'children': [
        _link('child-1', 'Asha Example', 'आशा नमुना', 'FEMALE'),
      ],
      if (includeSiblings)
        'siblings': [
          _link('sib-1', 'Kiran Example', 'किरण नमुना', 'MALE'),
          _link('sib-2', 'Sita Example', 'सीता नमुना', 'FEMALE'),
        ],
    };

GenealogyApiService _api({
  bool includeSiblings = true,
  List<Map<String, dynamic>> invitable = const [],
}) {
  final api = GenealogyApiService(client: MockClient((request) async {
    return switch (request.url.path) {
      '/capabilities' => jsonResponse({'relativeInvites': true}),
      '/profile/me' => jsonResponse({'personId': 'me'}),
      '/genealogy/people/me' =>
        jsonResponse(_meJson(includeSiblings: includeSiblings)),
      '/relative-invitations' => jsonResponse({
          'relatives': invitable,
          'replies': [],
        }),
      _ => jsonResponse({'items': []}),
    };
  }))
    ..setAuthToken(
        'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'account'})))}.x');
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget home, String locale, {double textScale = 2.0}) => MediaQuery(
      data: MediaQueryData(
        size: const Size(320, 900),
        textScaler: TextScaler.linear(textScale),
      ),
      child: MaterialApp(
        theme: AppTheme.theme,
        locale: Locale(locale),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: home,
      ),
    );

void main() {
  setUpAll(loadFonts);

  test('PersonDetail parses optional siblings and defaults missing to empty',
      () {
    final without = PersonDetail.fromJson(_meJson(includeSiblings: false));
    expect(without.siblings, isEmpty);

    final withSib = PersonDetail.fromJson(_meJson(includeSiblings: true));
    expect(withSib.siblings.map((s) => s.targetPersonId).toList(),
        ['sib-1', 'sib-2']);
  });

  test('closeFamilyOf puts siblings after parents, spouses and children', () {
    final me = PersonDetail.fromJson(_meJson());
    expect(closeFamilyOf(me).map((p) => p.id).toList(), [
      'parent-1',
      'spouse-1',
      'child-1',
      'sib-1',
      'sib-2',
    ]);
    final roles = closeFamilyRoles(me);
    expect(roles['sib-1'], RelationToMe.parentsChild);
    expect(roles['sib-2'], RelationToMe.parentsChild);
    expect(
      closeRoleLabel(RelationToMe.parentsChild, nepali: false, gender: Gender.male),
      'Brother or sister',
    );
    expect(
      closeRoleLabel(RelationToMe.parentsChild, nepali: false, gender: Gender.female),
      'Brother or sister',
    );
    expect(
      closeRoleLabel(RelationToMe.parentsChild, nepali: true, gender: Gender.male),
      'दाजुभाइ वा दिदीबहिनी',
    );
    expect(
      closeRoleLabel(RelationToMe.parentsChild, nepali: true, gender: Gender.female),
      'दाजुभाइ वा दिदीबहिनी',
    );
  });

  test('relationToMe recognises a sibling link directly when present', () {
    final me = PersonDetail.fromJson(_meJson());
    final sib = PersonDetail.fromJson({
      'id': 'sib-1',
      'primaryNameEnglish': 'Kiran Example',
      'primaryNameNepali': 'किरण नमुना',
      'gender': 'MALE',
      'livingStatus': 'LIVING',
      'siblings': [_link('me', 'Maya Example', 'माया नमुना', 'FEMALE')],
    });
    expect(relationToMe(sib, 'me'), RelationToMe.parentsChild);
    expect(relationToMe(PersonDetail.fromJson({
      'id': 'sib-2',
      'primaryNameEnglish': 'Sita Example',
      'primaryNameNepali': 'सीता नमुना',
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
    }), 'me', mine: me), RelationToMe.parentsChild);
  });

  for (final (locale, siblingWord, sibName) in [
    ('en', 'Brother or sister', 'Kiran'),
    ('ne', 'दाजुभाइ वा दिदीबहिनी', 'किरण'),
  ]) {
    testWidgets(
        'My relatives shows siblings after spouse and children at 320px 2x ($locale)',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_app(MyFamilyScreen(api: _api()), locale));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(sibName), findsOneWidget);
      expect(find.text(siblingWord), findsNWidgets(2));

      // Verify DOM/layout order: parent, spouse, child, sib-1, sib-2.
      final keys = [
        'my-family-person-parent-1',
        'my-family-person-spouse-1',
        'my-family-person-child-1',
        'my-family-person-sib-1',
        'my-family-person-sib-2',
      ];
      final positions = [
        for (final k in keys) tester.getTopLeft(find.byKey(ValueKey(k))),
      ];
      final sorted = [...positions]..sort((a, b) {
          final byRow = a.dy.compareTo(b.dy);
          return byRow != 0 ? byRow : a.dx.compareTo(b.dx);
        });
      expect(positions, sorted);
    });

    testWidgets(
        'Home strip shows siblings, stays scrollable, ends with Add family, keeps Invite rule ($locale)',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final api = _api(invitable: [
        {'personId': 'parent-1', 'nameEn': 'Govinda Example', 'nameNe': 'गोविन्द नमुना'},
      ]);

      await tester.pumpWidget(_app(
        Scaffold(
          body: SingleChildScrollView(
            child: HomeDashboard(
              api: api,
              now: () => DateTime.utc(2026, 11, 1),
              directory: const [],
              onPerson: (_) {},
              onTree: (_) {},
              onCalendar: () {},
              onNotices: () {},
              onCulture: () {},
              onProfile: () {},
              onViewVerification: () {},
            ),
          ),
        ),
        locale,
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text(sibName), findsOneWidget);
      expect(find.text(siblingWord), findsNWidgets(2));

      // Scrollable strip still ends with "Add family".
      final scrollable = find.byWidgetPredicate(
        (w) => w is SingleChildScrollView && w.scrollDirection == Axis.horizontal,
      );
      expect(scrollable, findsOneWidget);
      final addFamily = find.byKey(const ValueKey('home-add-family'));
      expect(addFamily, findsOneWidget);

      final xParent = tester.getTopLeft(find.text(locale == 'ne' ? 'गोविन्द' : 'Govinda')).dx;
      final xSpouse = tester.getTopLeft(find.text(locale == 'ne' ? 'विक्रम' : 'Bikram')).dx;
      final xChild = tester.getTopLeft(find.text(locale == 'ne' ? 'आशा' : 'Asha')).dx;
      final xSib = tester.getTopLeft(find.text(sibName)).dx;
      final xAdd = tester.getTopLeft(addFamily).dx;
      expect(xParent, lessThan(xSpouse));
      expect(xSpouse, lessThan(xChild));
      expect(xChild, lessThan(xSib));
      expect(xSib, lessThan(xAdd));

      // Invite appears ONLY for the relative returned by the server (parent-1), never for siblings.
      expect(find.byKey(const ValueKey('home-invite-parent-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('home-invite-sib-1')), findsNothing);
      expect(find.byKey(const ValueKey('home-invite-sib-2')), findsNothing);
    });
  }
}
