import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/blocked_people_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/family_events_screen.dart';
import 'package:kashyap_mobile/screens/help_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/member_disputes_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/my_requests_screen.dart';
import 'package:kashyap_mobile/screens/nepali_calendar_screen.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/person_invitation_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/ask_to_be_added_screen.dart';
import 'package:kashyap_mobile/screens/start/waiting_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'native_session_test.dart' show jsonResponse;

GenealogyApiService _api({bool signedIn = true}) {
  final api = GenealogyApiService(
    client: MockClient((request) async => switch (request.url.path) {
          '/profile/me' => jsonResponse({
              'personId': 'me',
              'phoneNumber': '',
              'person': {
                'primaryNameEnglish': 'Fictional Member',
                'primaryNameNepali': 'काल्पनिक सदस्य',
                'generation': 4,
              },
              'privacy': {
                'profileVisibility': 'VERIFIED_COMMUNITY',
                'contactVisibility': 'VERIFIED_COMMUNITY',
                'addressVisibility': 'IMMEDIATE_FAMILY',
                'dobVisibility': 'VERIFIED_COMMUNITY',
                'showInFamilyLine': true,
              },
            }),
          '/auth/mfa/status' => jsonResponse({
              'eligible': false,
              'enrolled': false,
            }),
          '/cultural/content/published' => jsonResponse([]),
          '/claims/disputes/mine' => jsonResponse({
              'items': [],
              'nextCursor': null,
            }),
          '/chat/blocks' => jsonResponse({'items': []}),
          '/notifications/preferences' => jsonResponse({
              'inAppEnabled': true,
              'workflowEnabled': true,
              'chatEnabled': true,
              'familyEventsEnabled': true,
            }),
          '/calendar/period' => jsonResponse({'items': [], 'days': []}),
          '/calendar/events' => jsonResponse({'items': []}),
          '/genealogy/family-dates/upcoming' => jsonResponse({
              'items': [],
              'eventsFailed': false,
            }),
          '/community/posts' => jsonResponse({'items': []}),
          _ => jsonResponse({'items': []}),
        }),
  );
  if (signedIn) {
    final payload = base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'fictional-account',
      'roles': ['MEMBER'],
    })));
    api.setAuthToken('x.$payload.x');
  }
  addTearDown(api.dispose);
  return api;
}

Widget _app(
  Widget home, {
  Key? appKey,
  Locale locale = const Locale('en'),
  bool dark = false,
}) =>
    MaterialApp(
      key: appKey,
      theme: dark ? AppTheme.dark : AppTheme.light,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: ReadingScope(child: home),
    );

void _size(WidgetTester tester, Size size, [double scale = 1]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    240,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTop(WidgetTester tester) async {
  final scrollable = tester.state<ScrollableState>(
    find.byType(Scrollable).first,
  );
  scrollable.position.jumpTo(0);
  await tester.pumpAndSettle();
}

Type _typeFor(HelpDestination destination) => switch (destination) {
      HelpDestination.askToBeAdded => AskToBeAddedScreen,
      HelpDestination.waiting => WaitingScreen,
      HelpDestination.personInvitation => PersonInvitationScreen,
      HelpDestination.myFamily => MyFamilyScreen,
      HelpDestination.myRequests => MyRequestsScreen,
      HelpDestination.memberDisputes => MemberDisputesScreen,
      HelpDestination.profilePrivacy => ProfilePrivacyScreen,
      HelpDestination.community => CommunityScreen,
      HelpDestination.blockedPeople => BlockedPeopleScreen,
      HelpDestination.events => FamilyEventsScreen,
      HelpDestination.calendar => NepaliCalendarScreen,
      HelpDestination.settings => SettingsScreen,
      HelpDestination.notifications => NotificationSettingsScreen,
      HelpDestination.messages => ChatScreen,
    };

Iterable<HelpItem> get _allItems => helpGroups.expand((group) => group.items);

void main() {
  final devanagari = RegExp(r'[\u0900-\u097F]');
  final latin = RegExp(r'[A-Za-z]');

  test('has 12 to 20 questions, each with at most 4 steps, and no fake contact',
      () {
    final items = _allItems.toList();
    expect(items.length, inInclusiveRange(12, 20));
    for (final item in items) {
      expect(item.stepsEn.length, inInclusiveRange(1, 4), reason: item.id);
      expect(item.stepsNe.length, inInclusiveRange(1, 4), reason: item.id);
      final combined = [
        item.questionEn,
        item.questionNe,
        ...item.stepsEn,
        ...item.stepsNe,
      ].join(' ');
      expect(combined, isNot(contains('@')), reason: item.id);
      expect(combined, isNot(contains('+977')), reason: item.id);
    }
  });

  test('never mixes languages inside help copy', () {
    for (final group in helpGroups) {
      expect(devanagari.hasMatch(group.titleEn), isFalse, reason: group.id);
      expect(latin.hasMatch(group.titleNe), isFalse, reason: group.id);
      for (final item in group.items) {
        for (final text in [
          item.questionEn,
          ...item.stepsEn,
          ...?item.stepsEnWithoutPush,
          ...item.keywordsEn,
          if (item.buttonEn != null) item.buttonEn!,
        ]) {
          expect(devanagari.hasMatch(text), isFalse,
              reason: '${item.id} EN: $text');
        }
        for (final text in [
          item.questionNe,
          ...item.stepsNe,
          ...?item.stepsNeWithoutPush,
          ...item.keywordsNe,
          if (item.buttonNe != null) item.buttonNe!,
        ]) {
          expect(latin.hasMatch(text), isFalse,
              reason: '${item.id} NE: $text');
        }
      }
    }
  });

  test('every quoted button or label name exists verbatim in lib/', () {
    final source = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) =>
            file.path.endsWith('.dart') &&
            !file.path.endsWith('help_screen.dart'))
        .map((file) => file.readAsStringSync())
        .join('\n');
    final quoted = RegExp(r'“([^”]+)”');
    for (final item in _allItems) {
      for (final text in [
        ...item.stepsEn,
        ...item.stepsNe,
        ...?item.stepsEnWithoutPush,
        ...?item.stepsNeWithoutPush,
        if (item.buttonEn != null) item.buttonEn!,
        if (item.buttonNe != null) item.buttonNe!,
      ]) {
        for (final match in quoted.allMatches(text)) {
          final label = match.group(1)!;
          expect(
            source.contains(label),
            isTrue,
            reason: 'Quoted label "$label" from ${item.id} not found in lib/',
          );
        }
      }
    }
  });

  testWidgets('Settings, Profile, and Sign in each open Help', (tester) async {
    _size(tester, const Size(800, 1600));
    final api = _api();
    await tester.pumpWidget(_app(
      SettingsScreen(api: api),
      appKey: const ValueKey('entry-settings'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-help')));
    await tester.pumpAndSettle();
    expect(find.byType(HelpScreen), findsOneWidget);

    await tester.pumpWidget(_app(
      MemberAccountScreen(api: api),
      appKey: const ValueKey('entry-profile-signed-in'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile-help')));
    await tester.pumpAndSettle();
    expect(find.byType(HelpScreen), findsOneWidget);

    final signedOutApi = _api(signedIn: false);
    await tester.pumpWidget(_app(
      MemberAccountScreen(api: signedOutApi),
      appKey: const ValueKey('entry-profile-signed-out'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile-help')));
    await tester.pumpAndSettle();
    expect(find.byType(HelpScreen), findsOneWidget);

    await tester.pumpWidget(_app(
      SignInScreen(
        apiService: signedOutApi,
        onSignedIn: () {},
      ),
      appKey: const ValueKey('entry-sign-in'),
    ));
    await tester.pumpAndSettle();
    await _reveal(tester, find.byKey(const ValueKey('sign-in-help')));
    await tester.tap(find.byKey(const ValueKey('sign-in-help')));
    await tester.pumpAndSettle();
    expect(find.byType(HelpScreen), findsOneWidget);
  });

  for (final code in ['en', 'ne']) {
    testWidgets(
      'every question opens, announces expanded state, and shows only $code',
      (tester) async {
        _size(tester, const Size(400, 900));
        final semantics = tester.ensureSemantics();
        final nepali = code == 'ne';
        final api = _api();
        await tester.pumpWidget(_app(HelpScreen(api: api), locale: Locale(code)));
        await tester.pumpAndSettle();

        for (final item in _allItems) {
          final qKey = ValueKey('help-question-${item.id}');
          final aKey = ValueKey('help-answer-${item.id}');
          await _reveal(tester, find.byKey(qKey));
          final closedSemantics = tester.widget<Semantics>(
            find.ancestor(
              of: find.byKey(qKey),
              matching: find.byType(Semantics),
            ).first,
          );
          expect(closedSemantics.properties.expanded, isFalse, reason: item.id);
          expect(find.byKey(aKey), findsNothing, reason: item.id);

          await tester.tap(find.byKey(qKey));
          await tester.pumpAndSettle();
          final openSemantics = tester.widget<Semantics>(
            find.ancestor(
              of: find.byKey(qKey),
              matching: find.byType(Semantics),
            ).first,
          );
          expect(openSemantics.properties.expanded, isTrue, reason: item.id);
          expect(find.byKey(aKey), findsOneWidget, reason: item.id);
          for (final step in item.steps(nepali, push: false)) {
            expect(find.text(step), findsOneWidget, reason: item.id);
          }

          for (final widget in tester.widgetList<Text>(find.byType(Text))) {
            final value = widget.data ?? '';
            if (nepali) {
              expect(latin.hasMatch(value), isFalse, reason: value);
            } else {
              expect(devanagari.hasMatch(value), isFalse, reason: value);
            }
          }

          await tester.tap(find.byKey(qKey));
          await tester.pumpAndSettle();
          expect(find.byKey(aKey), findsNothing, reason: item.id);
        }
        semantics.dispose();
      },
    );
  }

  testWidgets('every open page button leads to its target screen',
      (tester) async {
    _size(tester, const Size(400, 900));
    final api = _api();
    for (final item in _allItems.where((i) => i.destination != null)) {
      await tester.pumpWidget(_app(
        HelpScreen(api: api),
        appKey: ValueKey('dest-${item.id}'),
      ));
      await tester.pumpAndSettle();
      final qFinder = find.byKey(ValueKey('help-question-${item.id}'));
      await _reveal(tester, qFinder);
      await tester.tap(qFinder);
      await tester.pumpAndSettle();
      final openFinder = find.byKey(ValueKey('help-open-${item.id}'));
      await _reveal(tester, openFinder);
      await tester.tap(openFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(_typeFor(item.destination!)), findsOneWidget,
          reason: item.id);
    }
  });

  for (final (code, phoneSwitch) in [
    ('en', 'Notifications on this phone'),
    ('ne', 'यो फोनमा सूचना'),
  ]) {
    testWidgets('the phone alerts answer names only switches on the page ($code)',
        (tester) async {
      _size(tester, const Size(400, 1200));
      final answer = find.byKey(const ValueKey('help-answer-phone-alerts'));
      for (final push in [false, true]) {
        await tester.pumpWidget(_app(
          HelpScreen(api: _api(), onEnablePush: push ? () async => true : null),
          appKey: ValueKey('push-$push'),
          locale: Locale(code),
        ));
        await tester.pumpAndSettle();
        final question = find.byKey(const ValueKey('help-question-phone-alerts'));
        await _reveal(tester, question);
        await tester.tap(question);
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: answer, matching: find.textContaining('“$phoneSwitch”')),
            push ? findsOneWidget : findsNothing);
      }
    });
  }

  test('there is an answer for messages, photos, voice and family', () {
    final questions = _allItems.map((i) => i.questionEn);
    for (final question in [
      'How do I send a message?',
      'How do I send a photo?',
      'How do I send my voice?',
      'How do I message someone in the family?',
    ]) {
      expect(questions, contains(question));
    }
  });

  testWidgets('search finds matches in the shown language and handles empty',
      (tester) async {
    _size(tester, const Size(400, 900));
    final api = _api();
    await tester.pumpWidget(_app(HelpScreen(api: api), locale: const Locale('en')));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('help-search')), 'password');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-question-password-or-delete')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('help-question-find-myself')), findsNothing);

    // Nepali word finds nothing in English view.
    await tester.enterText(find.byKey(const ValueKey('help-search')), 'पासवर्ड');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-empty')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('help-empty-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-empty')), findsNothing);

    await tester.pumpWidget(_app(HelpScreen(api: api), locale: const Locale('ne')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('help-search')), 'पासवर्ड');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('help-question-password-or-delete')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('help-question-find-myself')), findsNothing);
  });

  testWidgets('signed-out view shows only sensible items without page buttons',
      (tester) async {
    _size(tester, const Size(400, 1200));
    final api = _api(signedIn: false);
    await tester.pumpWidget(_app(HelpScreen(api: api)));
    await tester.pumpAndSettle();
    for (final item in _allItems) {
      final qFinder = find.byKey(ValueKey('help-question-${item.id}'));
      if (item.signedOut) {
        await _reveal(tester, qFinder);
        expect(qFinder, findsOneWidget, reason: item.id);
        await tester.tap(qFinder);
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('help-open-${item.id}')), findsNothing,
            reason: item.id);
      } else {
        expect(qFinder, findsNothing, reason: item.id);
      }
    }
  });

  for (final code in ['en', 'ne']) {
    for (final dark in [false, true]) {
      testWidgets(
        'fits 320 px at 2x text with answers open ($code, ${dark ? 'dark' : 'light'})',
        (tester) async {
          _size(tester, const Size(320, 640), 2);
          final api = _api();
          await tester.pumpWidget(_app(
            HelpScreen(api: api),
            locale: Locale(code),
            dark: dark,
          ));
          await tester.pumpAndSettle();
          for (final item in _allItems) {
            final qFinder = find.byKey(ValueKey('help-question-${item.id}'));
            await _reveal(tester, qFinder);
            await tester.tap(qFinder);
            await tester.pumpAndSettle();
          }
          await _scrollTop(tester);
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -4000));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
