import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/review_features.dart';

import 'several_family_foundation_test.dart' as f;

http.Response _capsResponse(
  Map<String, Object?> body, {
  String etag = '"etag-1"',
  int status = 200,
}) =>
    http.Response(
      status == 304 ? '' : jsonEncode(body),
      status,
      headers: {
        if (status != 304) 'content-type': 'application/json; charset=utf-8',
        'etag': etag,
      },
    );

void main() {
  test('reads /capabilities once per session and revalidates after >5 min with If-None-Match', () async {
    var clock = DateTime.utc(2027, 1, 1, 10, 0, 0);
    final requests = <({String? inm, String? family})>[];
    var replyStatus = 200;
    var replyEtag = '"etag-1"';
    var replyBody = <String, Object?>{
      'severalFamilies': true,
      'familyCodes': false,
      'shraddhaReminders': false,
    };

    final api = GenealogyApiService(
      baseUrl: 'https://api.example.test',
      now: () => clock,
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          requests.add((
            inm: request.headers['if-none-match'] ?? request.headers['If-None-Match'],
            family: request.headers['x-family-id'],
          ));
          if (replyStatus == 304) {
            return _capsResponse(const {}, etag: replyEtag, status: 304);
          }
          if (replyStatus >= 400) {
            return http.Response('{"message":"boom"}', replyStatus);
          }
          return _capsResponse(replyBody, etag: replyEtag, status: replyStatus);
        }
        return _capsResponse(const {});
      }),
    );
    api.setAuthToken(f.token('acc-1'));

    // First fetch reads once and caches for the session.
    final first = await api.capabilities();
    expect(first.familyCodes, isFalse);
    expect(requests.length, 1);
    expect(requests.first.inm, isNull);

    final second = await api.capabilities();
    expect(second.familyCodes, isFalse);
    expect(requests.length, 1);

    // At exactly 5 minutes, do not revalidate yet.
    clock = clock.add(const Duration(minutes: 5));
    await api.refreshCapabilitiesIfStale();
    expect(requests.length, 1);

    // After >5 minutes, send If-None-Match and keep old answer on 304.
    var changes = 0;
    api.capabilitiesChanges.addListener(() => changes++);
    clock = clock.add(const Duration(seconds: 1));
    replyStatus = 304;
    await api.refreshCapabilitiesIfStale();
    expect(requests.length, 2);
    expect(requests[1].inm, '"etag-1"');
    expect(changes, 0);
    expect((await api.capabilities()).familyCodes, isFalse);

    // Another resume 1 minute later must not re-fetch because 304 refreshed the timestamp.
    clock = clock.add(const Duration(minutes: 1));
    await api.refreshCapabilitiesIfStale();
    expect(requests.length, 2);

    // Failed answer after >5 minutes keeps the old answer.
    clock = clock.add(const Duration(minutes: 6));
    replyStatus = 500;
    await api.refreshCapabilitiesIfStale();
    expect(requests.length, 3);
    expect(changes, 0);
    expect((await api.capabilities()).familyCodes, isFalse);

    // Unchanged 200 payload updates ETag without notifying listeners (no jump).
    clock = clock.add(const Duration(minutes: 6));
    replyStatus = 200;
    replyEtag = '"etag-2"';
    await api.refreshCapabilitiesIfStale();
    expect(requests.length, 4);
    expect(changes, 0);

    // Changed 200 payload updates cached value and notifies listeners once.
    clock = clock.add(const Duration(minutes: 6));
    replyBody = {
      'severalFamilies': true,
      'familyCodes': true,
      'shraddhaReminders': true,
    };
    replyEtag = '"etag-3"';
    await api.refreshCapabilitiesIfStale();
    expect(requests.length, 5);
    expect(requests[4].inm, '"etag-2"');
    expect(changes, 1);
    final updated = await api.capabilities();
    expect(updated.familyCodes, isTrue);
    expect(updated.shraddhaReminders, isTrue);
  });

  test('background refresh never blocks capabilities() and drops late answers on account or family change', () async {
    var clock = DateTime.utc(2027, 1, 1, 10, 0, 0);
    final held = Completer<http.Response>();
    final sentInm = <String?>[];
    var call = 0;

    final api = GenealogyApiService(
      baseUrl: 'https://api.example.test',
      now: () => clock,
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          call++;
          sentInm.add(request.headers['if-none-match'] ?? request.headers['If-None-Match']);
          if (call == 1) {
            return _capsResponse({'severalFamilies': true, 'familyCodes': false}, etag: '"a-etag"');
          }
          if (call == 2) {
            return held.future;
          }
          return _capsResponse({'severalFamilies': true, 'familyCodes': true}, etag: '"b-etag"');
        }
        return _capsResponse(const {});
      }),
    );
    api.setAuthToken(f.token('acc-1'));
    await api.familyPlaces.capability(true);
    await api.familyPlaces.acceptDirectory(f.directory(2));
    expect(api.familyPlaces.chosenFamilyId, f.a);

    final initial = await api.capabilities();
    expect(initial.familyCodes, isFalse);

    // Start a stale refresh for family A; capabilities() must still return immediately.
    clock = clock.add(const Duration(minutes: 6));
    final refreshing = api.refreshCapabilitiesIfStale();
    final immediate = await api.capabilities();
    expect(immediate.familyCodes, isFalse);

    // Switch chosen family to B while refresh for A is in flight.
    await api.familyPlaces.choose(f.b);
    held.complete(_capsResponse({'severalFamilies': true, 'familyCodes': true}, etag: '"stale-a-etag"'));
    await refreshing;

    // Family B must NOT receive family A's answer or ETag.
    final forB = await api.capabilities();
    expect(forB.familyCodes, isTrue);
    expect(sentInm[1], '"a-etag"');
    expect(sentInm[2], isNull);

    // Switching account clears previous account's capabilities and ETag.
    api.setAuthToken(f.token('acc-2'));
    await api.capabilities();
    expect(sentInm[3], isNull);
  });

  test('R14 initial capabilities reply cannot reach a caller after family change', () async {
    final held = Completer<http.Response>();
    final arrived = Completer<void>();
    var calls = 0;
    final api = f.makeApi((request) async {
      calls++;
      if (calls == 1) {
        arrived.complete();
        return held.future;
      }
      return _capsResponse({'severalFamilies': true, 'familyCodes': false});
    });
    await f.enable(api);
    final forA = api.capabilities();
    await arrived.future;
    await api.familyPlaces.choose(f.b);
    held.complete(_capsResponse({'severalFamilies': true, 'familyCodes': true}));
    expect(await forA, Capabilities.none);
    expect((await api.capabilities()).familyCodes, isFalse);
    expect(calls, 2);
  });

  test('offline error during refresh keeps the previous answer', () async {
    var clock = DateTime.utc(2027, 1, 1, 10, 0, 0);
    var offline = false;
    final api = GenealogyApiService(
      baseUrl: 'https://api.example.test',
      now: () => clock,
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          if (offline) throw const SocketException('offline');
          return _capsResponse({'familyCodes': true}, etag: '"etag-on"');
        }
        return _capsResponse(const {});
      }),
    );
    api.setAuthToken(f.token('acc-1'));
    expect((await api.capabilities()).familyCodes, isTrue);

    clock = clock.add(const Duration(minutes: 6));
    offline = true;
    await api.refreshCapabilitiesIfStale();
    expect((await api.capabilities()).familyCodes, isTrue);
  });

  test('initial null -> first family discovery keeps cached answer without a second request', () async {
    final clock = DateTime.utc(2027, 1, 1, 10, 0, 0);
    var calls = 0;
    final api = GenealogyApiService(
      baseUrl: 'https://api.example.test',
      now: () => clock,
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          calls++;
          return _capsResponse({'severalFamilies': true}, etag: '"init"');
        }
        return _capsResponse(const {});
      }),
    );
    api.setAuthToken(f.token('acc-1'));
    await api.capabilities();
    await api.familyPlaces.acceptDirectory(f.directory(2));
    await api.capabilities();
    expect(calls, 1);
  });

  testWidgets('app resume after >5 minutes triggers non-blocking capabilities revalidation', (tester) async {
    var clock = DateTime.utc(2027, 1, 1, 10, 0, 0);
    final sentInm = <String?>[];
    final api = GenealogyApiService(
      baseUrl: 'https://api.example.test',
      now: () => clock,
      client: MockClient((request) async {
        if (request.url.path == '/capabilities') {
          sentInm.add(request.headers['if-none-match'] ?? request.headers['If-None-Match']);
          return _capsResponse({'severalFamilies': false}, etag: '"app-etag"');
        }
        return _capsResponse(const {});
      }),
    );

    await tester.pumpWidget(KashyapApp(
      apiService: api,
      initialToken: f.token('acc-1'),
      openingPicture: false,
    ));
    await api.capabilities();
    await tester.pump();
    expect(sentInm, [null]);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    clock = clock.add(const Duration(minutes: 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(sentInm, [null, '"app-etag"']);
  });

  test('Capabilities value equality detects changes accurately', () {
    expect(Capabilities.none, equals(const Capabilities()));
    expect(
      const Capabilities(familyCodes: true),
      isNot(equals(const Capabilities(familyCodes: false))),
    );
  });
}
