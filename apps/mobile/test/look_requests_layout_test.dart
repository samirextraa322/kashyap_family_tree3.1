import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/household_map_screen.dart';
import 'package:kashyap_mobile/screens/kinship_path_sheet.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/my_claims_screen.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'mobile_integration_corrections_test.dart' show token;
import 'native_session_test.dart' show jsonResponse;

const _long = 'श्री हरिप्रसाद बहादुर अधिकारी काश्यप बाजे परीक्षण';
const _longEn = 'Hari Prasad Bahadur Adhikari Kashyap Synthetic Elder';

final _person = {
  'id': 'p-1',
  'primaryNameNepali': _long,
  'primaryNameEnglish': _longEn,
  'gender': 'MALE',
  'livingStatus': 'LIVING',
};

final _change = {
  'id': 'change-1',
  'requesterUserId': 'owner',
  'type': 'EDIT_PERSON',
  'status': 'CORRECTION_REQUESTED',
  'version': 2,
  'reason': _longEn,
  'proposedChanges': {'birthPlace': 'Test village'},
};

Object _answer(http.Request request) => switch (request.url.path) {
      '/profile/me' => {'personId': 'me', 'isPhoneVerified': false},
      '/genealogy/link-requests' => {
          'incoming': [
            {
              'id': 'link-1',
              'parentPersonId': 'p-1',
              'childPersonId': 'me',
              'childName': null,
              'viewerSide': 'child',
              'parentRole': 'BIOLOGICAL',
              'status': 'proposed',
              'parentAcceptedAt': null,
              'childAcceptedAt': null,
            }
          ],
          'outgoing': <Object>[],
        },
      '/auth/access-invites' => {
          'items': [
            {
              'id': 'i-1',
              'destinationHint': 'synthetic.long.address***@example.org',
              'status': 'issued',
              'expiresAt': '2027-01-20T06:00:00.000Z',
            }
          ],
          'nextCursor': null,
        },
      '/claims/mine' || '/claims' => {
          'items': [
            {'id': 'synthetic-claim-reference', 'status': 'PENDING_TIER1'}
          ],
          'nextCursor': null,
        },
      '/change-requests/change-1' => _change,
      '/map/households' => {
          'data': [
            {
              'title': _longEn,
              'district': 'Kaski',
              'municipality': 'Pokhara',
              'approxLatitude': 28.2,
              'approxLongitude': 84.0,
            }
          ],
        },
      '/map/mine' => {'status': 'PENDING', 'map_consent': true},
      '/genealogy/people/p-1/path' => {
          'path': {
            'nodes': [
              {'personId': 'me'},
              {'personId': 'p-1'},
            ],
            'steps': ['parent'],
            'hops': 1,
          },
          'hops': 1,
        },
      _ => _person,
    };

GenealogyApiService _api() {
  final api = GenealogyApiService(
      client: MockClient(
          (request) async => jsonResponse(_answer(request))))
    ..setAuthToken(token('owner'));
  addTearDown(api.dispose);
  return api;
}

void main() {
  final screens = <String, Widget Function(GenealogyApiService)>{
    'family connections': (api) => LinkRequestsScreen(api: api),
    'add a relative': (api) =>
        LinkRequestCreateScreen(api: api, ownPersonId: 'me'),
    'invite family': (api) => AccessInviteScreen(api: api),
    'family invitation': (api) => PersonInvitationScreen(api: api),
    'my claims': (api) => MyClaimsScreen(api: api),
    'change request': (api) => ChangeRequestScreen(
        personId: 'p-1', personName: _longEn, apiService: api),
    'my change request': (api) =>
        MyChangeRequestsScreen(api: api, initialId: 'change-1'),
    'localities': (api) => HouseholdMapScreen(apiService: api),
    'how we are related': (api) => Scaffold(
        body: KinshipPathSheet(
            api: api,
            targetPersonId: 'p-1',
            targetDisplayName: _longEn,
            onOpenFamilyConnections: () {})),
  };

  for (final screen in screens.entries) {
    for (final language in ['en', 'ne']) {
      testWidgets('${screen.key} fits 360 wide at large text in $language',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.theme,
          locale: Locale(language),
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!),
          home: screen.value(_api()),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
