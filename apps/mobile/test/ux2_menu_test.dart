import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/app_menu.dart';
import 'native_session_test.dart' show jsonResponse;

String _token(List<String> roles) =>
    'x.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'fictional',
          'roles': roles
        })))}.x';

GenealogyApiService _api([String? token]) {
  final api = GenealogyApiService(
      client: MockClient((_) async => jsonResponse({}, 404)));
  if (token != null) api.setAuthToken(token);
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget menu, Locale locale) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(appBar: AppBar(), drawer: menu),
    );

Future<void> _open(WidgetTester tester) async {
  tester.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
  await tester.pumpAndSettle();
}

void _size(WidgetTester tester, Size size, [double scale = 1]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  for (final entry in {
    'member': <String>['MEMBER'],
    'reviewer': <String>['BRANCH_REVIEWER'],
  }.entries) {
    testWidgets('menu entries for a ${entry.key}', (tester) async {
      _size(tester, const Size(800, 2000));
      await tester.pumpWidget(_app(
          AppMenu(api: _api(_token(entry.value)), onSignOut: () async {}),
          const Locale('en')));
      await _open(tester);
      for (final label in [
        'Calendar',
        'My family',
        'My requests',
        'Notifications',
        'Official notices',
        'Settings',
        'Log out',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      for (final label in [
        'Family Tree',
        'Community',
        'Messages',
        'Profile Claims',
        'Change Requests',
        // Grouped under My family; Culture has no stories here.
        'Family connections',
        'Invite family member',
        'Following',
        'Culture',
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
      await tester.tap(find.text('My requests'));
      await tester.pumpAndSettle();
      for (final label in [
        'Profile requests',
        'Additions and changes',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      // Without a chosen person these cannot work, so they are explained instead.
      expect(find.text('This is me'), findsNothing);
      expect(find.textContaining('open the person in the family tree'),
          findsOneWidget);
    });
  }

  testWidgets('My family holds connections, invite and following',
      (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(_app(
        AppMenu(api: _api(_token(['MEMBER'])), onSignOut: () async {}),
        const Locale('en')));
    await _open(tester);
    await tester.tap(find.text('My family'));
    await tester.pumpAndSettle();
    for (final label in [
      'Family connections',
      'Invite family member',
      'Following',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('Culture is in the menu only once it has stories',
      (tester) async {
    _size(tester, const Size(800, 2000));
    for (final stories in [<Object>[], <Object>[{'id': 's1'}]]) {
      final api = GenealogyApiService(
          client: MockClient((_) async => jsonResponse(stories, 200)))
        ..setAuthToken(_token(['MEMBER']));
      addTearDown(api.dispose);
      await tester.pumpWidget(_app(
          AppMenu(key: ObjectKey(api), api: api, onSignOut: () async {}),
          const Locale('en')));
      await _open(tester);
      expect(find.text('Culture'),
          stories.isEmpty ? findsNothing : findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('Calendar opens the month, not the event list', (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(_app(
        AppMenu(api: _api(_token(['MEMBER'])), onSignOut: () async {}),
        const Locale('en')));
    await _open(tester);
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.byType(NepaliCalendarScreen), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
  });

  testWidgets('signed out menu has no private entries', (tester) async {
    _size(tester, const Size(800, 2000));
    await tester.pumpWidget(
        _app(AppMenu(api: _api()), const Locale('en')));
    await _open(tester);
    for (final label in [
      'My family',
      'Notifications',
      'Settings',
      'Log out'
    ]) {
      expect(find.text(label), findsNothing, reason: label);
    }
  });

  testWidgets('language is chosen at the top of the menu', (tester) async {
    _size(tester, const Size(800, 2000));
    var locale = const Locale('en');
    final api = _api(_token(const ['MEMBER']));
    await tester.pumpWidget(StatefulBuilder(
        builder: (context, update) => _app(
            AppMenu(
                api: api,
                onLanguageSelected: (value) => update(() => locale = value)),
            locale)));
    await _open(tester);
    ChoiceChip chip(String code) => tester
        .widget<ChoiceChip>(find.byKey(ValueKey('menu-language-$code')));
    expect(chip('en').selected, isTrue);
    await tester.tap(find.byKey(const ValueKey('menu-language-ne')));
    await tester.pumpAndSettle();
    expect(chip('ne').selected, isTrue);
    expect(find.text('सेटिङ'), findsOneWidget);
    expect(find.text('Settings'), findsNothing);
  });

  testWidgets('log out asks first', (tester) async {
    _size(tester, const Size(800, 2000));
    var signedOut = 0;
    await tester.pumpWidget(_app(
        AppMenu(
            api: _api(_token(const ['MEMBER'])),
            onSignOut: () async => signedOut++),
        const Locale('en')));
    await _open(tester);
    await tester.tap(find.byKey(const ValueKey('menu-logout')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(signedOut, 0);
    await tester.tap(find.byKey(const ValueKey('menu-logout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('menu-logout-confirm')));
    await tester.pumpAndSettle();
    expect(signedOut, 1);
  });

  testWidgets('menu fits a small screen with large text', (tester) async {
    _size(tester, const Size(360, 640), 1.5);
    await tester.pumpWidget(_app(
        AppMenu(
            api: _api(_token(const ['MEMBER'])),
            onLanguageSelected: (_) {},
            onSignOut: () async {}),
        const Locale('ne')));
    await _open(tester);
    expect(tester.takeException(), isNull);
  });
}
