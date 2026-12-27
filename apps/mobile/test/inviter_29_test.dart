import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'native_session_test.dart' show jsonResponse;

// INVITER-29: a waiting request says who can say yes. Made-up names only.
Map<String, dynamic> _row(String id, String name) => {
      'id': id,
      'requesterUserId': 'me',
      'type': 'ADD_CHILD',
      'status': 'PENDING',
      'confirmation': 'RELATIVE',
      'proposedChanges': {'primaryNameEnglish': name},
      'reason': '',
    };

Map<String, dynamic> _waiting(String id, String waitingFor,
        [List<Map<String, dynamic>> canConfirm = const []]) =>
    {
      'id': id,
      'type': 'ADD_CHILD',
      'name': {'en': id},
      'waitingFor': waitingFor,
      'canConfirm': canConfirm,
    };

const _hari = {
  'personId': 'p-hari',
  'name': {'ne': 'हरि काल्पनिक', 'en': 'Hari Test'}
};
const _sita = {
  'personId': 'p-sita',
  'name': {'ne': 'सीता काल्पनिक', 'en': 'Sita Test'}
};

GenealogyApiService _api(Object? mine, {List<String>? asked}) {
  final api = GenealogyApiService(
      client: MockClient((http.Request request) async {
    asked?.add(request.url.path);
    return switch (request.url.path) {
      '/change-requests' =>
        jsonResponse([_row('r1', 'Ram Test'), _row('r2', 'Gita Test')], 200),
      '/change-requests/my-waiting' => mine == null
          ? jsonResponse({'message': 'Not found'}, 404)
          : jsonResponse(mine, 200),
      '/notifications' => jsonResponse({
          'items': [
            {
              'id': 'n1',
              'category': 'WORKFLOW',
              'action': 'FAMILY_ADD_FOR_ADMIN',
              'destination': '/change-requests',
              'message':
                  'थप जाँच्न बाँकी छ। (An addition is waiting for a family admin.)',
              'createdAt': '2026-12-26T06:00:00.000Z',
              'readAt': null,
            }
          ],
          'nextCursor': null,
        }, 200),
      _ => jsonResponse({}, 200),
    };
  }));
  api.setAuthToken(
      'x.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.y');
  return api;
}

Future<void> _show(WidgetTester tester, String language, Widget home) async {
  tester.view.physicalSize = const Size(320, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('ne'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!),
      home: home));
  await tester.pumpAndSettle();
}

void main() {
  final mine = [
    _waiting('r1', 'RELATIVE', [_hari, _sita]),
    _waiting('r2', 'ADMIN'),
  ];

  for (final (language, names, admin) in [
    ('en', 'Waiting for Hari Test or Sita Test', 'Waiting for a family admin'),
    (
      'ne',
      'हरि काल्पनिक वा सीता काल्पनिकको पुष्टि बाँकी',
      'परिवारको व्यवस्थापकले हेर्न बाँकी'
    ),
  ]) {
    testWidgets('My requests says who can say yes ($language)', (tester) async {
      await _show(
          tester, language, MyChangeRequestsScreen(api: _api(mine)));
      expect(find.text(names), findsOneWidget);
      await tester.scrollUntilVisible(find.text(admin), 200);
      expect(find.text(admin), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('with nobody to name, and from an older server, stays neutral',
      (tester) async {
    await _show(
        tester,
        'en',
        MyChangeRequestsScreen(
            api: _api([_waiting('r1', 'RELATIVE')])));
    expect(find.text('Waiting for a relative'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await _show(tester, 'en', MyChangeRequestsScreen(api: _api(null)));
    expect(find.text('Waiting for a relative or an admin'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the admin notice opens My family, not My requests',
      (tester) async {
    final asked = <String>[];
    await _show(tester, 'en',
        NotificationInboxScreen(apiService: _api(mine, asked: asked)));
    await tester
        .tap(find.text('An addition is waiting for a family admin.'));
    await tester.pumpAndSettle();
    expect(find.byType(FamilyGroupScreen), findsOneWidget);
    expect(find.byType(MyChangeRequestsScreen), findsNothing);
    expect(asked, contains('/notifications/n1/read'));
  });
}
