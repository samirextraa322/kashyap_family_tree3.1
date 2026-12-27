import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'native_session_test.dart' show MemorySessionStore;
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;

void main() {
  testWidgets('email entry requests and verifies through native email transport', (tester) async {
    final requests = <String>[];
    final bodies = <Map<String, dynamic>>[];
    final store = MemorySessionStore();
    final api = GenealogyApiService(sessionStore: store, chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        // The first page also asks whether joining by QR code is on.
        if (request.url.path == '/qr-join') return http.Response('', 404);
        requests.add(request.url.path);
        final body = jsonDecode(request.body);
        // Checked after: the sixth digit sends the request from inside typing.
        bodies.add(body as Map<String, dynamic>);
        if (request.url.path == '/auth/email/request') {
          return http.Response(jsonEncode({'otpSessionId': 'test-challenge'}), 200);
        }
        return http.Response(jsonEncode({'accessToken': 'email-access', 'refreshToken': 'email-refresh'}), 200);
      }));
    var signedIn = false;
    await tester.pumpWidget(MaterialApp(home: SignInScreen(apiService: api,
      onSignedIn: () { signedIn = true; })));
    await tester.tap(find.byKey(const Key('sign-in-email-method')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('sign-in-email')), 'member@example.org');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    // The sixth digit signs in; there is no second button to find.
    await tester.enterText(find.byKey(const Key('sign-in-code')), '123456');
    await tester.pumpAndSettle();
    expect(bodies[0], {'email': 'member@example.org'});
    expect(bodies[1]['otpSessionId'], 'test-challenge');
    expect(bodies[1]['code'], '123456');
    expect(bodies[1]['deviceInfo']['platform'], 'android');
    expect(signedIn, isTrue);
    // The first page also asks whether invitation links are on.
    expect(requests.where((path) => path != '/relative-invitations'),
        ['/auth/email/request', '/auth/email/native/verify']);
    expect(store.value, contains('email-refresh'));
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
  });

  for (final (label, fails, message) in <(String, http.Response Function(), String)>[
    (
      'a lost connection',
      () => throw http.ClientException('Connection closed'),
      'No connection. Check your internet and try again.'
    ),
    (
      'a server fault',
      () => http.Response('{}', 503),
      'Something went wrong on our side. Try again in a little while.'
    ),
    (
      'too many tries',
      () => http.Response('{}', 429),
      'Wait a moment before trying again.'
    ),
    (
      'a wrong code',
      () => http.Response('{}', 400),
      'That code is not right. Open the newest email and type the six numbers again.'
    ),
  ]) {
    testWidgets('$label while verifying is explained as what it is',
        (tester) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async =>
            request.url.path == '/auth/email/request'
                ? http.Response(jsonEncode({'otpSessionId': 'challenge'}), 200)
                : fails()),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(MaterialApp(
          home: SignInScreen(
              apiService: api, onSignedIn: () {})));
      await tester.tap(find.byKey(const Key('sign-in-email-method')));
      await tester.pump();
      final submit = find.byKey(const Key('sign-in-submit'));
      await tester.enterText(
          find.byKey(const Key('sign-in-email')), 'member@example.org');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sign-in-code')), '123456');
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final locale in const [Locale('en'), Locale('ne')]) {
    testWidgets(
        'Welcome sign-in renders at 360px with 1.5x text scale and open keyboard in ${locale.languageCode}',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.theme,
          locale: locale,
          supportedLocales: const [Locale('en'), Locale('ne')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
              viewInsets: const EdgeInsets.only(bottom: 280),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: SignInScreen(
            apiService: api,
            onSignedIn: () {},
            onLanguageSelected: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
      expect(
        find.byKey(const Key('sign-in-submit')).hitTestable(),
        findsOneWidget,
      );
    });
  }
}
