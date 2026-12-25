import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/calendar_event_detail_screen.dart';
import 'package:kashyap_mobile/screens/calendar_events_screen.dart';
import 'package:kashyap_mobile/screens/change_request_screen.dart';
import 'package:kashyap_mobile/screens/chat_screen.dart';
import 'package:kashyap_mobile/screens/community/community_comments_screen.dart';
import 'package:kashyap_mobile/screens/community/community_photo.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/screens/member_account_screen.dart';
import 'package:kashyap_mobile/screens/my_family_screen.dart';
import 'package:kashyap_mobile/screens/person_detail_screen.dart';
import 'package:kashyap_mobile/screens/profile_privacy_screen.dart';
import 'package:kashyap_mobile/services/event_rsvp_outbox.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/person_photo_cache.dart';
import 'package:kashyap_mobile/services/photo_disk_cache.dart';
import 'package:kashyap_mobile/services/refresh_coordinator.dart';
import 'package:kashyap_mobile/theme/app_theme.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore;
import 'native_session_test.dart' show MemorySessionStore, jsonResponse;

const _base = 'http://localhost:4000';
const _tinyPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';

String _jwt(String user) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'sub': user}))).replaceAll('=', '')}.s';

Widget _shell(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      theme: AppTheme.light,
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('ne')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    );

GenealogyApiService _makeApi(
  Future<http.Response> Function(http.Request) handler, {
  String user = 'u-1',
  MemoryLastSeenStore? lastSeen,
  MemoryPhotoDiskStore? photos,
  MemoryEventRsvpOutboxStore? rsvps,
  MemorySessionStore? session,
  bool withRefreshToken = false,
}) {
  final sessionStore = session ?? MemorySessionStore();
  final api = GenealogyApiService(
    baseUrl: _base,
    client: MockClient(handler),
    sessionStore: sessionStore,
    chatOutboxStore: MemoryChatOutboxStore(),
    lastSeenStore: lastSeen ?? MemoryLastSeenStore(),
    photoDiskStore: photos ?? MemoryPhotoDiskStore(),
    eventRsvpOutboxStore: rsvps ?? MemoryEventRsvpOutboxStore(),
  );
  if (!withRefreshToken) {
    api.setAuthToken(_jwt(user));
  }
  return api;
}

void main() {
  setUp(() => RefreshCoordinator.instance.reset());

  group('Point 1: everyday screens open from saved copy and never dead-end', () {
    testWidgets('MyFamilyScreen opens from saved copy and shows StaleNotice offline', (tester) async {
      var offline = false;
      final store = MemoryLastSeenStore();
      final api = _makeApi((r) async {
        if (offline) throw http.ClientException('offline');
        if (r.url.path == '/profile/me') {
          return jsonResponse({'id': 'u-1', 'personId': 'p-me', 'person': {'primaryNameEnglish': 'Sita Fictional'}});
        }
        return jsonResponse({});
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.getMyProfile();

      offline = true;
      await tester.pumpWidget(_shell(MyFamilyScreen(api: api)));
      await tester.pumpAndSettle();

      expect(find.text('My tree'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-notice')), findsOneWidget);
    });

    testWidgets('MemberAccountScreen opens from saved copy without phone number offline', (tester) async {
      var offline = false;
      final store = MemoryLastSeenStore();
      final api = _makeApi((r) async {
        if (offline) throw http.ClientException('offline');
        if (r.url.path == '/profile/me') {
          return jsonResponse({
            'id': 'u-1',
            'personId': 'p-me',
            'phoneNumber': '+9779800000099',
            'person': {'primaryNameEnglish': 'Maya Fictional', 'primaryNameNepali': 'माया'},
          });
        }
        return jsonResponse([]);
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.getMyProfile();
      expect(store.value, isNot(contains('9800000099')));

      offline = true;
      await tester.pumpWidget(_shell(MemberAccountScreen(api: api)));
      await tester.pumpAndSettle();

      expect(find.text('Maya Fictional'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-notice')), findsOneWidget);
      expect(find.textContaining('9800000099'), findsNothing);
    });

    testWidgets('PersonDetailScreen unavailable state has a working Try again button', (tester) async {
      var offline = true;
      final api = _makeApi((r) async {
        if (offline) throw http.ClientException('offline');
        return jsonResponse({
          'id': 'p-2',
          'primaryNameEnglish': 'Hari Fictional',
          'primaryNameNepali': 'हरि',
        });
      });
      addTearDown(api.dispose);

      await tester.pumpWidget(_shell(PersonDetailScreen(personId: 'p-2', apiService: api)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('person-retry')), findsOneWidget);
      offline = false;
      await tester.tap(find.byKey(const ValueKey('person-retry')));
      await tester.pumpAndSettle();

      expect(find.text('Hari Fictional'), findsOneWidget);
    });

    testWidgets('ChatScreen opens conversation list from saved copy and drops it on 403', (tester) async {
      var mode = 'online';
      final store = MemoryLastSeenStore();
      final api = _makeApi((r) async {
        if (mode == 'offline') throw http.ClientException('offline');
        if (mode == 'forbidden') return jsonResponse({'message': 'no'}, 403);
        if (r.url.path == '/chat/conversations') {
          return jsonResponse([
            {
              'id': 'c-1',
              'type': 'GROUP',
              'title': 'Fictional Family Chat',
              'isParticipant': true,
              'contactPhone': '+9779811111111',
              'lastMessage': {'text': 'Namaste everyone', 'kind': 'TEXT', 'isMine': false},
            },
          ]);
        }
        if (r.url.path == '/profile/me') {
          return jsonResponse({'id': 'u-1', 'personId': 'p-me'});
        }
        return jsonResponse({});
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.requestJson('/chat/conversations');
      await api.getMyProfile();
      expect(store.value, isNot(contains('9811111111')));

      mode = 'offline';
      await tester.pumpWidget(_shell(ChatScreen(apiService: api)));
      await tester.pumpAndSettle();

      expect(find.text('Fictional Family Chat'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-notice')), findsOneWidget);

      mode = 'forbidden';
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_shell(ChatScreen(apiService: api)));
      await tester.pumpAndSettle();

      expect(find.text('Fictional Family Chat'), findsNothing);
    });

    testWidgets('CalendarEventsScreen opens from saved copy offline', (tester) async {
      var offline = false;
      final store = MemoryLastSeenStore();
      final soon = DateTime.now().toUtc().add(const Duration(days: 2)).toIso8601String();
      final api = _makeApi((r) async {
        if (offline) throw http.ClientException('offline');
        if (r.url.path == '/calendar/events') {
          return jsonResponse([
            {'id': 'e-1', 'title': 'Fictional Puja', 'startsAt': soon, 'audienceScope': 'COMMUNITY', 'lifecycleState': 'ACTIVE'},
          ]);
        }
        return jsonResponse({});
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.getCalendarEvents();

      offline = true;
      await tester.pumpWidget(_shell(CalendarEventsScreen(apiService: api)));
      await tester.pumpAndSettle();

      expect(find.text('Fictional Puja'), findsOneWidget);
      expect(find.byKey(const ValueKey('stale-notice')), findsOneWidget);
    });

    test('lastSeen keeps only last 30 chat messages and scrubs secrets and audio', () {
      final many = [
        for (var i = 1; i <= 45; i++)
          {
            'id': 'm-$i',
            'sequence': i,
            'text': 'Msg $i',
            'phone': '+9779800000000',
            'audioUrl': 'https://signed.example/audio',
            'dataBase64': 'AAAA',
          },
      ];
      final copy = lastSeenCopy('/chat/conversations/c-1/messages', many) as List;
      expect(copy.length, 30);
      expect(copy.first['sequence'], 16);
      expect(copy.last['sequence'], 45);
      final encoded = jsonEncode(copy);
      expect(encoded, isNot(contains('9800000000')));
      expect(encoded, isNot(contains('signed.example')));
      expect(encoded, isNot(contains('AAAA')));
    });

    test('normalizeLastSeenKey aligns Home and tree screen query keys', () {
      expect(
        normalizeLastSeenKey('/genealogy/people/p-1/tree?ancestors=2&descendants=2'),
        normalizeLastSeenKey('/genealogy/people/p-1/tree?ancestorGenerations=2&descendantGenerations=2'),
      );
    });
  });

  group('Point 2: drafts kept and client IDs reused on retry', () {
    testWidgets('CommunityScreen sends same clientPostId when retrying a failed post', (tester) async {
      final clientPostIds = <String>[];
      var failPost = true;
      final api = _makeApi((r) async {
        if (r.method == 'POST' && r.url.path == '/community/posts') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          clientPostIds.add(body['clientPostId'] as String);
          if (failPost) throw http.ClientException('network drop');
          return jsonResponse({'id': 'post-1', 'version': 1, 'moderationStatus': 'PUBLISHED'});
        }
        if (r.url.path == '/community/posts') return jsonResponse([]);
        if (r.url.path == '/capabilities') return jsonResponse({});
        if (r.url.path == '/profile/me') return jsonResponse({'id': 'u-1', 'roles': []});
        return jsonResponse([]);
      });
      addTearDown(api.dispose);

      await tester.pumpWidget(_shell(CommunityScreen(
        apiService: api,
        draft: const {'title': 'Hello', 'content': 'Hello fictional family', 'category': 'DISCUSSION'},
      )));
      await tester.pumpAndSettle();

      expect(find.textContaining('Your post was not sent.'), findsOneWidget);
      expect(find.text('Hello fictional family'), findsOneWidget);
      expect(clientPostIds.length, 1);

      failPost = false;
      await tester.tap(find.text('Try again'));
      await tester.pumpAndSettle();

      expect(clientPostIds.length, 2);
      expect(clientPostIds[0], clientPostIds[1]);
    });

    testWidgets('CommunityCommentsScreen keeps text on failure and reuses clientCommentId', (tester) async {
      final ids = <String>[];
      var fail = true;
      final api = _makeApi((r) async {
        if (r.method == 'POST' && r.url.path.endsWith('/comments')) {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          ids.add(body['clientCommentId'] as String);
          if (fail) throw http.ClientException('timeout');
          return jsonResponse({'id': 'cm-1'});
        }
        return jsonResponse({'items': [], 'nextBefore': null});
      });
      addTearDown(api.dispose);

      await tester.pumpWidget(_shell(CommunityCommentsScreen(
        api: api,
        post: const {'id': 'post-1', 'title': 'T', 'content': 'Body', 'moderationStatus': 'PUBLISHED'},
      )));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Keep my comment');
      await tester.pump();
      await tester.tap(find.byTooltip('Send comment'));
      await tester.pumpAndSettle();

      expect(find.text('Keep my comment'), findsOneWidget);
      expect(ids.length, 1);

      fail = false;
      await tester.tap(find.byTooltip('Send comment'));
      await tester.pumpAndSettle();

      expect(ids.length, 2);
      expect(ids[0], ids[1]);
    });

    testWidgets('ChangeRequestScreen keeps draft and reuses clientRequestId on retry', (tester) async {
      final ids = <String>[];
      var fail = true;
      final api = _makeApi((r) async {
        if (r.method == 'POST' && r.url.path == '/change-requests') {
          final body = jsonDecode(r.body) as Map<String, dynamic>;
          ids.add(body['clientRequestId'] as String);
          if (fail) throw http.ClientException('offline');
          return jsonResponse({'id': 'cr-1', 'status': 'PENDING'});
        }
        return jsonResponse({'id': 'p-1', 'primaryNameNepali': 'हरि'});
      });
      addTearDown(api.dispose);

      await tester.pumpWidget(_shell(ChangeRequestScreen(
        personId: 'p-1',
        personName: 'Hari',
        initialType: 'ADD_CHILD',
        apiService: api,
      )));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'सीता');
      final male = find.text('Male');
      if (male.evaluate().isNotEmpty) {
        await tester.ensureVisible(male.first);
        await tester.tap(male.first);
      }
      await tester.pump();
      final submit = find.byKey(const ValueKey('proposal-submit'));
      if (submit.evaluate().isNotEmpty) {
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(ids.length, 1);
        expect(find.text('सीता'), findsWidgets);

        fail = false;
        await tester.ensureVisible(submit);
        await tester.tap(submit);
        await tester.pumpAndSettle();
        expect(ids.length, 2);
        expect(ids[0], ids[1]);
      }
    });

    testWidgets('ProfilePrivacyScreen never acts on lastSeen when offline', (tester) async {
      final store = MemoryLastSeenStore();
      var offline = false;
      final api = _makeApi((r) async {
        if (offline) throw http.ClientException('offline');
        return jsonResponse({
          'id': 'u-1',
          'personId': 'p-me',
          'person': {'primaryNameEnglish': 'Maya', 'occupation': 'Teacher'},
          'privacy': {'profileVisibility': 'RELATIVES', 'contactVisibility': 'PRIVATE', 'addressVisibility': 'PRIVATE', 'dobVisibility': 'PRIVATE', 'showInFamilyLine': false},
        });
      }, lastSeen: store);
      addTearDown(api.dispose);
      await api.getMyProfile();

      offline = true;
      await tester.pumpWidget(_shell(ProfilePrivacyScreen(apiService: api)));
      await tester.pumpAndSettle();

      expect(find.text('We couldn’t open your profile. Please try again.'), findsOneWidget);
      expect(find.text('Teacher'), findsNothing);
    });
  });

  group('Point 3: offline event RSVP outbox', () {
    test('queues offline, sends when back, asks again on 409 EVENT_CHANGED', () async {
      final rsvpStore = MemoryEventRsvpOutboxStore();
      var mode = '409';
      var forgotten = <String>[];
      final outbox = EventRsvpOutbox(
        store: rsvpStore,
        server: _base,
        currentOwner: () => 'u-1',
        send: (item, owner) async {
          if (mode == 'offline') throw http.ClientException('offline');
          if (mode == '409') throw const EventRsvpSendFailure(409, errorCode: 'EVENT_CHANGED');
          if (mode == '404') throw const EventRsvpSendFailure(404);
        },
        onForbidden: (eventId) async => forgotten.add(eventId),
      );
      addTearDown(outbox.dispose);

      await outbox.enqueue(eventId: 'e-1', response: 'GOING', seenVersion: 2);
      expect((await outbox.forEvent('e-1'))?.isPending, isTrue);

      await outbox.pump(ignoreBackoff: true);
      final after409 = await outbox.forEvent('e-1');
      expect(after409?.needsConfirm, isTrue);
      expect(after409?.reasonCode, 'EVENT_CHANGED');

      // 404 forgets event and drops queued entry.
      await outbox.enqueue(eventId: 'e-2', response: 'MAYBE', seenVersion: 1);
      mode = '404';
      await outbox.pump(ignoreBackoff: true);
      expect(await outbox.forEvent('e-2'), isNull);
      expect(forgotten, contains('e-2'));

      // Back online: sends and removes.
      await outbox.enqueue(eventId: 'e-3', response: 'DECLINED', seenVersion: 3);
      mode = 'ok';
      await outbox.pump(ignoreBackoff: true);
      expect(await outbox.forEvent('e-3'), isNull);
    });

    testWidgets('CalendarEventDetailScreen shows Will be sent when offline', (tester) async {
      final soon = DateTime.now().toUtc().add(const Duration(days: 3)).toIso8601String();
      var offline = false;
      final api = _makeApi((r) async {
        if (offline && r.method == 'POST') throw http.ClientException('offline');
        if (r.url.path == '/calendar/events/e-1') {
          return jsonResponse({
            'id': 'e-1',
            'title': 'Fictional Gathering',
            'startsAt': soon,
            'audienceScope': 'COMMUNITY',
            'lifecycleState': 'ACTIVE',
            'version': 2,
            'createdByUserId': 'other-user',
          });
        }
        return jsonResponse({'items': []});
      });
      addTearDown(api.dispose);

      await tester.pumpWidget(_shell(CalendarEventDetailScreen(api: api, eventId: 'e-1')));
      await tester.pumpAndSettle();

      offline = true;
      await tester.tap(find.text('Going'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('event-rsvp-will-be-sent')), findsOneWidget);
      expect(find.text('Will be sent'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      api.dispose();
    });
  });

  group('Point 4: small-first photos, disk cache limit, and 30-relative Home KB', () {
    testWidgets('CommunityPostPhoto requests thumbnail variant in lists, never display', (tester) async {
      final requested = <String>[];
      final api = _makeApi((r) async {
        requested.add('${r.url.path}?${r.url.query}');
        return http.Response.bytes(base64Decode(_tinyPng), 200,
            headers: {'content-type': 'image/webp'});
      });
      addTearDown(api.dispose);

      await tester.pumpWidget(_shell(Scaffold(
        body: CommunityPostPhoto(api: api, postId: 'p-1', assetId: 'a-1'),
      )));
      await tester.pumpAndSettle();

      expect(requested, ['/community/posts/p-1/media/a-1?variant=thumbnail']);
    });

    test('PhotoDiskCache evicts oldest entries past 4 MiB and ignores > 256 KiB files', () async {
      final store = MemoryPhotoDiskStore();
      var tick = 1000;
      final cache = PhotoDiskCache(
        store: store,
        server: _base,
        owner: () => 'u-1',
        now: () => DateTime.fromMillisecondsSinceEpoch(tick += 100),
      );
      // Full-size photo (> 256 KiB) must never be written.
      await cache.put('big', Uint8List(300 * 1024));
      expect(await cache.get('big'), isNull);

      // Write 25 thumbnails of 200 KiB = 5 MiB (> 4 MiB limit).
      for (var i = 0; i < 25; i++) {
        await cache.put('t-$i', Uint8List(200 * 1024), subject: 'p-$i');
      }
      expect(store.totalBytes, lessThanOrEqualTo(PhotoDiskCache.maxBytes + 64 * 1024));
      expect(await cache.get('t-0'), isNull);
      expect(await cache.get('t-24'), isNotNull);
    });

    test('measures bytes downloaded on first vs second opening of Home with 30 relatives', () async {
      final sharedLastSeen = MemoryLastSeenStore();
      final sharedPhotos = MemoryPhotoDiskStore();
      final fakeThumb = Uint8List.fromList(List.filled(4096, 7));
      var bytesThisOpen = 0;
      final relatives = [
        for (var i = 1; i <= 30; i++)
          {
            'id': 'rel-$i',
            'primaryNameEnglish': 'Relative $i',
            'primaryNameNepali': 'नातेदार $i',
            'photoVersion': 'v1',
          },
      ];

      Future<http.Response> handler(http.Request r) async {
        http.Response resp;
        if (r.url.path.endsWith('/photo')) {
          resp = http.Response.bytes(fakeThumb, 200,
              headers: {'content-type': 'image/webp'});
        } else if (r.url.path == '/profile/me') {
          resp = jsonResponse({
            'id': 'u-1',
            'personId': 'p-me',
            'person': {'primaryNameEnglish': 'Maya', 'primaryNameNepali': 'माया'},
          });
        } else if (r.url.path == '/genealogy/people/p-me') {
          resp = jsonResponse({
            'id': 'p-me',
            'primaryNameEnglish': 'Maya',
            'children': [
              for (final rel in relatives)
                {'id': 'link-${rel['id']}', 'personId': rel['id'], 'person': rel},
            ],
          });
        } else {
          resp = jsonResponse([]);
        }
        bytesThisOpen += resp.bodyBytes.length;
        return resp;
      }

      // First opening (cold caches).
      final api1 = _makeApi(handler, lastSeen: sharedLastSeen, photos: sharedPhotos);
      await api1.getMyProfile();
      await api1.getPerson('p-me');
      final cache1 = PersonPhotoCache.of(api1);
      for (final rel in relatives) {
        await cache1.load(rel['id'] as String, 'v1');
      }
      final firstKb = bytesThisOpen / 1024;
      api1.dispose();

      // Second opening (warm persistent photo disk cache + saved JSON).
      bytesThisOpen = 0;
      final api2 = _makeApi(handler, lastSeen: sharedLastSeen, photos: sharedPhotos);
      final savedProfile = await api2.lastSeen.get('/profile/me');
      final savedMe = await api2.lastSeen.get('/genealogy/people/p-me');
      expect(savedProfile, isNotNull);
      expect(savedMe, isNotNull);
      final cache2 = PersonPhotoCache.of(api2);
      for (final rel in relatives) {
        final loaded = await cache2.load(rel['id'] as String, 'v1');
        expect(loaded, isNotNull);
      }
      final secondPhotoBytes = bytesThisOpen;
      api2.dispose();

      // First open downloads all 30 thumbnails (~120 KB + JSON).
      expect(firstKb, greaterThan(120));
      // Second open downloads 0 bytes of photos from the network.
      expect(secondPhotoBytes, 0);
      // ignore: avoid_print
      print('HOME_30_RELATIVES_FIRST_KB=${firstKb.toStringAsFixed(1)} SECOND_OPEN_PHOTO_BYTES=$secondPhotoBytes');
    });
  });

  group('Point 5: RefreshCoordinator prevents request storms', () {
    test('deduplicates concurrent calls, cools down, and staggers resume delays', () async {
      final coord = RefreshCoordinator.instance;
      var runs = 0;
      final gate = Completer<void>();
      final f1 = coord.run('home', () async {
        runs++;
        await gate.future;
      }, force: true);
      final f2 = coord.run('home', () async {
        runs++;
      }, force: true);
      gate.complete();
      await Future.wait([f1, f2]);
      expect(runs, 1);

      await coord.run('home', () async {
        runs++;
      });
      expect(runs, 1); // Skipped inside cooldown.

      expect(coord.resumeDelay('screen-a'), Duration.zero);
      expect(coord.resumeDelay('screen-b'), greaterThan(Duration.zero));
      expect(coord.resumeDelay('screen-c'),
          greaterThan(coord.resumeDelay('screen-b')));
    });
  });

  group('Privacy: account isolation and erasure on sign-out / delete / 403', () {
    test('an answer kept before the app was closed is sent when it opens again', () async {
      final store = MemoryEventRsvpOutboxStore();
      final sent = <String>[];
      EventRsvpOutbox open({required bool online}) => EventRsvpOutbox(
            store: store,
            server: _base,
            currentOwner: () => 'u-1',
            send: (item, owner) async {
              if (!online) throw http.ClientException('offline');
              sent.add(item.eventId);
            },
            onForbidden: (_) async {},
          );
      final before = open(online: false);
      await before.enqueue(eventId: 'e-1', response: 'GOING', seenVersion: 2);
      before.dispose();

      final after = open(online: true);
      addTearDown(after.dispose);
      await after.resume();
      expect(sent, ['e-1']);
      expect(await after.forEvent('e-1'), isNull);
    });

    test('another account never sees previous photos or queued RSVPs', () async {
      final lastSeenStore = MemoryLastSeenStore();
      final photoStore = MemoryPhotoDiskStore();
      final rsvpStore = MemoryEventRsvpOutboxStore();

      final api1 = _makeApi((r) async => jsonResponse({'id': 'u-1', 'personId': 'p-1'}),
          user: 'u-1', lastSeen: lastSeenStore, photos: photoStore, rsvps: rsvpStore);
      await api1.getMyProfile();
      await api1.photoDiskCache.put('person:p-1:v1', Uint8List.fromList([1, 2, 3]), subject: 'p-1');
      await api1.eventRsvpOutbox.enqueue(eventId: 'e-1', response: 'GOING');
      api1.dispose();

      final api2 = _makeApi((r) async => jsonResponse({}),
          user: 'u-2', lastSeen: lastSeenStore, photos: photoStore, rsvps: rsvpStore);
      expect(await api2.lastSeen.get('/profile/me'), isNull);
      expect(await api2.photoDiskCache.get('person:p-1:v1'), isNull);
      expect(await api2.eventRsvpOutbox.forEvent('e-1'), isNull);
      api2.dispose();
    });

    test('logout, logoutAll, and deleteOwnAccount clear all saved copies', () async {
      for (final action in ['logout', 'logoutAll', 'delete']) {
        final lastSeenStore = MemoryLastSeenStore();
        final photoStore = MemoryPhotoDiskStore();
        final rsvpStore = MemoryEventRsvpOutboxStore();
        final api = _makeApi((r) async {
          if (r.url.path == '/auth/logout-all') {
            return jsonResponse({'success': true, 'revokedCount': 1});
          }
          if (r.url.path == '/me/delete') {
            return jsonResponse({
              'success': true,
              'genealogyPreserved': true,
              'deletedAt': '2026-12-25T00:00:00.000Z',
            });
          }
          if (r.url.path == '/profile/me') {
            return jsonResponse({'id': 'u-1', 'personId': 'p-1'});
          }
          return jsonResponse({});
        }, lastSeen: lastSeenStore, photos: photoStore, rsvps: rsvpStore);
        await api.getMyProfile();
        await api.photoDiskCache.put('person:p-1:v1', Uint8List.fromList([9, 8]), subject: 'p-1');
        await api.eventRsvpOutbox.enqueue(eventId: 'e-1', response: 'GOING');

        if (action == 'logout') await api.logout();
        if (action == 'logoutAll') await api.logoutAll();
        if (action == 'delete') {
          await api.deleteOwnAccount(challengeId: 'ch-1', otp: '123456');
        }

        expect(lastSeenStore.value, isNull, reason: '$action must clear lastSeen');
        expect(photoStore.fileCount, 0, reason: '$action must clear photoDiskCache');
        expect(rsvpStore.value, isNull, reason: '$action must clear eventRsvpOutbox');
        api.dispose();
      }
    });

    test('403/404 removes both saved JSON and cached thumbnail', () async {
      final lastSeenStore = MemoryLastSeenStore();
      final photoStore = MemoryPhotoDiskStore();
      var refuse = false;
      final api = _makeApi((r) async {
        if (refuse) return jsonResponse({'message': 'nope'}, 404);
        return jsonResponse({'id': 'p-9', 'primaryNameEnglish': 'Hidden'});
      }, lastSeen: lastSeenStore, photos: photoStore);
      await api.getPerson('p-9');
      await api.photoDiskCache.put('person:p-9:v1', Uint8List.fromList([4, 5, 6]), subject: 'p-9');
      expect(await api.lastSeen.get('/genealogy/people/p-9'), isNotNull);
      expect(await api.photoDiskCache.get('person:p-9:v1'), isNotNull);

      refuse = true;
      await expectLater(api.getPerson('p-9'), throwsA(anything));
      expect(await api.lastSeen.get('/genealogy/people/p-9'), isNull);
      expect(await api.photoDiskCache.get('person:p-9:v1'), isNull);
      api.dispose();
    });
  });
}
