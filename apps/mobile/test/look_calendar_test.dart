import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show jsonResponse;

const _long = 'विष्णु प्रसाद कश्यप अधिकारी उपाध्याय शर्माको जन्मोत्सव';
const _longEnglish = 'Bishnu Prasad Kashyap Adhikari Upadhyaya Sharma';

GenealogyApiService _api() {
  final api = GenealogyApiService(client: MockClient((request) async {
    if (request.url.path == '/notifications') {
      return jsonResponse({
        'items': [
          for (final read in [null, '2026-12-24T06:00:00Z'])
            {
              'id': 'notice-${read ?? 'new'}',
              'subject': '$_long $_longEnglish',
              'createdAt': '2026-12-24T06:00:00Z',
              'readAt': read,
            }
        ],
        'nextCursor': null,
      });
    }
    return jsonResponse([
      {
        'id': 'event',
        'title': _long,
        'location': _longEnglish,
        'eventType': 'GENERAL_EVENT',
        'audienceScope': 'COMMUNITY',
        'lifecycleState': 'ACTIVE',
        'canManage': true,
        'startsAt': '2027-01-02T04:15:00Z',
        'rsvpCounts': {'going': 2, 'maybe': 1, 'declined': 0},
      }
    ]);
  }))
    ..setAuthToken('mock-access');
  addTearDown(api.dispose);
  return api;
}

void main() {
  for (final language in ['en', 'ne']) {
    for (final entry in <String, Widget Function(GenealogyApiService)>{
      'events list': (api) => CalendarEventsScreen(apiService: api),
      'notifications': (api) => NotificationInboxScreen(apiService: api),
    }.entries) {
      testWidgets('${entry.key} fits 360 at 1.5 ($language)', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 640);
        tester.platformDispatcher.textScaleFactorTestValue = 1.5;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.theme,
          locale: Locale(language),
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: entry.value(_api()),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.drag(
            find.byType(Scrollable).first, const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  }
}
