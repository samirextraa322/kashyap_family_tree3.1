// MINE-75: Sita Test, 34, looks after her own things in a fictional family.
// Age is story context only; no birthday or calendar date is inferred.
// MISSING: 06 quiet hours (searched lib in English and Nepali).
// MISSING: 13 a copy of my account data; export route names are cache rules,
// not a mobile export screen (searched export/data copy/डाटा/प्रतिलिपि).
// MISSING: 14 a dedicated Help contact/whom-to-ask section. Existing answers
// mention relatives/admins; deletion separately says help email is not set up.
// Pictures are mocked UI tours, not device or server acceptance tests.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/blocked_people_screen.dart';
import 'package:kashyap_mobile/screens/change_password_screen.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/device_sessions_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/help_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/notification_settings_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/services/chat_connection.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/oem_battery_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore, conversation;
import 'chat_screen_test.dart' show FakeChatConnection;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'start_family_test.dart' show family;
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];
late Uint8List _portrait;
const _sita = 'p-sita';
const _mina = 'p-mina';
Map<String, dynamic> _person(String id, String en, String ne) => {
      'id': id,
      'primaryNameEnglish': en,
      'primaryNameNepali': ne,
      'gender': 'FEMALE',
      'livingStatus': 'LIVING',
      'isClaimed': true,
      'names': [],
      'parents': [],
      'spouses': [],
      'children': [],
    };

class _TourApi extends GenealogyApiService {
  _TourApi(http.Client transport, MemoryChatOutboxStore outbox)
      : super(
            client: transport,
            sessionStore: MemorySessionStore(),
            chatOutboxStore: outbox);
  final connection = FakeChatConnection();
  @override
  Future<ChatConnection> openChatConnection() async => connection;
}

class _Story {
  _Story() {
    api = _TourApi(MockClient(answer), outbox);
    final claims = base64Url.encode(utf8.encode(jsonEncode({
      'sub': 'u-sita',
      'roles': ['MEMBER'],
    })));
    api.setAuthToken('x.$claims.y');
    addTearDown(api.dispose);
  }
  late final _TourApi api;
  final outbox = MemoryChatOutboxStore();
  bool offline = false, owner = false, handedOver = false, left = false;
  bool blocked = false,
      otherDevice = true,
      push = true,
      pendingDeletion = false;
  int passwordStatus = 200, signedOut = 0;
  final writes = <(String, String, Map<String, dynamic>)>[];
  final details = <String, dynamic>{
    'currentAddress': 'Fictional lane',
    'occupation': 'Teacher',
    'education': 'Not recorded',
    'biography': 'Fictional tour member',
  };
  final privacy = <String, dynamic>{
    'profileVisibility': 'RELATIVES',
    'contactVisibility': 'VERIFIED_COMMUNITY',
    'addressVisibility': 'IMMEDIATE_FAMILY',
    'dobVisibility': 'RELATIVES',
    'showInFamilyLine': true,
  };
  final preferences = <String, dynamic>{
    'inAppEnabled': true,
    'workflowEnabled': true,
    'chatEnabled': true,
    'familyEventsEnabled': true,
    'postAnswersEnabled': true,
  };
  Map<String, dynamic> get household => {
        ...family(
            role: handedOver
                ? 'ADMIN'
                : owner
                    ? 'OWNER'
                    : 'MEMBER',
            members: 3,
            people: 3,
            en: 'Imaginary Test family',
            ne: 'काल्पनिक परीक्षण परिवार',
            personId: _sita,
            admins: [
              {
                'personId': owner && !handedOver ? _sita : _mina,
                'nameEnglish': owner && !handedOver ? 'Sita Test' : 'Mina Test',
                'nameNepali':
                    owner && !handedOver ? 'सीता परीक्षण' : 'मीना परीक्षण',
                'role': 'OWNER',
              }
            ]),
        'placeRole': handedOver
            ? 'ADMIN'
            : owner
                ? 'OWNER'
                : 'MEMBER',
        'ownNameEnglish': 'Sita Test',
        'ownNameNepali': 'सीता परीक्षण',
      };
  Map<String, dynamic> get profile => {
        'personId': _sita,
        'avatarAssetId': 'fictional-portrait',
        'phoneNumber': '',
        'person': {..._person(_sita, 'Sita Test', 'सीता परीक्षण'), ...details},
        'privacy': privacy,
      };
  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final data = request.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(request.body) as Map<String, dynamic>;
    if (request.method != 'GET') {
      // No password/code values in the operation ledger.
      writes.add((
        request.method,
        path,
        {
          for (final entry in data.entries)
            if (!['password', 'currentPassword', 'otp'].contains(entry.key))
              entry.key: entry.value,
        }
      ));
      if (offline) throw http.ClientException('Offline');
    }
    switch (path) {
      case '/capabilities':
        return jsonResponse({
          'familiesStart': true,
          'severalFamilies': true,
          'familiesConnect': true
        });
      case '/profile/me':
        return jsonResponse(profile);
      case '/media/fictional-portrait/processing':
        return jsonResponse({'status': 'READY'});
      case '/profile/media/fictional-portrait':
        return http.Response.bytes(_portrait, 200,
            headers: {'content-type': 'image/png'});
      case '/profile/profile':
        if (data['privacy'] is Map) {
          privacy.addAll(Map<String, dynamic>.from(data['privacy'] as Map));
        } else {
          details.addAll(data);
        }
        return jsonResponse(profile);
      case '/auth/email/password':
        if (request.method == 'GET') {
          return jsonResponse({'available': true, 'set': true});
        }
        return jsonResponse(
            passwordStatus == 200 ? {'success': true} : {}, passwordStatus);
      case '/auth/mfa/status':
        return jsonResponse({'eligible': false, 'enrolled': false});
      case '/qr-join/me':
        return jsonResponse({
          'needsEmail': false,
          if (pendingDeletion)
            'deletionAt': DateTime.now()
                .add(const Duration(days: 30))
                .toUtc()
                .toIso8601String()
        });
      case '/notifications/preferences':
        preferences.addAll(data);
        return jsonResponse(preferences);
      case '/notifications/push-registration':
        return jsonResponse({
          'registration': push ? {'id': 'fictional-push'} : null
        });
      case '/auth/sessions':
        return jsonResponse({
          'items': [
            {'id': 'current', 'platform': 'android', 'isCurrent': true},
            if (otherDevice)
              {'id': 'other', 'platform': 'ios', 'isCurrent': false},
          ],
          'nextCursor': null
        });
      case '/auth/sessions/other/revoke':
        otherDevice = false;
        return jsonResponse({'success': true});
      case '/auth/logout-all':
        return jsonResponse({'success': true, 'revokedCount': 2});
      case '/auth/logout':
        return jsonResponse({'success': true});
      case '/chat/blocks':
        return jsonResponse({
          'items': [
            if (blocked)
              {
                'userId': 'u-bothers',
                'nameEnglish': 'Bimal Test',
                'nameNepali': 'विमल परीक्षण'
              },
          ]
        });
      case '/chat/blocks/u-bothers':
        blocked = false;
        return jsonResponse({'success': true});
      case '/families/mine':
        return jsonResponse({
          'families': left ? [] : [household],
          'canStartFamily': false
        });
      case '/families/family-1':
        return jsonResponse(household);
      case '/families/family-1/owner':
        handedOver = true;
        return jsonResponse(household);
      case '/families/family-1/leave':
        if (owner && !handedOver) {
          return jsonResponse({'errorCode': 'FAMILY_HAND_OVER_FIRST'}, 409);
        }
        left = true;
        return jsonResponse({'success': true});
      case '/family-connections':
        return jsonResponse({'connections': []});
      case '/genealogy/search':
        return jsonResponse({
          'items': [
            _person(_sita, 'Sita Test', 'सीता परीक्षण'),
            _person(_mina, 'Mina Test', 'मीना परीक्षण'),
          ],
          'hasMore': false
        });
      case '/genealogy/people/p-sita':
        return jsonResponse(
            {..._person(_sita, 'Sita Test', 'सीता परीक्षण'), ...details});
      case '/change-requests':
        return jsonResponse({'id': 'request-sita', 'status': 'PENDING'}, 201);
      case '/me/delete-challenge':
        return jsonResponse({
          'challengeId': 'fictional-deletion',
          'expiresAt': DateTime.now()
              .add(const Duration(minutes: 5))
              .toUtc()
              .toIso8601String(),
        });
      case '/me/delete':
        return jsonResponse({
          'success': true,
          'genealogyPreserved': true,
          'deletedAt': DateTime.now().toUtc().toIso8601String()
        });
      case '/me/delete/keep':
        pendingDeletion = false;
        return jsonResponse({'success': true});
    }
    if (path == '/chat/conversations/$conversation/block') blocked = true;
    if (path.startsWith('/chat/conversations/')) {
      return jsonResponse({'success': true});
    }
    // Unsupported reads fail; they are never dressed up as successful screens.
    return jsonResponse({}, 404);
  }
}

// Same vertical-list scrolling and unfocus as BRANCH-74.
Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(
        find
            .byWidgetPredicate((w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical)
            .last,
        const Offset(0, -220),
        warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder _field(String value) => find.byKey(ValueKey(value));
Future<void> _key(WidgetTester tester, String value) =>
    _tap(tester, _field(value));
Future<void> _reveal(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(
        find
            .byWidgetPredicate((w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical)
            .last,
        const Offset(0, -220),
        warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0);
  await tester.pumpAndSettle();
}

Finder _detail(String label) => find.byWidgetPredicate(
    (widget) => widget is TextField && widget.decoration?.labelText == label);

void main() {
  setUpAll(() async {
    await loadFonts();
    // An original, drawn fictional avatar; no real person's photo.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xffe6cfae), BlendMode.src);
    canvas.drawCircle(
        const Offset(48, 40), 25, Paint()..color = const Color(0xff3b302b));
    canvas.drawOval(const Rect.fromLTWH(29, 23, 38, 48),
        Paint()..color = const Color(0xffbe8c68));
    canvas.drawOval(const Rect.fromLTWH(13, 69, 70, 65),
        Paint()..color = const Color(0xff9c4139));
    for (final x in [40.0, 56.0]) {
      canvas.drawCircle(
          Offset(x, 43), 2, Paint()..color = const Color(0xff3b302b));
    }
    canvas.drawLine(
        const Offset(42, 57),
        const Offset(54, 57),
        Paint()
          ..color = const Color(0xff783e38)
          ..strokeWidth = 2);
    final drawing = recorder.endRecording();
    final rendered = await drawing.toImage(96, 96);
    _portrait = (await rendered.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    rendered.dispose();
    drawing.dispose();
  });
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    String words(String en, String ne) => look.language == 'ne' ? ne : en;
    Future<void> showPage(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page,
          language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }

    Future<void> snap(WidgetTester tester, String step) async {
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }

    Future<void> closePage(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    }

    Widget settings(_Story s) => SettingsScreen(
        api: s.api,
        onLanguageSelected: (_) {},
        onSignOut: () async {
          s.signedOut++;
          await s.api.logout();
        });
    Future<void> changeScope(WidgetTester tester, String field) async {
      await _key(tester, field);
      await _tap(tester, find.text(words('Only me', 'म मात्र')).last);
    }

    Future<void> deletionCode(WidgetTester tester) async {
      await _key(tester, 'deletion-request');
      await _reveal(tester, _field('deletion-code'));
      await tester.enterText(
          _field('deletion-code'), '123456'); // Fictional, obscured.
      await _key(tester, 'deletion-confirm');
    }

    Future<void> leaveFamily(WidgetTester tester) async {
      await _tap(tester,
          find.byTooltip(words('Family options', 'परिवारका विकल्प')));
      await _tap(
          tester, find.text(words('Leave family', 'परिवार छोड्नुहोस्')).last);
    }

    testWidgets('MINE-75 01 Profile photo name and offers ${look.name}',
        (tester) async {
      final s = _Story();
      await s.api.capabilities();
      await loadMyFamilies(s.api);
      await showPage(tester, MemberAccountScreen(api: s.api));
      expect(find.text(words('Sita Test', 'सीता परीक्षण')), findsWidgets);
      await snap(tester, '01-profile-photo-name');
      await _reveal(tester, _field('profile-details'));
      await snap(tester, '01-profile-my-things');
      await _reveal(tester, _field('profile-settings'));
      await snap(tester, '01-profile-offers');
      await closePage(tester);
    });
    testWidgets('MINE-75 02 own details correction request ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester, ProfilePrivacyScreen(apiService: s.api, editDetails: true));
      await snap(tester, '02-own-details');
      await _reveal(tester, _detail(words('Occupation', 'पेशा')));
      await snap(tester, '02-own-details-fields');
      await _key(tester, 'profile-name-change');
      expect(find.byType(ChangeRequestScreen), findsOneWidget);
      await _reveal(tester, _field('edit-english-name'));
      await tester.enterText(_field('edit-english-name'), 'Sita Example Test');
      await snap(tester, '02-ask-correction-typed');
      await _key(tester, 'new-proposal-submit');
      expect(s.writes.last.$2, '/change-requests');
      expect(s.writes.last.$3['proposedChanges'],
          containsPair('primaryNameEnglish', 'Sita Example Test'));
      await snap(tester, '02-correction-request-sent');
      await closePage(tester);
    });
    testWidgets('MINE-75 03 birthday phone address before after ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, ProfilePrivacyScreen(apiService: s.api));
      for (final field in [
        'contactVisibility',
        'addressVisibility',
        'dobVisibility'
      ]) {
        await _reveal(tester, _field(field));
        await snap(tester, '03-$field-before');
        await changeScope(tester, field);
        expect(s.privacy[field], 'PRIVATE');
        await _reveal(tester, _field('privacy-choice-result'));
        await snap(tester, '03-$field-after');
      }
      await closePage(tester);
    });
    testWidgets('MINE-75 04 Settings top to bottom ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester,
          AppearanceScope(
              mode: look.dark ? ThemeMode.dark : ThemeMode.light,
              onSelected: (_) {},
              child: settings(s)));
      await snap(tester, '04-settings-top');
      await _reveal(tester, _field('settings-help'));
      await snap(tester, '04-settings-app');
      await _reveal(
          tester, find.text(words('My devices', 'मेरा फोन र यन्त्र')));
      await snap(tester, '04-settings-privacy');
      await _reveal(tester, _field('settings-email'));
      await snap(tester, '04-settings-account');
      await _reveal(tester, _field('settings-delete-account'));
      await snap(tester, '04-settings-bottom');
      await closePage(tester);
    });
    testWidgets('MINE-75 05 language dark look phone text size ${look.name}',
        (tester) async {
      final s = _Story();
      var language = look.language;
      var dark = look.dark;
      await showPage(
          tester,
          StatefulBuilder(
              builder: (context, update) => Localizations.override(
                  context: context,
                  locale: Locale(language),
                  child: Theme(
                      data: dark ? AppTheme.dark : AppTheme.light,
                      child: AppearanceScope(
                          mode: dark ? ThemeMode.dark : ThemeMode.light,
                          onSelected: (value) =>
                              update(() => dark = value == ThemeMode.dark),
                          child: SettingsScreen(
                              api: s.api,
                              onLanguageSelected: (value) => update(
                                  () => language = value.languageCode)))))));
      await snap(tester, '05-language-before');
      await _key(
          tester, 'settings-language-${look.language == 'ne' ? 'en' : 'ne'}');
      await snap(tester, '05-language-changed');
      await _key(tester, 'settings-appearance-dark');
      expect(dark, isTrue);
      await snap(tester, '05-dark-selected');
      await closePage(tester);
      await showPage(tester, HelpScreen(api: s.api));
      await tester.enterText(
          _field('help-search'), words('text size', 'ठूला अक्षर'));
      await _key(tester, 'help-question-language-and-look');
      await _reveal(tester, _field('help-answer-language-and-look'));
      await snap(tester, '05-text-size-follows-phone');
      await closePage(tester);
    });
    testWidgets(
        'MINE-75 06 notifications phone off MISSING: quiet hours ${look.name}',
        (tester) async {
      final s = _Story();
      const channel = MethodChannel('mine75/notices');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async => call.method == 'noticesAllowed' ? false : true);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await showPage(
          tester,
          NotificationSettingsScreen(
              apiService: s.api,
              oemBatteryService: OemBatteryService(
                  channel: channel, hasShown: () async => true),
              onEnablePush: () async => false,
              onDisablePush: () async {
                s.push = false;
              }));
      expect(_field('phone-blocks-notices'), findsOneWidget);
      await snap(tester, '06-phone-notifications-blocked');
      await _reveal(tester, _field('device-notifications'));
      expect(
          tester.widget<SwitchListTile>(_field('device-notifications')).value,
          isFalse);
      await snap(tester, '06-phone-switch-off');
      await _reveal(
          tester, find.text(words('Inside the app', 'एपभित्रका सूचना')));
      await snap(tester, '06-what-she-gets');
      await _tap(tester, find.text(words('Messages', 'सन्देश')));
      expect(s.preferences['chatEnabled'], isFalse);
      await _reveal(
          tester, find.text(words('Answers to my posts', 'मेरो पोस्टमा जवाफ')));
      await snap(tester, '06-messages-off-missing-quiet-hours');
      await closePage(tester);
    });
    testWidgets('MINE-75 07 password wrong short done ${look.name}',
        (tester) async {
      final s = _Story()..passwordStatus = 403;
      await showPage(tester, ChangePasswordScreen(api: s.api));
      await tester.enterText(_field('current-password'), 'fictional-wrong');
      await tester.enterText(_field('new-password'), 'fictional-new-pass');
      await _key(tester, 'change-password-save');
      await _reveal(
          tester,
          find.text(words(
              'Current password is not right.', 'अहिलेको पासवर्ड मिलेन।')));
      await snap(tester, '07-wrong-current-password');
      await _reveal(tester, _field('new-password'));
      await tester.enterText(_field('new-password'), 'short');
      final count = s.writes.length;
      await _key(tester, 'change-password-save');
      expect(s.writes.length, count);
      await _reveal(tester, _field('new-password'));
      await snap(tester, '07-too-short');
      s.passwordStatus = 200;
      await tester.enterText(_field('current-password'), 'fictional-old-pass');
      await tester.enterText(_field('new-password'), 'fictional-new-pass');
      await _key(tester, 'change-password-save');
      await _reveal(
          tester,
          find.text(words('Password changed. Other devices were signed out.',
              'पासवर्ड बदलियो। अरू उपकरणहरू साइन आउट भए।')));
      expect(
          tester.widget<TextFormField>(_field('new-password')).controller?.text,
          isEmpty);
      await snap(tester, '07-password-done');
      await closePage(tester);
    });
    testWidgets('MINE-75 08 signed in phones revoke lost phone ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, DeviceSessionsScreen(apiService: s.api));
      await snap(tester, '08-signed-in-phones');
      await _tap(
          tester, find.text(words('Sign out device', 'साइन आउट गर्नुहोस्')));
      await snap(tester, '08-sign-out-one-confirm');
      await _tap(tester, find.text(words('Confirm sign out', 'पुष्टि')));
      expect(s.otherDevice, isFalse);
      await snap(tester, '08-other-phone-signed-out');
      await _key(tester, 'logout-all');
      await snap(tester, '08-lost-phone-sign-out-everywhere');
      await _tap(
          tester, find.text(words('Sign out everywhere', 'सबै फोनबाट साइन आउट')).last);
      expect(s.api.authToken, isNull);
      await snap(tester, '08-everywhere-done');
      await closePage(tester);
    });
    testWidgets('MINE-75 09 bothered report block list unblock ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester,
          ChatConversationScreen(
              api: s.api,
              userId: 'u-sita',
              conversation: const {
                'id': conversation,
                'type': 'DIRECT',
                'isParticipant': true,
                'partnerName': 'Bimal Test',
                'partnerNameNepali': 'विमल परीक्षण',
                'title': 'Bimal Test'
              }));
      s.api.connection.events.add({
        'type': 'snapshot',
        'conversationId': conversation,
        'typingUserIds': <String>[],
        'messages': [
          {
            'id': 'bother-message',
            'senderUserId': 'u-bothers',
            'senderName': 'Bimal Test',
            'senderNameNepali': 'विमल परीक्षण',
            'sequence': 1,
            'content':
                words('Fictional unwanted message', 'काल्पनिक अनावश्यक सन्देश'),
            'isDeleted': false,
            'readByUserIds': <String>[],
            'deliveredToUserIds': <String>[],
          }
        ]
      });
      await tester.pumpAndSettle();
      await snap(tester, '09-unwanted-message');
      await tester.longPress(_field('chat-message-bother-message'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text(words('Report message', 'उजुरी')));
      await tester.enterText(
          find.descendant(
              of: find.byType(AlertDialog), matching: find.byType(TextField)),
          words('This fictional member keeps bothering me.',
              'यी काल्पनिक सदस्यले बारम्बार दुःख दिनुहुन्छ।'));
      await snap(tester, '09-report-reason');
      await _tap(tester, find.text(words('Submit report', 'पठाउनुहोस्')));
      expect(s.writes.last.$2, endsWith('/bother-message/report'));
      await snap(tester, '09-report-sent');
      await _tap(tester,
          find.byTooltip(words('Conversation options', 'कुराकानी विकल्पहरू')));
      await _tap(
          tester, find.text(words('Block messages', 'सन्देश रोक्नुहोस्')));
      await snap(tester, '09-block-confirmation');
      await _tap(tester, find.text(words('Block', 'रोक्नुहोस्')));
      expect(s.blocked, isTrue);
      await snap(tester, '09-blocked');
      await closePage(tester);
      await showPage(tester, BlockedPeopleScreen(api: s.api));
      await snap(tester, '09-blocked-people-list');
      await _key(tester, 'unblock-u-bothers');
      await snap(tester, '09-unblock-confirmation');
      await _tap(
          tester,
          find.widgetWithText(
              FilledButton, words('Unblock', 'फेरि खोल्नुहोस्')));
      expect(s.blocked, isFalse);
      await snap(tester, '09-unblocked-empty-list');
      await closePage(tester);
    });
    testWidgets(
        'MINE-75 10 family connections leave member only owner ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, FamilyGroupScreen(api: s.api));
      await _reveal(tester, _field('family-connect-ask'));
      await snap(tester, '10-family-connections');
      await closePage(tester);
      await s.api.capabilities();
      await loadMyFamilies(s.api);
      await showPage(tester, MemberAccountScreen(api: s.api));
      await leaveFamily(tester);
      await snap(tester, '10-member-leave-warning-posts-stay');
      await _tap(
          tester,
          find.widgetWithText(
              FilledButton, words('Leave family', 'परिवार छोड्नुहोस्')));
      expect(s.left, isTrue);
      await snap(tester, '10-member-left');
      await closePage(tester);
      final alone = _Story()..owner = true;
      await alone.api.capabilities();
      await loadMyFamilies(alone.api);
      await showPage(tester, MemberAccountScreen(api: alone.api));
      await leaveFamily(tester);
      await snap(tester, '10-only-owner-leave-warning');
      await _tap(
          tester,
          find.widgetWithText(
              FilledButton, words('Leave family', 'परिवार छोड्नुहोस्')));
      expect(alone.left, isFalse);
      await _reveal(
          tester,
          find.text(words('First make somebody else the owner.',
              'पहिले अरू कसैलाई परिवार प्रमुख बनाउनुहोस्।')));
      await snap(tester, '10-only-owner-must-hand-over');
      await closePage(tester);
    });
    testWidgets('MINE-75 11 hand family over ${look.name}', (tester) async {
      final s = _Story()..owner = true;
      await showPage(tester, FamilyGroupScreen(api: s.api));
      await _key(tester, 'family-hand-over');
      await snap(tester, '11-choose-new-owner');
      await _key(tester, 'family-member-p-mina');
      await snap(tester, '11-handover-consequences');
      await _key(tester, 'family-group-yes');
      expect(s.handedOver, isTrue);
      expect(s.writes.last.$3, {'personId': _mina});
      await _reveal(tester, _field('family-admin-p-mina'));
      await snap(tester, '11-mina-now-owner');
      expect(_field('family-hand-over'), findsNothing);
      await closePage(tester);
    });
    testWidgets(
        'MINE-75 12 delete what goes stays code done change mind ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, AccountDeletionScreen(api: s.api));
      await snap(tester, '12-deletion-explanation');
      await _reveal(
          tester,
          find.text(
              words('What is deleted after 30 days', '३० दिनपछि हट्ने विवरण')));
      await snap(tester, '12-what-goes');
      await _reveal(
          tester,
          find.text(
              words('What stays, and for how long', 'के रहन्छ र कति समयसम्म')));
      await snap(tester, '12-what-goes-what-stays');
      await deletionCode(tester);
      await snap(tester, '12-code-and-explicit-confirmation');
      await _key(tester, 'deletion-submit');
      expect(s.api.authToken, isNull);
      await snap(tester, '12-deletion-request-done');
      await closePage(tester);
      // Represents a fresh sign-in during the undo period, not undo after erasure.
      final returning = _Story()..pendingDeletion = true;
      await showPage(tester, AccountDeletionScreen(api: returning.api));
      await snap(tester, '12-change-mind-before-deletion');
      await _key(tester, 'deletion-keep');
      expect(returning.pendingDeletion, isFalse);
      await snap(tester, '12-account-kept');
      await closePage(tester);
    });
    testWidgets('MINE-75 13 MISSING: own data copy ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, settings(s));
      await _reveal(tester, _field('settings-delete-account'));
      await snap(tester, '13-missing-own-data-copy-account-options');
      expect(s.writes, isEmpty);
      await closePage(tester);
    });
    testWidgets(
        'MINE-75 14 Help answer no answer MISSING: contact ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(tester, HelpScreen(api: s.api));
      await tester.enterText(
          _field('help-search'), words('password', 'पासवर्ड'));
      await _key(tester, 'help-question-password-or-delete');
      await snap(tester, '14-help-answer');
      await _reveal(tester, _field('help-search'));
      await tester.enterText(_field('help-search'),
          words('unfindablefictional', 'काल्पनिकनभेटिने'));
      await tester.pumpAndSettle();
      expect(_field('help-empty'), findsOneWidget);
      await snap(tester, '14-no-answer-missing-contact');
      await _key(tester, 'help-empty-clear');
      // Existing guidance names relatives/admins; there is no contact section.
      await tester.enterText(
          _field('help-search'), words('admin', 'व्यवस्थापक'));
      await _key(tester, 'help-question-waiting-meaning');
      await _reveal(tester, _field('help-answer-waiting-meaning'));
      await snap(tester, '14-existing-admin-guidance-missing-contact-section');
      await closePage(tester);
    });
    testWidgets('MINE-75 15 sign out unsent messages ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester,
          MemberAccountScreen(
              api: s.api,
              onSignOut: () async {
                s.signedOut++;
                await s.api.logout();
              }));
      await _key(tester, 'profile-settings');
      await _key(tester, 'settings-logout');
      await snap(tester, '15-sign-out-warning');
      await _tap(tester, find.text(words('Cancel', 'रद्द गर्नुहोस्')));
      expect(s.signedOut, 0);
      // A real pending outbox item, not merely a screenshot of the warning.
      await s.api.chatOutbox.enqueue(conversation, 'Fictional unsent message');
      expect(await s.api.chatOutbox.list(), hasLength(1));
      await _key(tester, 'settings-logout');
      await snap(tester, '15-unsent-messages-will-be-removed');
      await _key(tester, 'settings-logout-confirm');
      expect(s.signedOut, 1);
      expect(s.api.authToken, isNull);
      expect(s.outbox.value, isNull);
      await closePage(tester);
      await showPage(tester, MemberAccountScreen(api: s.api));
      await snap(tester, '15-signed-out');
      await closePage(tester);
    });
    testWidgets('MINE-75 16 offline 02 03 07 12 typed afterwards ${look.name}',
        (tester) async {
      final s = _Story();
      await showPage(
          tester, ProfilePrivacyScreen(apiService: s.api, editDetails: true));
      final occupation = _detail(words('Occupation', 'पेशा'));
      await _reveal(tester, occupation);
      await tester.enterText(occupation, 'Fictional gardener');
      s.offline = true;
      await _key(tester, 'profile-privacy-save');
      await snap(tester, '16-offline-02-details-error');
      await _reveal(tester, occupation);
      expect(tester.widget<TextField>(occupation).controller?.text,
          'Fictional gardener');
      await snap(tester, '16-offline-02-typed-details-kept');
      await _key(tester, 'profile-name-change');
      await _reveal(tester, _field('edit-english-name'));
      await tester.enterText(_field('edit-english-name'), 'Sita Example Test');
      await _key(tester, 'new-proposal-submit');
      await snap(tester, '16-offline-02-correction-not-sent');
      await _reveal(tester, _field('edit-english-name'));
      expect(
          tester
              .widget<TextField>(_field('edit-english-name'))
              .controller
              ?.text,
          'Sita Example Test');
      await snap(tester, '16-offline-02-correction-name-kept');
      await closePage(tester);
      await showPage(tester, ProfilePrivacyScreen(apiService: s.api));
      await changeScope(tester, 'contactVisibility');
      expect(s.privacy['contactVisibility'], 'VERIFIED_COMMUNITY');
      await _reveal(tester, _field('privacy-choice-result'));
      await snap(tester, '16-offline-03-change-failed-rolled-back');
      await _reveal(tester, _field('contactVisibility'));
      await snap(tester, '16-offline-03-original-choice-kept');
      await closePage(tester);
      await showPage(tester, ChangePasswordScreen(api: s.api));
      await tester.enterText(_field('current-password'), 'fictional-old-pass');
      await tester.enterText(_field('new-password'), 'fictional-new-pass');
      await _key(tester, 'change-password-save');
      await snap(tester, '16-offline-07-password-error');
      await _reveal(tester, _field('new-password'));
      expect(
          tester.widget<TextFormField>(_field('new-password')).controller?.text,
          'fictional-new-pass');
      expect(
          tester
              .widget<TextFormField>(_field('current-password'))
              .controller
              ?.text,
          'fictional-old-pass');
      await snap(tester, '16-offline-07-passwords-kept-obscured');
      await closePage(tester);
      s.offline = false;
      await showPage(tester, AccountDeletionScreen(api: s.api));
      await deletionCode(tester);
      s.offline = true;
      await _key(tester, 'deletion-submit');
      expect(s.api.authToken, isNotNull);
      await _reveal(
          tester,
          find.text(words(
              'Outcome unconfirmed. Check your account status before trying again.',
              'नतिजा पुष्टि भएन। फेरि प्रयास गर्नुअघि आफ्नो खाता स्थिति जाँच्नुहोस्।')));
      await snap(tester, '16-offline-12-outcome-unconfirmed');
      await _reveal(tester, _field('deletion-code'));
      expect(tester.widget<TextField>(_field('deletion-code')).controller?.text,
          '123456');
      await snap(tester, '16-offline-12-code-kept-obscured');
      await closePage(tester);
    });
  }
}
