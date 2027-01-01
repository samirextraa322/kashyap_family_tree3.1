// JOIN-72: Bina Test, 45, has never used the app. Her cousin sent a
// fictional family code in WhatsApp; Ramesh Test reviews her request.
// No birth date is inferred from her age. All accounts and answers are fiction.
// MISSING: 03 registration does not reject an already-used email: it verifies
// ownership, then signs into that account. Password choice follows email proof.
// MISSING: 06 expired and wrong codes share FAMILY_CODE_INVALID, no expiry UI.
// MISSING: 11/14 the refusal screens have no reason entry or displayed reason.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/config/app_layout.dart';
import 'package:kashyap_mobile/screens/family_code_join/add_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/family_code_chat_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/find_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/new_family/first_people_screen.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/person_search_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/screens/start/start_family_screen.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/widgets/newcomer_home.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'start_family_test.dart' show Families;
import 'support/gallery_api.dart';
import 'support/pictures.dart' show loadFonts, picture, pumpSmall;

const _looks = [
  (name: 'ne-light', language: 'ne', dark: false, scale: 2.0),
  (name: 'en-dark', language: 'en', dark: true, scale: 2.0),
  (name: 'ne-light-1.6', language: 'ne', dark: false, scale: 1.6),
];
String _token(String who) => 'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': who})))}.s';
Map<String, dynamic> _request({String status = 'WAITING', String kind = 'CLAIM_EXISTING'}) => {
  'id': 'req-bina', 'familyId': 'fam-test', 'codeId': 'code-test',
  'familyNameEnglish': 'Test family', 'familyNameNepali': 'परीक्षण परिवार',
  'accountId': 'bina-test', 'applicantName': 'Bina Test',
  'kind': kind, 'status': status,
  'targetPersonId': 'bina', 'targetPersonName': 'Bina Test',
  'relativePersonId': 'ramesh', 'relativePersonName': 'Ramesh Test',
  'relationToRelative': 'SIBLING', 'proposedName': 'Bina Test',
  'issuerFirstName': 'Ramesh', 'createdAt': '2026-12-28T10:00:00.000Z',
};
Map<String, dynamic> _tree({bool missing = false}) => {
  'familyId': 'fam-test', 'familyNameEnglish': 'Test family',
  'familyNameNepali': 'परीक्षण परिवार', 'peopleCount': missing ? 1 : 2,
  'nodes': [
    {'id': 'ramesh', 'name': 'Ramesh Test', 'state': 'JOINED', 'generation': 1, 'parentIds': [], 'spouseIds': []},
    if (!missing) {'id': 'bina', 'name': 'Bina Test', 'state': 'FREE', 'generation': 1, 'parentIds': [], 'spouseIds': []},
  ],
};

class _Server {
  bool offline = false;
  bool existingEmail = false;
  bool wrongCode = false;
  bool invalidFamilyCode = false;
  bool missingPerson = false;
  bool searchableTree = false;
  int emailRequests = 0;
  int finished = 0;
  final writes = <(String, Map<String, dynamic>)>[];
  late final api = GenealogyApiService(
    sessionStore: MemorySessionStore(), chatOutboxStore: MemoryChatOutboxStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient((request) async {
      if (offline) throw http.ClientException('Offline');
      final path = request.url.path;
      final body = request.body.isEmpty ? <String, dynamic>{} : jsonDecode(request.body) as Map<String, dynamic>;
      if (request.method != 'GET') writes.add((path, body));
      switch (path) {
        case '/capabilities': return jsonResponse({'familyCodes': true, 'familiesStart': true, 'familyCodeJoin': true, 'relativeInvites': true});
        case '/auth/email/request':
          emailRequests++;
          return jsonResponse({'otpSessionId': 'fictional-challenge'});
        case '/auth/email/native/verify':
          if (wrongCode) return jsonResponse({'errorCode': 'INVALID_OTP'}, 401);
          return jsonResponse({'accessToken': _token('bina-test'), 'refreshToken': 'fictional-refresh'});
        case '/auth/email/password': return jsonResponse(request.method == 'GET' ? {'available': true, 'set': existingEmail} : {'set': true});
        case '/family-code-join/preview':
          if (invalidFamilyCode) return jsonResponse({'errorCode': 'FAMILY_CODE_INVALID'}, 404);
          return jsonResponse({'familyId': 'fam-test', 'familyNameEnglish': 'Test family', 'familyNameNepali': 'परीक्षण परिवार', 'inviterFirstName': 'Ramesh', 'peopleCount': 2, 'stage': 'STAGE_0'});
        case '/family-code-join/tree':
          final tree = _tree(missing: missingPerson);
          if (searchableTree) {
            final nodes = List<dynamic>.of(tree['nodes'] as List);
            tree['nodes'] = nodes;
            nodes.addAll([for (var i = 0; i < 20; i++) {
              'id': 'relative-$i', 'name': 'Relative Test $i',
              'state': 'FREE', 'generation': 1, 'parentIds': [], 'spouseIds': [],
            }]);
            tree['peopleCount'] = nodes.length;
          }
          return jsonResponse(tree);
        case '/family-code-join/requests': return jsonResponse(_request(kind: body['kind'] as String? ?? 'CLAIM_EXISTING'));
        case '/family-code-join/admin/families/fam-test/requests': return jsonResponse({'items': [_request()]});
        case '/family-code-join/admin/requests/req-bina/decide':
          return jsonResponse(_request(status: body['decision'] == 'DECLINE' ? 'DECLINED' : 'APPROVED'));
        case '/notifications': return jsonResponse({'items': [{
          'id': 'notice-bina', 'message': 'Bina Test wants to join',
          'action': 'FAMILY_CODE_JOIN_WAITING', 'destination': '/family-code-join',
          'createdAt': '2026-12-28T10:00:00.000Z', 'readAt': null,
        }], 'nextCursor': null});
        case '/notifications/notice-bina/read': return jsonResponse({});
        case '/profile/me': return jsonResponse({'personId': null, 'personalProfile': {'fullName': 'Bina Test', 'nameLanguage': 'en'}});
        case '/families/mine': return jsonResponse({'families': [], 'canStartFamily': true});
        case '/newcomers/waiting': return jsonResponse({'items': [], 'seesFamily': false, 'adminAfterDays': 2});
        case '/family-code-join/me': return jsonResponse({'items': []});
      }
      if (path.endsWith('/to-decide') || path.endsWith('/alone-decisions')) return jsonResponse([]);
      return jsonResponse({'message': 'Not found'}, 404);
    }),
  );
  GenealogyApiService signed({bool admin = false}) {
    api.setAuthToken(_token(admin ? 'ramesh-test' : 'bina-test'));
    return api;
  }
}

class _BinaFamily extends GalleryFixture {
  _BinaFamily({required super.nepali});
  @override
  Map<String, dynamic> get myProfile => {...super.myProfile,
    'personalProfile': {'fullName': 'Bina Test', 'nameLanguage': 'en'}};
  @override
  Map<String, dynamic> personDetail(String id) => {...super.personDetail(id),
    if (id == GalleryFixture.mePersonId) 'primaryNameEnglish': 'Bina Test',
    if (id == GalleryFixture.mePersonId) 'primaryNameNepali': 'बिना परीक्षण',
    'birthDateBs': null, 'deathDateBs': null, 'gotra': null};
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  for (var i = 0; i < 25 && target.evaluate().isEmpty; i++) {
    await tester.drag(find.byWidgetPredicate((w) => w is Scrollable && axisDirectionToAxis(w.axisDirection) == Axis.vertical).last,
      const Offset(0, -220), warnIfMissed: false);
    await tester.pumpAndSettle();
  }
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(target);
  for (var i = 0; i < 20; i++) { await tester.pump(const Duration(milliseconds: 100)); }
}
Finder _field(String value) => find.byKey(ValueKey(value));
Future<void> _key(WidgetTester tester, String value) => _tap(tester, _field(value));

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());
  for (final look in _looks) {
    final ne = look.language == 'ne';
    _Server story() {
      final server = _Server();
      addTearDown(() => server.api.dispose());
      return server;
    }
    Future<void> show(WidgetTester tester, Widget page) async {
      await pumpSmall(tester, page, language: look.language, dark: look.dark, scale: look.scale);
      await tester.pumpAndSettle();
    }
    Future<void> openPage(WidgetTester tester, Widget page) async {
      await show(tester, Builder(builder: (context) => Scaffold(body: TextButton(
        onPressed: () => Navigator.push(context, MaterialPageRoute<dynamic>(builder: (_) => page)),
        child: const Text('Open')))));
      await _tap(tester, find.text('Open'));
    }
    Future<void> snap(WidgetTester tester, String step) async {
      await tester.pump(const Duration(seconds: 1));
      await picture(tester, '$step-${look.name}');
      expect(tester.takeException(), isNull);
    }
    Future<void> close(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    }
    Widget signIn(_Server server, {ValueChanged<Locale>? language}) => SignInScreen(
      apiService: server.api, passwordSignIn: true,
      onSignedIn: () => server.finished++, onLanguageSelected: language,
      hasSignedInBefore: () async => false);
    Future<void> emailStep(WidgetTester tester, _Server server) async {
      await show(tester, signIn(server));
      await _key(tester, 'sign-in-create');
      await tester.enterText(_field('sign-in-email'), 'bina@example.test');
      await _key(tester, 'sign-in-submit');
      expect(_field('sign-in-code'), findsOneWidget);
    }
    Widget waiting(_Server server, {AppTab tab = AppTab.home, String status = 'WAITING'}) => HalfApprovedShell(
      api: server.api, initialRequest: FamilyCodeJoinRequest.fromJson(_request(status: status)),
      initialTab: tab, initialTree: FamilyCodeNamesTree.fromJson(_tree()),
      initialPosts: const [], initialEvents: const [], enablePolling: false,
      onApproved: () {}, onEnded: (_) {}, onSignOut: () async {});

    testWidgets('JOIN-72 01 first page ${look.name}', (tester) async {
      await show(tester, signIn(story(), language: (_) {}));
      expect(_field('sign-in-email'), findsOneWidget);
      await snap(tester, '01-first-page');
      await close(tester);
    });
    testWidgets('JOIN-72 02 choose language ${look.name}', (tester) async {
      Locale? selected;
      await show(tester, signIn(story(), language: (value) => selected = value));
      await _tap(tester, find.text(ne ? 'English' : 'नेपाली').first);
      expect(selected?.languageCode, ne ? 'en' : 'ne');
      await snap(tester, '02-language-choice');
      await close(tester);
    });
    testWidgets('JOIN-72 03 account empty weak used email MISSING rejection ${look.name}', (tester) async {
      final server = story();
      await show(tester, signIn(server));
      await _key(tester, 'sign-in-create');
      await _key(tester, 'sign-in-submit');
      expect(server.emailRequests, 0);
      await snap(tester, '03-account-empty');
      await tester.enterText(_field('sign-in-email'), 'bina@example.test');
      await _key(tester, 'sign-in-submit');
      await tester.enterText(_field('sign-in-code'), '123456');
      await tester.pumpAndSettle();
      expect(_field('new-password'), findsOneWidget);
      await tester.enterText(_field('new-password'), 'abc');
      await _key(tester, 'new-password-save');
      expect(server.finished, 0);
      await snap(tester, '03-account-weak-password');
      await tester.enterText(_field('new-password'), 'FictionalPassword72');
      await _key(tester, 'new-password-save');
      expect(server.finished, 1);
      await close(tester);
      final used = story()..existingEmail = true;
      await emailStep(tester, used);
      await snap(tester, '03-used-email-verify-missing-rejection');
      await tester.enterText(_field('sign-in-code'), '123456');
      await tester.pumpAndSettle();
      expect(used.finished, 1);
      expect(_field('new-password'), findsNothing);
      await close(tester);
    });
    testWidgets('JOIN-72 04 email code wrong resend right ${look.name}', (tester) async {
      final server = story()..wrongCode = true;
      await emailStep(tester, server);
      await snap(tester, '04-email-code');
      await tester.enterText(_field('sign-in-code'), '000000');
      await tester.pumpAndSettle();
      expect(_field('sign-in-error'), findsOneWidget);
      await snap(tester, '04-email-wrong');
      await tester.pump(const Duration(seconds: 61));
      await _key(tester, 'sign-in-resend');
      expect(server.emailRequests, 2);
      await snap(tester, '04-email-resent');
      server.wrongCode = false;
      await tester.enterText(_field('sign-in-code'), '123456');
      await tester.pumpAndSettle();
      expect(_field('new-password'), findsOneWidget);
      await snap(tester, '04-email-right');
      await close(tester);
    });
    testWidgets('JOIN-72 05 signed in without family ${look.name}', (tester) async {
      final server = story();
      await show(tester, Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(20),
        child: NewcomerHome(api: server.signed(), onFind: () {}, onCalendar: () {}, onProfile: () {}))));
      await snap(tester, '05-no-family-home');
      await _tap(tester, _field('newcomer-start-family'));
      await snap(tester, '05-no-family-start-option');
      await close(tester);
    });
    testWidgets('JOIN-72 06 family code right wrong expired MISSING expiry wording ${look.name}', (tester) async {
      for (final outcome in ['wrong', 'expired', 'right']) {
        final server = story()..invalidFamilyCode = outcome != 'right';
        await show(tester, EnterFamilyCodeScreen(api: server.signed()));
        await tester.enterText(_field('fcjoin-code-input'), outcome == 'wrong' ? 'ZZZZ9999' : 'BNS4K7QX');
        await tester.pumpAndSettle();
        expect(_field(outcome == 'right' ? 'fcjoin-preview-card' : 'fcjoin-error'), findsOneWidget);
        await snap(tester, '06-code-$outcome');
        await close(tester);
      }
    });
    testWidgets('JOIN-72 07 family names and tree ${look.name}', (tester) async {
      final server = story();
      await show(tester, EnterFamilyCodeScreen(api: server.signed()));
      await tester.enterText(_field('fcjoin-code-input'), 'BNS4K7QX');
      await tester.pumpAndSettle();
      await _key(tester, 'fcjoin-see-tree');
      expect(_field('fcjoin-node-bina'), findsOneWidget);
      await snap(tester, '07-family-tree');
      await close(tester);
    });
    testWidgets('JOIN-72 08 find Bina This is me ${look.name}', (tester) async {
      final server = story();
      await show(tester, FindYourselfScreen(api: server.signed(), familyId: 'fam-test'));
      await _key(tester, 'fcjoin-node-bina');
      expect(_field('fcjoin-me-sheet'), findsOneWidget);
      await snap(tester, '08-this-is-me');
      // Keep a route below: the real screen pops the submitted request.
      await close(tester);
      await openPage(tester, FindYourselfScreen(api: server.api, familyId: 'fam-test', initialSelectedId: 'bina'));
      await _key(tester, 'fcjoin-confirm-me');
      expect(server.writes.last.$1, '/family-code-join/requests');
      expect(server.writes.last.$2, {'kind': 'CLAIM_EXISTING', 'targetPersonId': 'bina'});
      await close(tester);
    });
    testWidgets('JOIN-72 09 not there add beside relative ${look.name}', (tester) async {
      final server = story()..missingPerson = true;
      await openPage(tester, FindYourselfScreen(api: server.signed(), familyId: 'fam-test'));
      await _key(tester, 'fcjoin-add-me-open');
      expect(find.byType(AddYourselfScreen), findsOneWidget);
      await snap(tester, '09-not-listed-add');
      await _key(tester, 'fcjoin-change-relative');
      await _tap(tester, find.text('Ramesh Test').last);
      await _key(tester, 'fcjoin-relation-SIBLING');
      await tester.enterText(_field('fcjoin-own-name'), 'Bina Test');
      await snap(tester, '09-add-beside-relative');
      await _key(tester, 'fcjoin-submit-add');
      final sent = server.writes.last;
      expect(sent.$1, '/family-code-join/requests');
      expect(sent.$2, containsPair('relativePersonId', 'ramesh'));
      expect(sent.$2, containsPair('proposedName', 'Bina Test'));
      await close(tester);
    });
    testWidgets('JOIN-72 10 waiting Home tree community chat ${look.name}', (tester) async {
      final server = story();
      server.signed();
      for (final tab in [AppTab.home, AppTab.tree, AppTab.community]) {
        await show(tester, waiting(server, tab: tab));
        await snap(tester, '10-waiting-${tab.name}');
        await close(tester);
      }
      await show(tester, FamilyCodeChatScreen(api: server.api, requestId: 'req-bina', isAdmin: false,
        initialDetail: const FamilyCodeJoinChatDetail(otherUserId: 'ramesh-test', otherNameEn: 'Ramesh Test',
          otherNameNe: 'रमेश परीक्षण', blocked: false, blockedByMe: false, canWrite: true, messages: [])));
      await tester.enterText(_field('fcjoin-chat-input'), 'I am Bina Test. Please check my request.');
      await snap(tester, '10-waiting-chat');
      await close(tester);
    });
    testWidgets('JOIN-72 11 refused next step MISSING reason ${look.name}', (tester) async {
      final server = story();
      server.signed();
      await show(tester, waiting(server, status: 'DECLINED'));
      expect(_field('fcjoin-ended-page'), findsOneWidget);
      await snap(tester, '11-refused-missing-reason');
      await _key(tester, 'fcjoin-ended-use-code');
      expect(find.byType(EnterFamilyCodeScreen), findsOneWidget);
      await snap(tester, '11-refused-next-code');
      await close(tester);
    });
    testWidgets('JOIN-72 12 approved first Home ${look.name}', (tester) async {
      final server = story();
      server.signed();
      await show(tester, waiting(server, status: 'APPROVED'));
      expect(_field('fcjoin-approved-page'), findsOneWidget);
      await snap(tester, '12-approved');
      await close(tester);
      final api = GalleryApi(fixture: _BinaFamily(nepali: ne));
      addTearDown(api.dispose);
      await show(tester, PersonSearchScreen(apiService: api));
      await snap(tester, '12-approved-first-home');
      await close(tester);
    });
    testWidgets('JOIN-72 13 Ramesh notification and request list ${look.name}', (tester) async {
      final server = story();
      await show(tester, NotificationInboxScreen(apiService: server.signed(admin: true)));
      expect(find.text('Bina Test wants to join'), findsOneWidget);
      await snap(tester, '13-ramesh-notification');
      await close(tester);
      await show(tester, Scaffold(body: SingleChildScrollView(child: ReviewSection(api: server.api, familyId: 'fam-test'))));
      expect(_field('review-fcjoin-req-bina'), findsOneWidget);
      await snap(tester, '13-ramesh-request-list');
      await close(tester);
    });
    testWidgets('JOIN-72 14 Ramesh review approve refuse other place MISSING reason ${look.name}', (tester) async {
      for (final action in ['other-place', 'decline', 'approve']) {
        final server = story();
        await openPage(tester, AdminJoinReviewScreen(api: server.signed(admin: true), requestId: 'req-bina',
          initialRequest: FamilyCodeJoinRequest.fromJson(_request()), initialTree: FamilyCodeNamesTree.fromJson(_tree())));
        await snap(tester, '14-review-$action');
        await _key(tester, 'fcjoin-admin-$action');
        await snap(tester, '14-review-$action-open');
        if (action == 'decline') {
          await _key(tester, 'fcjoin-admin-decline-confirm');
          expect(server.writes.last.$2, containsPair('decision', 'DECLINE'));
        } else if (action == 'approve') {
          expect(server.writes.last.$2, containsPair('decision', 'APPROVE'));
        } else {
          await _tap(tester, find.text('Bina Test').last);
          await _key(tester, 'fcjoin-other-place-confirm');
          expect(server.writes.last.$2, containsPair('decision', 'OTHER_PLACE'));
          expect(server.writes.last.$2, containsPair('existingPersonId', 'bina'));
        }
        await close(tester);
      }
    });
    testWidgets('JOIN-72 15 own family first parent child ${look.name}', (tester) async {
      final families = Families();
      await show(tester, StartChoiceScreen(onInvited: () {}, onStartNew: () {}, onLater: () {}));
      await snap(tester, '15-start-choice');
      await close(tester);
      await show(tester, StartFamilyScreen(api: families.api));
      await snap(tester, '15-own-family-name');
      await _key(tester, 'family-name-skip-bottom');
      await _key(tester, 'photo-place-skip-bottom');
      expect(find.byType(FirstPeopleScreen), findsOneWidget);
      // A family being started opens the close family page for every slot.
      await _key(tester, 'first-people-slot-father');
      await tester.enterText(_field('family-name-f'), 'Hari Test');
      await snap(tester, '15-first-father-form');
      await _key(tester, 'family-check');
      await snap(tester, '15-first-father-check');
      await close(tester);
    });
    testWidgets('JOIN-72 16 offline at email code family code This is me ${look.name}', (tester) async {
      final email = story();
      await emailStep(tester, email);
      email.offline = true;
      await tester.enterText(_field('sign-in-code'), '123456');
      await tester.pumpAndSettle();
      expect(_field('sign-in-error'), findsOneWidget);
      expect(tester.widget<TextFormField>(_field('sign-in-code')).controller?.text, '123456');
      await snap(tester, '16-offline-email-code-kept');
      email.offline = false;
      await _key(tester, 'sign-in-submit');
      expect(_field('new-password'), findsOneWidget);
      await snap(tester, '16-email-reconnected');
      await close(tester);
      final code = story()..offline = true;
      await show(tester, EnterFamilyCodeScreen(api: code.signed()));
      await tester.enterText(_field('fcjoin-code-input'), 'BNS4K7QX');
      await tester.pumpAndSettle();
      expect(_field('fcjoin-error'), findsOneWidget);
      expect(tester.widget<TextField>(_field('fcjoin-code-input')).controller?.text.replaceAll('-', ''), 'BNS4K7QX');
      await snap(tester, '16-offline-family-code-kept');
      code.offline = false;
      await _key(tester, 'fcjoin-retry');
      expect(_field('fcjoin-preview-card'), findsOneWidget);
      await snap(tester, '16-code-reconnected');
      await close(tester);
      final claim = story()..searchableTree = true;
      await show(tester, FindYourselfScreen(api: claim.signed(), familyId: 'fam-test'));
      await tester.enterText(_field('fcjoin-tree-search'), 'Bina');
      await tester.pumpAndSettle();
      await _key(tester, 'fcjoin-search-node-bina');
      claim.offline = true;
      await _key(tester, 'fcjoin-confirm-me');
      expect(_field('fcjoin-me-sheet'), findsOneWidget);
      await snap(tester, '16-offline-this-is-me-kept');
      expect(tester.widget<TextField>(_field('fcjoin-tree-search')).controller?.text, 'Bina');
      claim.offline = false;
      await snap(tester, '16-search-kept-after-reconnect');
      await close(tester);
    });
  }
}
