import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/localization/notification_text.dart';
import 'package:kashyap_mobile/screens/authenticator_screen.dart';
import 'package:kashyap_mobile/screens/device_sessions_screen.dart';
import 'package:kashyap_mobile/screens/follow_manager_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

class _Api extends GenealogyApiService {
  _Api(this.responses);
  final Map<String, Object> responses;
  @override
  String? get chatAccountId => 'owner';
  @override
  Future<dynamic> requestJson(String path,
          {String method = 'GET',
          Map<String, dynamic>? data,
          String? boundAccountId}) async =>
      responses[path] ?? (throw Exception('offline'));
}

Widget _app(Widget home, [String locale = 'en']) => MaterialApp(
      locale: Locale(locale),
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: home,
    );

void _small(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 640);
  tester.platformDispatcher.textScaleFactorTestValue = 1.5;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

void main() {
  const both = 'काल्पनिक सूचना (Fictional notice)';

  test('older bilingual messages split only when they match the shape', () {
    expect(splitBilingual(both),
        (ne: 'काल्पनिक सूचना', en: 'Fictional notice'));
    expect(splitBilingual('काल्पनिक (Notice (copy))'),
        (ne: 'काल्पनिक', en: 'Notice (copy)'));
    expect(splitBilingual('Official notice (copy)'), isNull);
    expect(splitBilingual('काल्पनिक सूचना'), isNull);
    expect(splitBilingual('काल्पनिक (सूचना)'), isNull);
    expect(notificationMessage({'message': both}, nepali: true),
        'काल्पनिक सूचना');
    expect(notificationMessage({'message': 'Plain text'}, nepali: true),
        'Plain text');
  });

  for (final locale in ['en', 'ne']) {
    testWidgets('inbox uses new fields, subject and fallback ($locale)',
        (tester) async {
      _small(tester);
      final api = _Api({
        '/notifications': {
          'items': [
            {
              'id': 'a',
              'message': 'ignored',
              'messageNe': 'नयाँ कार्यक्रम',
              'messageEn': 'New event',
              'subject': 'Fictional gathering',
              'createdAt': '2026-10-13T00:00:00Z',
              'readAt': null
            },
            {'id': 'b', 'message': both, 'readAt': '2026-10-13T00:00:00Z'},
          ],
          'nextCursor': null
        }
      });
      addTearDown(api.dispose);
      await tester.pumpWidget(
          _app(NotificationInboxScreen(apiService: api), locale));
      await tester.pumpAndSettle();
      final nepali = locale == 'ne';
      expect(find.text('Fictional gathering'), findsOneWidget);
      expect(find.text(nepali ? 'नयाँ कार्यक्रम' : 'New event'),
          findsOneWidget);
      // Unread is a red dot and bold words, not a label or an envelope.
      expect(find.byKey(const ValueKey('unread-dot-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('unread-dot-b')), findsNothing);
      expect(find.byIcon(Icons.mark_email_unread), findsNothing);
      expect(find.text(nepali ? 'पहिलेका' : 'Earlier'), findsOneWidget);
      expect(find.textContaining('2026-10-13T'), findsNothing);
      await tester.scrollUntilVisible(
          find.text(nepali ? 'काल्पनिक सूचना' : 'Fictional notice'), 100,
          scrollable: find.byType(Scrollable).first);
      expect(find.text(both), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an account without an authenticator sees no code box',
      (tester) async {
    final api = _Api({
      '/auth/mfa/status': <String, dynamic>{
        'required': false,
        'eligible': false,
        'enrolled': false,
        'verified': false
      }
    });
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(AuthenticatorScreen(
        apiService: api,
        manageCredentials: true,
        enrollmentRequested: true,
        child: () => const Text('gate'))));
    await tester.pumpAndSettle();
    expect(find.text('Extra security is off for your account.'),
        findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Go back'), findsOneWidget);
  });

  testWidgets('devices show friendly names and dates, current first',
      (tester) async {
    _small(tester);
    final api = _Api({
      '/auth/sessions': <String, dynamic>{
        'items': [
          {
            'id': 'other',
            'platform': 'web',
            'label': null,
            'isCurrent': false,
            'createdAt': '2026-12-23T20:23:11.803Z',
            'expiresAt': '2027-01-23T20:23:11.803Z'
          },
          {
            'id': 'current',
            'platform': 'android',
            'label': null,
            'isCurrent': true,
            'createdAt': '2026-12-23T20:23:11.803Z',
            'expiresAt': '2027-01-23T20:23:11.803Z'
          },
        ],
        'nextCursor': null
      }
    });
    addTearDown(api.dispose);
    // Sign-in times are told on the phone's clock; here a phone set to Nepal.
    phoneOffsetAt = (_) => const Duration(hours: 5, minutes: 45);
    addTearDown(resetPhoneOffset);
    await tester.pumpWidget(_app(DeviceSessionsScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(find.text('This phone'), findsOneWidget);
    expect(find.text('Signed in: 24 Dec 2026, 2:08\u00A0AM'), findsWidgets);
    expect(find.textContaining('2026-12-23T'), findsNothing);
    await tester.scrollUntilVisible(find.text('Web browser'), 150,
        scrollable: find.byType(Scrollable).first);
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('logout-all')), 150,
        scrollable: find.byType(Scrollable).first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('following uses words, not codes', (tester) async {
    _small(tester);
    final api = _Api({
      '/notifications/follows': <dynamic>[
        {'id': 'f', 'targetType': 'RELATIONSHIP_GROUP', 'relationshipGroup': 'CHILDREN'}
      ],
      '/genealogy/branches': <dynamic>[],
    });
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(FollowManagerScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(find.textContaining('PARENTS'), findsNothing);
    await tester.scrollUntilVisible(find.text('Children'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('RELATIONSHIP_GROUP'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('following has a friendly empty state', (tester) async {
    final api = _Api({
      '/notifications/follows': <dynamic>[],
      '/genealogy/branches': <dynamic>[],
    });
    addTearDown(api.dispose);
    await tester.pumpWidget(_app(FollowManagerScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
        find.textContaining('You are not following anyone yet.'), 200,
        scrollable: find.byType(Scrollable).first);
  });
}
