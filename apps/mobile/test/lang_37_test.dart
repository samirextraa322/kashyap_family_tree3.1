import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/add_close_family_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_answer_screen.dart';
import 'package:kashyap_mobile/screens/connect/connect_detail_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_name_screen.dart';
import 'package:kashyap_mobile/screens/new_family/family_photo_place_screen.dart';
import 'package:kashyap_mobile/screens/new_family/first_people_screen.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/services/family_connections.dart';
import 'package:kashyap_mobile/services/family_sending.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/date_typing.dart';
import 'package:kashyap_mobile/widgets/look/look_parts.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts;

const _token = 'header.eyJzdWIiOiJ1LTEifQ.signature';

Widget _neApp(Widget home, {Size size = const Size(360, 740), double scale = 1.6}) =>
    MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(scale),
        disableAnimations: true,
      ),
      child: MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('ne'),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: true,
          ),
          child: ReadingScope(child: child!),
        ),
        home: home,
      ),
    );

void _size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
}

GenealogyApiService _closeFamilyApi({bool duplicate = false}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    signInDraftStore: MemorySignInDraftStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    familyDraftStore: MemoryFamilyDraftStore(),
    client: MockClient((request) async {
      final path = request.url.path;
      if (path == '/capabilities') return jsonResponse({'familiesStart': true});
      if (path == '/profile/me') return jsonResponse({'personId': 'me'});
      if (path == '/genealogy/people/me') {
        return jsonResponse({
          'id': 'me',
          'primaryNameNepali': 'लाक्पा तामाङ',
          'primaryNameEnglish': 'Lakpa Tamang',
          'gender': 'MALE',
          'livingStatus': 'LIVING',
          'parents': [],
          'spouses': [],
          'children': [],
        });
      }
      if (path == '/change-requests/my-waiting') return jsonResponse([]);
      if (path == '/families/mine') {
        return jsonResponse({'families': [], 'canStartFamily': false});
      }
      if (path == '/change-requests/family-sending') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final people = body['people'] as List;
        return jsonResponse({
          'sendingId': body['sendingId'],
          'people': [
            if (duplicate)
              {
                'key': people[0]['key'],
                'status': 'DUPLICATE',
                'candidates': [
                  {
                    'personId': 'dup-1',
                    'name': {'ne': 'हरि तामाङ', 'en': 'Hari Tamang'},
                    'birthYearBs': 2015,
                  }
                ],
              }
            else
              {
                'key': people[0]['key'],
                'status': 'SENT',
                'requestId': 'r-1',
                'confirmation': 'RELATIVE',
              }
          ],
        });
      }
      return jsonResponse({'items': []});
    }),
  )..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
  });

  testWidgets('step 1 example family name hint wraps instead of clipping at large text',
      (tester) async {
    _size(tester, const Size(320, 640));
    await tester.pumpWidget(_neApp(
      FamilyNameScreen(onContinue: (_) {}, onSkip: () {}, onBack: () {}),
      size: const Size(320, 640),
      scale: 2.0,
    ));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byKey(const Key('family-name-input')));
    expect(field.decoration?.hintMaxLines, isNotNull);
    expect(field.decoration!.hintMaxLines!, greaterThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('step 2 place input hint wraps at large text', (tester) async {
    _size(tester, const Size(320, 640));
    await tester.pumpWidget(_neApp(
      FamilyPhotoPlaceScreen(
        askPhoto: false,
        onContinue: (_, __) {},
        onSkip: () {},
        onBack: () {},
      ),
      size: const Size(320, 640),
      scale: 2.0,
    ));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byKey(const Key('photo-place-input')));
    expect(field.decoration?.hintMaxLines, greaterThanOrEqualTo(2));
    expect(find.text('तपाईंको घरगाउँ कुन हो?'), findsOneWidget);
    expect(find.text('ठाउँ नलेखी बनाउनुहोस्'), findsOneWidget);
  });

  testWidgets('step 3 sheet saves with consistent wording and hint wraps',
      (tester) async {
    _size(tester, const Size(360, 740));
    await tester.pumpWidget(_neApp(
      FirstPeopleScreen(
        familyName: 'तामाङ परिवार',
        selfName: 'लाक्पा तामाङ',
        onFinish: (_) {},
        onBack: () {},
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('तपाईंबाट सुरु — नजिकका व्यक्ति थप्नुहोस्'), findsOneWidget);
    await tester.tap(find.byKey(const Key('first-people-slot-father')));
    await tester.pumpAndSettle();

    expect(find.text('सुरक्षित गर्नुहोस्'), findsOneWidget);
    final field = tester.widget<TextField>(
      find.byKey(const Key('first-people-person-input')),
    );
    expect(field.decoration?.hintMaxLines, greaterThanOrEqualTo(2));
  });

  testWidgets('SoftPill centers text when it wraps onto multiple lines',
      (tester) async {
    _size(tester, const Size(360, 740));
    await tester.pumpWidget(_neApp(
      const Scaffold(
        body: Center(
          child: SoftPill('अन्तिम मिति: १५ पुस २०८३ वि.सं.'),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final pillText = tester.widget<Text>(find.text('अन्तिम मिति: १५ पुस २०८३ वि.सं.'));
    expect(pillText.textAlign, TextAlign.center);
  });

  testWidgets('connect answer code input hint wraps at large text',
      (tester) async {
    _size(tester, const Size(320, 640));
    final api = _closeFamilyApi();
    await tester.pumpWidget(_neApp(
      ConnectAnswerFlowScreen(api: api),
      size: const Size(320, 640),
      scale: 2.0,
    ));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.byKey(const Key('connect-code-input')),
    );
    expect(field.decoration?.hintMaxLines, greaterThanOrEqualTo(2));
  });

  testWidgets('close family check and done buttons keep spacing at large text',
      (tester) async {
    _size(tester, const Size(360, 740));
    await tester.pumpWidget(_neApp(AddCloseFamilyScreen(api: _closeFamilyApi())));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('family-name-f')), 'कर्ण तामाङ');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('family-more-f')));
    await tester.tap(find.byKey(const Key('family-more-f')));
    await tester.pumpAndSettle();
    final bornField = tester.widget<TextField>(find.byKey(const Key('family-born-f')));
    expect(bornField.decoration?.hintMaxLines, greaterThanOrEqualTo(2));

    await tester.ensureVisible(find.byKey(const Key('family-living-f-LIVING')));
    await tester.tap(find.byKey(const Key('family-living-f-LIVING')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('family-check')));
    await tester.tap(find.byKey(const Key('family-check')));
    await tester.pumpAndSettle();

    final sendRect = tester.getRect(find.byKey(const Key('family-send')));
    final changeRect = tester.getRect(find.byKey(const Key('family-change')));
    expect(changeRect.top - sendRect.bottom, greaterThanOrEqualTo(8.0));

    await tester.tap(find.byKey(const Key('family-send')));
    await tester.pumpAndSettle();

    final doneRect = tester.getRect(find.byKey(const Key('family-done')));
    final requestsRect = tester.getRect(find.text('मेरा अनुरोधहरू हेर्नुहोस्'));
    expect(requestsRect.top - doneRect.bottom, greaterThanOrEqualTo(8.0));
  });

  testWidgets('dateTypingHint uses Nepali digits in Nepali mode', (tester) async {
    late String bsHint;
    late String adHint;
    await tester.pumpWidget(_neApp(
      Builder(builder: (context) {
        bsHint = dateTypingHint(context, bs: true);
        adHint = dateTypingHint(context, bs: false);
        return const SizedBox.shrink();
      }),
    ));
    await tester.pumpAndSettle();

    expect(bsHint, contains('२०४० ०५ १४'));
    expect(adHint, contains('१९८३ ०८ ३०'));
    expect(RegExp(r'[0-9]').hasMatch(bsHint), isFalse);
    expect(RegExp(r'[0-9]').hasMatch(adHint), isFalse);
  });

  testWidgets('Nepali wording is respectful and consistent across target screens',
      (tester) async {
    _size(tester, const Size(360, 740));

    // Start choice uses QR कोड like the rest of the app.
    await tester.pumpWidget(_neApp(
      StartChoiceScreen(onInvited: () {}, onStartNew: () {}),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('QR कोड'), findsOneWidget);
    expect(find.textContaining('क्यूआर'), findsNothing);

    // Connect detail uses respectful हुनुहुन्छ.
    final conn = FamilyConnection.fromJson({
      'connectionId': 'c-1',
      'state': 'WAITING_CONFIRMATION',
      'familyId': 'family-1',
      'personId': 'me',
      'personNameNepali': 'लाक्पा तामाङ',
      'spouseNameNepali': 'पेमा गुरुङ',
      'askedAt': '2026-12-20T06:00:00.000Z',
      'expiresAt': '2026-12-23T06:00:00.000Z',
      'answeredAt': '2026-12-21T06:00:00.000Z',
      'canConfirm': true,
      'otherSideSays': {
        'personNameNepali': 'पेमा गुरुङ',
        'familyNameNepali': 'गुरुङ परिवार',
      },
      'canUndo': true,
      'people': [],
    });
    await tester.pumpWidget(_neApp(
      ConnectDetailScreen(api: _closeFamilyApi(), initial: conn),
    ));
    await tester.pumpAndSettle();
    expect(find.text('के उहाँ तपाईंको जीवनसाथी हुनुहुन्छ?'), findsOneWidget);

    // Profile (not in tree) uses वंशवृक्ष consistently.
    final profileApi = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      signInDraftStore: MemorySignInDraftStore(),
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          return jsonResponse({'familiesStart': false});
        }
        if (request.url.path == '/profile/me') {
          return jsonResponse({
            'id': 'u-1',
            'personId': null,
            'personalProfile': {'fullName': 'लाक्पा तामाङ'},
          });
        }
        return jsonResponse({'items': []});
      }),
    )..setAuthToken(_token);
    addTearDown(profileApi.dispose);

    await tester.pumpWidget(_neApp(MemberAccountScreen(api: profileApi)));
    await tester.pumpAndSettle();
    expect(find.text('वंशवृक्षमा जोडिन बाँकी'), findsOneWidget);

    // Close family duplicate check uses respectful wording matching connect detail.
    await tester.pumpWidget(
      _neApp(AddCloseFamilyScreen(api: _closeFamilyApi(duplicate: true))),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('family-name-f')), 'हरि तामाङ');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('family-living-f-LIVING')));
    await tester.tap(find.byKey(const Key('family-living-f-LIVING')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('family-check')));
    await tester.tap(find.byKey(const Key('family-check')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('family-send')));
    await tester.pumpAndSettle();
    expect(find.textContaining('उहाँ नै हुनुहुन्छ?'), findsOneWidget);
    expect(find.text('हो, उहाँ नै हो'), findsOneWidget);
  });
}
