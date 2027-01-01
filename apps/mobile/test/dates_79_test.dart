// DATES-79 regression cases. Made-up names and local HTTP only; every time is
// fixed, and midday UTC so that no phone zone changes the day.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/branches/new_branch_screen.dart';
import 'package:kashyap_mobile/screens/cultural_content_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/help_screen.dart';
import 'package:kashyap_mobile/screens/my_change_requests_screen.dart';
import 'package:kashyap_mobile/services/families.dart';
import 'package:kashyap_mobile/services/friendly_time.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_queue.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'start_family_test.dart' show family;
import 'support/pictures.dart' show loadFonts, looks, pumpSmall;

const _sent = '2026-12-26T06:00:00.000Z';
const _until = '2027-01-02T06:00:00.000Z';
const _email = 'help@example.test';

String _token() =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me-test'})))}.s';

GenealogyApiService _api({String? email = _email, bool signedIn = true}) {
  final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient((http.Request request) async {
      final path = request.url.path;
      if (path.endsWith('/capabilities')) {
        return jsonResponse({'publicHelpEmail': email});
      }
      if (path.endsWith('/claims/to-decide')) {
        return jsonResponse([
          {
            'id': 'c1',
            'status': 'PENDING_TIER1',
            'createdAt': _sent,
            'claimantName': 'Niraj Test',
            'personName': {'ne': 'निरज परीक्षण', 'en': 'Niraj Test'},
            'otherReviewer': true,
            'warnings': <String>[],
          }
        ]);
      }
      if (path.endsWith('/change-requests/to-decide')) {
        return jsonResponse(<Object>[]);
      }
      if (path.endsWith('/claims/alone-decisions')) {
        return jsonResponse([
          {'id': 'a1', 'undoUntil': _until}
        ]);
      }
      if (path.endsWith('/family-code-join/admin/requests/req-1')) {
        return jsonResponse({
          'id': 'req-1',
          'familyId': 'family-1',
          'codeId': 'code-1',
          'accountId': 'bina-test',
          'applicantName': 'Bina Test',
          'kind': 'CLAIM_EXISTING',
          'status': 'WAITING',
          'targetPersonId': 'bina',
          'targetPersonName': 'Bina Test',
          'issuerFirstName': 'Ramesh',
          'createdAt': _sent,
        });
      }
      if (path.endsWith('/change-requests')) {
        return jsonResponse([
          {
            'id': 'r1',
            'requesterUserId': 'me-test',
            'type': 'EDIT_PERSON',
            'status': 'PENDING',
            'createdAt': _sent,
            'proposedChanges': {'occupation': 'Teacher'},
          }
        ]);
      }
      return jsonResponse({'message': 'Not found'}, 404);
    }),
  );
  if (signedIn) api.setAuthToken(_token());
  addTearDown(api.dispose);
  return api;
}

class _Culture extends GenealogyApiService {
  _Culture() : super(sessionStore: MemorySessionStore());
  @override
  String? get authToken => 'fictional-widget-token';
  @override
  Future<dynamic> requestJson(String path,
          {String method = 'GET',
          Map<String, dynamic>? data,
          String? boundAccountId}) async =>
      [
        {
          'id': 'story',
          'title_nepali': 'परीक्षण इतिहास',
          'title_english': 'Fictional history',
          'content_nepali': 'परीक्षण सामग्री',
          'content_english': 'Fictional words',
          'version': 1,
          'published_at': _sent,
          'provenance': 'Fictional source',
        }
      ];
}

void main() {
  setUpAll(loadFonts);
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    phoneOffsetAt = (_) => const Duration(minutes: 345);
  });
  tearDown(resetPhoneOffset);

  test('outside the BS table only the AD day is said, nothing is guessed', () {
    expect(reviewDay(DateTime.utc(1900, 1, 1), nepali: false), '1 Jan 1900 AD');
  });

  for (final look in looks) {
    for (final scale in [1.0, 2.0]) {
      final ne = look.language == 'ne';
      final variant = '${look.name} $scale';
      final sent = ne
          ? '११ पुस २०८३ वि.सं. · २६ डिसेम्बर २०२६ ई.सं.'
          : '11 Poush 2083 BS · 26 Dec 2026 AD';
      final until = ne
          ? '१८ पुस २०८३ वि.सं. · २ जनवरी २०२७ ई.सं.'
          : '18 Poush 2083 BS · 2 Jan 2027 AD';

      Future<void> show(WidgetTester tester, Widget page) async {
        await pumpSmall(tester, page,
            language: look.language, dark: look.dark, scale: scale);
        await tester.pumpAndSettle();
      }

      Future<void> reveal(WidgetTester tester, Finder target) async {
        await tester.scrollUntilVisible(target, 250,
            scrollable: find.byType(Scrollable).first, maxScrolls: 100);
        await tester.pumpAndSettle();
      }

      Future<void> close(WidgetTester tester) async {
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 5));
      }

      testWidgets('join request page says both dates $variant', (tester) async {
        await show(tester,
            AdminJoinReviewScreen(api: _api(), requestId: 'req-1'));
        expect(find.textContaining(sent), findsOneWidget);
        await close(tester);
      });

      testWidgets('review queue says both dates $variant', (tester) async {
        await show(
            tester,
            Scaffold(
                body: SingleChildScrollView(
                    child: ReviewSection(api: _api(), familyId: 'family-1'))));
        expect(find.textContaining(sent), findsOneWidget);
        expect(find.textContaining(until), findsOneWidget);
        await close(tester);
      });

      testWidgets('culture list and story say both dates $variant',
          (tester) async {
        final api = _Culture();
        addTearDown(api.dispose);
        await show(tester, CulturalContentScreen(apiService: api));
        await reveal(tester, find.text(sent));
        await tester.tap(find.text(ne ? 'परीक्षण इतिहास' : 'Fictional history'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('culture-story-date')), findsOneWidget);
        await close(tester);
      });

      testWidgets('my requests say both dates $variant', (tester) async {
        await show(tester, MyChangeRequestsScreen(api: _api()));
        await reveal(tester, find.textContaining(sent));
        expect(find.textContaining(sent), findsOneWidget);
        await close(tester);
      });

      testWidgets('new branch labels stand above their fields $variant',
          (tester) async {
        final semantics = tester.ensureSemantics();
        await show(
            tester,
            NewBranchScreen(
                api: _api(),
                family: Family.fromJson(family(personId: 'p-hari'))));

        Future<void> check(Finder field, String label) async {
          await reveal(tester, field);
          expect(tester.widget<TextField>(field).decoration!.labelText, isNull);
          final words = find.text(label);
          expect(tester.getRect(words).bottom,
              lessThanOrEqualTo(tester.getRect(field).top));
          expect(tester.getSemantics(field).label, contains(label));
        }

        await check(find.byKey(const Key('person-finder')),
            ne ? 'पुर्खाको नाम लेख्नुहोस्' : 'Type ancestor name');
        semantics.dispose();
        await close(tester);
      });

      for (final signedIn in [true, false]) {
        testWidgets(
            'help shows the address to copy, signed in $signedIn $variant',
            (tester) async {
          await show(tester, HelpScreen(api: _api(signedIn: signedIn)));
          await reveal(tester, find.byKey(const ValueKey('help-email')));
          expect(
              tester
                  .widget<SelectableText>(
                      find.byKey(const ValueKey('help-email')))
                  .data,
              _email);
          await close(tester);
        });
      }

      testWidgets('help without an address shows none $variant',
          (tester) async {
        await show(tester, HelpScreen(api: _api(email: null)));
        await tester.drag(find.byType(ListView), const Offset(0, -20000));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('help-email')), findsNothing);
        await close(tester);
      });
    }
  }
}
