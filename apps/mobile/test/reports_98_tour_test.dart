// REPORTS-98: an admin answers a reported comment and a reported post on the
// phone, then sees what is left for the website. Everyone and the server are
// made up. Run with --dart-define=UI_SNAPSHOT_DIR=… for the pictures.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kashyap_mobile/main.dart';
import 'package:kashyap_mobile/services/genealogy_api_service.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'native_session_test.dart' show jsonResponse;
import 'support/gallery_api.dart';
import 'support/pictures.dart' show loadFonts, picture;

class _World {
  _World(this.nepali);
  final bool nepali;
  late final fixture = GalleryFixture(nepali: nepali);
  final writes = <String>[];
  bool commentOpen = true, postOpen = true;
  String _commentStatus = 'OPEN';

  String _say(String ne, String en) => nepali ? ne : en;

  Map<String, dynamic> get _family => {
        'familyId': 'fam-1',
        'nameNepali': 'परीक्षण परिवार',
        'nameEnglish': 'Test Family',
        'role': 'ADMIN',
        'isActive': true,
        'personId': GalleryFixture.mePersonId,
        'memberCount': 60,
        'peopleCount': 84,
        'canEdit': true,
        'canManageAdmins': false,
        'admins': const [],
      };

  Map<String, dynamic> _report(String kind, String id, int hours, int count,
          {String? post}) =>
      {
        'kind': kind,
        'id': id,
        'postId': post,
        'reviewId': 'r-$id',
        'eventId': kind == 'EVENT' ? id : null,
        'reportedAt': DateTime.now()
            .toUtc()
            .subtract(Duration(hours: hours))
            .toIso8601String(),
        'reportCount': count,
      };

  Future<http.Response> answer(http.Request request) async {
    final path = request.url.path;
    final get = request.method == 'GET';
    if (!get) writes.add('$path ${request.body}');
    if (path == '/auth/mfa/status') {
      return jsonResponse(
          {'required': false, 'verified': false, 'enrolled': false});
    }
    if (path == '/capabilities') {
      return jsonResponse({'communityReels': false, 'chatCalls': false});
    }
    if (path == '/families/mine') {
      return jsonResponse({
        'canStartFamily': false,
        'families': [_family]
      });
    }
    if (path == '/families/fam-1') return jsonResponse(_family);
    if (path == '/claims/to-decide' ||
        path == '/change-requests/to-decide' ||
        path == '/change-requests/to-confirm' ||
        path == '/claims/alone-decisions') {
      return jsonResponse([]);
    }
    if (path == '/me/open-reports') {
      final items = [
        if (commentOpen)
          _report('COMMENT', 'c1', 5, 1, post: 'post-c'),
        if (postOpen) _report('POST', 'post-9', 3, 2, post: 'post-9'),
        _report('EVENT', 'e1', 2, 1),
        _report('CHAT_MESSAGE', 'm1', 1, 1),
      ];
      return jsonResponse({'total': items.length, 'items': items});
    }
    if (path == '/community/posts/post-c/comment-reports') {
      return jsonResponse({
        'items': [
          {
            'sequence': '1',
            'commentId': 'c1',
            'content': _say('यो कुरा सबै झुट हो, कसैले नपत्याउनू।',
                'All of this is a lie, nobody should believe it.'),
            'category': 'HARASSMENT',
            'reason': _say('कसैलाई होच्याइएको छ।', 'It insults somebody.'),
            'status': _commentStatus,
            'removed': _commentStatus == 'REMOVED',
          }
        ]
      });
    }
    if (path == '/community/posts/post-c/comment-reports/1/review') {
      commentOpen = false;
      _commentStatus =
          (jsonDecode(request.body) as Map)['decision'] == 'REMOVE'
              ? 'REMOVED'
              : 'KEPT';
      return jsonResponse({'success': true}, 201);
    }
    if (path == '/community/posts/post-9') {
      return jsonResponse({
        'id': 'post-9',
        'title': _say('पुरानो घरको कुरा', 'About the old house'),
        'content': _say(
            'पुरानो घरको जग्गा बारे मेरो कुरा: यो हाम्रो मात्र हो।',
            'My words about the land of the old house: it is only ours.'),
        'authorNameEnglish': 'Sarita Test',
        'authorNameNepali': 'सरिता परीक्षण',
        'createdAt': DateTime.now()
            .toUtc()
            .subtract(const Duration(days: 1))
            .toIso8601String(),
        'moderationStatus': 'PENDING',
        'reportsCount': 2,
        'canModerate': true,
        'version': 4,
        'photos': [
          {'assetId': 'a1', 'mimeType': 'image/webp'}
        ],
      });
    }
    if (path.startsWith('/community/posts/post-9/media/')) {
      return http.Response.bytes(
          File('assets/heritage/village.webp').readAsBytesSync(), 200,
          headers: {'content-type': 'image/webp'});
    }
    if (path == '/community/posts/post-9/reports') {
      return jsonResponse({
        'version': 4,
        'reports': {
          'items': [
            {
              'status': 'OPEN',
              'reason': _say('यसले घरमा झगडा गराउँछ।',
                  'This starts a quarrel in the family.'),
              'reportedVersion': 3,
              'createdAt': DateTime.now()
                  .toUtc()
                  .subtract(const Duration(hours: 3))
                  .toIso8601String(),
            }
          ]
        },
        'escalations': {'items': []}
      });
    }
    if (path == '/community/posts/post-9/moderate') {
      postOpen = false;
      return jsonResponse({'success': true}, 201);
    }
    return GalleryApi.answer(fixture, request);
  }
}

Future<void> _walk(WidgetTester tester,
    {required String tag,
    required String language,
    required Size size,
    required double scale,
    bool dark = false}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final world = _World(language == 'ne');
  final api = GenealogyApiService(
      sessionStore: GallerySessionStore(),
      chatOutboxStore: GalleryChatOutboxStore(),
      client: MockClient(world.answer))
    ..setAuthToken(galleryToken(GalleryFixture.meUserId));
  addTearDown(api.dispose);
  await tester.pumpWidget(RepaintBoundary(
      key: const Key('picture-capture'),
      child: KashyapApp(
          apiService: api,
          initialLocale: Locale(language),
          initialThemeMode: dark ? ThemeMode.dark : ThemeMode.light,
          saveLanguage: (_) async {},
          saveTheme: (_) async {})));

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  var step = 0;
  Future<void> snap(String name) async {
    await settle();
    // The made-up picture is read outside the test's clock.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    step++;
    await picture(tester, '$tag-${'$step'.padLeft(2, '0')}-$name');
    expect(tester.takeException(), isNull, reason: '$tag $name');
  }

  Future<void> show(Finder target, [double alignment = 0.5]) async {
    for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
      await tester.drag(
          find
              .byWidgetPredicate((w) =>
                  w is Scrollable &&
                  axisDirectionToAxis(w.axisDirection) == Axis.vertical)
              .last,
          const Offset(0, -220),
          warnIfMissed: false);
      await settle();
    }
    await Scrollable.ensureVisible(tester.element(target.first),
        alignment: alignment);
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> tap(Finder target) async {
    await show(target);
    await tester.tap(target.first);
    await settle();
  }

  Finder words(String ne, String en) => find.text(language == 'ne' ? ne : en);

  await settle();
  await snap('home');
  await tap(find.byKey(const Key('home-to-review')));
  await show(find.byKey(const Key('review-title')), 0);
  await snap('list');
  await show(find.byKey(const Key('review-report-CHAT_MESSAGE-m1')), 1);
  await snap('list-end');

  // The comment.
  await tap(find.byKey(const Key('review-report-COMMENT-c1')));
  await snap('comment');
  await tap(words('हटाउनुहोस्', 'Remove comment'));
  await snap('comment-remove');
  await show(find.byType(TextField), 0);
  await snap('comment-note');
  await tester.enterText(find.byType(TextField), _note(language));
  await settle();
  await tap(words('समीक्षा पठाउनुहोस्', 'Send review'));
  await snap('comment-done');
  await tester.binding.handlePopRoute();
  await settle();

  // The post.
  await tap(find.byKey(const Key('review-report-POST-post-9')));
  await snap('post');
  await show(find.byKey(const Key('post-review-hide')), 1);
  await snap('post-answers');
  await tap(find.byKey(const Key('post-review-keep')));
  await snap('post-keep');
  await tester.binding.handlePopRoute();
  await settle();
  await tap(find.byKey(const Key('post-review-hide')));
  await snap('post-hide');
  await show(find.byType(TextField), 0);
  await snap('post-note');
  await tester.enterText(find.byType(TextField), _note(language));
  await settle();
  await tap(find.byKey(const Key('post-review-send')));
  await snap('list-after');
  await tester.binding.handlePopRoute();
  await settle();
  await snap('home-after');

  expect(world.writes.where((w) => w.startsWith('/community/')), hasLength(2));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(minutes: 2));
}

String _note(String language) =>
    language == 'ne' ? 'परिवारमा झगडा हुने कुरा' : 'It starts a quarrel';

void main() {
  setUpAll(loadFonts);
  setUp(() => SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty());

  for (final (size, scale, width) in [
    (const Size(412, 915), 1.0, '412'),
    (const Size(320, 640), 2.0, '320'),
  ]) {
    for (final (language, dark) in [('ne', false), ('en', true)]) {
      testWidgets('REPORTS-98 walk: $language at $width', (tester) async {
        await _walk(tester,
            tag: '$language-$width',
            language: language,
            size: size,
            scale: scale,
            dark: dark);
      });
    }
  }
}
