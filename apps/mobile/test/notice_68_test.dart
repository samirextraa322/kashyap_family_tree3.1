// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_password_screen.dart';
import 'package:kashyap_mobile/screens/my_claims_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/oem_battery_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'chat_outbox_test.dart' show conversation;
import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart' show looks, loadFonts, pumpSmall;

class _Phone {
  _Phone() {
    api = ChatTestApi(FakeChatConnection(), MockClient(answer))
      ..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({
            'sub': 'hari',
            'roles': ['VERIFIED_FAMILY_MEMBER']
          })))}.s');
    addTearDown(api.dispose);
  }
  late final ChatTestApi api;
  bool offline = false, registrationFails = false, passwordRight = true;
  int listLoads = 0, registrationLoads = 0, passwordWrites = 0;
  Completer<http.Response>? registrationGate;
  List<Map<String, Object?>> notices = [];
  final paths = <String>[];
  final prefs = {
    'inAppEnabled': true,
    'workflowEnabled': true,
    'chatEnabled': true,
    'familyEventsEnabled': true,
    'postAnswersEnabled': true
  };
  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    paths.add(path);
    if (path == '/notifications') {
      listLoads++;
      if (offline) throw http.ClientException('Fictional offline phone');
      return jsonResponse({'items': notices, 'nextCursor': null});
    }
    if (path.endsWith('/read')) return jsonResponse({'readAt': true});
    if (path == '/notifications/preferences') return jsonResponse(prefs);
    if (path == '/notifications/push-registration') {
      registrationLoads++;
      if (registrationGate != null) return registrationGate!.future;
      return jsonResponse(
          registrationFails
              ? {}
              : {
                  'registration': {'id': 'fictional-device'}
                },
          registrationFails ? 503 : 200);
    }
    if (path == '/auth/email/password') {
      if (request.method == 'POST') {
        passwordWrites++;
        return jsonResponse(
            passwordRight ? {'set': true} : {}, passwordRight ? 200 : 403);
      }
      return jsonResponse({'available': true, 'set': true});
    }
    if (path == '/qr-join/me') {
      return jsonResponse({'needsEmail': false, 'joins': []});
    }
    if (path == '/auth/mfa/status') {
      return jsonResponse({'eligible': false, 'enrolled': false});
    }
    if (path == '/claims/mine') {
      return jsonResponse({'items': [], 'nextCursor': null});
    }
    if (path == '/genealogy/people/asha-person') {
      return jsonResponse({
        'id': 'asha-person',
        'primaryNameEnglish': 'Asha Test',
        'primaryNameNepali': 'आशा परीक्षण',
        'gender': 'FEMALE',
        'livingStatus': 'LIVING',
        'parents': [],
        'children': [],
        'siblings': [],
        'spouses': [],
      });
    }
    if (path == '/profile/me') {
      return jsonResponse({
        'id': 'hari',
        'roles': ['VERIFIED_FAMILY_MEMBER'],
        'personId': 'hari-person'
      });
    }
    if (path == '/calendar/events' || path == '/change-requests') {
      return jsonResponse([]);
    }
    if (path == '/families/mine') {
      return jsonResponse({'families': [], 'canStartFamily': false});
    }
    if (path == '/genealogy/search') {
      return jsonResponse({'items': [], 'nextCursor': null});
    }
    if (path == '/community/posts') {
      return jsonResponse({'items': [], 'nextCursor': null});
    }
    return jsonResponse({}, 404);
  }
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 24 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -220));
    await tester.pumpAndSettle();
  }
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in looks) {
    for (final scale in [1.6, 2.0]) {
      final ne = look.language == 'ne';
      final variant = '${look.name} $scale';
      Future<void> show(WidgetTester tester, Widget page) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, scale: scale);
        await tester.pumpAndSettle();
      }

      testWidgets('NOTICE-68-01 birthday opens the permitted person $variant',
          (tester) async {
        final phone = _Phone();
        // This field is in the actual server DTO, absent in the original tour.
        phone.notices = [
          {
            'id': 'birthday',
            'category': 'BIRTHDAY',
            'action': 'BIRTHDAY_TODAY',
            'destination': '/calendar',
            'personId': 'asha-person',
            'messageNe': 'आज परिवारमा जन्मदिन छ।',
            'messageEn': 'A family birthday today'
          }
        ];
        await show(tester, NotificationInboxScreen(apiService: phone.api));
        await _tap(tester, find.byKey(const Key('notice-birthday')));
        expect(find.byType(PersonDetailScreen), findsOneWidget);
        expect(
            tester
                .widget<PersonDetailScreen>(find.byType(PersonDetailScreen))
                .personId,
            'asha-person');
        expect(phone.paths, contains('/genealogy/people/asha-person'));
        expect(phone.paths, isNot(contains('/calendar/events')));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-02 own claim opens ownership checked requests $variant',
          (tester) async {
        final phone = _Phone();
        phone.notices = [
          {
            'id': 'claim',
            'category': 'WORKFLOW',
            'action': 'CLAIM_CORRECTION_REQUESTED',
            'destination': '/claims',
            'messageNe': 'तपाईंको अनुरोधमा केही मिलाउनुपर्ने छ।',
            'messageEn': 'Your request needs a change.'
          }
        ];
        await show(tester, NotificationInboxScreen(apiService: phone.api));
        await _tap(tester, find.byKey(const Key('notice-claim')));
        expect(find.byType(MyClaimsScreen), findsOneWidget);
        expect(phone.paths, contains('/claims/mine'));
        expect(phone.paths, isNot(contains('/claims')));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-03 visible inbox retry recovers without a gesture $variant',
          (tester) async {
        final phone = _Phone()..offline = true;
        await show(tester, NotificationInboxScreen(apiService: phone.api));
        final retry = find.byKey(const Key('notice-retry'));
        expect(retry, findsOneWidget);
        expect(tester.getSize(retry).height, greaterThanOrEqualTo(48));
        phone.offline = false;
        await _tap(tester, retry);
        expect(phone.listLoads, 2);
        expect(find.text(ne ? 'अहिलेसम्म सूचना छैन।' : 'No notifications yet.'),
            findsOneWidget);
        expect(retry, findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-04 failed phone check stays unknown and retries calmly $variant',
          (tester) async {
        final phone = _Phone()..registrationGate = Completer<http.Response>();
        await show(
            tester,
            NotificationSettingsScreen(
                apiService: phone.api,
                onEnablePush: () async => true,
                onDisablePush: () async {},
                oemBatteryService:
                    OemBatteryService(hasShown: () async => true)));
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(
            find.text(
                ne ? 'यो फोनको सूचना जाँच हुँदैछ…' : 'Checking this phone…'),
            findsOneWidget);
        phone.registrationGate!.complete(jsonResponse({}, 503));
        phone.registrationGate = null;
        await tester.pumpAndSettle();
        final retry = find.byKey(const Key('device-notifications-retry'));
        expect(retry, findsOneWidget);
        expect(find.byKey(const Key('device-notifications')), findsNothing);
        await _tap(tester, retry);
        expect(phone.registrationLoads, 2);
        final toggle = tester.widget<SwitchListTile>(
            find.byKey(const Key('device-notifications')));
        expect(toggle.value, isTrue);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-05 password labels wrap and remain after typing $variant',
          (tester) async {
        final phone = _Phone();
        await show(tester, ChangePasswordScreen(api: phone.api));
        for (final (key, label) in [
          ('current-password', ne ? 'अहिलेको पासवर्ड' : 'Current password'),
          ('new-password', ne ? 'नयाँ पासवर्ड' : 'New password'),
        ]) {
          final visible = find.text(label);
          expect(visible, findsOneWidget);
          final text = tester.widget<Text>(visible);
          expect(text.maxLines, isNull);
          expect(text.overflow, isNot(TextOverflow.ellipsis));
          await tester.enterText(find.byKey(Key(key)), 'Fictional-only-68');
          await tester.pump();
          expect(visible, findsOneWidget);
          final field = find.descendant(
              of: find.byKey(Key(key)), matching: find.byType(TextField));
          expect(tester.widget<TextField>(field).decoration?.labelText, isNull);
        }
        tester.testTextInput.hide();
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-06 password action names change and warns before saving $variant',
          (tester) async {
        final phone = _Phone()..passwordRight = false;
        await show(tester, ChangePasswordScreen(api: phone.api));
        final explanation = ne
            ? 'अरू फोन र यन्त्रहरू साइन आउट हुनेछन्।'
            : 'Other phones and devices will be signed out.';
        expect(find.text(explanation), findsOneWidget);
        final action = find.byKey(const Key('change-password-save'));
        expect(
            find.descendant(
                of: action,
                matching:
                    find.text(ne ? 'पासवर्ड बदल्नुहोस्' : 'Change password')),
            findsOneWidget);
        await tester.enterText(
            find.byKey(const Key('current-password')), 'Fictional-old-68');
        await tester.enterText(
            find.byKey(const Key('new-password')), 'Fictional-new-68');
        tester.testTextInput.hide();
        await _tap(tester, action);
        expect(phone.passwordWrites, 1);
        expect(
            find.text(ne
                ? 'अहिलेको पासवर्ड मिलेन।'
                : 'Current password is not right.'),
            findsOneWidget);
        expect(
            tester
                .widget<TextFormField>(find.byKey(const Key('new-password')))
                .controller!
                .text,
            'Fictional-new-68');
        phone.passwordRight = true;
        await _tap(tester, action);
        expect(phone.passwordWrites, 2);
        expect(
            tester
                .widget<TextFormField>(find.byKey(const Key('new-password')))
                .controller!
                .text,
            isEmpty);
        expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-07 sign out warns and Cancel keeps unsent words $variant',
          (tester) async {
        final phone = _Phone();
        var signedOut = false;
        await phone.api.chatOutbox
            .enqueue(conversation, 'Fictional unsent words');
        phone.api.chatOutbox.stop();
        await show(
            tester,
            SettingsScreen(
                api: phone.api,
                onSignOut: () async {
                  signedOut = true;
                }));
        await _tap(tester, find.byKey(const Key('settings-logout')));
        final warning = ne
            ? 'यो फोनका नपठाइएका सन्देश र मस्यौदा हट्नेछन्।'
            : 'Unsent messages and drafts on this phone will be removed.';
        expect(find.textContaining(warning), findsOneWidget);
        expect(signedOut, isFalse);
        await _tap(tester,
            find.widgetWithText(TextButton, ne ? 'रद्द गर्नुहोस्' : 'Cancel'));
        expect(signedOut, isFalse);
        expect(await phone.api.chatOutbox.list(), hasLength(1));
        await _tap(tester, find.byKey(const Key('settings-logout')));
        await _tap(tester, find.byKey(const Key('settings-logout-confirm')));
        expect(signedOut, isTrue);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'NOTICE-68-08 phone permission warning promises only phone alerts $variant',
          (tester) async {
        const channel = MethodChannel('test/notice68-repair');
        var opened = 0;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
            (call) async {
          if (call.method == 'openNoticeSettings') opened++;
          return call.method == 'noticesAllowed' ? false : true;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null));
        final phone = _Phone();
        await show(
            tester,
            NotificationSettingsScreen(
                apiService: phone.api,
                oemBatteryService: OemBatteryService(
                    channel: channel, hasShown: () async => true)));
        expect(
            find.text(ne
                ? 'यो फोनमा एपका सूचना रोकिएका छन्।'
                : 'App notifications are blocked on this phone.'),
            findsOneWidget);
        expect(
            find.textContaining(
                ne ? 'एप नखोली खबर आउँदैन' : 'No news will reach you'),
            findsNothing);
        await _tap(tester, find.byKey(const Key('allow-notices')));
        expect(opened, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
