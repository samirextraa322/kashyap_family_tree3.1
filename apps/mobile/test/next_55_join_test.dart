import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/models/person.dart';
import 'package:kashyap_mobile/screens/family_code_join/family_code_chat_screen.dart';
import 'package:kashyap_mobile/screens/family_group_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/screens/new_family/start_choice_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/screens/start/family_step.dart';
import 'package:kashyap_mobile/screens/tree_look_helpers.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/look/app_logo.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

final _token =
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'admin'})))}.s';

Map<String, dynamic> _request({String? applicant = 'Laxmi Test'}) => {
      'id': 'req-1',
      'familyId': 'fam-1',
      'codeId': 'code-1',
      'accountId': 'u-1',
      'kind': 'CLAIM_EXISTING',
      'status': 'WAITING',
      'targetPersonId': 'p-1',
      'targetPersonName': 'Yeti Madeup',
      'applicantName': applicant,
      'createdAt': '2026-12-28T10:00:00.000Z',
    };

GenealogyApiService _api(
    Future<http.Response?> Function(http.Request request) answer) {
  final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        final own = await answer(request);
        if (own != null) return own;
        final path = request.url.path;
        if (path == '/capabilities') {
          return jsonResponse({
            'familyCodes': true,
            'familyCodeJoin': true,
            'familyDistantJoin': true,
          });
        }
        if (path.endsWith('/admin/families/fam-1/requests')) {
          return jsonResponse({
            'items': [_request()]
          });
        }
        if (path.endsWith('/to-decide') || path.endsWith('/alone-decisions')) {
          return jsonResponse([]);
        }
        return jsonResponse({'message': 'Not found'}, 404);
      }))
    ..setAuthToken(_token);
  addTearDown(api.dispose);
  return api;
}

Widget _app(Widget home) => MaterialApp(theme: AppTheme.theme, home: home);

void main() {
  test('An admin reads who is asking, not whom they say they are', () {
    final request = FamilyCodeJoinRequest.fromJson(_request());
    expect(request.requesterFirstName(nepali: false), 'Laxmi');
    expect(
        FamilyCodeJoinRequest.fromJson(_request(applicant: null))
            .requesterFirstName(nepali: false),
        'Yeti');
  });

  testWidgets('A second-yes list that fails does not hide the join request',
      (tester) async {
    final api = _api((request) async => request.url.path.contains('second-yes')
        ? jsonResponse({'message': 'no'}, 500)
        : null);
    await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
            child: ReviewSection(api: api, familyId: 'fam-1')))));
    await tester.pumpAndSettle();
    expect(find.text('Laxmi wants to join'), findsOneWidget);
  });

  testWidgets('My family asks for its waiting lists at the same time',
      (tester) async {
    final asked = <String>[];
    final api = _api((request) async {
      asked.add(request.url.path);
      if (!request.url.path.endsWith('/claims/to-decide')) return null;
      await Future<void>.delayed(const Duration(seconds: 2));
      return jsonResponse([]);
    });
    await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
            child: ReviewSection(api: api, familyId: 'fam-1')))));
    await tester.pump(const Duration(seconds: 1));
    expect(asked, contains('/family-code-join/admin/families/fam-1/requests'));
    expect(asked, contains('/claims/alone-decisions'));
    // Shown already, though the slowest list has not answered.
    expect(find.text('Laxmi wants to join'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('Home counts people waiting with a family code', (tester) async {
    await tester.pumpWidget(_app(Scaffold(
        body: HomeToReviewCard(items: const [], codeJoins: 2, onTap: () {}))));
    expect(find.text('2 to review'), findsOneWidget);
    expect(find.text('2 join requests'), findsOneWidget);
  });

  for (final (action, page) in [
    ('FAMILY_CODE_JOIN_WAITING', FamilyGroupScreen),
    ('FAMILY_CODE_JOIN_CHAT_MESSAGE', FamilyGroupScreen),
  ]) {
    testWidgets('The bell opens a page for an admin: $action', (tester) async {
      final api = _api((request) async {
        final path = request.url.path;
        if (path == '/notifications') {
          return jsonResponse({
            'items': [
              {
                'id': 'n-1',
                'message': 'A join notice',
                'action': action,
                'destination': '/family-code-join',
                'createdAt': '2026-12-28T10:00:00.000Z',
                'readAt': null,
              }
            ],
            'nextCursor': null,
          });
        }
        if (path == '/notifications/n-1/read') return jsonResponse({});
        if (path == '/family-code-join/me') return jsonResponse({'items': []});
        return null;
      });
      await tester.pumpWidget(_app(NotificationInboxScreen(apiService: api)));
      await tester.pumpAndSettle();
      final notice = find.text('A join notice');
      await tester.scrollUntilVisible(notice, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(notice);
      await tester.pumpAndSettle();
      expect(find.byType(page), findsOneWidget);
      expect(find.byType(FamilyCodeChatScreen), findsNothing);
    });
  }

  testWidgets('A notice opens its page before it is marked as read',
      (tester) async {
    final api = _api((request) async {
      final path = request.url.path;
      if (path == '/notifications') {
        return jsonResponse({
          'items': [
            {
              'id': 'n-1',
              'message': 'A join notice',
              'action': 'FAMILY_CODE_JOIN_WAITING',
              'destination': '/family',
              'createdAt': '2026-12-28T10:00:00.000Z',
              'readAt': null,
            }
          ],
          'nextCursor': null,
        });
      }
      if (path == '/notifications/n-1/read') {
        await Future<void>.delayed(const Duration(seconds: 5));
        return jsonResponse({'message': 'slow and broken'}, 500);
      }
      return null;
    });
    await tester.pumpWidget(_app(NotificationInboxScreen(apiService: api)));
    await tester.pumpAndSettle();
    final notice = find.text('A join notice');
    await tester.scrollUntilVisible(notice, 200,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(notice);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(FamilyGroupScreen), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('After "My family invited me" it is not asked again',
      (tester) async {
    var back = 0;
    await tester.pumpWidget(_app(FamilyStep(
        api: _api((_) async => null),
        canAddChild: false,
        onBack: () => back++,
        onDone: () {})));
    await tester.pumpAndSettle();
    expect(find.text('Did someone in your family invite you?'), findsNothing);
    expect(find.text('How would you like to join?'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    expect(back, 1);
  });

  testWidgets('The first choice page carries the app logo', (tester) async {
    await tester.pumpWidget(_app(StartChoiceScreen(
        onInvited: () {}, onStartNew: () {}, onLater: () {})));
    expect(find.byType(AppLogo), findsOneWidget);
  });

  test('"Add mother" already answers the gender question', () {
    expect(missingParentGender([Gender.male]), 'FEMALE');
    expect(missingParentGender([Gender.female]), 'MALE');
    expect(missingParentGender([]), isNull);
  });
}
