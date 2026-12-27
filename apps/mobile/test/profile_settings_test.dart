import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_book_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show jsonResponse;

/// What the side menu held is under Profile and Settings; there is no menu.
GenealogyApiService _api({bool signedIn = true}) {
  final api = GenealogyApiService(
      client: MockClient((request) async => switch (request.url.path) {
            '/profile/me' => jsonResponse({
                'personId': 'me',
                'phoneNumber': '',
                'person': {
                  'primaryNameEnglish': 'Fictional Member',
                  'generation': 4,
                },
              }),
            _ => jsonResponse({}, 404),
          }));
  if (signedIn) {
    api.setAuthToken('x.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'fictional',
          'roles': ['MEMBER']
        })))}.x');
  }
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget home, {Locale locale = const Locale('en')}) => MaterialApp(
      theme: AppTheme.light,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void _size(WidgetTester tester, Size size, [double scale = 1]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  testWidgets('Profile holds my family, requests and settings, in words',
      (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(_app(MemberAccountScreen(api: _api())));
    await tester.pumpAndSettle();
    for (final label in [
      'My details',
      'My photo',
      'Privacy',
      'Edit profile',
      'Invite family',
      'My relatives',
      'My requests',
      'Settings',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Culture is inside Our roots; the language and logging out are in Settings.
    // A bare generation number says nothing under one's own name.
    for (final label in [
      'Culture',
      'English',
      'Log out',
      'Not provided',
      'Generation 4',
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
  });

  testWidgets('Our roots is on Profile, also when nothing is written yet',
      (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(_app(MemberAccountScreen(api: _api())));
    await tester.pumpAndSettle();
    expect(find.text('Our roots'), findsOneWidget);
  });

  testWidgets('an empty occupation opens its own field to type in',
      (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(_app(MemberAccountScreen(api: _api())));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add your occupation'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ProfilePrivacyScreen>(find.byType(ProfilePrivacyScreen))
            .focusField,
        'occupation');
  });

  testWidgets('a visitor sees nothing private on Profile', (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(_app(MemberAccountScreen(
        api: _api(signedIn: false), onLanguageSelected: (_) {})));
    await tester.pumpAndSettle();
    for (final label in ['My relatives', 'My requests', 'Settings', 'Log out']) {
      expect(find.text(label), findsNothing, reason: label);
    }
    expect(find.text('English'), findsOneWidget);
  });

  testWidgets('Settings are three cards', (tester) async {
    _size(tester, const Size(800, 2000));
    var locale = const Locale('en');
    final api = _api();
    await tester.pumpWidget(StatefulBuilder(
        builder: (context, update) => _app(
            SettingsScreen(
                api: api,
                onSignOut: () async {},
                onLanguageSelected: (value) => update(() => locale = value)),
            locale: locale)));
    await tester.pumpAndSettle();
    for (final label in ['App', 'Privacy', 'Account', 'Log out']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.byKey(const ValueKey('settings-language-ne')));
    await tester.pumpAndSettle();
    expect(find.text('सेटिङ'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('log out asks first and closes Settings', (tester) async {
    _size(tester, const Size(800, 2000));
    var signedOut = 0;
    final api = _api();
    await tester.pumpWidget(_app(Builder(
        builder: (context) => Scaffold(
            body: TextButton(
                onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                        builder: (_) => SettingsScreen(
                            api: api, onSignOut: () async => signedOut++))),
                child: const Text('open'))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-logout')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(signedOut, 0);
    await tester.tap(find.byKey(const ValueKey('settings-logout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-logout-confirm')));
    await tester.pumpAndSettle();
    expect(signedOut, 1);
    expect(find.byType(SettingsScreen), findsNothing);
  });

  for (final language in ['en', 'ne']) {
    testWidgets('Profile and Settings fit 320 at twice the text ($language)',
        (tester) async {
      _size(tester, const Size(320, 640), 2);
      for (final page in [
        MemberAccountScreen(api: _api()),
        SettingsScreen(
            api: _api(), onLanguageSelected: (_) {}, onSignOut: () async {}),
      ]) {
        await tester.pumpWidget(_app(page, locale: Locale(language)));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('Settings stay in reach when the profile cannot load',
      (tester) async {
    final api = GenealogyApiService(
        client: MockClient((_) async => jsonResponse({}, 500)))
      ..setAuthToken('member');
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(MemberAccountScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('We couldn’t open your profile.'), findsOneWidget);
    for (final label in ['My requests', 'Settings']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('Family book row shows on Android for linked members only',
      (tester) async {
    _size(tester, const Size(800, 2000));
    final bookRow = find.byKey(const ValueKey('profile-family-book'));
    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(_app(MemberAccountScreen(api: _api())));
      await tester.pumpAndSettle();
      expect(bookRow, findsNothing);

      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final unlinked = GenealogyApiService(
          client: MockClient((request) async => switch (request.url.path) {
                '/profile/me' => jsonResponse({
                    'personId': null,
                    'phoneNumber': '',
                    'person': {'primaryNameEnglish': 'Unlinked Member'},
                  }),
                _ => jsonResponse({}, 404),
              }))
        ..setAuthToken('x.${base64Url.encode(utf8.encode(jsonEncode({
              'sub': 'unlinked',
              'roles': ['MEMBER']
            })))}.x');
      addTearDown(unlinked.dispose);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(MemberAccountScreen(api: unlinked)));
      await tester.pumpAndSettle();
      expect(bookRow, findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(MemberAccountScreen(api: _api())));
      await tester.pumpAndSettle();
      expect(bookRow, findsOneWidget);
      expect(find.text('Family book'), findsOneWidget);
      await tester.tap(bookRow);
      await tester.pumpAndSettle();
      expect(find.byType(FamilyBookScreen), findsOneWidget);
      expect(
          tester
              .widget<FamilyBookScreen>(find.byType(FamilyBookScreen))
              .focusId,
          'me');
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
