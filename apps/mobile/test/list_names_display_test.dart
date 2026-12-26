import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/events/calendar_event_history_screen.dart';
import 'package:kashyap_mobile/screens/my_claims_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show jsonResponse;

Widget _app(Widget home, {required String language}) => MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: const TextScaler.linear(2.0)),
        child: child!,
      ),
      home: home,
    );

Future<void> _narrow(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(320, 1800));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  group('MyClaimsScreen names at 320px and text scale 2.0', () {
    for (final language in ['en', 'ne']) {
      testWidgets('shows one-language target name as row title in $language',
          (tester) async {
        await _narrow(tester);
        const nameEn = 'Sita Bahadur Fictional Long Example';
        const nameNe = 'सीता बहादुर काल्पनिक लामो परीक्षण';
        final api = GenealogyApiService(
          client: MockClient((_) async => jsonResponse({
                'items': [
                  {
                    'id': 'claim-with-both',
                    'status': 'PENDING_TIER1',
                    'createdAt': '2026-12-20T04:15:00Z',
                    'targetPersonNameNepali': nameNe,
                    'targetPersonNameEnglish': nameEn,
                  },
                  {
                    'id': 'claim-en-only',
                    'status': 'CORRECTION_REQUESTED',
                    'createdAt': '2026-12-19T04:15:00Z',
                    'targetPersonNameEnglish': 'Hari Fictional',
                  },
                ],
                'nextCursor': null,
              })),
        )..setAuthToken('member');
        addTearDown(api.dispose);

        await tester.pumpWidget(_app(MyClaimsScreen(api: api), language: language));
        await tester.pumpAndSettle();

        expect(find.text(language == 'ne' ? nameNe : nameEn), findsOneWidget);
        expect(find.text(language == 'ne' ? nameEn : nameNe), findsNothing);
        // Falls back cleanly when only one language is returned.
        expect(find.text('Hari Fictional'), findsOneWidget);
        expect(
          find.text(language == 'ne' ? 'जाँच बाँकी' : 'Waiting for review'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('keeps existing layout when name fields are absent in $language',
          (tester) async {
        await _narrow(tester);
        final api = GenealogyApiService(
          client: MockClient((_) async => jsonResponse({
                'items': [
                  {
                    'id': 'claim-no-name',
                    'status': 'PENDING_TIER1',
                    'createdAt': '2026-12-20T04:15:00Z',
                  },
                  {
                    'id': 'claim-blank-name',
                    'status': 'REJECTED',
                    'targetPersonNameNepali': '   ',
                    'targetPersonNameEnglish': '',
                  },
                ],
                'nextCursor': null,
              })),
        )..setAuthToken('member');
        addTearDown(api.dispose);

        await tester.pumpWidget(_app(MyClaimsScreen(api: api), language: language));
        await tester.pumpAndSettle();

        final tile = tester.widget<ListTile>(
          find.byKey(const ValueKey('my-claim-claim-no-name')),
        );
        expect(tile.title, isA<Align>());
        expect(tile.subtitle, isA<Padding>());
        expect((tile.subtitle as Padding).child, isA<Text>());
        expect(
          find.text(language == 'ne' ? 'जाँच बाँकी' : 'Waiting for review'),
          findsOneWidget,
        );
        expect(
          find.text(language == 'ne' ? 'नम्बर claim' : 'No. claim'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('CalendarEventHistoryScreen actor names at 320px and text scale 2.0', () {
    for (final language in ['en', 'ne']) {
      testWidgets('shows actor name quietly in one language in $language',
          (tester) async {
        await _narrow(tester);
        const nameEn = 'Sita Bahadur Fictional Long Example';
        const nameNe = 'सीता बहादुर काल्पनिक लामो परीक्षण';
        final api = GenealogyApiService(
          client: MockClient((_) async => jsonResponse([
                {
                  'version': 3,
                  'action': 'CALENDAR_EVENT_UPDATED',
                  'actorId': 'hidden-actor-uuid',
                  'actorKind': 'USER',
                  'createdAt': '2026-12-20T04:15:00Z',
                  'actorNameNepali': nameNe,
                  'actorNameEnglish': nameEn,
                },
                {
                  'version': 2,
                  'action': 'CALENDAR_EVENT_UPDATED',
                  'actorId': null,
                  'actorKind': 'SYSTEM',
                  'createdAt': '2026-12-19T04:15:00Z',
                  'actorNameEnglish': 'Should Not Appear',
                },
                {
                  'version': 1,
                  'action': 'CALENDAR_EVENT_CREATED',
                  'actorId': 'hidden-actor-uuid-2',
                  'actorKind': 'USER',
                  'actorNameEnglish': 'Hari Fictional',
                },
              ])),
        )..setAuthToken('member');
        addTearDown(api.dispose);

        await tester.pumpWidget(_app(
          CalendarEventHistoryScreen(api: api, eventId: 'evt-1'),
          language: language,
        ));
        await tester.pumpAndSettle();

        expect(
          find.textContaining(language == 'ne' ? '$nameNe द्वारा' : 'by $nameEn'),
          findsOneWidget,
        );
        expect(
          find.textContaining(language == 'ne' ? nameEn : nameNe),
          findsNothing,
        );
        expect(
          find.textContaining(language == 'ne' ? 'प्रणाली' : 'System'),
          findsOneWidget,
        );
        expect(find.textContaining('Should Not Appear'), findsNothing);
        // Missing createdAt still shows the actor quietly.
        expect(
          find.text(language == 'ne' ? 'Hari Fictional द्वारा' : 'by Hari Fictional'),
          findsOneWidget,
        );
        expect(find.textContaining('hidden-actor-uuid'), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('keeps existing layout when actor name fields are absent in $language',
          (tester) async {
        await _narrow(tester);
        final api = GenealogyApiService(
          client: MockClient((_) async => jsonResponse([
                {
                  'version': 1,
                  'action': 'CALENDAR_EVENT_CREATED',
                  'actorId': 'secret-actor-uuid',
                  'actorKind': 'USER',
                  'createdAt': '2026-12-20T04:15:00Z',
                },
              ])),
        )..setAuthToken('member');
        addTearDown(api.dispose);

        await tester.pumpWidget(_app(
          CalendarEventHistoryScreen(api: api, eventId: 'evt-1'),
          language: language,
        ));
        await tester.pumpAndSettle();

        expect(find.textContaining('द्वारा'), findsNothing);
        expect(find.textContaining('by '), findsNothing);
        expect(find.textContaining('secret-actor-uuid'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });
}
