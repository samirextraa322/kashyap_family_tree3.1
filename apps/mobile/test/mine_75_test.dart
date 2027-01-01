// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/account_deletion_screen.dart';
import 'package:kashyap_mobile/screens/blocked_people_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/device_sessions_screen.dart';
import 'package:kashyap_mobile/screens/help_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/screens/settings_screen.dart';
import 'package:kashyap_mobile/widgets/appearance.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'chat_outbox_test.dart' show conversation;
import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart' show loadFonts, looks, pumpSmall;

class _Phone {
  _Phone() {
    api = ChatTestApi(connection, MockClient(answer));
    api.setAuthToken('x.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'sita',
          'roles': ['MEMBER']
        })))}.y');
    addTearDown(api.dispose);
  }
  final connection = FakeChatConnection();
  late final ChatTestApi api;
  bool failSave = false,
      failRead = false,
      withoutEmail = false,
      deleted = false;
  int writes = 0, reads = 0;
  final operations = <String>[];
  final privacy = <String, dynamic>{
    'profileVisibility': 'RELATIVES',
    'contactVisibility': 'VERIFIED_COMMUNITY',
    'addressVisibility': 'IMMEDIATE_FAMILY',
    'dobVisibility': 'RELATIVES',
    'showInFamilyLine': true
  };
  Future<http.Response> answer(http.Request r) async {
    final path = r.url.path;
    operations.add('${r.method} $path');
    if (path == '/profile/me') {
      reads++;
      if (failRead) throw http.ClientException('Fictional offline');
      return jsonResponse({
        'personId': 'fictional-sita',
        'person': {
          'primaryNameEnglish': 'Sita Test',
          'primaryNameNepali': 'सीता परीक्षण'
        },
        'privacy': Map.of(privacy)
      });
    }
    if (path == '/profile/profile') {
      writes++;
      privacy.addAll(
          Map<String, dynamic>.from(jsonDecode(r.body)['privacy'] as Map));
      if (failSave) throw http.ClientException('Reply lost after save');
      return jsonResponse({});
    }
    if (path == '/auth/sessions') {
      final next = r.url.queryParameters.containsKey('cursor');
      return jsonResponse({
        'items': [
          {
            'id': next ? 'older' : 'current',
            'platform': next ? 'ios' : 'android',
            'isCurrent': !next,
            'label': next ? 'Older fictional phone' : 'Current fictional phone'
          }
        ],
        'nextCursor': next ? null : 'current'
      });
    }
    if (path == '/qr-join/me') {
      if (withoutEmail && deleted) {
        throw http.ClientException('Deadline unavailable');
      }
      return jsonResponse({
        'needsEmail': withoutEmail,
        if (!withoutEmail) 'deletionAt': '2027-01-31T12:00:00.000Z'
      });
    }
    if (path == '/me/delete-challenge') {
      return jsonResponse({
        'challengeId': 'fictional-deletion',
        'confirmCode': '123456',
        'expiresAt': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 5))
            .toIso8601String()
      });
    }
    if (path == '/me/delete') {
      deleted = true;
      return jsonResponse({
        'success': true,
        'genealogyPreserved': true,
        'deletedAt': '2027-01-01T12:00:00.000Z',
        'deletionEffectiveAt': '2027-01-31T12:00:00.000Z',
        'staySignedIn': true
      });
    }
    if (path == '/auth/mfa/status') {
      return jsonResponse({'eligible': false, 'enrolled': false});
    }
    if (path == '/chat/blocks') {
      return jsonResponse({
        'items': [
          {
            'userId': 'other',
            'nameEnglish': 'Bimal Test',
            'nameNepali': 'विमल परीक्षण'
          }
        ]
      });
    }
    if (path.startsWith('/chat/')) return jsonResponse({'success': true});
    return jsonResponse({}, 404);
  }
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
    await tester.drag(
        find
            .byWidgetPredicate((w) =>
                w is Scrollable &&
                axisDirectionToAxis(w.axisDirection) == Axis.vertical)
            .last,
        const Offset(0, -200));
    await tester.pumpAndSettle();
  }
  expect(target, findsOneWidget);
  await Scrollable.ensureVisible(tester.element(target), alignment: .5);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _reveal(tester, target);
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
      String words(String en, String np) => ne ? np : en;
      final variant = '${look.name} $scale';
      Future<void> show(WidgetTester t, Widget page) async {
        await pumpSmall(t, page,
            language: look.language, dark: look.dark, scale: scale);
        await t.pumpAndSettle();
      }

      Future<void> choosePrivate(WidgetTester t) async {
        await _tap(t, find.byKey(const Key('dobVisibility')));
        await _tap(t, find.text(words('Only me', 'म मात्र')).last);
      }

      testWidgets(
          'MINE-75-01 readable privacy title and saved birthday audience $variant',
          (t) async {
        final s = _Phone();
        await show(t, ProfilePrivacyScreen(apiService: s.api));
        expect(find.text(words('Who can see my details', 'मेरो विवरण कसले देख्छ')), findsOneWidget);
        await choosePrivate(t);
        expect(s.privacy['dobVisibility'], 'PRIVATE');
        await _tap(t, find.byKey(const Key('privacy-choice-undo')));
        expect(s.privacy['dobVisibility'], 'RELATIVES');
        final field = find.byKey(const Key('dobVisibility'));
        expect(t.state<FormFieldState<dynamic>>(field).value.toString(),
            contains('relatives'));
        expect(t.takeException(), isNull);
      });
      testWidgets(
          'MINE-75-02 lost save reply requires a successful check $variant',
          (t) async {
        final s = _Phone()..failSave = true;
        await show(t, ProfilePrivacyScreen(apiService: s.api));
        await choosePrivate(t);
        s.failRead = true;
        await _tap(t, find.byKey(const Key('privacy-check')));
        expect(
            find.text(words('Who can see it is unconfirmed.',
                'कसले देख्छ भन्ने पुष्टि भएको छैन।')),
            findsWidgets);
        final field = find.byKey(const Key('dobVisibility'));
        expect((t.widget(field) as dynamic).onChanged, isNull);
        expect(s.writes, 1);
        s.failRead = false;
        await _tap(t, find.byKey(const Key('privacy-check')));
        expect(t.state<FormFieldState<dynamic>>(field).value.toString(),
            contains('private'));
        expect((t.widget(field) as dynamic).onChanged, isNotNull);
        expect(s.writes, 1);
        expect(t.takeException(), isNull);
      });
      testWidgets(
          'MINE-75-03 mother can open Help before appearance choices $variant',
          (t) async {
        final s = _Phone();
        await show(
            t,
            AppearanceScope(
                mode: ThemeMode.light,
                onSelected: (_) {},
                child: SettingsScreen(api: s.api, onLanguageSelected: (_) {})));
        final help = find.byKey(const Key('settings-help'));
        expect(help.hitTestable(), findsOneWidget);
        expect(t.getTopLeft(help).dy,
            lessThan(t.getTopLeft(find.text(words('Language', 'भाषा'))).dy));
        await t.tap(help);
        await t.pumpAndSettle();
        expect(find.byType(HelpScreen), findsOneWidget);
        expect(t.takeException(), isNull);
      });
      testWidgets(
          'MINE-75-04 all-device sign-out names this phone and drafts $variant',
          (t) async {
        final s = _Phone();
        await show(t, DeviceSessionsScreen(apiService: s.api));
        await _tap(t, find.byKey(const Key('logout-all')));
        expect(
            find.text(words(
                'This phone signs out too. You must sign in again. Unsent messages and drafts on this phone are removed.',
                'यो फोन पनि साइन आउट हुन्छ। फेरि साइन इन गर्नुपर्नेछ। यो फोनका नपठाइएका सन्देश र मस्यौदा हट्छन्।')),
            findsOneWidget);
        expect(
            t.widget<AlertDialog>(find.byType(AlertDialog)).scrollable, isTrue);
        await _tap(t, find.widgetWithText(TextButton, words('Cancel', 'रद्द')));
        expect(s.operations.where((p) => p.startsWith('POST')), isEmpty);
        expect(s.api.authToken, isNotNull);
        expect(t.takeException(), isNull);
      });
      testWidgets(
          'MINE-75-05 older phones keep current phone in the list $variant',
          (t) async {
        final s = _Phone();
        await show(t, DeviceSessionsScreen(apiService: s.api));
        await _tap(t, find.text(words('Next devices', 'अर्को पृष्ठ')));
        // The list can be off screen, but its current device must still exist.
        await _reveal(t, find.text('Older fictional phone'));
        t
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .jumpTo(0);
        await t.pumpAndSettle();
        expect(find.text('Current fictional phone'), findsOneWidget);
        expect(s.operations.where((p) => p == 'GET /auth/sessions').length, 2);
        expect(t.takeException(), isNull);
      });
      testWidgets('MINE-75-06 report reason wraps and dialog scrolls $variant',
          (t) async {
        final s = _Phone();
        await show(
            t,
            ChatConversationScreen(
                api: s.api,
                userId: 'sita',
                conversation: const {
                  'id': conversation,
                  'type': 'DIRECT',
                  'isParticipant': true,
                  'partnerName': 'Bimal Test',
                  'partnerNameNepali': 'विमल परीक्षण'
                }));
        s.connection.events.add({
          'type': 'snapshot',
          'conversationId': conversation,
          'typingUserIds': <String>[],
          'messages': [
            {
              'id': 'bother',
              'senderUserId': 'other',
              'sequence': 1,
              'content': 'Fictional unwanted message',
              'isDeleted': false,
              'readByUserIds': <String>[],
              'deliveredToUserIds': <String>[]
            }
          ]
        });
        await t.pumpAndSettle();
        await t.longPress(find.byKey(const Key('chat-message-bother')));
        await t.pumpAndSettle();
        await _tap(t, find.text(words('Report message', 'उजुरी')));
        expect(
            t.widget<AlertDialog>(find.byType(AlertDialog)).scrollable, isTrue);
        final field = find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField));
        expect(t.widget<TextField>(field).minLines, 2);
        expect(
            find.text(words('Report reason', 'उजुरीको कारण')), findsOneWidget);
        await t.enterText(field, 'Fictional repeated unwanted messages');
        await t.pump();
        await _tap(
            t,
            find.widgetWithText(
                FilledButton, words('Submit report', 'पठाउनुहोस्')));
        expect(
            s.operations,
            contains(
                'POST /chat/conversations/$conversation/messages/bother/report'));
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(seconds: 5));
      });
      testWidgets(
          'MINE-75-07 unblock does not promise the other person unblocks $variant',
          (t) async {
        final s = _Phone();
        await show(t, BlockedPeopleScreen(api: s.api));
        await _tap(t, find.byKey(const Key('unblock-other')));
        expect(
            find.text(words(
                'You can write to each other and see each other’s posts and comments again, unless they have blocked you too.',
                'एकअर्कालाई सन्देश पठाउन र पोस्ट र टिप्पणी देख्न सक्नुहुनेछ, उहाँले पनि तपाईंलाई रोक्नुभएको छैन भने।')),
            findsOneWidget);
        await _tap(t, find.widgetWithText(TextButton, words('Cancel', 'रद्द')));
        expect(s.operations.where((p) => p.startsWith('DELETE')), isEmpty);
        expect(t.takeException(), isNull);
      });
      testWidgets('MINE-75-08 deletion deadline names both calendars $variant',
          (t) async {
        final s = _Phone();
        await show(t, AccountDeletionScreen(api: s.api));
        final deadline =
            t.widget<Text>(find.byKey(const Key('deletion-waiting'))).data!;
        expect(deadline, contains(ne ? 'वि.सं.' : 'BS'));
        expect(deadline, contains(ne ? 'ई.सं.' : 'AD'));
        await _reveal(t, find.byKey(const Key('deletion-keep')));
        expect(find.byKey(const Key('deletion-keep')).hitTestable(),
            findsOneWidget);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        final noEmail = _Phone()..withoutEmail = true;
        const guard = MethodChannel('kashyap/guard');
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            guard, (call) async => call.method == 'unlock' ? 'yes' : null);
        addTearDown(() => t.binding.defaultBinaryMessenger
            .setMockMethodCallHandler(guard, null));
        await show(t, AccountDeletionScreen(api: noEmail.api));
        await _tap(t, find.byKey(const Key('deletion-request')));
        await _tap(t, find.byKey(const Key('deletion-confirm')));
        await _tap(t, find.byKey(const Key('deletion-submit')));
        expect(noEmail.deleted, isTrue);
        expect(
            t.widget<Text>(find.byKey(const Key('deletion-waiting'))).data,
            words(
                'Deletion requested. Date unavailable. You can keep your account here.',
                'खाता हटाउन अनुरोध भयो। मिति उपलब्ध छैन। यहीँबाट खाता राख्न सकिन्छ।'));
        await _reveal(t, find.byKey(const Key('deletion-keep')));
        expect(find.byKey(const Key('deletion-keep')).hitTestable(),
            findsOneWidget);
        expect(t.takeException(), isNull);
      });
    }
  }
}
