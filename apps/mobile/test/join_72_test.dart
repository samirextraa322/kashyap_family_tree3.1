// JOIN-72 regression cases. Fictional accounts and local HTTP only.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_code_join/add_yourself_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/enter_family_code_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/sign_in_draft.dart';
import 'package:kashyap_mobile/screens/new_family/family_page_parts.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, looks, pumpSmall;
import 'package:kashyap_mobile/widgets/look/app_icon.dart';

String _token(String who) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': who})))}.s';
Map<String, dynamic> _request(
        {String status = 'WAITING', String kind = 'CLAIM_EXISTING'}) =>
    {
      'id': 'req-bina',
      'familyId': 'fam-test',
      'codeId': 'code-test',
      'familyNameEnglish': 'Test family',
      'familyNameNepali': 'परीक्षण परिवार',
      'accountId': 'bina-test',
      'applicantName': 'Bina Test',
      'kind': kind,
      'status': status,
      'targetPersonId': 'bina',
      'targetPersonName': 'Bina Test',
      'relativePersonId': 'ramesh',
      'relativePersonName': 'Ramesh Test',
      'relationToRelative': 'SIBLING',
      'proposedName': 'Bina Test',
      'issuerFirstName': 'Ramesh',
      'createdAt': '2026-12-28T10:00:00.000Z',
    };
Map<String, dynamic> _tree({bool missing = false}) => {
      'familyId': 'fam-test',
      'familyNameEnglish': 'Test family',
      'familyNameNepali': 'परीक्षण परिवार',
      'peopleCount': missing ? 1 : 2,
      'nodes': [
        {
          'id': 'ramesh',
          'name': 'Ramesh Test',
          'state': 'JOINED',
          'generation': 1,
          'parentIds': [],
          'spouseIds': []
        },
        if (!missing)
          {
            'id': 'bina',
            'name': 'Bina Test',
            'state': 'FREE',
            'generation': 1,
            'parentIds': [],
            'spouseIds': []
          },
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
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    signInDraftStore: MemorySignInDraftStore(),
    client: MockClient((request) async {
      if (offline) throw http.ClientException('Offline');
      final path = request.url.path;
      final body = request.body.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(request.body) as Map<String, dynamic>;
      if (request.method != 'GET') writes.add((path, body));
      switch (path) {
        case '/capabilities':
          return jsonResponse({
            'familyCodes': true,
            'familyCodeJoin': true,
            'relativeInvites': true
          });
        case '/auth/email/request':
          emailRequests++;
          return jsonResponse({'otpSessionId': 'fictional-challenge'});
        case '/auth/email/native/verify':
          if (wrongCode) return jsonResponse({'errorCode': 'INVALID_OTP'}, 401);
          return jsonResponse({
            'accessToken': _token('bina-test'),
            'refreshToken': 'fictional-refresh'
          });
        case '/auth/email/password':
          return jsonResponse(request.method == 'GET'
              ? {'available': true, 'set': existingEmail}
              : {'set': true});
        case '/family-code-join/preview':
          if (invalidFamilyCode) {
            return jsonResponse({'errorCode': 'FAMILY_CODE_INVALID'}, 404);
          }
          return jsonResponse({
            'familyId': 'fam-test',
            'familyNameEnglish': 'Test family',
            'familyNameNepali': 'परीक्षण परिवार',
            'inviterFirstName': 'Ramesh',
            'peopleCount': 2,
            'stage': 'STAGE_0'
          });
        case '/family-code-join/tree':
          final tree = _tree(missing: missingPerson);
          if (searchableTree) {
            final nodes = tree['nodes'] as List;
            nodes.addAll([
              for (var i = 0; i < 20; i++)
                {
                  'id': 'relative-$i',
                  'name': 'Relative Test $i',
                  'state': 'FREE',
                  'generation': 1,
                  'parentIds': [],
                  'spouseIds': [],
                }
            ]);
            tree['peopleCount'] = nodes.length;
          }
          return jsonResponse(tree);
        case '/family-code-join/requests':
          return jsonResponse(
              _request(kind: body['kind'] as String? ?? 'CLAIM_EXISTING'));
        case '/family-code-join/admin/families/fam-test/requests':
          return jsonResponse({
            'items': [_request()]
          });
        case '/family-code-join/admin/requests/req-bina/decide':
          return jsonResponse(_request(
              status: body['decision'] == 'DECLINE' ? 'DECLINED' : 'APPROVED'));
        case '/notifications':
          return jsonResponse({
            'items': [
              {
                'id': 'notice-bina',
                'message': 'Bina Test wants to join',
                'action': 'FAMILY_CODE_JOIN_WAITING',
                'destination': '/family-code-join',
                'createdAt': '2026-12-28T10:00:00.000Z',
                'readAt': null,
              }
            ],
            'nextCursor': null
          });
        case '/notifications/notice-bina/read':
          return jsonResponse({});
        case '/profile/me':
          return jsonResponse({
            'personId': null,
            'personalProfile': {'fullName': 'Bina Test', 'nameLanguage': 'en'}
          });
        case '/families/mine':
          return jsonResponse({'families': [], 'canStartFamily': true});
        case '/newcomers/waiting':
          return jsonResponse(
              {'items': [], 'seesFamily': false, 'adminAfterDays': 2});
        case '/family-code-join/me':
          return jsonResponse({'items': []});
      }
      if (path.endsWith('/to-decide') || path.endsWith('/alone-decisions')) {
        return jsonResponse([]);
      }
      return jsonResponse({'message': 'Not found'}, 404);
    }),
  );
  GenealogyApiService signed({bool admin = false}) {
    api.setAuthToken(_token(admin ? 'ramesh-test' : 'bina-test'));
    return api;
  }
}

Finder key(String value) => find.byKey(ValueKey(value));
Future<void> tap(WidgetTester tester, Finder target) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await tester.ensureVisible(target);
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
      final suffix = '${look.name} $scale';
      _Server server() {
        final value = _Server();
        addTearDown(value.api.dispose);
        return value;
      }

      Future<void> show(WidgetTester tester, Widget page) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, scale: scale);
        await tester.pumpAndSettle();
      }

      Future<void> open(WidgetTester tester, Widget page) async {
        await show(
            tester,
            Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => Navigator.push(context,
                            MaterialPageRoute<void>(builder: (_) => page)),
                        child: const Text('Open')))));
        await tap(tester, find.text('Open'));
      }

      Future<void> close(WidgetTester tester) async {
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      }

      Future<void> email(WidgetTester tester, _Server value) async {
        await show(
            tester,
            SignInScreen(
                apiService: value.api,
                passwordSignIn: true,
                onSignedIn: () => value.finished++,
                hasSignedInBefore: () async => false));
        await tap(tester, key('sign-in-create'));
        await tester.enterText(key('sign-in-email'), 'bina@example.test');
        await tap(tester, key('sign-in-submit'));
      }

      Widget admin(_Server value) => AdminJoinReviewScreen(
          api: value.signed(admin: true),
          requestId: 'req-bina',
          initialRequest: FamilyCodeJoinRequest.fromJson(_request()),
          initialTree: FamilyCodeNamesTree.fromJson(_tree()));
      Widget add(_Server value) => AddYourselfScreen(
          api: value.signed(),
          relatives: FamilyCodeNamesTree.fromJson(_tree()).nodes,
          initialRelativeId: 'ramesh');

      testWidgets('JOIN-72-01 complete password label and named action $suffix',
          (tester) async {
        final value = server();
        await email(tester, value);
        await tester.enterText(key('sign-in-code'), '123456');
        await tester.pumpAndSettle();
        final label = find.text(ne ? 'नयाँ पासवर्ड' : 'New password');
        // A wrapping Text above the field, rather than an ellipsised decoration.
        expect(label, findsOneWidget);
        expect(
            tester
                .widget<TextField>(find.descendant(
                    of: key('new-password'), matching: find.byType(TextField)))
                .decoration
                ?.labelText,
            isNull);
        expect(tester.getTopLeft(label).dy,
            lessThan(tester.getTopLeft(key('new-password')).dy));
        expect(find.text(ne ? 'पासवर्ड राख्नुहोस्' : 'Set password'),
            findsOneWidget);
        await tester.enterText(key('new-password'), 'abc');
        await tap(tester, key('new-password-save'));
        expect(value.finished, 0); // Minimum length remains enforced.
        await tester.enterText(key('new-password'), 'FictionalPassword72');
        await tap(tester, key('new-password-save'));
        expect(value.finished, 1);
        await close(tester);
      });

      testWidgets(
          'JOIN-72-02 short email-code help with working change and resend $suffix',
          (tester) async {
        final value = server();
        await email(tester, value);
        expect(
            find.text(ne
                ? 'कोड आएन? अनावश्यक इमेलको बाकस (Spam) हेर्नुहोस् वा इमेल बदल्नुहोस्।'
                : 'No code? Check Spam or change your email.'),
            findsOneWidget);
        final resend = tester.widget<TextButton>(key('sign-in-resend'));
        expect(resend.onPressed, isNull); // Do not bypass the cooldown.
        await tester.pump(const Duration(seconds: 61));
        await tap(tester, key('sign-in-resend'));
        expect(value.emailRequests, 2);
        await tap(tester, find.text(ne ? 'इमेल बदल्नुहोस्' : 'Change email'));
        expect(
            tester.widget<TextFormField>(key('sign-in-email')).controller?.text,
            'bina@example.test');
        await close(tester);
      });

      testWidgets(
          'JOIN-72-03 valid code puts the family next without scan detour $suffix',
          (tester) async {
        final value = server();
        await show(tester, EnterFamilyCodeScreen(api: value.signed()));
        expect(key('fcjoin-scan-qr'), findsOneWidget);
        await tester.enterText(key('fcjoin-code-input'), 'BNS4K7QX');
        await tester.pumpAndSettle();
        expect(key('fcjoin-preview-card'), findsOneWidget);
        expect(key('fcjoin-scan-qr'), findsNothing);
        expect(key('fcjoin-gallery'), findsNothing);
        expect(
            tester
                .widget<TextField>(key('fcjoin-code-input'))
                .controller
                ?.text
                .replaceAll('-', ''),
            'BNS4K7QX');
        await tester.ensureVisible(key('fcjoin-see-tree'));
        await tester.pumpAndSettle();
        expect(tester.getSize(key('fcjoin-see-tree')).height,
            greaterThanOrEqualTo(48));
        // Editing still invalidates the previous family preview.
        value.invalidFamilyCode = true;
        await tester.enterText(key('fcjoin-code-input'), 'ZZZZ9999');
        await tester.pumpAndSettle();
        expect(key('fcjoin-preview-card'), findsNothing);
        expect(key('fcjoin-scan-qr'), findsOneWidget);
        await close(tester);
      });

      testWidgets(
          'JOIN-72-04 never guess child and mark the chosen relationship $suffix',
          (tester) async {
        final value = server();
        await open(tester, add(value));
        expect(
            tester
                .widget<FamilyPrimaryButton>(find.byType(FamilyPrimaryButton))
                .onPressed,
            isNull);
        for (final rel in FamilyCodeJoinRelation.values) {
          expect(
              find.descendant(
                  of: key('fcjoin-relation-${rel.wire}'),
                  matching: find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.check)),
              findsNothing);
        }
        await tap(tester, key('fcjoin-relation-SIBLING'));
        expect(
            find.descendant(
                of: key('fcjoin-relation-SIBLING'),
                matching: find.byWidgetPredicate((w) => w is AppIcon && w.glyph == AppGlyph.check)),
            findsOneWidget);
        expect(tester.getSize(key('fcjoin-relation-SIBLING')).height,
            greaterThanOrEqualTo(48));
        await tester.enterText(key('fcjoin-own-name'), 'Bina Test');
        await tap(tester, key('fcjoin-submit-add'));
        expect(value.writes.last.$2,
            containsPair('relationToRelative', 'SIBLING'));
        expect(
            value.writes.last.$2, containsPair('relativePersonId', 'ramesh'));
        await close(tester);
      });

      testWidgets(
          'JOIN-72-05 add requests review and keeps the known account name $suffix',
          (tester) async {
        final value = server();
        await open(tester, add(value));
        expect(
            find.text(ne
                ? 'अनुरोध पठाउनुहोस्'
                : 'Send request to an admin'),
            findsOneWidget);
        expect(
            tester.widget<TextField>(key('fcjoin-own-name')).controller?.text,
            'Bina Test');
        await tap(tester, key('fcjoin-relation-SPOUSE'));
        await tap(tester, key('fcjoin-submit-add'));
        expect(value.writes.last.$1, '/family-code-join/requests');
        expect(value.writes.last.$2, containsPair('kind', 'ADD_SELF'));
        expect(value.writes.last.$2, containsPair('proposedName', 'Bina Test'));
        await close(tester);
      });

      testWidgets(
          'JOIN-72-06 admin decisions explain access and where undo lives $suffix',
          (tester) async {
        final value = server();
        await open(tester, admin(value));
        expect(
            find.text(ne
                ? 'स्वीकार गर्नुहोस्'
                : 'Approve join request'),
            findsOneWidget);
        expect(
            find.text(ne
                ? 'तपाईं ७ दिनसम्म आफ्नो जवाफ फिर्ता लिन सक्नुहुन्छ।'
                : 'You can undo your answer for 7 days.'),
            findsNothing);
        expect(
            find.text(ne
                ? 'आफ्नो जवाफ ७ दिनसम्म “मेरो परिवार” बाट फिर्ता लिन सकिन्छ।'
                : 'You can undo your answer in My family within 7 days.'),
            findsOneWidget);
        await tap(tester, key('fcjoin-admin-decline'));
        expect(
            find.text(ne
                ? 'Binaको यो परिवार हेर्ने पहुँच बन्द हुन्छ। वृक्षको पुरानो विवरण मेटिँदैन।'
                : 'Bina loses access to this family. Existing tree details stay.'),
            findsOneWidget);
        await tap(tester, find.text(ne ? 'फर्कनुहोस्' : 'Cancel'));
        expect(value.writes.where((w) => w.$1.endsWith('/decide')), isEmpty);
        await tap(tester, key('fcjoin-admin-approve'));
        expect(value.writes.last.$2, containsPair('decision', 'APPROVE'));
        await close(tester);
      });

      testWidgets(
          'JOIN-72-07 refusal reason names its reader and reaches the requester $suffix',
          (tester) async {
        final value = server();
        await open(tester, admin(value));
        await tap(tester, key('fcjoin-admin-decline'));
        expect(
            find.text(ne
                ? 'कारण (वैकल्पिक, उहाँले देख्नुहुन्छ)'
                : 'Reason (optional, shown to them)'),
            findsOneWidget);
        expect(tester.widget<TextField>(key('fcjoin-decline-reason')).maxLength,
            300);
        await tester.enterText(
            key('fcjoin-decline-reason'), 'Please check with your relative.');
        await tap(tester, find.text(ne ? 'फर्कनुहोस्' : 'Cancel'));
        expect(value.writes.where((w) => w.$1.endsWith('/decide')), isEmpty);
        await tap(tester, key('fcjoin-admin-decline'));
        expect(
            tester
                .widget<TextField>(key('fcjoin-decline-reason'))
                .controller
                ?.text,
            'Please check with your relative.');
        await tap(tester, key('fcjoin-admin-decline-confirm'));
        expect(value.writes.last.$2,
            containsPair('reason', 'Please check with your relative.'));
        // The admin's page stays open after a refusal, so it can be undone.
        expect(key('fcjoin-admin-already-answered'), findsOneWidget);
        await close(tester);
        await show(
            tester,
            HalfApprovedShell(
                api: value.api,
                initialRequest: FamilyCodeJoinRequest.fromJson({
                  ..._request(status: 'DECLINED'),
                  'decisionReason': 'Please check with your relative.'
                }),
                enablePolling: false,
                onApproved: () {},
                onEnded: (_) {},
                onSignOut: () async {}));
        expect(
            find.text(
                '${ne ? 'व्यवस्थापकको कारण' : 'Reason from the admin'}: Please check with your relative.'),
            findsOneWidget);
        expect(key('fcjoin-ended-use-code'), findsOneWidget);
        await close(tester);
      });

      testWidgets(
          'JOIN-72-08 other placement words wrap, and the button stays in view $suffix',
          (tester) async {
        final value = server()..searchableTree = true;
        await open(tester, admin(value));
        await tap(tester, key('fcjoin-admin-other-place'));
        final existing =
            find.text(ne ? 'खाली नाम छान्नुहोस्' : 'Choose an existing person');
        expect(tester.renderObject<RenderParagraph>(existing).didExceedMaxLines,
            isFalse);
        expect(
            tester
                .getSize(
                    find.ancestor(of: existing, matching: find.byType(InkWell)).first)
                .height,
            greaterThanOrEqualTo(48));
        final beside =
            find.text(ne ? 'आफन्तको छेउमा राख्नुहोस्' : 'Beside a relative');
        await tap(tester, beside);
        final sibling =
            find.text(FamilyCodeJoinRelation.sibling.optionLabel(nepali: ne));
        await tap(tester, sibling);
        await tap(tester, find.text('Ramesh Test').last);
        // Without scrolling past anybody.
        expect(key('fcjoin-other-place-confirm').hitTestable(), findsOneWidget);
        await tap(tester, key('fcjoin-other-place-confirm'));
        expect(value.writes.last.$2, containsPair('decision', 'OTHER_PLACE'));
        expect(
            value.writes.last.$2, containsPair('relativePersonId', 'ramesh'));
        expect(value.writes.last.$2,
            containsPair('relationToRelative', 'SIBLING'));
        await close(tester);
      });
    }
  }
}
