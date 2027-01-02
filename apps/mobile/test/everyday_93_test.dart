// EVERYDAY-93: what a family admin is told before and after answering.
// Each test fails on the code before this job. Everyone is made up.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/comment_cases_screen.dart';
import 'package:kashyap_mobile/screens/family_code_join/admin_join_review_screen.dart';
import 'package:kashyap_mobile/screens/home/home_feed_cards.dart';
import 'package:kashyap_mobile/services/family_code_join.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_queue.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/review_queue.dart';

import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

Map<String, dynamic> _join(String id,
        {String account = 'acc-1',
        String status = 'WAITING',
        String name = 'Nabin Test'}) =>
    {
      'id': id,
      'familyId': 'fam-1',
      'codeId': 'code-1',
      'accountId': account,
      'applicantName': name,
      'kind': 'ADD_SELF',
      'status': status,
      'relativePersonName': 'Ram Test',
      'relationToRelative': 'SIBLING',
      'proposedName': name,
      'createdAt': '2027-01-01T10:00:00.000Z',
      if (status == 'DECLINED') 'undoUntil': '2099-01-01T00:00:00.000Z',
    };

GenealogyApiService _api(
    {List<Map<String, dynamic>> joins = const [],
    List<Map<String, dynamic>> refused = const [],
    List<Map<String, dynamic>> changes = const []}) {
  final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((http.Request request) async {
        final path = request.url.path;
        if (path == '/capabilities') {
          return jsonResponse({'familyCodeJoin': true});
        }
        if (path == '/family-code-join/admin/families/fam-1/requests') {
          return jsonResponse({
            'items': request.url.queryParameters['refused'] == 'true'
                ? refused
                : joins
          });
        }
        if (path == '/change-requests/to-decide') return jsonResponse(changes);
        if (path.endsWith('/review')) return jsonResponse({}, 201);
        if (path.endsWith('/to-decide') || path.endsWith('/alone-decisions')) {
          return jsonResponse([]);
        }
        if (path.endsWith('/comment-reports')) {
          return jsonResponse({
            'items': [
              {
                'sequence': '1',
                'commentId': 'c1',
                'content': 'Made-up words',
                'category': 'OTHER',
                'reason': 'Made-up reason',
                'status': 'OPEN',
                'removed': false,
              }
            ]
          });
        }
        return jsonResponse({'message': 'Not found'}, 404);
      }))
    ..setAuthToken(
        'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': 'me'})))}.s');
  addTearDown(api.dispose);
  return api;
}

Future<void> _show(WidgetTester tester, Widget home, String language) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 640);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.theme,
    locale: Locale(language),
    supportedLocales: const [Locale('ne'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2), disableAnimations: true),
        child: child!),
    home: home,
  ));
  await tester.pumpAndSettle();
}

Widget _section(GenealogyApiService api) => Scaffold(
    body: SingleChildScrollView(
        child: ReviewSection(api: api, familyId: 'fam-1')));

void main() {
  for (final language in ['en', 'ne']) {
    String t(String ne, String en) => language == 'ne' ? ne : en;

    testWidgets('The list counts the same people Home does ($language)',
        (tester) async {
      await _show(
          tester,
          _section(_api(joins: [
            _join('j1'),
            _join('j2', account: 'acc-2')
          ], changes: [
            {
              'id': 'r1',
              'type': 'EDIT_PERSON',
              'status': 'PENDING',
              'changes': const [],
              'block': null,
              'otherReviewer': true,
              'warnings': const [],
            }
          ])),
          language);
      expect(find.text(t('हेर्न बाँकी (३)', 'To review (3)')), findsOneWidget);
    });

    testWidgets('Somebody refused who asks again is one card that says so '
        '($language)', (tester) async {
      await _show(
          tester,
          _section(_api(
              joins: [_join('j1')],
              refused: [_join('j0', status: 'DECLINED')])),
          language);
      expect(
          find.textContaining(t('पहिले ‘होइन’ भनिएको थियो',
              'An admin said no before')),
          findsOneWidget);
      // The server would refuse that undo while a new request waits.
      expect(find.byKey(const Key('review-fcjoin-refused-j0')), findsNothing);
    });

    testWidgets('A refusal of somebody else stays undoable ($language)',
        (tester) async {
      await _show(
          tester,
          _section(_api(
              joins: [_join('j1')],
              refused: [_join('j0', account: 'acc-9', status: 'DECLINED')])),
          language);
      expect(find.byKey(const Key('review-fcjoin-refused-j0')), findsOneWidget);
      expect(
          find.textContaining(t('पहिले ‘होइन’ भनिएको थियो',
              'An admin said no before')),
          findsNothing);
    });

    testWidgets('The join page says what approving lets them see ($language)',
        (tester) async {
      await _show(
          tester,
          AdminJoinReviewScreen(
              api: _api(),
              requestId: 'j1',
              initialRequest: FamilyCodeJoinRequest.fromJson(_join('j1'))),
          language);
      expect(
          find.textContaining(t('परिवारका कुरा देख्नुहुन्छ',
              'can see what it shares')),
          findsOneWidget);
    });

    testWidgets('A comment decision says what it does ($language)',
        (tester) async {
      await _show(
          tester, CommentCasesScreen(api: _api(), postId: 'p1'), language);
      await tester.scrollUntilVisible(
          find.text(t('हटाउनुहोस्', 'Remove comment')), 200);
      await tester.ensureVisible(find.text(t('हटाउनुहोस्', 'Remove comment')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('हटाउनुहोस्', 'Remove comment')));
      await tester.pumpAndSettle();
      expect(
          find.textContaining(t('सबैका लागि हट्छ', 'for everybody')),
          findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(t('टिप्पणी राख्नुहोस्', 'Keep comment')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t('टिप्पणी राख्नुहोस्', 'Keep comment')));
      await tester.pumpAndSettle();
      expect(
          find.textContaining(t('रिपोर्ट बन्द हुन्छ', 'report is closed')),
          findsOneWidget);
    });

    testWidgets('Only the latest refusal of one person is listed ($language)',
        (tester) async {
      await _show(
          tester,
          _section(_api(refused: [
            _join('j0', status: 'DECLINED'),
            _join('j9', status: 'DECLINED')
          ])),
          language);
      expect(find.byKey(const Key('review-fcjoin-refused-j0')), findsOneWidget);
      expect(find.byKey(const Key('review-fcjoin-refused-j9')), findsNothing);
    });

    testWidgets('A refused request says it was declined ($language)',
        (tester) async {
      await _show(
          tester,
          AdminJoinReviewScreen(
              api: _api(),
              requestId: 'j1',
              initialRequest: FamilyCodeJoinRequest.fromJson(
                  _join('j1', status: 'DECLINED'))),
          language);
      expect(
          find.text(t('यो अनुरोध अस्वीकार गरिएको छ।',
              'This request was declined.')),
          findsOneWidget);
    });

    testWidgets('Long names fit beside each other ($language)', (tester) async {
      await _show(
          tester,
          AdminJoinReviewScreen(
              api: _api(),
              requestId: 'j1',
              initialRequest: FamilyCodeJoinRequest.fromJson({
                ..._join('j1', name: 'Purushottam Test'),
                'relativePersonName': 'Chandrakanta Test',
              })),
          language);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Home says all of what waits ($language)', (tester) async {
      await _show(
          tester,
          Scaffold(
              body: HomeToReviewCard(
                  items: [ReviewItem.change(const {})],
                  codeJoins: 3,
                  onTap: () {})),
          language);
      final line = tester.renderObject<RenderParagraph>(find.textContaining(
          t('जोडिने अनुरोध', 'join requests')));
      expect(line.didExceedMaxLines, isFalse);
    });

    testWidgets('The result of an answer comes into view ($language)', (tester) async {
      final changes = [
        for (final id in ['a', 'b'])
          {
            'id': id,
            'type': id == 'a' ? 'ADD_CHILD' : 'RECORD_DEATH',
            'status': 'PENDING',
            'personName': {'en': 'Ram Test', 'ne': 'राम परीक्षण'},
            'addedName': {'en': 'Anu Test', 'ne': 'अनु परीक्षण'},
            'changes': const [],
            'block': null,
            'otherReviewer': true,
            'warnings': const [],
          }
      ];
      await _show(tester, _section(_api(changes: changes)), language);
      Future<void> press(String key) async {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      await press('review-yes-change-a');
      changes.removeAt(0);
      await press('review-confirm-yes');
      final said = tester.getRect(find.byKey(const Key('review-said')));
      expect(said.top, greaterThanOrEqualTo(0));
      expect(said.top, lessThan(640));
    });

    testWidgets('The yes dialog names who is added or has passed away '
        '($language)', (tester) async {
      final changes = [
        for (final id in ['a', 'b'])
          {
            'id': id,
            'type': id == 'a' ? 'ADD_CHILD' : 'RECORD_DEATH',
            'status': 'PENDING',
            'personName': {'en': 'Ram Test', 'ne': 'राम परीक्षण'},
            'addedName': {'en': 'Anu Test', 'ne': 'अनु परीक्षण'},
            'changes': const [],
            'block': null,
            'otherReviewer': true,
            'warnings': const [],
          }
      ];
      await _show(tester, _section(_api(changes: changes)), language);
      Future<void> press(String key) async {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }

      await press('review-yes-change-a');
      expect(
          find.textContaining(t('अनु परीक्षण वंशवृक्षमा थपिनुहुन्छ',
              'Anu Test is added to the family tree')),
          findsOneWidget);
      expect(
          find.text(t('यसलाई फिर्ता लिने बटन छैन।',
              'There is no undo button for this.')),
          findsOneWidget);
      changes.removeAt(0);
      await press('review-confirm-yes');

      await press('review-yes-change-b');
      expect(
          find.textContaining(t('राम परीक्षण दिवंगत लेखिनुहुन्छ',
              'Ram Test is marked as passed away')),
          findsOneWidget);
    });

    testWidgets('No and Ask say the sender reads the words ($language)',
        (tester) async {
      await _show(
          tester,
          _section(_api(changes: [
            {
              'id': 'a',
              'type': 'EDIT_PERSON',
              'status': 'PENDING',
              'changes': const [],
              'block': null,
              'otherReviewer': true,
              'warnings': const [],
            }
          ])),
          language);
      for (final key in ['review-no-change-a', 'review-ask-change-a']) {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
        expect(
            find.text(t('पठाउने व्यक्तिले यो पढ्नुहुनेछ।',
                'The person who sent it will read this.')),
            findsOneWidget);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
    });

    test('A change that went stale says the sender is told ($language)', () {
      final said = reviewRefusal(
          const ApiRequestException(409, 'made up',
              errorCode: 'STALE_UPDATE_DETECTED'),
          nepali: language == 'ne');
      expect(said,
          contains(t('पठाउने व्यक्तिलाई खबर जान्छ', 'The sender is told')));
    });
  }
}
