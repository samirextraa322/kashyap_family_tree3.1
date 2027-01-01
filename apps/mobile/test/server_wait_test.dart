import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/sign_in_screen.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/server_wait.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';
import 'package:kashyap_mobile/widgets/server_wait_notice.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

GenealogyApiService apiWith(Future<http.Response> Function(http.Request) send,
        {MemorySessionStore? store}) =>
    GenealogyApiService(sessionStore: store ?? MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore(), client: MockClient(send));

/// What the hosting company answers while it starts the sleeping server.
http.Response hostPage(int status) => http.Response('<html><body>Waking up</body></html>', status,
    headers: {'content-type': 'text/html; charset=utf-8'});

void main() {
  for (final routing in ['no-deploy', 'no-deploy; sleeping', 'hibernate', 'hibernate-start']) {
    for (final status in [502, 503, 504]) {
      testWidgets('WAKE-62 write replays unchanged after $status $routing', (tester) async {
        final requests = <http.Request>[];
        final api = apiWith((request) async {
          requests.add(request);
          return requests.length <= 3
              ? http.Response('gateway', status, headers: {'x-render-routing': routing})
              : jsonResponse({'ready': true});
        });
        addTearDown(api.dispose);
        final pending = api.requestJsonWithHeaders('/fictional-write', method: 'POST',
            data: {'text': 'Fictional message'}, headers: {'x-fictional': 'unchanged'});
        await tester.pump();
        expect(requests, hasLength(1));
        await tester.pump(const Duration(seconds: 2));
        expect(requests, hasLength(1));
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 3));
        expect(api.serverWait.slow.value, isTrue);
        await tester.pump(const Duration(seconds: 3));
        expect(await pending, {'ready': true});
        expect(requests, hasLength(4));
        for (final request in requests.skip(1)) {
          expect(request.bodyBytes, requests.first.bodyBytes);
          expect(request.headers, requests.first.headers);
          expect(request.url, requests.first.url);
          expect(request.method, 'POST');
        }
      });
    }
  }

  for (final routing in <String?>[null, '', 'other', 'prefix-no-deploy', 'NO-DEPLOY']) {
    for (final status in [502, 503, 504, 200, 400]) {
      testWidgets('WAKE-62 write stops at $status routing=$routing', (tester) async {
        var calls = 0;
        final api = apiWith((_) async {
          calls++;
          return http.Response('{}', status, headers: {
            'content-type': 'text/html',
            if (routing != null) 'x-render-routing': routing,
          });
        });
        addTearDown(api.dispose);
        final pending = api.requestJson('/fictional-write', method: 'POST');
        if (status == 200) {
          await pending;
        } else {
          await expectLater(pending, throwsA(anything));
        }
        await tester.pump(const Duration(seconds: 90));
        expect(calls, 1);
      });
    }
  }

  for (final error in <Exception>[
    TimeoutException('Fictional timeout'),
    http.ClientException('Fictional lost connection'),
    const SocketException('Fictional reset'),
  ]) {
    testWidgets('WAKE-62 write never replays after $error following routing proof', (tester) async {
      var calls = 0;
      final api = apiWith((_) async {
        if (++calls == 1) return http.Response('', 502, headers: {'x-render-routing': 'no-deploy'});
        throw error;
      });
      addTearDown(api.dispose);
      final pending = expectLater(api.requestJson('/fictional-write', method: 'POST'), throwsA(same(error)));
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await pending;
      await tester.pump(const Duration(seconds: 90));
      expect(calls, 2);
    });
  }

  for (final status in [200, 400, 401, 500]) {
    testWidgets('WAKE-62 routing prefix on server answer $status cannot replay a write', (tester) async {
      final wait = ServerWait();
      addTearDown(wait.dispose);
      var calls = 0;
      final response = await wait.run(() async {
        calls++;
        return http.Response('{}', status, headers: {'x-render-routing': 'no-deploy'});
      }, replayUnreceived: true);
      expect(response.statusCode, status);
      await tester.pump(const Duration(seconds: 90));
      expect(calls, 1);
    });
  }

  for (final multipart in [false, true]) {
    testWidgets('WAKE-62 non-replayable upload stays single-send multipart=$multipart', (tester) async {
      final wait = ServerWait();
      addTearDown(wait.dispose);
      final http.BaseRequest request;
      final uri = Uri.parse('https://fictional.invalid/upload');
      if (multipart) {
        request = http.MultipartRequest('POST', uri)
          ..files.add(http.MultipartFile.fromBytes('photo', [1, 2, 3], filename: 'fictional.jpg'));
      } else {
        final streamed = http.StreamedRequest('PUT', uri);
        streamed.sink.add([1, 2, 3]);
        unawaited(streamed.sink.close().then<void>((_) {}));
        request = streamed;
      }
      var calls = 0;
      final client = MockClient.streaming((_, body) async {
        calls++;
        expect(await body.toBytes(), isNotEmpty);
        return http.StreamedResponse(Stream.value(<int>[]), 502,
            headers: {'x-render-routing': 'no-deploy'});
      });
      addTearDown(client.close);
      final response = await wait.run(() async => http.Response.fromStream(await client.send(request)));
      expect(response.statusCode, 502);
      await tester.pump(const Duration(seconds: 90));
      expect(calls, 1);
    });
  }

  testWidgets('WAKE-62 write headers can hang over 30 seconds without a second send', (tester) async {
    var calls = 0;
    final reply = Completer<http.Response>();
    final api = apiWith((_) {
      calls++;
      return reply.future;
    });
    addTearDown(api.dispose);
    final pending = expectLater(api.requestJson('/fictional-write', method: 'POST'), throwsA(isA<TimeoutException>()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 31));
    expect(calls, 1);
    expect(api.serverWait.slow.value, isTrue);
    await tester.pump(const Duration(seconds: 49));
    await pending;
    reply.complete(http.Response('', 502, headers: {'x-render-routing': 'no-deploy'}));
    await tester.pump(const Duration(seconds: 90));
    expect(calls, 1);
  });

  testWidgets('WAKE-62 write routing retries share one 80 second deadline', (tester) async {
    var calls = 0;
    final api = apiWith((_) async {
      calls++;
      return http.Response('', 502, headers: {'x-render-routing': 'no-deploy'});
    });
    addTearDown(api.dispose);
    final pending = expectLater(api.requestJson('/fictional-write', method: 'POST'), throwsA(isA<TimeoutException>()));
    await tester.pump();
    for (var i = 0; i < 26; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    expect(calls, 27);
    await tester.pump(const Duration(seconds: 2));
    await pending;
    await tester.pump(const Duration(seconds: 90));
    expect(calls, 27);
  });

  testWidgets('WAKE-62 password sign-in succeeds after three no-deploy answers', (tester) async {
    final bodies = <String>[];
    final api = apiWith((request) async {
      if (request.method != 'POST') return jsonResponse({});
      bodies.add(request.body);
      if (bodies.length <= 3) return http.Response('', 502, headers: {'x-render-routing': 'no-deploy'});
      return jsonResponse({'accessToken': 'fictional-access', 'refreshToken': 'fictional-refresh'});
    });
    addTearDown(api.dispose);
    var signedIn = false;
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light,
      home: ServerWaitNotice(wait: api.serverWait, child: SignInScreen(
        apiService: api, passwordSignIn: true, onSignedIn: () => signedIn = true))));
    await tester.enterText(find.byKey(const Key('sign-in-email')), 'relative@example.invalid');
    await tester.enterText(find.byKey(const Key('sign-in-password')), 'fictional password');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Taking a little longer. Still trying.'), findsOneWidget);
    expect(signedIn, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(signedIn, isTrue);
    expect(bodies, hasLength(4));
    expect(bodies.toSet(), hasLength(1));
  });

  testWidgets('WAKE-62 reads pause after gateways until second 45', (tester) async {
    var calls = 0;
    final api = apiWith((_) async {
      calls++;
      if (calls <= 15) return hostPage([502, 503, 504][calls % 3]);
      return jsonResponse({'ready': true});
    });
    addTearDown(api.dispose);
    dynamic result;
    final pending = api.requestJson('/profile/me').then((value) => result = value);
    await tester.pump();
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 2));
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 14; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    await pending;
    expect(calls, 16);
    expect(result, {'ready': true});
  });

  for (final warm in [false, true]) {
    testWidgets('WAKE-62 body retains its 20 second limit warm=$warm', (tester) async {
      final body = StreamController<List<int>>();
      var calls = 0;
      final api = GenealogyApiService(
        client: MockClient.streaming((request, _) async {
          calls++;
          return http.StreamedResponse(warm && calls == 1
              ? Stream.value(utf8.encode('{}')) : body.stream, 200);
        }), sessionStore: MemorySessionStore(),
        chatOutboxStore: MemoryChatOutboxStore());
      addTearDown(api.dispose);
      if (warm) await api.requestJson('/first');
      final pending = expectLater(api.requestJson('/second'), throwsA(isA<TimeoutException>()));
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      await pending;
      body.add(utf8.encode('{}'));
      await body.close();
    });
  }

  testWidgets('WAKE-62 recent answer limits a silent request to 20 seconds', (tester) async {
    final reply = Completer<http.Response>();
    var calls = 0;
    final api = apiWith((_) => ++calls == 1 ? Future.value(jsonResponse({})) : reply.future);
    addTearDown(api.dispose);
    await api.requestJson('/first');
    final pending = expectLater(api.requestJson('/second'), throwsA(isA<TimeoutException>()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    await pending;
    reply.complete(jsonResponse({}));
  });

  for (final error in <Exception>[
    http.ClientException('host not found'),
    http.ClientException('network unreachable'),
    http.ClientException('connection refused'),
    http.ClientException('connection reset'),
    const SocketException('host not found'),
  ]) {
    testWidgets('WAKE-62 offline $error fails without replay timers', (tester) async {
      var calls = 0;
      final api = apiWith((_) async { calls++; throw error; });
      await expectLater(api.requestJson('/profile/me'), throwsA(same(error)));
      api.dispose();
      await tester.pump(const Duration(seconds: 90));
      expect(calls, 1);
    });
  }

  testWidgets('WAKE-62 an answer older than ten minutes restores 80 second patience', (tester) async {
    var now = DateTime.utc(2026, 12, 24);
    var calls = 0;
    final reply = Completer<http.Response>();
    final api = GenealogyApiService(now: () => now,
      sessionStore: MemorySessionStore(), chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient((_) => ++calls == 1 ? Future.value(jsonResponse({})) : reply.future));
    addTearDown(api.dispose);
    await api.requestJson('/first');
    now = now.add(const Duration(minutes: 11));
    var ended = false;
    final pending = expectLater(api.requestJson('/second'), throwsA(isA<TimeoutException>()))
        .then((_) => ended = true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(ended, isFalse);
    await tester.pump(const Duration(seconds: 60));
    await pending;
    reply.complete(jsonResponse({}));
  });

  testWidgets('WAKE-62 endless gateways finish at 80 seconds and stop replaying', (tester) async {
    var calls = 0;
    final api = apiWith((_) async { calls++; return hostPage(503); });
    addTearDown(api.dispose);
    final pending = expectLater(api.requestJson('/profile/me'), throwsA(isA<TimeoutException>()));
    await tester.pump();
    for (var i = 0; i < 26; i++) {
      await tester.pump(const Duration(seconds: 3));
    }
    await tester.pump(const Duration(seconds: 2));
    await pending;
    final stopped = calls;
    await tester.pump(const Duration(seconds: 30));
    expect(calls, stopped);
    expect(api.serverWait.slow.value, isFalse);
  });

  testWidgets("WAKE-62 our own server's 503 is an answer and is shown at once", (tester) async {
    var calls = 0;
    final api = apiWith((_) async { calls++; return jsonResponse({'errorCode': 'SERVICE_UNAVAILABLE'}, 503); });
    addTearDown(api.dispose);
    await expectLater(api.requestJson('/profile/me'), throwsA(anything));
    await tester.pump(const Duration(seconds: 30));
    expect(calls, 1);
  });

  testWidgets('WAKE-62 disposing a pending wait cancels its retry and notice timers', (tester) async {
    final wait = ServerWait();
    var calls = 0;
    final pending = expectLater(wait.run(() async {
      calls++;
      return hostPage(503);
    }, replay: true), throwsStateError);
    await tester.pump();
    wait.dispose();
    await pending;
    await tester.pump(const Duration(seconds: 90));
    expect(calls, 1);
  });

  testWidgets('WAKE-62 service disposal cancels a pending response body wait', (tester) async {
    final body = StreamController<List<int>>();
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(), chatOutboxStore: MemoryChatOutboxStore(),
      client: MockClient.streaming((_, __) async => http.StreamedResponse(body.stream, 200)));
    final pending = expectLater(api.requestJson('/profile/me'), throwsStateError);
    await tester.pump();
    api.dispose();
    await pending;
    body.add(utf8.encode('{}'));
    await body.close();
    await tester.pump();
  });

  testWidgets('WAKE-62 unkeyed writes are sent once even after a lost reply', (tester) async {
    for (final lost in [false, true]) {
      var calls = 0;
      final api = apiWith((_) async {
        calls++;
        if (lost) throw http.ClientException('Fictional lost reply');
        return hostPage(503);
      });
      await expectLater(api.requestJson('/auth/otp/request', method: 'POST',
          data: {'destination': 'relative@example.invalid'}), throwsA(isA<Exception>()));
      await tester.pump(const Duration(seconds: 45));
      expect(calls, 1);
      api.dispose();
    }
  });

  testWidgets('WAKE-62 refresh survives 503 until second 45 with one saved rotation identity', (tester) async {
    final store = MemorySessionStore()
      ..value = jsonEncode({'accessToken': 'fictional-access', 'refreshToken': 'fictional-refresh'});
    final bodies = <String>[];
    final api = apiWith((request) async {
      bodies.add(request.body);
      if (bodies.length <= 15) return hostPage(503);
      final body = jsonDecode(request.body) as Map;
      return jsonResponse({'accessToken': 'fictional-fresh', 'refreshToken': body['nextRefreshToken']});
    }, store: store);
    addTearDown(api.dispose);
    final restored = api.restoreSession();
    await tester.pump();
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(seconds: 3));
      expect(api.hasSession, isTrue);
    }
    expect(await restored, isTrue);
    expect(bodies.toSet(), hasLength(1));
    expect(api.authToken, 'fictional-fresh');
  });

  testWidgets('WAKE-62 refresh timeout keeps credentials and never reports sign out', (tester) async {
    final store = MemorySessionStore()
      ..value = jsonEncode({'accessToken': 'fictional-access', 'refreshToken': 'fictional-refresh'});
    final reply = Completer<http.Response>();
    final api = apiWith((_) => reply.future, store: store);
    addTearDown(api.dispose);
    var expired = 0;
    api.onSessionExpired = () => expired++;
    final pending = expectLater(api.restoreSession(), throwsA(isA<TimeoutException>()));
    await tester.pump();
    await tester.pump(const Duration(seconds: 80));
    await pending;
    expect(api.hasSession, isTrue);
    expect(store.value, isNotNull);
    expect(expired, 0);
    reply.complete(jsonResponse({}, 503));
    await tester.pump(const Duration(seconds: 3));
  });

  for (final language in ['en', 'ne']) {
    testWidgets('WAKE-62 $language single calm notice at six seconds keeps saved content and Back usable', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final wait = ServerWait();
      final reply = Completer<http.Response>();
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        locale: Locale(language),
        supportedLocales: const [Locale('en'), Locale('ne')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
          child: ServerWaitNotice(wait: wait, child: child!)),
        home: const Scaffold(body: Text('Saved family')),
      ));
      unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(body: TextButton(
            onPressed: () => navigator.currentState!.pop(), child: const Text('Back'))))));
      await tester.pumpAndSettle();
      final pending = wait.run(() => reply.future);
      final line = language == 'en' ? 'Taking a little longer. Still trying.' : 'अलि समय लाग्दै छ। अझै प्रयास गर्दै छौँ।';
      await tester.pump(const Duration(seconds: 5));
      expect(find.text(line), findsNothing);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text(line), findsOneWidget);
      await tester.pump(const Duration(seconds: 9));
      final fullLine = language == 'en'
          ? 'This can take up to a minute. Please keep the app open.'
          : 'अलि समय लाग्दैछ, एक मिनेटसम्म लाग्न सक्छ। एप खुलै राख्नुहोस्।';
      expect(find.text(line), findsNothing);
      expect(find.text(fullLine), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Saved family'), findsOneWidget);
      reply.complete(jsonResponse({}));
      await pending;
      await tester.pump();
      expect(find.text(line), findsNothing);
      await tester.pumpWidget(const SizedBox());
      wait.dispose();
    });
  }

  testWidgets('WAKE-62 sign-in Back leaves a busy code request and cannot send twice', (tester) async {
    var calls = 0;
    final api = apiWith((request) {
      if (request.method == 'POST') {
        calls++;
        return Future.value(http.Response('', 502, headers: {'x-render-routing': 'no-deploy'}));
      }
      return Future.value(jsonResponse({}));
    });
    addTearDown(api.dispose);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: navigator, theme: AppTheme.light,
      home: const Scaffold(body: Text('Previous page'))));
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => SignInScreen(
      apiService: api, passwordSignIn: true, onSignedIn: () {}))));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('sign-in-forgot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-forgot')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('sign-in-email')), 'relative@example.invalid');
    await tester.ensureVisible(find.byKey(const Key('sign-in-submit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('sign-in-submit')));
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 2);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Previous page'), findsOneWidget);
    final stopped = calls;
    await tester.pump(const Duration(seconds: 90));
    expect(calls, stopped);
    expect(api.serverWait.slow.value, isFalse);
  });

  testWidgets('WAKE-62 what a sign-in starts for later outlives its page', (tester) async {
    var calls = 0;
    final api = apiWith((_) async { calls++; return jsonResponse({}); });
    addTearDown(api.dispose);
    var pageOpen = true;
    final later = Completer<void>();
    late Future<void> home;
    await api.whileRequestActive(() => pageOpen, () async {
      home = later.future.then((_) => api.requestJson('/profile/me'));
    });
    pageOpen = false;
    later.complete();
    await home;
    expect(calls, 1);
  });
}
