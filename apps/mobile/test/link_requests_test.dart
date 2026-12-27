import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/link_requests_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/notification_inbox_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

Map<String, dynamic> linkRequest(String id,
        {String status = 'proposed',
        String side = 'child',
        String? childPersonId = 'child-1',
        String? childName,
        String? parentAcceptedAt,
        String? childAcceptedAt}) =>
    {
      'id': id,
      'kind': 'parent_child',
      'parentPersonId': 'parent-1',
      'childPersonId': childPersonId,
      'childName': childName,
      'viewerSide': side,
      'parentRole': 'BIOLOGICAL',
      'status': status,
      'parentAcceptedAt': parentAcceptedAt,
      'childAcceptedAt': childAcceptedAt,
    };

Map<String, dynamic> person(String id, String name) => {
      'id': id,
      'primaryNameNepali': name,
      'primaryNameEnglish': name,
      'gender': 'MALE',
      'livingStatus': 'LIVING',
    };

/// Answers the reads; every write goes to [onPost].
GenealogyApiService fakeApi(
    {String? personId = 'me',
    List<Map<String, dynamic>> incoming = const [],
    List<Map<String, dynamic>> outgoing = const [],
    Object? list,
    Map<String, dynamic>? me,
    Future<http.Response> Function(http.Request)? onPost}) {
  final api = GenealogyApiService(client: MockClient((request) async {
    if (request.method != 'GET') return onPost!(request);
    return switch (request.url.path) {
      '/profile/me' => jsonResponse(
          {'personId': personId, 'person': null, 'isPhoneVerified': false}),
      '/genealogy/link-requests' =>
        jsonResponse(list ?? {'incoming': incoming, 'outgoing': outgoing}),
      '/genealogy/people/me' when me != null => jsonResponse(me),
      '/genealogy/people/parent-1' =>
        jsonResponse(person('parent-1', 'Hari Test')),
      '/genealogy/people/child-1' =>
        jsonResponse(person('child-1', 'Sita Test')),
      '/genealogy/search' => jsonResponse({
          'items': [person('target-1', 'Ram Test'), person('target-2', 'Gopal Test')]
        }),
      _ => jsonResponse({'message': 'Raw server text'}, 403),
    };
  }))
    ..setAuthToken('fictional-session');
  addTearDown(api.dispose);
  return api;
}

void main() {
  const add = Key('link-add');
  const send = Key('link-send');
  const yes = Key('link-dialog-yes');

  Future<void> show(WidgetTester tester, GenealogyApiService api) async {
    await tester.pumpWidget(MaterialApp(home: LinkRequestsScreen(api: api)));
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, Key key) async {
    await tester.ensureVisible(find.byKey(key));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(key));
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String id) async {
    await tester.enterText(find.byKey(const Key('link-search')), 'Test');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    await press(tester, Key('link-person-$id'));
  }

  http.Response accepted(http.Request request) => jsonResponse(linkRequest('new',
      status: 'half_accepted', childAcceptedAt: '2026-12-24T00:00:00.000Z'));

  for (final relation in ['PARENT_OF_ME', 'CHILD_OF_ME']) {
    testWidgets('$relation sends the exact request then records own consent',
        (tester) async {
      final writes = <http.Request>[];
      final api = fakeApi(onPost: (request) async {
        writes.add(request);
        return request.url.path.endsWith('/accept')
            ? accepted(request)
            : jsonResponse(linkRequest('new'), 201);
      });
      await show(tester, api);
      await press(tester, add);
      if (relation == 'CHILD_OF_ME') {
        await press(tester, const Key('link-relation-child'));
        await press(tester, const Key('link-more'));
        await press(tester, const Key('link-role-adoptive'));
      }
      await pick(tester, 'target-1');
      expect(
          find.text(relation == 'PARENT_OF_ME'
              ? 'Ram Test is your father (biological)'
              : 'Ram Test is your child (adoptive)'),
          findsOneWidget);
      expect(writes, isEmpty);
      await tester.ensureVisible(find.byKey(send));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(send));
      await tester.tap(find.byKey(send), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(writes.map((r) => r.url.path), [
        '/genealogy/link-requests',
        '/genealogy/link-requests/new/accept'
      ]);
      expect(jsonDecode(writes.first.body), {
        'targetPersonId': 'target-1',
        'relation': relation,
        'parentRole': relation == 'PARENT_OF_ME' ? 'BIOLOGICAL' : 'ADOPTIVE',
      });
      expect(writes.first.headers['Idempotency-Key'], isNotEmpty);
      expect(find.textContaining('The other person must confirm it'),
          findsOneWidget);
    });
  }

  testWidgets('a retry reuses the key and a different request does not',
      (tester) async {
    final keys = <String?>[];
    final api = fakeApi(onPost: (request) async {
      keys.add(request.headers['Idempotency-Key']);
      return jsonResponse({'message': 'Raw server text'}, 500);
    });
    await show(tester, api);
    await press(tester, add);
    await pick(tester, 'target-1');
    await press(tester, send);
    await press(tester, send);
    await press(tester, const Key('link-person-target-2'));
    await press(tester, send);
    expect(keys, hasLength(3));
    expect(keys[1], keys[0]);
    expect(keys[2], isNot(keys[0]));
  });

  testWidgets('an account outside the tree can only add a parent',
      (tester) async {
    await show(tester, fakeApi(personId: null));
    await press(tester, add);
    expect(find.byKey(const Key('link-relation-parent')), findsOneWidget);
    expect(find.byKey(const Key('link-relation-child')), findsNothing);
  });

  for (final entry in {
    'ACCOUNT_INACTIVE': 'not active',
    'ACCOUNT_NOT_VERIFIED': 'Verify your email or phone',
    'MINOR_NOT_ALLOWED': 'from age 18',
    'DOB_REQUIRED': 'date of birth is needed',
    'COUNTERPART_INELIGIBLE': 'cannot be connected this way',
    'PARENT_NOT_LINKED': 'The parent needs an account',
    'UNCLAIMED_PERSON_OUT_OF_SCOPE': 'has no account',
    'GEN_3001': 'not found or is not visible',
    'GEN_3002': 'connect to yourself',
    'GEN_3004': 'already in the family tree',
    'LINK_REQUEST_ALREADY_OPEN': 'already open',
    'LINK_REQUEST_NOT_FOUND': 'no longer available',
    'INVALID_LINK_REQUEST_STATE': 'already changed',
    'LINK_REQUEST_EXPIRED': 'has expired',
    'ALREADY_ACCEPTED': 'already confirmed',
    'ONLY_PROPOSER_CAN_WITHDRAW': 'Only the person who sent it',
    'IDEMPOTENCY_KEY_REUSED': 'was repeated',
    'SYS_9003': 'Too many requests',
    'SOMETHING_NEW': 'did not go through',
  }.entries) {
    testWidgets('${entry.key} shows its own message', (tester) async {
      final api = fakeApi(
          onPost: (_) async => jsonResponse(
              {'code': entry.key, 'message': 'Raw server text'}, 422));
      await show(tester, api);
      await press(tester, add);
      await pick(tester, 'target-1');
      await press(tester, send);
      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.textContaining('Raw server text'), findsNothing);
    });
  }

  for (final action in ['accept', 'decline', 'withdraw']) {
    testWidgets('$action needs confirmation and is sent once', (tester) async {
      final paths = <String>[];
      final request = linkRequest('r1');
      final api = fakeApi(
          incoming: action == 'withdraw' ? const [] : [request],
          outgoing: action == 'withdraw' ? [request] : const [],
          onPost: (write) async {
            paths.add(write.url.path);
            return jsonResponse(request);
          });
      await show(tester, api);
      final button =
          Key('link-${action == 'accept' ? 'confirm' : action}-r1');
      await press(tester, button);
      expect(find.text('Hari Test is your father (biological)'),
          findsNWidgets(2));
      expect(paths, isEmpty);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(paths, isEmpty);
      await press(tester, button);
      await tester.tap(find.byKey(yes));
      await tester.tap(find.byKey(yes), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(paths, ['/genealogy/link-requests/r1/$action']);
    });
  }

  testWidgets('a parent is told the child\'s name before confirming',
      (tester) async {
    await show(tester, fakeApi(incoming: [linkRequest('r1', side: 'parent')]));
    expect(find.text('Sita Test is your child (biological)'), findsOneWidget);
  });

  testWidgets('F6: a relative already confirmed does not stand as waiting too',
      (tester) async {
    final api = fakeApi(outgoing: [
      linkRequest('r1', side: 'parent', status: 'needs_review'),
      linkRequest('r2', side: 'parent', childPersonId: 'child-2', status: 'needs_review'),
    ], me: {
      ...person('me', 'Maya Test'),
      'parents': [
        {'id': 'rel-1', 'personId': 'child-1', 'parentType': 'BIOLOGICAL'}
      ],
    });
    await show(tester, api);
    expect(find.text('Sent by you'), findsOneWidget);
    expect(find.text('Waiting for a family admin'), findsOneWidget);
    expect(find.textContaining('is already connected with you'), findsOneWidget);
    // The leftover can still be taken back.
    expect(find.byKey(const Key('link-withdraw-r1')), findsOneWidget);
    expect(find.textContaining('verifier'), findsNothing);
  });

  testWidgets('F6: the same for a present husband or wife', (tester) async {
    await show(
        tester,
        fakeApi(outgoing: [
          linkRequest('r1', side: 'parent', status: 'needs_review')
        ], me: {
          ...person('me', 'Maya Test'),
          'spouses': [
            {'id': 'm-1', 'spousePersonId': 'child-1', 'status': 'CURRENT'}
          ],
        }));
    expect(find.textContaining('is already connected with you'), findsOneWidget);
    expect(find.text('Sent by you'), findsNothing);
  });

  testWidgets('a request from an unnamed person cannot be confirmed',
      (tester) async {
    await show(
        tester,
        fakeApi(incoming: [
          linkRequest('r1', side: 'parent', childPersonId: null)
        ]));
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('link-confirm-r1')))
            .onPressed,
        isNull);
    expect(find.byKey(const Key('link-decline-r1')), findsOneWidget);
    expect(find.textContaining('name is not available'), findsOneWidget);
  });

  testWidgets('a newcomer with childName enables Confirm and shows self-reported note',
      (tester) async {
    final paths = <String>[];
    final api = fakeApi(
        incoming: [
          linkRequest('r1',
              side: 'parent',
              childPersonId: null,
              childName: '  Ravi Test  ')
        ],
        onPost: (write) async {
          paths.add(write.url.path);
          return jsonResponse(linkRequest('r1',
              side: 'parent', childPersonId: null, status: 'committed'));
        });
    await show(tester, api);
    expect(find.text('Ravi Test is your child (biological)'), findsOneWidget);
    expect(
        find.text(
            'This person is not in the family tree yet and gave this name themselves. Confirm only if you know them.'),
        findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('link-confirm-r1')))
            .onPressed,
        isNotNull);
    expect(find.textContaining('name is not available'), findsNothing);
    await press(tester, const Key('link-confirm-r1'));
    expect(find.text('Ravi Test is your child (biological)'), findsNWidgets(2));
    expect(
        find.text(
            'This person is not in the family tree yet and gave this name themselves. Confirm only if you know them.'),
        findsNWidgets(2));
    await tester.tap(find.byKey(yes));
    await tester.pumpAndSettle();
    expect(paths, ['/genealogy/link-requests/r1/accept']);
  });

  testWidgets('a refused newcomer is shown without the advice to confirm',
      (tester) async {
    await show(
        tester,
        fakeApi(incoming: [
          linkRequest('r1',
              side: 'parent',
              childPersonId: null,
              childName: 'Ravi Test',
              status: 'declined')
        ]));
    expect(find.text('Ravi Test is your child (biological)'), findsOneWidget);
    expect(find.textContaining('Confirm only if you know them'), findsNothing);
  });

  testWidgets('a newcomer sees whom they asked before the record opens to them',
      (tester) async {
    await show(
        tester,
        fakeApi(personId: null, outgoing: [
          {
            ...linkRequest('one', childPersonId: null),
            'parentPersonId': 'hidden-1',
            'parentNames': {'ne': 'हरि टेस्ट', 'en': 'Hari Test'},
          },
        ]));
    expect(find.textContaining('Hari Test is your parent'), findsOneWidget);
    expect(find.textContaining('no name shown'), findsNothing);
  });

  testWidgets('a newcomer with blank childName still disables Confirm',
      (tester) async {
    await show(
        tester,
        fakeApi(incoming: [
          linkRequest('r1',
              side: 'parent', childPersonId: null, childName: '   ')
        ]));
    expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('link-confirm-r1')))
            .onPressed,
        isNull);
    expect(find.byKey(const Key('link-decline-r1')), findsOneWidget);
    expect(find.textContaining('name is not available'), findsOneWidget);
    expect(find.textContaining('gave this name themselves'), findsNothing);
  });

  testWidgets('a linked child ignores childName and uses the person record',
      (tester) async {
    await show(
        tester,
        fakeApi(incoming: [
          linkRequest('r1',
              side: 'parent',
              childPersonId: 'child-1',
              childName: 'Wrong Self Report')
        ]));
    expect(find.text('Sita Test is your child (biological)'), findsOneWidget);
    expect(find.textContaining('Wrong Self Report'), findsNothing);
    expect(find.textContaining('gave this name themselves'), findsNothing);
  });

  testWidgets('finished and unknown statuses offer no action', (tester) async {
    await show(
        tester,
        fakeApi(incoming: [
          linkRequest('done', status: 'committed'),
          linkRequest('odd', status: 'something-new'),
        ]));
    expect(find.text('Status unavailable'), findsOneWidget);
    for (final id in ['done', 'odd']) {
      expect(find.byKey(Key('link-confirm-$id')), findsNothing);
      expect(find.byKey(Key('link-decline-$id')), findsNothing);
    }
  });

  testWidgets('a side that already confirmed is not asked again',
      (tester) async {
    await show(
        tester,
        fakeApi(outgoing: [
          linkRequest('r1',
              status: 'half_accepted',
              childAcceptedAt: '2026-12-24T00:00:00.000Z')
        ]));
    expect(find.byKey(const Key('link-confirm-r1')), findsNothing);
    expect(find.byKey(const Key('link-withdraw-r1')), findsOneWidget);
    expect(find.text('Waiting for the other person'), findsOneWidget);
  });

  testWidgets('a malformed list shows an error with retry', (tester) async {
    await show(
        tester,
        fakeApi(list: {
          'incoming': [
            {'id': 1}
          ],
          'outgoing': <Object>[]
        }));
    expect(find.byKey(const Key('link-retry')), findsOneWidget);
  });

  testWidgets('a replaced session never shows a late result', (tester) async {
    final pending = Completer<void>();
    final api = fakeApi(onPost: (request) async {
      await pending.future;
      return jsonResponse(linkRequest('new'), 201);
    });
    await show(tester, api);
    await press(tester, add);
    await pick(tester, 'target-1');
    await tester.ensureVisible(find.byKey(send));
    await tester.tap(find.byKey(send));
    await tester.pump();
    api.setAuthToken('other-session');
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Your sign-in changed.'), findsOneWidget);
    expect(find.textContaining('Request sent'), findsNothing);
  });

  for (final personId in <String?>[null, 'me']) {
    testWidgets('profile offers family connections (person: $personId)',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: MemberAccountScreen(api: fakeApi(personId: personId))));
      await tester.pumpAndSettle();
      final family = find.text('My relatives');
      await tester.scrollUntilVisible(family, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(family);
      await tester.pumpAndSettle();
      await tester.tap(family);
      await tester.pumpAndSettle();
      final row = find.text('Family connections');
      await tester.scrollUntilVisible(row, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byKey(add), findsOneWidget);
    });
  }

  testWidgets('a link request notification opens the list', (tester) async {
    final api = GenealogyApiService(client: MockClient((request) async {
      return switch (request.url.path) {
        '/notifications' => jsonResponse({
            'items': [
              {
                'id': 'n1',
                'message': 'Fictional link notice',
                'destination': '/link-requests',
                'readAt': null
              }
            ],
            'nextCursor': null
          }),
        '/profile/me' => jsonResponse({'personId': null}),
        '/genealogy/link-requests' => jsonResponse(
            {'incoming': <Object>[], 'outgoing': <Object>[]}),
        _ => jsonResponse(<String, Object>{}),
      };
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(
        MaterialApp(home: NotificationInboxScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Fictional link notice'));
    await tester.tap(find.text('Fictional link notice'));
    await tester.pumpAndSettle();
    expect(find.byType(LinkRequestsScreen), findsOneWidget);
  });

  for (final done in [true, false]) {
    testWidgets('only a finished link shows both faces (finished: $done)',
        (tester) async {
      final api = fakeApi(
          incoming: [linkRequest('r1')],
          onPost: (_) async => jsonResponse(
              linkRequest('r1', status: done ? 'committed' : 'needs_review')));
      await show(tester, api);
      await press(tester, const Key('link-confirm-r1'));
      await press(tester, yes);
      expect(find.text('You and Hari Test are now connected.'),
          done ? findsOneWidget : findsNothing);
      if (done) {
        await press(tester, const Key('connected-done'));
        expect(find.byKey(const Key('connected-words')), findsNothing);
      }
    });
  }
}
