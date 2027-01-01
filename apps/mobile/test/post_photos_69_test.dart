// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/screens/community/community_editors.dart';
import 'package:kashyap_mobile/screens/community/community_photo.dart';
import 'package:kashyap_mobile/screens/community/community_post_card.dart';
import 'package:kashyap_mobile/screens/community_screen.dart';
import 'package:kashyap_mobile/services/last_seen.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'chat_screen_test.dart' show ChatTestApi, FakeChatConnection;
import 'native_session_test.dart' show jsonResponse;
import 'support/pictures.dart' show looks, loadFonts, pumpSmall, picture;

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACXBIWXMAAAPoAAAD6AG1e1JrAAAAEUlEQVQImWMQCdYVCdZlgFAAD9oCUV/9UZEAAAAASUVORK5CYII=';
const _channel = MethodChannel('kashyap/chat_attachments');
const _words = {
  'title': 'Fictional garden',
  'content': 'Fictional garden news',
  'category': 'DISCUSSION'
};

class _Phone {
  List<String> chosen = ['a', 'b', 'c'];
  final reads = <String>[];
  final bad = <String>{};
  int active = 0;
  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'pickPhotos') return chosen;
      if (call.method == 'readPhoto') {
        expect(active++, 0, reason: 'readPhoto must run sequentially');
        final id = call.arguments as String;
        reads.add(id);
        await Future<void>.delayed(Duration.zero);
        active--;
        if (bad.contains(id)) throw PlatformException(code: 'unreadable');
        // Distinct valid files let the delivery assertions verify order.
        return {'mimeType': 'image/png', 'dataBase64': _pngFor(id)};
      }
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null));
  }
}

String _pngFor(String id) =>
    base64Encode([...base64Decode(_png), ...utf8.encode(id)]);

class _Server {
  _Server(
      {this.failAt,
      this.loseAnswer = false,
      this.legacy = false,
      this.waitAt}) {
    api = ChatTestApi(FakeChatConnection(), MockClient(_request))
      ..setAuthToken('h.${base64Url.encode(utf8.encode(jsonEncode({
            'sub': 'fictional-author'
          })))}.s');
    addTearDown(api.dispose);
  }
  late final ChatTestApi api;
  int? failAt, waitAt;
  final bool loseAnswer, legacy;
  final pending = Completer<http.Response>();
  bool failed = false, conflictWhenOld = false;
  int version = 1, posts = 0;
  bool exists = false;
  final photos = <Map<String, dynamic>>[];
  final uploads = <Map<String, dynamic>>[];
  final deletions = <Map<String, dynamic>>[];
  final actions = <String>[];
  final downloads = <String>[];
  final replays = <String, String>{};
  Map<String, dynamic> get post => {
        'id': 'post',
        ..._words,
        'version': version,
        'moderationStatus': 'PUBLISHED',
        'canEdit': true,
        'changesAreReviewed': false,
        if (!legacy) 'photos': List.of(photos),
        'media': photos.firstOrNull,
      };
  Future<http.Response> _request(http.Request request) async {
    final path = request.url.path;
    if (path == '/profile/me') {
      return jsonResponse({
        'id': 'fictional-author',
        'roles': ['VERIFIED_FAMILY_MEMBER']
      });
    }
    if (path == '/community/audience') {
      return jsonResponse({'canChooseRelatives': true});
    }
    if (path == '/community/posts' && request.method == 'POST') {
      actions.add('words');
      posts++;
      exists = true;
      final body = jsonDecode(request.body) as Map;
      expect(body.containsKey('photos'), isFalse);
      expect(body.containsKey('photo'), isFalse);
      return jsonResponse(post, 201);
    }
    if (path == '/community/posts/post' && request.method == 'PUT') {
      actions.add('edit');
      version++;
      expect((jsonDecode(request.body) as Map).containsKey('removePhotos'),
          isFalse);
      return jsonResponse(post);
    }
    if (path == '/community/posts/post/media' && request.method == 'DELETE') {
      final body = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      deletions.add(body);
      expect(body['version'], version);
      if (legacy && body.containsKey('assetId')) return jsonResponse({}, 400);
      photos.removeWhere((p) => p['assetId'] ==
          (body['assetId'] ?? photos.first['assetId']));
      version++;
      return jsonResponse({'version': version});
    }
    if (path == '/community/posts/post/media' && request.method == 'POST') {
      final body = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
      uploads.add(body);
      actions.add('photo');
      final id = body['clientUploadId'] as String;
      if (replays.containsKey(id)) {
        return jsonResponse(
            {'assetId': replays[id], 'alreadyUploaded': true}, 201);
      }
      if (conflictWhenOld && body['version'] != version) {
        return jsonResponse({}, 409);
      }
      expect(body['version'], version);
      if (photos.length == waitAt) return pending.future;
      final failure = !failed && photos.length == failAt;
      if (failure && !loseAnswer) {
        failed = true;
        return jsonResponse({}, 503);
      }
      final asset = 'asset-${photos.length}';
      replays[id] = asset;
      photos.add({
        'assetId': asset,
        'mimeType': 'image/png',
        'fileName': 'fictional.png'
      });
      version++;
      if (failure) {
        failed = true;
        return jsonResponse({}, 503);
      }
      return jsonResponse({'assetId': asset, 'version': version}, 201);
    }
    if (path.contains('/media/')) {
      downloads.add(
          '${path.split('/').last}:${request.url.queryParameters['variant']}');
      return http.Response.bytes(base64Decode(_png), 200,
          headers: {'content-type': 'image/png'});
    }
    if (path == '/community/posts/post') return jsonResponse(post);
    if (path == '/community/posts') {
      final rows = exists ? [post] : [];
      return request.url.queryParameters.containsKey('limit')
          ? jsonResponse({'items': rows, 'nextCursor': null})
          : jsonResponse(rows);
    }
    if (path.endsWith('/comments/browse')) {
      return jsonResponse({'items': [], 'nextBefore': null});
    }
    return jsonResponse({});
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Widget _card(_Server server) => Scaffold(
        body: ListView(children: [
      CommunityPostCard(
        api: server.api,
        post: server.post,
        busy: false,
        showReels: false,
        onLike: () {},
        onComments: () {},
        onPlayReel: () {},
      )
    ]));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  test(
      'PHOTOS-69 picker preserves order, limits reads, and keeps neighbours of an unreadable file',
      () async {
    final phone = _Phone()..chosen = ['a', 'bad', 'c', 'd', 'e', 'f', 'g'];
    phone.bad.add('bad');
    phone.install();
    final choice = await CommunityPickedPhoto.pickMany(6);
    expect(phone.reads, ['a', 'bad', 'c', 'd', 'e', 'f']);
    expect(choice.photos.map((p) => p.dataBase64),
        ['a', 'c', 'd', 'e', 'f'].map(_pngFor));
    expect(choice.leftOut, 1);
    expect(choice.unreadable, 1);
  });

  test('PHOTOS-69 cancellation and older server media fallback', () async {
    final phone = _Phone()..chosen = [];
    phone.install();
    expect((await CommunityPickedPhoto.pickMany(6)).photos, isEmpty);
    expect(
        communityPhotos({
          'media': {'assetId': 'old'}
        }).single['assetId'],
        'old');
    expect(
        communityPhotos({
          'photos': [],
          'media': {'assetId': 'stale'}
        }),
        isEmpty);
  });

  for (final lost in [false, true]) {
    test(
        'PHOTOS-69 middle failure ${lost ? 'lost answer' : 'refusal'} retries without doubles and uses server versions',
        () async {
      final phone = _Phone();
      phone.install();
      final chosen = (await CommunityPickedPhoto.pickMany(6)).photos;
      final server = _Server(failAt: 1, loseAnswer: lost);
      final delivery = CommunityPhotoDelivery(chosen)..version = 1;
      Future<void> send() => delivery.send(
          api: server.api, postId: 'post', owner: 'fictional-author');
      await expectLater(send(), throwsA(isA<Exception>()));
      expect(delivery.next, 1);
      await send();
      await send();
      expect(server.photos, hasLength(3));
      expect(server.uploads, hasLength(4));
      expect(server.uploads[1], server.uploads[2]);
      expect(server.uploads.map((b) => b['version']), [1, 2, 2, 3]);
      expect(server.uploads.map((b) => b['dataBase64']),
          ['a', 'b', 'b', 'c'].map(_pngFor));
      expect(delivery.sent.values.toList(), ['asset-0', 'asset-1', 'asset-2']);
    });
  }

  testWidgets(
      'PHOTOS-69 six chosen hides add, removal restores room, unreadable and overflow words are true',
      (tester) async {
    final server = _Server();
    final phone = _Phone()..chosen = ['a', 'b', 'c', 'd', 'e', 'f', 'g'];
    phone.install();
    await pumpSmall(tester, CommunityPostEditor(api: server.api),
        language: 'en', dark: false);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('new-post-add-photo')));
    expect(find.byKey(const ValueKey('new-post-add-photo')), findsNothing);
    expect(find.text('Up to 6 photos'), findsOneWidget);
    expect(find.textContaining('1 photo was left out'), findsOneWidget);
    expect(find.byType(Image), findsNWidgets(6));
    await _tap(tester, find.byTooltip('Remove photo 1'));
    expect(find.byType(Image), findsNWidgets(5));
    phone.chosen = ['bad'];
    phone.bad.add('bad');
    await _tap(tester, find.byKey(const ValueKey('new-post-add-photo')));
    expect(find.byType(Image), findsNWidgets(5));
    expect(find.textContaining('could not be opened'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final pending in [false, true]) {
    testWidgets(
        'PHOTOS-69 family switch drops ${pending ? 'pending' : 'selected'} photos',
        (tester) async {
      final server = _Server();
      await server.api.familyPlaces.capability(true);
      await server.api.familyPlaces.acceptDirectory({
        'families': [
          {'familyId': 'family-a', 'personId': 'person-a',
            'nameEnglish': 'Fictional A', 'isActive': true},
          {'familyId': 'family-b', 'personId': 'person-b',
            'nameEnglish': 'Fictional B', 'isActive': false},
        ]
      });
      final read = Completer<Map<String, String>>();
      final started = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'pickPhotos') return ['a'];
        if (call.method == 'readPhoto') {
          started.complete();
          return pending ? read.future :
              {'mimeType': 'image/png', 'dataBase64': _png};
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance
          .defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
      await pumpSmall(tester, CommunityPostEditor(api: server.api),
          language: 'en', dark: false, height: 1400);
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('new-post-add-photo')));
      expect(started.isCompleted, isTrue);
      if (!pending) {
        expect(find.byKey(const ValueKey('new-post-preview')), findsOneWidget);
      }
      await _tap(tester, find.byKey(const ValueKey('family-target-family-b')));
      if (pending) {
        read.complete({'mimeType': 'image/png', 'dataBase64': _png});
        await tester.pumpAndSettle();
      }
      expect(find.byKey(const ValueKey('new-post-preview')), findsNothing);
      expect(find.byType(CommunityChosenPhotos), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('PHOTOS-69 six previews bound decoded image memory', (tester) async {
    final phone = _Phone()..chosen = ['a', 'b', 'c', 'd', 'e', 'f'];
    phone.install();
    final photos = (await tester.runAsync(
            () => CommunityPickedPhoto.pickMany(6)))!
        .photos;
    await pumpSmall(tester,
        Scaffold(body: CommunityChosenPhotos(photos: photos, remove: (_) {})),
        language: 'en', dark: false);
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(CommunityChosenPhotos));
    final pixels = CommunityChosenPhotos.previewPixels(context);
    final images = tester.widgetList<Image>(find.byType(Image));
    expect(images, hasLength(6));
    for (final image in images) {
      expect(image.image, isA<ResizeImage>());
      final resized = image.image as ResizeImage;
      expect(resized.width, pixels);
      expect(resized.height, pixels);
      // Both sides are limits, not a shape: a wide photo is not squashed.
      expect(resized.policy, ResizeImagePolicy.fit);
    }
  });

  testWidgets(
      'PHOTOS-69 swipe loads current and next only; reader moves; viewer starts at tapped page and zoom holds page',
      (tester) async {
    final server = _Server();
    server.photos.addAll([
      for (var i = 0; i < 4; i++) {'assetId': 'asset-$i'}
    ]);
    final semantics = tester.ensureSemantics();
    await pumpSmall(tester, _card(server), language: 'en', dark: false);
    await tester.pumpAndSettle();
    expect(
        server.downloads.toSet(), {'asset-0:thumbnail', 'asset-1:thumbnail'});
    await tester.drag(find.byType(PageView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/4'), findsOneWidget);
    expect(server.downloads, contains('asset-2:thumbnail'));
    expect(server.downloads, isNot(contains('asset-3:thumbnail')));
    // Half way back the earlier photo is there, not an empty page.
    final finger = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    await finger.moveBy(const Offset(30, 0));
    await finger.moveBy(const Offset(50, 0));
    await tester.pump();
    expect(find.byType(CommunityPostPhoto), findsNWidgets(2));
    await finger.moveBy(const Offset(-80, 0));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('2/4'), findsOneWidget);
    final node = tester.getSemantics(find.bySemanticsLabel('Photo 2 of 4'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.increase), isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.decrease), isTrue);
    await _tap(
        tester, find.byKey(const ValueKey('post-photo-post')).hitTestable());
    expect(find.byType(CommunityPhotoViewer), findsOneWidget);
    expect(find.text('2/4').hitTestable(), findsOneWidget);
    expect(server.downloads, contains('asset-1:display'));
    final viewer =
        tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    viewer.transformationController!.value = Matrix4.diagonal3Values(2, 2, 1);
    viewer.onInteractionUpdate!(ScaleUpdateDetails(scale: 2));
    await tester.pump();
    await tester.drag(find.byType(InteractiveViewer), const Offset(-230, 0));
    await tester.pumpAndSettle();
    expect(find.text('2/4').hitTestable(), findsOneWidget);
    viewer.transformationController!.value = Matrix4.identity();
    viewer.onInteractionUpdate!(ScaleUpdateDetails());
    await tester.pump();
    await tester.drag(find.byType(InteractiveViewer), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('3/4').hitTestable(), findsOneWidget);
    expect(server.downloads, contains('asset-2:display'));
    semantics.dispose();
  });

  testWidgets(
      'PHOTOS-69 older server single photo keeps original layout and viewer',
      (tester) async {
    final server = _Server(legacy: true)..photos.add({'assetId': 'one'});
    await pumpSmall(tester, _card(server), language: 'en', dark: false);
    await tester.pumpAndSettle();
    expect(find.byType(PageView), findsNothing);
    expect(find.byType(CommunityPostPhoto), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('post-photo-post')));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.byType(PageView), findsNothing);
  });

  testWidgets(
      'PHOTOS-69 post editing shows existing photos, removes by assetId, then adds with returned version',
      (tester) async {
    final server = _Server()..exists = true;
    server.photos.addAll([
      {'assetId': 'old-a'},
      {'assetId': 'old-b'}
    ]);
    final phone = _Phone()..chosen = ['new'];
    phone.install();
    await pumpSmall(tester, CommunityScreen(apiService: server.api),
        language: 'en', dark: false, height: 1400);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('post-menu-post')));
    await _tap(tester, find.text('Edit'));
    expect(find.byType(CommunityPostPhoto), findsNWidgets(2));
    await _tap(tester, find.text('Remove photo 2'));
    await _tap(tester, find.byKey(const ValueKey('new-post-add-photo')));
    await _tap(tester, find.text('Save changes'));
    expect(server.deletions.single['assetId'], 'old-b');
    expect(server.deletions.single['version'], 2);
    expect(server.uploads.single['version'], 3);
    expect(server.photos.map((p) => p['assetId']), ['old-a', 'asset-1']);
    expect(tester.takeException(), isNull);
  });

  test('PHOTOS-69 a post changed meanwhile is refused once, then trying again works',
      () async {
    final phone = _Phone()..chosen = ['a'];
    phone.install();
    final server = _Server()..exists = true;
    server.conflictWhenOld = true;
    final delivery = CommunityPhotoDelivery(
        (await CommunityPickedPhoto.pickMany(6)).photos)
      ..version = 1;
    server.version = 4;
    Future<void> send() => delivery.send(
        api: server.api, postId: 'post', owner: 'fictional-author');
    await expectLater(send(), throwsException);
    expect(server.photos, isEmpty);
    await send();
    expect(server.uploads.map((u) => u['version']), [1, 4]);
    expect(server.photos, hasLength(1));
  });

  testWidgets('PHOTOS-69 menu removes legacy media on an old server',
      (tester) async {
    final server = _Server(legacy: true)..exists = true;
    server.photos.add({'assetId': 'old-a'});
    await pumpSmall(tester, CommunityScreen(apiService: server.api),
        language: 'en', dark: false, height: 1400);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('post-menu-post')));
    await _tap(tester, find.text('Remove photo'));
    await _tap(tester, find.text('Remove'));
    expect(server.deletions.single.containsKey('assetId'), isFalse);
    expect(server.photos, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PHOTOS-69 editing removes legacy media on an old server',
      (tester) async {
    final server = _Server(legacy: true)..exists = true;
    server.photos.add({'assetId': 'old-a'});
    await pumpSmall(tester, CommunityScreen(apiService: server.api),
        language: 'en', dark: false, height: 1400);
    await tester.pumpAndSettle();
    await _tap(tester, find.byKey(const ValueKey('post-menu-post')));
    await _tap(tester, find.text('Edit'));
    await _tap(tester, find.text('Remove photo 1'));
    await _tap(tester, find.text('Save changes'));
    expect(server.deletions.single.containsKey('assetId'), isFalse);
    expect(server.photos, isEmpty);
    expect(tester.takeException(), isNull);
  });

  test(
      'PHOTOS-69 offline last-seen copy keeps every photo metadata and scrubs payloads',
      () {
    final copy = lastSeenCopy('/community/posts?limit=2', {
      'items': [
        {
          ..._words,
          'photos': [
            for (var i = 0; i < 4; i++)
              {'assetId': 'asset-$i', 'dataBase64': _png}
          ],
        }
      ]
    }) as Map;
    final photos = ((copy['items'] as List).single as Map)['photos'] as List;
    expect(photos, hasLength(4));
    expect(photos.every((p) => !(p as Map).containsKey('dataBase64')), isTrue);
  });

  for (final look in looks) {
    testWidgets(
        'PHOTOS-69 writing three, four-photo card, viewer, sending and failed line ${look.name} text 2.0',
        (tester) async {
      final ne = look.language == 'ne';
      final phone = _Phone();
      phone.install();
      final server = _Server();
      Future<void> show(Widget widget) async {
        await pumpSmall(tester, widget,
            language: look.language, dark: look.dark);
        await tester.pumpAndSettle();
      }

      await show(CommunityPostEditor(api: server.api));
      await _tap(tester, find.byKey(const ValueKey('new-post-add-photo')));
      await picture(tester, 'photos69-writing-${look.name}');
      expect(find.byType(Image), findsNWidgets(3));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      server.photos.addAll([
        for (var i = 0; i < 4; i++) {'assetId': 'asset-$i'}
      ]);
      await show(_card(server));
      await tester.drag(find.byType(PageView), const Offset(-300, 0));
      await tester.pumpAndSettle();
      await picture(tester, 'photos69-card-${look.name}');
      await _tap(
          tester, find.byKey(const ValueKey('post-photo-post')).hitTestable());
      await picture(tester, 'photos69-viewer-${look.name}');
      expect(find.text(ne ? '२/४' : '2/4').hitTestable(), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final sending = _Server(waitAt: 1);
      final chosen = (await tester.runAsync(() => CommunityPickedPhoto.pickMany(6)))!.photos;
      await show(CommunityScreen(
          apiService: sending.api, draft: {..._words, 'photos': chosen}));
      expect(find.text(ne ? 'फोटो २/३ पठाउँदै…' : 'Sending photo 2 of 3…'),
          findsOneWidget);
      await picture(tester, 'photos69-sending-${look.name}');
      sending.pending.complete(jsonResponse({}, 503));
      await tester.pumpAndSettle();
      await picture(tester, 'photos69-failed-${look.name}');
      expect(sending.posts, 1);
      expect(sending.photos, hasLength(1));
      await _tap(tester,
          find.text(ne ? 'नपठाइएका फोटो छोड्नुहोस्' : 'Leave out photos'));
      expect(find.textContaining(ne ? 'शब्द र पठाइएका फोटो' : 'photos already sent'),
          findsOneWidget);
      await _tap(
          tester, find.byKey(const ValueKey('outgoing-discard-confirm')));
      expect(sending.uploads, hasLength(2));
      expect(sending.photos, hasLength(1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    });
  }
}
