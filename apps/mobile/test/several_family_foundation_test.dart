import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/services/family_places.dart';
import 'package:kashyap_mobile/services/article_writing.dart';
import 'package:kashyap_mobile/widgets/draft_keeper.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:kashyap_mobile/services/home_preloader.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:kashyap_mobile/services/person_photo_cache.dart';
import 'package:kashyap_mobile/services/photo_disk_cache.dart';
import 'package:kashyap_mobile/services/unsent_words.dart';

import 'chat_outbox_test.dart' show MemoryChatOutboxStore, conversation;
import 'native_session_test.dart' show MemorySessionStore;

const a = '10000000-0000-4000-8000-000000000001';
const b = '10000000-0000-4000-8000-000000000002';
String token(String owner) =>
    'header.${base64Url.encode(utf8.encode(jsonEncode({
          'sub': owner
        })))}.signature';
Map<String, Object> directory([int count = 2]) => {
      'families': [
        if (count > 0)
          {'familyId': a, 'personId': 'fictional-a', 'isActive': true},
        if (count > 1)
          {'familyId': b, 'personId': 'fictional-b', 'isActive': false},
      ],
    };
http.Response answer(Object? value, [int status = 200]) =>
    http.Response(jsonEncode(value), status);

GenealogyApiService makeApi(
    Future<http.Response> Function(http.Request) handler,
    {MemoryFamilyPlacesStore? selection,
    MemoryLastSeenStore? seen,
    MemoryUnsentWordsStore? words,
    MemoryPhotoDiskStore? photos,
    MemoryChatOutboxStore? chat}) {
  final api = GenealogyApiService(
      client: MockClient(handler),
      sessionStore: MemorySessionStore(),
      chatOutboxStore: chat ?? MemoryChatOutboxStore(),
      familyPlacesStore: selection,
      lastSeenStore: seen,
      unsentWordsStore: words,
      photoDiskStore: photos)
    ..setAuthToken(token('fictional-account'));
  addTearDown(api.dispose);
  return api;
}

Future<void> enable(GenealogyApiService api) async {
  await api.familyPlaces.capability(true);
  await api.familyPlaces.acceptDirectory(directory());
}

void main() {
  test('R14 capabilities versions invalidate after restart and remove vanished places', () async {
    final selection = MemoryFamilyPlacesStore();
    final seen = MemoryLastSeenStore();
    final first = makeApi((_) async => answer({}), selection: selection, seen: seen);
    await enable(first);
    await first.familyPlaces.acceptVersions([
      {'familyId': a, 'placeVersion': 'first-a'},
      {'familyId': b, 'placeVersion': 'first-b'},
    ]);
    await first.lastSeen.put('/tree', ['saved-a']);
    await first.withFamily(b, () => first.lastSeen.put('/tree', ['saved-b']));
    final next = makeApi((_) async => answer({}), selection: selection, seen: seen);
    await next.familyPlaces.capability(true);
    await next.familyPlaces.acceptDirectory({'families': [
      {'familyId': a, 'personId': 'fictional-a', 'isActive': true, 'placeVersion': 'second-a'},
    ]});
    expect(await next.lastSeen.get('/tree'), isNull);
    expect(next.familyPlaces.ended(b), isTrue);
    expect(next.familyPlaces.revisionOf(a), 1);
  });

  test('R14 changed opaque place version discards only that place and old operations', () async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    Map<String, Object> versions(String version) => {'families': [
      {'familyId': a, 'personId': 'fictional-a', 'isActive': true, 'placeVersion': version},
      {'familyId': b, 'personId': 'fictional-b', 'placeVersion': 'b-unchanged'},
    ]};
    await api.familyPlaces.acceptDirectory(versions('first'));
    final old = api.captureFamily();
    final oldCache = api.lastSeen;
    await oldCache.put('/tree', ['old-a']);
    await api.withFamily(b, () => api.lastSeen.put('/tree', ['saved-b']));
    await api.familyPlaces.acceptDirectory(versions('second'));
    expect(old.isCurrent, isFalse);
    expect(await api.lastSeen.get('/tree'), isNull);
    await oldCache.put('/tree', ['late-a']);
    expect(await api.lastSeen.get('/tree'), isNull);
    expect((await api.withFamily(b, () => api.lastSeen.get('/tree')))?.value, ['saved-b']);
    expect(api.familyPlaces.contains(a), isTrue);
  });

  test(
      'T15 old server and one family keep the original request count and no header',
      () async {
    for (final supported in [false, true]) {
      final calls = <http.Request>[];
      final api = makeApi((request) async {
        calls.add(request);
        return answer({});
      });
      await api.familyPlaces.capability(supported);
      await api.familyPlaces.acceptDirectory(directory(1));
      await api.requestJson('/genealogy/search?q=Maya');
      expect(calls, hasLength(1));
      expect(calls.single.headers['x-family-id'], isNull);
    }
  });

  test('T15 discovery reuses capabilities and families/mine with no probe',
      () async {
    final paths = <String>[];
    final api = makeApi((request) async {
      paths.add(request.url.path);
      if (request.url.path == '/capabilities') {
        return answer({'severalFamilies': true});
      }
      return answer(directory());
    });
    await api.requestJson('/families/mine'); // Directory may finish first.
    await api.capabilities();
    expect(api.familyPlaces.chosenFamilyId, a);
    expect(api.familyPlaces.several, isTrue);
    expect(paths, ['/families/mine', '/capabilities']);
  });

  test(
      'T10 family header covers writes and explicit scope; account routes omit it',
      () async {
    final calls = <http.Request>[];
    final api = makeApi((request) async {
      calls.add(request);
      return answer({});
    });
    await enable(api);
    await api.requestJson('/community/posts',
        method: 'POST', data: {'content': 'Fictional'});
    await api.withFamily(b, () => api.requestJson('/calendar/events'));
    for (final path in [
      '/auth/me',
      '/profile/preferences',
      '/me/home',
      '/me/events'
    ]) {
      await api.requestJson(path);
    }
    await api.withAccount(
        () => api.requestJson('/chat/conversations/$conversation/messages'));
    expect(calls.take(2).map((r) => r.headers['x-family-id']), [a, b]);
    expect(calls.skip(2).every((r) => !r.headers.containsKey('x-family-id')),
        isTrue);
    expect(api.familyPlaces.chosenFamilyId, a);
  });

  for (final path in [
    '/genealogy/search?q=Maya',
    '/community/posts?cursor=fictional-a',
    '/genealogy/people/fictional-a/photo'
  ]) {
    test('T10 switching discards an in-flight request or page or photo: $path',
        () async {
      final arrived = Completer<void>(), release = Completer<void>();
      final api = makeApi((request) async {
        arrived.complete();
        await release.future;
        return answer({
          'items': ['fictional-a']
        });
      });
      await enable(api);
      final pending = expectLater(api.requestJsonLarge(path), throwsStateError);
      await arrived.future;
      await api.familyPlaces.choose(b);
      release.complete();
      await pending;
      expect(await api.lastSeen.get(path), isNull);
    });
  }

  test(
      'T10 captured operation retains source across pages when selection changes',
      () async {
    final calls = <String?>[];
    final first = Completer<void>(), next = Completer<void>();
    final api = makeApi((request) async {
      calls.add(request.headers['x-family-id']);
      return answer({'items': []});
    });
    await enable(api);
    final pending = api.withFamily(a, () async {
      await api.requestJsonLarge('/community/posts?limit=1');
      first.complete();
      await next.future;
      await api.requestJsonLarge('/community/posts?cursor=fictional-a');
    });
    await first.future;
    await api.familyPlaces.choose(b);
    next.complete();
    await pending;
    expect(calls, [a, a]);
  });

  test('T10 retained draft and local copies stay in their own family',
      () async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    final draftA = api.unsentWords;
    await draftA.write('post', {'text': 'Fictional A'});
    await api.lastSeen.put('/community/posts', ['A']);
    await api.photoDiskCache
        .put('face', Uint8List.fromList([1]), subject: 'person');
    await api.familyPlaces.choose(b);
    expect(await api.unsentWords.read('post'), isNull);
    expect(await api.lastSeen.get('/community/posts'), isNull);
    expect(await api.photoDiskCache.get('face'), isNull);
    await api.unsentWords.write('post', {'text': 'Fictional B'});
    await draftA.write('post', {'text': 'Fictional A later'});
    await api.familyPlaces.choose(a);
    expect((await api.unsentWords.read('post'))?['text'], 'Fictional A later');
    expect((await api.lastSeen.get('/community/posts'))?.value, ['A']);
    expect(await api.photoDiskCache.get('face'), [1]);
    await api.familyPlaces.choose(b);
    expect((await api.unsentWords.read('post'))?['text'], 'Fictional B');
  });

  test('T10 queued send under way and its next send stay in A after choosing B',
      () async {
    final calls = <String?>[];
    final arrived = Completer<void>(), release = Completer<void>();
    final api = makeApi((request) async {
      calls.add(request.headers['x-family-id']);
      if (calls.length == 1) {
        arrived.complete();
        await release.future;
      }
      return answer({'id': 'fictional-committed'}, 201);
    });
    await enable(api);
    final queueA = api.chatOutbox;
    await queueA.enqueue(conversation, 'Fictional A first');
    await queueA.enqueue(conversation, 'Fictional A next');
    final sending = queueA.pump();
    await arrived.future;
    await api.familyPlaces.choose(b);
    expect(await api.chatOutbox.list(), isEmpty);
    release.complete();
    await sending;
    expect(calls, [a, a]);
    expect(await queueA.list(), isEmpty);
  });

  test(
      'T10 photo cache rejects old bytes and a late preload cannot erase B future',
      () async {
    final photoArrived = Completer<void>(), releasePhoto = Completer<void>();
    final api = makeApi((request) async {
      if (request.url.path.endsWith('/photo')) {
        photoArrived.complete();
        await releasePhoto.future;
        return http.Response.bytes([1, 2], 200);
      }
      return answer({
        'items': [request.headers['x-family-id']]
      });
    });
    await enable(api);
    final cache = PersonPhotoCache.of(api);
    final loading = cache.load('fictional-person', 'v1');
    await photoArrived.future;
    await api.familyPlaces.choose(b);
    releasePhoto.complete();
    expect(await loading, isNull);
    expect(cache.peek('fictional-person', 'v1'), isNull);
    final preloader = HomePreloader.of(api);
    expect(await preloader.postsPage(), {
      'items': [b]
    });
  });

  test(
      'T15 ended place selects remaining once, cancels copies and never replays',
      () async {
    var calls = 0, changes = 0;
    final api = makeApi((_) async {
      calls++;
      return answer({'errorCode': 'FAMILY_NOT_CHOSEN'}, 403);
    });
    await enable(api);
    await api.unsentWords.write('post', {'text': 'Fictional A'});
    final oldDraft = api.unsentWords;
    api.familyPlaces.addListener(() => changes++);
    await expectLater(api.requestJson('/community/posts'), throwsStateError);
    expect(api.familyPlaces.chosenFamilyId, b);
    expect(calls, 1);
    expect(changes, 1);
    expect(await oldDraft.read('post'), isNull);
    await api.familyPlaces.end(a);
    expect(changes, 1);
    await expectLater(api.requestJson('/community/posts'), throwsStateError);
    expect(api.familyPlaces.chosenFamilyId, isNull);
    expect(calls, 2);
    expect(changes, 2);
  });

  test('T15 account change never reuses selection, draft, photos or last seen',
      () async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    await api.familyPlaces.choose(b);
    await api.unsentWords.write('post', {'text': 'Fictional first'});
    await api.lastSeen.put('/community/posts', ['first']);
    api.setAuthToken(token('fictional-other'));
    expect(api.familyPlaces.chosenFamilyId, isNull);
    expect(api.familyPlaces.several, isFalse);
    expect(await api.unsentWords.read('post'), isNull);
    expect(await api.lastSeen.get('/community/posts'), isNull);
  });

  test(
      'T15 phone selection persists per account and legacy one-family copies survive',
      () async {
    final selection = MemoryFamilyPlacesStore(), seen = MemoryLastSeenStore();
    final api =
        makeApi((_) async => answer({}), selection: selection, seen: seen);
    await api.lastSeen.put('/community/posts', ['legacy']);
    await enable(api);
    expect((await api.lastSeen.get('/community/posts'))?.value, ['legacy']);
    await api.familyPlaces.choose(b);
    final restored =
        makeApi((_) async => answer({}), selection: selection, seen: seen);
    await enable(restored);
    expect(restored.familyPlaces.chosenFamilyId, b);
    expect(await restored.lastSeen.get('/community/posts'), isNull);
    await restored.familyPlaces.choose(a);
    expect(
        (await restored.lastSeen.get('/community/posts'))?.value, ['legacy']);
  });

  testWidgets('T10 debounce draft keeper never writes A words into B',
      (tester) async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    final keeper = DraftKeeper(api, 'post', () => {'text': 'Fictional A'});
    keeper.changed();
    await api.familyPlaces.choose(b);
    keeper.flush();
    expect(await api.unsentWords.read('post'), isNull);
    await api.familyPlaces.choose(a);
    expect((await api.unsentWords.read('post'))?['text'], 'Fictional A');
    keeper.dispose();
  });

  test('T10 article and close-family draft instances keep source after switch',
      () async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    final articlesA = api.articleDrafts, familyA = api.familyDraft;
    await articlesA.put(null, const ArticleDraft(titleEnglish: 'Fictional A'));
    await familyA.write({
      'entries': ['Fictional A']
    });
    await api.familyPlaces.choose(b);
    expect(await api.articleDrafts.get(null), isNull);
    expect(await api.familyDraft.read(), isNull);
    await articlesA.put(
        null, const ArticleDraft(titleEnglish: 'Fictional A later'));
    await api.familyPlaces.choose(a);
    expect(
        (await api.articleDrafts.get(null))?.titleEnglish, 'Fictional A later');
    expect((await api.familyDraft.read())?['entries'], ['Fictional A']);
  });

  test('T10 RSVP send under way remains in A and never drains B', () async {
    final arrived = Completer<void>(), release = Completer<void>();
    final headers = <String?>[];
    final api = makeApi((request) async {
      headers.add(request.headers['x-family-id']);
      arrived.complete();
      await release.future;
      return answer({'success': true});
    });
    await enable(api);
    final outboxA = api.eventRsvpOutbox;
    await outboxA.enqueue(eventId: 'fictional-event', response: 'GOING');
    final pumping = outboxA.pump();
    await arrived.future;
    await api.familyPlaces.choose(b);
    expect(await api.eventRsvpOutbox.list(), isEmpty);
    release.complete();
    await pumping;
    expect(headers, [a]);
    expect(await outboxA.list(), isEmpty);
  });

  test('T10 refresh never replays a default A request after selecting B',
      () async {
    final arrived = Completer<void>(), release = Completer<void>();
    final headers = <String?>[];
    final api = makeApi((request) async {
      if (request.url.path == '/auth/native/verify') {
        return answer({
          'accessToken': token('fictional-account'),
          'refreshToken': 'fictional-refresh'
        });
      }
      if (request.url.path == '/auth/native/refresh') {
        expect(request.headers['x-family-id'], isNull);
        arrived.complete();
        await release.future;
        return answer({
          'accessToken': token('fictional-account'),
          'refreshToken': 'fictional-rotated'
        });
      }
      headers.add(request.headers['x-family-id']);
      return answer({}, 401);
    });
    await api.verifyOtp('fictional-challenge', '000000');
    await enable(api);
    final pending =
        expectLater(api.requestJson('/community/posts'), throwsStateError);
    await arrived.future;
    await api.familyPlaces.choose(b);
    release.complete();
    await pending;
    expect(headers, [a]);
    expect(api.familyPlaces.chosenFamilyId, b);
  });

  test(
      'T10 captured upload and retry retain A through token refresh after choosing B',
      () async {
    final arrived = Completer<void>(), release = Completer<void>();
    final headers = <String?>[];
    var refreshed = false;
    final api = makeApi((request) async {
      if (request.url.path == '/auth/native/verify') {
        return answer({
          'accessToken': token('fictional-account'),
          'refreshToken': 'fictional-refresh'
        });
      }
      if (request.url.path == '/auth/native/refresh') {
        arrived.complete();
        await release.future;
        refreshed = true;
        return answer({
          'accessToken': token('fictional-account'),
          'refreshToken': 'fictional-rotated'
        });
      }
      headers.add(request.headers['x-family-id']);
      return refreshed ? answer({'success': true}) : answer({}, 401);
    });
    await api.verifyOtp('fictional-challenge', '000000');
    await enable(api);
    final operation = api.captureFamily();
    final pending = operation.run(() async {
      await api.requestJson('/community/media', method: 'POST', data: {});
      await api.requestJson('/community/posts', method: 'POST', data: {});
    });
    await arrived.future;
    await api.familyPlaces.choose(b);
    release.complete();
    await pending;
    expect(headers, [a, a, a]);
    expect(operation.isCurrent, isFalse);
  });

  test(
      'T15 captured operation rejects another account before issuing another page',
      () async {
    var calls = 0;
    final api = makeApi((_) async {
      calls++;
      return answer({});
    });
    await enable(api);
    final operation = api.captureFamily();
    api.setAuthToken(token('fictional-other'));
    await expectLater(operation.run(() => api.requestJson('/community/posts')),
        throwsStateError);
    expect(calls, 0);
  });

  test(
      'T15 removing a nonchosen place notifies once and purges its persistent draft',
      () async {
    final words = MemoryUnsentWordsStore(),
        selection = MemoryFamilyPlacesStore();
    final api =
        makeApi((_) async => answer({}), words: words, selection: selection);
    await enable(api);
    await api.familyPlaces.choose(b);
    await api.unsentWords.write('post', {'text': 'Fictional B'});
    await api.familyPlaces.choose(a);
    var changes = 0;
    api.familyPlaces.addListener(() => changes++);
    await api.familyPlaces.acceptDirectory(directory(1));
    expect(changes, 1);
    expect(api.familyPlaces.chosenFamilyId, a);
    await Future<void>.delayed(Duration.zero);
    final restored =
        makeApi((_) async => answer({}), words: words, selection: selection);
    await enable(restored);
    await restored.familyPlaces.choose(b);
    expect(await restored.unsentWords.read('post'), isNull);
  });

  test(
      'T15 known direct-chat messages stay account-wide without a family header',
      () async {
    final requests = <http.Request>[];
    final api = makeApi((request) async {
      requests.add(request);
      if (request.url.path == '/chat/conversations') {
        return answer([
          {'id': conversation, 'type': 'DIRECT'}
        ]);
      }
      return answer([]);
    });
    await enable(api);
    await api.requestJson('/chat/conversations');
    await api.requestJson('/chat/conversations/$conversation/messages');
    expect(requests.last.headers['x-family-id'], isNull);
  });

  test('T10 durable calendar creation keeps A when retried from B', () async {
    final headers = <String?>[];
    final api = makeApi((request) async {
      headers.add(request.headers['x-family-id']);
      if (headers.length == 1) {
        throw http.ClientException('Fictional offline');
      }
      return answer({'id': 'fictional-event'}, 201);
    });
    await enable(api);
    await expectLater(api.createCalendarEvent({'title': 'Fictional ceremony'}),
        throwsException);
    await api.familyPlaces.choose(b);
    await api.createCalendarEvent();
    expect(headers, [a, a]);
  });

  test(
      'T15 ending and rejoining does not resurrect old draft or operation references',
      () async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    final oldDraft = api.unsentWords, oldOperation = api.captureFamily();
    await oldDraft.write('post', {'text': 'Fictional old A'});
    await api.familyPlaces.end(a);
    await Future<void>.delayed(Duration.zero);
    await api.familyPlaces.acceptDirectory(directory());
    await api.familyPlaces.choose(a);
    await oldDraft.write('post', {'text': 'Must never resurrect'});
    expect(await api.unsentWords.read('post'), isNull);
    await expectLater(
        oldOperation.run(() => api.requestJson('/community/posts')),
        throwsStateError);
  });

  test('T15 leaving A deletes only its photo partition and keeps B usable',
      () async {
    final api = makeApi((_) async => answer({}));
    await enable(api);
    await api.photoDiskCache
        .put('face', Uint8List.fromList([1]), subject: 'fictional-person');
    await api.familyPlaces.choose(b);
    await api.photoDiskCache
        .put('face', Uint8List.fromList([2]), subject: 'fictional-person');
    await api.familyPlaces.end(a);
    expect(await api.photoDiskCache.get('face'), [2]);
    await Future<void>.delayed(Duration.zero);
    expect(await api.photoDiskCache.get('face'), [2]);
  });

  test('T15 sign out removes every family partition and selection', () async {
    final selection = MemoryFamilyPlacesStore(),
        words = MemoryUnsentWordsStore();
    final api =
        makeApi((_) async => answer({}), selection: selection, words: words);
    await enable(api);
    await api.unsentWords.write('post', {'text': 'Fictional A'});
    await api.familyPlaces.choose(b);
    await api.unsentWords.write('post', {'text': 'Fictional B'});
    await api.logout();
    expect(words.value, isNull);
    expect(selection.value, isNull);
  });
}
