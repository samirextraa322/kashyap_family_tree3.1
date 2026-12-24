import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/arch_frame.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

const _ne = 'श्री हरिप्रसाद बहादुर अधिकारी काश्यप बाजे परीक्षण';
const _en = 'Hari Prasad Bahadur Adhikari Kashyap Synthetic Elder';

void main() {
  for (final language in ['en', 'ne']) {
    testWidgets('person page fits 360 wide at large text in $language',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 780));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async => jsonResponse({
              'id': 'p-long',
              'primaryNameNepali': _ne,
              'primaryNameEnglish': _en,
              'gender': 'MALE',
              'livingStatus': 'LIVING',
              'generation': 4,
              'moolGhar': 'Test village',
              'currentAddress': 'Test ward, Test district',
              'branchName': 'परीक्षण शाखा',
              'branchNameEnglish': 'Synthetic branch',
            })),
      )..setAuthToken('mock');
      addTearDown(api.dispose);

      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.theme,
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.5)),
            child: child!),
        home: PersonDetailScreen(personId: 'p-long', apiService: api),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(ArchFrame), findsOneWidget);
      // The title and the heading under the photo, in the chosen language.
      expect(find.text(language == 'ne' ? _ne : _en),
          findsAtLeastNWidgets(2));
      // One filled button only.
      expect(find.byType(FilledButton), findsOneWidget);
      // The branch too is named in the chosen language only.
      await tester.scrollUntilVisible(
          find.text(language == 'ne' ? 'परीक्षण शाखा' : 'Synthetic branch'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text(language == 'ne' ? 'Synthetic branch' : 'परीक्षण शाखा'),
          findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
