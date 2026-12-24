import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/link_request_create_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/personal_profile_onboarding.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/heritage.dart';
import 'package:kashyap_mobile/widgets/own_profile_avatar.dart';

import 'native_session_test.dart' show jsonResponse;

/// A 1×1 transparent PNG.
final Uint8List pixel = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

/// Unsigned and fictional; only its subject is read on the device.
final String token =
    'h.${base64Url.encode(utf8.encode(json.encode({'sub': 'fictional'})))}.s';

Widget app(Widget home, {String language = 'en', double scale = 1}) =>
    MaterialApp(
      theme: AppTheme.theme,
      locale: Locale(language),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('en'), Locale('ne')],
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!),
      home: home,
    );

double contrast(Color a, Color b) {
  final first = a.computeLuminance(), second = b.computeLuminance();
  final light = first > second ? first : second;
  final dark = first > second ? second : first;
  return (light + .05) / (dark + .05);
}

Future<void> press(WidgetTester tester, Key key) async {
  final button = find.byKey(key);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await tester.pumpAndSettle();
}

GenealogyApiService fakeApi(
    {String? personId, List<http.Request>? requests, String? avatar}) {
  final api = GenealogyApiService(client: MockClient((request) async {
    requests?.add(request);
    return switch (request.url.path) {
      '/profile/me' => jsonResponse({
          'personId': personId,
          'avatarAssetId': avatar,
          'personalProfile': {'fullName': 'Fictional Member'},
          if (personId == null)
            'onboarding': {
              'required': true,
              'completed': false,
              'familyStatus': 'UNLINKED'
            },
        }),
      '/profile/onboarding' => jsonResponse({
          'onboarding': {'completed': true, 'familyStatus': 'UNLINKED'}
        }),
      '/profile/media/asset-1/processing' => jsonResponse({'status': 'READY'}),
      '/profile/media/asset-1' => http.Response.bytes(pixel, 200),
      '/genealogy/link-requests' =>
        jsonResponse({'incoming': <Object>[], 'outgoing': <Object>[]}),
      _ => jsonResponse(<String, Object>{}),
    };
  }))
    ..setAuthToken(token);
  addTearDown(api.dispose);
  return api;
}

void main() {
  group('avatars', () {
    test('initials keep whole Devanagari graphemes', () {
      expect(HeritageAvatar.initialsFor('सीता अधिकारी'), 'सी');
      expect(HeritageAvatar.initialsFor('  hari prasad adhikari '), 'HA');
      expect(HeritageAvatar.initialsFor('गीता'), 'गी');
      expect(HeritageAvatar.initialsFor('(…)'), '');
      expect(HeritageAvatar.initialsFor('Hari Adhikari (Fictional)'), 'HA');
    });

    test('the colour is fixed by the name and always readable', () {
      expect(HeritageAvatar.colorsFor('Sita'),
          HeritageAvatar.colorsFor('Sita'));
      for (final (background, ink) in [
        ...HeritageAvatar.palette,
        HeritageAvatar.deceasedColors
      ]) {
        expect(contrast(background, ink), greaterThanOrEqualTo(4.5));
      }
      expect(HeritageAvatar.colorsFor('Sita', deceased: true),
          HeritageAvatar.deceasedColors);
    });

    testWidgets('initials show without a photo', (tester) async {
      await tester.pumpWidget(app(const Scaffold(
          body: HeritageAvatar(name: 'सीता अधिकारी'))));
      expect(find.text('सी'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
    });

    testWidgets('a broken photo falls back to initials', (tester) async {
      await tester.pumpWidget(app(Scaffold(
          body: HeritageAvatar(
              name: 'Sita Test',
              photo: MemoryImage(Uint8List.fromList([1, 2, 3]))))));
      expect(find.text('ST'), findsOneWidget);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(find.text('ST'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('own photo loads with the session header, not the URL',
        (tester) async {
      final requests = <http.Request>[];
      final api = fakeApi(requests: requests, avatar: 'asset-1');
      await tester.pumpWidget(app(Scaffold(
          body: OwnProfileAvatar(
              api: api, assetId: 'asset-1', name: 'Sita Test'))));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      final download = requests.last;
      expect(download.url.path, '/profile/media/asset-1');
      expect(download.headers['Authorization'], 'Bearer $token');
      expect(download.url.toString(), isNot(contains(token)));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  testWidgets('Add a parent opens the add form and Skip stays available',
      (tester) async {
    var done = 0;
    await tester.pumpWidget(app(FamilyStep(
        api: fakeApi(), canAddChild: false, onDone: () => done++)));
    await tester.pumpAndSettle();
    expect(find.textContaining('after the other person confirms'),
        findsOneWidget);
    // Not offered at all until the person is in the tree.
    expect(find.byKey(const Key('family-step-child')), findsNothing);
    await press(tester, const Key('family-step-parent'));
    expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
    expect(find.byKey(const Key('link-search')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(done, 0);
    await press(tester, const Key('family-step-skip'));
    expect(done, 1);
  });

  testWidgets('a linked account can add a child', (tester) async {
    await tester.pumpWidget(app(FamilyStep(
        api: fakeApi(personId: 'me'), canAddChild: true, onDone: () {})));
    await press(tester, const Key('family-step-child'));
    expect(find.byType(LinkRequestCreateScreen), findsOneWidget);
    expect(
        tester
            .widget<ChoiceChip>(find.byKey(const Key('link-relation-child')))
            .selected,
        isTrue);
  });

  for (final signOut in [false, true]) {
    testWidgets('Log out asks first (confirm: $signOut)', (tester) async {
      var signedOut = 0;
      await tester.pumpWidget(app(MemberAccountScreen(
          api: fakeApi(personId: 'me'),
          onSignOut: () async => signedOut++)));
      await tester.pumpAndSettle();
      expect(find.byType(OwnProfileAvatar), findsOneWidget);
      expect(find.text('Fictional Member'), findsOneWidget);
      final settings = find.text('Settings');
      await tester.scrollUntilVisible(settings, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await tester.tap(settings);
      await tester.pumpAndSettle();
      final logOut = find.byKey(const ValueKey('settings-logout'));
      await tester.scrollUntilVisible(logOut, 200,
          scrollable: find.byType(Scrollable).first);
      await press(tester, const ValueKey('settings-logout'));
      expect(signedOut, 0);
      if (signOut) {
        await tester.tap(find.byKey(const ValueKey('settings-logout-confirm')));
      } else {
        await tester.tap(find.text('Cancel'));
      }
      await tester.pumpAndSettle();
      expect(signedOut, signOut ? 1 : 0);
    });
  }

  for (final language in ['en', 'ne']) {
    for (final scale in [1.0, 1.5]) {
      testWidgets('first minute fits 360x640 ($language, $scale)',
          (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = fakeApi();
        await tester.pumpWidget(app(
            PersonalProfileGate(
                api: api,
                onSignOut: () async {},
                content: (_, __) => const Scaffold()),
            language: language,
            scale: scale));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await press(tester, const Key('onboarding-next'));
        await tester.enterText(
            find.byKey(const Key('onboarding-birth')), '2000-02-29');
        // Let the field finish bringing itself into view before scrolling on.
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await press(tester, const Key('onboarding-save'));
        expect(find.byType(FamilyStep), findsOneWidget);
        await tester.ensureVisible(find.byKey(const Key('family-step-skip')));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(app(
            MemberAccountScreen(
                api: fakeApi(personId: 'me'),
                onSignOut: () async {},
                onLanguageSelected: (_) {}),
            language: language,
            scale: scale));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
            find.text(language == 'ne' ? 'सेटिङ' : 'Settings'), 200,
            scrollable: find.byType(Scrollable).first);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
