// Fictional requests, local HTTP. No real family or calendar facts.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/half_approved_shell.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart' show loadFonts, looks, picture, pumpSmall;

Map<String, dynamic> row(String status, {bool expired = false}) => {
      'id': 'refuse-test',
      'familyId': 'family-test',
      'accountId': 'applicant-test',
      'kind': 'CLAIM_EXISTING',
      'status': status,
      'targetPersonId': 'person-test',
      'targetPersonName': 'Bina Madeup',
      'applicantName': 'Bina Madeup',
      'familyNameEnglish': 'Madeup family',
      'familyNameNepali': 'काल्पनिक परिवार',
      'createdAt': '2026-12-28T10:00:00Z',
      'undoUntil': DateTime.now()
          .add(Duration(days: expired ? -1 : 6))
          .toUtc()
          .toIso8601String(),
      if (status == 'DECLINED') 'decisionReason': 'Fictional reason',
    };

class Server {
  String status = 'DECLINED';
  int undos = 0;
  bool oldServer = false;
  int? adminsTold;
  late final api = GenealogyApiService(
    sessionStore: MemorySessionStore(),
    chatOutboxStore: MemoryChatOutboxStore(),
    client: MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/to-decide') || path.endsWith('/alone-decisions')) {
        return jsonResponse([]);
      }
      if (path == '/capabilities') return jsonResponse({'familyCodeJoin': true});
      if (path.endsWith('/admin/families/family-test/requests')) {
        final asked = request.url.queryParameters['refused'] == 'true' && !oldServer
            ? 'DECLINED'
            : 'WAITING';
        return jsonResponse({
          'items': [if (status == asked) row(status)]
        });
      }
      if (path.endsWith('/undo-decline')) {
        undos++;
        status = 'WAITING';
        return jsonResponse(row(status));
      }
      if (path.endsWith('/remind')) {
        return jsonResponse({
          'reminded': true,
          if (adminsTold != null) 'adminsTold': adminsTold
        });
      }
      if (path.endsWith('/me')) {
        return jsonResponse({
          'items': [row(status)]
        });
      }
      if (path.endsWith('/refuse-test')) return jsonResponse(row(status));
      if (path.endsWith('/decide')) {
        status = 'DECLINED';
        return jsonResponse(row(status));
      }
      if (path.endsWith('/tree')) {
        return jsonResponse({'familyId': 'family-test', 'nodes': []});
      }
      return jsonResponse({'items': [], 'total': 0});
    }),
  );
  Server() {
    api.setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': 'admin-test'
        })))}.s');
  }
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());
  for (final look in looks) {
    final ne = look.language == 'ne';
    testWidgets(
        'REFUSE-73 reopened refusal, undo and narrow large text ${look.name}',
        (tester) async {
      final server = Server();
      addTearDown(server.api.dispose);
      await pumpSmall(tester,
          AdminJoinReviewScreen(api: server.api, requestId: 'refuse-test'),
          language: look.language, dark: look.dark);
      await tester.pumpAndSettle();
      final undo = find.byKey(const Key('fcjoin-admin-undo-decline'));
      expect(find.text(ne ? 'अस्वीकार फिर्ता लिनुहोस्' : 'Undo this refusal'),
          findsOneWidget);
      expect(
          find.text(ne
              ? 'गल्तीले हो भने फिर्ता लिनुहोस्। उहाँ फेरि जवाफको पर्खाइमा रहनुहुन्छ।'
              : 'If it was a mistake, undo it: they will wait for an answer again.'),
          findsOneWidget);
      await tap(tester, undo);
      expect(server.undos, 1);
      expect(find.byKey(const Key('fcjoin-admin-approve')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets('REFUSE-73 My family keeps the refused person until undone ${look.name}',
        (tester) async {
      final server = Server();
      addTearDown(server.api.dispose);
      await pumpSmall(
          tester,
          Scaffold(
              body: SingleChildScrollView(
                  child: ReviewSection(
                      api: server.api, familyId: 'family-test'))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      await picture(tester, 'refused-list-${look.name}');
      await tap(tester, find.byKey(const Key('review-fcjoin-refused-refuse-test')));
      await picture(tester, 'refused-page-${look.name}');
      await tap(tester, find.byKey(const Key('fcjoin-admin-undo-decline')));
      expect(server.undos, 1);
      // Left by the phone's Back, not by a button that says what happened.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('review-fcjoin-refused-refuse-test')), findsNothing);
      expect(find.byKey(const Key('review-fcjoin-refuse-test')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
    testWidgets('REFUSE-73 newly refused stays for undo ${look.name}',
        (tester) async {
      final server = Server()..status = 'WAITING';
      addTearDown(server.api.dispose);
      await pumpSmall(
          tester,
          AdminJoinReviewScreen(
              api: server.api,
              requestId: 'refuse-test',
              initialRequest: FamilyCodeJoinRequest.fromJson(row('WAITING'))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      await tap(tester, find.byKey(const Key('fcjoin-admin-decline')));
      await tap(tester, find.byKey(const Key('fcjoin-admin-decline-confirm')));
      expect(
          find.byKey(const Key('fcjoin-admin-undo-decline')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets('REFUSE-73 expired refusal has no undo ${look.name}',
        (tester) async {
      final server = Server();
      addTearDown(server.api.dispose);
      await pumpSmall(
          tester,
          AdminJoinReviewScreen(
              api: server.api,
              requestId: 'refuse-test',
              initialRequest: FamilyCodeJoinRequest.fromJson(
                  row('DECLINED', expired: true))),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fcjoin-admin-undo-decline')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    for (final receipt in <int?>[0, 1, null]) {
      testWidgets('REFUSE-73 reminder receipt $receipt ${look.name}',
          (tester) async {
        final server = Server()
          ..status = 'WAITING'
          ..adminsTold = receipt;
        addTearDown(server.api.dispose);
        await pumpSmall(
            tester,
            HalfApprovedShell(
              api: server.api,
              initialRequest: FamilyCodeJoinRequest.fromJson(row('WAITING')),
              onApproved: () {},
              onEnded: (_) {},
              onSignOut: () async {},
              enablePolling: false,
              initialTree: FamilyCodeNamesTree.fromJson(
                  {'familyId': 'family-test', 'nodes': []}),
              initialPosts: const [],
              initialEvents: const [],
            ),
            language: look.language,
            dark: look.dark);
        await tester.pumpAndSettle();
        await tap(tester, find.byKey(const Key('fcjoin-remind')));
        expect(
            find.text(receipt == 0
                ? (ne
                    ? 'अहिले कुनै व्यवस्थापकलाई खबर गर्न सकिएन। च्याटमा कुरा गर्नुहोस्।'
                    : 'No admin could be told now. Please use the chat to go on.')
                : (ne
                    ? 'व्यवस्थापकलाई सम्झना पठाइयो।'
                    : 'We reminded an admin for you.')),
            findsOneWidget);
        if (receipt == 0) {
          expect(find.text(ne ? 'आज प्रयास गरियो' : 'Tried today'),
              findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
    testWidgets('REFUSE-73 refused applicant reloads on open ${look.name}',
        (tester) async {
      final server = Server()..status = 'WAITING';
      addTearDown(server.api.dispose);
      await pumpSmall(
          tester,
          HalfApprovedShell(
            api: server.api,
            initialRequest: FamilyCodeJoinRequest.fromJson(row('DECLINED')),
            onApproved: () {},
            onEnded: (_) {},
            onSignOut: () async {},
            enablePolling: false,
            initialPosts: const [],
            initialEvents: const [],
          ),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fcjoin-ended-page')), findsNothing);
      expect(find.byKey(const Key('fcjoin-remind')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
    testWidgets(
        'REFUSE-73 refused applicant reloads on open and refresh ${look.name}',
        (tester) async {
      final server = Server();
      addTearDown(server.api.dispose);
      await pumpSmall(
          tester,
          HalfApprovedShell(
            api: server.api,
            initialRequest: FamilyCodeJoinRequest.fromJson(row('DECLINED')),
            onApproved: () {},
            onEnded: (_) {},
            onSignOut: () async {},
            enablePolling: false,
            initialPosts: const [],
            initialEvents: const [],
          ),
          language: look.language,
          dark: look.dark);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fcjoin-ended-page')), findsOneWidget);
      server.status = 'WAITING';
      await tester.dragFrom(const Offset(160, 200), const Offset(0, 500));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('fcjoin-ended-page')), findsNothing);
      expect(find.byKey(const Key('fcjoin-remind')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  test('REFUSE-73 a server that does not know the word shows nobody as refused', () async {
    final server = Server()
      ..status = 'WAITING'
      ..oldServer = true;
    addTearDown(server.api.dispose);
    expect(await loadRefusedCodeJoins(server.api, 'family-test'), isEmpty);
    expect(await loadWaitingCodeJoins(server.api, 'family-test'), hasLength(1));
  });
  test('REFUSE-73 each undo error has both languages', () {
    for (final code in [
      'UNDO_EXPIRED',
      'REQUEST_NOT_DECLINED',
      'CODE_CLOSED',
      'PLACE_TAKEN',
      'HAS_OTHER_REQUEST'
    ]) {
      final error = ApiRequestException(409, 'Conflict', errorCode: code);
      final en = familyCodeJoinErrorText(error, nepali: false);
      final ne = familyCodeJoinErrorText(error, nepali: true);
      expect(en, isNot(ne));
      expect(en, isNot(contains(code)));
      expect(ne, matches(RegExp('[\\u0900-\\u097f]')));
    }
  });
}
