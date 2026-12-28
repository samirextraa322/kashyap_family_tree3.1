import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/access_invite_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/widgets/family_code.dart';
import 'package:kashyap_mobile/widgets/invite_relative.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;
import 'support/pictures.dart';

void main() {
  setUpAll(loadFonts);
  for (final look in looks) {
    testWidgets(
        'NEXT-54 ${look.name} immediate QR double tap creates once and keeps fresh list',
        (tester) async {
      var issues = 0;
      Map<String, Object> issued({bool secret = false}) => {
            'id': 'fictional-code',
            'useCount': 0,
            'expiresAt': DateTime.now()
                .add(const Duration(days: 1))
                .toUtc()
                .toIso8601String(),
            if (secret) 'code': 'ABCD-2345',
          };
      final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((r) async {
            if (r.url.path == '/capabilities') {
              return jsonResponse(
                  {'familyCodes': true, 'familyCodeJoin': true});
            }
            if (r.url.path == '/profile/me') {
              return jsonResponse({'personId': 'fictional-person'});
            }
            if (r.url.path == '/families/mine') {
              return jsonResponse({
                'families': [
                  {
                    'familyId': 'fictional-family',
                    'nameEnglish': 'Example family',
                    'isActive': true
                  }
                ]
              });
            }
            if (r.url.path == '/genealogy/family-codes' && r.method == 'POST') {
              issues++;
              return jsonResponse(issued(secret: true));
            }
            if (r.url.path == '/genealogy/family-codes/mine') {
              return jsonResponse({'items': []});
            }
            return jsonResponse({}, 404);
          }))
        ..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await pumpSmall(tester, AccessInviteScreen(api: api),
          language: look.language, dark: look.dark, height: 1200);
      await tester.pumpAndSettle();
      await picture(tester, 'next-54-ready-${look.name}');
      expect(find.byKey(const Key('family-code-share-qr')), findsOneWidget);
      final shareRect =
          tester.getRect(find.byKey(const Key('access-invite-share')));
      final qrRect =
          tester.getRect(find.byKey(const Key('family-code-share-qr')));
      expect(qrRect.top - shareRect.bottom, greaterThanOrEqualTo(12));
      final qr = find.byKey(const Key('family-code-share-qr'));
      await tester.ensureVisible(qr);
      await tester.tap(qr);
      await tester.tap(qr);
      await tester.pumpAndSettle();
      expect(find.text('Example family'), findsOneWidget);
      expect(issues, 1);
      Navigator.of(tester.element(find.byType(FamilyCodePictureCard))).pop();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.byKey(const Key('family-code-cancel-fictional-code')), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('No codes now. Sharing the invitation makes one.'),
          findsNothing);
      expect(tester.takeException(), isNull);
      await picture(tester, 'next-54-list-${look.name}');
      expect(find.byKey(const Key('family-code-cancel-fictional-code')),
          findsOneWidget);
    });
  }
  for (final action in ['family-code-show', 'access-invite-share']) {
    testWidgets('NEXT-54 $action updates codes without scrolling',
        (tester) async {
      var issues = 0;
      Map<String, Object> issued({bool secret = false}) => {
            'id': 'fictional-code',
            'useCount': 0,
            'expiresAt': DateTime.now()
                .add(const Duration(days: 1))
                .toUtc()
                .toIso8601String(),
            if (secret) 'code': 'ABCD-2345',
          };
      final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((r) async {
            if (r.url.path == '/capabilities') {
              return jsonResponse(
                  {'familyCodes': true, 'familyCodeJoin': true});
            }
            if (r.url.path == '/profile/me') {
              return jsonResponse({'personId': 'fictional-person'});
            }
            if (r.url.path == '/families/mine') {
              return jsonResponse({
                'families': [
                  {
                    'familyId': 'fictional-family',
                    'nameEnglish': 'Example family',
                    'isActive': true
                  }
                ]
              });
            }
            if (r.url.path == '/genealogy/family-codes' && r.method == 'POST') {
              issues++;
              return jsonResponse(issued(secret: true));
            }
            if (r.url.path == '/genealogy/family-codes/mine') {
              return jsonResponse({'items': []});
            }
            return jsonResponse({}, 404);
          }))
        ..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await pumpSmall(tester, AccessInviteScreen(api: api),
          language: 'en', dark: false, height: 1200);
      await tester.pumpAndSettle();
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, (_) async => null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, null));
      final button = find.byKey(Key(action));
      await tester.ensureVisible(button);
      final position =
          tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      final before = position.pixels;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(issues, 1);
      expect(position.pixels, before);
      expect(find.byKey(const Key('family-code-made')), findsOneWidget);
      expect(find.text('Just show the code').hitTestable(), findsNothing);
      await tester.scrollUntilVisible(
          find.byKey(const Key('family-code-cancel-fictional-code')), 200,
          scrollable: find.byType(Scrollable).first);
      expect(find.text('No codes now. Sharing the invitation makes one.'),
          findsNothing);
      expect(tester.takeException(), isNull);
      await picture(tester, 'next-54-list-$action');
      expect(find.byKey(const Key('family-code-cancel-fictional-code')),
          findsOneWidget);
    });
  }
  for (final look in looks) {
    testWidgets('NEXT-54 ${look.name} issued code buttons retain 12 pixel gap',
        (tester) async {
      var issues = 0;
      Map<String, Object> issued({bool secret = false}) => {
            'id': 'fictional-code',
            'useCount': 0,
            'expiresAt': DateTime.now()
                .add(const Duration(days: 1))
                .toUtc()
                .toIso8601String(),
            if (secret) 'code': 'ABCD-2345',
          };
      final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((r) async {
            if (r.url.path == '/capabilities') {
              return jsonResponse(
                  {'familyCodes': true, 'familyCodeJoin': true});
            }
            if (r.url.path == '/profile/me') {
              return jsonResponse({'personId': 'fictional-person'});
            }
            if (r.url.path == '/families/mine') {
              return jsonResponse({
                'families': [
                  {
                    'familyId': 'fictional-family',
                    'nameEnglish': 'Example family',
                    'isActive': true
                  }
                ]
              });
            }
            if (r.url.path == '/genealogy/family-codes' && r.method == 'POST') {
              issues++;
              return jsonResponse(issued(secret: true));
            }
            if (r.url.path == '/genealogy/family-codes/mine') {
              return jsonResponse({
                'items': [if (issues > 0) issued()]
              });
            }
            return jsonResponse({}, 404);
          }))
        ..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await pumpSmall(tester, AccessInviteScreen(api: api),
          language: look.language, dark: look.dark, height: 1200);
      await tester.pumpAndSettle();
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, (_) async => null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(inviteShareChannel, null));
      final button = find.byKey(const Key('family-code-show'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(issues, 1);
      final shareRect =
          tester.getRect(find.byKey(const Key('access-invite-share')));
      final qrRect =
          tester.getRect(find.byKey(const Key('family-code-share-qr')));
      await picture(tester, 'next-54-issued-${look.name}');
      expect(qrRect.top - shareRect.bottom, greaterThanOrEqualTo(12));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('NEXT-54 relatives reserve space while loading and offer retry',
      (tester) async {
    final gate = Completer<void>();
    var failed = true;
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((r) async {
          if (r.url.path == '/capabilities') {
            return jsonResponse({'relativeInvites': true});
          }
          await gate.future;
          return failed
              ? jsonResponse({}, 503)
              : jsonResponse({'relatives': [], 'replies': []});
        }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await pumpSmall(tester, Scaffold(body: InviteList(api: api)),
        language: 'ne', dark: true);
    await tester.pump();
    expect(find.byKey(const Key('invite-relatives-loading')), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invite-relatives-retry')), findsOneWidget);
    failed = false;
    await tester.tap(find.byKey(const Key('invite-relatives-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('invite-relatives-retry')), findsNothing);
    expect(find.byKey(const Key('invite-relatives-loading')), findsNothing);
  });
  for (final change in ['account', 'family']) {
    testWidgets('NEXT-54 late code response is hidden after $change changes',
        (tester) async {
      final gate = Completer<void>();
      var active = 'fictional-family-a';
      final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((r) async {
            if (r.url.path == '/capabilities') {
              return jsonResponse({'familyCodes': true, 'familiesStart': true});
            }
            if (r.url.path == '/profile/me') {
              return jsonResponse({'personId': 'fictional-person'});
            }
            final family = {
              'familyId': active,
              'nameEnglish': 'Example family',
              'isActive': true,
              'role': 'OWNER'
            };
            if (r.url.path == '/families/mine') {
              return jsonResponse({
                'families': [family]
              });
            }
            if (r.url.path.startsWith('/families/')) {
              return jsonResponse(family);
            }
            if (r.url.path == '/genealogy/family-codes/mine') {
              return jsonResponse({'items': []});
            }
            if (r.url.path == '/genealogy/family-codes') {
              await gate.future;
              return jsonResponse({
                'id': 'fictional-code',
                'code': 'ABCD-2345',
                'useCount': 0,
                'expiresAt': DateTime.now()
                    .add(const Duration(days: 1))
                    .toUtc()
                    .toIso8601String()
              });
            }
            return jsonResponse({}, 404);
          }))
        ..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await pumpSmall(tester, AccessInviteScreen(api: api),
          language: 'en', dark: false, height: 1200);
      await tester.pumpAndSettle();
      final button = find.byKey(const Key('family-code-show'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      if (change == 'account') {
        api.setAuthToken('fictional-other-session');
      } else {
        active = 'fictional-family-b';
      }
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('ABCD-2345'), findsNothing);
      expect(find.byKey(const Key('family-code-cancel-fictional-code')),
          findsNothing);
    });
  }
  for (final change in ['account', 'family']) {
    testWidgets('NEXT-54 late code list is hidden after $change changes',
        (tester) async {
      final gate = Completer<void>();
      var active = 'fictional-family-a';
      final api = GenealogyApiService(
          sessionStore: MemorySessionStore(),
          chatOutboxStore: MemoryChatOutboxStore(),
          client: MockClient((r) async {
            if (r.url.path == '/capabilities') {
              return jsonResponse({'familyCodes': true, 'familiesStart': true});
            }
            if (r.url.path == '/profile/me') {
              return jsonResponse({'personId': 'fictional-person'});
            }
            final family = {
              'familyId': active,
              'nameEnglish': 'Example family',
              'isActive': true,
              'role': 'OWNER'
            };
            if (r.url.path == '/families/mine') {
              return jsonResponse({
                'families': [family]
              });
            }
            if (r.url.path.startsWith('/families/')) {
              return jsonResponse(family);
            }
            if (r.url.path == '/genealogy/family-codes/mine') {
              await gate.future;
              return jsonResponse({
                'items': [
                  {
                    'id': 'fictional-code',
                    'useCount': 0,
                    'expiresAt': DateTime.now()
                        .add(const Duration(days: 1))
                        .toUtc()
                        .toIso8601String()
                  }
                ]
              });
            }
            return jsonResponse({}, 404);
          }))
        ..setAuthToken('fictional-session');
      addTearDown(api.dispose);
      await pumpSmall(tester, AccessInviteScreen(api: api),
          language: 'en', dark: false, height: 1200);
      for (var i = 0; i < 20; i++) {
        await tester.pump();
      }
      if (change == 'account') {
        api.setAuthToken('fictional-other-session');
      } else {
        active = 'fictional-family-b';
      }
      gate.complete();
      await tester.pumpAndSettle();
      if (find.byType(ListView).evaluate().isNotEmpty) {
        await tester.drag(find.byType(ListView).first, const Offset(0, -1600));
        await tester.pumpAndSettle();
      }
      expect(find.text('ABCD-2345'), findsNothing);
      expect(find.byKey(const Key('family-code-cancel-fictional-code')),
          findsNothing);
    });
  }
  testWidgets('NEXT-54 loading placeholders and retry recover from failure',
      (tester) async {
    final gate = Completer<void>();
    var failed = true;
    final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((r) async {
          if (r.url.path == '/capabilities') {
            await gate.future;
            return jsonResponse({'familyCodes': true});
          }
          if (r.url.path == '/profile/me') {
            if (failed) return jsonResponse({}, 503);
            return jsonResponse({'personId': 'fictional-person'});
          }
          if (r.url.path == '/genealogy/family-codes/mine') {
            return jsonResponse({'items': []});
          }
          return jsonResponse({}, 404);
        }))
      ..setAuthToken('fictional-session');
    addTearDown(api.dispose);
    await pumpSmall(tester, AccessInviteScreen(api: api),
        language: 'en', dark: false);
    await tester.pump();
    await picture(tester, 'next-54-loading');
    expect(find.byKey(const Key('invite-code-loading')), findsOneWidget);
    expect(find.byKey(const Key('access-invite-share')), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    await picture(tester, 'next-54-failed');
    expect(find.byKey(const Key('invite-code-load-retry')), findsOneWidget);
    failed = false;
    await tester.tap(find.byKey(const Key('invite-code-load-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('family-code-share-qr')), findsOneWidget);
  });
}
