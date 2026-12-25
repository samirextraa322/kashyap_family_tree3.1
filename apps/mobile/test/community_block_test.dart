import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/blocked_people_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show MemorySessionStore;

String _token(String sub) =>
    'h.${base64Url.encode(utf8.encode('{"sub":"$sub"}'))}.s';

void main() {
  testWidgets('post menu offers Block, confirms first, and calls /chat/blocks',
      (tester) async {
    final calls = <String>[];
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/capabilities') {
          return http.Response('{"communityReels":false}', 200);
        }
        if (req.url.path == '/chat/blocks' && req.method == 'POST') {
          expect(jsonDecode(req.body), {'userId': 'other-1'});
          return http.Response('{"success":true}', 201);
        }
        return http.Response(
          jsonEncode([
            {
              'id': 'p1',
              'authorUserId': 'other-1',
              'authorName': 'Fictional Neighbour',
              'title': 'Hello',
              'content': 'Community update',
              'moderationStatus': 'PUBLISHED',
              'createdAt': '2026-12-25T00:00:00Z',
              'likesCount': 0,
              'commentsCount': 0,
            }
          ]),
          200,
        );
      }),
    );
    api.setAuthToken(_token('me-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(home: CommunityScreen(apiService: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('post-menu-p1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    expect(find.text('Block Fictional Neighbour?'), findsOneWidget);
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /chat/blocks'));
  });

  testWidgets('comment menu offers Block, confirms first, and calls /chat/blocks',
      (tester) async {
    final calls = <String>[];
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((req) async {
        calls.add('${req.method} ${req.url.path}');
        if (req.url.path == '/chat/blocks' && req.method == 'POST') {
          expect(jsonDecode(req.body), {'userId': 'other-2'});
          return http.Response('{"success":true}', 201);
        }
        return http.Response(
          jsonEncode({
            'items': [
              {'id': 'c1', 'authorUserId': 'other-2', 'content': 'A comment'},
              {'id': 'c2', 'authorUserId': 'me-1', 'content': 'My own comment'},
            ],
            'nextBefore': null,
          }),
          200,
        );
      }),
    );
    api.setAuthToken(_token('me-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(
      home: CommunityCommentsScreen(api: api, post: const {'id': 'p1'}),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('comment-menu-c1')), findsOneWidget);
    expect(find.byKey(const ValueKey('comment-menu-c2')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('comment-menu-c1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Block'));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /chat/blocks'));
  });

  testWidgets('BlockedPeopleScreen lists and unblocks at 320px with 2x text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    var blocked = true;
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      client: MockClient((req) async {
        if (req.method == 'DELETE' && req.url.path == '/chat/blocks/b1') {
          blocked = false;
          return http.Response('{"success":true}', 200);
        }
        return http.Response(
          jsonEncode({
            'items': blocked
                ? [
                    {'userId': 'b1', 'name': 'Fictional Blocked'}
                  ]
                : [],
          }),
          200,
        );
      }),
    );
    api.setAuthToken(_token('me-1'));
    addTearDown(api.dispose);

    await tester.pumpWidget(MaterialApp(home: BlockedPeopleScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Fictional Blocked'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('unblock-b1')));
    await tester.pumpAndSettle();
    expect(find.text('Unblock this person?'), findsOneWidget);
    await tester.tap(find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text('Unblock'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('You have not blocked anyone.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
