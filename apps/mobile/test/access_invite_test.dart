import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'native_session_test.dart' show jsonResponse;

Map<String, dynamic> invite(String id, String status) => {
      'id': id,
      'channel': 'email',
      'destinationHint': '$id***@example.org',
      'status': status,
      'expiresAt': '2027-01-20T06:00:00.000Z',
      'createdAt': '2026-12-21T06:00:00.000Z',
    };

void main() {
  const send = Key('access-invite-send');
  const email = Key('access-invite-email');

  Future<GenealogyApiService> open(WidgetTester tester,
      {List<Map<String, dynamic>> items = const [],
      Object? list,
      required Future<http.Response> Function(http.Request) onPost}) async {
    final api = GenealogyApiService(
        client: MockClient((request) async => request.url.path ==
                '/capabilities'
            ? jsonResponse({'accessInvitesEnforced': true})
            : request.method == 'GET'
                ? jsonResponse(list ?? {'items': items, 'nextCursor': null})
                : await onPost(request)))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    // Tall enough that the whole page is built.
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(MaterialApp(home: AccessInviteScreen(api: api)));
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('open sign-in offers no email invite and asks for none',
      (tester) async {
    final paths = <String>[];
    final api = GenealogyApiService(client: MockClient((request) async {
      paths.add(request.url.path);
      return jsonResponse(<String, dynamic>{});
    }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await tester.pumpWidget(MaterialApp(home: AccessInviteScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Allow by email'), findsNothing);
    expect(find.text('My invites'), findsNothing);
    expect(find.byKey(email), findsNothing);
    expect(paths.where((p) => p.startsWith('/auth/access-invites')), isEmpty);
    expect(find.byKey(const Key('access-invite-share')), findsOneWidget);
  });

  testWidgets('invites one email and says that no email is sent', (tester) async {
    var writes = 0;
    await open(tester, onPost: (request) async {
      writes++;
      expect(request.url.path, '/auth/access-invites');
      expect(jsonDecode(request.body),
          {'channel': 'email', 'destination': 'friend@example.org'});
      return jsonResponse(invite('f', 'issued'), 201);
    });
    await tester.enterText(find.byKey(email), ' friend@example.org ');
    await tester.tap(find.byKey(send));
    await tester.tap(find.byKey(send), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(writes, 1);
    expect(find.textContaining('We do not email them'), findsOneWidget);
    expect(find.byKey(const Key('access-invite-copy')), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(email)).controller!.text, isEmpty);
  });

  testWidgets('an incomplete email sends no request', (tester) async {
    var writes = 0;
    await open(tester, onPost: (_) async {
      writes++;
      return jsonResponse(invite('f', 'issued'), 201);
    });
    await tester.enterText(find.byKey(email), 'friend@');
    await tester.tap(find.byKey(send));
    await tester.pumpAndSettle();
    expect(writes, 0);
    expect(find.textContaining('Enter a complete email address'), findsOneWidget);
  });

  for (final entry in {
    403: 'cannot send invites',
    409: 'already has an active invite',
    429: 'reached the invite limit',
    500: 'did not go through',
  }.entries) {
    testWidgets('status ${entry.key} shows its own message', (tester) async {
      await open(tester,
          onPost: (_) async =>
              jsonResponse({'message': 'Raw server text'}, entry.key));
      await tester.enterText(find.byKey(email), 'friend@example.org');
      await tester.tap(find.byKey(send));
      await tester.pumpAndSettle();
      expect(find.textContaining(entry.value), findsOneWidget);
      expect(find.textContaining('Raw server text'), findsNothing);
      expect(find.textContaining('can now sign in'), findsNothing);
    });
  }

  testWidgets('only open invites can be cancelled, after confirmation', (tester) async {
    final paths = <String>[];
    await open(tester, items: [
      invite('open', 'issued'),
      invite('used', 'used'),
      invite('odd', 'something-new'),
    ], onPost: (request) async {
      paths.add(request.url.path);
      return jsonResponse({'id': 'open', 'status': 'revoked'});
    });
    expect(find.byKey(const Key('access-invite-revoke-used')), findsNothing);
    expect(find.byKey(const Key('access-invite-revoke-odd')), findsNothing);
    expect(find.text('Status unavailable'), findsOneWidget);
    final revoke = find.byKey(const Key('access-invite-revoke-open'));
    await tester.ensureVisible(revoke);
    await tester.tap(revoke);
    await tester.pumpAndSettle();
    expect(paths, isEmpty);
    await tester.tap(find.byKey(const Key('access-invite-revoke-confirm')));
    await tester.pumpAndSettle();
    expect(paths, ['/auth/access-invites/open/revoke']);
  });

  testWidgets('a malformed list shows an error, not a crash', (tester) async {
    await open(tester,
        list: {
          'items': [
            {'id': 1}
          ]
        },
        onPost: (_) async => jsonResponse({}));
    expect(find.byKey(const Key('access-invite-retry')), findsOneWidget);
  });

  testWidgets('a replaced session never shows a late result', (tester) async {
    final pending = Completer<void>();
    final api = await open(tester, onPost: (_) async {
      await pending.future;
      return jsonResponse(invite('f', 'issued'), 201);
    });
    await tester.enterText(find.byKey(email), 'friend@example.org');
    await tester.tap(find.byKey(send));
    await tester.pump();
    api.setAuthToken('other-session');
    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Your sign-in changed'), findsOneWidget);
    expect(find.textContaining('can now sign in'), findsNothing);
  });
}
