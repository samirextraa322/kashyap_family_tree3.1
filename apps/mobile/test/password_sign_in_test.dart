import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/change_password_screen.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore;

Widget _wrap(Widget child, {Locale locale = const Locale('en'), double textScale = 1.0}) {
  return MaterialApp(
    theme: AppTheme.theme,
    locale: locale,
    supportedLocales: const [Locale('en'), Locale('ne')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    builder: (context, content) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: true,
      ),
      child: content!,
    ),
    home: child,
  );
}

String _fakeJwt(String sub) {
  String encode(Map<String, dynamic> map) =>
      base64Url.encode(utf8.encode(jsonEncode(map))).replaceAll('=', '');
  return '${encode({'alg': 'HS256'})}.${encode({'sub': sub})}.sig';
}

void main() {
  testWidgets('a sleeping server gets a minute, and the page says so', (tester) async {
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((_) async {
        await Future<void>.delayed(const Duration(seconds: 55));
        return http.Response(
            jsonEncode({'accessToken': _fakeJwt('u-1'), 'refreshToken': 'pw-refresh'}), 200);
      }),
    );
    addTearDown(api.dispose);
    var signedIn = false;
    await tester.pumpWidget(_wrap(SignInScreen(
        apiService: api,
        passwordSignIn: true,
        onSignedIn: () => signedIn = true,
        onBrowsePublic: () {})));
    await tester.enterText(find.byKey(const Key('sign-in-email')), 'maya@example.com');
    await tester.enterText(find.byKey(const Key('sign-in-password')), 'correct horse');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const Key('sign-in-slow')), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const Key('sign-in-slow')), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(find.textContaining('No connection'), findsNothing);
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(signedIn, isTrue);
  });

  testWidgets('password sign-in sends email and password, toggles visibility, and accepts session', (tester) async {
    final store = MemorySessionStore();
    Map<String, dynamic>? sentBody;
    String? sentPath;
    final api = GenealogyApiService(
      sessionStore: store,
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        sentPath = request.url.path;
        sentBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({'accessToken': _fakeJwt('u-1'), 'refreshToken': 'pw-refresh'}),
          200,
        );
      }),
    );
    addTearDown(api.dispose);
    var signedIn = false;

    await tester.pumpWidget(_wrap(
      SignInScreen(
        apiService: api,
        passwordSignIn: true,
        onSignedIn: () => signedIn = true,
        onBrowsePublic: () {},
      ),
    ));
    await tester.pumpAndSettle();

    // Eye button toggles obscured state with tooltip.
    final passwordField = find.byKey(const Key('sign-in-password'));
    expect(find.byTooltip('Show password'), findsOneWidget);
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(find.byTooltip('Hide password'), findsOneWidget);
    await tester.tap(find.byTooltip('Hide password'));
    await tester.pump();

    await tester.enterText(find.byKey(const Key('sign-in-email')), 'member@example.org');
    await tester.enterText(passwordField, 'courtyard-lamp-9');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();

    expect(signedIn, isTrue);
    expect(sentPath, '/auth/email/password/login');
    expect(sentBody?['email'], 'member@example.org');
    expect(sentBody?['password'], 'courtyard-lamp-9');
    expect(sentBody?['deviceInfo']['platform'], 'android');
    expect(store.value, contains('pw-refresh'));
  });

  for (final (locale, status, expected, throwsConnection) in [
    (
      const Locale('en'),
      401,
      'Email or password is not right. First time here, or no password yet? Tap "Forgot password?"',
      false,
    ),
    (
      const Locale('ne'),
      401,
      'इमेल वा पासवर्ड मिलेन। पहिलो पटक हो वा पासवर्ड छैन? "पासवर्ड बिर्सनुभयो?" थिच्नुहोस्।',
      false,
    ),
    (
      const Locale('en'),
      429,
      'Too many tries. Wait 15 minutes or sign in with a code.',
      false,
    ),
    (
      const Locale('ne'),
      429,
      'धेरै पटक प्रयास भयो। १५ मिनेट पर्खनुहोस् वा कोडबाट साइन इन गर्नुहोस्।',
      false,
    ),
    (
      const Locale('en'),
      0,
      'No connection. Check your internet and try again.',
      true,
    ),
  ]) {
    testWidgets('password login error $status in ${locale.languageCode} keeps typed email', (tester) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async {
          if (throwsConnection) {
            throw http.ClientException('offline');
          }
          return http.Response('{}', status);
        }),
      );
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(
        SignInScreen(
          apiService: api,
          passwordSignIn: true,
          onSignedIn: () {},
          onBrowsePublic: () {},
        ),
        locale: locale,
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('sign-in-email')), 'member@example.org');
      await tester.enterText(find.byKey(const Key('sign-in-password')), 'wrong-pass-1');
      await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sign-in-submit')));
      await tester.pumpAndSettle();

      expect(find.text(expected), findsOneWidget);
      final emailField = tester.widget<TextFormField>(find.byKey(const Key('sign-in-email')));
      expect(emailField.controller?.text, 'member@example.org');
    });
  }

  testWidgets('create path keeps email, clears password, verifies code, checks status, and saves new password', (tester) async {
    final calls = <String>[];
    String? savedPassword;
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path == '/auth/email/request') {
          return http.Response(jsonEncode({'otpSessionId': 'otp-1'}), 200);
        }
        if (request.url.path == '/auth/email/native/verify') {
          return http.Response(
            jsonEncode({'accessToken': _fakeJwt('u-2'), 'refreshToken': 'r-2'}),
            200,
          );
        }
        if (request.method == 'GET' && request.url.path == '/auth/email/password') {
          return http.Response(jsonEncode({'available': true, 'set': false}), 200);
        }
        if (request.method == 'POST' && request.url.path == '/auth/email/password') {
          savedPassword = (jsonDecode(request.body) as Map<String, dynamic>)['password'] as String?;
          return http.Response(jsonEncode({'set': true}), 200);
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(api.dispose);
    var signedIn = false;

    await tester.pumpWidget(_wrap(
      SignInScreen(
        apiService: api,
        passwordSignIn: true,
        onSignedIn: () => signedIn = true,
        onBrowsePublic: () {},
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('sign-in-email')), 'new@example.org');
    await tester.enterText(find.byKey(const Key('sign-in-password')), 'should-clear');
    await tester.ensureVisible(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();

    // Email is preserved, password field is hidden.
    final emailField = tester.widget<TextFormField>(find.byKey(const Key('sign-in-email')));
    expect(emailField.controller?.text, 'new@example.org');
    expect(find.byKey(const Key('sign-in-password')), findsNothing);

    // Going back to password shows an empty password field (nothing retained).
    await tester.ensureVisible(find.byKey(const Key('sign-in-back-to-password')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-back-to-password')));
    await tester.pumpAndSettle();
    final clearedPassword = tester.widget<TextFormField>(find.byKey(const Key('sign-in-password')));
    expect(clearedPassword.controller?.text, isEmpty);

    // Proceed through Create -> request -> verify -> choose password -> save.
    await tester.ensureVisible(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sign-in-code')), '654321');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();

    expect(signedIn, isFalse);
    expect(find.text('Choose a password'), findsOneWidget);
    expect(find.text('At least 8 characters'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('new-password')), 'marigold-path');
    await tester.ensureVisible(find.byKey(const Key('new-password-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-password-save')));
    await tester.pumpAndSettle();

    expect(signedIn, isTrue);
    expect(savedPassword, 'marigold-path');
    expect(calls, [
      'POST /auth/email/request',
      'POST /auth/email/native/verify',
      'GET /auth/email/password',
      'POST /auth/email/password',
    ]);
  });

  testWidgets('forgot path goes directly to choose password and Later skips saving', (tester) async {
    final calls = <String>[];
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        if (request.url.path == '/auth/email/request') {
          return http.Response(jsonEncode({'otpSessionId': 'otp-forgot'}), 200);
        }
        return http.Response(
          jsonEncode({'accessToken': _fakeJwt('u-3'), 'refreshToken': 'r-3'}),
          200,
        );
      }),
    );
    addTearDown(api.dispose);
    var signedIn = false;

    await tester.pumpWidget(_wrap(
      SignInScreen(
        apiService: api,
        passwordSignIn: true,
        onSignedIn: () => signedIn = true,
        onBrowsePublic: () {},
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('sign-in-email')), 'forgot@example.org');
    await tester.ensureVisible(find.byKey(const Key('sign-in-forgot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-forgot')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sign-in-code')), '123456');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('new-password')), findsOneWidget);
    expect(find.byKey(const Key('new-password-later')), findsOneWidget);
    expect(signedIn, isFalse);

    await tester.ensureVisible(find.byKey(const Key('new-password-later')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-password-later')));
    await tester.pumpAndSettle();

    expect(signedIn, isTrue);
    expect(calls, ['POST /auth/email/request', 'POST /auth/email/native/verify']);
  });

  testWidgets('old server without password status route skips choose password silently', (tester) async {
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((request) async {
        if (request.url.path == '/auth/email/request') {
          return http.Response(jsonEncode({'otpSessionId': 'otp-old'}), 200);
        }
        if (request.url.path == '/auth/email/native/verify') {
          return http.Response(
            jsonEncode({'accessToken': _fakeJwt('u-4'), 'refreshToken': 'r-4'}),
            200,
          );
        }
        return http.Response('{}', 404);
      }),
    );
    addTearDown(api.dispose);
    var signedIn = false;

    await tester.pumpWidget(_wrap(
      SignInScreen(
        apiService: api,
        passwordSignIn: true,
        onSignedIn: () => signedIn = true,
        onBrowsePublic: () {},
      ),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const Key('sign-in-email')), 'old@example.org');
    await tester.ensureVisible(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-create')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sign-in-code')), '123456');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();

    expect(signedIn, isTrue);
    expect(find.byKey(const Key('new-password')), findsNothing);
  });

  for (final locale in const [Locale('en'), Locale('ne')]) {
    testWidgets('renders password sign-in without overflow at 320px width and 2.0x text scale (${locale.languageCode})', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      addTearDown(api.dispose);

      await tester.pumpWidget(_wrap(
        SignInScreen(
          apiService: api,
          passwordSignIn: true,
          onSignedIn: () {},
          onBrowsePublic: () {},
          onLanguageSelected: (_) {},
        ),
        locale: locale,
        textScale: 2.0,
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
      expect(find.byKey(const Key('sign-in-submit')).hitTestable(), findsOneWidget);
    });
  }

  testWidgets('ChangePasswordScreen handles unlinked, unset, and change states', (tester) async {
    Future<void> pumpWithStatus(Map<String, dynamic> statusBody, {int saveStatus = 200}) async {
      final api = GenealogyApiService(
        sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(),
        client: MockClient((request) async {
          if (request.method == 'GET') {
            return http.Response(jsonEncode(statusBody), 200);
          }
          return http.Response(jsonEncode({'set': saveStatus == 200}), saveStatus);
        }),
      );
      api.setAuthToken(_fakeJwt('u-5'));
      addTearDown(api.dispose);
      await tester.pumpWidget(_wrap(ChangePasswordScreen(key: UniqueKey(), api: api)));
      await tester.pumpAndSettle();
    }

    await pumpWithStatus({'available': false, 'set': false});
    expect(find.text('Link an email first.'), findsOneWidget);

    await pumpWithStatus({'available': true, 'set': false});
    expect(
      find.text('No password is set yet. Sign out, then tap "Forgot password?" to choose one.'),
      findsOneWidget,
    );

    await pumpWithStatus({'available': true, 'set': true});
    await tester.enterText(find.byKey(const Key('current-password')), 'old-lantern-1');
    await tester.enterText(find.byKey(const Key('new-password')), 'new-lantern-2');
    await tester.tap(find.byKey(const Key('change-password-save')));
    await tester.pumpAndSettle();
    expect(find.text('Password changed. Other devices were signed out.'), findsOneWidget);

    await pumpWithStatus({'available': true, 'set': true}, saveStatus: 403);
    await tester.enterText(find.byKey(const Key('current-password')), 'wrong-pass');
    await tester.enterText(find.byKey(const Key('new-password')), 'new-lantern-2');
    await tester.tap(find.byKey(const Key('change-password-save')));
    await tester.pumpAndSettle();
    expect(find.text('Current password is not right.'), findsOneWidget);
  });

  testWidgets('ChangePasswordScreen renders without overflow at 320px width and 2.0x text scale', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((_) async => http.Response(jsonEncode({'available': true, 'set': true}), 200)),
    );
    api.setAuthToken(_fakeJwt('u-6'));
    addTearDown(api.dispose);
    await tester.pumpWidget(_wrap(ChangePasswordScreen(api: api), textScale: 2.0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const Key('change-password-save')));
    expect(find.byKey(const Key('change-password-save')).hitTestable(), findsOneWidget);
  });
}
