import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/family_dates.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'native_session_test.dart' show MemorySessionStore;

String _token(String sub) =>
    'h.${base64Url.encode(utf8.encode('{"sub":"$sub"}'))}.s';

void main() {
  test('saved offline birthday list older than 1 day never shows today birthday', () async {
    var clock = DateTime.utc(2026, 12, 23, 6, 0);
    final store = MemoryLastSeenStore();
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      lastSeenStore: store,
      client: MockClient((_) async => http.Response('[]', 503)),
    );
    api.setAuthToken(_token('member-1'));
    addTearDown(api.dispose);
    final cache = LastSeenCache(
      store: store,
      server: api.baseUrl,
      owner: () => api.chatAccountId,
      now: () => clock,
    );
    await cache.put('/calendar/events', [
      {
        'id': 'ev-1',
        'title': 'Family tea',
        'startsAt': '2026-12-26T06:00:00Z',
        'isAllDay': false,
        'audienceScope': 'INVITED_ONLY',
        'lifecycleState': 'ACTIVE',
      },
    ]);
    await cache.put('/life/birthdays/upcoming?days=30', {
      'enabled': true,
      'items': [
        {
          'personId': 'p-deceased',
          'displayName': 'Old Birthday',
          'date': '2026-12-25',
        },
      ],
    });

    // Two days later: the saved birthday list is > 1 day old.
    clock = DateTime.utc(2026, 12, 25, 6, 1);
    final saved = await loadSavedFamilyDates(api, now: clock);
    expect(saved, isNotNull);
    expect(saved!.result.items.where((i) => i.isBirthday), isEmpty);
    expect(saved.result.items.where((i) => !i.isBirthday), hasLength(1));
  });

  test('saved offline birthday list within 1 day still displays while offline', () async {
    final savedAt = DateTime.utc(2026, 12, 24, 18, 0);
    final now = DateTime.utc(2026, 12, 25, 6, 0);
    final store = MemoryLastSeenStore();
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      lastSeenStore: store,
      client: MockClient((_) async => http.Response('[]', 503)),
    );
    api.setAuthToken(_token('member-1'));
    addTearDown(api.dispose);
    final cache = LastSeenCache(
      store: store,
      server: api.baseUrl,
      owner: () => api.chatAccountId,
      now: () => savedAt,
    );
    await cache.put('/calendar/events', []);
    await cache.put('/life/birthdays/upcoming?days=30', {
      'enabled': true,
      'items': [
        {'personId': 'p-1', 'displayName': 'Fresh Member', 'date': '2026-12-25'},
      ],
    });

    final saved = await loadSavedFamilyDates(api, now: now);
    expect(saved, isNotNull);
    expect(saved!.result.items.where((i) => i.isBirthday), hasLength(1));
  });

  test('successful birthdays response with enabled=false drops the saved offline birthday list', () async {
    final store = MemoryLastSeenStore();
    final api = GenealogyApiService(
      sessionStore: MemorySessionStore(),
      lastSeenStore: store,
      client: MockClient((req) async {
        if (req.url.path.contains('/life/birthdays/upcoming')) {
          return http.Response('{"enabled":false,"items":[]}', 200,
              headers: {'content-type': 'application/json'});
        }
        return http.Response('[]', 200,
            headers: {'content-type': 'application/json'});
      }),
    );
    api.setAuthToken(_token('member-1'));
    addTearDown(api.dispose);
    await api.lastSeen.put('/life/birthdays/upcoming?days=30', {
      'enabled': true,
      'items': [
        {'personId': 'p-old', 'displayName': 'Gone', 'date': '2026-12-25'},
      ],
    });
    await loadUpcomingFamilyDates(api, now: DateTime.utc(2026, 12, 25, 6, 0));
    expect(await api.lastSeen.get('/life/birthdays/upcoming?days=30'), isNull);
  });

  test('asOf drops saved birthdays once their saved copy ages past 1 day', () {
    const item = FamilyDateItem(
      kind: FamilyDateKind.birthday,
      id: 'p-1',
      title: 'Elder Member',
      nepalDateYmd: '2026-12-25',
      daysAway: 1,
    );
    final loaded = FamilyDatesLoadResult(
      items: [item],
      birthdaysEnabled: true,
      birthdaysFailed: false,
      eventsFailed: false,
      birthdaysAt: DateTime.utc(2026, 12, 23, 20, 0),
    );
    final aged = loaded.asOf(DateTime.utc(2026, 12, 25, 0, 1));
    expect(aged.items, isEmpty);
    expect(aged.birthdaysEnabled, isFalse);
  });
}
