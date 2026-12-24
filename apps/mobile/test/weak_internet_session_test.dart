import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

String _token(String id) => 'x.${base64Url.encode(utf8.encode(json.encode({'sub': id}))).replaceAll('=', '')}.y';

MemorySessionStore _signedIn() => MemorySessionStore()
  ..value = json.encode({'accessToken': _token('fictional'), 'refreshToken': 'old-refresh'});

GenealogyApiService _api(MemorySessionStore store, Future<http.Response> Function(http.Request) answer) =>
    GenealogyApiService(sessionStore: store, chatOutboxStore: MemoryChatOutboxStore(), client: MockClient(answer));

void main() {
  test('a renewal whose reply was lost is asked again with the same next token, also after closing the app', () async {
    final store = _signedIn();
    final asked = <Map<String, dynamic>>[];
    Future<http.Response> lost(http.Request r) async {
      asked.add(json.decode(r.body) as Map<String, dynamic>);
      throw http.ClientException('Fictional lost reply');
    }

    final first = _api(store, lost);
    addTearDown(first.dispose);
    await expectLater(first.restoreSession(), throwsA(isA<http.ClientException>()));
    expect(first.hasSession, isTrue);

    final second = _api(store, (r) async {
      final body = json.decode(r.body) as Map<String, dynamic>;
      asked.add(body);
      return jsonResponse({'accessToken': _token('fictional'), 'refreshToken': body['nextRefreshToken']});
    });
    addTearDown(second.dispose);
    expect(await second.restoreSession(), isTrue);

    expect(asked[0]['nextRefreshToken'], matches(RegExp(r'^[a-f0-9]{64}$')));
    expect(asked[1], asked[0]);
    final saved = json.decode(store.value!) as Map<String, dynamic>;
    expect(saved['refreshToken'], asked[0]['nextRefreshToken']);
    expect(saved.containsKey('nextRefreshToken'), isFalse);
  });

  testWidgets('a server that fails or sleeps while the app opens does not show the sign-in page', (tester) async {
    for (final sleeping in [false, true]) {
      final never = Completer<http.Response>();
      final api = _api(_signedIn(), (r) => sleeping ? never.future : Future.value(jsonResponse({'message': 'waking'}, 503)));
      await tester.pumpWidget(KashyapApp(key: ValueKey(sleeping), apiService: api,
        loadSavedLanguage: () async => 'en', loadSavedTheme: () async => null));
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pump(const Duration(milliseconds: 100));
      expect(api.hasSession, isTrue);
      expect(find.text('Forgot password?'), findsNothing);
      expect(find.text('Browse public tree'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      if (sleeping) { never.complete(jsonResponse({}, 503)); }
      await tester.pump(const Duration(minutes: 3));
      api.dispose();
    }
  });
}
